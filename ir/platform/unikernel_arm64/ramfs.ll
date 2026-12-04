; ============================================================================
; xbeam Bare-Metal Unikernel RAM-Disk Filesystem (@hal_file_*) — ARM64
; Pure LLVM IR (LLVM 23 opaque pointers)
; Up to 32 files, 64 KB each (allocated lazily via @hal_alloc_pages), thread-safe
; ============================================================================

target triple = "aarch64-unknown-none-elf"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32"

declare ptr @hal_alloc_pages(i64, i64)
declare ptr @memcpy(ptr, ptr, i64)
declare ptr @memset(ptr, i32, i64)
declare i1  @vblk_load_all(ptr, ptr, ptr, ptr, ptr)
declare void @vblk_flush_slot(i64, i64, i64, ptr, i64, ptr)

; 32 file slots, 256-byte path max, 64 KB (16 pages) data buffer per file
@g_ramfs_lock      = internal global i64 0, align 8
@g_ramfs_blk_init  = internal global i64 0, align 8
@g_ramfs_used      = internal global [32 x i64] zeroinitializer, align 8
@g_ramfs_name_len  = internal global [32 x i64] zeroinitializer, align 8
@g_ramfs_names     = internal global [32 x [256 x i8]] zeroinitializer, align 8
@g_ramfs_data      = internal global [32 x ptr] zeroinitializer, align 8
@g_ramfs_size      = internal global [32 x i64] zeroinitializer, align 8

; 32 open file descriptors (fd = 0..31): maps fd -> file_slot (0..31) or -1 if closed
@g_fd_slot         = internal global [32 x i64] [
  i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1,
  i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1,
  i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1,
  i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1, i64 -1
], align 8
@g_fd_flags        = internal global [32 x i32] zeroinitializer, align 4

define internal void @ramfs_lock() {
entry:
  br label %try

try:
  %r = cmpxchg ptr @g_ramfs_lock, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %r, 1
  br i1 %ok, label %done, label %spin

spin:
  call void asm sideeffect "yield", ""()
  br label %try

done:
  ret void
}

define internal void @ramfs_unlock() {
entry:
  store atomic i64 0, ptr @g_ramfs_lock release, align 8
  ret void
}

define internal void @ramfs_ensure_blk_locked() {
entry:
  %done = load i64, ptr @g_ramfs_blk_init, align 8
  %is_done = icmp ne i64 %done, 0
  br i1 %is_done, label %ret_bb, label %do_load

do_load:
  store i64 1, ptr @g_ramfs_blk_init, align 8
  %r = call i1 @vblk_load_all(ptr @g_ramfs_used, ptr @g_ramfs_name_len, ptr @g_ramfs_names, ptr @g_ramfs_size, ptr @g_ramfs_data)
  br label %ret_bb

ret_bb:
  ret void
}

define internal void @ramfs_flush_slot_locked(i64 %slot) {
entry:
  %up = getelementptr [32 x i64], ptr @g_ramfs_used, i64 0, i64 %slot
  %lp = getelementptr [32 x i64], ptr @g_ramfs_name_len, i64 0, i64 %slot
  %np = getelementptr [32 x [256 x i8]], ptr @g_ramfs_names, i64 0, i64 %slot, i64 0
  %sp = getelementptr [32 x i64], ptr @g_ramfs_size, i64 0, i64 %slot
  %dp = getelementptr [32 x ptr], ptr @g_ramfs_data, i64 0, i64 %slot
  %u = load i64, ptr %up, align 8
  %nl = load i64, ptr %lp, align 8
  %sz = load i64, ptr %sp, align 8
  %data = load ptr, ptr %dp, align 8
  call void @vblk_flush_slot(i64 %slot, i64 %u, i64 %nl, ptr %np, i64 %sz, ptr %data)
  ret void
}

define internal i1 @ramfs_bytes_eq(ptr %a, ptr %b, i64 %len) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %more = icmp slt i64 %i, %len
  br i1 %more, label %body, label %eq

