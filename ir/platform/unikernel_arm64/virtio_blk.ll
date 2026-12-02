; ============================================================================
; xbeam Bare-Metal ARM64 VirtIO-MMIO Block Driver (DeviceID = 2)
; Persistent Superblock + 32-file x 64 KB Disk Layout (512B sectors)
; Pure LLVM IR (LLVM 23 opaque pointers)
;   Sector 0:        Superblock ("XBLKFS01" = 0x313053464B4C4258)
;   Sectors 1..32:   File metadata (used:i64, name_len:i64, size:i64, name[256])
;   Sectors 64+s*128: 64 KB (128 sectors) data per file slot s=0..31
; ============================================================================

target triple = "aarch64-unknown-none-elf"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32"

declare ptr @hal_alloc_pages(i64, i64)
declare ptr @memcpy(ptr, ptr, i64)
declare ptr @memset(ptr, i32, i64)

@g_vblk_probed     = internal global i64 0, align 8
@g_vblk_ready      = internal global i64 0, align 8
@g_vblk_base       = internal global i64 0, align 8
@g_vblk_desc       = internal global ptr null, align 8
@g_vblk_avail      = internal global ptr null, align 8
@g_vblk_used       = internal global ptr null, align 8
@g_vblk_last_used  = internal global i16 0, align 2

; Request buffers (DMA-accessible identity-mapped RAM)
@g_vblk_hdr        = internal global [16 x i8] zeroinitializer, align 16
@g_vblk_sec        = internal global [512 x i8] zeroinitializer, align 16
@g_vblk_status     = internal global i8 0, align 8

define internal i32 @blk_mmio_r32(i64 %base, i64 %off) {
  %a = add i64 %base, %off
  %p = inttoptr i64 %a to ptr
  %v = load volatile i32, ptr %p, align 4
  ret i32 %v
}

define internal void @blk_mmio_w32(i64 %base, i64 %off, i32 %val) {
  %a = add i64 %base, %off
  %p = inttoptr i64 %a to ptr
  store volatile i32 %val, ptr %p, align 4
  ret void
}

