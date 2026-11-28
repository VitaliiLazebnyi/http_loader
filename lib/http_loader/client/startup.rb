# typed: strong
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

# Primary namespace for the load testing framework.
module HttpLoader
  # The load-generating client.
  class Client
    # What the client prints on its standard output once it has started every connection of the run. Until
    # then (a ramp-up, a connection rate, or connections waiting for a free slot of
    # `--max_concurrent_connections`) it can have no open connection for a while without anything being wrong;
    # the harness waits for this line before it takes "no connection" for a disconnect.
    ALL_STARTED = '[Client] Every connection has been started.'
    public_constant :ALL_STARTED
  end
end
