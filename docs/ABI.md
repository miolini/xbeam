# xbeam Shared LLVM IR ABI Specification

This document is the single source of truth for types, data layouts, term tagging,
struct field indices, and cross-module function signatures across all xbeam LLVM IR
(`.ll`) modules (`ir/core/`, `ir/runtime/`, `ir/jit/`, `ir/platform/`).

> **Mandatory LLVM 23 Rule**: All `.ll` files MUST use **opaque pointers (`ptr`)**
> exclusively (never typed pointers like `i8*` or `%struct.Process*`). Always pass
> explicit element types to `getelementptr`, `load`, and `store`.

---

## 1. Target Triples & Data Layouts

Target-independent modules (`ir/core/*.ll`, `ir/runtime/*.ll`, `ir/jit/*.ll`) **MUST omit**
`target triple` and `target datalayout` so `llvm-link` can link them cleanly for any target.
Target-specific modules (`ir/platform/<target>/*.ll`) and `llc`/`clang` invocations use:

| Target | Triple | LLVM 23 Data Layout |
|---|---|---|
| Host macOS ARM64 | `arm64-apple-darwin` | `e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32` |
| Host Linux x86_64 | `x86_64-unknown-linux-gnu` | `e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128` |
| Host Linux ARM64 | `aarch64-unknown-linux-gnu` | `e-m:e-p270:32:32-p271:32:32-p272:64:64-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32` |
| Host Windows x86_64 | `x86_64-pc-windows-msvc` | `e-m:w-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128` |
| Unikernel ARM64 | `aarch64-unknown-none-elf` | `e-m:e-p270:32:32-p271:32:32-p272:64:64-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32` |
| Unikernel x86_64 | `x86_64-unknown-none-elf` | `e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128` |

**Symbol naming**: Always use unprefixed global names in LLVM IR (`@main`, `@hal_putc`,
`@xbeam_boot`). Mach-O codegen on `arm64-apple-darwin` adds the leading `_` automatically.

---

## 2. 64-bit Tagged Erlang Term Format (`Eterm = i64`)

Matches Erlang/OTP 28 (`reference/otp/erts/emulator/beam/erl_term.h`) for 64-bit little-endian hosts.

### 2.1 Primary Tags (bits `[1:0]`, mask `0x3`)

| Constant | Value | Meaning |
|---|---|---|
| `TAG_PRIMARY_HEADER` | `0x0` | Heap object header word (or `THE_NON_VALUE = 0x0`) |
| `TAG_PRIMARY_LIST` | `0x1` | Pointer to 2-word cons cell `[head, tail]`: `ptr = term - 1` (`term & ~3`) |
| `TAG_PRIMARY_BOXED` | `0x2` | Pointer to heap object with header word: `ptr = term - 2` (`term & ~3`) |
| `TAG_PRIMARY_IMMED1` | `0x3` | Immediate value (see Immed1 tags) |

All heap pointers (`LIST`, `BOXED`) are **8-byte aligned** (low 3 bits are zero before tagging).
Continuation pointers (`CP`) pushed onto the BEAM stack have primary tag `0x0` (word-aligned address).

### 2.2 Immed1 Tags (bits `[3:0]`, mask `0xF`)

| Constant | Value | Encoding / Decoding |
|---|---|---|
| `TAG_IMMED1_PID` | `0x3` | `(pid_num << 4) \| 0x3` |
| `TAG_IMMED1_PORT` | `0x7` | `(port_num << 4) \| 0x7` |
| `TAG_IMMED1_IMMED2` | `0xB` | Secondary immediate (see Immed2 tags) |
| `TAG_IMMED1_SMALL` | `0xF` | 60-bit signed int: encode `(val << 4) \| 0xF`, decode `ashr i64 %t, 4` |

### 2.3 Immed2 Tags (bits `[5:0]`, mask `0x3F`)

| Constant | Value | Encoding / Decoding |
|---|---|---|
| `TAG_IMMED2_ATOM` | `0x0B` | `(atom_index << 6) \| 0x0B`, decode `lshr i64 %t, 6` |
| `TAG_IMMED2_CATCH` | `0x1B` | `(catch_id << 6) \| 0x1B` |
| `TAG_IMMED2_REF` | `0x2B` | Immediate 58-bit local reference: `(ref_id << 6) \| 0x2B` (returned by `@proc_make_ref`) |
| `TAG_IMMED2_NIL` | `0x3B` | Empty list `[]` (`NIL = 59`) |

### 2.4 Header Words (bits `[5:0]`, mask `0x3F`; arity in bits `[63:6]` = `header >> 6`)

