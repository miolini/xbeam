; ============================================================================
; xbeam Platform HAL — macOS ARM64 Host (arm64-apple-darwin)
; Pure LLVM IR (LLVM 23 opaque pointers)
; ============================================================================

target triple = "arm64-apple-darwin"
target datalayout = "e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32"

; ----------------------------------------------------------------------------
; External Darwin libc / libSystem declarations
; ----------------------------------------------------------------------------
declare ptr  @mmap(ptr, i64, i32, i32, i32, i64)
declare i32  @munmap(ptr, i64)
declare void @pthread_jit_write_protect_np(i32)
declare void @sys_icache_invalidate(ptr, i64)
declare i32  @pthread_create(ptr, ptr, ptr, ptr)
declare i32  @pthread_detach(ptr)
declare i32  @sched_yield()
declare i64  @write(i32, ptr, i64)
declare i64  @read(i32, ptr, i64)
declare i32  @tcgetattr(i32, ptr)
declare i32  @tcsetattr(i32, i32, ptr)
declare i64  @pread(i32, ptr, i64, i64)
declare i64  @pwrite(i32, ptr, i64, i64)
declare i32  @fsync(i32)
declare i32  @unlink(ptr)
declare i32  @open(ptr, i32, ...)
declare i32  @close(i32)
declare i64  @lseek(i32, i64, i32)
declare i64  @sysconf(i32)
declare i64  @clock_gettime_nsec_np(i32)
declare void @exit(i32) noreturn
declare i32  @socket(i32, i32, i32)
declare i32  @setsockopt(i32, i32, i32, ptr, i32)
declare i32  @bind(i32, ptr, i32)
declare i32  @listen(i32, i32)
declare i32  @accept(i32, ptr, ptr)
declare i32  @connect(i32, ptr, i32)
declare i64  @recv(i32, ptr, i64, i32)
declare i64  @send(i32, ptr, i64, i32)
declare i64  @sendto(i32, ptr, i64, i32, ptr, i32)
declare i64  @recvfrom(i32, ptr, i64, i32, ptr, ptr)
declare i32  @poll(ptr, i32, i32)
declare void @arc4random_buf(ptr, i64)
declare ptr  @popen(ptr, ptr)
declare i64  @fread(ptr, i64, i64, ptr)
declare i32  @pclose(ptr)
declare i32  @kqueue()
declare i32  @kevent(i32, ptr, i32, ptr, i32, ptr)
declare ptr  @dlopen(ptr, i32)
declare ptr  @dlsym(ptr, ptr)
declare ptr  @opendir(ptr)
declare ptr  @readdir(ptr)
declare i32  @closedir(ptr)
declare ptr  @__error()

; ----------------------------------------------------------------------------
; External xbeam VM declarations (from docs/ABI.md)
; ----------------------------------------------------------------------------
declare void @atom_init()
declare i64  @atom_intern(ptr, i64)
declare void @jit_set_enabled(i64)
declare i64  @xbeam_boot(ptr, i64, i64, i64, i64)

; ----------------------------------------------------------------------------
; Host global state
; ----------------------------------------------------------------------------
@g_cpu_count    = internal global i64 0, align 8
@g_numa_count   = internal global i64 1, align 8
@g_bundle_buf   = internal global ptr null, align 8
@g_bundle_len   = internal global i64 0, align 8
@g_pa_pool      = internal global [65536 x i8] zeroinitializer, align 1
@g_pa_pool_off  = internal global i64 0, align 8
@g_pa_dirs      = internal global [32 x ptr] zeroinitializer, align 8
@g_pa_dir_count = internal global i64 0, align 8

; CLI option strings
@.str_smp       = private unnamed_addr constant [6 x i8] c"--smp\00", align 1
@.str_smp_s     = private unnamed_addr constant [5 x i8] c"-smp\00", align 1
@.str_numa      = private unnamed_addr constant [7 x i8] c"--numa\00", align 1
@.str_numa_s    = private unnamed_addr constant [6 x i8] c"-numa\00", align 1
@.str_no_jit    = private unnamed_addr constant [9 x i8] c"--no-jit\00", align 1
@.str_s         = private unnamed_addr constant [3 x i8] c"-s\00", align 1
@.str_pa        = private unnamed_addr constant [4 x i8] c"-pa\00", align 1
@.str_usage     = private unnamed_addr constant [78 x i8] c"Usage: xbeam [--smp N] [--numa N] [--no-jit] [-pa dir] [-s mod fun] file.beam\0A", align 1
@.str_err_open  = private unnamed_addr constant [29 x i8] c"xbeam: failed to open .beam\0A\00", align 1
@.str_mode_r    = private unnamed_addr constant [2 x i8] c"r\00", align 1

; ============================================================================
; 1. Memory & JIT Allocation
; ============================================================================

define ptr @hal_alloc_pages(i64 %num_pages, i64 %numa_node) {
entry:
  %gt0 = icmp sgt i64 %num_pages, 0
  ; Cap at 1<<30 pages (4 TiB) to prevent shl overflow
  %le_max = icmp sle i64 %num_pages, 1073741824
  %valid = and i1 %gt0, %le_max
  br i1 %valid, label %do_mmap, label %fail

do_mmap:
  %bytes = shl i64 %num_pages, 12
  ; PROT_READ|PROT_WRITE = 3, MAP_PRIVATE|MAP_ANON = 0x1002 (4098)
  %p = call ptr @mmap(ptr null, i64 %bytes, i32 3, i32 4098, i32 -1, i64 0)
  %pi = ptrtoint ptr %p to i64
  %is_fail = icmp eq i64 %pi, -1
  br i1 %is_fail, label %fail, label %ok

ok:
  ret ptr %p

fail:
  ret ptr null
}

define void @hal_free_pages(ptr %addr, i64 %num_pages) {
entry:
  %is_null = icmp eq ptr %addr, null
  %bad_n = icmp sle i64 %num_pages, 0
  %too_big = icmp sgt i64 %num_pages, 1073741824
  %skip1 = or i1 %is_null, %bad_n
  %skip = or i1 %skip1, %too_big
  br i1 %skip, label %done, label %do_unmap

do_unmap:
  %bytes = shl i64 %num_pages, 12
  %rc = call i32 @munmap(ptr %addr, i64 %bytes)
  br label %done

done:
  ret void
}

define ptr @hal_alloc_jit_pages(i64 %num_pages) {
entry:
  %gt0 = icmp sgt i64 %num_pages, 0
  %le_max = icmp sle i64 %num_pages, 1073741824
  %valid = and i1 %gt0, %le_max
  br i1 %valid, label %do_mmap, label %fail

do_mmap:
  %bytes = shl i64 %num_pages, 12
  ; PROT_READ|PROT_WRITE|PROT_EXEC = 7, MAP_PRIVATE|MAP_ANON|MAP_JIT = 0x1802 (6146)
  %p = call ptr @mmap(ptr null, i64 %bytes, i32 7, i32 6146, i32 -1, i64 0)
  %pi = ptrtoint ptr %p to i64
  %is_fail = icmp eq i64 %pi, -1
  br i1 %is_fail, label %fail, label %ok

ok:
  ret ptr %p

fail:
  ret ptr null
}

define void @hal_jit_write_protect(i64 %enable) {
entry:
  %en32 = trunc i64 %enable to i32
  call void @pthread_jit_write_protect_np(i32 %en32)
  ret void
}

define void @hal_icache_invalidate(ptr %addr, i64 %len) {
entry:
  %is_null = icmp eq ptr %addr, null
  %bad_len = icmp sle i64 %len, 0
  %skip = or i1 %is_null, %bad_len
  br i1 %skip, label %done, label %do_inv

do_inv:
  call void @sys_icache_invalidate(ptr %addr, i64 %len)
  br label %done

done:
  ret void
}

; ============================================================================
; 2. Console I/O & Monotonic Time
; ============================================================================

define void @hal_putc(i8 %ch) {
entry:
  %buf = alloca i8, align 1
  store i8 %ch, ptr %buf, align 1
  %n = call i64 @write(i32 1, ptr %buf, i64 1)
  ret void
}

define i64 @hal_write(ptr %buf, i64 %len) {
entry:
  %is_null = icmp eq ptr %buf, null
  %nonpos = icmp sle i64 %len, 0
  %skip = or i1 %is_null, %nonpos
  br i1 %skip, label %ret0, label %do_w

ret0:
  ret i64 0

do_w:
  %n = call i64 @write(i32 1, ptr %buf, i64 %len)
  ret i64 %n
}

define i64 @hal_time_ns() {
entry:
  ; CLOCK_MONOTONIC_RAW = 4 on macOS
  %ns = call i64 @clock_gettime_nsec_np(i32 4)
  ret i64 %ns
}

; ============================================================================
; 3. SMP / NUMA Topology & Threading
; ============================================================================

define i64 @hal_cpu_count() {
entry:
  %cached = load atomic i64, ptr @g_cpu_count acquire, align 8
  %has = icmp sgt i64 %cached, 0
  br i1 %has, label %ret_cached, label %detect

detect:
  ; _SC_NPROCESSORS_ONLN = 58 on macOS
  %n = call i64 @sysconf(i32 58)
  %lt1 = icmp slt i64 %n, 1
  %c1 = select i1 %lt1, i64 1, i64 %n
  %gt64 = icmp sgt i64 %c1, 64
  %clamped = select i1 %gt64, i64 64, i64 %c1
  store atomic i64 %clamped, ptr @g_cpu_count release, align 8
  ret i64 %clamped

ret_cached:
  ret i64 %cached
}

