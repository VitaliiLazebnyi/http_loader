# http_loader: Keep-Alive Connection Load Testing Harness

`http_loader` is a Ruby command-line tool that opens many HTTP or HTTPS keep-alive connections to a target and holds
them, while a harness prints how many connections are established and what the client and server processes cost in
CPU, memory and threads. The client runs every connection as a fiber of the [`async`](https://github.com/socketry/async)
gem inside one process, so the number of connections is not tied to the number of OS threads: in the runs made for
this README each process had 2 threads at 20 and at 2,000 connections.

The tool measures concurrency (how many connections stay open), not throughput. By default every connection sends a
`HEAD` request about every 5 seconds; `--no-ping` keeps the connections silent. `PERFORMANCE_REPORT.md` holds an
older set of measurements up to 15,000 connections.

---

## Why & When to Use This Gem?

Use `http_loader` when the question is "how many open connections does this endpoint, proxy or host accept, and what
does each one cost", not "how many requests per second".

### Core Use Cases

1.  **Idle keep-alive capacity**: Open N connections to a server and watch whether all of them are established and
    stay established. The client speaks plain HTTP/1.1 requests (`GET`, `HEAD`) only; it has no WebSocket or
    Server-Sent Events support.
2.  **Operating-system limits**: The harness counts the `EMFILE` (file descriptors), `EADDRNOTAVAIL` (local ports or
    addresses) and thread-limit errors of the client and prints them next to the table.
3.  **Idle timeouts of load balancers and gateways**: With `--url` and `--no-ping` the client never closes a
    connection itself, so the moment the connection count falls is the moment the other side closed them.
4.  **Slowloris simulation**: `--slowloris_delay` sends the request headers one byte at a time and never finishes
    them, to see how a server copes with connections that stay half-open.

---

## Technical Dependencies

### Strict Requirements

- **Ruby 3.3 or newer** (the gemspec requires `>= 3.3`). CI runs the suite on 3.3.13, 3.4.12 and 4.0.10; development
  uses 4.0.10 (`.ruby-version`).
- **Runtime gems**: `async`, `async-http`, `falcon`, `rack`, `rackup`, `sorbet-runtime`.
- The harness reads process statistics from `/proc` on Linux and from `ps` and `lsof` elsewhere (macOS).

**Installation** Install the gem, which provides the `http_loader` executable:

```bash
gem install http_loader
```

Or add it to your project via Bundler:

```bash
bundle add http_loader
```

From a checkout of this repository, run `bundle install` and then `bundle exec bin/http_loader`.

---

## Architecture Components

One executable has three subcommands. The harness starts the other two as child processes.

### 1. `http_loader harness` (The Orchestrator)

The harness raises its own soft file-descriptor limit (`setrlimit`, inherited by its children), starts the server
(unless `--url` is given) and the client, and then prints one table row every two seconds until the run ends (see
[How a Run Ends](#4-how-a-run-ends)). The standard output and error of the children go to log files (see
[Log files](#log-files)).

### 2. `http_loader server` (The Local Endpoint)

A [Falcon](https://github.com/socketry/falcon) server that answers every request with `200 OK` and the 2-byte
`text/plain` body `OK`. With `--https` it serves TLS with a self-signed certificate (`CN=localhost`) that it generates
at every start.

The server listens on the loopback interface only (`127.0.0.1`, port `8080`, or `8443` with `--https`), so nothing
outside the host can reach it. That is also how the harness starts it. To let load generators on other hosts connect,
start it yourself on another address: `http_loader server --bind=0.0.0.0` listens on every IPv4 interface. It answers
anyone who can reach that address, without authentication, so bind it only to a network you trust.

### 3. `http_loader client` (The Asynchronous Initiator)

The client opens every connection with `Net::HTTP.start` inside an `Async` fiber, sends one `GET`, and then keeps the
connection until `--http_loader_timeout` expires or a request fails. Between requests the fiber sleeps. A close by
the target does not end the connection by itself: the next ping is sent over a new TCP connection, without a log
line, and with `--no-ping` the client does not notice the close at all (see `--[no-]ping`). A connection that ends
is not opened again unless `--reopen_closed_connections` is given; when every connection has ended, the client
exits with status 0, also when all of them failed (the errors are in `client.err`). Once it has started every
connection, the client prints `[Client] Every connection has been started.`

---

## Detailed Command-Line Parameters

**Syntax:** `http_loader harness [FLAGS...]`, `http_loader client [FLAGS...]` and
`http_loader server [--https] [--bind=ADDRESS]`. Every subcommand prints its flags with `--help`. An invalid flag or
value prints `Configuration Error: ...` and exits with status 1.

The harness accepts every client flag and passes its whole command line on to the client. The harness itself only
checks `--connections_count`, `--target_duration` and the entries of `--proxy_pool`; an invalid value of another
flag makes the client exit, which the harness reports as `CLIENT PROCESS DIED` (the reason is in
`client.stderr.log`).

Flags of the harness and the client:

- `--connections_count=` (Integer): The number of connections the client opens. Defaults to `1000`. Must be at
  least 1.
- `--https` (Flag): Without `--url`, the harness starts the local server with TLS on port `8443` and the client
  connects to `https://localhost:8443`. The certificate of the local server is self-signed, so the client does not
  verify it (`VERIFY_NONE`). With `--url` the flag has no effect: the scheme of each URL decides.
- `--url=` (String): One or more comma-separated target URLs (e.g. `--url=https://site1.com,https://site2.com`). The
  harness then starts no local server, and connection number `i` goes to URL number `i modulo the URL count`. The TLS
  certificate of every `https://` target is verified (`VERIFY_PEER`, including the host name): a connection to a
  target with an expired, self-signed or mismatched certificate fails, and the failure is logged to `client.err`.
- `--insecure` (Flag): Skips the TLS certificate verification of the `--url` targets, for targets with a
  self-signed or otherwise unverifiable certificate (including `--url=https://localhost:8443`, the local server
  addressed as an external target). The client then accepts any certificate, so a failed or intercepted TLS setup
  goes unnoticed.
- `--verbose` (Flag): Logs the start of the run and the opening, timeout and closing of every connection to
  `client.log`.
- `--[no-]ping` (Flag): On by default: every connection sends a `HEAD` request every `--ping_period` seconds. With
  `--no-ping` a connection sends nothing after its first `GET`. As long as the target keeps the connection open,
  every ping goes over the TCP connection that was opened at the start: the client keeps an idle connection for the
  longest interval the jitter allows between two requests, plus 60 seconds, before it would replace it. When the
  target has closed the connection (an idle timeout, or `Connection: close` in its answer), `Net::HTTP` opens a new
  one for the next ping. The client neither logs nor counts that: `Real Conns` stays up and `client.err` stays
  empty. To measure how long a target keeps an idle connection, use `--no-ping`.
- `--ping_period=` (Float): Seconds between two pings of a connection, before jitter. Defaults to `5.0`. Must be
  greater than 0.
- `--http_loader_timeout=` (Float): Seconds after which the client closes a connection, counted from the moment the
  connection was started. Defaults to `0`: never.
- `--bind_ips=` (String): Comma-separated local IP addresses to connect from (e.g. `127.0.0.1,127.0.0.2`).
  Connection number `i` uses address number `i modulo the address count`. An address the host does not have fails
  with `EADDRNOTAVAIL`.
- `--proxy_pool=` (String): Comma-separated HTTP proxies, each `[http://][user[:password]@]host[:port]` (e.g.
  `http://proxy1:8080,http://user:pass@proxy2:8080,[::1]:3128`; the port defaults to 80). Connection number `i`
  goes through proxy number `i modulo the proxy count`, and none goes to the target directly. A request to an
  `http://` target is sent to the proxy with the full URL; for an `https://` target `Net::HTTP` asks the proxy for a
  `CONNECT` tunnel to the host name of the target, which the proxy resolves (the tunnel request is tested, a
  complete TLS session through a proxy is not). Credentials are sent as `Proxy-Authorization: Basic`. Every entry
  is read as a URI: a user name or password that contains `@`, `:`, `/` or `%` must be percent-encoded
  (`p%40ss` for `p@ss`). The client and the harness check every entry before anything is started; an entry that
  is not a URI, has no host, has a port outside 1 to 65535 or names another scheme (`https://`, `socks5://`: only
  plain HTTP proxies are supported) ends the command with a `Configuration Error` that names the entry with its
  password replaced by `***`, and exit status 1. Proxy passwords are not written to any log. Without this flag
  every connection goes to the target directly: the `http_proxy` environment variable is not used.
- `--headers=` (String, repeatable): One `Key: Value` header added to every request. Repeat the flag for every
  header (`--headers="X-A: 1" --headers="X-B: 2"`); a value may contain commas. An entry without a colon, with an
  empty name or with a line break is skipped with a warning.
- `--slowloris_delay=` (Float): Seconds between two bytes in Slowloris mode. Defaults to `0`: off. With a positive
  value the client sends the request line and headers one byte at a time, never completes them, and then keeps
  sending one random letter per delay until `--http_loader_timeout`. Pings and `--qps_per_connection` do not apply
  in this mode.
- `--qps_per_connection=` (Integer): Each connection sends a `GET` every `1 / RATE` seconds (before jitter) instead
  of pings, whatever `--[no-]ping` says. Defaults to `0`: off.
- `--connections_per_second=` (Integer): The client waits `1 / RATE` seconds between starting two connections.
  Defaults to `0`: all connections start at once.
- `--ramp_up=` (Float): Spreads the start of the connections evenly over this many seconds. Takes precedence over
  `--connections_per_second`. Defaults to `0`.
- `--max_concurrent_connections=` (Integer): The number of connections that may be open at the same time; the rest
  wait for a free slot. On the command line it defaults to `--connections_count`; a `Client::Config` built in Ruby
  defaults to `1000`. Must be at least 1. The client warns when it is lower than `--connections_count`.
- `--reopen_closed_connections` (Flag): After a connection ends, for any reason, the client waits
  `--reopen_interval` and opens it again, without end. With this flag the harness never reports an external server
  as disconnected: the client has no connection between a close and the reopening, and the run goes on until
  `--target_duration`, Ctrl+C or the exit of the client.
- `--reopen_interval=` (Float): Seconds to wait before a connection is opened again, before jitter. Defaults to
  `5.0`.
- `--read_timeout=` (Float): Seconds the client waits for a response (`Net::HTTP#read_timeout`). A request that
  takes longer ends the connection with `Net::ReadTimeout` in `client.err`. Defaults to `0`: no timeout.
- `--user_agent=` (String): The `User-Agent` header. Defaults to `Keep-Alive Test`.
- `--jitter=` (Float): Randomizes the ping, QPS, reopen and Slowloris intervals: each one is drawn uniformly from
  `interval ± interval × jitter` and never below 0. **Defaults to `1.0` (±100%), so a `--ping_period=5` ping comes
  anywhere between 0 and 10 seconds after the previous one;** pass `--jitter=0` for exact intervals. It does not
  affect `--connections_per_second` and `--ramp_up`.
- `--track_status_codes` (Flag): Logs `Upstream returned HTTP <code>` to `client.log` when a ping or QPS request is
  answered with anything other than 2xx or 3xx. With or without this flag, such an answer ends the connection. The
  answer to the first `GET` is not checked.

Flags of the harness only (the client accepts and ignores them):

- `--target_duration=` (Float): The harness stops the run after this many seconds; it checks every two seconds.
  Defaults to `0`: no limit.
- `--export_json=` (String): At the end of the run the harness writes a JSON report to this file (relative to the
  current directory):

```json
{
  "peak_connections": 5,
  "test_duration_seconds": 12.18,
  "errors": { "emfile": 0, "eaddrnotavail": 0, "thread_limit": 0 }
}
```

Flags of the server: `--https` (serve TLS on `8443` instead of plain HTTP on `8080`) and `--bind=ADDRESS` (one IPv4 or
IPv6 address to listen on; defaults to `127.0.0.1`; a network such as `127.0.0.1/8` or a bracketed `[::1]` is a
`Configuration Error`).

### Log files

All log files are in the `logs/` directory of the `http_loader` installation (the checkout, or the directory of the
installed gem), not in the current directory:

- `client.log`: the `--verbose` events and the `--track_status_codes` lines;
- `client.err`: one line per failed connection, starting with `ERROR_EMFILE`, `ERROR_EADDRNOTAVAIL`,
  `ERROR_THREADLIMIT` or `ERROR_OTHER`;
- `client.stdout.log`, `client.stderr.log`, `server.log`, `server.err`: the output of the processes the harness
  started.

The client empties `client.log` and `client.err` when it starts, and the harness empties them before it starts the
client, so the errors the harness counts are those of the current run, as long as one run at a time uses the
installation. The log directory is the same for every run: a second harness or client started from the same
installation while the first is still running empties and then shares these files, and each harness counts the
errors of both clients.

---

## Execution Scenarios & Code Examples

### Scenario 1: Plaintext Connections to the Local Server

```bash
http_loader harness --connections_count=2000 --connections_per_second=200 --no-ping
```

> Starts `http_loader server` on HTTP port `8080` and opens 2,000 silent connections to it, 200 per second. Add
> `--target_duration=60` to stop after a minute; otherwise stop with Ctrl+C.

### Scenario 2: TLS Connections to the Local Server

The same, with TLS between the client and the local server (TLS 1.3 in the run made for this README):

```bash
http_loader harness --connections_count=1000 --https
```

> Starts `http_loader server` on HTTPS port `8443`.

### Scenario 3: External Endpoint Durability Testing

Opens connections to a server you name, to find out when that server closes them:

```bash
http_loader harness --connections_count=5 --no-ping --url="https://example.com"
```

> Starts no `http_loader server`. The server columns of the table read `EXTERNAL`, and `Real Conns` counts the
> connections of the client. When the target has closed every connection, the harness stops (see
> [External Connection Timeouts](#3-external-connection-timeouts-keep-alive-death)).

### Scenario 4: Automated Orchestrator Scripts (Executors)

The harness is an ordinary process, so a script can start it, stop it with `SIGINT` and read its output.

#### Example A: Protocol Dual-Testing (HTTP -> HTTPS)

Runs the harness for 5 seconds over HTTP and then for 5 seconds over HTTPS:

```ruby
require 'fileutils'
# test_protocols.rb

puts 'Starting HTTP burst...'
pid1 = spawn('http_loader harness --connections_count=10', out: 'http.log', err: 'http.err')
sleep 5
Process.kill('INT', pid1)
Process.wait(pid1)

puts 'Starting HTTPS burst...'
pid2 = spawn('http_loader harness --connections_count=10 --https', out: 'https.log', err: 'https.err')
sleep 5
Process.kill('INT', pid2)
Process.wait(pid2)
```

#### Example B: External Durability Tracking

Starts the harness against an external target and reports how long it took until a table row showed 0 connections:

```ruby
require 'fileutils'
# test_endurance.rb

start_time = Time.now
pid = spawn(
  "http_loader harness --connections_count=5 --url='https://example.com'",
  out: 'monitor.log',
  err: 'monitor.err'
)
# Wait for the first connections.
sleep 10

loop do
  # Read the table rows printed so far.
  lines = begin
    File.read('monitor.log')
  rescue StandardError
    ''
  end.split("\n").grep(/^\d{2}:\d{2}:\d{2}/)
  if lines.any? && Integer(lines.last.split('|')[1], 10).zero?
    puts "Server disconnected actively after #{(Time.now - start_time).round(2)} seconds."
    break
  else
    nil
  end
  sleep 4
end

Process.kill('INT', pid)
```

---

## Telemetry Metrics Explained

The harness prints one row every two seconds. Its columns:

- **Time (UTC)**: The time of the sample, `HH:MM:SS` in UTC.
- **Real Conns (Real Connections)**: The number of TCP sockets of the `client` process in the ESTABLISHED state.
  - **Linux**: the socket file descriptors in `/proc/<PID>/fd/` whose inode is listed as ESTABLISHED in
    `/proc/<PID>/net/tcp` or `tcp6`.
  - **macOS**: the lines of `lsof -p <CLIENT_PID> -n -P` that contain `(ESTABLISHED)`.
- **Srv CPU/Thrds**, **Cli CPU/Thrds**: The CPU usage in percent and the thread count of the process. On Linux the
  CPU figure is the usage since the previous sample; elsewhere it is the `%cpu` of `ps`, an average that decays over
  the life of the process.
- **Srv Mem**, **Cli Mem**: The resident memory (RSS) of the process.
- **Srv Mem/Conn**, **Cli Mem/Conn**: The whole RSS of the process divided by its own established connections. It
  includes the memory the process needs without any connection (about 50 MB each in the runs for this README), so
  it is far above the cost of one more connection when there are few connections. `N/A` means no connection.

With `--url` the three server columns read `EXTERNAL`. When the client log contains OS-limit errors, a line such as
`=> BOTTLENECK ACTIVE: [OS FDs Limit: 184 EMFILE]` follows the row; the counts are totals since the start.

---

## Hardware Limitations & Known Insights

The limits below come from the operating system, not from `http_loader`. The numbers were read on one machine (macOS
27.2, Apple silicon); check your own with the commands given.

### Limitations Observed

#### 1. Ephemeral Port Starvation (`EADDRNOTAVAIL`)

- **The Error:** `=> BOTTLENECK ACTIVE: [OS Ports Limit: 21 EADDRNOTAVAIL]`
- **The Insight:** Every connection from one local address to one target address and port needs its own local port.
  macOS hands out the ports from `net.inet.ip.portrange.first` to `net.inet.ip.portrange.last` (`49152` to `65535`,
  that is 16,384 ports, on the test machine), so one local address cannot hold more connections than that to
  `127.0.0.1:8080`.
- **Reconnecting makes it worse:** A closed connection keeps its local port for a while (the TCP `TIME_WAIT`
  state). A run that closes and reopens connections quickly, with `--reopen_closed_connections` and a short
  `--http_loader_timeout`, therefore uses up the ports with far fewer connections open.
- **The Solution:** Add more local addresses and spread the connections over them. On macOS:

```bash
sudo ifconfig lo0 alias 127.0.0.2 up
sudo ifconfig lo0 alias 127.0.0.3 up
```

Then pass `--bind_ips=127.0.0.1,127.0.0.2,127.0.0.3`.

#### 2. File Descriptor Limits (`EMFILE`)

- **The Error:** `=> BOTTLENECK ACTIVE: [OS FDs Limit: 184 EMFILE]`
- **The Insight:** Every connection is one file descriptor in the client and one in the server. The harness and the
  client raise their soft limit to `--connections_count + 1024`, but not above the hard limit of the process
  (`ulimit -Hn`); the server inherits the limit of the harness. When the limit cannot be changed they print
  `Warning: Could not set RLIMIT_NOFILE automatically.` The example above is from a run of 400 connections under a
  hard limit of 200: 191 connections were established and the client logged 184 `EMFILE` errors.
- **The Solution:** Raise the hard limit of the shell and, on macOS, the kernel limits (read them with
  `sysctl kern.maxfiles kern.maxfilesperproc`) before the run:

```bash
sudo sysctl -w kern.maxfiles=1000000
sudo sysctl -w kern.maxfilesperproc=1000000
ulimit -n 250000
```

#### 3. External Connection Timeouts (Keep-Alive Death)

- **The Behavior:** Servers, load balancers and firewalls close a connection that has been idle for too long.
- **The Insight:** With `--no-ping` and without `--http_loader_timeout` the client never closes a connection
  itself, so a falling `Real Conns` means the other side closed it.
- **The Automation:** The harness samples the established connections of the client every two seconds and tracks
  their peak. Once connections were established and two samples in a row then find none (lapsing from `5` back down
  to `0` and staying there), the harness prints the row of the table and the warning below, and stops. One sample
  without a connection is not enough, and with `--reopen_closed_connections` the check is off (see that flag). The
  check also waits until the client has started every connection (the client says so in `client.stdout.log`): with
  `--ramp_up`, `--connections_per_second` or `--max_concurrent_connections` and a short `--http_loader_timeout`,
  the client has no connection between two of them and nothing is wrong. The `Time (UTC)` column of the table gives
  how long the connections survived.

```text
[Harness] ⚠️ EXTERNAL SERVER DISCONNECTED!
```

#### 4. How a Run Ends

The harness stops at `--target_duration`, on Ctrl+C, on the disconnect of the external server (above), or when one of
its processes exits. It then says which process exited and how, in the words of its exit status:

```text
[Harness] Client finished its run (pid 4242 exit 0).
[Harness] ⚠️ CLIENT PROCESS DIED (pid 4242 exit 1)!
[Harness] ⚠️ SERVER PROCESS DIED (pid 4241 SIGKILL (signal 9))!
```

The first line is the end of a run without `--reopen_closed_connections` in which every connection ended: each one
reached `--http_loader_timeout` or failed (`client.err` lists the failures), and the client exited with status 0.
The other two are failures; `client.stderr.log` and `server.err` say why. The exit status of the harness itself is
0 in all three cases.

### Memory and CPU

`PERFORMANCE_REPORT.md` charts memory and CPU for 1 to 15,000 connections, over HTTP and HTTPS, as measured with an
earlier version. The runs made for this README (Ruby 4.0.9, macOS 27.2, a machine busy with other work) add only
these observations:

- With 5 to 20 connections the server and the client each used 50 to 55 MB of resident memory, over HTTP and HTTPS.
- 2,000 connections with `--no-ping` over HTTP stayed established for the whole 30-second run without an error; the
  server used 188 MB and the client 193 MB, and `ps` reported 7 to 8% CPU for the client and 0% for the server.
- Runs of 10,000 connections did not reach their count on that machine (the client logged failed `connect` calls),
  so this README makes no statement about larger counts.

Measure on the host and against the target you care about; the figures depend on both.

---

## Network Diagnostics & Local Telemetry

Commands of the operating system that show what the connections are doing. `lsof` and `nettop` were run on macOS for
this README; the `netstat`, `ss` and `tcpdump` commands were not.

### 1. Diagnosing Local Ports & Connection Status

```bash
# Is the server listening on port 8080, and on which address?
lsof -nP -iTCP:8080 -sTCP:LISTEN
# The established connections on port 8080 (both ends are listed when client and server are local):
lsof -nP -iTCP:8080 -sTCP:ESTABLISHED
```

`-n` and `-P` keep `lsof` from looking up host and service names, which can be slow.

### 2. Checking Ephemeral Port Busyness (TIME_WAIT Exhaustion)

```bash
# The number of sockets in TIME_WAIT:
netstat -an | grep -c TIME_WAIT
```

### 3. Monitoring Raw Connection Traffic

```bash
# macOS: state and byte counters of every TCP connection, per process:
nettop -m tcp -J state,bytes_in,bytes_out

# Linux: the TCP connections to or from port 8080:
ss -tn '( sport = :8080 or dport = :8080 )'
```

### 4. Intercepting Payload Data (Packet Sniffing)

The plain HTTP traffic on port `8080` (the `GET` and `HEAD` requests of the client and the `200 OK` replies of the
server) can be read with `tcpdump`:

```bash
# Print the packets on the loopback interface, port 8080, as ASCII (lo0 on macOS, lo on Linux):
sudo tcpdump -i lo0 port 8080 -A
```

The traffic on port `8443` is encrypted, so `tcpdump` shows no requests there.

---

## Development & Quality Gates

Every gate below runs in CI (each workflow ends with a warning gate that fails on any warning or deprecation in the
logs) and can be run locally:

```bash
bundle exec rake        # spec (100% line+branch), rubocop, suppressions, sorbet, yard, reek, flay, flog, debride, audit
bundle exec rake mutant # mutation testing: every mutant must be killed (run on Ruby 3.3.x)
bundle exec rake outdated
script/lint.sh          # the linters and scanners of the files that are not Ruby
```

| Gate                 | Tool                                                                                         |
| -------------------- | -------------------------------------------------------------------------------------------- |
| Tests + coverage     | RSpec + SimpleCov (100% line **and** branch, no skipped/pending/focused examples)            |
| Lint                 | RuboCop with every plugin, no todo file, no inline directives                                |
| Suppression scan     | `script/forbidden_suppressions.sh` (no `rubocop:disable`, `:nocov:`, `nosec`, `T.unsafe`, …) |
| Types                | Sorbet `srb tc` against Tapioca-generated RBIs; `lib/` is `# typed: strong`                  |
| Docs                 | YARD (100% documented)                                                                       |
| Smells / duplication | Reek (default configuration), Flay (mass 16, score 0), Flog (at most 20 per method), Debride |
| Dependencies         | bundler-audit, OSV-Scanner, `npm audit` (low), outdated gate (`script/outdated_holds.yml`)   |
| Mutation             | Mutant — every mutant killed (`.mutant.yml`)                                                 |
| Workflows / shell    | actionlint, zizmor, ShellCheck, shfmt                                                        |
| Other files          | yamllint, markdownlint, typos, Taplo, editorconfig-checker                                   |
| Secrets              | gitleaks (full history)                                                                      |
| Container            | hadolint + Trivy image scan (fail on any fixable vulnerability of any severity)              |

Install the pre-commit hook with `git config core.hooksPath .githooks`. See [CONTRIBUTING.md](CONTRIBUTING.md) for the
full rules.

### Docker

A `Dockerfile` (the `ruby:4.0.10` image, pinned by digest) and `docker-compose.yml` run the gates on Linux, including
the `/proc` resource-monitoring paths that macOS does not have:

```bash
docker compose run --build --rm ci     # bundle exec rake
docker compose run --build --rm test   # rspec only
```
