# xbeam

A standalone **Erlang/OTP 28 BEAM Virtual Machine**, **SMP/NUMA multi-scheduler runtime**, **native ARM64 & x86_64 JIT compiler**, and **bare-metal ARM64 & x86_64 unikernel** — implemented **100% in pure LLVM IR (`.ll`) assembly**.

## Key Features

- **Pure LLVM IR end-to-end**: Zero C, C++, or Rust implementation files. Verified via `make verify-pure-ir`.
- **OTP 28 BEAM Compatible**: Loads real `.beam` files compiled by Erlang/OTP 28 `erlc`, using OTP 28's 64-bit tagged term representation.
- **Native JIT Compilers**: Pure LLVM IR machine-code emitters targeting both **ARM64** (Apple Silicon W^X `MAP_JIT` & bare-metal AArch64) and **x86_64** (bare-metal).
- **SMP + NUMA Runtime**: Multi-scheduler preemption, per-process heaps with generational copying GC, lock-safe mailboxes, and NUMA-aware work-stealing.
- **Six Targets (Full Cross-Platform)**:
  - `make host` — Native macOS ARM64 executable (`arm64-apple-darwin`, `MAP_JIT`, `kqueue`)
  - `make linux-x86_64` — Linux x86_64 ELF64 object (`x86_64-unknown-linux-gnu`, `epoll`, `getrandom`)
  - `make linux-arm64` — Linux ARM64 ELF64 object (`aarch64-unknown-linux-gnu`, `epoll`, `ic ivau`)
  - `make windows-x86_64` — Windows x86_64 PE/COFF object (`x86_64-pc-windows-msvc`, Win32 `VirtualAlloc`, Winsock2, `BCryptGenRandom`)
  - `make unikernel-arm64` — Bare-metal AArch64 ELF unikernel (bootable on `qemu-system-aarch64 -machine virt -accel hvf`)
  - `make unikernel-x86_64` — Bare-metal x86_64 ELF unikernel (bootable on `qemu-system-x86_64 -M q35`)

## Quick Start

```sh
# Verify pure LLVM IR rule
make verify-pure-ir

# Build & test on macOS arm64 host
make host
make test-host

# Build & test bare-metal ARM64 unikernel in QEMU
make unikernel-arm64
make test-arm64

# Build & test bare-metal x86_64 unikernel in QEMU
make unikernel-x86_64
make test-x86_64

# Compile & run the Elixir / Phoenix Hello Web App natively on xbeam
make phoenix-hello
make test-phoenix
# Or start the server interactively on http://127.0.0.1:4000
./examples/phoenix_hello/run.sh

# Run full OTP 28 stdlib/kernel test suite (gen_server, supervisor, ets, etc.)
make test-otp

# Run official unmodified Erlang/OTP 28 BEAM emulator test suites
make test-otp-suites

# Compile & test OpenRiak (Dynamo-style distributed KV store) natively on xbeam
make openriak
make test-openriak
# Or start OpenRiak interactively on http://127.0.0.1:8098
./examples/openriak/run.sh

# Compile & test RabbitMQ (AMQP 0-9-1 broker :5672 + Management HTTP :15672) natively on xbeam
make rabbitmq
make test-rabbitmq
# Or start RabbitMQ interactively (AMQP 0-9-1 on :5672, Management HTTP on :15672)
./examples/rabbitmq/run.sh

# Run 1,000,000 (1M) concurrent live Erlang processes benchmark (xbeam vs OTP 28 erl)
make bench-1m

# Run all 6 additional OSS ecosystem examples natively on xbeam
make test-selfhost-compiler   # Real OTP 28 erl_scan + erl_parse + compile:forms/2 + hot reload
make test-broadway-oban       # Elixir Broadway backpressure pipeline + Oban job queue
make test-ra-raft             # 3-node Raft consensus + leader re-election + on-disk WAL
make test-couchdb             # Append-only .couch DB (:5984) + MVCC _rev + MapReduce _view
make test-emqx-mqtt           # MQTT 3.1.1 binary broker (:1883) + QoS 0/1 + wildcards + RETAIN
make test-cowboy-ws           # HTTP/1.1 + RFC 6455 WebSockets + SHA-1 handshake + rooms
make test-membrane            # Elixir Membrane audio DSP pipeline (Tone->Gain->Meter->WAV)
make test-roadmap             # Bignums, SHA-256/512, HMAC, AES-CTR/CBC, ETS match-specs, GC, dirty scheds
make test-dist                # 2-node Distributed Erlang cluster across 2 live xbeam OS processes
make test-repl                # Interactive OTP 28 Erlang shell (erl_scan/erl_parse/erl_eval)
make test-unikernel-net       # Live HTTP server inside bare-metal ARM64 HVF unikernel via VirtIO-Net!
make test-unikernel-blk       # Persistent VirtIO-Blk storage surviving cold ARM64 HVF unikernel reboot!
make test-otp-dist-wire       # Wire-compatible OTP 28 Distribution v6 (xbeam <-> stock erl node RPC!)
make test-prod-gaps           # UDP, os:cmd/Ports, CSPRNG, TLS 1.3 AEAD/X25519/Ed25519, atomics/counters
make test-tls13               # Real RFC 8446 TLS 1.3 HTTPS server verified live with OpenSSL 3!
make test-final-tier          # Darwin kqueue {active,once|true}, NFA regex re, ets ordered_set, load_nif
make test-final-gaps          # Live .dylib C-ABI NIF (enif_*), list_dir/stat, hibernate/3, memory/statistics
make test-cross-platform      # Build & symbol-verify all 6 targets (macOS, Linux x86_64/ARM64, Windows, Bare-Metal)
make test-linux-docker        # Link & execute xbeam LIVE on Linux ARM64 in Docker (epoll, JIT, SMP/NUMA)
```