define i64 @hal_numa_node_count() {
entry:
  %n = load i64, ptr @g_numa_count, align 8
  %lt1 = icmp slt i64 %n, 1
  %res = select i1 %lt1, i64 1, i64 %n
  ret i64 %res
}

define i64 @hal_cpu_to_numa(i64 %cpu_id) {
entry:
  %cpus = call i64 @hal_cpu_count()
  %nodes = call i64 @hal_numa_node_count()
  %lt2 = icmp sle i64 %nodes, 1
  br i1 %lt2, label %zero, label %compute

zero:
  ret i64 0

compute:
  %neg = icmp slt i64 %cpu_id, 0
  %cid = select i1 %neg, i64 0, i64 %cpu_id
  %prod = mul i64 %cid, %nodes
  %node = udiv i64 %prod, %cpus
  %oob = icmp uge i64 %node, %nodes
  %last = sub i64 %nodes, 1
  %clamped = select i1 %oob, i64 %last, i64 %node
  ret i64 %clamped
}

define i64 @hal_spawn_cpu_thread(i64 %cpu_id, ptr %entry_fn, ptr %arg) {
entry:
  %tid = alloca ptr, align 8
  store ptr null, ptr %tid, align 8
  %rc = call i32 @pthread_create(ptr %tid, ptr null, ptr %entry_fn, ptr %arg)
  %ok = icmp eq i32 %rc, 0
  br i1 %ok, label %detach, label %fail

detach:
  %tval = load ptr, ptr %tid, align 8
  %drc = call i32 @pthread_detach(ptr %tval)
  ret i64 0

fail:
  %rc64 = sext i32 %rc to i64
  ret i64 %rc64
}

define void @hal_yield() {
entry:
  %rc = call i32 @sched_yield()
  ret void
}

; ============================================================================
; 4. Lifecycle & BEAM Bundle Accessor
; ============================================================================

define void @hal_halt(i64 %exit_code) {
entry:
  %code32 = trunc i64 %exit_code to i32
  call void @exit(i32 %code32)
  unreachable
}

define i64 @hal_load_beam_bundle(ptr %out_buf_ptr, ptr %out_len_ptr) {
entry:
  %buf = load ptr, ptr @g_bundle_buf, align 8
  %len = load i64, ptr @g_bundle_len, align 8
  %has_bp = icmp ne ptr %out_buf_ptr, null
  br i1 %has_bp, label %st_bp, label %chk_lp

st_bp:
  store ptr %buf, ptr %out_buf_ptr, align 8
  br label %chk_lp

chk_lp:
  %has_lp = icmp ne ptr %out_len_ptr, null
  br i1 %has_lp, label %st_lp, label %done

st_lp:
  store i64 %len, ptr %out_len_ptr, align 8
  br label %done

done:
  %ok = icmp ne ptr %buf, null
  %rc = select i1 %ok, i64 0, i64 -1
  ret i64 %rc
}

; ============================================================================
; 4b. TCP Socket HAL (Darwin BSD Sockets)
; ============================================================================

define i32 @hal_tcp_listen(i32 %port) {
entry:
  ; socket(AF_INET=2, SOCK_STREAM=1, 0)
  %fd = call i32 @socket(i32 2, i32 1, i32 0)
  %bad_fd = icmp slt i32 %fd, 0
  br i1 %bad_fd, label %fail_ret, label %set_reuse

set_reuse:
  %one = alloca i32, align 4
  store i32 1, ptr %one, align 4
  ; SOL_SOCKET=0xffff (65535), SO_REUSEADDR=0x0004 (4)
  %sr = call i32 @setsockopt(i32 %fd, i32 65535, i32 4, ptr %one, i32 4)
  ; Build macOS struct sockaddr_in (16 bytes):
  ;   [0]=sin_len(16), [1]=sin_family(2), [2..3]=htons(port), [4..15]=0
  %sa = alloca [16 x i8], align 4
  store i64 0, ptr %sa, align 4
  %sa8 = getelementptr i8, ptr %sa, i64 8
  store i64 0, ptr %sa8, align 4
  store i8 16, ptr %sa, align 1
  %sa1 = getelementptr i8, ptr %sa, i64 1
  store i8 2, ptr %sa1, align 1
  %p_hi32 = lshr i32 %port, 8
  %p_hi = trunc i32 %p_hi32 to i8
  %p_lo = trunc i32 %port to i8
  %sa2 = getelementptr i8, ptr %sa, i64 2
  %sa3 = getelementptr i8, ptr %sa, i64 3
  store i8 %p_hi, ptr %sa2, align 1
  store i8 %p_lo, ptr %sa3, align 1

  %brc = call i32 @bind(i32 %fd, ptr %sa, i32 16)
  %bad_bind = icmp slt i32 %brc, 0
  br i1 %bad_bind, label %close_fail, label %do_listen

do_listen:
  %lrc = call i32 @listen(i32 %fd, i32 128)
  %bad_listen = icmp slt i32 %lrc, 0
  br i1 %bad_listen, label %close_fail, label %ok

ok:
  ret i32 %fd

close_fail:
  %crc = call i32 @close(i32 %fd)
  br label %fail_ret

fail_ret:
  ret i32 -1
}

define internal i1 @host_is_eintr() {
entry:
  %ep = call ptr @__error()
  %ev = load i32, ptr %ep, align 4
  %is4 = icmp eq i32 %ev, 4 ; EINTR = 4 on Darwin
  ret i1 %is4
}

define i32 @hal_tcp_accept(i32 %listen_fd) {
entry:
  %bad = icmp slt i32 %listen_fd, 0
  br i1 %bad, label %ret_err, label %retry

retry:
  %cfd = call i32 @accept(i32 %listen_fd, ptr null, ptr null)
  %ok = icmp sge i32 %cfd, 0
  br i1 %ok, label %set_nosigpipe, label %chk_eintr

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %retry, label %ret_err

set_nosigpipe:
  ; Prevent SIGPIPE when client disconnects mid-send: SO_NOSIGPIPE = 0x1022 (4130)
  %one = alloca i32, align 4
  store i32 1, ptr %one, align 4
  %sr = call i32 @setsockopt(i32 %cfd, i32 65535, i32 4130, ptr %one, i32 4)
  ret i32 %cfd

ret_err:
  ret i32 -1
}

define i64 @hal_tcp_recv(i32 %fd, ptr %buf, i64 %len) {
entry:
  %bad_fd = icmp slt i32 %fd, 0
  %bad_buf = icmp eq ptr %buf, null
  %bad_len = icmp sle i64 %len, 0
  %b1 = or i1 %bad_fd, %bad_buf
  %bad = or i1 %b1, %bad_len
  br i1 %bad, label %ret_err, label %retry

retry:
  %n = call i64 @recv(i32 %fd, ptr %buf, i64 %len, i32 0)
  %is_err = icmp slt i64 %n, 0
  br i1 %is_err, label %chk_eintr, label %done

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %retry, label %ret_err

done:
  ret i64 %n

ret_err:
  ret i64 -1
}

define i64 @hal_tcp_send(i32 %fd, ptr %buf, i64 %len) {
entry:
  %bad_fd = icmp slt i32 %fd, 0
  %neg_len = icmp slt i64 %len, 0
  %bad1 = or i1 %bad_fd, %neg_len
  br i1 %bad1, label %fail, label %chk_len

chk_len:
  %is_zero = icmp eq i64 %len, 0
  br i1 %is_zero, label %ret_zero, label %chk_buf

chk_buf:
  %is_null = icmp eq ptr %buf, null
  br i1 %is_null, label %fail, label %loop

ret_zero:
  ret i64 0

loop:
  %sent = phi i64 [ 0, %chk_buf ], [ %sent2, %cont ], [ %sent, %eintr_retry ]
  %rem = sub i64 %len, %sent
  %p = getelementptr i8, ptr %buf, i64 %sent
  %n = call i64 @send(i32 %fd, ptr %p, i64 %rem, i32 0)
  %err = icmp slt i64 %n, 0
  br i1 %err, label %chk_eintr, label %chk_zero

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %eintr_retry, label %fail

eintr_retry:
  br label %loop

chk_zero:
  %is0 = icmp eq i64 %n, 0
  br i1 %is0, label %fail, label %cont

cont:
  %sent2 = add i64 %sent, %n
  %more = icmp slt i64 %sent2, %len
  br i1 %more, label %loop, label %done

done:
  ret i64 %sent2

fail:
  ret i64 -1
}

define void @hal_tcp_close(i32 %fd) {
entry:
  %ok = icmp sge i32 %fd, 0
  br i1 %ok, label %do_close, label %done

do_close:
  %rc = call i32 @close(i32 %fd)
  br label %done

done:
  ret void
}

