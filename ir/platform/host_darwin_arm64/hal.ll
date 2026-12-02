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
declare i32  @open(ptr, i32, ...)
declare i32  @close(i32)
declare i64  @lseek(i32, i64, i32)
declare i64  @sysconf(i32)
declare i64  @clock_gettime_nsec_np(i32)
declare void @exit(i32) noreturn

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

; ============================================================================
; 1. Memory & JIT Allocation
; ============================================================================

define ptr @hal_alloc_pages(i64 %num_pages, i64 %numa_node) {
entry:
  %valid = icmp sgt i64 %num_pages, 0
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
  %skip = or i1 %is_null, %bad_n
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
  %valid = icmp sgt i64 %num_pages, 0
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
  call void @sys_icache_invalidate(ptr %addr, i64 %len)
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
  %cached = load i64, ptr @g_cpu_count, align 8
  %has = icmp sgt i64 %cached, 0
  br i1 %has, label %ret_cached, label %detect

detect:
  ; _SC_NPROCESSORS_ONLN = 58 on macOS
  %n = call i64 @sysconf(i32 58)
  %lt1 = icmp slt i64 %n, 1
  %c1 = select i1 %lt1, i64 1, i64 %n
  %gt64 = icmp sgt i64 %c1, 64
  %clamped = select i1 %gt64, i64 64, i64 %c1
  store i64 %clamped, ptr @g_cpu_count, align 8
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
  store ptr %buf, ptr %out_buf_ptr, align 8
  store i64 %len, ptr %out_len_ptr, align 8
  %ok = icmp ne ptr %buf, null
  %rc = select i1 %ok, i64 0, i64 -1
  ret i64 %rc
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
  ; SEEK_END = 2, SEEK_SET = 0
  %sz = call i64 @lseek(i32 %fd, i64 0, i32 2)
  %bad_sz = icmp sle i64 %sz, 0
  br i1 %bad_sz, label %close_fail, label %seek0

seek0:
  %z0 = call i64 @lseek(i32 %fd, i64 0, i32 0)
  %pages_pre = add i64 %sz, 4095
  %pages = lshr i64 %pages_pre, 12
  %buf = call ptr @hal_alloc_pages(i64 %pages, i64 0)
  %is_null = icmp eq ptr %buf, null
  br i1 %is_null, label %close_fail, label %read_loop

read_loop:
  %off = phi i64 [ 0, %seek0 ], [ %off2, %read_more ]
  %rem = sub i64 %sz, %off
  %dst = getelementptr i8, ptr %buf, i64 %off
  %n = call i64 @read(i32 %fd, ptr %dst, i64 %rem)
  %eof = icmp sle i64 %n, 0
  br i1 %eof, label %read_done, label %read_more

read_more:
  %off2 = add i64 %off, %n
  %more = icmp slt i64 %off2, %sz
  br i1 %more, label %read_loop, label %read_done

read_done:
  %final_len = phi i64 [ %off, %read_loop ], [ %off2, %read_more ]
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

; ============================================================================
; 6. Host CLI Entry Point (@main)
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
  br i1 %is_pa, label %arg_next_2, label %handle_file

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
  br i1 %no_files, label %print_usage, label %load_files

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
