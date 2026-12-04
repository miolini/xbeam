; =============================================================================
; ir/platform/host_windows_x86_64/hal.ll — Windows x86_64 Host HAL
; Pure LLVM 23 IR (opaque pointers) targeting x86_64-pc-windows-msvc.
; Uses Win32 APIs: kernel32, ws2_32, bcrypt, ucrtbase.
; Implements the complete docs/ABI.md HAL + CLI entry point @main.
; =============================================================================

target triple = "x86_64-pc-windows-msvc"
target datalayout = "e-m:w-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"

; -----------------------------------------------------------------------------
; Win32 / Winsock2 / BCrypt / UCRT External Declarations
; -----------------------------------------------------------------------------

; kernel32: Memory & JIT
declare ptr  @VirtualAlloc(ptr, i64, i32, i32)
declare i32  @VirtualFree(ptr, i64, i32)
declare ptr  @GetCurrentProcess()
declare i32  @FlushInstructionCache(ptr, ptr, i64)

; kernel32: SMP, NUMA, Time, Console, Process
declare i32  @GetActiveProcessorCount(i16)
declare i32  @GetNumaHighestNodeNumber(ptr)
declare ptr  @CreateThread(ptr, i64, ptr, ptr, i32, ptr)
declare i32  @SwitchToThread()
declare i32  @QueryPerformanceCounter(ptr)
declare i32  @QueryPerformanceFrequency(ptr)
declare ptr  @GetStdHandle(i32)
declare i32  @GetConsoleMode(ptr, ptr)
declare i32  @SetConsoleMode(ptr, i32)
declare void @ExitProcess(i32)

; kernel32: File I/O, Directory Scan, Dynamic Libraries
declare ptr  @CreateFileA(ptr, i32, i32, ptr, i32, i32, ptr)
declare i32  @CloseHandle(ptr)
declare i32  @ReadFile(ptr, ptr, i32, ptr, ptr)
declare i32  @WriteFile(ptr, ptr, i32, ptr, ptr)
declare i32  @GetFileSizeEx(ptr, ptr)
declare i32  @FlushFileBuffers(ptr)
declare i32  @DeleteFileA(ptr)
declare i32  @GetFileAttributesA(ptr)
declare ptr  @FindFirstFileA(ptr, ptr)
declare i32  @FindNextFileA(ptr, ptr)
declare i32  @FindClose(ptr)
declare ptr  @LoadLibraryA(ptr)
declare ptr  @GetProcAddress(ptr, ptr)

; ws2_32: Winsock2 TCP / UDP / WSAPoll
declare i32  @WSAStartup(i16, ptr)
declare i64  @socket(i32, i32, i32)
declare i32  @setsockopt(i64, i32, i32, ptr, i32)
declare i32  @bind(i64, ptr, i32)
declare i32  @listen(i64, i32)
declare i64  @accept(i64, ptr, ptr)
declare i32  @connect(i64, ptr, i32)
declare i32  @recv(i64, ptr, i32, i32)
declare i32  @send(i64, ptr, i32, i32)
declare i32  @sendto(i64, ptr, i32, i32, ptr, i32)
declare i32  @recvfrom(i64, ptr, i32, i32, ptr, ptr)
declare i32  @WSAPoll(ptr, i32, i32)
declare i32  @closesocket(i64)

; bcrypt: CSPRNG
declare i32  @BCryptGenRandom(ptr, ptr, i32, i32)

; ucrtbase: OS Ports / popen
declare ptr  @_popen(ptr, ptr)
declare i64  @fread(ptr, i64, i64, ptr)
declare i32  @_pclose(ptr)

; xbeam Runtime Entry Points
declare i64  @xbeam_boot(ptr, i64, i64, i64, i64)
declare void @atom_init()
declare i64  @atom_intern(ptr, i64)
declare void @jit_set_enabled(i64)

; -----------------------------------------------------------------------------
; Win32 Struct Types
; -----------------------------------------------------------------------------
%struct.OVERLAPPED  = type { i64, i64, i32, i32, ptr }
%struct.sockaddr_in = type { i16, i16, i32, [8 x i8] }
%struct.WSAPOLLFD   = type { i64, i16, i16 }
%struct.WinThreadCtx = type { ptr, ptr }

; -----------------------------------------------------------------------------
; Globals
; -----------------------------------------------------------------------------
@g_cpu_count    = internal global i64 0, align 8
@g_numa_count   = internal global i64 1, align 8
@g_qpc_freq     = internal global i64 0, align 8
@g_wsa_inited   = internal global i32 0, align 4
@g_bundle_buf   = internal global ptr null, align 8
@g_bundle_len   = internal global i64 0, align 8

; -pa directory search table (up to 32 dirs)
@g_pa_dirs      = internal global [32 x ptr] zeroinitializer, align 8
@g_pa_dir_count = internal global i64 0, align 8

; File handle table (i32 fd 0..255 -> Win32 HANDLE)
@g_win_files    = internal global [256 x ptr] zeroinitializer, align 8
@g_win_flock    = internal global i32 0, align 4

; Socket handle table (i32 fd 1..511 -> Win64 SOCKET; 0 = unused)
@g_win_socks    = internal global [512 x i64] zeroinitializer, align 8
@g_win_slock    = internal global i32 0, align 4

; WSAPoll-backed kqueue watch table (up to 128 watched fds)
@g_kq_fds       = internal global [128 x i32] zeroinitializer, align 4
@g_kq_udata     = internal global [128 x i64] zeroinitializer, align 8
@g_kq_used      = internal global [128 x i8]  zeroinitializer, align 1
@g_kq_lock      = internal global i32 0, align 4

; CLI string constants
@.str_smp      = private unnamed_addr constant [6 x i8]  c"--smp\00"
@.str_smp_s    = private unnamed_addr constant [5 x i8]  c"-smp\00"
@.str_numa     = private unnamed_addr constant [7 x i8]  c"--numa\00"
@.str_numa_s   = private unnamed_addr constant [6 x i8]  c"-numa\00"
@.str_no_jit   = private unnamed_addr constant [9 x i8]  c"--no-jit\00"
@.str_s        = private unnamed_addr constant [3 x i8]  c"-s\00"
@.str_pa       = private unnamed_addr constant [4 x i8]  c"-pa\00"
@.str_rb       = private unnamed_addr constant [2 x i8]  c"r\00"
@.str_localhost = private unnamed_addr constant [9 x i8] c"localhost"
@.str_usage    = private unnamed_addr constant [78 x i8] c"Usage: xbeam [--smp N] [--numa M] [--no-jit] [-pa dir] [-s mod fun] file.beam\0A"
@.str_err_open = private unnamed_addr constant [28 x i8] c"xbeam: failed to open .beam\0A"

; =============================================================================
; Internal Spinlock & String / Byte Helpers
; =============================================================================

define internal void @win_spin_lock(ptr %lk) {
entry:
  br label %loop
loop:
  %old = atomicrmw xchg ptr %lk, i32 1 acquire
  %free = icmp eq i32 %old, 0
  br i1 %free, label %done, label %spin
spin:
  call i32 @SwitchToThread()
  br label %loop
done:
  ret void
}

define internal void @win_spin_unlock(ptr %lk) {
entry:
  store atomic i32 0, ptr %lk release, align 4
  ret void
}

define internal void @win_zero(ptr %dst, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, %n
  br i1 %c, label %body, label %done
body:
  %p = getelementptr i8, ptr %dst, i64 %i
  store i8 0, ptr %p
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

define internal void @host_memcpy(ptr %dst, ptr %src, i64 %len) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, %len
  br i1 %c, label %body, label %done
body:
  %sp = getelementptr i8, ptr %src, i64 %i
  %dp = getelementptr i8, ptr %dst, i64 %i
  %v  = load i8, ptr %sp
  store i8 %v, ptr %dp
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

define internal i1 @host_has_nul(ptr %p, i64 %len) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %next ]
  %c = icmp slt i64 %i, %len
  br i1 %c, label %body, label %ok
body:
  %cp = getelementptr i8, ptr %p, i64 %i
  %v  = load i8, ptr %cp
  %z  = icmp eq i8 %v, 0
  br i1 %z, label %found, label %next
next:
  %ni = add i64 %i, 1
  br label %loop
found:
  ret i1 true
ok:
  ret i1 false
}

define internal i64 @host_strlen(ptr %s) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %next ]
  %p = getelementptr i8, ptr %s, i64 %i
  %v = load i8, ptr %p
  %z = icmp eq i8 %v, 0
  br i1 %z, label %done, label %next
next:
  %ni = add i64 %i, 1
  br label %loop
done:
  ret i64 %i
}

define internal i1 @host_streq(ptr %a, ptr %b) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %cont ]
  %pa = getelementptr i8, ptr %a, i64 %i
  %pb = getelementptr i8, ptr %b, i64 %i
  %va = load i8, ptr %pa
  %vb = load i8, ptr %pb
  %eq = icmp eq i8 %va, %vb
  br i1 %eq, label %chk_end, label %no
chk_end:
  %z = icmp eq i8 %va, 0
  br i1 %z, label %yes, label %cont
cont:
  %ni = add i64 %i, 1
  br label %loop
yes:
  ret i1 true
no:
  ret i1 false
}

define internal i64 @host_atoi(ptr %s) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %acc = phi i64 [ 0, %entry ], [ %nacc, %body ]
  %p = getelementptr i8, ptr %s, i64 %i
  %v = load i8, ptr %p
  %ge0 = icmp uge i8 %v, 48
  %le9 = icmp ule i8 %v, 57
  %dig = and i1 %ge0, %le9
  br i1 %dig, label %body, label %done
body:
  %d64 = zext i8 %v to i64
  %d   = sub i64 %d64, 48
  %m   = mul i64 %acc, 10
  %nacc = add i64 %m, %d
  %ni  = add i64 %i, 1
  br label %loop
done:
  ret i64 %acc
}

define internal void @host_put_u32_le(ptr %dst, i32 %val) {
entry:
  %b0 = trunc i32 %val to i8
  %s1 = lshr i32 %val, 8
  %s2 = lshr i32 %val, 16
  %s3 = lshr i32 %val, 24
  %b1 = trunc i32 %s1 to i8
  %b2 = trunc i32 %s2 to i8
  %b3 = trunc i32 %s3 to i8
  %p1 = getelementptr i8, ptr %dst, i64 1
  %p2 = getelementptr i8, ptr %dst, i64 2
  %p3 = getelementptr i8, ptr %dst, i64 3
  store i8 %b0, ptr %dst
  store i8 %b1, ptr %p1
  store i8 %b2, ptr %p2
  store i8 %b3, ptr %p3
  ret void
}

define internal i1 @host_ends_with_beam(ptr %name, i64 %len) {
entry:
  %ok_len = icmp sge i64 %len, 6
  br i1 %ok_len, label %chk, label %no
chk:
  %o0 = sub i64 %len, 5
  %o1 = sub i64 %len, 4
  %o2 = sub i64 %len, 3
  %o3 = sub i64 %len, 2
  %o4 = sub i64 %len, 1
  %p0 = getelementptr i8, ptr %name, i64 %o0
  %p1 = getelementptr i8, ptr %name, i64 %o1
  %p2 = getelementptr i8, ptr %name, i64 %o2
  %p3 = getelementptr i8, ptr %name, i64 %o3
  %p4 = getelementptr i8, ptr %name, i64 %o4
  %c0 = load i8, ptr %p0
  %c1 = load i8, ptr %p1
  %c2 = load i8, ptr %p2
  %c3 = load i8, ptr %p3
  %c4 = load i8, ptr %p4
  %e0 = icmp eq i8 %c0, 46  ; '.'
  %e1 = icmp eq i8 %c1, 98  ; 'b'
  %e2 = icmp eq i8 %c2, 101 ; 'e'
  %e3 = icmp eq i8 %c3, 97  ; 'a'
  %e4 = icmp eq i8 %c4, 109 ; 'm'
  %a0 = and i1 %e0, %e1
  %a1 = and i1 %e2, %e3
  %a2 = and i1 %a0, %a1
  %ok = and i1 %a2, %e4
  ret i1 %ok
no:
  ret i1 false
}

; =============================================================================
; Memory & JIT Allocation (VirtualAlloc / VirtualFree / FlushInstructionCache)
; =============================================================================