| Constant | Value | Heap Layout (words following header) |
|---|---|---|
| `TAG_HEADER_ARITYVAL` | `0x00` | Tuple: `arity` element `Eterm` words |
| `TAG_HEADER_POS_BIG` | `0x08` | Positive bignum: `arity` `i64` limb words (little-endian) |
| `TAG_HEADER_NEG_BIG` | `0x0C` | Negative bignum: `arity` `i64` limb words (little-endian) |
| `TAG_HEADER_REF` | `0x10` | Reference: `arity` `i64` words (unique ID) |
| `TAG_HEADER_FUN` | `0x14` | Fun/Closure: `[0]=header(arity=2+num_free), [1]=meta((num_free<<32)\|fun_arity), [2]=entry_ptr, [3..]=free_vars` |
| `TAG_HEADER_FLOAT` | `0x18` | IEEE-754 `double`: `arity=1`, `[1]=bitcast double to i64` |
| `TAG_HEADER_HEAP_BITS` | `0x20` | Heap binary/bitstring: `[0]=header(arity=1+ceil(bytes/8)), [1]=bit_size, [2..]=raw bytes` |
| `TAG_HEADER_SUB_BITS` | `0x24` | Sub-bitstring: `[0]=header(arity=3), [1]=bit_size, [2]=bit_offset, [3]=orig_boxed_term` |
| `TAG_HEADER_BIN_REF` | `0x28` | Refc binary ref: `[0]=header(arity=2), [1]=bit_size, [2]=data_ptr` |
| `TAG_HEADER_MAP` | `0x2C` | Flat map: `[0]=header(arity=1+2*size), [1]=size, [2..2+size-1]=keys, [2+size..2+2*size-1]=values` |

### 2.5 Pre-Interned Well-Known Atom Indices

`atom_init()` MUST pre-intern these atoms at fixed indices (`tagged = (idx << 6) | 0x0B`):

| Index | Name | Tagged `i64` | Index | Name | Tagged `i64` |
|---:|---|---|---:|---|---|
| 0 | `false` | `0x00B` (11) | 13 | `kill` | `0x34B` (843) |
| 1 | `true` | `0x04B` (75) | 14 | `killed` | `0x38B` (907) |
| 2 | `ok` | `0x08B` (139) | 15 | `exit` | `0x3CB` (971) |
| 3 | `error` | `0x0CB` (203) | 16 | `throw` | `0x40B` (1035) |
| 4 | `undefined` | `0x10B` (267) | 17 | `nocatch` | `0x44B` (1099) |
| 5 | `badarg` | `0x14B` (331) | 18 | `infinity` | `0x48B` (1163) |
| 6 | `badarith` | `0x18B` (395) | 19 | `timeout` | `0x4CB` (1227) |
| 7 | `badmatch` | `0x1CB` (459) | 20 | `erlang` | `0x50B` (1291) |
| 8 | `function_clause` | `0x20B` (523) | 21 | `system_limit` | `0x54B` (1355) |
| 9 | `case_clause` | `0x24B` (587) | 22 | `noproc` | `0x58B` (1419) |
| 10 | `if_clause` | `0x28B` (651) | 23 | `trap_exit` | `0x5CB` (1483) |
| 11 | `undef` | `0x2CB` (715) | 24 | `EXIT` | `0x60B` (1547) |
| 12 | `normal` | `0x30B` (779) | 25 | `DOWN` | `0x64B` (1611) |

---

## 3. Core LLVM IR Struct Types

All fields are 8-byte aligned (`i64`, `ptr`, `double`, or arrays thereof) so byte offsets are
identical across all three targets (`arm64-apple-darwin`, `aarch64-unknown-none-elf`, `x86_64-unknown-none-elf`).

### 3.1 `%struct.Process` (2416 bytes)

