; ============================================================================
; xbeam Bare-Metal x86_64 VirtIO-PCI Block Driver (0x1AF4:0x1001/0x1042)
; Persistent Superblock + 32-file x 64 KB Disk Layout (512B sectors)
; Pure LLVM IR (LLVM 23 opaque pointers)
; ============================================================================

target triple = "x86_64-unknown-none-elf"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"

declare ptr @hal_alloc_pages(i64, i64)
declare ptr @memcpy(ptr, ptr, i64)
declare ptr @memset(ptr, i32, i64)

@g_vblk_probed     = internal global i64 0, align 8
@g_vblk_ready      = internal global i64 0, align 8
@g_vblk_iobase     = internal global i16 0, align 2
@g_vblk_qsize      = internal global i16 16, align 2
@g_vblk_desc       = internal global ptr null, align 8
@g_vblk_avail      = internal global ptr null, align 8
@g_vblk_used       = internal global ptr null, align 8
@g_vblk_last_used  = internal global i16 0, align 2

@g_vblk_hdr        = internal global [16 x i8] zeroinitializer, align 16
@g_vblk_sec        = internal global [512 x i8] zeroinitializer, align 16
@g_vblk_status     = internal global i8 0, align 8

define internal void @b_outb(i16 %port, i8 %val) {
  call void asm sideeffect "outb $0, $1", "{al},{dx}"(i8 %val, i16 %port)
  ret void
}

define internal void @b_outw(i16 %port, i16 %val) {
  call void asm sideeffect "outw $0, $1", "{ax},{dx}"(i16 %val, i16 %port)
  ret void
}

define internal i16 @b_inw(i16 %port) {
  %v = call i16 asm sideeffect "inw $1, $0", "={ax},{dx}"(i16 %port)
  ret i16 %v
}

define internal void @b_outl(i16 %port, i32 %val) {
  call void asm sideeffect "outl $0, $1", "{eax},{dx}"(i32 %val, i16 %port)
  ret void
}

define internal i32 @b_inl(i16 %port) {
  %v = call i32 asm sideeffect "inl $1, $0", "={eax},{dx}"(i16 %port)
  ret i32 %v
}

define internal i32 @bpci_r32(i32 %dev, i32 %reg) {
  %dsh = shl i32 %dev, 11
  %rm = and i32 %reg, 252
  %a1 = or i32 -2147483648, %dsh
  %a = or i32 %a1, %rm
  call void @b_outl(i16 3320, i32 %a)
  %v = call i32 @b_inl(i16 3324)
  ret i32 %v
}

define internal void @bpci_w32(i32 %dev, i32 %reg, i32 %val) {
  %dsh = shl i32 %dev, 11
  %rm = and i32 %reg, 252
  %a1 = or i32 -2147483648, %dsh
  %a = or i32 %a1, %rm
  call void @b_outl(i16 3320, i32 %a)
  call void @b_outl(i16 3324, i32 %val)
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
  %dev = phi i32 [ 0, %scan ], [ %dev_next, %next ]
  %more = icmp slt i32 %dev, 32
  br i1 %more, label %chk, label %not_found

chk:
  %vd = call i32 @bpci_r32(i32 %dev, i32 0)
  %vendor = and i32 %vd, 65535
  %devid = lshr i32 %vd, 16
  %is_v = icmp eq i32 %vendor, 6900 ; 0x1AF4
  %is_b1 = icmp eq i32 %devid, 4097 ; 0x1001 legacy/transitional blk
  %is_b2 = icmp eq i32 %devid, 4162 ; 0x1042 modern blk
  %is_b = or i1 %is_b1, %is_b2
  %m = and i1 %is_v, %is_b
  br i1 %m, label %chk_bar0, label %next

chk_bar0:
  %bar0 = call i32 @bpci_r32(i32 %dev, i32 16)
  %is_io = and i32 %bar0, 1
  %has_io = icmp ne i32 %is_io, 0
  br i1 %has_io, label %found, label %next

next:
  %dev_next = add i32 %dev, 1
  br label %loop

not_found:
  ret i1 false

found:
  %cmd = call i32 @bpci_r32(i32 %dev, i32 4)
  %cmd_en = or i32 %cmd, 5 ; I/O Space + Bus Master
  call void @bpci_w32(i32 %dev, i32 4, i32 %cmd_en)

  %iob32 = and i32 %bar0, 65532
  %iob = trunc i32 %iob32 to i16
  store i16 %iob, ptr @g_vblk_iobase, align 2

  %p_stat = add i16 %iob, 18
  %p_feat = add i16 %iob, 4
  %p_qsel = add i16 %iob, 14
  %p_qsz  = add i16 %iob, 12
  %p_qadr = add i16 %iob, 8

  call void @b_outb(i16 %p_stat, i8 0)  ; Reset
  call void @b_outb(i16 %p_stat, i8 1)  ; ACKNOWLEDGE
  call void @b_outb(i16 %p_stat, i8 3)  ; DRIVER
  call void @b_outl(i16 %p_feat, i32 0) ; Features = 0

  call void @b_outw(i16 %p_qsel, i16 0)
  %qsz16 = call i16 @b_inw(i16 %p_qsz)
  store i16 %qsz16, ptr @g_vblk_qsize, align 2
  %qsz = zext i16 %qsz16 to i64
  %desc_sz = shl i64 %qsz, 4
  %avail_sz1 = shl i64 %qsz, 1
  %avail_sz = add i64 %avail_sz1, 6
  %da_end = add i64 %desc_sz, %avail_sz
  %uoff_a = add i64 %da_end, 4095
  %used_off = and i64 %uoff_a, -4096
  %used_sz1 = shl i64 %qsz, 3
  %used_sz = add i64 %used_sz1, 6
  %tot_a = add i64 %used_off, %used_sz
  %tot_p = add i64 %tot_a, 4095
  %pages = lshr i64 %tot_p, 12

  %mem = call ptr @hal_alloc_pages(i64 %pages, i64 0)
  %addr = ptrtoint ptr %mem to i64
  %avail_a = add i64 %addr, %desc_sz
  %used_a = add i64 %addr, %used_off
  %avail_p = inttoptr i64 %avail_a to ptr
  %used_p = inttoptr i64 %used_a to ptr
  store ptr %mem, ptr @g_vblk_desc, align 8
  store ptr %avail_p, ptr @g_vblk_avail, align 8
  store ptr %used_p, ptr @g_vblk_used, align 8

  %pfn64 = lshr i64 %addr, 12
  %pfn32 = trunc i64 %pfn64 to i32
  call void @b_outl(i16 %p_qadr, i32 %pfn32)
  call void @b_outb(i16 %p_stat, i8 7) ; DRIVER_OK
  store i64 1, ptr @g_vblk_ready, align 8
  ret i1 true
}