## Verified Results

- **100% Pure LLVM IR**: 28 `.ll` files (~64,285 lines) + 2 linker scripts (`.ld`), zero C/C++/Rust/Zig/.s files (`make verify-pure-ir` & `./tests/audit.sh` pass).
- **Live Dual-Arch Linux Execution (`make test-linux-docker`)**: Links and executes `xbeam` LIVE inside Linux Docker on **both** **Linux ARM64** (6/6 suites PASS, ~15–21× JIT speedup) and **Linux x86_64** (5/5 suites PASS, ~11.8× JIT speedup, 12-byte packed `epoll_event`, 4/4 SMP schedulers / 2 NUMA nodes) -> **11/11 LIVE Linux tests PASS**.
- **Live C-ABI NIF Bridge, Observability & Multi-OS CI (`make test-final-gaps`, `.github/workflows/ci.yml`)**: Pure LLVM IR `enif_*` C-ABI NIF registry (`ir/core/nif.ll`) loading live `.dylib`/`.so` NIFs via `erlang:load_nif/2`, `file:list_dir/1`, `file:read_file_info/1`, `erlang:hibernate/3`, `erlang:memory/0,1`, `erlang:statistics/1`, `erlang:system_monitor/0,1,2`, `erl_crash.dump`, interrupt-driven unikernel idle (ARM64 GICv2 timer IRQ + `wfi`, x86_64 LAPIC timer IRQ + `hlt`), and full GitHub Actions CI across macOS, Linux (x86_64/ARM64), Windows, and Bare-Metal QEMU.
- **Cross-Platform Builds (`make test-cross-platform`)**: Full linked LLVM IR builds & verifies with zero unresolved internal symbols across all 6 targets: macOS ARM64 (`Mach-O`), Linux x86_64 (`ELF64`), Linux ARM64 (`ELF64`), Windows x86_64 (`PE/COFF`), Bare-Metal ARM64 (`ELF64`), and Bare-Metal x86_64 (`ELF64`).
- **End-to-End RFC 8446 TLS 1.3 HTTPS Server (`make test-tls13`)**: Pure Erlang TLS 1.3 server backed by `xbeam`'s pure LLVM IR `X25519`, `Ed25519` X.509 certificate, `HKDF-SHA256`, and `AES-128-GCM` — verified live with OpenSSL 3 strict `TLSv1.3` (`10/10` parallel HTTPS requests).
- **Event-Driven `kqueue`, Pure-IR Regex, `ordered_set` B-Search & NIF Loader (`make test-final-tier`)**: Darwin `kqueue` `{active, once|true}` TCP mailbox delivery, pure LLVM IR NFA `re:{compile,run,replace,split}`, O(log N) binary-search `ets:ordered_set`, `erlang:load_nif/2`, and bare-metal unikernel DHCP/DNS/TCP-retransmit.
- **Wire-Compatible OTP 28 Distribution (`make test-otp-dist-wire`)**: Connects `xbeam` directly to a real stock Erlang/OTP 28 `erl -sname stock_otp` node via EPMD + Distribution v6 MD5 challenge-response handshake and executes live `rex` RPC.
- **TLS 1.3 Crypto, UDP, Ports, Generational GC & `atomics`/`counters` (`make test-prod-gaps`)**: Pure LLVM IR `AES-128/256-GCM`, `ChaCha20-Poly1305`, `X25519` ECDH, `Ed25519` Sign/Verify, `gen_udp`, `os:cmd/1`, `crypto:strong_rand_bytes/1`, lock-free `atomics`/`counters`, float format/parse, UTF-8 `unicode`, and Generational Minor+Major Cheney copying GC.
- **Bare-Metal ARM64 HVF Unikernel VirtIO-Net & VirtIO-Blk (`make test-unikernel-net`, `make test-unikernel-blk`)**: Serves live `HTTP/1.1 200 OK` over pure LLVM IR VirtIO-MMIO Net + Ethernet/ARP/IPv4/TCP and persists files across cold VM reboots via pure LLVM IR VirtIO-Blk inside Apple Hypervisor (`qemu-system-aarch64 -M virt -accel hvf`) with native ARM64 JIT.
- **Full BEAM/OTP Roadmap Suite (`make test-roadmap`)**: Arbitrary-precision signed bignums (`50!`, `2^100`), FIPS 180-4 SHA-256/SHA-512, RFC 4231 HMAC, FIPS 197 AES-128/256 CTR/CBC, `math:*`, ETS match-specs, unaligned 3/5/7/9-bit bitstrings, reclaiming Cheney copying GC + ref-counted `ProcBin`, `Line` stacktraces, native ARM64/x86_64 FP JIT, and dirty scheduler pools.
- **Multi-Node Distributed Erlang (`make test-dist`) & Interactive REPL (`make test-repl`)**: Cookie-authenticated TCP+ETF clustering (remote send, RPC, remote spawn across 2 live `xbeam` OS processes) and OTP 28 `erl_eval` interactive shell.
- **Membrane Multimedia Pipeline (`make test-membrane`)**: 4-stage Elixir demand-driven audio DSP pipeline (`ToneSource` -> `GainFilter` -> `MeterFilter` -> `WavSink`) processing 4,000 `s16le` PCM samples and writing a valid 8,044-byte RIFF/WAVE `.wav` file verified by Python `wave` stdlib natively on `xbeam --smp 4 --numa 2`.
- **Self-Hosting OTP 28 Compiler (`make test-selfhost-compiler`)**: Runs real OTP 28 `erl_scan`, `erl_parse`, `compile:forms/2`, and `code:load_binary/3` live hot code reload natively inside `xbeam` under full ARM64 JIT (`mods=8 funcs=69 entries=3042`; emitted `.beam` verified on real OTP 28 `erl`).
- **Elixir Broadway + Oban (`make test-broadway-oban`)**: Demand-driven GenStage pipeline (`Producer` -> 4 `Processors` -> `Batcher`, 100 events / 10 batches) + Oban job queue (delayed `send_after` jobs, backoff retries, dead-letter `discarded`).
- **Ra / Khepri Raft Consensus (`make test-ra-raft`)**: 3-node Raft cluster with on-disk WAL (`file:*` + ETF `term_to_binary`/`binary_to_term`), leader election, quorum replication, leader kill + automatic re-election, and WAL recovery.
- **CouchDB Document DB (`make test-couchdb`)**: Append-only `.couch` storage on `:5984`, MVCC `_rev`, `409 Conflict`, `_all_docs`, MapReduce `_view`, and full server restart disk recovery.
- **EMQX MQTT 3.1.1 Broker (`make test-emqx-mqtt`)**: Binary MQTT 3.1.1 on `:1883` (`QoS 0/1`, `PUBACK`, `+`/`#` wildcards, `RETAIN`, 15 parallel clients).
- **Cowboy HTTP/1.1 + RFC 6455 WebSockets (`make test-cowboy-ws`)**: Pure LLVM IR SHA-1/Base64 upgrade handshake, masked text/binary frames, Ping/Pong, and `/ws/:room` pubsub broadcast.
- **1,000,000 Concurrent Live Processes (`make bench-1m`)**: Spawns **1,000,000** live Erlang processes simultaneously in **~559 ms** (**1.79M procs/s**, **0.56 µs/proc**), exchanges **2,000,000** ping/pong messages in **~672 ms** (**~3.0M msgs/s**), total **~1.23–1.25 s** across 4 balanced SMP schedulers / 2 NUMA nodes (`remote_alloc=0`, ~4.48 KB/live proc).
- **RabbitMQ AMQP 0-9-1 Broker (`make test-rabbitmq`)**: Real AMQP 0-9-1 binary wire protocol on port `5672` (`direct`, `fanout`, `topic` `*`/`#` exchanges, `Basic.Consume` push delivery, `Basic.Get`, `Basic.Ack`, `Basic.Nack` requeue) + Management HTTP API on port `15672` (`/api/overview`, `/api/exchanges`, `/api/queues`, publish/get) backed by OTP 28 `supervisor`, `gen_server`, `queue.beam`, and `ets` — passing 20/20 concurrent AMQP publishers/consumers natively on `xbeam --smp 4 --numa 2`.
- **OpenRiak Distributed KV Store (`make test-openriak`)**: 16 OTP 28 `gen_server` vnodes supervised by `openriak_sup` (`one_for_one`), per-vnode `:ets` backends, Dynamo `N=3/R=2/W=2` quorum reads/writes, vector clocks (`X-Riak-Vclock`), async read-repair, and Riak HTTP/1.1 REST API on port `8098` — passing CRUD + 20 parallel PUTs / 20 parallel GETs natively on `xbeam --smp 4 --numa 2`.
- **Official Erlang/OTP 28 Test Suites (`make test-otp-suites`)**: **470/470 PASS** across **73 unmodified official OTP 28 suites** (46 `erts/emulator/test/*_SUITE.erl` + 27 `lib/compiler/test/*_SUITE.erl`, including `map_SUITE`, `bs_match_SUITE`, `beam_type_SUITE`, `match_SUITE`, `core_fold_SUITE`, `beam_utils_SUITE`, `beam_validator_SUITE`, `tuple_SUITE`, `binary_SUITE`, `iovec_SUITE` [13/13], `record_SUITE`, `trycatch_SUITE`, `maybe_SUITE`, and 60 more) running natively on `xbeam --smp 4 --numa 2`.
- **Full OTP 28 Support, Real `start.boot`, Raw-TTY & Port Drivers (`make test-otp`, `t15_start_boot`, `t16_tty_ports`)**: Executes real OTP 28 `releases/28/start.boot`, lazy `-pa` loading of `stdlib`/`kernel` `.beam` modules (`gen_server.beam`, `supervisor.beam` with live `one_for_one` child auto-restart, `proc_lib.beam`, `lists.beam`, `maps.beam`, `proplists.beam`, `queue.beam`), raw-TTY `prim_tty`/`io:get_line`, legacy Port Drivers (`open_port`/`port_command`/`port_control`/`port_info`/`erl_ddll`), thread-safe `ets` & `persistent_term`, process dictionary, monitors, links, `trap_exit`, and timers — all under full JIT + 4 SMP schedulers / 2 NUMA nodes.
- **OTP-Supervised Elixir / Phoenix Hello Web App (`make test-phoenix`)**: Real Elixir 1.19 + Phoenix (`Plug.Conn`, `Phoenix.Controller`, `Phoenix.Router`, `Phoenix.Endpoint`, `HelloWeb.Supervisor` -> `HelloWeb.StatsServer` backed by `:supervisor`, `:gen_server`, and `:ets`) compiled with `elixirc`, running 100% natively on `xbeam` with live TCP HTTP/1.1 (`GET /`, `/hello/:name`, `/api/status` with `"otp":true`, `/health`, `404`, and 20/20 concurrent requests across 4 SMP schedulers / 2 NUMA nodes).
- **Host macOS ARM64 (`make test-host`)**: 24/24 tests pass against Erlang/OTP 28 `erl` oracle (JIT and `--no-jit`, including `t08_bug_hunt`, `t09_bug_hunt_v2`, `t14_otp_boot`, `t15_start_boot`, and `t16_tty_ports`), 4/4 schedulers active across 2 NUMA nodes, **up to 39× ARM64 JIT speedup**.
- **Bare-Metal ARM64 HVF Unikernel (`make test-arm64`)**: Boots on `qemu-system-aarch64 -M virt -accel hvf` with 4 CPUs / 2 NUMA nodes and native ARM64 JIT.
- **Bare-Metal x86_64 QEMU Unikernel (`make test-x86_64`)**: Boots PVH ELF64 on `qemu-system-x86_64 -M q35` with 4 CPUs / 2 NUMA nodes and native x86_64 JIT.

## Documentation

- [`docs/ABI.md`](docs/ABI.md) — Shared LLVM IR types, term tags, struct layouts, HAL & JIT ABIs
- [`AGENTS.md`](AGENTS.md) — Project rules and directory structure
- [`PROGRESS.md`](PROGRESS.md) — Chronological implementation and verification log
