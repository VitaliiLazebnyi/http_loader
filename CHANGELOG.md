# Changelog

All notable changes to this project are documented in this file. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

### Added

- **Hardened verification suite.** RuboCop (all plugins, no todo), Sorbet via Tapioca-generated RBIs (`lib/` is
  `# typed: strong`), YARD 100%, Reek, Flay, bundler-audit, an "outdated" dependency gate with documented holds,
  mutation testing (Mutant), an inline-suppression scanner, and a warning gate that fails any CI job log containing a
  warning or deprecation. See `CONTRIBUTING.md`. Pinned, least-privilege GitHub Actions workflows; a hadolint-clean
  Dockerfile pinned to the newest `ruby:4.0.9` digest and scanned with Trivy.
- Ruby 3.3+ is now supported (tested on 3.3.13, 3.4.12 and 4.0.9).
- **Native numeric parameter validation (REQ-CLI-023).** `Client::Config#validate` and `Harness::Config#validate`
  reject out-of-bounds numeric flags (e.g. `--connections_count=0`, negative timing/jitter values) with a clean
  `Configuration Error` instead of hanging or crashing with an uncaught backtrace.
- Shared best-effort `RLIMIT_NOFILE` bump applied by the standalone client as well as the harness.
- `HttpLoader::CLI` runs the `client`, `server` and `harness` subcommands (`bin/http_loader` only calls it), and
  `CliArgs::ClientOptions` / `CliArgs::HarnessOptions` build type-checked configurations from parsed flags.
- Bounded TCP readiness poll for the spawned server, replacing a fixed `sleep`.
- Always-on status channel so `--track_status_codes` no longer silently requires `--verbose`.
- `--insecure` (client and harness) skips the TLS certificate verification of the `--url` targets (see Changed).
- `http_loader server --bind=ADDRESS` chooses the IP address the mock server listens on (see Changed);
  `Server.new(https:, bind:)` takes the same address.
- When one of its processes exits, the harness says which one and how: `Client finished its run (pid … exit 0).` for
  a client that ran every connection to its end, `CLIENT PROCESS DIED (…)!` or `SERVER PROCESS DIED (…)!` otherwise.
  It printed nothing, so a finished run and a crash looked the same.

### Changed

- **The README and `PERFORMANCE_REPORT.md` were checked against the code and the running tool.** Every flag,
  default, example and sample output now states what the code does; claims without a measurement behind them are
  gone. The defects found on the way (`--proxy_pool` was not applied, pings more than 2 seconds apart reopened the
  connection, error counts could include the previous run) are fixed; see Fixed.
- **`--proxy_pool` entries are validated, and only `http://` proxies are accepted.** An entry is read as a URI
  (`[http://][user[:password]@]host[:port]`, IPv6 addresses in brackets) and its user name and password are
  percent-decoded, so `p%40ss` is the password `p@ss`; a password with a raw `@`, `:` or `/` is no longer guessed
  at. The client and the harness check every entry before anything is started: an entry that is not a URI, has no
  host, has a port outside 1 to 65535 or names `https://`, `socks5://` or another scheme now ends the command with a
  `Configuration Error` and exit status 1. Such entries were used as plain HTTP proxies, or as some other host,
  before.
- **Through a proxy, the client leaves the name resolution of the target to the proxy**: the `CONNECT` request of an
  `https://` target carries the host name, not an address resolved on the client.
- The client prints `[Client] Every connection has been started.` on its standard output once it has started the
  last connection; the harness reads it from `logs/client.stdout.log` (see Fixed).
- **The client takes no proxy from the environment.** `Net::HTTP` used the proxy of the `http_proxy` environment
  variable for every target that is not a loopback one, with or without `--proxy_pool`. The connections now go
  through the proxies of `--proxy_pool`, or directly. A run that relied on `http_proxy` needs
  `--proxy_pool=<that proxy>`.
- **The harness empties `logs/client.log` and `logs/client.err` before it starts the client** (see Fixed). The
  client emptied them a moment later anyway; a script that read the logs of the previous run while the next one was
  starting no longer finds them.