```llvm
%struct.Process = type {
  i64,            ; 0  (+0)    pid           - tagged local PID
  i64,            ; 1  (+8)    status        - 0=FREE, 1=RUNNABLE, 2=RUNNING, 3=WAITING, 4=EXITED, 5=SUSPENDED
  i64,            ; 2  (+16)   fcalls        - remaining reductions (default slice = 4000)
  i64,            ; 3  (+24)   flags         - bit0=trap_exit, bit1=exiting
  ptr,            ; 4  (+32)   heap          - active heap base
  ptr,            ; 5  (+40)   htop          - heap allocation cursor (grows up)
  ptr,            ; 6  (+48)   stop          - stack pointer (grows down from hend)
  ptr,            ; 7  (+56)   hend          - end of heap+stack region
  i64,            ; 8  (+64)   heap_sz       - total words in heap+stack
  ptr,            ; 9  (+72)   old_heap      - old-generation heap base
  ptr,            ; 10 (+80)   old_htop      - old-generation allocation cursor
  ptr,            ; 11 (+88)   old_hend      - old-generation end
  ptr,            ; 12 (+96)   cp            - continuation pointer (return address)
  ptr,            ; 13 (+104)  ip            - current instruction pointer (bytecode or JIT)
  ptr,            ; 14 (+112)  current_mod   - %struct.Module*
  i64,            ; 15 (+120)  arity         - live X register count across yields
  i64,            ; 16 (+128)  exc_class     - exception class atom (0 = none)
  i64,            ; 17 (+136)  exc_reason    - exception reason Eterm
  i64,            ; 18 (+144)  catches       - active catch depth
  ptr,            ; 19 (+152)  mbuf_head     - mailbox head (%struct.Message*)
  ptr,            ; 20 (+160)  mbuf_tail     - mailbox tail (%struct.Message*)
  ptr,            ; 21 (+168)  mbuf_save     - mailbox receive cursor (%struct.Message*)
  i64,            ; 22 (+176)  mbuf_lock     - atomic spinlock (0=unlocked, 1=locked)
  i64,            ; 23 (+184)  mbuf_len      - number of queued messages
  i64,            ; 24 (+192)  timeout_ns    - receive timeout deadline in ns (0 = none)
  ptr,            ; 25 (+200)  scheduler     - owning %struct.Scheduler*
  i64,            ; 26 (+208)  numa_node     - home NUMA node ID
  ptr,            ; 27 (+216)  rq_next       - next %struct.Process* in run queue
  ptr,            ; 28 (+224)  links         - linked/monitored PIDs list
  ptr,            ; 29 (+232)  pdict         - process dictionary pointer
  [256 x i64],    ; 30 (+240)  xregs         - X0..X255 BEAM registers (2048 bytes)
  [16 x double]   ; 31 (+2288) fregs         - F0..F15 float registers (128 bytes)
}
```

### 3.2 `%struct.Message` (32 bytes)

```llvm
%struct.Message = type {
  ptr,            ; 0 (+0)  next       - next %struct.Message*
  i64,            ; 1 (+8)  term       - tagged Eterm payload
  ptr,            ; 2 (+16) heap_base  - off-heap fragment base (or null)
  i64             ; 3 (+24) heap_words - size of off-heap fragment in words
}
```

### 3.3 `%struct.Scheduler` (112 bytes)

```llvm
%struct.Scheduler = type {
  i64,            ; 0  (+0)   id               - 0-based scheduler index
  i64,            ; 1  (+8)   cpu_id           - hardware CPU ID
  i64,            ; 2  (+16)  numa_node        - NUMA node ID
  i64,            ; 3  (+24)  state            - 0=INIT, 1=RUNNING, 2=IDLE, 3=STOPPED
  ptr,            ; 4  (+32)  current          - currently executing %struct.Process*
  ptr,            ; 5  (+40)  rq_head          - local run queue head
  ptr,            ; 6  (+48)  rq_tail          - local run queue tail
  i64,            ; 7  (+56)  rq_len           - runnable process count
  i64,            ; 8  (+64)  rq_lock          - atomic spinlock
  i64,            ; 9  (+72)  reductions_total - total reductions executed
  i64,            ; 10 (+80)  steals_local     - intra-NUMA work steals
  i64,            ; 11 (+88)  steals_remote    - cross-NUMA work steals
  ptr,            ; 12 (+96)  numa_ptr         - %struct.NumaNode*
  ptr             ; 13 (+104) scratch_buf      - per-scheduler scratch buffer
}
```

### 3.4 `%struct.NumaNode` (64 bytes)

```llvm
%struct.NumaNode = type {
  i64,            ; 0 (+0)  node_id           - 0-based NUMA node ID
  i64,            ; 1 (+8)  cpu_count         - CPUs belonging to this node
  ptr,            ; 2 (+16) schedulers        - array of %struct.Scheduler*
  ptr,            ; 3 (+24) mem_pool          - NUMA-local free page list head
  i64,            ; 4 (+32) mem_pool_lock     - atomic spinlock
  i64,            ; 5 (+40) alloc_pages_total - pages allocated on this node
  i64,            ; 6 (+48) proc_count        - active processes homed on this node
  i64             ; 7 (+56) reserved
}
```

### 3.5 `%struct.Module` (136 bytes)