define internal i1 @vblk_init() {
entry:
  %p = load i64, ptr @g_vblk_probed, align 8
  %was = icmp ne i64 %p, 0
  br i1 %was, label %ret_cached, label %scan

ret_cached:
  %r = load i64, ptr @g_vblk_ready, align 8
  %ok = icmp ne i64 %r, 0
  ret i1 %ok

scan:
  store i64 1, ptr @g_vblk_probed, align 8
  br label %loop

loop:
  %i = phi i64 [ 0, %scan ], [ %inext, %next ]
  %more = icmp slt i64 %i, 32
  br i1 %more, label %chk, label %not_found

chk:
  %off = shl i64 %i, 9
  %base = add i64 167772160, %off ; 0x0a000000 + i*0x200
  %magic = call i32 @blk_mmio_r32(i64 %base, i64 0)
  %is_v = icmp eq i32 %magic, 1953655158 ; "virt"
  br i1 %is_v, label %chk_id, label %next

chk_id:
  %devid = call i32 @blk_mmio_r32(i64 %base, i64 8)
  %is_blk = icmp eq i32 %devid, 2 ; VirtIO-Blk
  br i1 %is_blk, label %found, label %next

next:
  %inext = add i64 %i, 1
  br label %loop

not_found:
  ret i1 false

found:
  %ver = call i32 @blk_mmio_r32(i64 %base, i64 4)
  store i64 %base, ptr @g_vblk_base, align 8
  call void @blk_mmio_w32(i64 %base, i64 112, i32 0) ; Reset
  call void @blk_mmio_w32(i64 %base, i64 112, i32 1) ; ACKNOWLEDGE
  call void @blk_mmio_w32(i64 %base, i64 112, i32 3) ; DRIVER

  %is_v2 = icmp eq i32 %ver, 2
  br i1 %is_v2, label %fv2, label %fv1

fv2:
  call void @blk_mmio_w32(i64 %base, i64 36, i32 0)
  call void @blk_mmio_w32(i64 %base, i64 32, i32 0)
  call void @blk_mmio_w32(i64 %base, i64 36, i32 1)
  call void @blk_mmio_w32(i64 %base, i64 32, i32 1) ; VIRTIO_F_VERSION_1
  call void @blk_mmio_w32(i64 %base, i64 112, i32 11) ; FEATURES_OK
  br label %setup_q

fv1:
  call void @blk_mmio_w32(i64 %base, i64 32, i32 0)
  call void @blk_mmio_w32(i64 %base, i64 40, i32 4096)
  br label %setup_q

setup_q:
  call void @blk_mmio_w32(i64 %base, i64 48, i32 0)  ; QueueSel = 0
  call void @blk_mmio_w32(i64 %base, i64 56, i32 16) ; QueueNum = 16
  %mem = call ptr @hal_alloc_pages(i64 2, i64 0)
  %addr = ptrtoint ptr %mem to i64
  %avail_a = add i64 %addr, 256
  %used_a = add i64 %addr, 4096
  %avail_p = inttoptr i64 %avail_a to ptr
  %used_p = inttoptr i64 %used_a to ptr
  store ptr %mem, ptr @g_vblk_desc, align 8
  store ptr %avail_p, ptr @g_vblk_avail, align 8
  store ptr %used_p, ptr @g_vblk_used, align 8
  br i1 %is_v2, label %qv2, label %qv1

qv2:
  %dl = trunc i64 %addr to i32
  %dh64 = lshr i64 %addr, 32
  %dh = trunc i64 %dh64 to i32
  call void @blk_mmio_w32(i64 %base, i64 128, i32 %dl)
  call void @blk_mmio_w32(i64 %base, i64 132, i32 %dh)
  %al = trunc i64 %avail_a to i32
  %ah64 = lshr i64 %avail_a, 32
  %ah = trunc i64 %ah64 to i32
  call void @blk_mmio_w32(i64 %base, i64 144, i32 %al)
  call void @blk_mmio_w32(i64 %base, i64 148, i32 %ah)
  %ul = trunc i64 %used_a to i32
  %uh64 = lshr i64 %used_a, 32
  %uh = trunc i64 %uh64 to i32
  call void @blk_mmio_w32(i64 %base, i64 160, i32 %ul)
  call void @blk_mmio_w32(i64 %base, i64 164, i32 %uh)
  call void @blk_mmio_w32(i64 %base, i64 68, i32 1) ; QueueReady = 1
  call void @blk_mmio_w32(i64 %base, i64 112, i32 15) ; DRIVER_OK
  store i64 1, ptr @g_vblk_ready, align 8
  ret i1 true

qv1:
  call void @blk_mmio_w32(i64 %base, i64 60, i32 4096)
  %pfn64 = lshr i64 %addr, 12
  %pfn = trunc i64 %pfn64 to i32
  call void @blk_mmio_w32(i64 %base, i64 64, i32 %pfn)
  call void @blk_mmio_w32(i64 %base, i64 112, i32 7) ; DRIVER_OK
  store i64 1, ptr @g_vblk_ready, align 8
  ret i1 true
}