body:
  %pa = getelementptr i8, ptr %a, i64 %i
  %pb = getelementptr i8, ptr %b, i64 %i
  %ca = load i8, ptr %pa, align 1
  %cb = load i8, ptr %pb, align 1
  %same = icmp eq i8 %ca, %cb
  br i1 %same, label %cont, label %neq

cont:
  %next = add i64 %i, 1
  br label %loop

eq:
  ret i1 true

neq:
  ret i1 false
}

define internal i1 @ramfs_has_nul(ptr %p, i64 %len) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %more = icmp slt i64 %i, %len
  br i1 %more, label %body, label %no

body:
  %bp = getelementptr i8, ptr %p, i64 %i
  %b = load i8, ptr %bp, align 1
  %z = icmp eq i8 %b, 0
  br i1 %z, label %yes, label %cont

cont:
  %next = add i64 %i, 1
  br label %loop

yes:
  ret i1 true

no:
  ret i1 false
}

; Caller must hold @g_ramfs_lock. Returns slot 0..31 or -1.
define internal i64 @ramfs_find_locked(ptr %path, i64 %len) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %more = icmp slt i64 %i, 32
  br i1 %more, label %body, label %not_found

body:
  %up = getelementptr [32 x i64], ptr @g_ramfs_used, i64 0, i64 %i
  %u = load i64, ptr %up, align 8
  %is_used = icmp ne i64 %u, 0
  br i1 %is_used, label %chk_len, label %cont

chk_len:
  %lp = getelementptr [32 x i64], ptr @g_ramfs_name_len, i64 0, i64 %i
  %sl = load i64, ptr %lp, align 8
  %leq = icmp eq i64 %sl, %len
  br i1 %leq, label %chk_name, label %cont

chk_name:
  %np = getelementptr [32 x [256 x i8]], ptr @g_ramfs_names, i64 0, i64 %i, i64 0
  %eq = call i1 @ramfs_bytes_eq(ptr %np, ptr %path, i64 %len)
  br i1 %eq, label %found, label %cont

found:
  ret i64 %i

cont:
  %next = add i64 %i, 1
  br label %loop

not_found:
  ret i64 -1
}

; Caller must hold @g_ramfs_lock. Allocates a free file slot or returns -1.
define internal i64 @ramfs_alloc_slot_locked(ptr %path, i64 %len) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %more = icmp slt i64 %i, 32
  br i1 %more, label %body, label %full

body:
  %up = getelementptr [32 x i64], ptr @g_ramfs_used, i64 0, i64 %i
  %u = load i64, ptr %up, align 8
  %is_free = icmp eq i64 %u, 0
  br i1 %is_free, label %take, label %cont

take:
  ; Allocate 64 KB (16 pages) backing buffer if not already allocated
  %dp = getelementptr [32 x ptr], ptr @g_ramfs_data, i64 0, i64 %i
  %buf = load ptr, ptr %dp, align 8
  %has_buf = icmp ne ptr %buf, null
  br i1 %has_buf, label %init_slot, label %alloc_buf

alloc_buf:
  %nbuf = call ptr @hal_alloc_pages(i64 16, i64 0)
  %ok = icmp ne ptr %nbuf, null
  br i1 %ok, label %store_buf, label %full

store_buf:
  store ptr %nbuf, ptr %dp, align 8
  br label %init_slot

init_slot:
  store i64 1, ptr %up, align 8
  %lp = getelementptr [32 x i64], ptr @g_ramfs_name_len, i64 0, i64 %i
  store i64 %len, ptr %lp, align 8
  %np = getelementptr [32 x [256 x i8]], ptr @g_ramfs_names, i64 0, i64 %i, i64 0
  %mc = call ptr @memcpy(ptr %np, ptr %path, i64 %len)
  %sp = getelementptr [32 x i64], ptr @g_ramfs_size, i64 0, i64 %i
  store i64 0, ptr %sp, align 8
  ret i64 %i