; Non-blocking/timed readiness check: returns 1 if readable/HUP, 0 on timeout, -1 on error
define i32 @hal_tcp_poll_read(i32 %fd, i32 %timeout_ms) {
entry:
  %bad_fd = icmp slt i32 %fd, 0
  %bad_to = icmp slt i32 %timeout_ms, -1
  %bad = or i1 %bad_fd, %bad_to
  br i1 %bad, label %err, label %do_poll

do_poll:
  ; struct pollfd { int fd; short events; short revents; } (8 bytes)
  %pfd = alloca [8 x i8], align 4
  store i32 %fd, ptr %pfd, align 4
  %ev_p = getelementptr i8, ptr %pfd, i64 4
  store i16 1, ptr %ev_p, align 2 ; POLLIN = 0x0001
  %rev_p = getelementptr i8, ptr %pfd, i64 6
  store i16 0, ptr %rev_p, align 2
  br label %retry

retry:
  %rc = call i32 @poll(ptr %pfd, i32 1, i32 %timeout_ms)
  %pos = icmp sgt i32 %rc, 0
  br i1 %pos, label %chk_revents, label %chk_zero

chk_revents:
  %rev = load i16, ptr %rev_p, align 2
  ; POLLERR = 0x0008, POLLNVAL = 0x0020 -> mask 0x0028 (40)
  %err_bits = and i16 %rev, 40
  %has_err = icmp ne i16 %err_bits, 0
  br i1 %has_err, label %err, label %ready

ready:
  ret i32 1

chk_zero:
  %is0 = icmp eq i32 %rc, 0
  br i1 %is0, label %timeout, label %chk_eintr

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %retry, label %err

timeout:
  ret i32 0

err:
  ret i32 -1
}

; Parse IPv4 dotted-quad "A.B.C.D" into 4 bytes in %out4 (returns true on success)
define internal i1 @host_parse_ipv4(ptr %s, i64 %len, ptr %out4) {
entry:
  br label %oct_loop

oct_loop:
  %oct = phi i64 [ 0, %entry ], [ %oct_next, %oct_done ]
  %pos = phi i64 [ 0, %entry ], [ %pos_next, %oct_done ]
  %more_oct = icmp slt i64 %oct, 4
  br i1 %more_oct, label %dig_loop, label %chk_end

dig_loop:
  %p = phi i64 [ %pos, %oct_loop ], [ %p2, %dig_step ]
  %val = phi i64 [ 0, %oct_loop ], [ %val2, %dig_step ]
  %nd = phi i64 [ 0, %oct_loop ], [ %nd2, %dig_step ]
  %in_b = icmp slt i64 %p, %len
  br i1 %in_b, label %chk_ch, label %dig_end

chk_ch:
  %cp = getelementptr i8, ptr %s, i64 %p
  %ch = load i8, ptr %cp, align 1
  %ge0 = icmp uge i8 %ch, 48
  %le9 = icmp ule i8 %ch, 57
  %isd = and i1 %ge0, %le9
  br i1 %isd, label %dig_step, label %dig_end

dig_step:
  %d8 = sub i8 %ch, 48
  %d64 = zext i8 %d8 to i64
  %m10 = mul i64 %val, 10
  %val2 = add i64 %m10, %d64
  %gt255 = icmp ugt i64 %val2, 255
  %p2 = add i64 %p, 1
  %nd2 = add i64 %nd, 1
  br i1 %gt255, label %fail, label %dig_loop

dig_end:
  %has_d = icmp sgt i64 %nd, 0
  br i1 %has_d, label %store_oct, label %fail

store_oct:
  %bval = trunc i64 %val to i8
  %op = getelementptr i8, ptr %out4, i64 %oct
  store i8 %bval, ptr %op, align 1
  %oct_next = add i64 %oct, 1
  %need_dot = icmp slt i64 %oct_next, 4
  br i1 %need_dot, label %chk_dot, label %oct_done_last

chk_dot:
  %has_c = icmp slt i64 %p, %len
  br i1 %has_c, label %chk_dot2, label %fail

chk_dot2:
  %dp = getelementptr i8, ptr %s, i64 %p
  %dc = load i8, ptr %dp, align 1
  %is_dot = icmp eq i8 %dc, 46 ; '.'
  %p_after_dot = add i64 %p, 1
  br i1 %is_dot, label %oct_done, label %fail

oct_done_last:
  br label %oct_done

oct_done:
  %pos_next = phi i64 [ %p_after_dot, %chk_dot2 ], [ %p, %oct_done_last ]
  br label %oct_loop

chk_end:
  %at_end = icmp eq i64 %pos, %len
  ret i1 %at_end

fail:
  ret i1 false
}

; TCP client connect: parses IPv4 dotted-quad (or defaults "localhost"/empty -> 127.0.0.1)
define i32 @hal_tcp_connect(ptr %host, i64 %host_len, i32 %port) {
entry:
  %bad_p1 = icmp sle i32 %port, 0
  %bad_p2 = icmp sgt i32 %port, 65535
  %bad_p = or i1 %bad_p1, %bad_p2
  br i1 %bad_p, label %fail_ret, label %prep_addr

prep_addr:
  ; Build macOS struct sockaddr_in (16 bytes)
  %sa = alloca [16 x i8], align 4
  store i64 0, ptr %sa, align 4
  %sa8 = getelementptr i8, ptr %sa, i64 8
  store i64 0, ptr %sa8, align 4
  store i8 16, ptr %sa, align 1
  %sa1 = getelementptr i8, ptr %sa, i64 1
  store i8 2, ptr %sa1, align 1
  %p_hi32 = lshr i32 %port, 8
  %p_hi = trunc i32 %p_hi32 to i8
  %p_lo = trunc i32 %port to i8
  %sa2 = getelementptr i8, ptr %sa, i64 2
  %sa3 = getelementptr i8, ptr %sa, i64 3
  store i8 %p_hi, ptr %sa2, align 1
  store i8 %p_lo, ptr %sa3, align 1

  ; Default to 127.0.0.1
  %sa4 = getelementptr i8, ptr %sa, i64 4
  %sa5 = getelementptr i8, ptr %sa, i64 5
  %sa6 = getelementptr i8, ptr %sa, i64 6
  %sa7 = getelementptr i8, ptr %sa, i64 7
  store i8 127, ptr %sa4, align 1
  store i8 0, ptr %sa5, align 1
  store i8 0, ptr %sa6, align 1
  store i8 1, ptr %sa7, align 1

  %has_h = icmp ne ptr %host, null
  %has_l = icmp sgt i64 %host_len, 0
  %try_parse = and i1 %has_h, %has_l
  br i1 %try_parse, label %do_parse, label %do_sock

do_parse:
  %parsed = call i1 @host_parse_ipv4(ptr %host, i64 %host_len, ptr %sa4)
  ; If not dotted quad (e.g. "localhost"), keep 127.0.0.1
  br i1 %parsed, label %do_sock, label %reset_lo

reset_lo:
  store i8 127, ptr %sa4, align 1
  store i8 0, ptr %sa5, align 1
  store i8 0, ptr %sa6, align 1
  store i8 1, ptr %sa7, align 1
  br label %do_sock

do_sock:
  %fd = call i32 @socket(i32 2, i32 1, i32 0)
  %bad_fd = icmp slt i32 %fd, 0
  br i1 %bad_fd, label %fail_ret, label %do_conn

do_conn:
  %crc = call i32 @connect(i32 %fd, ptr %sa, i32 16)
  %ok = icmp eq i32 %crc, 0
  br i1 %ok, label %set_nosigpipe, label %close_fail

set_nosigpipe:
  %one = alloca i32, align 4
  store i32 1, ptr %one, align 4
  %sr = call i32 @setsockopt(i32 %fd, i32 65535, i32 4130, ptr %one, i32 4)
  ret i32 %fd

close_fail:
  %cl = call i32 @close(i32 %fd)
  br label %fail_ret

fail_ret:
  ret i32 -1
}

; ============================================================================
; 4b2. UDP Socket HAL, CSPRNG (@hal_random_bytes) & OS Command (@hal_popen_cmd)
; ============================================================================

define i32 @hal_udp_open(i32 %port) {
entry:
  %bad1 = icmp slt i32 %port, 0
  %bad2 = icmp sgt i32 %port, 65535
  %bad = or i1 %bad1, %bad2
  br i1 %bad, label %fail, label %do_sock

do_sock:
  ; socket(AF_INET=2, SOCK_DGRAM=2, 0)
  %fd = call i32 @socket(i32 2, i32 2, i32 0)
  %bad_fd = icmp slt i32 %fd, 0
  br i1 %bad_fd, label %fail, label %set_reuse

set_reuse:
  %one = alloca i32, align 4
  store i32 1, ptr %one, align 4
  %sr = call i32 @setsockopt(i32 %fd, i32 65535, i32 4, ptr %one, i32 4)
  ; macOS sockaddr_in (16 bytes)
  %sa = alloca [16 x i8], align 4
  store i64 0, ptr %sa, align 4
  %sa8 = getelementptr i8, ptr %sa, i64 8
  store i64 0, ptr %sa8, align 4
  store i8 16, ptr %sa, align 1
  %sa1 = getelementptr i8, ptr %sa, i64 1
  store i8 2, ptr %sa1, align 1
  %p_hi32 = lshr i32 %port, 8
  %p_hi = trunc i32 %p_hi32 to i8
  %p_lo = trunc i32 %port to i8
  %sa2 = getelementptr i8, ptr %sa, i64 2
  %sa3 = getelementptr i8, ptr %sa, i64 3
  store i8 %p_hi, ptr %sa2, align 1
  store i8 %p_lo, ptr %sa3, align 1
  %brc = call i32 @bind(i32 %fd, ptr %sa, i32 16)
  %bad_b = icmp slt i32 %brc, 0
  br i1 %bad_b, label %close_fail, label %ok

ok:
  ret i32 %fd

close_fail:
  %crc = call i32 @close(i32 %fd)
  br label %fail

fail:
  ret i32 -1
}