```llvm
%struct.Module = type {
  i64,            ; 0  (+0)   name         - module name (tagged atom Eterm)
  i64,            ; 1  (+8)   num_atoms    - local atom table size
  ptr,            ; 2  (+16)  atoms        - i64* mapping 1-based BEAM atom idx -> global tagged atom
  i64,            ; 3  (+24)  num_exports  - export table size
  ptr,            ; 4  (+32)  exports      - %struct.Export* array
  i64,            ; 5  (+40)  num_imports  - import table size
  ptr,            ; 6  (+48)  imports      - %struct.Import* array (32 bytes each: mod, fun, arity, export_ptr)
  i64,            ; 7  (+56)  num_literals - literal table size
  ptr,            ; 8  (+64)  literals     - i64* array of decoded literal Eterms
  i64,            ; 9  (+72)  num_labels   - label count (max label + 1)
  ptr,            ; 10 (+80)  labels       - ptr* array mapping label -> bytecode ptr (or JIT ptr)
  ptr,            ; 11 (+88)  code         - raw/decoded BEAM code buffer
  i64,            ; 12 (+96)  code_len     - byte length of code buffer
  ptr,            ; 13 (+104) jit_buf      - %struct.JitBuffer* (or null)
  ptr,            ; 14 (+112) next         - next %struct.Module* in global list
  i64,            ; 15 (+120) num_funs     - lambda table count
  ptr             ; 16 (+128) funs         - lambda table array
}
```

### 3.6 `%struct.Export` (64 bytes)

```llvm
%struct.Export = type {
  i64,            ; 0 (+0)  mod_atom  - tagged atom
  i64,            ; 1 (+8)  fun_atom  - tagged atom
  i64,            ; 2 (+16) arity     - raw integer arity
  i64,            ; 3 (+24) label     - BEAM label index
  ptr,            ; 4 (+32) module    - owning %struct.Module*
  ptr,            ; 5 (+40) code_ptr  - interpreter bytecode pointer
  ptr,            ; 6 (+48) jit_ptr   - JIT native entry pointer (or null)
  ptr             ; 7 (+56) bif_ptr   - native BIF pointer (or null)
}
```

### 3.7 `%struct.Import` (32 bytes)

```llvm
%struct.Import = type {
  i64,            ; 0 (+0)  mod_atom   - tagged atom
  i64,            ; 1 (+8)  fun_atom   - tagged atom
  i64,            ; 2 (+16) arity      - raw integer arity
  ptr             ; 3 (+24) export_ptr - cached %struct.Export* (or null)
}
```

### 3.8 `%struct.JitBuffer` (80 bytes)

```llvm
%struct.JitBuffer = type {
  ptr,            ; 0 (+0)  base          - executable/RWX JIT code buffer base
  i64,            ; 1 (+8)  capacity      - buffer size in bytes
  i64,            ; 2 (+16) cursor        - current write offset in bytes
  i64,            ; 3 (+24) arch          - 1=arm64, 2=x86_64
  ptr,            ; 4 (+32) label_offsets - i64* byte offset per BEAM label
  i64,            ; 5 (+40) num_labels    - size of label_offsets
  ptr,            ; 6 (+48) relocs        - pending fixups array (24 bytes each: patch_off, target_label, kind)
  i64,            ; 7 (+56) num_relocs    - number of pending fixups
  i64,            ; 8 (+64) reloc_cap     - capacity of relocs array
  i64             ; 9 (+72) locked        - 0=writable, 1=executable
}
```

---

## 4. Cross-Module Function Signatures

### 4.1 Platform HAL (`ir/platform/<target>/`)

Every platform target (`host_darwin_arm64`, `unikernel_arm64`, `unikernel_x86_64`) MUST implement:

