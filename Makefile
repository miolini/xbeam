# xbeam Makefile — Pure LLVM IR BEAM VM, JIT & Unikernels

LLVM_BIN   := /opt/homebrew/opt/llvm/bin
LLVM_AS    := $(LLVM_BIN)/llvm-as
LLVM_LINK  := $(LLVM_BIN)/llvm-link
LLVM_NM    := $(LLVM_BIN)/llvm-nm
OPT        := $(LLVM_BIN)/opt
LLC        := $(LLVM_BIN)/llc
CLANG      := $(LLVM_BIN)/clang
LLD        := /opt/homebrew/bin/ld.lld

QEMU_ARM64 := /opt/homebrew/bin/qemu-system-aarch64
QEMU_X86   := /opt/homebrew/bin/qemu-system-x86_64
ERLC       := /Users/mio/.asdf/shims/erlc
ELIXIRC    := /Users/mio/.asdf/shims/elixirc

OTP_KERNEL_EBIN   := /Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin
OTP_STDLIB_EBIN   := /Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin
OTP_COMPILER_EBIN := /Users/mio/.asdf/installs/erlang/28.0/lib/compiler-9.0/ebin
ELIXIR_EBIN       := /Users/mio/.asdf/installs/elixir/1.19/lib/elixir/ebin

OPT_LEVEL  ?= -O2
BUILD_DIR  := build