define i64 @hal_udp_send(i32 %fd, ptr %host, i64 %hlen, i32 %port, ptr %buf, i64 %len) {
entry:
  %b1 = icmp slt i32 %fd, 0
  %b2 = icmp sle i32 %port, 0
  %b3 = icmp sgt i32 %port, 65535
  %b4 = icmp slt i64 %len, 0
  %ba = or i1 %b1, %b2
  %bb = or i1 %b3, %b4
  %bad = or i1 %ba, %bb
  br i1 %bad, label %fail, label %chk_buf

chk_buf:
  %need_buf = icmp sgt i64 %len, 0
  %null_buf = icmp eq ptr %buf, null
  %bad_buf = and i1 %need_buf, %null_buf
  br i1 %bad_buf, label %fail, label %prep

prep:
  %sa = alloca [16 x i8], align 4
  store i64 0, ptr %sa, align 4
  %sa8 = getelementptr i8, ptr %sa, i64 8
  store i64 0, ptr %sa8, align 4
  store i8 16, ptr %sa, align 1
  %sa1 = getelementptr i8, ptr %sa, i64 1
  store i8 2, ptr %sa1, align 1
  %p_hi32 = lshr i32 %port, 8
  %p_hi = trunc i32 %p_hi32 to i8
  %p_lo = trunc i32 %port to i8
  %sa2 = getelementptr i8, ptr %sa, i64 2
  %sa3 = getelementptr i8, ptr %sa, i64 3
  store i8 %p_hi, ptr %sa2, align 1
  store i8 %p_lo, ptr %sa3, align 1
  %sa4 = getelementptr i8, ptr %sa, i64 4
  %sa5 = getelementptr i8, ptr %sa, i64 5
  %sa6 = getelementptr i8, ptr %sa, i64 6
  %sa7 = getelementptr i8, ptr %sa, i64 7
  store i8 127, ptr %sa4, align 1
  store i8 0, ptr %sa5, align 1
  store i8 0, ptr %sa6, align 1
  store i8 1, ptr %sa7, align 1

  %has_h = icmp ne ptr %host, null
  %has_l = icmp sgt i64 %hlen, 0
  %try_p = and i1 %has_h, %has_l
  br i1 %try_p, label %do_parse, label %retry

do_parse:
  %parsed = call i1 @host_parse_ipv4(ptr %host, i64 %hlen, ptr %sa4)
  br i1 %parsed, label %retry, label %reset_lo

reset_lo:
  store i8 127, ptr %sa4, align 1
  store i8 0, ptr %sa5, align 1
  store i8 0, ptr %sa6, align 1
  store i8 1, ptr %sa7, align 1
  br label %retry

retry:
  %n = call i64 @sendto(i32 %fd, ptr %buf, i64 %len, i32 0, ptr %sa, i32 16)
  %is_err = icmp slt i64 %n, 0
  br i1 %is_err, label %chk_eintr, label %done

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %retry, label %fail

done:
  ret i64 %n

fail:
  ret i64 -1
}

; Returns bytes read (>=0), -2 on timeout, -1 on error
define i64 @hal_udp_recv(i32 %fd, ptr %buf, i64 %len, ptr %out_ip, ptr %out_port, i32 %timeout_ms) {
entry:
  %b1 = icmp slt i32 %fd, 0
  %b2 = icmp eq ptr %buf, null
  %b3 = icmp sle i64 %len, 0
  %ba = or i1 %b1, %b2
  %bad = or i1 %ba, %b3
  br i1 %bad, label %fail, label %chk_to

chk_to:
  %use_poll = icmp sge i32 %timeout_ms, 0
  br i1 %use_poll, label %do_poll, label %do_recv_prep

do_poll:
  %pr = call i32 @hal_tcp_poll_read(i32 %fd, i32 %timeout_ms)
  %is_to = icmp eq i32 %pr, 0
  br i1 %is_to, label %timeout, label %chk_pr_err

chk_pr_err:
  %is_perr = icmp slt i32 %pr, 0
  br i1 %is_perr, label %fail, label %do_recv_prep

do_recv_prep:
  %sa = alloca [16 x i8], align 4
  %salen = alloca i32, align 4
  store i32 16, ptr %salen, align 4
  br label %retry

retry:
  %n = call i64 @recvfrom(i32 %fd, ptr %buf, i64 %len, i32 0, ptr %sa, ptr %salen)
  %is_err = icmp slt i64 %n, 0
  br i1 %is_err, label %chk_eintr, label %store_src

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %retry, label %fail

store_src:
  %has_ip = icmp ne ptr %out_ip, null
  br i1 %has_ip, label %st_ip, label %chk_port

st_ip:
  ; Extract big-endian IPv4 as host-order u32 (A<<24 | B<<16 | C<<8 | D)
  %p4 = getelementptr i8, ptr %sa, i64 4
  %p5 = getelementptr i8, ptr %sa, i64 5
  %p6 = getelementptr i8, ptr %sa, i64 6
  %p7 = getelementptr i8, ptr %sa, i64 7
  %i0 = load i8, ptr %p4, align 1
  %i1 = load i8, ptr %p5, align 1
  %i2 = load i8, ptr %p6, align 1
  %i3 = load i8, ptr %p7, align 1
  %z0 = zext i8 %i0 to i32
  %z1 = zext i8 %i1 to i32
  %z2 = zext i8 %i2 to i32
  %z3 = zext i8 %i3 to i32
  %s0 = shl i32 %z0, 24
  %s1 = shl i32 %z1, 16
  %s2 = shl i32 %z2, 8
  %ip_a = or i32 %s0, %s1
  %ip_b = or i32 %s2, %z3
  %ip32 = or i32 %ip_a, %ip_b
  store i32 %ip32, ptr %out_ip, align 4
  br label %chk_port

chk_port:
  %has_pt = icmp ne ptr %out_port, null
  br i1 %has_pt, label %st_port, label %done

st_port:
  %pp2 = getelementptr i8, ptr %sa, i64 2
  %pp3 = getelementptr i8, ptr %sa, i64 3
  %ph8 = load i8, ptr %pp2, align 1
  %pl8 = load i8, ptr %pp3, align 1
  %ph32 = zext i8 %ph8 to i32
  %pl32 = zext i8 %pl8 to i32
  %ph_sh = shl i32 %ph32, 8
  %pt32 = or i32 %ph_sh, %pl32
  store i32 %pt32, ptr %out_port, align 4
  br label %done

done:
  ret i64 %n

timeout:
  ret i64 -2

fail:
  ret i64 -1
}

define void @hal_udp_close(i32 %fd) {
entry:
  %ok = icmp sge i32 %fd, 0
  br i1 %ok, label %do_c, label %done

do_c:
  %rc = call i32 @close(i32 %fd)
  br label %done

done:
  ret void
}

define i32 @hal_random_bytes(ptr %buf, i64 %len) {
entry:
  %bad_l = icmp slt i64 %len, 0
  br i1 %bad_l, label %fail, label %chk_zero

chk_zero:
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ok, label %chk_buf

chk_buf:
  %is_null = icmp eq ptr %buf, null
  br i1 %is_null, label %fail, label %do_rand

do_rand:
  call void @arc4random_buf(ptr %buf, i64 %len)
  br label %ok

ok:
  ret i32 0

fail:
  ret i32 -1
}

@g_tty_saved    = internal global [72 x i8] zeroinitializer, align 8
@g_tty_raw_on   = internal global i32 0, align 4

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
  %rc = call i64 @read(i32 0, ptr %buf, i64 %len)
  %is_err = icmp slt i64 %rc, 0
  br i1 %is_err, label %chk_eintr, label %ret_ok

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %do_read, label %fail

ret_ok:
  ret i64 %rc

fail:
  ret i64 -1
}

; Darwin arm64 struct termios = 72 bytes, c_lflag (u64) at offset 24, ICANON=0x100, ECHO=0x008
define i32 @hal_tty_raw(i32 %enable) {
entry:
  %en = icmp ne i32 %enable, 0
  br i1 %en, label %do_enable, label %do_disable

do_enable:
  %rc1 = call i32 @tcgetattr(i32 0, ptr @g_tty_saved)
  %ok1 = icmp eq i32 %rc1, 0
  br i1 %ok1, label %apply_raw, label %fail

apply_raw:
  %tbuf = alloca [72 x i8], align 8
  call void @host_memcpy(ptr %tbuf, ptr @g_tty_saved, i64 72)
  %lfp = getelementptr i8, ptr %tbuf, i64 24
  %lf = load i64, ptr %lfp, align 8
  %lf2 = and i64 %lf, -265 ; ~(0x100 | 0x008)
  store i64 %lf2, ptr %lfp, align 8
  %rc2 = call i32 @tcsetattr(i32 0, i32 0, ptr %tbuf)
  %ok2 = icmp eq i32 %rc2, 0
  br i1 %ok2, label %mark_on, label %fail

mark_on:
  store i32 1, ptr @g_tty_raw_on, align 4
  ret i32 0

do_disable:
  %was_on = load i32, ptr @g_tty_raw_on, align 4
  %is_on = icmp ne i32 %was_on, 0
  br i1 %is_on, label %restore, label %probe_tty

restore:
  %rc3 = call i32 @tcsetattr(i32 0, i32 0, ptr @g_tty_saved)
  store i32 0, ptr @g_tty_raw_on, align 4
  %ok3 = icmp eq i32 %rc3, 0
  %res3 = select i1 %ok3, i32 0, i32 -1
  ret i32 %res3

probe_tty:
  %tmp = alloca [72 x i8], align 8
  %rc4 = call i32 @tcgetattr(i32 0, ptr %tmp)
  %ok4 = icmp eq i32 %rc4, 0
  %res4 = select i1 %ok4, i32 0, i32 -1
  ret i32 %res4

fail:
  ret i32 -1
}