; Synchronous 512B sector I/O: %is_write=0 (IN/read), %is_write=1 (OUT/write)
define internal i1 @vblk_rw_sector(i64 %sector, i32 %is_write) {
entry:
  %rdy = load i64, ptr @g_vblk_ready, align 8
  %ok = icmp ne i64 %rdy, 0
  br i1 %ok, label %do_io, label %fail

do_io:
  ; Header: type (0=IN, 1=OUT), reserved=0, sector
  store i32 %is_write, ptr @g_vblk_hdr, align 4
  %h4 = getelementptr [16 x i8], ptr @g_vblk_hdr, i64 0, i64 4
  store i32 0, ptr %h4, align 4
  %h8 = getelementptr [16 x i8], ptr @g_vblk_hdr, i64 0, i64 8
  store i64 %sector, ptr %h8, align 8
  store volatile i8 -1, ptr @g_vblk_status, align 1

  %desc = load ptr, ptr @g_vblk_desc, align 8
  %hdr_a = ptrtoint ptr @g_vblk_hdr to i64
  %sec_a = ptrtoint ptr @g_vblk_sec to i64
  %st_a  = ptrtoint ptr @g_vblk_status to i64

  ; Desc 0: header (16B, NEXT=1 -> 1)
  store i64 %hdr_a, ptr %desc, align 8
  %d0l = getelementptr i8, ptr %desc, i64 8
  store i32 16, ptr %d0l, align 4
  %d0f = getelementptr i8, ptr %desc, i64 12
  store i16 1, ptr %d0f, align 2
  %d0n = getelementptr i8, ptr %desc, i64 14
  store i16 1, ptr %d0n, align 2

  ; Desc 1: 512B sector (NEXT=1 | WRITE=2 if read, NEXT=1 if write -> 2)
  %d1 = getelementptr i8, ptr %desc, i64 16
  store i64 %sec_a, ptr %d1, align 8
  %d1l = getelementptr i8, ptr %d1, i64 8
  store i32 512, ptr %d1l, align 4
  %is_rd = icmp eq i32 %is_write, 0
  %d1_flags = select i1 %is_rd, i16 3, i16 1
  %d1f = getelementptr i8, ptr %d1, i64 12
  store i16 %d1_flags, ptr %d1f, align 2
  %d1n = getelementptr i8, ptr %d1, i64 14
  store i16 2, ptr %d1n, align 2

  ; Desc 2: status byte (1B, WRITE=2)
  %d2 = getelementptr i8, ptr %desc, i64 32
  store i64 %st_a, ptr %d2, align 8
  %d2l = getelementptr i8, ptr %d2, i64 8
  store i32 1, ptr %d2l, align 4
  %d2f = getelementptr i8, ptr %d2, i64 12
  store i16 2, ptr %d2f, align 2
  %d2n = getelementptr i8, ptr %d2, i64 14
  store i16 0, ptr %d2n, align 2

  ; Post head descriptor 0 to avail ring
  %avail = load ptr, ptr @g_vblk_avail, align 8
  %aidx_p = getelementptr i8, ptr %avail, i64 2
  %aidx = load i16, ptr %aidx_p, align 2
  %aslot16 = and i16 %aidx, 15
  %aslot = zext i16 %aslot16 to i64
  %aoff = shl i64 %aslot, 1
  %aoff4 = add i64 4, %aoff
  %arp = getelementptr i8, ptr %avail, i64 %aoff4
  store i16 0, ptr %arp, align 2
  call void asm sideeffect "dsb sy", ""()
  %aidx2 = add i16 %aidx, 1
  store volatile i16 %aidx2, ptr %aidx_p, align 2
  call void asm sideeffect "dsb sy", ""()
  %base = load i64, ptr @g_vblk_base, align 8
  call void @blk_mmio_w32(i64 %base, i64 80, i32 0) ; QueueNotify(0)

  ; Poll used ring until completion
  %used = load ptr, ptr @g_vblk_used, align 8
  %uidx_p = getelementptr i8, ptr %used, i64 2
  %last = load i16, ptr @g_vblk_last_used, align 2
  br label %wait

wait:
  call void asm sideeffect "dsb sy", ""()
  %uidx = load volatile i16, ptr %uidx_p, align 2
  %done = icmp ne i16 %uidx, %last
  br i1 %done, label %complete, label %spin

spin:
  call void asm sideeffect "yield", ""()
  br label %wait

complete:
  %last2 = add i16 %last, 1
  store i16 %last2, ptr @g_vblk_last_used, align 2
  %st = load volatile i8, ptr @g_vblk_status, align 1
  %st_ok = icmp eq i8 %st, 0
  ret i1 %st_ok

fail:
  ret i1 false
}