define ptr @hal_alloc_pages(i64 %num_pages, i64 %numa_node) {
entry:
  %bad = icmp sle i64 %num_pages, 0
  br i1 %bad, label %ret_null, label %do_alloc
ret_null:
  ret ptr null
do_alloc:
  %bytes = shl i64 %num_pages, 12
  ; MEM_COMMIT | MEM_RESERVE = 0x3000 (12288), PAGE_READWRITE = 0x04
  %p = call ptr @VirtualAlloc(ptr null, i64 %bytes, i32 12288, i32 4)
  ret ptr %p
}

define void @hal_free_pages(ptr %addr, i64 %num_pages) {
entry:
  %is_null = icmp eq ptr %addr, null
  br i1 %is_null, label %done, label %do_free
do_free:
  ; MEM_RELEASE = 0x8000 (32768)
  call i32 @VirtualFree(ptr %addr, i64 0, i32 32768)
  br label %done
done:
  ret void
}

define ptr @hal_alloc_jit_pages(i64 %num_pages) {
entry:
  %bad = icmp sle i64 %num_pages, 0
  br i1 %bad, label %ret_null, label %do_alloc
ret_null:
  ret ptr null
do_alloc:
  %bytes = shl i64 %num_pages, 12
  ; MEM_COMMIT | MEM_RESERVE = 0x3000 (12288), PAGE_EXECUTE_READWRITE = 0x40 (64)
  %p = call ptr @VirtualAlloc(ptr null, i64 %bytes, i32 12288, i32 64)
  ret ptr %p
}

define void @hal_jit_write_protect(i64 %enable) {
entry:
  ; Windows x86_64 PAGE_EXECUTE_READWRITE does not require W^X toggle
  ret void
}

define void @hal_icache_invalidate(ptr %addr, i64 %len) {
entry:
  %proc = call ptr @GetCurrentProcess()
  call i32 @FlushInstructionCache(ptr %proc, ptr %addr, i64 %len)
  ret void
}

; =============================================================================
; Console Output, Monotonic Time, SMP & NUMA Topology, Threading, Halt
; =============================================================================

define void @hal_putc(i8 %ch) {
entry:
  %buf = alloca i8, align 1
  store i8 %ch, ptr %buf
  call i64 @hal_write(ptr %buf, i64 1)
  ret void
}

define i64 @hal_write(ptr %buf, i64 %len) {
entry:
  %bad = icmp sle i64 %len, 0
  br i1 %bad, label %ret0, label %do_w
ret0:
  ret i64 0
do_w:
  %h = call ptr @GetStdHandle(i32 -11) ; STD_OUTPUT_HANDLE
  %written = alloca i32, align 4
  store i32 0, ptr %written
  %len32 = trunc i64 %len to i32
  %ok = call i32 @WriteFile(ptr %h, ptr %buf, i32 %len32, ptr %written, ptr null)
  %is_ok = icmp ne i32 %ok, 0
  br i1 %is_ok, label %ret_n, label %ret_err
ret_n:
  %w = load i32, ptr %written
  %w64 = zext i32 %w to i64
  ret i64 %w64
ret_err:
  ret i64 -1
}

define i64 @hal_time_ns() {
entry:
  %cnt  = alloca i64, align 8
  %freq0 = load i64, ptr @g_qpc_freq, align 8
  %need_f = icmp sle i64 %freq0, 0
  br i1 %need_f, label %init_f, label %read_c
init_f:
  %fbuf = alloca i64, align 8
  store i64 10000000, ptr %fbuf
  call i32 @QueryPerformanceFrequency(ptr %fbuf)
  %fv = load i64, ptr %fbuf
  %ok_f = icmp sgt i64 %fv, 0
  %f_use = select i1 %ok_f, i64 %fv, i64 10000000
  store i64 %f_use, ptr @g_qpc_freq, align 8
  br label %read_c
read_c:
  %freq = phi i64 [ %freq0, %entry ], [ %f_use, %init_f ]
  store i64 0, ptr %cnt
  call i32 @QueryPerformanceCounter(ptr %cnt)
  %c = load i64, ptr %cnt
  ; (c / freq) * 1e9 + ((c % freq) * 1e9) / freq (avoids 64-bit overflow)
  %sec = sdiv i64 %c, %freq
  %rem = srem i64 %c, %freq
  %ns0 = mul i64 %sec, 1000000000
  %rn  = mul i64 %rem, 1000000000
  %ns1 = sdiv i64 %rn, %freq
  %tot = add i64 %ns0, %ns1
  ret i64 %tot
}

define i64 @hal_cpu_count() {
entry:
  %cached = load i64, ptr @g_cpu_count, align 8
  %has = icmp sgt i64 %cached, 0
  br i1 %has, label %ret_cached, label %detect
ret_cached:
  ret i64 %cached
detect:
  %n32 = call i32 @GetActiveProcessorCount(i16 -1)
  %n64 = zext i32 %n32 to i64
  %lt1 = icmp slt i64 %n64, 1
  %c1  = select i1 %lt1, i64 1, i64 %n64
  %gt64 = icmp sgt i64 %c1, 64
  %clamped = select i1 %gt64, i64 64, i64 %c1
  store i64 %clamped, ptr @g_cpu_count, align 8
  ret i64 %clamped
}

define i64 @hal_numa_node_count() {
entry:
  %n = load i64, ptr @g_numa_count, align 8
  %ok = icmp sgt i64 %n, 0
  br i1 %ok, label %ret_n, label %detect
ret_n:
  ret i64 %n
detect:
  %hi = alloca i32, align 4
  store i32 0, ptr %hi
  %rc = call i32 @GetNumaHighestNodeNumber(ptr %hi)
  %ok_rc = icmp ne i32 %rc, 0
  %hv = load i32, ptr %hi
  %h64 = zext i32 %hv to i64
  %cnt0 = add i64 %h64, 1
  %cnt1 = select i1 %ok_rc, i64 %cnt0, i64 1
  store i64 %cnt1, ptr @g_numa_count, align 8
  ret i64 %cnt1
}

define i64 @hal_cpu_to_numa(i64 %cpu_id) {
entry:
  %nodes = call i64 @hal_numa_node_count()
  %cpus  = call i64 @hal_cpu_count()
  %per0  = sdiv i64 %cpus, %nodes
  %lt1   = icmp slt i64 %per0, 1
  %per   = select i1 %lt1, i64 1, i64 %per0
  %nid0  = sdiv i64 %cpu_id, %per
  %ge    = icmp sge i64 %nid0, %nodes
  %n_m1  = sub i64 %nodes, 1
  %nid   = select i1 %ge, i64 %n_m1, i64 %nid0
  ret i64 %nid
}

define internal i32 @win_thread_trampoline(ptr %ctx) {
entry:
  %fp = getelementptr %struct.WinThreadCtx, ptr %ctx, i32 0, i32 0
  %ap = getelementptr %struct.WinThreadCtx, ptr %ctx, i32 0, i32 1
  %fn = load ptr, ptr %fp
  %arg = load ptr, ptr %ap
  call void @hal_free_pages(ptr %ctx, i64 1)
  call void %fn(ptr %arg)
  ret i32 0
}

define i64 @hal_spawn_cpu_thread(i64 %cpu_id, ptr %entry_fn, ptr %arg) {
entry:
  %ctx = call ptr @hal_alloc_pages(i64 1, i64 0)
  %bad = icmp eq ptr %ctx, null
  br i1 %bad, label %err, label %go
err:
  ret i64 -1
go:
  %fp = getelementptr %struct.WinThreadCtx, ptr %ctx, i32 0, i32 0
  %ap = getelementptr %struct.WinThreadCtx, ptr %ctx, i32 0, i32 1
  store ptr %entry_fn, ptr %fp
  store ptr %arg, ptr %ap
  %tid = alloca i32, align 4
  %h = call ptr @CreateThread(ptr null, i64 0, ptr @win_thread_trampoline, ptr %ctx, i32 0, ptr %tid)
  %ok = icmp ne ptr %h, null
  br i1 %ok, label %spawn_ok, label %spawn_err
spawn_ok:
  call i32 @CloseHandle(ptr %h)
  ret i64 0
spawn_err:
  call void @hal_free_pages(ptr %ctx, i64 1)
  ret i64 -1
}

define void @hal_yield() {
entry:
  call i32 @SwitchToThread()
  ret void
}

define void @hal_halt(i64 %exit_code) {
entry:
  %c32 = trunc i64 %exit_code to i32
  call void @ExitProcess(i32 %c32)
  unreachable
}

define i64 @hal_load_beam_bundle(ptr %out_buf_ptr, ptr %out_len_ptr) {
entry:
  %buf = load ptr, ptr @g_bundle_buf, align 8
  %len = load i64, ptr @g_bundle_len, align 8
  store ptr %buf, ptr %out_buf_ptr, align 8
  store i64 %len, ptr %out_len_ptr, align 8
  %ok = icmp ne ptr %buf, null
  %rc = select i1 %ok, i64 0, i64 -1
  ret i64 %rc
}

; =============================================================================
; Winsock2 Networking (TCP + UDP + WSAPoll + kqueue-compatible Watch Poller)
; =============================================================================

define internal void @win_wsa_init() {
entry:
  %inited = load atomic i32, ptr @g_wsa_inited acquire, align 4
  %done = icmp ne i32 %inited, 0
  br i1 %done, label %ret_ok, label %do_init
do_init:
  %wsa = alloca [408 x i8], align 8
  call i32 @WSAStartup(i16 514, ptr %wsa) ; 0x0202
  store atomic i32 1, ptr @g_wsa_inited release, align 4
  br label %ret_ok
ret_ok:
  ret void
}

define internal i32 @win_sock_alloc(i64 %s) {
entry:
  call void @win_spin_lock(ptr @g_win_slock)
  br label %loop
loop:
  %i = phi i64 [ 1, %entry ], [ %ni, %next ]
  %c = icmp slt i64 %i, 512
  br i1 %c, label %body, label %full
body:
  %p = getelementptr [512 x i64], ptr @g_win_socks, i64 0, i64 %i
  %v = load i64, ptr %p
  %empty = icmp eq i64 %v, 0
  br i1 %empty, label %found, label %next
next:
  %ni = add i64 %i, 1
  br label %loop
found:
  store i64 %s, ptr %p
  call void @win_spin_unlock(ptr @g_win_slock)
  %fd = trunc i64 %i to i32
  ret i32 %fd
full:
  call void @win_spin_unlock(ptr @g_win_slock)
  ret i32 -1
}

define internal i64 @win_sock_get(i32 %fd) {
entry:
  %lo = icmp sge i32 %fd, 1
  %hi = icmp slt i32 %fd, 512
  %ok = and i1 %lo, %hi
  br i1 %ok, label %get, label %bad
get:
  %i64 = zext i32 %fd to i64
  %p = getelementptr [512 x i64], ptr @g_win_socks, i64 0, i64 %i64
  %s = load i64, ptr %p
  %valid = icmp ne i64 %s, 0
  %r = select i1 %valid, i64 %s, i64 -1
  ret i64 %r
bad:
  ret i64 -1
}

define internal void @win_sock_free(i32 %fd) {
entry:
  %lo = icmp sge i32 %fd, 1
  %hi = icmp slt i32 %fd, 512
  %ok = and i1 %lo, %hi
  br i1 %ok, label %do_free, label %done
do_free:
  call void @win_spin_lock(ptr @g_win_slock)
  %i64 = zext i32 %fd to i64
  %p = getelementptr [512 x i64], ptr @g_win_socks, i64 0, i64 %i64
  %s = load i64, ptr %p
  store i64 0, ptr %p
  call void @win_spin_unlock(ptr @g_win_slock)
  %valid = icmp ne i64 %s, 0
  br i1 %valid, label %close_s, label %done
close_s:
  call i32 @closesocket(i64 %s)
  br label %done
done:
  ret void
}

define internal i16 @win_htons(i32 %port) {
entry:
  %lo = and i32 %port, 255
  %hi = lshr i32 %port, 8
  %hi8 = and i32 %hi, 255
  %s = shl i32 %lo, 8
  %r32 = or i32 %s, %hi8
  %r16 = trunc i32 %r32 to i16
  ret i16 %r16
}