define i64 @hal_popen_cmd(ptr %cmd, i64 %cmd_len, ptr %out_buf, i64 %out_cap) {
entry:
  %b1 = icmp eq ptr %cmd, null
  %b2 = icmp sle i64 %cmd_len, 0
  %b3 = icmp sgt i64 %cmd_len, 1020
  %b4 = icmp eq ptr %out_buf, null
  %b5 = icmp slt i64 %out_cap, 0
  %ba = or i1 %b1, %b2
  %bb = or i1 %b3, %b4
  %bc = or i1 %ba, %bb
  %bad = or i1 %bc, %b5
  br i1 %bad, label %fail, label %chk_nul

chk_nul:
  %hn = call i1 @host_has_nul(ptr %cmd, i64 %cmd_len)
  br i1 %hn, label %fail, label %do_open

do_open:
  %cbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %cbuf, ptr %cmd, i64 %cmd_len)
  %np = getelementptr i8, ptr %cbuf, i64 %cmd_len
  store i8 0, ptr %np, align 1
  %fp = call ptr @popen(ptr %cbuf, ptr @.str_mode_r)
  %is_null = icmp eq ptr %fp, null
  br i1 %is_null, label %fail, label %read_loop

read_loop:
  %tot = phi i64 [ 0, %do_open ], [ %tot2, %read_more ]
  %rem = sub i64 %out_cap, %tot
  %has_room = icmp sgt i64 %rem, 0
  br i1 %has_room, label %do_fread, label %close_fp

do_fread:
  %dst = getelementptr i8, ptr %out_buf, i64 %tot
  %n = call i64 @fread(ptr %dst, i64 1, i64 %rem, ptr %fp)
  %got = icmp ugt i64 %n, 0
  br i1 %got, label %read_more, label %close_fp

read_more:
  %tot2 = add i64 %tot, %n
  br label %read_loop

close_fp:
  %final_tot = phi i64 [ %tot, %read_loop ], [ %tot, %do_fread ]
  %prc = call i32 @pclose(ptr %fp)
  ret i64 %final_tot

fail:
  ret i64 -1
}

; ============================================================================
; 4b3. Darwin kqueue I/O Poller HAL & Dynamic NIF Loader (dlopen/dlsym)
; macOS arm64 struct kevent (32 bytes):
;   +0: u64 ident, +8: i16 filter, +10: u16 flags, +12: u32 fflags,
;   +16: i64 data, +24: ptr/i64 udata
; ============================================================================

define i32 @hal_kq_create() {
entry:
  %kq = call i32 @kqueue()
  ret i32 %kq
}

define i32 @hal_kq_watch_read(i32 %kq, i32 %fd, i64 %udata) {
entry:
  %b1 = icmp slt i32 %kq, 0
  %b2 = icmp slt i32 %fd, 0
  %bad = or i1 %b1, %b2
  br i1 %bad, label %fail, label %do_reg

do_reg:
  %kev = alloca [32 x i8], align 8
  %fd64 = zext i32 %fd to i64
  store i64 %fd64, ptr %kev, align 8
  %p8 = getelementptr i8, ptr %kev, i64 8
  store i16 -1, ptr %p8, align 2       ; EVFILT_READ = -1
  %p10 = getelementptr i8, ptr %kev, i64 10
  store i16 21, ptr %p10, align 2      ; EV_ADD(1) | EV_ENABLE(4) | EV_ONESHOT(16) = 21
  %p12 = getelementptr i8, ptr %kev, i64 12
  store i32 0, ptr %p12, align 4
  %p16 = getelementptr i8, ptr %kev, i64 16
  store i64 0, ptr %p16, align 8
  %p24 = getelementptr i8, ptr %kev, i64 24
  store i64 %udata, ptr %p24, align 8
  %rc = call i32 @kevent(i32 %kq, ptr %kev, i32 1, ptr null, i32 0, ptr null)
  %ok = icmp sge i32 %rc, 0
  br i1 %ok, label %ret_ok, label %fail

ret_ok:
  ret i32 0

fail:
  ret i32 -1
}

define i32 @hal_kq_unwatch(i32 %kq, i32 %fd) {
entry:
  %b1 = icmp slt i32 %kq, 0
  %b2 = icmp slt i32 %fd, 0
  %bad = or i1 %b1, %b2
  br i1 %bad, label %fail, label %do_del

do_del:
  %kev = alloca [32 x i8], align 8
  %fd64 = zext i32 %fd to i64
  store i64 %fd64, ptr %kev, align 8
  %p8 = getelementptr i8, ptr %kev, i64 8
  store i16 -1, ptr %p8, align 2       ; EVFILT_READ = -1
  %p10 = getelementptr i8, ptr %kev, i64 10
  store i16 2, ptr %p10, align 2       ; EV_DELETE = 2
  %p12 = getelementptr i8, ptr %kev, i64 12
  store i32 0, ptr %p12, align 4
  %p16 = getelementptr i8, ptr %kev, i64 16
  store i64 0, ptr %p16, align 8
  %p24 = getelementptr i8, ptr %kev, i64 24
  store i64 0, ptr %p24, align 8
  %rc = call i32 @kevent(i32 %kq, ptr %kev, i32 1, ptr null, i32 0, ptr null)
  %ok = icmp sge i32 %rc, 0
  br i1 %ok, label %ret_ok, label %fail

ret_ok:
  ret i32 0

fail:
  ret i32 -1
}

; Polls kqueue: out_fds is i32*, out_udata is i64*. Returns event count (>=0) or -1.
define i64 @hal_kq_poll(i32 %kq, ptr %out_fds, ptr %out_udata, i64 %max_ev, i32 %timeout_ms) {
entry:
  %b1 = icmp slt i32 %kq, 0
  %b2 = icmp eq ptr %out_fds, null
  %b3 = icmp eq ptr %out_udata, null
  %b4 = icmp sle i64 %max_ev, 0
  %ba = or i1 %b1, %b2
  %bb = or i1 %b3, %b4
  %bad = or i1 %ba, %bb
  br i1 %bad, label %fail, label %prep

prep:
  %evs = alloca [64 x [32 x i8]], align 8
  %ts  = alloca [2 x i64], align 8
  %gt64 = icmp sgt i64 %max_ev, 64
  %nev64 = select i1 %gt64, i64 64, i64 %max_ev
  %nev32 = trunc i64 %nev64 to i32
  %has_to = icmp sge i32 %timeout_ms, 0
  br i1 %has_to, label %set_ts, label %call_kev

set_ts:
  %ms64 = zext i32 %timeout_ms to i64
  %sec = udiv i64 %ms64, 1000
  %rem_ms = urem i64 %ms64, 1000
  %nsec = mul i64 %rem_ms, 1000000
  store i64 %sec, ptr %ts, align 8
  %ts1 = getelementptr [2 x i64], ptr %ts, i64 0, i64 1
  store i64 %nsec, ptr %ts1, align 8
  br label %call_kev

call_kev:
  %ts_ptr = phi ptr [ %ts, %set_ts ], [ null, %prep ]
  %rc = call i32 @kevent(i32 %kq, ptr null, i32 0, ptr %evs, i32 %nev32, ptr %ts_ptr)
  %is_err = icmp slt i32 %rc, 0
  br i1 %is_err, label %chk_eintr, label %copy_loop_init

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %ret0, label %fail

ret0:
  ret i64 0

copy_loop_init:
  %cnt = sext i32 %rc to i64
  br label %copy_loop

copy_loop:
  %i = phi i64 [ 0, %copy_loop_init ], [ %inext, %copy_body ]
  %more = icmp slt i64 %i, %cnt
  br i1 %more, label %copy_body, label %done

copy_body:
  %evp = getelementptr [64 x [32 x i8]], ptr %evs, i64 0, i64 %i, i64 0
  %ident64 = load i64, ptr %evp, align 8
  %fd32 = trunc i64 %ident64 to i32
  %ud_p = getelementptr i8, ptr %evp, i64 24
  %ud = load i64, ptr %ud_p, align 8
  %ofd = getelementptr i32, ptr %out_fds, i64 %i
  %oud = getelementptr i64, ptr %out_udata, i64 %i
  store i32 %fd32, ptr %ofd, align 4
  store i64 %ud, ptr %oud, align 8
  %inext = add i64 %i, 1
  br label %copy_loop

done:
  ret i64 %cnt

fail:
  ret i64 -1
}

define ptr @hal_dlopen(ptr %path, i64 %len) {
entry:
  %b1 = icmp eq ptr %path, null
  %b2 = icmp sle i64 %len, 0
  %b3 = icmp sgt i64 %len, 1020
  %ba = or i1 %b1, %b2
  %bad = or i1 %ba, %b3
  br i1 %bad, label %fail, label %chk_nul

chk_nul:
  %hn = call i1 @host_has_nul(ptr %path, i64 %len)
  br i1 %hn, label %fail, label %do_open

do_open:
  %pbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %pbuf, ptr %path, i64 %len)
  %np = getelementptr i8, ptr %pbuf, i64 %len
  store i8 0, ptr %np, align 1
  ; RTLD_NOW = 2
  %h = call ptr @dlopen(ptr %pbuf, i32 2)
  ret ptr %h