- **The client verifies the TLS certificate of `https://` targets given with `--url`** (`VERIFY_PEER`, including the
  host name). It accepted any certificate (`VERIFY_NONE`) for every target, so an expired, self-signed, mismatched or
  intercepted certificate went unnoticed. A connection to such a target now fails with an `ERROR_OTHER` line in
  `logs/client.err` that names `--insecure`, the new flag that restores the previous behavior. The bundled local
  server (`--https` without `--url`) is unaffected: its certificate is self-signed on every start and is not
  verified.
- **The mock server listens on the loopback interface only** (`127.0.0.1`), whether the harness starts it or
  `http_loader server` does. It listened on every IPv4 interface (`0.0.0.0`), which exposed an unauthenticated port
  to the network. Pass `--bind=0.0.0.0` to `http_loader server` to serve load generators on other hosts as before.
- `CliArgs.server_options` (the `https` and `bind` keyword arguments of `Server.new`) replaces
  `CliArgs.server_https?`; `Harness::ProcessManager#ended_process` (a `Harness::ProcessExit`, or nil) replaces
  `#missing_process?`; `Harness::Config` has `reopen_closed_connections`, and `Client::Config` has `insecure` and
  `#tls_verify_mode` and `#request_interval`; `Client::Pacing.longest_interval` and `Harness::ErrorTally.clear` are
  new.
- Shared `Client::Pacing` module functions for the jittered-sleep and keep-alive-budget arithmetic that was previously
  duplicated across the client engine and the HTTP/Slowloris sessions.
- Dropped the deprecated `Async::Task#sleep` in favor of the reactor-aware `Kernel#sleep`.
- The mock server sends Rack 3 (lowercase) response header names, as the Rack SPEC requires.
- The CLI drops only Ruby's "IO::Buffer is experimental" notice instead of every experimental-feature warning.
- Dependencies updated to their newest releases (2026-11-07): rack 3.2.8, sorbet and sorbet-runtime 0.6.13645, rubocop
  1.92.2, rubocop-md 3.0.0, RSpec 3.13.x patch releases, Bundler 4.0.24, the `ruby:4.0.9` base image digest, Trivy
  0.76.2, and the pinned `ruby/setup-ruby`, `github/codeql-action` and `zizmorcore/zizmor-action` SHAs.
- Dependencies updated again (2026-11-29): rack 3.2.9, json 3.2.0, sorbet and sorbet-runtime 0.6.13729, rubocop
  1.93.0, rubocop-ast 1.54.0, rubocop-rspec 3.11.0, rubocop-yard 1.4.0, yard 0.9.46, kramdown 2.6.1, flay 2.14.5,
  flog 4.10.0, parser 3.3.14.0 (mutation testing therefore runs on Ruby 3.3.14), the dry-rb patch releases,
  markdownlint-cli2 0.24.1, typos 1.52.2, and the pinned `step-security/harden-runner`, `ruby/setup-ruby` (v1.345.0) and
  `actions/dependency-review-action` SHAs. The Docker image is built on `ruby:4.0.10`: the `ruby:4.0.9` image is no
  longer rebuilt with Debian's security updates.
- The code meets Reek's default configuration (every detector, default limits), Flay's default mass (16) and a Flog
  limit of 20 per method, as the sibling gems do. The public API changed with it:
  - `Server.new(https:)` chooses HTTPS (on 8443) or plain HTTP (on 8080), and `Server#start` takes no arguments.
  - `Client::Config#request_headers` returns the headers of every request; a `--headers` header replaces a default of
    the same name instead of being sent next to it by the Slowloris engine.
  - `Harness::ResourceMonitor#process_stats` returns a `Harness::ProcessStats`, and the established connections of a
    process are counted by `Harness::ConnectionCounter.count`.
  - `Client::Logger#setup_files!` and `#flush_synchronously!` are `#prepare_files` and `#flush`;
    `Harness::Telemetry#export!` and `#check_bottlenecks!` are `#export` and `#report_bottlenecks`, and the telemetry
    tracks the run's start and peak connections itself; `CliArgs.split_list` is `CliArgs::List.parse`.
  - The harness samples the client once per tick: it sampled it twice, recording two CPU samples per tick.
  - Net::HTTP's own retries are disabled through the connection's start options.