define internal i1 @host_parse_ipv4(ptr %s, i64 %len, ptr %out4) {
entry:
  %is9 = icmp eq i64 %len, 9
  br i1 %is9, label %chk_lh, label %parse_quad
chk_lh:
  br label %lh_loop
lh_loop:
  %li = phi i64 [ 0, %chk_lh ], [ %nli, %lh_next ]
  %lc = icmp slt i64 %li, 9
  br i1 %lc, label %lh_body, label %ret_lh
lh_body:
  %sp = getelementptr i8, ptr %s, i64 %li
  %lp = getelementptr [9 x i8], ptr @.str_localhost, i64 0, i64 %li
  %sv = load i8, ptr %sp
  %lv = load i8, ptr %lp
  %eq = icmp eq i8 %sv, %lv
  br i1 %eq, label %lh_next, label %parse_quad
lh_next:
  %nli = add i64 %li, 1
  br label %lh_loop
ret_lh:
  store i8 127, ptr %out4
  %o1 = getelementptr i8, ptr %out4, i64 1
  %o2 = getelementptr i8, ptr %out4, i64 2
  %o3 = getelementptr i8, ptr %out4, i64 3
  store i8 0, ptr %o1
  store i8 0, ptr %o2
  store i8 1, ptr %o3
  ret i1 true

parse_quad:
  br label %qloop
qloop:
  %idx = phi i64 [ 0, %parse_quad ], [ %nidx, %q_dig ], [ %nidx_d, %q_dot ]
  %oct = phi i64 [ 0, %parse_quad ], [ %oct, %q_dig ], [ %noct, %q_dot ]
  %val = phi i32 [ 0, %parse_quad ], [ %nval, %q_dig ], [ 0, %q_dot ]
  %has = phi i1  [ false, %parse_quad ], [ true, %q_dig ], [ false, %q_dot ]
  %more = icmp slt i64 %idx, %len
  br i1 %more, label %qbody, label %qfin
qbody:
  %cp = getelementptr i8, ptr %s, i64 %idx
  %ch = load i8, ptr %cp
  %is_dot = icmp eq i8 %ch, 46
  br i1 %is_dot, label %chk_dot, label %chk_dig
chk_dot:
  %ok_d0 = icmp slt i64 %oct, 3
  %ok_d1 = and i1 %ok_d0, %has
  br i1 %ok_d1, label %q_dot, label %bad
q_dot:
  %op = getelementptr i8, ptr %out4, i64 %oct
  %vb = trunc i32 %val to i8
  store i8 %vb, ptr %op
  %noct = add i64 %oct, 1
  %nidx_d = add i64 %idx, 1
  br label %qloop
chk_dig:
  %ge0 = icmp uge i8 %ch, 48
  %le9 = icmp ule i8 %ch, 57
  %dig = and i1 %ge0, %le9
  br i1 %dig, label %q_dig_chk, label %bad
q_dig_chk:
  %d32 = zext i8 %ch to i32
  %d   = sub i32 %d32, 48
  %m   = mul i32 %val, 10
  %nval = add i32 %m, %d
  %oob = icmp sgt i32 %nval, 255
  br i1 %oob, label %bad, label %q_dig
q_dig:
  %nidx = add i64 %idx, 1
  br label %qloop
qfin:
  %ok_f0 = icmp eq i64 %oct, 3
  %ok_f1 = and i1 %ok_f0, %has
  br i1 %ok_f1, label %ok_last, label %bad
ok_last:
  %op3 = getelementptr i8, ptr %out4, i64 3
  %vb3 = trunc i32 %val to i8
  store i8 %vb3, ptr %op3
  ret i1 true
bad:
  ret i1 false
}

define i32 @hal_tcp_listen(i32 %port) {
entry:
  call void @win_wsa_init()
  %s = call i64 @socket(i32 2, i32 1, i32 6) ; AF_INET, SOCK_STREAM, IPPROTO_TCP
  %bad = icmp eq i64 %s, -1
  br i1 %bad, label %err, label %opt
opt:
  %one = alloca i32, align 4
  store i32 1, ptr %one
  ; SOL_SOCKET = 0xFFFF (65535), SO_REUSEADDR = 4
  call i32 @setsockopt(i64 %s, i32 65535, i32 4, ptr %one, i32 4)
  %sa = alloca %struct.sockaddr_in, align 4
  call void @win_zero(ptr %sa, i64 16)
  %pf = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 0
  %pp = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 1
  store i16 2, ptr %pf ; AF_INET
  %pbe = call i16 @win_htons(i32 %port)
  store i16 %pbe, ptr %pp
  %brc = call i32 @bind(i64 %s, ptr %sa, i32 16)
  %bok = icmp eq i32 %brc, 0
  br i1 %bok, label %do_listen, label %close_err
do_listen:
  %lrc = call i32 @listen(i64 %s, i32 128)
  %lok = icmp eq i32 %lrc, 0
  br i1 %lok, label %reg, label %close_err
reg:
  %fd = call i32 @win_sock_alloc(i64 %s)
  %ok_fd = icmp sge i32 %fd, 0
  br i1 %ok_fd, label %ret_fd, label %close_err
ret_fd:
  ret i32 %fd
close_err:
  call i32 @closesocket(i64 %s)
  br label %err
err:
  ret i32 -1
}

define i32 @hal_tcp_accept(i32 %listen_fd) {
entry:
  %s = call i64 @win_sock_get(i32 %listen_fd)
  %bad = icmp eq i64 %s, -1
  br i1 %bad, label %err, label %go
go:
  %cs = call i64 @accept(i64 %s, ptr null, ptr null)
  %cbad = icmp eq i64 %cs, -1
  br i1 %cbad, label %err, label %reg
reg:
  %cfd = call i32 @win_sock_alloc(i64 %cs)
  %ok = icmp sge i32 %cfd, 0
  br i1 %ok, label %ret_c, label %close_c
ret_c:
  ret i32 %cfd
close_c:
  call i32 @closesocket(i64 %cs)
  br label %err
err:
  ret i32 -1
}

define i64 @hal_tcp_recv(i32 %fd, ptr %buf, i64 %len) {
entry:
  %bad_l = icmp sle i64 %len, 0
  br i1 %bad_l, label %ret_z, label %go
ret_z:
  %neg = icmp slt i64 %len, 0
  %rz = select i1 %neg, i64 -1, i64 0
  ret i64 %rz
go:
  %s = call i64 @win_sock_get(i32 %fd)
  %bad = icmp eq i64 %s, -1
  br i1 %bad, label %err, label %do_r
do_r:
  %l32 = trunc i64 %len to i32
  %rc = call i32 @recv(i64 %s, ptr %buf, i32 %l32, i32 0)
  %r64 = sext i32 %rc to i64
  ret i64 %r64
err:
  ret i64 -1
}

define i64 @hal_tcp_send(i32 %fd, ptr %buf, i64 %len) {
entry:
  %neg = icmp slt i64 %len, 0
  br i1 %neg, label %err, label %chk0
chk0:
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ret0, label %go
ret0:
  ret i64 0
go:
  %s = call i64 @win_sock_get(i32 %fd)
  %bad = icmp eq i64 %s, -1
  br i1 %bad, label %err, label %loop
loop:
  %sent = phi i64 [ 0, %go ], [ %nsent, %cont ]
  %more = icmp slt i64 %sent, %len
  br i1 %more, label %body, label %done
body:
  %rem = sub i64 %len, %sent
  %r32 = trunc i64 %rem to i32
  %p   = getelementptr i8, ptr %buf, i64 %sent
  %rc  = call i32 @send(i64 %s, ptr %p, i32 %r32, i32 0)
  %ok  = icmp sgt i32 %rc, 0
  br i1 %ok, label %cont, label %err
cont:
  %rc64 = sext i32 %rc to i64
  %nsent = add i64 %sent, %rc64
  br label %loop
done:
  ret i64 %sent
err:
  ret i64 -1
}

define void @hal_tcp_close(i32 %fd) {
entry:
  call void @win_sock_free(i32 %fd)
  ret void
}

define i32 @hal_tcp_poll_read(i32 %fd, i32 %timeout_ms) {
entry:
  %bad_t = icmp slt i32 %timeout_ms, -1
  br i1 %bad_t, label %err, label %go
go:
  %s = call i64 @win_sock_get(i32 %fd)
  %bad = icmp eq i64 %s, -1
  br i1 %bad, label %err, label %do_poll
do_poll:
  %pfd = alloca %struct.WSAPOLLFD, align 8
  %f0 = getelementptr %struct.WSAPOLLFD, ptr %pfd, i32 0, i32 0
  %f1 = getelementptr %struct.WSAPOLLFD, ptr %pfd, i32 0, i32 1
  %f2 = getelementptr %struct.WSAPOLLFD, ptr %pfd, i32 0, i32 2
  store i64 %s, ptr %f0
  store i16 256, ptr %f1 ; POLLRDNORM
  store i16 0,   ptr %f2
  %rc = call i32 @WSAPoll(ptr %pfd, i32 1, i32 %timeout_ms)
  %gt0 = icmp sgt i32 %rc, 0
  br i1 %gt0, label %chk_rev, label %ret_rc
chk_rev:
  %rev = load i16, ptr %f2
  %err_m = and i16 %rev, 5 ; POLLERR(1) | POLLNVAL(4)
  %is_err = icmp ne i16 %err_m, 0
  %res = select i1 %is_err, i32 -1, i32 1
  ret i32 %res
ret_rc:
  ret i32 %rc
err:
  ret i32 -1
}

define i32 @hal_tcp_connect(ptr %host, i64 %host_len, i32 %port) {
entry:
  call void @win_wsa_init()
  %ip4 = alloca [4 x i8], align 4
  %ok_ip = call i1 @host_parse_ipv4(ptr %host, i64 %host_len, ptr %ip4)
  br i1 %ok_ip, label %mk_sock, label %err
mk_sock:
  %s = call i64 @socket(i32 2, i32 1, i32 6)
  %bad = icmp eq i64 %s, -1
  br i1 %bad, label %err, label %do_conn
do_conn:
  %sa = alloca %struct.sockaddr_in, align 4
  call void @win_zero(ptr %sa, i64 16)
  %pf = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 0
  %pp = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 1
  %pa = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 2
  store i16 2, ptr %pf
  %pbe = call i16 @win_htons(i32 %port)
  store i16 %pbe, ptr %pp
  %addr32 = load i32, ptr %ip4
  store i32 %addr32, ptr %pa
  %rc = call i32 @connect(i64 %s, ptr %sa, i32 16)
  %ok = icmp eq i32 %rc, 0
  br i1 %ok, label %reg, label %close_err
reg:
  %fd = call i32 @win_sock_alloc(i64 %s)
  %ok_fd = icmp sge i32 %fd, 0
  br i1 %ok_fd, label %ret_fd, label %close_err
ret_fd:
  ret i32 %fd
close_err:
  call i32 @closesocket(i64 %s)
  br label %err
err:
  ret i32 -1
}

define i32 @hal_udp_open(i32 %port) {
entry:
  call void @win_wsa_init()
  %s = call i64 @socket(i32 2, i32 2, i32 17) ; AF_INET, SOCK_DGRAM, IPPROTO_UDP
  %bad = icmp eq i64 %s, -1
  br i1 %bad, label %err, label %opt
opt:
  %one = alloca i32, align 4
  store i32 1, ptr %one
  call i32 @setsockopt(i64 %s, i32 65535, i32 4, ptr %one, i32 4)
  %sa = alloca %struct.sockaddr_in, align 4
  call void @win_zero(ptr %sa, i64 16)
  %pf = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 0
  %pp = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 1
  store i16 2, ptr %pf
  %pbe = call i16 @win_htons(i32 %port)
  store i16 %pbe, ptr %pp
  %brc = call i32 @bind(i64 %s, ptr %sa, i32 16)
  %bok = icmp eq i32 %brc, 0
  br i1 %bok, label %reg, label %close_err
reg:
  %fd = call i32 @win_sock_alloc(i64 %s)
  %ok = icmp sge i32 %fd, 0
  br i1 %ok, label %ret_fd, label %close_err
ret_fd:
  ret i32 %fd
close_err:
  call i32 @closesocket(i64 %s)
  br label %err
err:
  ret i32 -1
}