fail:
  ret ptr null
}

define ptr @hal_dlsym(ptr %handle, ptr %sym, i64 %len) {
entry:
  %b1 = icmp eq ptr %handle, null
  %b2 = icmp eq ptr %sym, null
  %b3 = icmp sle i64 %len, 0
  %b4 = icmp sgt i64 %len, 254
  %ba = or i1 %b1, %b2
  %bb = or i1 %b3, %b4
  %bad = or i1 %ba, %bb
  br i1 %bad, label %fail, label %chk_nul

chk_nul:
  %hn = call i1 @host_has_nul(ptr %sym, i64 %len)
  br i1 %hn, label %fail, label %do_sym

do_sym:
  %sbuf = alloca [256 x i8], align 1
  call void @host_memcpy(ptr %sbuf, ptr %sym, i64 %len)
  %np = getelementptr i8, ptr %sbuf, i64 %len
  store i8 0, ptr %np, align 1
  %p = call ptr @dlsym(ptr %handle, ptr %sbuf)
  ret ptr %p

fail:
  ret ptr null
}

; ============================================================================
; 4c. File I/O HAL (Darwin POSIX open/close/pread/pwrite/lseek/fsync/unlink)
; ============================================================================

define internal i1 @host_has_nul(ptr %p, i64 %len) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %more = icmp slt i64 %i, %len
  br i1 %more, label %body, label %no_nul

body:
  %bp = getelementptr i8, ptr %p, i64 %i
  %b = load i8, ptr %bp, align 1
  %is0 = icmp eq i8 %b, 0
  br i1 %is0, label %found_nul, label %cont

cont:
  %next = add i64 %i, 1
  br label %loop

found_nul:
  ret i1 true

no_nul:
  ret i1 false
}

; flags: bit 0=read, bit 1=write, bit 2=create(0x200), bit 3=trunc(0x400), bit 4=append(0x8)
define i32 @hal_file_open(ptr %path, i64 %path_len, i32 %flags) {
entry:
  %bad_p = icmp eq ptr %path, null
  %bad_l1 = icmp sle i64 %path_len, 0
  %bad_l2 = icmp sgt i64 %path_len, 1020
  %b1 = or i1 %bad_p, %bad_l1
  %bad = or i1 %b1, %bad_l2
  br i1 %bad, label %fail, label %chk_nul

chk_nul:
  %has_nul = call i1 @host_has_nul(ptr %path, i64 %path_len)
  br i1 %has_nul, label %fail, label %prep

prep:
  %pbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %pbuf, ptr %path, i64 %path_len)
  %nul_p = getelementptr i8, ptr %pbuf, i64 %path_len
  store i8 0, ptr %nul_p, align 1

  ; Translate portable flags -> Darwin O_* flags
  %has_r = and i32 %flags, 1
  %has_w = and i32 %flags, 2
  %is_r = icmp ne i32 %has_r, 0
  %is_w = icmp ne i32 %has_w, 0
  %is_rw = and i1 %is_r, %is_w
  %acc1 = select i1 %is_w, i32 1, i32 0       ; O_WRONLY=1, O_RDONLY=0
  %acc = select i1 %is_rw, i32 2, i32 %acc1   ; O_RDWR=2

  %has_c = and i32 %flags, 4
  %is_c = icmp ne i32 %has_c, 0
  %fc = select i1 %is_c, i32 512, i32 0       ; O_CREAT = 0x0200 (512)

  %has_t = and i32 %flags, 8
  %is_t = icmp ne i32 %has_t, 0
  %ft = select i1 %is_t, i32 1024, i32 0      ; O_TRUNC = 0x0400 (1024)

  %has_a = and i32 %flags, 16
  %is_a = icmp ne i32 %has_a, 0
  %fa = select i1 %is_a, i32 8, i32 0         ; O_APPEND = 0x0008 (8)

  %o1 = or i32 %acc, %fc
  %o2 = or i32 %o1, %ft
  %oflags = or i32 %o2, %fa
  br label %retry

retry:
  %fd = call i32 (ptr, i32, ...) @open(ptr %pbuf, i32 %oflags, i32 420) ; mode 0644
  %ok = icmp sge i32 %fd, 0
  br i1 %ok, label %done, label %chk_eintr

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %retry, label %fail

done:
  ret i32 %fd

fail:
  ret i32 -1
}

define void @hal_file_close(i32 %fd) {
entry:
  %ok = icmp sge i32 %fd, 0
  br i1 %ok, label %do_close, label %done

do_close:
  %rc = call i32 @close(i32 %fd)
  br label %done

done:
  ret void
}

define i64 @hal_file_pread(i32 %fd, ptr %buf, i64 %len, i64 %offset) {
entry:
  %bad_fd = icmp slt i32 %fd, 0
  %bad_buf = icmp eq ptr %buf, null
  %bad_off = icmp slt i64 %offset, 0
  %bad_len = icmp slt i64 %len, 0
  %b1 = or i1 %bad_fd, %bad_buf
  %b2 = or i1 %bad_off, %bad_len
  %bad = or i1 %b1, %b2
  br i1 %bad, label %fail, label %chk_len

chk_len:
  %is_zero = icmp eq i64 %len, 0
  br i1 %is_zero, label %ret0, label %retry

ret0:
  ret i64 0

retry:
  %n = call i64 @pread(i32 %fd, ptr %buf, i64 %len, i64 %offset)
  %is_err = icmp slt i64 %n, 0
  br i1 %is_err, label %chk_eintr, label %done

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %retry, label %fail

done:
  ret i64 %n

fail:
  ret i64 -1
}

define i64 @hal_file_pwrite(i32 %fd, ptr %buf, i64 %len, i64 %offset) {
entry:
  %bad_fd = icmp slt i32 %fd, 0
  %bad_off = icmp slt i64 %offset, 0
  %bad_len = icmp slt i64 %len, 0
  %end_off = add i64 %offset, %len
  %off_wrap = icmp slt i64 %end_off, %offset
  %b1 = or i1 %bad_fd, %bad_off
  %b2 = or i1 %bad_len, %off_wrap
  %bad1 = or i1 %b1, %b2
  br i1 %bad1, label %fail, label %chk_len

chk_len:
  %is_zero = icmp eq i64 %len, 0
  br i1 %is_zero, label %ret0, label %chk_buf

chk_buf:
  %is_null = icmp eq ptr %buf, null
  br i1 %is_null, label %fail, label %loop

ret0:
  ret i64 0

loop:
  %written = phi i64 [ 0, %chk_buf ], [ %written2, %cont ], [ %written, %eintr_retry ]
  %rem = sub i64 %len, %written
  %p = getelementptr i8, ptr %buf, i64 %written
  %cur_off = add i64 %offset, %written
  %n = call i64 @pwrite(i32 %fd, ptr %p, i64 %rem, i64 %cur_off)
  %is_err = icmp slt i64 %n, 0
  br i1 %is_err, label %chk_eintr, label %chk_zero

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %eintr_retry, label %fail

eintr_retry:
  br label %loop

chk_zero:
  %is0 = icmp eq i64 %n, 0
  br i1 %is0, label %fail, label %cont

cont:
  %written2 = add i64 %written, %n
  %more = icmp slt i64 %written2, %len
  br i1 %more, label %loop, label %done

done:
  ret i64 %written2

fail:
  ret i64 -1
}

define i64 @hal_file_size(i32 %fd) {
entry:
  %bad = icmp slt i32 %fd, 0
  br i1 %bad, label %fail, label %do_seek

do_seek:
  ; SEEK_END = 2 (pread/pwrite do not depend on current file offset)
  %sz = call i64 @lseek(i32 %fd, i64 0, i32 2)
  ret i64 %sz

fail:
  ret i64 -1
}

define i32 @hal_file_sync(i32 %fd) {
entry:
  %bad = icmp slt i32 %fd, 0
  br i1 %bad, label %fail, label %retry

retry:
  %rc = call i32 @fsync(i32 %fd)
  %ok = icmp sge i32 %rc, 0
  br i1 %ok, label %done, label %chk_eintr

chk_eintr:
  %eintr = call i1 @host_is_eintr()
  br i1 %eintr, label %retry, label %fail

done:
  ret i32 %rc

fail:
  ret i32 -1
}

define i32 @hal_file_delete(ptr %path, i64 %path_len) {
entry:
  %bad_p = icmp eq ptr %path, null
  %bad_l1 = icmp sle i64 %path_len, 0
  %bad_l2 = icmp sgt i64 %path_len, 1020
  %b1 = or i1 %bad_p, %bad_l1
  %bad = or i1 %b1, %bad_l2
  br i1 %bad, label %fail, label %chk_nul

chk_nul:
  %has_nul = call i1 @host_has_nul(ptr %path, i64 %path_len)
  br i1 %has_nul, label %fail, label %do_unlink

do_unlink:
  %pbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %pbuf, ptr %path, i64 %path_len)
  %nul_p = getelementptr i8, ptr %pbuf, i64 %path_len
  store i8 0, ptr %nul_p, align 1
  %rc = call i32 @unlink(ptr %pbuf)
  ret i32 %rc

fail:
  ret i32 -1
}