cont:
  %next = add i64 %i, 1
  br label %loop

full:
  ret i64 -1
}

; flags: bit0=read, bit1=write, bit2=create, bit3=trunc, bit4=append
define i32 @hal_file_open(ptr %path, i64 %path_len, i32 %flags) {
entry:
  %bad_p = icmp eq ptr %path, null
  %bad_l1 = icmp sle i64 %path_len, 0
  %bad_l2 = icmp sgt i64 %path_len, 255
  %b1 = or i1 %bad_p, %bad_l1
  %bad = or i1 %b1, %bad_l2
  br i1 %bad, label %fail, label %chk_nul

chk_nul:
  %hn = call i1 @ramfs_has_nul(ptr %path, i64 %path_len)
  br i1 %hn, label %fail, label %locked

locked:
  call void @ramfs_lock()
  call void @ramfs_ensure_blk_locked()
  %slot0 = call i64 @ramfs_find_locked(ptr %path, i64 %path_len)
  %found = icmp sge i64 %slot0, 0
  br i1 %found, label %chk_trunc, label %try_create

try_create:
  %want_c = and i32 %flags, 4
  %do_c = icmp ne i32 %want_c, 0
  br i1 %do_c, label %do_create, label %unlock_fail

do_create:
  %slot1 = call i64 @ramfs_alloc_slot_locked(ptr %path, i64 %path_len)
  %ok_c = icmp sge i64 %slot1, 0
  br i1 %ok_c, label %alloc_fd, label %unlock_fail

chk_trunc:
  %want_t = and i32 %flags, 8
  %do_t = icmp ne i32 %want_t, 0
  br i1 %do_t, label %do_trunc, label %alloc_fd

do_trunc:
  %sp = getelementptr [32 x i64], ptr @g_ramfs_size, i64 0, i64 %slot0
  store i64 0, ptr %sp, align 8
  call void @ramfs_flush_slot_locked(i64 %slot0)
  br label %alloc_fd

alloc_fd:
  %slot = phi i64 [ %slot1, %do_create ], [ %slot0, %chk_trunc ], [ %slot0, %do_trunc ]
  br label %fd_loop

fd_loop:
  %fi = phi i64 [ 0, %alloc_fd ], [ %fi_next, %fd_cont ]
  %fmore = icmp slt i64 %fi, 32
  br i1 %fmore, label %fd_body, label %unlock_fail

fd_body:
  %fp = getelementptr [32 x i64], ptr @g_fd_slot, i64 0, i64 %fi
  %fv = load i64, ptr %fp, align 8
  %is_free_fd = icmp slt i64 %fv, 0
  br i1 %is_free_fd, label %take_fd, label %fd_cont

take_fd:
  store i64 %slot, ptr %fp, align 8
  %ffp = getelementptr [32 x i32], ptr @g_fd_flags, i64 0, i64 %fi
  store i32 %flags, ptr %ffp, align 4
  call void @ramfs_unlock()
  %fd32 = trunc i64 %fi to i32
  ret i32 %fd32

fd_cont:
  %fi_next = add i64 %fi, 1
  br label %fd_loop

unlock_fail:
  call void @ramfs_unlock()
  br label %fail

fail:
  ret i32 -1
}

define void @hal_file_close(i32 %fd) {
entry:
  %b1 = icmp slt i32 %fd, 0
  %b2 = icmp sge i32 %fd, 32
  %bad = or i1 %b1, %b2
  br i1 %bad, label %done, label %do_close

do_close:
  %fi = zext i32 %fd to i64
  call void @ramfs_lock()
  %fp = getelementptr [32 x i64], ptr @g_fd_slot, i64 0, i64 %fi
  store i64 -1, ptr %fp, align 8
  call void @ramfs_unlock()
  br label %done

done:
  ret void
}