define i64 @hal_udp_send(i32 %fd, ptr %host, i64 %hlen, i32 %port, ptr %buf, i64 %len) {
entry:
  %neg = icmp slt i64 %len, 0
  br i1 %neg, label %err, label %go
go:
  %s = call i64 @win_sock_get(i32 %fd)
  %bad = icmp eq i64 %s, -1
  br i1 %bad, label %err, label %parse
parse:
  %ip4 = alloca [4 x i8], align 4
  %ok_ip = call i1 @host_parse_ipv4(ptr %host, i64 %hlen, ptr %ip4)
  br i1 %ok_ip, label %do_send, label %err
do_send:
  %sa = alloca %struct.sockaddr_in, align 4
  call void @win_zero(ptr %sa, i64 16)
  %pf = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 0
  %pp = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 1
  %pa = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 2
  store i16 2, ptr %pf
  %pbe = call i16 @win_htons(i32 %port)
  store i16 %pbe, ptr %pp
  %addr32 = load i32, ptr %ip4
  store i32 %addr32, ptr %pa
  %l32 = trunc i64 %len to i32
  %rc = call i32 @sendto(i64 %s, ptr %buf, i32 %l32, i32 0, ptr %sa, i32 16)
  %r64 = sext i32 %rc to i64
  ret i64 %r64
err:
  ret i64 -1
}

define i64 @hal_udp_recv(i32 %fd, ptr %buf, i64 %len, ptr %out_ip, ptr %out_port, i32 %timeout_ms) {
entry:
  %s = call i64 @win_sock_get(i32 %fd)
  %bad = icmp eq i64 %s, -1
  br i1 %bad, label %err, label %chk_to
chk_to:
  %has_to = icmp sge i32 %timeout_ms, 0
  br i1 %has_to, label %do_poll, label %do_recv
do_poll:
  %pr = call i32 @hal_tcp_poll_read(i32 %fd, i32 %timeout_ms)
  %is0 = icmp eq i32 %pr, 0
  br i1 %is0, label %ret_to, label %chk_pe
ret_to:
  ret i64 -2
chk_pe:
  %ok_p = icmp sgt i32 %pr, 0
  br i1 %ok_p, label %do_recv, label %err
do_recv:
  %sa = alloca %struct.sockaddr_in, align 4
  %salen = alloca i32, align 4
  store i32 16, ptr %salen
  %l32 = trunc i64 %len to i32
  %rc = call i32 @recvfrom(i64 %s, ptr %buf, i32 %l32, i32 0, ptr %sa, ptr %salen)
  %lt0 = icmp slt i32 %rc, 0
  br i1 %lt0, label %err, label %fill_out
fill_out:
  %has_ip = icmp ne ptr %out_ip, null
  br i1 %has_ip, label %set_ip, label %chk_port
set_ip:
  %pa = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 2
  %av = load i32, ptr %pa
  store i32 %av, ptr %out_ip
  br label %chk_port
chk_port:
  %has_pt = icmp ne ptr %out_port, null
  br i1 %has_pt, label %set_pt, label %ret_ok
set_pt:
  %pp = getelementptr %struct.sockaddr_in, ptr %sa, i32 0, i32 1
  %pbe = load i16, ptr %pp
  %pbe32 = zext i16 %pbe to i32
  %ph16 = call i16 @win_htons(i32 %pbe32)
  %ph32 = zext i16 %ph16 to i32
  store i32 %ph32, ptr %out_port
  br label %ret_ok
ret_ok:
  %r64 = sext i32 %rc to i64
  ret i64 %r64
err:
  ret i64 -1
}

define void @hal_udp_close(i32 %fd) {
entry:
  call void @win_sock_free(i32 %fd)
  ret void
}

; WSAPoll-backed event poller (@hal_kq_*)
define i32 @hal_kq_create() {
entry:
  call void @win_wsa_init()
  ret i32 1
}

define i32 @hal_kq_watch_read(i32 %kq, i32 %fd, i64 %udata) {
entry:
  call void @win_spin_lock(ptr @g_kq_lock)
  br label %find_loop
find_loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %f_next ]
  %free_idx = phi i64 [ -1, %entry ], [ %nfree, %f_next ]
  %c = icmp slt i64 %i, 128
  br i1 %c, label %f_body, label %f_done
f_body:
  %up = getelementptr [128 x i8], ptr @g_kq_used, i64 0, i64 %i
  %uv = load i8, ptr %up
  %used = icmp ne i8 %uv, 0
  br i1 %used, label %chk_match, label %rec_free
chk_match:
  %fp = getelementptr [128 x i32], ptr @g_kq_fds, i64 0, i64 %i
  %fv = load i32, ptr %fp
  %eq = icmp eq i32 %fv, %fd
  br i1 %eq, label %upd_slot, label %f_next
rec_free:
  %no_free = icmp slt i64 %free_idx, 0
  %nfree0 = select i1 %no_free, i64 %i, i64 %free_idx
  br label %f_next
f_next:
  %nfree = phi i64 [ %free_idx, %chk_match ], [ %nfree0, %rec_free ]
  %ni = add i64 %i, 1
  br label %find_loop
upd_slot:
  %ud0 = getelementptr [128 x i64], ptr @g_kq_udata, i64 0, i64 %i
  store i64 %udata, ptr %ud0
  call void @win_spin_unlock(ptr @g_kq_lock)
  ret i32 0
f_done:
  %has_f = icmp sge i64 %free_idx, 0
  br i1 %has_f, label %ins_slot, label %full
ins_slot:
  %up1 = getelementptr [128 x i8], ptr @g_kq_used, i64 0, i64 %free_idx
  %fp1 = getelementptr [128 x i32], ptr @g_kq_fds, i64 0, i64 %free_idx
  %ud1 = getelementptr [128 x i64], ptr @g_kq_udata, i64 0, i64 %free_idx
  store i8 1, ptr %up1
  store i32 %fd, ptr %fp1
  store i64 %udata, ptr %ud1
  call void @win_spin_unlock(ptr @g_kq_lock)
  ret i32 0
full:
  call void @win_spin_unlock(ptr @g_kq_lock)
  ret i32 -1
}

define i32 @hal_kq_unwatch(i32 %kq, i32 %fd) {
entry:
  call void @win_spin_lock(ptr @g_kq_lock)
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %next ]
  %c = icmp slt i64 %i, 128
  br i1 %c, label %body, label %done
body:
  %up = getelementptr [128 x i8], ptr @g_kq_used, i64 0, i64 %i
  %uv = load i8, ptr %up
  %used = icmp ne i8 %uv, 0
  br i1 %used, label %chk, label %next
chk:
  %fp = getelementptr [128 x i32], ptr @g_kq_fds, i64 0, i64 %i
  %fv = load i32, ptr %fp
  %eq = icmp eq i32 %fv, %fd
  br i1 %eq, label %clr, label %next
clr:
  store i8 0, ptr %up
  br label %next
next:
  %ni = add i64 %i, 1
  br label %loop
done:
  call void @win_spin_unlock(ptr @g_kq_lock)
  ret i32 0
}

define i64 @hal_kq_poll(i32 %kq, ptr %out_fds, ptr %out_udata, i64 %max_ev, i32 %timeout_ms) {
entry:
  %pfds  = alloca [128 x %struct.WSAPOLLFD], align 8
  %mfds  = alloca [128 x i32], align 4
  %mud   = alloca [128 x i64], align 8
  call void @win_spin_lock(ptr @g_kq_lock)
  br label %gather
gather:
  %i = phi i64 [ 0, %entry ], [ %ni, %g_next ]
  %cnt = phi i64 [ 0, %entry ], [ %ncnt, %g_next ]
  %c = icmp slt i64 %i, 128
  br i1 %c, label %g_body, label %g_done
g_body:
  %up = getelementptr [128 x i8], ptr @g_kq_used, i64 0, i64 %i
  %uv = load i8, ptr %up
  %used = icmp ne i8 %uv, 0
  br i1 %used, label %g_add, label %g_next
g_add:
  %fp = getelementptr [128 x i32], ptr @g_kq_fds, i64 0, i64 %i
  %udp = getelementptr [128 x i64], ptr @g_kq_udata, i64 0, i64 %i
  %fd = load i32, ptr %fp
  %ud = load i64, ptr %udp
  %s  = call i64 @win_sock_get(i32 %fd)
  %s_ok = icmp ne i64 %s, -1
  br i1 %s_ok, label %g_store, label %g_next
g_store:
  %p0 = getelementptr [128 x %struct.WSAPOLLFD], ptr %pfds, i64 0, i64 %cnt, i32 0
  %p1 = getelementptr [128 x %struct.WSAPOLLFD], ptr %pfds, i64 0, i64 %cnt, i32 1
  %p2 = getelementptr [128 x %struct.WSAPOLLFD], ptr %pfds, i64 0, i64 %cnt, i32 2
  store i64 %s,   ptr %p0
  store i16 256,  ptr %p1 ; POLLRDNORM
  store i16 0,    ptr %p2
  %mp = getelementptr [128 x i32], ptr %mfds, i64 0, i64 %cnt
  %up2 = getelementptr [128 x i64], ptr %mud, i64 0, i64 %cnt
  store i32 %fd, ptr %mp
  store i64 %ud, ptr %up2
  %cnt1 = add i64 %cnt, 1
  br label %g_next
g_next:
  %ncnt = phi i64 [ %cnt, %g_body ], [ %cnt, %g_add ], [ %cnt1, %g_store ]
  %ni = add i64 %i, 1
  br label %gather
g_done:
  call void @win_spin_unlock(ptr @g_kq_lock)
  %empty = icmp eq i64 %cnt, 0
  br i1 %empty, label %ret0, label %do_poll
ret0:
  ret i64 0
do_poll:
  %cnt32 = trunc i64 %cnt to i32
  %rc = call i32 @WSAPoll(ptr %pfds, i32 %cnt32, i32 %timeout_ms)
  %gt0 = icmp sgt i32 %rc, 0
  br i1 %gt0, label %collect, label %ret0
collect:
  br label %cloop
cloop:
  %ci = phi i64 [ 0, %collect ], [ %nci, %cnext ]
  %out_n = phi i64 [ 0, %collect ], [ %nout_n, %cnext ]
  %cc0 = icmp slt i64 %ci, %cnt
  %cc1 = icmp slt i64 %out_n, %max_ev
  %cc  = and i1 %cc0, %cc1
  br i1 %cc, label %cbody, label %cdone
cbody:
  %rp = getelementptr [128 x %struct.WSAPOLLFD], ptr %pfds, i64 0, i64 %ci, i32 2
  %rv = load i16, ptr %rp
  %ready = icmp ne i16 %rv, 0
  br i1 %ready, label %cemit, label %cnext
cemit:
  %mfp = getelementptr [128 x i32], ptr %mfds, i64 0, i64 %ci
  %mup = getelementptr [128 x i64], ptr %mud, i64 0, i64 %ci
  %rfd = load i32, ptr %mfp
  %rud = load i64, ptr %mup
  %ofp = getelementptr i32, ptr %out_fds, i64 %out_n
  %oup = getelementptr i64, ptr %out_udata, i64 %out_n
  store i32 %rfd, ptr %ofp
  store i64 %rud, ptr %oup
  call i32 @hal_kq_unwatch(i32 %kq, i32 %rfd) ; EV_ONESHOT semantics
  %out_n1 = add i64 %out_n, 1
  br label %cnext
cnext:
  %nout_n = phi i64 [ %out_n, %cbody ], [ %out_n1, %cemit ]
  %nci = add i64 %ci, 1
  br label %cloop
cdone:
  ret i64 %out_n
}

; =============================================================================
; Crypto CSPRNG (BCryptGenRandom), OS Ports (_popen), Dynamic NIFs (LoadLibraryA)
; =============================================================================

define i32 @hal_random_bytes(ptr %buf, i64 %len) {
entry:
  %bad_p = icmp eq ptr %buf, null
  %bad_l = icmp slt i64 %len, 0
  %bad   = or i1 %bad_p, %bad_l
  br i1 %bad, label %err, label %chk0
chk0:
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ok, label %go
go:
  %l32 = trunc i64 %len to i32
  ; BCRYPT_USE_SYSTEM_PREFERRED_RNG = 2
  %st = call i32 @BCryptGenRandom(ptr null, ptr %buf, i32 %l32, i32 2)
  %is_ok = icmp eq i32 %st, 0
  br i1 %is_ok, label %ok, label %err
ok:
  ret i32 0
err:
  ret i32 -1
}

@g_win_con_mode   = internal global i32 0, align 4
@g_win_tty_raw_on = internal global i32 0, align 4