```llvm
; Memory allocation (4096-byte pages, zero-initialized)
declare ptr  @hal_alloc_pages(i64 %num_pages, i64 %numa_node)
declare void @hal_free_pages(ptr %addr, i64 %num_pages)

; JIT executable memory (W^X safe on macOS arm64 via MAP_JIT)
declare ptr  @hal_alloc_jit_pages(i64 %num_pages)
declare void @hal_jit_write_protect(i64 %enable)          ; 0 = writable, 1 = executable
declare void @hal_icache_invalidate(ptr %addr, i64 %len)

; Console / Serial I/O & Raw TTY
declare void @hal_putc(i8 %ch)
declare i64  @hal_write(ptr %buf, i64 %len)
declare i64  @hal_stdin_read(ptr %buf, i64 %len)          ; read up to %len bytes from stdin/UART; >0 bytes, 0=EOF, -1=error
declare i32  @hal_tty_raw(i32 %enable)                    ; 1=raw TTY, 0=restore canonical; 0 on ok, -1 if not a TTY

; Monotonic time (nanoseconds)
declare i64  @hal_time_ns()

; SMP / NUMA topology & threading
declare i64  @hal_cpu_count()
declare i64  @hal_numa_node_count()
declare i64  @hal_cpu_to_numa(i64 %cpu_id)
declare i64  @hal_spawn_cpu_thread(i64 %cpu_id, ptr %entry_fn, ptr %arg) ; 0=ok
declare void @hal_yield()

; Lifecycle & BEAM payload loading
declare void @hal_halt(i64 %exit_code)
declare i64  @hal_load_beam_bundle(ptr %out_buf_ptr, ptr %out_len_ptr)   ; 0=ok
declare ptr  @hal_find_and_load_beam(ptr %mod_name, i64 %mod_len, ptr %out_len) ; lazy -pa loader; buf or null

; TCP networking (POSIX sockets on host; stub returning -1 / no-op on bare-metal unikernels)
declare i32  @hal_tcp_listen(i32 %port)                   ; bind 0.0.0.0:%port + SO_REUSEADDR + listen; fd or -1
declare i32  @hal_tcp_accept(i32 %listen_fd)              ; accept connection; client fd or -1
declare i32  @hal_tcp_connect(ptr %host, i64 %host_len, i32 %port) ; connect to IPv4/localhost:%port; fd or -1
declare i64  @hal_tcp_recv(i32 %fd, ptr %buf, i64 %len)   ; read up to %len bytes; >0 bytes, 0=EOF, -1=error
declare i64  @hal_tcp_send(i32 %fd, ptr %buf, i64 %len)   ; write all %len bytes; bytes written or -1
declare i32  @hal_tcp_poll_read(i32 %fd, i32 %timeout_ms) ; poll POLLIN: 1=readable/HUP, 0=timeout, -1=error
declare void @hal_tcp_close(i32 %fd)

; File I/O (POSIX open/pread/pwrite/fsync/unlink on host; stubs returning -1 / void on bare-metal unikernels)
; flags bitmask: bit 0 = read (1), bit 1 = write (2), bit 2 = create (4), bit 3 = trunc (8), bit 4 = append (16)
declare i32  @hal_file_open(ptr %path, i64 %path_len, i32 %flags)         ; returns fd or -1
declare void @hal_file_close(i32 %fd)
declare i64  @hal_file_pread(i32 %fd, ptr %buf, i64 %len, i64 %offset)    ; bytes read, 0=EOF, or -1
declare i64  @hal_file_pwrite(i32 %fd, ptr %buf, i64 %len, i64 %offset)   ; bytes written or -1
declare i64  @hal_file_size(i32 %fd)                                      ; file size in bytes or -1
declare i32  @hal_file_sync(i32 %fd)                                      ; fsync: 0 or -1
declare i32  @hal_file_delete(ptr %path, i64 %path_len)                   ; unlink: 0 or -1
declare i64  @hal_list_dir(ptr %path, i64 %plen, ptr %out_buf, i64 %out_cap) ; '\n'-separated names; len or -1
declare i32  @hal_file_stat(ptr %path, i64 %plen, ptr %out_size, ptr %out_is_dir) ; 0 on ok, -1 if missing

; UDP networking, OS CSPRNG & OS subcommand execution (POSIX/Darwin on host; VirtIO-Net/xorshift/stub on unikernels)
declare i32  @hal_udp_open(i32 %port)                                     ; bind UDP 0.0.0.0:%port (0=ephemeral); fd or -1
declare i64  @hal_udp_send(i32 %fd, ptr %host, i64 %hlen, i32 %port, ptr %buf, i64 %len)
declare i64  @hal_udp_recv(i32 %fd, ptr %buf, i64 %len, ptr %out_ip, ptr %out_port, i32 %timeout_ms)
declare void @hal_udp_close(i32 %fd)
declare i32  @hal_random_bytes(ptr %buf, i64 %len)                        ; CSPRNG bytes; 0 on ok, -1 on error
declare i64  @hal_popen_cmd(ptr %cmd, i64 %cmd_len, ptr %out_buf, i64 %out_cap) ; OS command stdout; bytes or -1

; Event-driven kqueue I/O poller & dynamic NIF loader (Darwin on host; stubs on bare-metal unikernels)
declare i32  @hal_kq_create()                                             ; returns kqueue fd or -1
declare i32  @hal_kq_watch_read(i32 %kq, i32 %fd, i64 %udata)             ; register EVFILT_READ EV_ONESHOT; 0 or -1
declare i32  @hal_kq_unwatch(i32 %kq, i32 %fd)                            ; remove EVFILT_READ; 0 or -1
declare i64  @hal_kq_poll(i32 %kq, ptr %out_fds, ptr %out_udata, i64 %max_ev, i32 %timeout_ms)
declare ptr  @hal_dlopen(ptr %path, i64 %len)                             ; dynamic library handle or null
declare ptr  @hal_dlsym(ptr %handle, ptr %sym, i64 %len)                  ; symbol address or null
```

### 4.2 Core BEAM VM (`ir/core/`)