; Load persisted files from VirtIO-Blk into ramfs arrays (caller holds ramfs lock).
define i1 @vblk_load_all(ptr %used_arr, ptr %nlen_arr, ptr %names_arr, ptr %size_arr, ptr %data_arr) {
entry:
  %ok = call i1 @vblk_init()
  br i1 %ok, label %read_sb, label %no_blk

no_blk:
  ret i1 false

read_sb:
  %sb_ok = call i1 @vblk_rw_sector(i64 0, i32 0)
  br i1 %sb_ok, label %chk_magic, label %ret_true

chk_magic:
  ; "XBLKFS01" = 0x313053464B4C4258 (3544425021536617048)
  %magic = load i64, ptr @g_vblk_sec, align 8
  %is_fmt = icmp eq i64 %magic, 3544425021536617048
  br i1 %is_fmt, label %load_slots, label %ret_true

load_slots:
  br label %slot_loop

slot_loop:
  %s = phi i64 [ 0, %load_slots ], [ %s_next, %slot_cont ]
  %more = icmp slt i64 %s, 32
  br i1 %more, label %read_meta, label %ret_true

read_meta:
  %m_sec = add i64 1, %s
  %mok = call i1 @vblk_rw_sector(i64 %m_sec, i32 0)
  br i1 %mok, label %chk_slot, label %slot_cont

chk_slot:
  %u = load i64, ptr @g_vblk_sec, align 8
  %nlen_p = getelementptr [512 x i8], ptr @g_vblk_sec, i64 0, i64 8
  %sz_p = getelementptr [512 x i8], ptr @g_vblk_sec, i64 0, i64 16
  %name_src = getelementptr [512 x i8], ptr @g_vblk_sec, i64 0, i64 24
  %nlen = load i64, ptr %nlen_p, align 8
  %fsize = load i64, ptr %sz_p, align 8
  %is_used = icmp eq i64 %u, 1
  %nl_ok = icmp sle i64 %nlen, 255
  %nl_pos = icmp sgt i64 %nlen, 0
  %sz_ok = icmp ule i64 %fsize, 65536
  %a1 = and i1 %is_used, %nl_ok
  %a2 = and i1 %nl_pos, %sz_ok
  %valid = and i1 %a1, %a2
  br i1 %valid, label %restore_slot, label %slot_cont

restore_slot:
  %buf = call ptr @hal_alloc_pages(i64 16, i64 0)
  %bok = icmp ne ptr %buf, null
  br i1 %bok, label %fill_meta, label %slot_cont

fill_meta:
  %up = getelementptr i64, ptr %used_arr, i64 %s
  %nlp = getelementptr i64, ptr %nlen_arr, i64 %s
  %szp = getelementptr i64, ptr %size_arr, i64 %s
  %dp = getelementptr ptr, ptr %data_arr, i64 %s
  store i64 1, ptr %up, align 8
  store i64 %nlen, ptr %nlp, align 8
  store i64 %fsize, ptr %szp, align 8
  store ptr %buf, ptr %dp, align 8
  %noff = shl i64 %s, 8 ; s * 256
  %name_dst = getelementptr i8, ptr %names_arr, i64 %noff
  %mc0 = call ptr @memcpy(ptr %name_dst, ptr %name_src, i64 %nlen)

  ; Read ceil(fsize / 512) sectors from sector 64 + s*128
  %nsecs_p = add i64 %fsize, 511
  %nsecs = lshr i64 %nsecs_p, 9
  %base_sec1 = shl i64 %s, 7 ; s * 128
  %base_sec = add i64 64, %base_sec1
  br label %data_loop

data_loop:
  %k = phi i64 [ 0, %fill_meta ], [ %k_next, %data_step ]
  %dmore = icmp slt i64 %k, %nsecs
  br i1 %dmore, label %data_step, label %slot_cont

data_step:
  %sec_id = add i64 %base_sec, %k
  %dok = call i1 @vblk_rw_sector(i64 %sec_id, i32 0)
  %doff = shl i64 %k, 9 ; k * 512
  %ddst = getelementptr i8, ptr %buf, i64 %doff
  %mc1 = call ptr @memcpy(ptr %ddst, ptr @g_vblk_sec, i64 512)
  %k_next = add i64 %k, 1
  br label %data_loop

slot_cont:
  %s_next = add i64 %s, 1
  br label %slot_loop

ret_true:
  ret i1 true
}