define i64 @hal_stdin_read(ptr %buf, i64 %len) {
entry:
  %bad_b = icmp eq ptr %buf, null
  %bad_l = icmp slt i64 %len, 0
  %bad = or i1 %bad_b, %bad_l
  br i1 %bad, label %fail, label %chk_zero

chk_zero:
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ret0, label %do_read

ret0:
  ret i64 0

do_read:
  %h = call ptr @GetStdHandle(i32 -10) ; STD_INPUT_HANDLE
  %inv = inttoptr i64 -1 to ptr
  %b1 = icmp eq ptr %h, null
  %b2 = icmp eq ptr %h, %inv
  %bh = or i1 %b1, %b2
  br i1 %bh, label %fail, label %read_go

read_go:
  %gt_max = icmp sgt i64 %len, 2147483647
  %clamped = select i1 %gt_max, i64 2147483647, i64 %len
  %len32 = trunc i64 %clamped to i32
  %nread = alloca i32, align 4
  store i32 0, ptr %nread, align 4
  %ok = call i32 @ReadFile(ptr %h, ptr %buf, i32 %len32, ptr %nread, ptr null)
  %got32 = load i32, ptr %nread, align 4
  %got64 = zext i32 %got32 to i64
  %is_ok = icmp ne i32 %ok, 0
  br i1 %is_ok, label %ret_got, label %chk_eof

chk_eof:
  %zero_eof = icmp eq i32 %got32, 0
  br i1 %zero_eof, label %ret0, label %fail

ret_got:
  ret i64 %got64

fail:
  ret i64 -1
}

; Win32 console raw mode: clear ENABLE_LINE_INPUT (2) | ENABLE_ECHO_INPUT (4) = 6
define i32 @hal_tty_raw(i32 %enable) {
entry:
  %h = call ptr @GetStdHandle(i32 -10)
  %inv = inttoptr i64 -1 to ptr
  %b1 = icmp eq ptr %h, null
  %b2 = icmp eq ptr %h, %inv
  %bh = or i1 %b1, %b2
  br i1 %bh, label %fail, label %chk_en

chk_en:
  %en = icmp ne i32 %enable, 0
  br i1 %en, label %do_enable, label %do_disable

do_enable:
  %mode = alloca i32, align 4
  %ok1 = call i32 @GetConsoleMode(ptr %h, ptr %mode)
  %is_con = icmp ne i32 %ok1, 0
  br i1 %is_con, label %apply_raw, label %fail

apply_raw:
  %m = load i32, ptr %mode, align 4
  store i32 %m, ptr @g_win_con_mode, align 4
  %m2 = and i32 %m, -7 ; ~(2 | 4)
  %ok2 = call i32 @SetConsoleMode(ptr %h, i32 %m2)
  %s_ok = icmp ne i32 %ok2, 0
  br i1 %s_ok, label %mark_on, label %fail

mark_on:
  store i32 1, ptr @g_win_tty_raw_on, align 4
  ret i32 0

do_disable:
  %was_on = load i32, ptr @g_win_tty_raw_on, align 4
  %is_on = icmp ne i32 %was_on, 0
  br i1 %is_on, label %restore, label %probe_con

restore:
  %saved = load i32, ptr @g_win_con_mode, align 4
  %ok3 = call i32 @SetConsoleMode(ptr %h, i32 %saved)
  store i32 0, ptr @g_win_tty_raw_on, align 4
  %r_ok = icmp ne i32 %ok3, 0
  %res3 = select i1 %r_ok, i32 0, i32 -1
  ret i32 %res3

probe_con:
  %tmp = alloca i32, align 4
  %ok4 = call i32 @GetConsoleMode(ptr %h, ptr %tmp)
  %c_ok = icmp ne i32 %ok4, 0
  %res4 = select i1 %c_ok, i32 0, i32 -1
  ret i32 %res4

fail:
  ret i32 -1
}

define i64 @hal_popen_cmd(ptr %cmd, i64 %cmd_len, ptr %out_buf, i64 %out_cap) {
entry:
  %bad_l = icmp sle i64 %cmd_len, 0
  %too_l = icmp sgt i64 %cmd_len, 1020
  %bad0  = or i1 %bad_l, %too_l
  br i1 %bad0, label %err, label %chk_nul
chk_nul:
  %nul = call i1 @host_has_nul(ptr %cmd, i64 %cmd_len)
  br i1 %nul, label %err, label %go
go:
  %cbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %cbuf, ptr %cmd, i64 %cmd_len)
  %cend = getelementptr i8, ptr %cbuf, i64 %cmd_len
  store i8 0, ptr %cend
  %fp = call ptr @_popen(ptr %cbuf, ptr @.str_rb)
  %fp_bad = icmp eq ptr %fp, null
  br i1 %fp_bad, label %err, label %rloop
rloop:
  %tot = phi i64 [ 0, %go ], [ %ntot, %rcont ]
  %room = icmp slt i64 %tot, %out_cap
  br i1 %room, label %rbody, label %rdone
rbody:
  %rem = sub i64 %out_cap, %tot
  %dst = getelementptr i8, ptr %out_buf, i64 %tot
  %got = call i64 @fread(ptr %dst, i64 1, i64 %rem, ptr %fp)
  %more = icmp ugt i64 %got, 0
  br i1 %more, label %rcont, label %rdone
rcont:
  %ntot = add i64 %tot, %got
  br label %rloop
rdone:
  call i32 @_pclose(ptr %fp)
  ret i64 %tot
err:
  ret i64 -1
}

define ptr @hal_dlopen(ptr %path, i64 %len) {
entry:
  %bad_l = icmp sle i64 %len, 0
  %too_l = icmp sgt i64 %len, 1020
  %bad0  = or i1 %bad_l, %too_l
  br i1 %bad0, label %ret_null, label %chk_nul
chk_nul:
  %nul = call i1 @host_has_nul(ptr %path, i64 %len)
  br i1 %nul, label %ret_null, label %go
go:
  %pbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %pbuf, ptr %path, i64 %len)
  %pend = getelementptr i8, ptr %pbuf, i64 %len
  store i8 0, ptr %pend
  %h = call ptr @LoadLibraryA(ptr %pbuf)
  ret ptr %h
ret_null:
  ret ptr null
}

define ptr @hal_dlsym(ptr %handle, ptr %sym, i64 %len) {
entry:
  %null_h = icmp eq ptr %handle, null
  %bad_l  = icmp sle i64 %len, 0
  %too_l  = icmp sgt i64 %len, 250
  %b0 = or i1 %null_h, %bad_l
  %b1 = or i1 %b0, %too_l
  br i1 %b1, label %ret_null, label %go
go:
  %sbuf = alloca [256 x i8], align 1
  call void @host_memcpy(ptr %sbuf, ptr %sym, i64 %len)
  %send = getelementptr i8, ptr %sbuf, i64 %len
  store i8 0, ptr %send
  %fn = call ptr @GetProcAddress(ptr %handle, ptr %sbuf)
  ret ptr %fn
ret_null:
  ret ptr null
}

; =============================================================================
; File I/O HAL (CreateFileA / ReadFile / WriteFile / OVERLAPPED / DeleteFileA)
; =============================================================================

define internal i32 @win_file_alloc(ptr %h) {
entry:
  call void @win_spin_lock(ptr @g_win_flock)
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %next ]
  %c = icmp slt i64 %i, 256
  br i1 %c, label %body, label %full
body:
  %p = getelementptr [256 x ptr], ptr @g_win_files, i64 0, i64 %i
  %v = load ptr, ptr %p
  %empty = icmp eq ptr %v, null
  br i1 %empty, label %found, label %next
next:
  %ni = add i64 %i, 1
  br label %loop
found:
  store ptr %h, ptr %p
  call void @win_spin_unlock(ptr @g_win_flock)
  %fd = trunc i64 %i to i32
  ret i32 %fd
full:
  call void @win_spin_unlock(ptr @g_win_flock)
  ret i32 -1
}

define internal ptr @win_file_get(i32 %fd) {
entry:
  %lo = icmp sge i32 %fd, 0
  %hi = icmp slt i32 %fd, 256
  %ok = and i1 %lo, %hi
  br i1 %ok, label %get, label %bad
get:
  %i64 = zext i32 %fd to i64
  %p = getelementptr [256 x ptr], ptr @g_win_files, i64 0, i64 %i64
  %h = load ptr, ptr %p
  ret ptr %h
bad:
  ret ptr null
}

; flags: bit0=read, bit1=write, bit2=create, bit3=trunc, bit4=append
define i32 @hal_file_open(ptr %path, i64 %path_len, i32 %flags) {
entry:
  %bad_l = icmp sle i64 %path_len, 0
  %too_l = icmp sgt i64 %path_len, 1020
  %bad0  = or i1 %bad_l, %too_l
  br i1 %bad0, label %err, label %chk_nul
chk_nul:
  %nul = call i1 @host_has_nul(ptr %path, i64 %path_len)
  br i1 %nul, label %err, label %go
go:
  %pbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %pbuf, ptr %path, i64 %path_len)
  %pend = getelementptr i8, ptr %pbuf, i64 %path_len
  store i8 0, ptr %pend
  %f_r = and i32 %flags, 1
  %f_w = and i32 %flags, 2
  %f_c = and i32 %flags, 4
  %f_t = and i32 %flags, 8
  %f_a = and i32 %flags, 16
  %has_r = icmp ne i32 %f_r, 0
  %has_w0 = or i32 %f_w, %f_a
  %has_w = icmp ne i32 %has_w0, 0
  %acc_r = select i1 %has_r, i32 -2147483648, i32 0 ; GENERIC_READ
  %acc_w = select i1 %has_w, i32 1073741824,  i32 0 ; GENERIC_WRITE
  %acc0  = or i32 %acc_r, %acc_w
  %acc_z = icmp eq i32 %acc0, 0
  %acc   = select i1 %acc_z, i32 -2147483648, i32 %acc0
  ; Creation disposition: CREATE_ALWAYS(2) if create&trunc, OPEN_ALWAYS(4) if create, else OPEN_EXISTING(3)
  %is_c  = icmp ne i32 %f_c, 0
  %is_t  = icmp ne i32 %f_t, 0
  %is_ct = and i1 %is_c, %is_t
  %disp0 = select i1 %is_c, i32 4, i32 3
  %disp  = select i1 %is_ct, i32 2, i32 %disp0
  ; FILE_SHARE_READ|FILE_SHARE_WRITE = 3, FILE_ATTRIBUTE_NORMAL = 128
  %h = call ptr @CreateFileA(ptr %pbuf, i32 %acc, i32 3, ptr null, i32 %disp, i32 128, ptr null)
  %inv = inttoptr i64 -1 to ptr
  %bad_h = icmp eq ptr %h, %inv
  br i1 %bad_h, label %err, label %reg
reg:
  %fd = call i32 @win_file_alloc(ptr %h)
  %ok = icmp sge i32 %fd, 0
  br i1 %ok, label %ret_fd, label %close_err
ret_fd:
  ret i32 %fd
close_err:
  call i32 @CloseHandle(ptr %h)
  br label %err
err:
  ret i32 -1
}

define void @hal_file_close(i32 %fd) {
entry:
  %lo = icmp sge i32 %fd, 0
  %hi = icmp slt i32 %fd, 256
  %ok = and i1 %lo, %hi
  br i1 %ok, label %do_close, label %done
do_close:
  call void @win_spin_lock(ptr @g_win_flock)
  %i64 = zext i32 %fd to i64
  %p = getelementptr [256 x ptr], ptr @g_win_files, i64 0, i64 %i64
  %h = load ptr, ptr %p
  store ptr null, ptr %p
  call void @win_spin_unlock(ptr @g_win_flock)
  %valid = icmp ne ptr %h, null
  br i1 %valid, label %close_h, label %done
close_h:
  call i32 @CloseHandle(ptr %h)
  br label %done
done:
  ret void
}