define internal i1 @vblk_rw_sector(i64 %sector, i32 %is_write) {
entry:
  %rdy = load i64, ptr @g_vblk_ready, align 8
  %ok = icmp ne i64 %rdy, 0
  br i1 %ok, label %do_io, label %fail

do_io:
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

  store i64 %hdr_a, ptr %desc, align 8
  %d0l = getelementptr i8, ptr %desc, i64 8
  store i32 16, ptr %d0l, align 4
  %d0f = getelementptr i8, ptr %desc, i64 12
  store i16 1, ptr %d0f, align 2
  %d0n = getelementptr i8, ptr %desc, i64 14
  store i16 1, ptr %d0n, align 2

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

  %d2 = getelementptr i8, ptr %desc, i64 32
  store i64 %st_a, ptr %d2, align 8
  %d2l = getelementptr i8, ptr %d2, i64 8
  store i32 1, ptr %d2l, align 4
  %d2f = getelementptr i8, ptr %d2, i64 12
  store i16 2, ptr %d2f, align 2
  %d2n = getelementptr i8, ptr %d2, i64 14
  store i16 0, ptr %d2n, align 2

  %avail = load ptr, ptr @g_vblk_avail, align 8
  %qsz = load i16, ptr @g_vblk_qsize, align 2
  %qmask = sub i16 %qsz, 1
  %aidx_p = getelementptr i8, ptr %avail, i64 2
  %aidx = load i16, ptr %aidx_p, align 2
  %aslot16 = and i16 %aidx, %qmask
  %aslot = zext i16 %aslot16 to i64
  %aoff = shl i64 %aslot, 1
  %aoff4 = add i64 4, %aoff
  %arp = getelementptr i8, ptr %avail, i64 %aoff4
  store i16 0, ptr %arp, align 2
  call void asm sideeffect "mfence", ""()
  %aidx2 = add i16 %aidx, 1
  store volatile i16 %aidx2, ptr %aidx_p, align 2
  call void asm sideeffect "mfence", ""()
  %iob = load i16, ptr @g_vblk_iobase, align 2
  %p_noti = add i16 %iob, 16
  call void @b_outw(i16 %p_noti, i16 0)

  %used = load ptr, ptr @g_vblk_used, align 8
  %uidx_p = getelementptr i8, ptr %used, i64 2
  %last = load i16, ptr @g_vblk_last_used, align 2
  br label %wait

wait:
  call void asm sideeffect "mfence", ""()
  %uidx = load volatile i16, ptr %uidx_p, align 2
  %done = icmp ne i16 %uidx, %last
  br i1 %done, label %complete, label %spin

spin:
  call void asm sideeffect "pause", ""()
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
  %noff = shl i64 %s, 8
  %name_dst = getelementptr i8, ptr %names_arr, i64 %noff
  %mc0 = call ptr @memcpy(ptr %name_dst, ptr %name_src, i64 %nlen)

  %nsecs_p = add i64 %fsize, 511
  %nsecs = lshr i64 %nsecs_p, 9
  %base_sec1 = shl i64 %s, 7
  %base_sec = add i64 64, %base_sec1
  br label %data_loop

data_loop:
  %k = phi i64 [ 0, %fill_meta ], [ %k_next, %data_step ]
  %dmore = icmp slt i64 %k, %nsecs
  br i1 %dmore, label %data_step, label %slot_cont

data_step:
  %sec_id = add i64 %base_sec, %k
  %dok = call i1 @vblk_rw_sector(i64 %sec_id, i32 0)
  %doff = shl i64 %k, 9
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

define void @vblk_flush_slot(i64 %slot, i64 %used, i64 %nlen, ptr %name, i64 %fsize, ptr %data) {
entry:
  %rdy = load i64, ptr @g_vblk_ready, align 8
  %ok = icmp ne i64 %rdy, 0
  br i1 %ok, label %do_flush, label %done

do_flush:
  %z0 = call ptr @memset(ptr @g_vblk_sec, i32 0, i64 512)
  store i64 3544425021536617048, ptr @g_vblk_sec, align 8
  %s0 = call i1 @vblk_rw_sector(i64 0, i32 1)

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