define i64 @hal_file_pread(i32 %fd, ptr %buf, i64 %len, i64 %offset) {
entry:
  %b1 = icmp slt i32 %fd, 0
  %b2 = icmp sge i32 %fd, 32
  %b3 = icmp eq ptr %buf, null
  %b4 = icmp slt i64 %len, 0
  %b5 = icmp slt i64 %offset, 0
  %ba = or i1 %b1, %b2
  %bb = or i1 %b3, %b4
  %bc = or i1 %ba, %bb
  %bad = or i1 %bc, %b5
  br i1 %bad, label %fail, label %chk_zero

chk_zero:
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ret0, label %do_read

ret0:
  ret i64 0

do_read:
  %fi = zext i32 %fd to i64
  call void @ramfs_lock()
  %fp = getelementptr [32 x i64], ptr @g_fd_slot, i64 0, i64 %fi
  %slot = load i64, ptr %fp, align 8
  %valid_s = icmp sge i64 %slot, 0
  br i1 %valid_s, label %read_body, label %unlock_fail

read_body:
  %sp = getelementptr [32 x i64], ptr @g_ramfs_size, i64 0, i64 %slot
  %fsize = load i64, ptr %sp, align 8
  %eof = icmp sge i64 %offset, %fsize
  br i1 %eof, label %unlock_ret0, label %copy_data

copy_data:
  %avail = sub i64 %fsize, %offset
  %gt = icmp sgt i64 %len, %avail
  %n = select i1 %gt, i64 %avail, i64 %len
  %dp = getelementptr [32 x ptr], ptr @g_ramfs_data, i64 0, i64 %slot
  %data = load ptr, ptr %dp, align 8
  %src = getelementptr i8, ptr %data, i64 %offset
  %mc = call ptr @memcpy(ptr %buf, ptr %src, i64 %n)
  call void @ramfs_unlock()
  ret i64 %n

unlock_ret0:
  call void @ramfs_unlock()
  ret i64 0

unlock_fail:
  call void @ramfs_unlock()
  br label %fail

fail:
  ret i64 -1
}

define i64 @hal_file_pwrite(i32 %fd, ptr %buf, i64 %len, i64 %offset) {
entry:
  %b1 = icmp slt i32 %fd, 0
  %b2 = icmp sge i32 %fd, 32
  %b4 = icmp slt i64 %len, 0
  %b5 = icmp slt i64 %offset, 0
  %ba = or i1 %b1, %b2
  %bb = or i1 %b4, %b5
  %bad = or i1 %ba, %bb
  br i1 %bad, label %fail, label %chk_zero

chk_zero:
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ret0, label %chk_buf

chk_buf:
  %is_null = icmp eq ptr %buf, null
  br i1 %is_null, label %fail, label %chk_cap

chk_cap:
  %end_off = add i64 %offset, %len
  %wrap = icmp slt i64 %end_off, %offset
  %too_big = icmp sgt i64 %end_off, 65536
  %oob = or i1 %wrap, %too_big
  br i1 %oob, label %fail, label %do_write

ret0:
  ret i64 0

do_write:
  %fi = zext i32 %fd to i64
  call void @ramfs_lock()
  %fp = getelementptr [32 x i64], ptr @g_fd_slot, i64 0, i64 %fi
  %slot = load i64, ptr %fp, align 8
  %valid_s = icmp sge i64 %slot, 0
  br i1 %valid_s, label %write_body, label %unlock_fail

write_body:
  %dp = getelementptr [32 x ptr], ptr @g_ramfs_data, i64 0, i64 %slot
  %data = load ptr, ptr %dp, align 8
  %dst = getelementptr i8, ptr %data, i64 %offset
  %mc = call ptr @memcpy(ptr %dst, ptr %buf, i64 %len)
  %sp = getelementptr [32 x i64], ptr @g_ramfs_size, i64 0, i64 %slot
  %old_sz = load i64, ptr %sp, align 8
  %grew = icmp sgt i64 %end_off, %old_sz
  %new_sz = select i1 %grew, i64 %end_off, i64 %old_sz
  store i64 %new_sz, ptr %sp, align 8
  call void @ramfs_flush_slot_locked(i64 %slot)
  call void @ramfs_unlock()
  ret i64 %len

unlock_fail:
  call void @ramfs_unlock()
  br label %fail

fail:
  ret i64 -1
}