define i64 @hal_file_pread(i32 %fd, ptr %buf, i64 %len, i64 %offset) {
entry:
  %neg_l = icmp slt i64 %len, 0
  %neg_o = icmp slt i64 %offset, 0
  %bad0  = or i1 %neg_l, %neg_o
  br i1 %bad0, label %err, label %chk0
chk0:
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ret0, label %go
ret0:
  ret i64 0
go:
  %h = call ptr @win_file_get(i32 %fd)
  %bad = icmp eq ptr %h, null
  br i1 %bad, label %err, label %do_r
do_r:
  %ov = alloca %struct.OVERLAPPED, align 8
  call void @win_zero(ptr %ov, i64 32)
  %off_lo = trunc i64 %offset to i32
  %off_hi64 = lshr i64 %offset, 32
  %off_hi = trunc i64 %off_hi64 to i32
  %p_lo = getelementptr %struct.OVERLAPPED, ptr %ov, i32 0, i32 2
  %p_hi = getelementptr %struct.OVERLAPPED, ptr %ov, i32 0, i32 3
  store i32 %off_lo, ptr %p_lo
  store i32 %off_hi, ptr %p_hi
  %got = alloca i32, align 4
  store i32 0, ptr %got
  %l32 = trunc i64 %len to i32
  %ok = call i32 @ReadFile(ptr %h, ptr %buf, i32 %l32, ptr %got, ptr %ov)
  %g32 = load i32, ptr %got
  %g64 = zext i32 %g32 to i64
  %is_ok = icmp ne i32 %ok, 0
  br i1 %is_ok, label %ret_g, label %ret_g ; EOF returns FALSE with got=0
ret_g:
  ret i64 %g64
err:
  ret i64 -1
}

define i64 @hal_file_pwrite(i32 %fd, ptr %buf, i64 %len, i64 %offset) {
entry:
  %neg_l = icmp slt i64 %len, 0
  %neg_o = icmp slt i64 %offset, 0
  %bad0  = or i1 %neg_l, %neg_o
  br i1 %bad0, label %err, label %chk0
chk0:
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ret0, label %go
ret0:
  ret i64 0
go:
  %h = call ptr @win_file_get(i32 %fd)
  %bad = icmp eq ptr %h, null
  br i1 %bad, label %err, label %do_w
do_w:
  %ov = alloca %struct.OVERLAPPED, align 8
  call void @win_zero(ptr %ov, i64 32)
  %off_lo = trunc i64 %offset to i32
  %off_hi64 = lshr i64 %offset, 32
  %off_hi = trunc i64 %off_hi64 to i32
  %p_lo = getelementptr %struct.OVERLAPPED, ptr %ov, i32 0, i32 2
  %p_hi = getelementptr %struct.OVERLAPPED, ptr %ov, i32 0, i32 3
  store i32 %off_lo, ptr %p_lo
  store i32 %off_hi, ptr %p_hi
  %w = alloca i32, align 4
  store i32 0, ptr %w
  %l32 = trunc i64 %len to i32
  %ok = call i32 @WriteFile(ptr %h, ptr %buf, i32 %l32, ptr %w, ptr %ov)
  %is_ok = icmp ne i32 %ok, 0
  br i1 %is_ok, label %ret_w, label %err
ret_w:
  %w32 = load i32, ptr %w
  %w64 = zext i32 %w32 to i64
  ret i64 %w64
err:
  ret i64 -1
}

define i64 @hal_file_size(i32 %fd) {
entry:
  %h = call ptr @win_file_get(i32 %fd)
  %bad = icmp eq ptr %h, null
  br i1 %bad, label %err, label %go
go:
  %sz = alloca i64, align 8
  store i64 0, ptr %sz
  %ok = call i32 @GetFileSizeEx(ptr %h, ptr %sz)
  %is_ok = icmp ne i32 %ok, 0
  br i1 %is_ok, label %ret_s, label %err
ret_s:
  %v = load i64, ptr %sz
  ret i64 %v
err:
  ret i64 -1
}

define i32 @hal_file_sync(i32 %fd) {
entry:
  %h = call ptr @win_file_get(i32 %fd)
  %bad = icmp eq ptr %h, null
  br i1 %bad, label %err, label %go
go:
  %ok = call i32 @FlushFileBuffers(ptr %h)
  %is_ok = icmp ne i32 %ok, 0
  %rc = select i1 %is_ok, i32 0, i32 -1
  ret i32 %rc
err:
  ret i32 -1
}

define i32 @hal_file_delete(ptr %path, i64 %path_len) {
entry:
  %bad_l = icmp sle i64 %path_len, 0
  %too_l = icmp sgt i64 %path_len, 1020
  %bad0  = or i1 %bad_l, %too_l
  br i1 %bad0, label %err, label %chk_nul
chk_nul:
  %nul = call i1 @host_has_nul(ptr %path, i64 %path_len)
  br i1 %nul, label %err, label %go
go:
  %pbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %pbuf, ptr %path, i64 %path_len)
  %pend = getelementptr i8, ptr %pbuf, i64 %path_len
  store i8 0, ptr %pend
  %ok = call i32 @DeleteFileA(ptr %pbuf)
  %is_ok = icmp ne i32 %ok, 0
  %rc = select i1 %is_ok, i32 0, i32 -1
  ret i32 %rc
err:
  ret i32 -1
}

define i64 @hal_list_dir(ptr %path, i64 %plen, ptr %out_buf, i64 %out_cap) {
entry:
  %bad_p = icmp eq ptr %path, null
  %bad_l1 = icmp sle i64 %plen, 0
  %bad_l2 = icmp sgt i64 %plen, 1018
  %bad_o = icmp eq ptr %out_buf, null
  %bad_c = icmp slt i64 %out_cap, 0
  %b1 = or i1 %bad_p, %bad_l1
  %b2 = or i1 %bad_l2, %bad_o
  %b3 = or i1 %b1, %b2
  %bad = or i1 %b3, %bad_c
  br i1 %bad, label %fail, label %chk_nul

chk_nul:
  %has_nul = call i1 @host_has_nul(ptr %path, i64 %plen)
  br i1 %has_nul, label %fail, label %build_glob

build_glob:
  %glob = alloca [1024 x i8], align 1
  %fdata = alloca [320 x i8], align 4
  call void @host_memcpy(ptr %glob, ptr %path, i64 %plen)
  %p0 = getelementptr i8, ptr %glob, i64 %plen
  %o1 = add i64 %plen, 1
  %p1 = getelementptr i8, ptr %glob, i64 %o1
  %o2 = add i64 %plen, 2
  %p2 = getelementptr i8, ptr %glob, i64 %o2
  store i8 47, ptr %p0, align 1 ; '/'
  store i8 42, ptr %p1, align 1 ; '*'
  store i8 0,  ptr %p2, align 1
  %h = call ptr @FindFirstFileA(ptr %glob, ptr %fdata)
  %inv = inttoptr i64 -1 to ptr
  %h_bad = icmp eq ptr %h, %inv
  br i1 %h_bad, label %fail, label %loop

loop:
  %pos = phi i64 [ 0, %build_glob ], [ %pos_next, %next_check ]
  %dname = getelementptr [320 x i8], ptr %fdata, i64 0, i64 44
  %nlen = call i64 @host_strlen(ptr %dname)
  %is_len1 = icmp eq i64 %nlen, 1
  br i1 %is_len1, label %chk_dot1, label %chk_len2

chk_dot1:
  %c0_1 = load i8, ptr %dname, align 1
  %is_dot1 = icmp eq i8 %c0_1, 46
  br i1 %is_dot1, label %skip, label %do_copy

chk_len2:
  %is_len2 = icmp eq i64 %nlen, 2
  br i1 %is_len2, label %chk_dot2, label %do_copy

chk_dot2:
  %c0_2 = load i8, ptr %dname, align 1
  %p1_2 = getelementptr i8, ptr %dname, i64 1
  %c1_2 = load i8, ptr %p1_2, align 1
  %d0 = icmp eq i8 %c0_2, 46
  %d1 = icmp eq i8 %c1_2, 46
  %is_dot2 = and i1 %d0, %d1
  br i1 %is_dot2, label %skip, label %do_copy

do_copy:
  %has_prev = icmp sgt i64 %pos, 0
  %sep = zext i1 %has_prev to i64
  %need0 = add i64 %nlen, %sep
  %new_end = add i64 %pos, %need0
  %fits = icmp sle i64 %new_end, %out_cap
  br i1 %fits, label %emit_sep, label %close_find

emit_sep:
  br i1 %has_prev, label %write_nl, label %write_name

write_nl:
  %nl_p = getelementptr i8, ptr %out_buf, i64 %pos
  store i8 10, ptr %nl_p, align 1
  %pos_after_nl = add i64 %pos, 1
  br label %write_name

write_name:
  %dst_off = phi i64 [ %pos, %emit_sep ], [ %pos_after_nl, %write_nl ]
  %dst_p = getelementptr i8, ptr %out_buf, i64 %dst_off
  call void @host_memcpy(ptr %dst_p, ptr %dname, i64 %nlen)
  %pos_written = add i64 %dst_off, %nlen
  br label %next_check

skip:
  br label %next_check

next_check:
  %pos_next = phi i64 [ %pos, %skip ], [ %pos_written, %write_name ]
  %nxt = call i32 @FindNextFileA(ptr %h, ptr %fdata)
  %has_more = icmp ne i32 %nxt, 0
  br i1 %has_more, label %loop, label %close_find

close_find:
  %ret_pos = phi i64 [ %pos, %do_copy ], [ %pos_next, %next_check ]
  call i32 @FindClose(ptr %h)
  ret i64 %ret_pos

fail:
  ret i64 -1
}

define i32 @hal_file_stat(ptr %path, i64 %plen, ptr %out_size, ptr %out_is_dir) {
entry:
  %bad_p = icmp eq ptr %path, null
  %bad_l1 = icmp sle i64 %plen, 0
  %bad_l2 = icmp sgt i64 %plen, 1020
  %b1 = or i1 %bad_p, %bad_l1
  %bad = or i1 %b1, %bad_l2
  br i1 %bad, label %fail, label %chk_nul

chk_nul:
  %has_nul = call i1 @host_has_nul(ptr %path, i64 %plen)
  br i1 %has_nul, label %fail, label %do_attr

do_attr:
  %pbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %pbuf, ptr %path, i64 %plen)
  %nul_p = getelementptr i8, ptr %pbuf, i64 %plen
  store i8 0, ptr %nul_p, align 1
  %attr = call i32 @GetFileAttributesA(ptr %pbuf)
  %missing = icmp eq i32 %attr, -1
  br i1 %missing, label %fail, label %chk_dir

chk_dir:
  %dir_bit = and i32 %attr, 16 ; FILE_ATTRIBUTE_DIRECTORY
  %is_dir = icmp ne i32 %dir_bit, 0
  br i1 %is_dir, label %ret_dir, label %chk_file

ret_dir:
  %has_sz_d = icmp ne ptr %out_size, null
  br i1 %has_sz_d, label %st_sz_d, label %chk_id_d

st_sz_d:
  store i64 0, ptr %out_size, align 8
  br label %chk_id_d

chk_id_d:
  %has_id_d = icmp ne ptr %out_is_dir, null
  br i1 %has_id_d, label %st_id_d, label %ok_ret

st_id_d:
  store i32 1, ptr %out_is_dir, align 4
  br label %ok_ret

chk_file:
  %fd = call i32 @hal_file_open(ptr %path, i64 %plen, i32 1)
  %fd_bad = icmp slt i32 %fd, 0
  br i1 %fd_bad, label %fail, label %got_file

got_file:
  %sz = call i64 @hal_file_size(i32 %fd)
  call void @hal_file_close(i32 %fd)
  %sz_ok = icmp sge i64 %sz, 0
  %final_sz = select i1 %sz_ok, i64 %sz, i64 0
  %has_sz_f = icmp ne ptr %out_size, null
  br i1 %has_sz_f, label %st_sz_f, label %chk_id_f

st_sz_f:
  store i64 %final_sz, ptr %out_size, align 8
  br label %chk_id_f

chk_id_f:
  %has_id_f = icmp ne ptr %out_is_dir, null
  br i1 %has_id_f, label %st_id_f, label %ok_ret

st_id_f:
  store i32 0, ptr %out_is_dir, align 4
  br label %ok_ret

ok_ret:
  ret i32 0

fail:
  ret i32 -1
}

; =============================================================================
; .beam File Reading & -pa Directory Scanning (FindFirstFileA / FindNextFileA)
; =============================================================================