```llvm
; Atom table
declare void @atom_init()
declare i64  @atom_intern(ptr %utf8, i64 %len)            ; returns tagged atom Eterm
declare ptr  @atom_name(i64 %atom_term, ptr %out_len)     ; returns utf8 ptr

; BEAM IFF loader & module registry
declare ptr  @beam_load_module(ptr %data, i64 %len)       ; returns %struct.Module* or null
declare ptr  @beam_find_module(i64 %mod_atom)             ; returns %struct.Module* or null
declare ptr  @beam_find_export(i64 %mod_atom, i64 %fun_atom, i64 %arity) ; returns %struct.Export*

; Per-process heap & generational copying GC
declare ptr  @heap_alloc(ptr %proc, i64 %words)
declare i64  @gc_collect(ptr %proc, i64 %need_words, i64 %live_x) ; 0=ok

; Execution & BIFs
; Slice return codes: 0=YIELD (reductions exhausted), 1=WAIT (blocked on receive),
;                     2=EXIT (process terminated), 3=TRAP
declare i64  @beam_exec_slice(ptr %proc)
declare i64  @beam_interp_fallback(ptr %proc)             ; JIT fallback to interpreter at proc->ip
declare i64  @bif_dispatch(ptr %proc, i64 %mod_atom, i64 %fun_atom, i64 %arity)
declare i64  @term_compare(i64 %a, i64 %b)                ; -1, 0, +1
declare void @term_print(i64 %term)

; ETS & persistent_term (ir/core/ets.ll)
declare void @ets_init()
declare i64  @ets_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)   ; returns result Eterm or THE_NON_VALUE
declare i64  @pterm_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) ; persistent_term:* dispatch

; Arbitrary-precision signed bignums (ir/core/bignum.ll)
declare i64  @bignum_from_i64(ptr %proc, i64 %val)
declare i64  @bignum_from_limbs(ptr %proc, i64 %sign, ptr %limbs, i64 %n)
declare i64  @bignum_add(ptr %proc, i64 %a, i64 %b)
declare i64  @bignum_sub(ptr %proc, i64 %a, i64 %b)
declare i64  @bignum_mul(ptr %proc, i64 %a, i64 %b)
declare i64  @bignum_div(ptr %proc, i64 %a, i64 %b)
declare i64  @bignum_rem(ptr %proc, i64 %a, i64 %b)
declare i64  @bignum_neg(ptr %proc, i64 %a)
declare i64  @bignum_abs(ptr %proc, i64 %a)
declare i64  @bignum_band(ptr %proc, i64 %a, i64 %b)
declare i64  @bignum_bor(ptr %proc, i64 %a, i64 %b)
declare i64  @bignum_bxor(ptr %proc, i64 %a, i64 %b)
declare i64  @bignum_bnot(ptr %proc, i64 %a)
declare i64  @bignum_bsl(ptr %proc, i64 %a, i64 %shift)
declare i64  @bignum_bsr(ptr %proc, i64 %a, i64 %shift)
declare i64  @bignum_cmp(i64 %a, i64 %b)
declare i64  @bignum_to_chars(i64 %term, i64 %base, ptr %out_buf, i64 %buf_cap)
declare i64  @bignum_from_str(ptr %proc, ptr %str, i64 %len, i64 %base)
declare void @bignum_print(i64 %term)

; Modern pure-IR cryptography (ir/core/crypto.ll)
declare void @crypto_sha256(ptr %data, i64 %len, ptr %out32)
declare void @crypto_sha512(ptr %data, i64 %len, ptr %out64)
declare i64  @crypto_hmac(i32 %alg, ptr %key, i64 %klen, ptr %data, i64 %dlen, ptr %out) ; alg: 1=sha1, 2=sha256, 3=sha512
declare void @crypto_aes_ctr(ptr %key, i32 %kbits, ptr %iv16, ptr %in, ptr %out, i64 %len)
declare i64  @crypto_aes_cbc(ptr %key, i32 %kbits, ptr %iv16, ptr %in, ptr %out, i64 %len, i32 %encrypt)
declare i64  @crypto_aes_gcm(ptr %key, i32 %kbits, ptr %iv, i64 %iv_len, ptr %aad, i64 %aad_len, ptr %in, i64 %len, ptr %out, ptr %tag16, i32 %encrypt)
declare i64  @crypto_chacha20_poly1305(ptr %key32, ptr %nonce12, ptr %aad, i64 %aad_len, ptr %in, i64 %len, ptr %out, ptr %tag16, i32 %encrypt)
declare void @crypto_x25519(ptr %scalar32, ptr %u32, ptr %out32)
declare void @crypto_ed25519_pubkey(ptr %seed32, ptr %pub32)
declare void @crypto_ed25519_sign(ptr %seed32, ptr %msg, i64 %mlen, ptr %sig64)
declare i32  @crypto_ed25519_verify(ptr %pub32, ptr %msg, i64 %mlen, ptr %sig64)

; Reclaiming copying GC & ref-counted off-heap ProcBins
declare i64  @gc_reclaim_copy(ptr %proc, i64 %live_x, i64 %need_words)
declare ptr  @procbin_alloc(i64 %byte_len)
declare void @procbin_incref(ptr %pb)
declare void @procbin_decref(ptr %pb)

; Pure LLVM IR NFA regex engine (ir/core/regex.ll)
declare i64  @re_match_nfa(ptr %pat, i64 %plen, ptr %subj, i64 %slen, i64 %start_pos, ptr %out_starts, ptr %out_ends, i64 %max_caps, i32 %caseless)

; Dynamic NIF Registry & Erlang enif_* C-ABI Bridge (ir/core/nif.ll)
declare i32  @nif_register_entry(ptr %entry_ptr, ptr %proc, i64 %load_info) ; 0 on ok
declare i64  @nif_dispatch(ptr %proc, i64 %mod_atom, i64 %fun_atom, i64 %arity, ptr %out_found)
; Also exports OTP C-ABI enif_* symbols: enif_get_{int,uint,long,int64,uint64,double,atom,atom_length,tuple,list_cell,list_length},
; enif_inspect_binary, enif_make_{int,uint,long,int64,uint64,double,atom,atom_len,existing_atom,tuple,tuple1..4,list_cell,new_binary,badarg},
; enif_is_{atom,binary,number,tuple,list,empty_list}, enif_{alloc,free,open_resource_type,alloc_resource,make_resource,get_resource,release_resource,priv_data}.
```