define i64 @hal_list_dir(ptr %path, i64 %plen, ptr %out_buf, i64 %out_cap) {
entry:
  %bad_p = icmp eq ptr %path, null
  %bad_l1 = icmp sle i64 %plen, 0
  %bad_l2 = icmp sgt i64 %plen, 1020
  %bad_o = icmp eq ptr %out_buf, null
  %bad_c = icmp slt i64 %out_cap, 0
  %b1 = or i1 %bad_p, %bad_l1
  %b2 = or i1 %bad_l2, %bad_o
  %b3 = or i1 %b1, %b2
  %bad = or i1 %b3, %bad_c
  br i1 %bad, label %fail, label %chk_nul

chk_nul:
  %has_nul = call i1 @host_has_nul(ptr %path, i64 %plen)
  br i1 %has_nul, label %fail, label %do_open

do_open:
  %pbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %pbuf, ptr %path, i64 %plen)
  %nul_p = getelementptr i8, ptr %pbuf, i64 %plen
  store i8 0, ptr %nul_p, align 1
  %dp = call ptr @opendir(ptr %pbuf)
  %is_null = icmp eq ptr %dp, null
  br i1 %is_null, label %fail, label %loop

loop:
  %pos = phi i64 [ 0, %do_open ], [ %pos_next, %next_ent ]
  %ent = call ptr @readdir(ptr %dp)
  %eof = icmp eq ptr %ent, null
  br i1 %eof, label %close_dir, label %chk_entry

chk_entry:
  ; Darwin struct dirent: d_namlen (i16) at +18, d_name at +21
  %nlen_p = getelementptr i8, ptr %ent, i64 18
  %nlen16 = load i16, ptr %nlen_p, align 1
  %nlen = zext i16 %nlen16 to i64
  %dname = getelementptr i8, ptr %ent, i64 21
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
  br i1 %fits, label %emit_sep, label %close_dir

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
  br label %next_ent

skip:
  br label %next_ent

next_ent:
  %pos_next = phi i64 [ %pos, %skip ], [ %pos_written, %write_name ]
  br label %loop

close_dir:
  %ret_pos = phi i64 [ %pos, %loop ], [ %pos, %do_copy ]
  %crc = call i32 @closedir(ptr %dp)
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
  br i1 %has_nul, label %fail, label %chk_dir

chk_dir:
  %pbuf = alloca [1024 x i8], align 1
  call void @host_memcpy(ptr %pbuf, ptr %path, i64 %plen)
  %nul_p = getelementptr i8, ptr %pbuf, i64 %plen
  store i8 0, ptr %nul_p, align 1
  %dp = call ptr @opendir(ptr %pbuf)
  %is_dir = icmp ne ptr %dp, null
  br i1 %is_dir, label %ret_dir, label %chk_file

ret_dir:
  %crc = call i32 @closedir(ptr %dp)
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
  %fd = call i32 (ptr, i32, ...) @open(ptr %pbuf, i32 0, i32 0)
  %fd_bad = icmp slt i32 %fd, 0
  br i1 %fd_bad, label %fail, label %got_file

got_file:
  %sz = call i64 @lseek(i32 %fd, i64 0, i32 2)
  %cc = call i32 @close(i32 %fd)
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

; ============================================================================
; 5. Internal String & File Helpers (Pure LLVM IR)
; ============================================================================

define internal i64 @host_strlen(ptr %s) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %p = getelementptr i8, ptr %s, i64 %i
  %c = load i8, ptr %p, align 1
  %z = icmp eq i8 %c, 0
  br i1 %z, label %done, label %cont

cont:
  %next = add i64 %i, 1
  br label %loop

done:
  ret i64 %i
}

define internal i1 @host_streq(ptr %a, ptr %b) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %pa = getelementptr i8, ptr %a, i64 %i
  %pb = getelementptr i8, ptr %b, i64 %i
  %ca = load i8, ptr %pa, align 1
  %cb = load i8, ptr %pb, align 1
  %eq = icmp eq i8 %ca, %cb
  br i1 %eq, label %check_end, label %not_eq

check_end:
  %end = icmp eq i8 %ca, 0
  br i1 %end, label %is_eq, label %cont

cont:
  %next = add i64 %i, 1
  br label %loop

is_eq:
  ret i1 true

not_eq:
  ret i1 false
}

define internal i64 @host_atoi(ptr %s) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %digit ]
  %acc = phi i64 [ 0, %entry ], [ %acc2, %digit ]
  %p = getelementptr i8, ptr %s, i64 %i
  %c = load i8, ptr %p, align 1
  %ge0 = icmp uge i8 %c, 48
  %le9 = icmp ule i8 %c, 57
  %isd = and i1 %ge0, %le9
  br i1 %isd, label %digit, label %done

digit:
  %d8 = sub i8 %c, 48
  %d64 = zext i8 %d8 to i64
  %mul10 = mul i64 %acc, 10
  %acc2 = add i64 %mul10, %d64
  %next = add i64 %i, 1
  br label %loop

done:
  ret i64 %acc
}

; Read entire file into newly allocated pages; returns ptr (or null) and stores length.
define internal ptr @host_read_file(ptr %path, ptr %out_len) {
entry:
  %fd = call i32 (ptr, i32, ...) @open(ptr %path, i32 0)
  %bad_fd = icmp slt i32 %fd, 0
  br i1 %bad_fd, label %fail, label %opened

opened:
  ; SEEK_END = 2, SEEK_SET = 0; cap file size at 256 MB to prevent overflow
  %sz = call i64 @lseek(i32 %fd, i64 0, i32 2)
  %bad_sz1 = icmp sle i64 %sz, 0
  %bad_sz2 = icmp sgt i64 %sz, 268435456
  %bad_sz = or i1 %bad_sz1, %bad_sz2
  br i1 %bad_sz, label %close_fail, label %seek0

seek0:
  %z0 = call i64 @lseek(i32 %fd, i64 0, i32 0)
  %pages_pre = add i64 %sz, 4095
  %pages = lshr i64 %pages_pre, 12
  %buf = call ptr @hal_alloc_pages(i64 %pages, i64 0)
  %is_null = icmp eq ptr %buf, null
  br i1 %is_null, label %close_fail, label %read_loop

read_loop:
  %off = phi i64 [ 0, %seek0 ], [ %off2, %read_more ], [ %off, %read_eintr ]
  %rem = sub i64 %sz, %off
  %dst = getelementptr i8, ptr %buf, i64 %off
  %n = call i64 @read(i32 %fd, ptr %dst, i64 %rem)
  %is_err = icmp slt i64 %n, 0
  br i1 %is_err, label %read_chk_eintr, label %read_chk_eof

read_chk_eintr:
  %reintr = call i1 @host_is_eintr()
  br i1 %reintr, label %read_eintr, label %read_free_fail

read_eintr:
  br label %read_loop

read_free_fail:
  call void @hal_free_pages(ptr %buf, i64 %pages)
  br label %close_fail

read_chk_eof:
  %eof = icmp eq i64 %n, 0
  br i1 %eof, label %read_done, label %read_more

read_more:
  %off2 = add i64 %off, %n
  %more = icmp slt i64 %off2, %sz
  br i1 %more, label %read_loop, label %read_done

read_done:
  %final_len = phi i64 [ %off, %read_chk_eof ], [ %off2, %read_more ]
  %crc = call i32 @close(i32 %fd)
  store i64 %final_len, ptr %out_len, align 8
  ret ptr %buf

close_fail:
  %crc2 = call i32 @close(i32 %fd)
  br label %fail

fail:
  store i64 0, ptr %out_len, align 8
  ret ptr null
}

; Write little-endian u32 into byte buffer
define internal void @host_put_u32_le(ptr %dst, i32 %val) {
entry:
  store i32 %val, ptr %dst, align 1
  ret void
}

; Copy bytes
define internal void @host_memcpy(ptr %dst, ptr %src, i64 %len) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %cond = icmp slt i64 %i, %len
  br i1 %cond, label %body, label %done

body:
  %ps = getelementptr i8, ptr %src, i64 %i
  %pd = getelementptr i8, ptr %dst, i64 %i
  %b = load i8, ptr %ps, align 1
  store i8 %b, ptr %pd, align 1
  %next = add i64 %i, 1
  br label %loop

done:
  ret void
}

; Check if C string ends with ".beam"
define internal i1 @host_ends_with_beam(ptr %name, i64 %len) {
entry:
  %gt5 = icmp ugt i64 %len, 5
  br i1 %gt5, label %chk, label %no

chk:
  %off = sub i64 %len, 5
  %p0 = getelementptr i8, ptr %name, i64 %off
  %p1 = getelementptr i8, ptr %p0, i64 1
  %p2 = getelementptr i8, ptr %p0, i64 2
  %p3 = getelementptr i8, ptr %p0, i64 3
  %p4 = getelementptr i8, ptr %p0, i64 4
  %c0 = load i8, ptr %p0, align 1
  %c1 = load i8, ptr %p1, align 1
  %c2 = load i8, ptr %p2, align 1
  %c3 = load i8, ptr %p3, align 1
  %c4 = load i8, ptr %p4, align 1
  %m0 = icmp eq i8 %c0, 46  ; '.'
  %m1 = icmp eq i8 %c1, 98  ; 'b'
  %m2 = icmp eq i8 %c2, 101 ; 'e'
  %m3 = icmp eq i8 %c3, 97  ; 'a'
  %m4 = icmp eq i8 %c4, 109 ; 'm'
  %a01 = and i1 %m0, %m1
  %a23 = and i1 %m2, %m3
  %a03 = and i1 %a01, %a23
  %all = and i1 %a03, %m4
  ret i1 %all

no:
  ret i1 false
}