define internal ptr @host_read_file(ptr %path, ptr %out_len) {
entry:
  %plen = call i64 @host_strlen(ptr %path)
  %fd = call i32 @hal_file_open(ptr %path, i64 %plen, i32 1) ; read
  %bad = icmp slt i32 %fd, 0
  br i1 %bad, label %ret_null, label %get_sz
get_sz:
  %sz = call i64 @hal_file_size(i32 %fd)
  %bad_sz = icmp sle i64 %sz, 0
  br i1 %bad_sz, label %close_null, label %alloc
alloc:
  %pages_pre = add i64 %sz, 4095
  %pages = lshr i64 %pages_pre, 12
  %buf = call ptr @hal_alloc_pages(i64 %pages, i64 0)
  %bad_b = icmp eq ptr %buf, null
  br i1 %bad_b, label %close_null, label %rloop
rloop:
  %off = phi i64 [ 0, %alloc ], [ %noff, %rcont ]
  %more = icmp slt i64 %off, %sz
  br i1 %more, label %rbody, label %rdone
rbody:
  %rem = sub i64 %sz, %off
  %dst = getelementptr i8, ptr %buf, i64 %off
  %got = call i64 @hal_file_pread(i32 %fd, ptr %dst, i64 %rem, i64 %off)
  %ok  = icmp sgt i64 %got, 0
  br i1 %ok, label %rcont, label %rdone
rcont:
  %noff = add i64 %off, %got
  br label %rloop
rdone:
  call void @hal_file_close(i32 %fd)
  store i64 %off, ptr %out_len, align 8
  ret ptr %buf
close_null:
  call void @hal_file_close(i32 %fd)
  br label %ret_null
ret_null:
  ret ptr null
}

define ptr @hal_find_and_load_beam(ptr %mod_name, i64 %mod_len, ptr %out_len) {
entry:
  %bad_l = icmp sle i64 %mod_len, 0
  %too_l = icmp sgt i64 %mod_len, 240
  %b0 = or i1 %bad_l, %too_l
  br i1 %b0, label %ret_null, label %chk_nul
chk_nul:
  %nul = call i1 @host_has_nul(ptr %mod_name, i64 %mod_len)
  br i1 %nul, label %ret_null, label %go
go:
  %pbuf = alloca [1024 x i8], align 1
  %ndirs = load i64, ptr @g_pa_dir_count, align 8
  br label %loop
loop:
  %i = phi i64 [ 0, %go ], [ %ni, %next ]
  %c = icmp slt i64 %i, %ndirs
  br i1 %c, label %body, label %ret_null
body:
  %dp = getelementptr [32 x ptr], ptr @g_pa_dirs, i64 0, i64 %i
  %dir = load ptr, ptr %dp, align 8
  %dlen = call i64 @host_strlen(ptr %dir)
  %tot = add i64 %dlen, %mod_len
  %too_big = icmp sgt i64 %tot, 1010
  br i1 %too_big, label %next, label %build
build:
  call void @host_memcpy(ptr %pbuf, ptr %dir, i64 %dlen)
  %p_sep = getelementptr i8, ptr %pbuf, i64 %dlen
  store i8 47, ptr %p_sep ; '/' (accepted by Win32 CreateFileA)
  %o1 = add i64 %dlen, 1
  %p_mod = getelementptr i8, ptr %pbuf, i64 %o1
  call void @host_memcpy(ptr %p_mod, ptr %mod_name, i64 %mod_len)
  %o2 = add i64 %o1, %mod_len
  %e0 = getelementptr i8, ptr %pbuf, i64 %o2
  %o3 = add i64 %o2, 1
  %e1 = getelementptr i8, ptr %pbuf, i64 %o3
  %o4 = add i64 %o2, 2
  %e2 = getelementptr i8, ptr %pbuf, i64 %o4
  %o5 = add i64 %o2, 3
  %e3 = getelementptr i8, ptr %pbuf, i64 %o5
  %o6 = add i64 %o2, 4
  %e4 = getelementptr i8, ptr %pbuf, i64 %o6
  %o7 = add i64 %o2, 5
  %e5 = getelementptr i8, ptr %pbuf, i64 %o7
  store i8 46,  ptr %e0 ; '.'
  store i8 98,  ptr %e1 ; 'b'
  store i8 101, ptr %e2 ; 'e'
  store i8 97,  ptr %e3 ; 'a'
  store i8 109, ptr %e4 ; 'm'
  store i8 0,   ptr %e5
  %buf = call ptr @host_read_file(ptr %pbuf, ptr %out_len)
  %found = icmp ne ptr %buf, null
  br i1 %found, label %ret_buf, label %next
ret_buf:
  ret ptr %buf
next:
  %ni = add i64 %i, 1
  br label %loop
ret_null:
  ret ptr null
}

; Build "<dir>/*.beam\0" search pattern for Win32 FindFirstFileA
define internal i1 @win_build_beam_glob(ptr %dir, ptr %out1024) {
entry:
  %dlen = call i64 @host_strlen(ptr %dir)
  %too = icmp sgt i64 %dlen, 1000
  br i1 %too, label %no, label %go
go:
  call void @host_memcpy(ptr %out1024, ptr %dir, i64 %dlen)
  %p0 = getelementptr i8, ptr %out1024, i64 %dlen
  %o1 = add i64 %dlen, 1
  %p1 = getelementptr i8, ptr %out1024, i64 %o1
  %o2 = add i64 %dlen, 2
  %p2 = getelementptr i8, ptr %out1024, i64 %o2
  %o3 = add i64 %dlen, 3
  %p3 = getelementptr i8, ptr %out1024, i64 %o3
  %o4 = add i64 %dlen, 4
  %p4 = getelementptr i8, ptr %out1024, i64 %o4
  %o5 = add i64 %dlen, 5
  %p5 = getelementptr i8, ptr %out1024, i64 %o5
  %o6 = add i64 %dlen, 6
  %p6 = getelementptr i8, ptr %out1024, i64 %o6
  %o7 = add i64 %dlen, 7
  %p7 = getelementptr i8, ptr %out1024, i64 %o7
  store i8 47,  ptr %p0 ; '/'
  store i8 42,  ptr %p1 ; '*'
  store i8 46,  ptr %p2 ; '.'
  store i8 98,  ptr %p3 ; 'b'
  store i8 101, ptr %p4 ; 'e'
  store i8 97,  ptr %p5 ; 'a'
  store i8 109, ptr %p6 ; 'm'
  store i8 0,   ptr %p7
  ret i1 true
no:
  ret i1 false
}

define internal i64 @host_count_pa_beams(ptr %dir) {
entry:
  %glob = alloca [1024 x i8], align 1
  %fdata = alloca [320 x i8], align 4 ; WIN32_FIND_DATAA (cFileName at +44)
  %ok_g = call i1 @win_build_beam_glob(ptr %dir, ptr %glob)
  br i1 %ok_g, label %go, label %ret0
ret0:
  ret i64 0
go:
  %h = call ptr @FindFirstFileA(ptr %glob, ptr %fdata)
  %inv = inttoptr i64 -1 to ptr
  %bad = icmp eq ptr %h, %inv
  br i1 %bad, label %ret0, label %loop
loop:
  %cnt = phi i64 [ 1, %go ], [ %ncnt, %more ]
  %nxt = call i32 @FindNextFileA(ptr %h, ptr %fdata)
  %has = icmp ne i32 %nxt, 0
  br i1 %has, label %more, label %done
more:
  %ncnt = add i64 %cnt, 1
  br label %loop
done:
  call i32 @FindClose(ptr %h)
  ret i64 %cnt
}

define internal void @host_scan_pa_dir(ptr %dir, ptr %files, ptr %num_files_ptr) {
entry:
  %glob  = alloca [1024 x i8], align 1
  %fdata = alloca [320 x i8], align 4
  %ok_g  = call i1 @win_build_beam_glob(ptr %dir, ptr %glob)
  br i1 %ok_g, label %go, label %done
go:
  %dlen = call i64 @host_strlen(ptr %dir)
  %h = call ptr @FindFirstFileA(ptr %glob, ptr %fdata)
  %inv = inttoptr i64 -1 to ptr
  %bad = icmp eq ptr %h, %inv
  br i1 %bad, label %done, label %loop
loop:
  %nf = load i64, ptr %num_files_ptr, align 8
  %room = icmp slt i64 %nf, 64
  br i1 %room, label %add_one, label %close
add_one:
  %name_p = getelementptr [320 x i8], ptr %fdata, i64 0, i64 44
  %nlen   = call i64 @host_strlen(ptr %name_p)
  %is_b   = call i1 @host_ends_with_beam(ptr %name_p, i64 %nlen)
  br i1 %is_b, label %do_alloc, label %next_f
do_alloc:
  %full = call ptr @hal_alloc_pages(i64 1, i64 0)
  %ok_a = icmp ne ptr %full, null
  br i1 %ok_a, label %copy_p, label %close
copy_p:
  call void @host_memcpy(ptr %full, ptr %dir, i64 %dlen)
  %p_sep = getelementptr i8, ptr %full, i64 %dlen
  store i8 47, ptr %p_sep
  %o1 = add i64 %dlen, 1
  %p_nm = getelementptr i8, ptr %full, i64 %o1
  call void @host_memcpy(ptr %p_nm, ptr %name_p, i64 %nlen)
  %o2 = add i64 %o1, %nlen
  %p_z = getelementptr i8, ptr %full, i64 %o2
  store i8 0, ptr %p_z
  %fslot = getelementptr [64 x ptr], ptr %files, i64 0, i64 %nf
  store ptr %full, ptr %fslot, align 8
  %nf2 = add i64 %nf, 1
  store i64 %nf2, ptr %num_files_ptr, align 8
  br label %next_f
next_f:
  %nxt = call i32 @FindNextFileA(ptr %h, ptr %fdata)
  %has = icmp ne i32 %nxt, 0
  br i1 %has, label %loop, label %close
close:
  call i32 @FindClose(ptr %h)
  br label %done
done:
  ret void
}

; =============================================================================
; CLI Entry Point: @main (identical flags to macOS & Linux)
; =============================================================================