### 4.3 SMP/NUMA Runtime (`ir/runtime/`)

```llvm
; Top-level VM entry point called by platform boot code
declare i64  @xbeam_boot(ptr %beam_data, i64 %beam_len, i64 %entry_mod, i64 %entry_fun, i64 %entry_arity)

; Scheduler & NUMA management
declare i64  @sched_init(i64 %num_scheds)
declare void @sched_start_all()
declare void @sched_worker_loop(ptr %sched)
declare ptr  @numa_alloc_pages(i64 %numa_node, i64 %num_pages)
declare i64  @sched_dirty_cpu_count()
declare i64  @sched_dirty_io_count()
declare i32  @iopoll_watch(i32 %fd, i64 %owner_pid, i32 %mode)            ; mode: 0=false, 1=once, 2=true
declare void @iopoll_unwatch(i32 %fd)

; Process lifecycle & messaging
declare i64  @proc_spawn(ptr %parent, i64 %mod_atom, i64 %fun_atom, i64 %arity, ptr %args)
declare i64  @proc_send(i64 %dest_pid, i64 %msg_term)     ; returns msg_term
declare ptr  @proc_lookup(i64 %pid)                       ; returns %struct.Process* or null
declare void @proc_exit(ptr %proc, i64 %reason)

; OTP process primitives (refs, process dictionary, monitors, links, trap_exit, timers)
declare i64  @proc_make_ref()                             ; returns immediate ref (id << 6) | 0x2B
declare i64  @proc_dict_get(ptr %proc, i64 %key)          ; returns val or ATOM_UNDEFINED
declare i64  @proc_dict_put(ptr %proc, i64 %key, i64 %val); returns old val or ATOM_UNDEFINED
declare i64  @proc_dict_erase(ptr %proc, i64 %key)        ; returns old val or ATOM_UNDEFINED
declare i64  @proc_dict_get_all(ptr %proc)                ; returns list of {K, V} tuples
declare i64  @proc_monitor(ptr %caller, i64 %target_pid, i64 %ref) ; returns %ref
declare i64  @proc_demonitor(ptr %caller, i64 %ref, i64 %flush)    ; returns ATOM_TRUE
declare i64  @proc_link(ptr %caller, i64 %target_pid)     ; returns ATOM_TRUE
declare i64  @proc_unlink(ptr %caller, i64 %target_pid)   ; returns ATOM_TRUE
declare i64  @proc_set_trap_exit(ptr %proc, i64 %val)     ; val=0|1; returns old ATOM_TRUE|ATOM_FALSE
declare i64  @proc_send_exit(ptr %caller, i64 %target_pid, i64 %reason) ; erlang:exit/2
declare i64  @proc_is_alive(i64 %pid)                     ; returns 1 if live, 0 otherwise
declare i64  @proc_send_after(i64 %ms, i64 %dest, i64 %msg, i64 %ref) ; returns %ref
declare i64  @proc_cancel_timer(i64 %ref)                 ; returns remaining ms small int or ATOM_FALSE
declare i64  @proc_list_all(ptr %proc)                    ; returns list of live PIDs
declare i64  @proc_registered_all(ptr %proc)              ; returns list of registered atoms

; Lock-free 64-bit atomic arrays (ir/runtime/process.ll — backing atomics:* & counters:*)
declare ptr  @atomics_new(i64 %arity, i32 %signed)
declare i64  @atomics_get(ptr %arr, i64 %idx)
declare void @atomics_put(ptr %arr, i64 %idx, i64 %val)
declare i64  @atomics_add_get(ptr %arr, i64 %idx, i64 %incr)
declare i64  @atomics_exchange(ptr %arr, i64 %idx, i64 %val)
declare i64  @atomics_cas(ptr %arr, i64 %idx, i64 %exp, i64 %des, ptr %out_ok)
```