# Target-independent LLVM IR sources
CORE_IR    := $(sort $(wildcard ir/core/*.ll))
RUNTIME_IR := $(sort $(wildcard ir/runtime/*.ll))
JIT_IR     := $(sort $(wildcard ir/jit/*.ll))
COMMON_IR  := $(CORE_IR) $(RUNTIME_IR) $(JIT_IR)

# Platform-specific LLVM IR sources
HOST_IR          := $(sort $(wildcard ir/platform/host_darwin_arm64/*.ll))
LINUX_X86_IR     := $(sort $(wildcard ir/platform/host_linux_x86_64/*.ll))
LINUX_ARM64_IR   := $(sort $(wildcard ir/platform/host_linux_arm64/*.ll))
WINDOWS_X86_IR   := $(sort $(wildcard ir/platform/host_windows_x86_64/*.ll))
UNI_ARM64_IR     := $(sort $(wildcard ir/platform/unikernel_arm64/*.ll))
UNI_X86_IR       := $(sort $(wildcard ir/platform/unikernel_x86_64/*.ll))

UNI_ARM64_LD := ir/platform/unikernel_arm64/linker.ld
UNI_X86_LD   := ir/platform/unikernel_x86_64/linker.ld

HOST_BIN        := $(BUILD_DIR)/host/xbeam
LINUX_X86_OBJ   := $(BUILD_DIR)/linux-x86_64/xbeam.o
LINUX_ARM64_OBJ := $(BUILD_DIR)/linux-arm64/xbeam.o
WINDOWS_X86_OBJ := $(BUILD_DIR)/windows-x86_64/xbeam.obj
UNI_ARM64_ELF   := $(BUILD_DIR)/unikernel-arm64/xbeam-arm64.elf
UNI_X86_ELF     := $(BUILD_DIR)/unikernel-x86_64/xbeam-x86_64.elf

# Optional .beam files to embed into unikernels (override: make unikernel-arm64 BUNDLE_BEAMS="a.beam b.beam")
BUNDLE_BEAMS  ?=
BUNDLE_ARM64_LL := $(BUILD_DIR)/unikernel-arm64/bundle.ll
BUNDLE_X86_LL   := $(BUILD_DIR)/unikernel-x86_64/bundle.ll

QEMU_ARM64_FLAGS := -M virt -accel hvf -cpu host -smp 4,sockets=2,cores=2 -m 512M \
	-object memory-backend-ram,id=m0,size=256M -object memory-backend-ram,id=m1,size=256M \
	-numa node,nodeid=0,cpus=0-1,memdev=m0 -numa node,nodeid=1,cpus=2-3,memdev=m1 \
	-nographic -monitor none

QEMU_X86_FLAGS := -M q35 -smp 4,sockets=2,cores=2 -m 512M \
	-object memory-backend-ram,id=m0,size=256M -object memory-backend-ram,id=m1,size=256M \
	-numa node,nodeid=0,cpus=0-1,memdev=m0 -numa node,nodeid=1,cpus=2-3,memdev=m1 \
	-nic none -nographic -monitor none

.PHONY: all host linux-x86_64 linux-arm64 windows-x86_64 unikernel-arm64 unikernel-x86_64 phoenix-hello openriak rabbitmq ra-raft emqx-mqtt cowboy-ws couchdb broadway-oban selfhost-compiler membrane dist-erlang repl otp-dist-wire tls13-https bench-1m test-host test-cross-platform test-linux-docker test-arm64 test-x86_64 test-phoenix test-openriak test-rabbitmq test-ra-raft test-emqx-mqtt test-cowboy-ws test-couchdb test-broadway-oban test-selfhost-compiler test-membrane test-roadmap test-dist test-repl test-unikernel-net test-otp-dist-wire test-prod-gaps test-unikernel-blk test-tls13 test-final-tier test-final-gaps test-otp test-otp-suites verify-pure-ir clean

all: verify-pure-ir host unikernel-arm64 unikernel-x86_64

# ---------------------------------------------------------------------------
# Pure LLVM IR Enforcement
# ---------------------------------------------------------------------------
verify-pure-ir:
	@echo "==> Verifying pure LLVM IR rule (no C/C++/Rust/Zig/.s in ir/)..."
	@BAD=$$(find ir -type f \( -name '*.c' -o -name '*.h' -o -name '*.cpp' -o -name '*.cc' -o -name '*.rs' -o -name '*.zig' -o -name '*.s' -o -name '*.S' \) 2>/dev/null || true); \
	if [ -n "$$BAD" ]; then \
		echo "ERROR: Forbidden non-IR source files found in ir/:"; \
		echo "$$BAD"; \
		exit 1; \
	fi
	@echo "OK: Pure LLVM IR check passed."

# ---------------------------------------------------------------------------
# Target 1: macOS ARM64 Host Binary
# ---------------------------------------------------------------------------
host: verify-pure-ir $(HOST_BIN)

$(HOST_BIN): $(COMMON_IR) $(HOST_IR)
	@mkdir -p $(BUILD_DIR)/host
	@if [ -z "$(COMMON_IR)$(HOST_IR)" ]; then echo "No IR sources yet for host."; exit 1; fi
	$(LLVM_LINK) $(COMMON_IR) $(HOST_IR) -o $(BUILD_DIR)/host/xbeam.bc
	$(OPT) $(OPT_LEVEL) $(BUILD_DIR)/host/xbeam.bc -o $(BUILD_DIR)/host/xbeam.opt.bc
	$(LLC) -mtriple=arm64-apple-darwin -filetype=obj $(BUILD_DIR)/host/xbeam.opt.bc -o $(BUILD_DIR)/host/xbeam.o
	$(CLANG) --target=arm64-apple-darwin $(BUILD_DIR)/host/xbeam.o -o $(HOST_BIN) -lpthread -Wl,-export_dynamic
	@echo "==> Built host binary: $(HOST_BIN)"

# ---------------------------------------------------------------------------
# Target 1b: Linux x86_64 Host Object (ELF64, link with cc -lpthread -ldl -lm on Linux)
# ---------------------------------------------------------------------------
linux-x86_64: verify-pure-ir $(LINUX_X86_OBJ)

$(LINUX_X86_OBJ): $(COMMON_IR) $(LINUX_X86_IR)
	@mkdir -p $(BUILD_DIR)/linux-x86_64
	@if [ -z "$(LINUX_X86_IR)" ]; then echo "No IR sources yet for linux-x86_64."; exit 1; fi
	$(LLVM_LINK) $(COMMON_IR) $(LINUX_X86_IR) -o $(BUILD_DIR)/linux-x86_64/xbeam.bc
	$(OPT) -passes='verify,default<O2>' $(BUILD_DIR)/linux-x86_64/xbeam.bc -o $(BUILD_DIR)/linux-x86_64/xbeam.opt.bc
	$(LLC) -mtriple=x86_64-unknown-linux-gnu -relocation-model=pic -filetype=obj \
		$(BUILD_DIR)/linux-x86_64/xbeam.opt.bc -o $(LINUX_X86_OBJ)
	@echo "==> Built Linux x86_64 object: $(LINUX_X86_OBJ)"

# ---------------------------------------------------------------------------
# Target 1c: Linux ARM64 Host Object (ELF64, link with cc -lpthread -ldl -lm on Linux)
# ---------------------------------------------------------------------------
linux-arm64: verify-pure-ir $(LINUX_ARM64_OBJ)

$(LINUX_ARM64_OBJ): $(COMMON_IR) $(LINUX_ARM64_IR)
	@mkdir -p $(BUILD_DIR)/linux-arm64
	@if [ -z "$(LINUX_ARM64_IR)" ]; then echo "No IR sources yet for linux-arm64."; exit 1; fi
	$(LLVM_LINK) $(COMMON_IR) $(LINUX_ARM64_IR) -o $(BUILD_DIR)/linux-arm64/xbeam.bc
	$(OPT) -passes='verify,default<O2>' $(BUILD_DIR)/linux-arm64/xbeam.bc -o $(BUILD_DIR)/linux-arm64/xbeam.opt.bc
	$(LLC) -mtriple=aarch64-unknown-linux-gnu -relocation-model=pic -filetype=obj \
		$(BUILD_DIR)/linux-arm64/xbeam.opt.bc -o $(LINUX_ARM64_OBJ)
	@echo "==> Built Linux ARM64 object: $(LINUX_ARM64_OBJ)"

# ---------------------------------------------------------------------------
# Target 1d: Windows x86_64 Host Object (PE/COFF, link with lld-link kernel32.lib ws2_32.lib bcrypt.lib ucrt.lib)
# ---------------------------------------------------------------------------
windows-x86_64: verify-pure-ir $(WINDOWS_X86_OBJ)

$(WINDOWS_X86_OBJ): $(COMMON_IR) $(WINDOWS_X86_IR)
	@mkdir -p $(BUILD_DIR)/windows-x86_64
	@if [ -z "$(WINDOWS_X86_IR)" ]; then echo "No IR sources yet for windows-x86_64."; exit 1; fi
	$(LLVM_LINK) $(COMMON_IR) $(WINDOWS_X86_IR) -o $(BUILD_DIR)/windows-x86_64/xbeam.bc
	$(OPT) -passes='verify,default<O2>' $(BUILD_DIR)/windows-x86_64/xbeam.bc -o $(BUILD_DIR)/windows-x86_64/xbeam.opt.bc
	$(LLC) -mtriple=x86_64-pc-windows-msvc -filetype=obj \
		$(BUILD_DIR)/windows-x86_64/xbeam.opt.bc -o $(WINDOWS_X86_OBJ)
	@echo "==> Built Windows x86_64 object: $(WINDOWS_X86_OBJ)"

# ---------------------------------------------------------------------------
# Cross-Platform Build & Symbol Verification (All 6 Targets)
# ---------------------------------------------------------------------------
test-cross-platform: verify-pure-ir host linux-x86_64 linux-arm64 windows-x86_64 unikernel-arm64 unikernel-x86_64
	@echo "==> Verifying zero unresolved internal xbeam symbols across all 6 targets..."
	@for obj in $(BUILD_DIR)/host/xbeam.o $(LINUX_X86_OBJ) $(LINUX_ARM64_OBJ) $(WINDOWS_X86_OBJ) \
	            $(BUILD_DIR)/unikernel-arm64/xbeam.o $(BUILD_DIR)/unikernel-x86_64/xbeam.o; do \
		BAD=$$($(LLVM_NM) -u "$$obj" | grep -E ' _?(hal_|xbeam_|beam_|bif_|atom_|gc_|proc_|sched_|numa_|jit_|ets_|pterm_|bignum_|crypto_|re_|iopoll_|procbin_|atomics_|nif_|enif_)' | grep -vE ' _?sched_yield$$' || true); \
		if [ -n "$$BAD" ]; then \
			echo "ERROR: Unresolved internal xbeam symbols in $$obj:"; \
			echo "$$BAD"; \
			exit 1; \
		fi; \
		echo "  OK: $$obj ($$(file -b "$$obj"))"; \
	done
	@echo "PASS: All 6 targets (macOS ARM64, Linux x86_64, Linux ARM64, Windows x86_64, Bare-Metal ARM64, Bare-Metal x86_64) built & verified!"

# ---------------------------------------------------------------------------
# Target 2: Bare-Metal ARM64 Unikernel (QEMU virt)
# ---------------------------------------------------------------------------
unikernel-arm64: verify-pure-ir $(UNI_ARM64_ELF)

$(UNI_ARM64_ELF): $(COMMON_IR) $(UNI_ARM64_IR) $(UNI_ARM64_LD)
	@mkdir -p $(BUILD_DIR)/unikernel-arm64
	@if [ -z "$(COMMON_IR)$(UNI_ARM64_IR)" ]; then echo "No IR sources yet for unikernel-arm64."; exit 1; fi
	python3 scripts/pack_bundle.py $(BUNDLE_ARM64_LL) $(BUNDLE_BEAMS)
	$(LLVM_LINK) $(COMMON_IR) $(UNI_ARM64_IR) $(BUNDLE_ARM64_LL) -o $(BUILD_DIR)/unikernel-arm64/xbeam.bc
	$(OPT) $(OPT_LEVEL) $(BUILD_DIR)/unikernel-arm64/xbeam.bc -o $(BUILD_DIR)/unikernel-arm64/xbeam.opt.bc
	$(LLC) -mtriple=aarch64-unknown-none-elf -relocation-model=static -code-model=small -filetype=obj \
		$(BUILD_DIR)/unikernel-arm64/xbeam.opt.bc -o $(BUILD_DIR)/unikernel-arm64/xbeam.o
	$(LLD) -T $(UNI_ARM64_LD) -nostdlib --gc-sections \
		$(BUILD_DIR)/unikernel-arm64/xbeam.o -o $(UNI_ARM64_ELF)
	@echo "==> Built ARM64 unikernel: $(UNI_ARM64_ELF)"

# ---------------------------------------------------------------------------
# Target 3: Bare-Metal x86_64 Unikernel (QEMU q35, PVH ELF64 @ 0x00100000)
# ---------------------------------------------------------------------------
unikernel-x86_64: verify-pure-ir $(UNI_X86_ELF)

$(UNI_X86_ELF): $(COMMON_IR) $(UNI_X86_IR) $(UNI_X86_LD)
	@mkdir -p $(BUILD_DIR)/unikernel-x86_64
	@if [ -z "$(COMMON_IR)$(UNI_X86_IR)" ]; then echo "No IR sources yet for unikernel-x86_64."; exit 1; fi
	python3 scripts/pack_bundle.py $(BUNDLE_X86_LL) $(BUNDLE_BEAMS)
	$(LLVM_LINK) $(COMMON_IR) $(UNI_X86_IR) $(BUNDLE_X86_LL) -o $(BUILD_DIR)/unikernel-x86_64/xbeam.bc
	$(OPT) $(OPT_LEVEL) $(BUILD_DIR)/unikernel-x86_64/xbeam.bc -o $(BUILD_DIR)/unikernel-x86_64/xbeam.opt.bc
	$(LLC) -mtriple=x86_64-unknown-none-elf -relocation-model=static -code-model=small -filetype=obj \
		$(BUILD_DIR)/unikernel-x86_64/xbeam.opt.bc -o $(BUILD_DIR)/unikernel-x86_64/xbeam.o
	$(LLD) -T $(UNI_X86_LD) -nostdlib --gc-sections \
		$(BUILD_DIR)/unikernel-x86_64/xbeam.o -o $(UNI_X86_ELF)
	@echo "==> Built x86_64 unikernel: $(UNI_X86_ELF)"

# ---------------------------------------------------------------------------
# Test Targets
# ---------------------------------------------------------------------------
test-host: host
	@if [ -x tests/run_host_tests.sh ]; then \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_host_tests.sh; \
	else \
		echo "tests/run_host_tests.sh not found yet."; exit 1; \
	fi

test-arm64: unikernel-arm64
	@if [ -x tests/run_arm64_tests.sh ]; then \
		QEMU=$(QEMU_ARM64) ELF=$(UNI_ARM64_ELF) tests/run_arm64_tests.sh; \
	else \
		echo "tests/run_arm64_tests.sh not found yet."; exit 1; \
	fi

test-x86_64: unikernel-x86_64
	@if [ -x tests/run_x86_64_tests.sh ]; then \
		QEMU=$(QEMU_X86) ELF=$(UNI_X86_ELF) tests/run_x86_64_tests.sh; \
	else \
		echo "tests/run_x86_64_tests.sh not found yet."; exit 1; \
	fi

# ---------------------------------------------------------------------------
# Elixir / Phoenix Hello Web App (compiled with elixirc, runs natively on xbeam)
# ---------------------------------------------------------------------------
PHOENIX_DIR  := examples/phoenix_hello
PHOENIX_EBIN := $(PHOENIX_DIR)/ebin

phoenix-hello: host
	@mkdir -p $(PHOENIX_EBIN)
	@echo "==> Compiling Elixir/Phoenix Hello app with elixirc..."
	$(ELIXIRC) -o $(PHOENIX_EBIN) \
		$(PHOENIX_DIR)/lib/plug/conn.ex \
		$(PHOENIX_DIR)/lib/phoenix/controller.ex \
		$(PHOENIX_DIR)/lib/phoenix/router.ex \
		$(PHOENIX_DIR)/lib/phoenix/endpoint.ex \
		$(wildcard $(PHOENIX_DIR)/lib/hello_web/stats_server.ex) \
		$(wildcard $(PHOENIX_DIR)/lib/hello_web/supervisor.ex) \
		$(PHOENIX_DIR)/lib/hello_web/controllers/page_controller.ex \
		$(PHOENIX_DIR)/lib/hello_web/router.ex \
		$(PHOENIX_DIR)/lib/hello_web/endpoint.ex
	@echo "==> Compiled Phoenix Hello app into $(PHOENIX_EBIN)"

test-phoenix: phoenix-hello
	@if [ -x tests/run_phoenix_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) ELIXIR_EBIN=$(ELIXIR_EBIN) \
		ELIXIRC=$(ELIXIRC) XBEAM=$(HOST_BIN) tests/run_phoenix_test.sh; \
	else \
		echo "tests/run_phoenix_test.sh not found yet."; exit 1; \
	fi

test-otp: host
	@if [ -x tests/run_otp_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) ELIXIR_EBIN=$(ELIXIR_EBIN) \
		ERLC=$(ERLC) ELIXIRC=$(ELIXIRC) XBEAM=$(HOST_BIN) tests/run_otp_test.sh; \
	else \
		echo "tests/run_otp_test.sh not found yet."; exit 1; \
	fi

test-otp-suites: host
	@if [ -x tests/run_otp_beam_suites.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) ELIXIR_EBIN=$(ELIXIR_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_otp_beam_suites.sh; \
	else \
		echo "tests/run_otp_beam_suites.sh not found yet."; exit 1; \
	fi

# ---------------------------------------------------------------------------
# OpenRiak (Dynamo-style Distributed KV Store running natively on xbeam)
# ---------------------------------------------------------------------------
OPENRIAK_DIR  := examples/openriak
OPENRIAK_EBIN := $(OPENRIAK_DIR)/ebin

openriak: host
	@mkdir -p $(OPENRIAK_EBIN)
	@echo "==> Compiling OpenRiak with erlc..."
	$(ERLC) -o $(OPENRIAK_EBIN) $(OPENRIAK_DIR)/src/*.erl
	@echo "==> Compiled OpenRiak into $(OPENRIAK_EBIN)"

test-openriak: openriak
	@if [ -x tests/run_openriak_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_openriak_test.sh; \
	else \
		echo "tests/run_openriak_test.sh not found yet."; exit 1; \
	fi

# ---------------------------------------------------------------------------
# RabbitMQ (AMQP 0-9-1 Broker + Management HTTP API running natively on xbeam)
# ---------------------------------------------------------------------------
RABBITMQ_DIR  := examples/rabbitmq
RABBITMQ_EBIN := $(RABBITMQ_DIR)/ebin

rabbitmq: host
	@mkdir -p $(RABBITMQ_EBIN)
	@echo "==> Compiling RabbitMQ broker with erlc..."
	$(ERLC) -o $(RABBITMQ_EBIN) $(RABBITMQ_DIR)/src/*.erl
	@echo "==> Compiled RabbitMQ into $(RABBITMQ_EBIN)"

test-rabbitmq: rabbitmq
	@if [ -x tests/run_rabbitmq_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_rabbitmq_test.sh; \
	else \
		echo "tests/run_rabbitmq_test.sh not found yet."; exit 1; \
	fi

# ---------------------------------------------------------------------------
# Internal Benchmark: 1,000,000 Concurrent Erlang Processes
# ---------------------------------------------------------------------------
bench-1m: host
	@if [ -x tests/run_bench_1m.sh ]; then \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_bench_1m.sh; \
	else \
		echo "tests/run_bench_1m.sh not found yet."; exit 1; \
	fi

# ---------------------------------------------------------------------------
# OSS Ecosystem Examples (Ra Raft, EMQX MQTT, Cowboy WS, CouchDB, Broadway/Oban, Self-Hosting Compiler)
# ---------------------------------------------------------------------------
ra-raft: host
	@mkdir -p examples/ra_raft/ebin
	@echo "==> Compiling Ra Raft with erlc..."
	$(ERLC) -o examples/ra_raft/ebin examples/ra_raft/src/*.erl

test-ra-raft: ra-raft
	@if [ -x tests/run_ra_raft_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_ra_raft_test.sh; \
	else \
		echo "tests/run_ra_raft_test.sh not found yet."; exit 1; \
	fi

emqx-mqtt: host
	@mkdir -p examples/emqx_mqtt/ebin
	@echo "==> Compiling EMQX MQTT broker with erlc..."
	$(ERLC) -o examples/emqx_mqtt/ebin examples/emqx_mqtt/src/*.erl

test-emqx-mqtt: emqx-mqtt
	@if [ -x tests/run_emqx_mqtt_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_emqx_mqtt_test.sh; \
	else \
		echo "tests/run_emqx_mqtt_test.sh not found yet."; exit 1; \
	fi

cowboy-ws: host
	@mkdir -p examples/cowboy_ws/ebin
	@echo "==> Compiling Cowboy HTTP/WebSocket server with erlc..."
	$(ERLC) -o examples/cowboy_ws/ebin examples/cowboy_ws/src/*.erl

test-cowboy-ws: cowboy-ws
	@if [ -x tests/run_cowboy_ws_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_cowboy_ws_test.sh; \
	else \
		echo "tests/run_cowboy_ws_test.sh not found yet."; exit 1; \
	fi

couchdb: host
	@mkdir -p examples/couchdb/ebin
	@echo "==> Compiling CouchDB document database with erlc..."
	$(ERLC) -o examples/couchdb/ebin examples/couchdb/src/*.erl

test-couchdb: couchdb
	@if [ -x tests/run_couchdb_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_couchdb_test.sh; \
	else \
		echo "tests/run_couchdb_test.sh not found yet."; exit 1; \
	fi

broadway-oban: host
	@mkdir -p examples/broadway_oban/ebin
	@echo "==> Compiling Broadway/Oban job pipeline with elixirc..."
	$(ELIXIRC) -o examples/broadway_oban/ebin \
		examples/broadway_oban/lib/broadway/stage.ex \
		examples/broadway_oban/lib/broadway/pipeline.ex \
		examples/broadway_oban/lib/oban/job.ex \
		examples/broadway_oban/lib/oban/queue.ex \
		examples/broadway_oban/lib/demo.ex

test-broadway-oban: broadway-oban
	@if [ -x tests/run_broadway_oban_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) ELIXIR_EBIN=$(ELIXIR_EBIN) \
		ELIXIRC=$(ELIXIRC) XBEAM=$(HOST_BIN) tests/run_broadway_oban_test.sh; \
	else \
		echo "tests/run_broadway_oban_test.sh not found yet."; exit 1; \
	fi

selfhost-compiler: host
	@mkdir -p examples/selfhost_compiler/ebin
	@echo "==> Compiling Self-Hosting Compiler demo with erlc..."
	$(ERLC) -o examples/selfhost_compiler/ebin examples/selfhost_compiler/src/*.erl

test-selfhost-compiler: selfhost-compiler
	@if [ -x tests/run_selfhost_compiler_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) OTP_COMPILER_EBIN=$(OTP_COMPILER_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_selfhost_compiler_test.sh; \
	else \
		echo "tests/run_selfhost_compiler_test.sh not found yet."; exit 1; \
	fi

membrane: host
	@mkdir -p examples/membrane/ebin
	@echo "==> Compiling Membrane multimedia pipeline with elixirc..."
	$(ELIXIRC) -o examples/membrane/ebin \
		examples/membrane/lib/membrane/buffer.ex \
		examples/membrane/lib/membrane/pipeline.ex \
		examples/membrane/lib/membrane/audio.ex \
		examples/membrane/lib/membrane/demo.ex

test-membrane: membrane
	@if [ -x tests/run_membrane_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) ELIXIR_EBIN=$(ELIXIR_EBIN) \
		ELIXIRC=$(ELIXIRC) XBEAM=$(HOST_BIN) tests/run_membrane_test.sh; \
	else \
		echo "tests/run_membrane_test.sh not found yet."; exit 1; \
	fi

# ---------------------------------------------------------------------------
# Roadmap Suite, Multi-Node Distributed Erlang, Interactive REPL & Unikernel VirtIO-Net
# ---------------------------------------------------------------------------
test-roadmap: host
	@if [ -x tests/run_roadmap_tests.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_roadmap_tests.sh; \
	else \
		echo "tests/run_roadmap_tests.sh not found yet."; exit 1; \
	fi

dist-erlang: host
	@mkdir -p examples/dist_erlang/ebin
	@echo "==> Compiling Distributed Erlang cluster example with erlc..."
	$(ERLC) -o examples/dist_erlang/ebin examples/dist_erlang/src/*.erl

test-dist: dist-erlang
	@if [ -x tests/run_dist_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_dist_test.sh; \
	else \
		echo "tests/run_dist_test.sh not found yet."; exit 1; \
	fi

repl: host
	@mkdir -p examples/repl/ebin
	@echo "==> Compiling Interactive Erlang REPL example with erlc..."
	$(ERLC) -o examples/repl/ebin examples/repl/src/*.erl

test-repl: repl
	@if [ -x tests/run_repl_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_repl_test.sh; \
	else \
		echo "tests/run_repl_test.sh not found yet."; exit 1; \
	fi

test-unikernel-net: unikernel-arm64
	@if [ -x tests/run_unikernel_net_test.sh ]; then \
		QEMU=$(QEMU_ARM64) ERLC=$(ERLC) ELF=$(UNI_ARM64_ELF) tests/run_unikernel_net_test.sh; \
	else \
		echo "tests/run_unikernel_net_test.sh not found yet."; exit 1; \
	fi

# ---------------------------------------------------------------------------
# Milestone 14: Wire-Compatible OTP Distribution, Production Gaps & VirtIO-Blk Unikernel
# ---------------------------------------------------------------------------
otp-dist-wire: host
	@mkdir -p examples/otp_dist_wire/ebin
	@echo "==> Compiling Wire-Compatible OTP Distribution v6 example with erlc..."
	$(ERLC) -o examples/otp_dist_wire/ebin examples/otp_dist_wire/src/*.erl

test-otp-dist-wire: otp-dist-wire
	@if [ -x tests/run_otp_dist_wire_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_otp_dist_wire_test.sh; \
	else \
		echo "tests/run_otp_dist_wire_test.sh not found yet."; exit 1; \
	fi

test-prod-gaps: host
	@if [ -x tests/run_prod_gaps_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_prod_gaps_test.sh; \
	else \
		echo "tests/run_prod_gaps_test.sh not found yet."; exit 1; \
	fi

test-unikernel-blk: unikernel-arm64
	@if [ -x tests/run_unikernel_blk_test.sh ]; then \
		QEMU=$(QEMU_ARM64) ERLC=$(ERLC) ELF=$(UNI_ARM64_ELF) tests/run_unikernel_blk_test.sh; \
	else \
		echo "tests/run_unikernel_blk_test.sh not found yet."; exit 1; \
	fi

# ---------------------------------------------------------------------------
# Milestone 15: End-to-End TLS 1.3 HTTPS Server & Final-Tier Suite
# ---------------------------------------------------------------------------
tls13-https: host
	@mkdir -p examples/tls13_https/ebin
	@echo "==> Compiling RFC 8446 TLS 1.3 HTTPS server with erlc..."
	$(ERLC) -o examples/tls13_https/ebin examples/tls13_https/src/*.erl

test-tls13: tls13-https
	@if [ -x tests/run_tls13_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_tls13_test.sh; \
	else \
		echo "tests/run_tls13_test.sh not found yet."; exit 1; \
	fi

test-final-tier: host
	@if [ -x tests/run_final_tier_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) tests/run_final_tier_test.sh; \
	else \
		echo "tests/run_final_tier_test.sh not found yet."; exit 1; \
	fi

test-final-gaps: host
	@if [ -x tests/run_final_gaps_test.sh ]; then \
		OTP_KERNEL_EBIN=$(OTP_KERNEL_EBIN) OTP_STDLIB_EBIN=$(OTP_STDLIB_EBIN) \
		ERLC=$(ERLC) XBEAM=$(HOST_BIN) CLANG=$(CLANG) tests/run_final_gaps_test.sh; \
	else \
		echo "tests/run_final_gaps_test.sh not found yet."; exit 1; \
	fi

test-linux-docker: linux-arm64 linux-x86_64
	@if [ -x tests/run_linux_docker_test.sh ]; then \
		ERLC=$(ERLC) tests/run_linux_docker_test.sh; \
	else \
		echo "tests/run_linux_docker_test.sh not found yet."; exit 1; \
	fi

clean:
	rm -rf $(BUILD_DIR)