define i32 @main(i32 %argc, ptr %argv) {
entry:
  %files = alloca [64 x ptr], align 8
  %file_bufs = alloca [64 x ptr], align 8
  %file_lens = alloca [64 x i64], align 8
  %num_files_ptr = alloca i64, align 8
  store i64 0, ptr %num_files_ptr, align 8
  %entry_mod_str = alloca ptr, align 8
  %entry_fun_str = alloca ptr, align 8
  store ptr null, ptr %entry_mod_str, align 8
  store ptr null, ptr %entry_fun_str, align 8
  %no_jit_flag = alloca i64, align 8
  store i64 0, ptr %no_jit_flag, align 8

  %argc64 = sext i32 %argc to i64
  br label %arg_loop

arg_loop:
  %idx = phi i64 [ 1, %entry ], [ %next_idx, %arg_next ]
  %more = icmp slt i64 %idx, %argc64
  br i1 %more, label %arg_body, label %args_done

arg_body:
  %argp = getelementptr ptr, ptr %argv, i64 %idx
  %arg = load ptr, ptr %argp, align 8
  %is_smp1 = call i1 @host_streq(ptr %arg, ptr @.str_smp)
  %is_smp2 = call i1 @host_streq(ptr %arg, ptr @.str_smp_s)
  %is_smp = or i1 %is_smp1, %is_smp2
  br i1 %is_smp, label %handle_smp, label %chk_numa

handle_smp:
  %idx_p1 = add i64 %idx, 1
  %has_val = icmp slt i64 %idx_p1, %argc64
  br i1 %has_val, label %do_smp, label %arg_next_1
do_smp:
  %vp = getelementptr ptr, ptr %argv, i64 %idx_p1
  %vs = load ptr, ptr %vp, align 8
  %val = call i64 @host_atoi(ptr %vs)
  %lt1 = icmp slt i64 %val, 1
  %c1 = select i1 %lt1, i64 1, i64 %val
  %gt64 = icmp sgt i64 %c1, 64
  %clamped = select i1 %gt64, i64 64, i64 %c1
  store i64 %clamped, ptr @g_cpu_count, align 8
  br label %arg_next_2

chk_numa:
  %is_numa1 = call i1 @host_streq(ptr %arg, ptr @.str_numa)
  %is_numa2 = call i1 @host_streq(ptr %arg, ptr @.str_numa_s)
  %is_numa = or i1 %is_numa1, %is_numa2
  br i1 %is_numa, label %handle_numa, label %chk_nojit
handle_numa:
  %n_p1 = add i64 %idx, 1
  %n_has = icmp slt i64 %n_p1, %argc64
  br i1 %n_has, label %do_numa, label %arg_next_1
do_numa:
  %nvp = getelementptr ptr, ptr %argv, i64 %n_p1
  %nvs = load ptr, ptr %nvp, align 8
  %nval = call i64 @host_atoi(ptr %nvs)
  %nlt1 = icmp slt i64 %nval, 1
  %nc1 = select i1 %nlt1, i64 1, i64 %nval
  %ngt16 = icmp sgt i64 %nc1, 16
  %nclamped = select i1 %ngt16, i64 16, i64 %nc1
  store i64 %nclamped, ptr @g_numa_count, align 8
  br label %arg_next_2

chk_nojit:
  %is_nojit = call i1 @host_streq(ptr %arg, ptr @.str_no_jit)
  br i1 %is_nojit, label %handle_nojit, label %chk_s
handle_nojit:
  store i64 1, ptr %no_jit_flag, align 8
  br label %arg_next_1

chk_s:
  %is_s = call i1 @host_streq(ptr %arg, ptr @.str_s)
  br i1 %is_s, label %handle_s, label %chk_pa
handle_s:
  %s_p1 = add i64 %idx, 1
  %s_p2 = add i64 %idx, 2
  %s_has = icmp slt i64 %s_p2, %argc64
  br i1 %s_has, label %do_s, label %arg_next_1
do_s:
  %mp = getelementptr ptr, ptr %argv, i64 %s_p1
  %ms = load ptr, ptr %mp, align 8
  %fp = getelementptr ptr, ptr %argv, i64 %s_p2
  %fs = load ptr, ptr %fp, align 8
  store ptr %ms, ptr %entry_mod_str, align 8
  store ptr %fs, ptr %entry_fun_str, align 8
  br label %arg_next_3

chk_pa:
  %is_pa = call i1 @host_streq(ptr %arg, ptr @.str_pa)
  br i1 %is_pa, label %handle_pa, label %handle_file
handle_pa:
  %pa_p1 = add i64 %idx, 1
  %pa_has = icmp slt i64 %pa_p1, %argc64
  br i1 %pa_has, label %do_pa, label %arg_next_1
do_pa:
  %pa_vp = getelementptr ptr, ptr %argv, i64 %pa_p1
  %pa_dir = load ptr, ptr %pa_vp, align 8
  %dc = load i64, ptr @g_pa_dir_count, align 8
  %has_dslot = icmp slt i64 %dc, 32
  br i1 %has_dslot, label %reg_pa_dir, label %chk_eager_pa
reg_pa_dir:
  %dslot = getelementptr [32 x ptr], ptr @g_pa_dirs, i64 0, i64 %dc
  store ptr %pa_dir, ptr %dslot, align 8
  %dc2 = add i64 %dc, 1
  store i64 %dc2, ptr @g_pa_dir_count, align 8
  br label %chk_eager_pa
chk_eager_pa:
  %nbeams = call i64 @host_count_pa_beams(ptr %pa_dir)
  %is_small = icmp sle i64 %nbeams, 32
  %has_any = icmp sgt i64 %nbeams, 0
  %do_eager = and i1 %is_small, %has_any
  br i1 %do_eager, label %eager_pa, label %arg_next_2
eager_pa:
  call void @host_scan_pa_dir(ptr %pa_dir, ptr %files, ptr %num_files_ptr)
  br label %arg_next_2

handle_file:
  %nf = load i64, ptr %num_files_ptr, align 8
  %room = icmp slt i64 %nf, 64
  br i1 %room, label %add_file, label %arg_next_1
add_file:
  %fslot = getelementptr [64 x ptr], ptr %files, i64 0, i64 %nf
  store ptr %arg, ptr %fslot, align 8
  %nf2 = add i64 %nf, 1
  store i64 %nf2, ptr %num_files_ptr, align 8
  br label %arg_next_1

arg_next_1:
  %ni1 = add i64 %idx, 1
  br label %arg_next
arg_next_2:
  %ni2 = add i64 %idx, 2
  br label %arg_next
arg_next_3:
  %ni3 = add i64 %idx, 3
  br label %arg_next
arg_next:
  %next_idx = phi i64 [ %ni1, %arg_next_1 ], [ %ni2, %arg_next_2 ], [ %ni3, %arg_next_3 ]
  br label %arg_loop

args_done:
  %cpus = call i64 @hal_cpu_count()
  %numas = load i64, ptr @g_numa_count, align 8
  %too_many_numa = icmp sgt i64 %numas, %cpus
  %clamped_numa = select i1 %too_many_numa, i64 %cpus, i64 %numas
  store i64 %clamped_numa, ptr @g_numa_count, align 8

  %nj = load i64, ptr %no_jit_flag, align 8
  %nj_set = icmp ne i64 %nj, 0
  br i1 %nj_set, label %disable_jit, label %check_files
disable_jit:
  call void @jit_set_enabled(i64 0)
  br label %check_files

check_files:
  %nfiles = load i64, ptr %num_files_ptr, align 8
  %no_files = icmp eq i64 %nfiles, 0
  br i1 %no_files, label %try_lazy_entry, label %load_files

try_lazy_entry:
  %lazy_mod = load ptr, ptr %entry_mod_str, align 8
  %has_lazy_mod = icmp ne ptr %lazy_mod, null
  %lazy_ndirs = load i64, ptr @g_pa_dir_count, align 8
  %has_lazy_dirs = icmp sgt i64 %lazy_ndirs, 0
  %can_lazy = and i1 %has_lazy_mod, %has_lazy_dirs
  br i1 %can_lazy, label %load_lazy_entry, label %print_usage

load_lazy_entry:
  %lmlen = call i64 @host_strlen(ptr %lazy_mod)
  %lbuf_len = alloca i64, align 8
  %lbuf = call ptr @hal_find_and_load_beam(ptr %lazy_mod, i64 %lmlen, ptr %lbuf_len)
  %lok = icmp ne ptr %lbuf, null
  br i1 %lok, label %lazy_ok, label %open_err
lazy_ok:
  %llen = load i64, ptr %lbuf_len, align 8
  store ptr %lbuf, ptr @g_bundle_buf, align 8
  store i64 %llen, ptr @g_bundle_len, align 8
  br label %boot_vm

print_usage:
  %h_err1 = call ptr @GetStdHandle(i32 -12)
  %uw1 = alloca i32, align 4
  call i32 @WriteFile(ptr %h_err1, ptr @.str_usage, i32 78, ptr %uw1, ptr null)
  ret i32 1

load_files:
  %is_single = icmp eq i64 %nfiles, 1
  br i1 %is_single, label %load_single, label %load_multi

load_single:
  %f0p = getelementptr [64 x ptr], ptr %files, i64 0, i64 0
  %f0 = load ptr, ptr %f0p, align 8
  %len0 = alloca i64, align 8
  %buf0 = call ptr @host_read_file(ptr %f0, ptr %len0)
  %ok0 = icmp ne ptr %buf0, null
  br i1 %ok0, label %single_ok, label %open_err
single_ok:
  %l0 = load i64, ptr %len0, align 8
  store ptr %buf0, ptr @g_bundle_buf, align 8
  store i64 %l0, ptr @g_bundle_len, align 8
  br label %boot_vm

open_err:
  %h_err2 = call ptr @GetStdHandle(i32 -12)
  %ew2 = alloca i32, align 4
  call i32 @WriteFile(ptr %h_err2, ptr @.str_err_open, i32 28, ptr %ew2, ptr null)
  ret i32 1

load_multi:
  br label %read_all_loop
read_all_loop:
  %ri = phi i64 [ 0, %load_multi ], [ %ri_next, %read_all_ok ]
  %total_sz = phi i64 [ 8, %load_multi ], [ %total_sz2, %read_all_ok ]
  %rmore = icmp slt i64 %ri, %nfiles
  br i1 %rmore, label %read_all_body, label %pack_bundle
read_all_body:
  %rfp = getelementptr [64 x ptr], ptr %files, i64 0, i64 %ri
  %rf = load ptr, ptr %rfp, align 8
  %rlenp = getelementptr [64 x i64], ptr %file_lens, i64 0, i64 %ri
  %rbuf = call ptr @host_read_file(ptr %rf, ptr %rlenp)
  %rok = icmp ne ptr %rbuf, null
  br i1 %rok, label %read_all_ok, label %open_err
read_all_ok:
  %rbufp = getelementptr [64 x ptr], ptr %file_bufs, i64 0, i64 %ri
  store ptr %rbuf, ptr %rbufp, align 8
  %rlen = load i64, ptr %rlenp, align 8
  %add4 = add i64 %rlen, 4
  %total_sz2 = add i64 %total_sz, %add4
  %ri_next = add i64 %ri, 1
  br label %read_all_loop

pack_bundle:
  %bpages_pre = add i64 %total_sz, 4095
  %bpages = lshr i64 %bpages_pre, 12
  %bbuf = call ptr @hal_alloc_pages(i64 %bpages, i64 0)
  %bok = icmp ne ptr %bbuf, null
  br i1 %bok, label %write_hdr, label %open_err
write_hdr:
  store i8 88, ptr %bbuf, align 1
  %m1 = getelementptr i8, ptr %bbuf, i64 1
  store i8 66, ptr %m1, align 1
  %m2 = getelementptr i8, ptr %bbuf, i64 2
  store i8 77, ptr %m2, align 1
  %m3 = getelementptr i8, ptr %bbuf, i64 3
  store i8 66, ptr %m3, align 1
  %cnt_ptr = getelementptr i8, ptr %bbuf, i64 4
  %nfiles32 = trunc i64 %nfiles to i32
  call void @host_put_u32_le(ptr %cnt_ptr, i32 %nfiles32)
  br label %pack_loop
pack_loop:
  %pi = phi i64 [ 0, %write_hdr ], [ %pi_next, %pack_body ]
  %cursor = phi i64 [ 8, %write_hdr ], [ %cursor2, %pack_body ]
  %pmore = icmp slt i64 %pi, %nfiles
  br i1 %pmore, label %pack_body, label %pack_done
pack_body:
  %pbufp = getelementptr [64 x ptr], ptr %file_bufs, i64 0, i64 %pi
  %pbuf = load ptr, ptr %pbufp, align 8
  %plenp = getelementptr [64 x i64], ptr %file_lens, i64 0, i64 %pi
  %plen = load i64, ptr %plenp, align 8
  %dst_len = getelementptr i8, ptr %bbuf, i64 %cursor
  %plen32 = trunc i64 %plen to i32
  call void @host_put_u32_le(ptr %dst_len, i32 %plen32)
  %c_plus4 = add i64 %cursor, 4
  %dst_data = getelementptr i8, ptr %bbuf, i64 %c_plus4
  call void @host_memcpy(ptr %dst_data, ptr %pbuf, i64 %plen)
  %cursor2 = add i64 %c_plus4, %plen
  %pi_next = add i64 %pi, 1
  br label %pack_loop
pack_done:
  store ptr %bbuf, ptr @g_bundle_buf, align 8
  store i64 %total_sz, ptr @g_bundle_len, align 8
  br label %boot_vm

boot_vm:
  %final_buf = load ptr, ptr @g_bundle_buf, align 8
  %final_len = load i64, ptr @g_bundle_len, align 8
  %emod_s = load ptr, ptr %entry_mod_str, align 8
  %efun_s = load ptr, ptr %entry_fun_str, align 8
  %has_entry = icmp ne ptr %emod_s, null
  br i1 %has_entry, label %intern_entry, label %call_boot_default
intern_entry:
  call void @atom_init()
  %mlen = call i64 @host_strlen(ptr %emod_s)
  %flen = call i64 @host_strlen(ptr %efun_s)
  %mod_atom = call i64 @atom_intern(ptr %emod_s, i64 %mlen)
  %fun_atom = call i64 @atom_intern(ptr %efun_s, i64 %flen)
  %rc1 = call i64 @xbeam_boot(ptr %final_buf, i64 %final_len, i64 %mod_atom, i64 %fun_atom, i64 0)
  %rc1_32 = trunc i64 %rc1 to i32
  ret i32 %rc1_32
call_boot_default:
  %rc2 = call i64 @xbeam_boot(ptr %final_buf, i64 %final_len, i64 0, i64 0, i64 0)
  %rc2_32 = trunc i64 %rc2 to i32
  ret i32 %rc2_32
}