### 4.4 JIT Compiler (`ir/jit/`)

```llvm
declare void @jit_init()
declare void @jit_set_enabled(i64 %enabled)               ; 1=enabled (default), 0=interpreter-only (--no-jit)
declare i64  @jit_is_enabled()
declare i64  @jit_compile_module(ptr %mod)                ; 0=ok, non-zero=fallback to interpreter
declare i64  @jit_enter(ptr %proc, ptr %native_entry)     ; returns slice code (0/1/2)

; Architecture-specific backends (pure LLVM IR machine-code emitters)
declare i64  @jit_arm64_compile_module(ptr %mod)
declare i64  @jit_x86_64_compile_module(ptr %mod)
```

### 4.5 BEAM Bundle Format (`hal_load_beam_bundle`)

`hal_load_beam_bundle(ptr %out_buf_ptr, ptr %out_len_ptr)` returns either:
1. A single raw OTP 28 `.beam` file (starts with `"FOR1"`), OR
2. A multi-module `XBMB` bundle:
   - Bytes `0..3`: magic `"XBMB"` (`0x58 0x42 0x4D 0x42`)
   - Bytes `4..7`: little-endian `u32` `module_count`
   - Repeated `module_count` times: little-endian `u32` `byte_len`, followed by `byte_len` raw `.beam` bytes.

For bare-metal unikernels, the bundle is linked as a pure LLVM IR data module exposing:
```llvm
@_xbeam_bundle_start = external global [0 x i8]
@_xbeam_bundle_end   = external global [0 x i8]
```
(generated by `scripts/pack_bundle.py`, which emits a pure `.ll` file with `@_xbeam_bundle_start` and `@_xbeam_bundle_end`).

---

## 5. JIT Calling Convention (ARM64 & x86_64)

Every JIT-compiled BEAM module entry point conforms to the C ABI signature:

```llvm
i64 @jit_beam_entry(ptr %proc)
```

Return value in `x0` (ARM64) / `rax` (x86_64):
- `0` = `YIELD` (reductions `fcalls <= 0`; `proc->ip` saved to resume point)
- `1` = `WAIT` (blocked in `receive`; `proc->ip` saved to retry point)
- `2` = `EXIT` (normal return from top-level frame or unhandled exception; result in `xregs[0]`)

### Pinned Callee-Saved Registers Inside JIT Code

| Role | ARM64 | x86_64 | Notes |
|---|---|---|---|
| `%struct.Process*` | `x19` | `rbx` | Never clobbered by helper calls |
| `htop` (heap ptr) | `x20` | `r12` | Synced to/from `proc->htop` (+40) around runtime calls |
| `stop` (stack ptr) | `x21` | `r13` | Synced to/from `proc->stop` (+48) around runtime calls |
| `fcalls` (reductions) | `x22` | `r14` | Decremented on calls/loops; yield when `<= 0` |
| `&proc->xregs[0]` | `x23` | `r15` | `proc + 240`; `X[k]` is at `[x23 + k*8]` / `[r15 + k*8]` |
| Scratch / Temps | `x0..x15` | `rax,rcx,rdx,rsi,rdi,r8..r11` | Caller-saved |

### Runtime Helper Calls from JIT

Before calling any LLVM IR helper (`@heap_alloc`, `@bif_dispatch`, `@proc_send`, `@proc_spawn`, etc.):
1. Store `htop` -> `[proc + 40]`, `stop` -> `[proc + 48]`, `fcalls` -> `[proc + 16]`.
2. Pass arguments in standard C ABI registers (`x0..x7` on ARM64; `rdi, rsi, rdx, rcx, r8, r9` on x86_64).
3. Call helper (`blr` / `call`).
4. Reload `htop` <- `[proc + 40]`, `stop` <- `[proc + 48]`, `fcalls` <- `[proc + 16]`.

### W^X Discipline (Apple Silicon & Unikernels)

Before writing machine code into `%struct.JitBuffer`:
1. Call `@hal_jit_write_protect(0)`.
2. Emit instructions and patch branch relocations.
3. Call `@hal_jit_write_protect(1)`.
4. Call `@hal_icache_invalidate(base, cursor)`.