### Fixed

- **A ping reopened the TCP connection when it came more than 2 seconds after the previous request**, which is
  most pings of the default `--ping_period=5`: `Net::HTTP` closes a connection that was idle for longer than its
  `keep_alive_timeout` (2 seconds by default) and connects again. The target saw connections come and go instead of
  being held, and large local runs used up the local ports. The client now sets that timeout to the longest interval
  the jitter allows between two requests (pings, or `--qps_per_connection` requests) plus 60 seconds, so every
  request goes over the connection opened at the start.
- **`--proxy_pool` was not applied**: the client connected to the target directly. `Net::HTTP` ignores a proxy
  address while it takes its proxy from the environment. Connection `i` now goes through proxy
  `i modulo the proxy count`.
- **A bad `--proxy_pool` entry went unnoticed and could put a proxy password into `logs/client.err`**: entries were
  parsed per connection, so the client logged `Invalid --proxy_pool entry` with the whole entry at every attempt
  and still exited 0. The entries are checked once, before the start (see Changed), and no message shows a
  password.
- **The harness reported `EXTERNAL SERVER DISCONNECTED!` during a ramp-up of short-lived connections**
  (`--ramp_up` or `--connections_per_second` with a short `--http_loader_timeout`): two samples in a row found no
  connection while the client still had connections to open. The harness now waits until the client has started
  every connection before it takes "no connection" for a disconnect.
- `http_loader server --bind=127.0.0.1/8` (a network) and `--bind=[::1]` (brackets) passed the validation and ended
  in a backtrace; both are now a `Configuration Error`.
- The README said that every ping uses the connection opened at the start and that a close by the target ends the
  connection. When the target closes the connection, `Net::HTTP` opens a new one for the next ping, silently; the
  README and `BUGS.md` now say so. They also say that two runs from one installation share the client logs.
- **The harness reported the errors of the previous run**: it read `logs/client.err` before the new client had
  emptied it and kept the counts, in the `BOTTLENECK ACTIVE` line and in the `errors` of `--export_json`. It now
  empties the client logs before it starts the client.
- The harness reported `EXTERNAL SERVER DISCONNECTED!` and stopped at the first sample that found no established
  connection. With `--reopen_closed_connections` and a finite `--http_loader_timeout` every connection closes at about
  the same time and reopens after `--reopen_interval`, so that sample came in the middle of a healthy run. The
  harness now takes two samples in a row without a connection (they are two seconds apart) for a disconnect, and
  never reports one while the client reopens closed connections.
- The harness reaps a child that exited by itself (`waitpid`) instead of probing its process group, which a child
  that exited but was not reaped yet can still have; the cleanup no longer signals the pid of a reaped child.
- Slowloris mode against an HTTPS target raised `TypeError` on its first write: the socket was typed as `IO`, but
  over TLS it is an `OpenSSL::SSL::SSLSocket`.
- CI gates: RuboCop offenses and Sorbet `--typed strong` errors now pass (added a prism RBI shim).
- Credentialed proxy URLs (`user:pass@host`) are parsed tolerantly instead of raising.
- Malformed / hostless `--url` values fail fast with a clear error.
- `/proc/<pid>/stat` CPU parsing is robust to process names containing spaces/parens.
- Linux connection counting now counts only ESTABLISHED sockets, matching the macOS path.
- Dynamic `CLK_TCK`/page-size resolution; anchored `(ESTABLISHED)` lsof matching.
- Harness cleanup reaps children and escalates SIGINT → SIGKILL; child processes are spawned by absolute path so the
  harness works from any working directory.
- Log files are written by a single writer, preventing interleaved/truncated telemetry reads.
- The `thread_limit` telemetry metric is now live (emitted for `ThreadError`/`EAGAIN`).

## 0.1.0

- Initial release: asynchronous high-concurrency HTTP/HTTPS load-testing client, mock server, and orchestration harness
  with resource/telemetry monitoring.