; Flush a single file slot (metadata + data sectors) + superblock to VirtIO-Blk.
define void @vblk_flush_slot(i64 %slot, i64 %used, i64 %nlen, ptr %name, i64 %fsize, ptr %data) {
entry:
  %rdy = load i64, ptr @g_vblk_ready, align 8
  %ok = icmp ne i64 %rdy, 0
  br i1 %ok, label %do_flush, label %done

do_flush:
  ; Write superblock sector 0 ("XBLKFS01")
  %z0 = call ptr @memset(ptr @g_vblk_sec, i32 0, i64 512)
  store i64 3544425021536617048, ptr @g_vblk_sec, align 8
  %s0 = call i1 @vblk_rw_sector(i64 0, i32 1)

  ; Write metadata sector (1 + slot)
  %z1 = call ptr @memset(ptr @g_vblk_sec, i32 0, i64 512)
  store i64 %used, ptr @g_vblk_sec, align 8
  %nlp = getelementptr [512 x i8], ptr @g_vblk_sec, i64 0, i64 8
  %szp = getelementptr [512 x i8], ptr @g_vblk_sec, i64 0, i64 16
  %ndst = getelementptr [512 x i8], ptr @g_vblk_sec, i64 0, i64 24
  store i64 %nlen, ptr %nlp, align 8
  store i64 %fsize, ptr %szp, align 8
  %has_n = icmp sgt i64 %nlen, 0
  %has_np = icmp ne ptr %name, null
  %cp_n = and i1 %has_n, %has_np
  br i1 %cp_n, label %copy_name, label %write_meta

copy_name:
  %mcn = call ptr @memcpy(ptr %ndst, ptr %name, i64 %nlen)
  br label %write_meta

write_meta:
  %m_sec = add i64 1, %slot
  %sm = call i1 @vblk_rw_sector(i64 %m_sec, i32 1)

  ; If used == 1 and data != null and fsize > 0, flush data sectors
  %u1 = icmp eq i64 %used, 1
  %has_d = icmp ne ptr %data, null
  %has_sz = icmp sgt i64 %fsize, 0
  %c1 = and i1 %u1, %has_d
  %do_data = and i1 %c1, %has_sz
  br i1 %do_data, label %flush_data, label %done

flush_data:
  %nsecs_p = add i64 %fsize, 511
  %nsecs = lshr i64 %nsecs_p, 9
  %base_sec1 = shl i64 %slot, 7
  %base_sec = add i64 64, %base_sec1
  br label %dloop

dloop:
  %k = phi i64 [ 0, %flush_data ], [ %k_next, %dstep ]
  %more = icmp slt i64 %k, %nsecs
  br i1 %more, label %dstep, label %done

dstep:
  %doff = shl i64 %k, 9
  %dsrc = getelementptr i8, ptr %data, i64 %doff
  %mcd = call ptr @memcpy(ptr @g_vblk_sec, ptr %dsrc, i64 512)
  %sec_id = add i64 %base_sec, %k
  %sd = call i1 @vblk_rw_sector(i64 %sec_id, i32 1)
  %k_next = add i64 %k, 1
  br label %dloop

done:
  ret void
}
