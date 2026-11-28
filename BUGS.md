# Defect Log

Document all historically encountered violations, network edge cases, or memory-leak profiles strictly referenced via an
alphanumeric BUG ID logically linked to its original Architectural Requirement (e.g. `REQ-NET-001`).

## Resolved

- **BUG-QUAL-001 (REQ-QUAL-002 / REQ-QUAL-003)** — CI was red: RuboCop reported offenses and `srb tc --typed strong`
  reported type errors. All lint offenses fixed and Sorbet made green (including a prism RBI shim); the CI gates now
  pass.
- **BUG-CLI-001 (REQ-CLI-023)** — No numeric validation existed; plausible inputs (`--max_concurrent_connections=0`,
  negative timings/jitter, malformed `--url`, non-numeric values) hung or crashed. `Config#validate` now fast-fails
  with a clean `Configuration Error`.
- **BUG-CLI-002 (REQ-CLI-017)** — Credentialed proxy URLs raised `URI::InvalidURIError`. Proxy entries are now parsed
  tolerantly.
- **BUG-CLI-003 (REQ-CLI-014)** — `--track_status_codes` silently required `--verbose`. Status tracking now uses an
  always-on log channel.
- **BUG-NET-001 (REQ-NET-002)** — The `thread_limit` telemetry metric counted a token no code emitted.
  `ThreadError`/`EAGAIN` are now classified as `ERROR_THREADLIMIT`.
- **BUG-SRV-001 (REQ-SRV-002)** — The harness redirect and the client Logger wrote the same log files concurrently,
  corrupting telemetry reads. The Logger is now the sole writer of `client.log`/`client.err`.
- **BUG-NET-002 (REQ-NET-003)** — With `--url`, `--reopen_closed_connections` and a finite `--http_loader_timeout`,
  the harness aborted a healthy run with `EXTERNAL SERVER DISCONNECTED!`: one sample without a connection, taken
  between the closing and the reopening of the connections, was terminal. A disconnect now takes two samples in a row,
  and is never reported while the client reopens closed connections.
- **BUG-NET-003 (REQ-NET-004)** — The harness stopped silently when a child process exited, whether the client had
  finished its run or a process had crashed. It now reaps the child and reports its role and exit status.
- **BUG-CLI-004 (REQ-CLI-025)** — The client accepted any TLS certificate (`VERIFY_NONE`) for every HTTPS target,
  external ones included. It now verifies the certificate of `--url` targets unless `--insecure` is given.
- **BUG-SRV-002 (REQ-SRV-003)** — The mock server, which the harness starts by itself, listened on every IPv4
  interface. It now listens on the loopback interface unless `http_loader server --bind=ADDRESS` names another one.
- **BUG-NET-004 (REQ-NET-001 / REQ-CLI-002)** — A keep-alive ping that came more than 2 seconds after the previous
  request reopened the TCP connection: `Net::HTTP` closes a connection idle for longer than its `keep_alive_timeout`
  (default 2 s) and connects again, so with the default `--ping_period=5` most pings replaced the connection instead
  of keeping it alive. The client now sets that timeout to the longest interval the jitter allows between two
  requests plus 60 seconds, and every ping goes over the connection opened at the start.
- **BUG-CLI-005 (REQ-CLI-017)** — `--proxy_pool` had no effect: `Net::HTTP` ignores a proxy address while it takes
  its proxy from the environment, so the client connected to the target directly, or through the proxy of
  `http_proxy`. The client now turns the environment proxies off; connection `i` goes through proxy
  `i modulo the proxy count`, and directly without the flag.
- **BUG-NET-005 (REQ-NET-002)** — The harness counted the error tokens the previous run left in `logs/client.err`:
  it read the file before the new client had emptied it, and kept the counts, so the `BOTTLENECK ACTIVE` line and the
  `errors` of `--export_json` of a clean run reported the errors of the run before it. The harness now empties
  `client.log` and `client.err` before it starts the client.

See `CHANGELOG.md` for the full list of fixes.

_No currently active unresolved defects._