define i64 @hal_file_size(i32 %fd) {
entry:
  %b1 = icmp slt i32 %fd, 0
  %b2 = icmp sge i32 %fd, 32
  %bad = or i1 %b1, %b2
  br i1 %bad, label %fail, label %do_sz

do_sz:
  %fi = zext i32 %fd to i64
  call void @ramfs_lock()
  %fp = getelementptr [32 x i64], ptr @g_fd_slot, i64 0, i64 %fi
  %slot = load i64, ptr %fp, align 8
  %valid_s = icmp sge i64 %slot, 0
  br i1 %valid_s, label %ret_sz, label %unlock_fail

ret_sz:
  %sp = getelementptr [32 x i64], ptr @g_ramfs_size, i64 0, i64 %slot
  %sz = load i64, ptr %sp, align 8
  call void @ramfs_unlock()
  ret i64 %sz

unlock_fail:
  call void @ramfs_unlock()
  br label %fail

fail:
  ret i64 -1
}

define i32 @hal_file_sync(i32 %fd) {
entry:
  %b1 = icmp slt i32 %fd, 0
  %b2 = icmp sge i32 %fd, 32
  %bad = or i1 %b1, %b2
  br i1 %bad, label %fail, label %ok

ok:
  ret i32 0

fail:
  ret i32 -1
}

define i32 @hal_file_delete(ptr %path, i64 %path_len) {
entry:
  %bad_p = icmp eq ptr %path, null
  %bad_l1 = icmp sle i64 %path_len, 0
  %bad_l2 = icmp sgt i64 %path_len, 255
  %b1 = or i1 %bad_p, %bad_l1
  %bad = or i1 %b1, %bad_l2
  br i1 %bad, label %fail, label %chk_nul

chk_nul:
  %hn = call i1 @ramfs_has_nul(ptr %path, i64 %path_len)
  br i1 %hn, label %fail, label %locked

locked:
  call void @ramfs_lock()
  call void @ramfs_ensure_blk_locked()
  %slot = call i64 @ramfs_find_locked(ptr %path, i64 %path_len)
  %found = icmp sge i64 %slot, 0
  br i1 %found, label %do_del, label %unlock_fail

do_del:
  %up = getelementptr [32 x i64], ptr @g_ramfs_used, i64 0, i64 %slot
  store i64 0, ptr %up, align 8
  %sp = getelementptr [32 x i64], ptr @g_ramfs_size, i64 0, i64 %slot
  store i64 0, ptr %sp, align 8
  call void @ramfs_flush_slot_locked(i64 %slot)
  call void @ramfs_unlock()
  ret i32 0

unlock_fail:
  call void @ramfs_unlock()
  br label %fail

fail:
  ret i32 -1
}