; Scan directory for *.beam files and append full paths to %files[0..63]
; Returns count of *.beam files in %dir
define internal i64 @host_count_pa_beams(ptr %dir) {
entry:
  %dp = call ptr @opendir(ptr %dir)
  %is_null = icmp eq ptr %dp, null
  br i1 %is_null, label %ret0, label %loop

ret0:
  ret i64 0

loop:
  %cnt = phi i64 [ 0, %entry ], [ %cnt_next, %next_ent ]
  %ent = call ptr @readdir(ptr %dp)
  %eof = icmp eq ptr %ent, null
  br i1 %eof, label %close_dir, label %chk

chk:
  %nlen_p = getelementptr i8, ptr %ent, i64 18
  %nlen16 = load i16, ptr %nlen_p, align 1
  %nlen = zext i16 %nlen16 to i64
  %dname = getelementptr i8, ptr %ent, i64 21
  %is_beam = call i1 @host_ends_with_beam(ptr %dname, i64 %nlen)
  %inc = zext i1 %is_beam to i64
  %cnt_next = add i64 %cnt, %inc
  br label %next_ent

next_ent:
  br label %loop

close_dir:
  %crc = call i32 @closedir(ptr %dp)
  ret i64 %cnt
}

; On-demand .beam loader searching registered -pa directories
define ptr @hal_find_and_load_beam(ptr %mod_name, i64 %mod_len, ptr %out_len) {
entry:
  %has_out = icmp ne ptr %out_len, null
  br i1 %has_out, label %init_out, label %chk_args

init_out:
  store i64 0, ptr %out_len, align 8
  br label %chk_args

chk_args:
  %bad_name = icmp eq ptr %mod_name, null
  %bad_len1 = icmp sle i64 %mod_len, 0
  %bad_len2 = icmp sgt i64 %mod_len, 512
  %b1 = or i1 %bad_name, %bad_len1
  %bad = or i1 %b1, %bad_len2
  br i1 %bad, label %not_found, label %chk_mod_nul

chk_mod_nul:
  %has_mnul = call i1 @host_has_nul(ptr %mod_name, i64 %mod_len)
  br i1 %has_mnul, label %not_found, label %start_search

start_search:
  %path_buf = alloca [1024 x i8], align 1
  %tmp_len = alloca i64, align 8
  %ndirs_raw = load i64, ptr @g_pa_dir_count, align 8
  %ndirs_gt = icmp sgt i64 %ndirs_raw, 32
  %ndirs = select i1 %ndirs_gt, i64 32, i64 %ndirs_raw
  br label %dir_loop

dir_loop:
  %di = phi i64 [ 0, %start_search ], [ %di_next, %dir_next ]
  %more = icmp slt i64 %di, %ndirs
  br i1 %more, label %try_dir, label %not_found

try_dir:
  %dirp = getelementptr [32 x ptr], ptr @g_pa_dirs, i64 0, i64 %di
  %dir = load ptr, ptr %dirp, align 8
  %dlen = call i64 @host_strlen(ptr %dir)
  ; dlen <= 500 and mod_len <= 512 guarantees dlen + 1 + mod_len + 5 + 1 <= 1019 < 1024 (no overflow)
  %fits = icmp ule i64 %dlen, 500
  br i1 %fits, label %build_and_open, label %dir_next

build_and_open:
  call void @host_memcpy(ptr %path_buf, ptr %dir, i64 %dlen)
  %p_slash = getelementptr i8, ptr %path_buf, i64 %dlen
  store i8 47, ptr %p_slash, align 1 ; '/'
  %off_mod = add i64 %dlen, 1
  %p_mod = getelementptr i8, ptr %path_buf, i64 %off_mod
  call void @host_memcpy(ptr %p_mod, ptr %mod_name, i64 %mod_len)
  %off_ext = add i64 %off_mod, %mod_len
  %pe0 = getelementptr i8, ptr %path_buf, i64 %off_ext
  %pe1 = getelementptr i8, ptr %pe0, i64 1
  %pe2 = getelementptr i8, ptr %pe0, i64 2
  %pe3 = getelementptr i8, ptr %pe0, i64 3
  %pe4 = getelementptr i8, ptr %pe0, i64 4
  %pe5 = getelementptr i8, ptr %pe0, i64 5
  store i8 46, ptr %pe0, align 1  ; '.'
  store i8 98, ptr %pe1, align 1  ; 'b'
  store i8 101, ptr %pe2, align 1 ; 'e'
  store i8 97, ptr %pe3, align 1  ; 'a'
  store i8 109, ptr %pe4, align 1 ; 'm'
  store i8 0, ptr %pe5, align 1   ; '\0'

  store i64 0, ptr %tmp_len, align 8
  %buf = call ptr @host_read_file(ptr %path_buf, ptr %tmp_len)
  %found = icmp ne ptr %buf, null
  br i1 %found, label %got_it, label %dir_next

got_it:
  %flen = load i64, ptr %tmp_len, align 8
  br i1 %has_out, label %store_len, label %ret_buf

store_len:
  store i64 %flen, ptr %out_len, align 8
  br label %ret_buf

ret_buf:
  ret ptr %buf

dir_next:
  %di_next = add i64 %di, 1
  br label %dir_loop

not_found:
  ret ptr null
}

; Scan directory for *.beam files and append full paths to %files[0..63]
define internal void @host_scan_pa_dir(ptr %dir, ptr %files, ptr %num_files_ptr) {
entry:
  %dp = call ptr @opendir(ptr %dir)
  %is_null = icmp eq ptr %dp, null
  br i1 %is_null, label %done, label %prep

prep:
  %dir_len = call i64 @host_strlen(ptr %dir)
  br label %loop

loop:
  %ent = call ptr @readdir(ptr %dp)
  %eof = icmp eq ptr %ent, null
  br i1 %eof, label %close_dir, label %check_ent

check_ent:
  ; macOS arm64 struct dirent: d_namlen at +18 (u16), d_name at +21
  %nlen_p = getelementptr i8, ptr %ent, i64 18
  %nlen16 = load i16, ptr %nlen_p, align 1
  %nlen = zext i16 %nlen16 to i64
  %dname = getelementptr i8, ptr %ent, i64 21
  %is_beam = call i1 @host_ends_with_beam(ptr %dname, i64 %nlen)
  br i1 %is_beam, label %add_entry, label %loop

add_entry:
  %nf = load i64, ptr %num_files_ptr, align 8
  %has_slot = icmp slt i64 %nf, 64
  br i1 %has_slot, label %alloc_path, label %loop

alloc_path:
  ; need dir_len + 1 ('/') + nlen + 1 ('\0') bytes in @g_pa_pool
  %need1 = add i64 %dir_len, %nlen
  %need = add i64 %need1, 2
  %poff = load i64, ptr @g_pa_pool_off, align 8
  %new_off = add i64 %poff, %need
  %fits = icmp ule i64 %new_off, 65536
  br i1 %fits, label %build_path, label %loop

build_path:
  store i64 %new_off, ptr @g_pa_pool_off, align 8
  %dst = getelementptr [65536 x i8], ptr @g_pa_pool, i64 0, i64 %poff
  call void @host_memcpy(ptr %dst, ptr %dir, i64 %dir_len)
  %slash_p = getelementptr i8, ptr %dst, i64 %dir_len
  store i8 47, ptr %slash_p, align 1 ; '/'
  %name_off = add i64 %dir_len, 1
  %name_dst = getelementptr i8, ptr %dst, i64 %name_off
  call void @host_memcpy(ptr %name_dst, ptr %dname, i64 %nlen)
  %nul_off = add i64 %name_off, %nlen
  %nul_p = getelementptr i8, ptr %dst, i64 %nul_off
  store i8 0, ptr %nul_p, align 1
  %fslot = getelementptr [64 x ptr], ptr %files, i64 0, i64 %nf
  store ptr %dst, ptr %fslot, align 8
  %nf2 = add i64 %nf, 1
  store i64 %nf2, ptr %num_files_ptr, align 8
  br label %loop

close_dir:
  %crc = call i32 @closedir(ptr %dp)
  br label %done

done:
  ret void
}
; ============================================================================

define i32 @main(i32 %argc, ptr %argv) {
entry:
  ; Local arrays for up to 64 .beam file paths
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

  ; Check --smp / -smp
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
  ; Always register dir in @g_pa_dirs for on-demand @hal_find_and_load_beam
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
  ; Only eagerly preload small -pa dirs (<= 32 .beam files); large OTP/Elixir dirs load lazily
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
  ; Ensure cpu_count initialized and numa_count <= cpu_count
  %cpus = call i64 @hal_cpu_count()
  %numas = load i64, ptr @g_numa_count, align 8
  %too_many_numa = icmp sgt i64 %numas, %cpus
  %clamped_numa = select i1 %too_many_numa, i64 %cpus, i64 %numas
  store i64 %clamped_numa, ptr @g_numa_count, align 8

  ; Apply --no-jit if requested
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
  %uw = call i64 @write(i32 2, ptr @.str_usage, i64 78)
  ret i32 1

load_files:
  ; Single file: load directly without XBMB wrapping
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
  %ew = call i64 @write(i32 2, ptr @.str_err_open, i64 28)
  ret i32 1

load_multi:
  ; Read all files and pack into XBMB bundle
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
  ; "XBMB" magic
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
