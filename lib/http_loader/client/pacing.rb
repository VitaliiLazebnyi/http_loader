# typed: strong
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'sorbet-runtime'
require 'time'

# Primary namespace for the load testing framework.
module HttpLoader
  class Client
    # Shared connection-pacing arithmetic of the client engine and the per-protocol sessions: jittered
    # sleep intervals and keep-alive budget bookkeeping. They are pure functions of their arguments, so
    # they are module functions; keeping them in one place means a single definition is specified and
    # mutation-tested, rather than three copies drifting apart.
    module Pacing
      extend T::Sig

      # Applies randomization jitter to a base sleep interval: the interval is spread by
      # +/- (base * jitter) and floored at 0. A jitter of zero yields a zero spread, so the
      # base is returned unchanged.
      #
      # @param base_seconds [Float] the base sleep interval
      # @param jitter [Float] the jitter factor (0 disables the spread)
      # @return [Float] the jittered, non-negative interval
      sig { params(base_seconds: Float, jitter: Float).returns(Float) }
      def self.jittered_interval(base_seconds, jitter)
        variance = base_seconds * jitter
        [0.0, base_seconds + rand(-variance..variance)].max
      end

      # The longest interval the jitter can make of a base interval: the base plus its whole spread.
      #
      # @param base_seconds [Float] the base sleep interval
      # @param jitter [Float] the jitter factor
      # @return [Float] the upper bound of #jittered_interval for these arguments
      sig { params(base_seconds: Float, jitter: Float).returns(Float) }
      def self.longest_interval(base_seconds, jitter)
        base_seconds + (base_seconds * jitter)
      end

      # Seconds left before a keep-alive deadline, or nil when the lifetime is unbounded
      # (`timeout <= 0`). Used to cap each heartbeat sleep so a connection never overruns its
      # deadline by up to a full (jittered) interval.
      #
      # @param timeout [Float] the total keep-alive budget in seconds (0 means unbounded)
      # @param start_time [Time] the connection's spawn timestamp
      # @return [Float, nil] remaining seconds, or nil if unbounded
      sig { params(timeout: Float, start_time: Time).returns(T.nilable(Float)) }
      def self.budget_remaining(timeout, start_time)
        return if timeout <= 0.0

        timeout - (Time.now - start_time)
      end

      # Whether a keep-alive budget is used up. An unbounded lifetime (nil) never is.
      #
      # @param remaining [Float, nil] remaining budget, or nil if unbounded
      # @return [Boolean] true once no time is left
      sig { params(remaining: T.nilable(Float)).returns(T::Boolean) }
      def self.budget_spent?(remaining)
        return false unless remaining

        remaining <= 0.0
      end

      # Caps a computed sleep so it never sleeps past the remaining keep-alive budget.
      #
      # @param base [Float] the desired sleep duration
      # @param remaining [Float, nil] remaining budget, or nil if unbounded
      # @return [Float] the capped sleep duration
      sig { params(base: Float, remaining: T.nilable(Float)).returns(Float) }
      def self.cap_to_budget(base, remaining)
        return base unless remaining

        [base, remaining].min
      end
    end
  end
end