define i64 @hal_list_dir(ptr %path, i64 %plen, ptr %out_buf, i64 %out_cap) {
entry:
  %bad_o = icmp eq ptr %out_buf, null
  %bad_c = icmp slt i64 %out_cap, 0
  %bad = or i1 %bad_o, %bad_c
  br i1 %bad, label %fail, label %locked

locked:
  call void @ramfs_lock()
  call void @ramfs_ensure_blk_locked()
  br label %loop

loop:
  %i = phi i64 [ 0, %locked ], [ %inext, %next_slot ]
  %pos = phi i64 [ 0, %locked ], [ %pos_next, %next_slot ]
  %more = icmp slt i64 %i, 32
  br i1 %more, label %chk_slot, label %done

chk_slot:
  %up = getelementptr [32 x i64], ptr @g_ramfs_used, i64 0, i64 %i
  %used = load i64, ptr %up, align 8
  %is_used = icmp ne i64 %used, 0
  br i1 %is_used, label %emit, label %skip

emit:
  %nlp = getelementptr [32 x i64], ptr @g_ramfs_name_len, i64 0, i64 %i
  %nlen = load i64, ptr %nlp, align 8
  %np = getelementptr [32 x [256 x i8]], ptr @g_ramfs_names, i64 0, i64 %i, i64 0
  %has_prev = icmp sgt i64 %pos, 0
  %sep = zext i1 %has_prev to i64
  %need0 = add i64 %nlen, %sep
  %new_end = add i64 %pos, %need0
  %fits = icmp sle i64 %new_end, %out_cap
  br i1 %fits, label %emit_sep, label %done

emit_sep:
  br i1 %has_prev, label %write_nl, label %write_name

write_nl:
  %nl_p = getelementptr i8, ptr %out_buf, i64 %pos
  store i8 10, ptr %nl_p, align 1
  %pos_nl = add i64 %pos, 1
  br label %write_name

write_name:
  %dst_off = phi i64 [ %pos, %emit_sep ], [ %pos_nl, %write_nl ]
  %dst_p = getelementptr i8, ptr %out_buf, i64 %dst_off
  %mc = call ptr @memcpy(ptr %dst_p, ptr %np, i64 %nlen)
  %pos_w = add i64 %dst_off, %nlen
  br label %next_slot

skip:
  br label %next_slot

next_slot:
  %pos_next = phi i64 [ %pos, %skip ], [ %pos_w, %write_name ]
  %inext = add i64 %i, 1
  br label %loop

done:
  %ret_pos = phi i64 [ %pos, %loop ], [ %pos, %emit ]
  call void @ramfs_unlock()
  ret i64 %ret_pos

fail:
  ret i64 -1
}

define i32 @hal_file_stat(ptr %path, i64 %plen, ptr %out_size, ptr %out_is_dir) {
entry:
  %bad_p = icmp eq ptr %path, null
  %bad_l1 = icmp sle i64 %plen, 0
  %bad_l2 = icmp sgt i64 %plen, 255
  %b1 = or i1 %bad_p, %bad_l1
  %bad = or i1 %b1, %bad_l2
  br i1 %bad, label %fail, label %chk_root

chk_root:
  %is1 = icmp eq i64 %plen, 1
  br i1 %is1, label %chk_root_ch, label %chk_nul

chk_root_ch:
  %c0 = load i8, ptr %path, align 1
  %is_sl = icmp eq i8 %c0, 47 ; '/'
  %is_dt = icmp eq i8 %c0, 46 ; '.'
  %is_dir_root = or i1 %is_sl, %is_dt
  br i1 %is_dir_root, label %ret_dir, label %chk_nul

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

chk_nul:
  %hn = call i1 @ramfs_has_nul(ptr %path, i64 %plen)
  br i1 %hn, label %fail, label %locked

locked:
  call void @ramfs_lock()
  call void @ramfs_ensure_blk_locked()
  %slot = call i64 @ramfs_find_locked(ptr %path, i64 %plen)
  %found = icmp sge i64 %slot, 0
  br i1 %found, label %got_file, label %unlock_fail

got_file:
  %sp = getelementptr [32 x i64], ptr @g_ramfs_size, i64 0, i64 %slot
  %sz = load i64, ptr %sp, align 8
  call void @ramfs_unlock()
  %has_sz_f = icmp ne ptr %out_size, null
  br i1 %has_sz_f, label %st_sz_f, label %chk_id_f

st_sz_f:
  store i64 %sz, ptr %out_size, align 8
  br label %chk_id_f

chk_id_f:
  %has_id_f = icmp ne ptr %out_is_dir, null
  br i1 %has_id_f, label %st_id_f, label %ok_ret

st_id_f:
  store i32 0, ptr %out_is_dir, align 4
  br label %ok_ret

ok_ret:
  ret i32 0

unlock_fail:
  call void @ramfs_unlock()
  br label %fail

fail:
  ret i32 -1
}
