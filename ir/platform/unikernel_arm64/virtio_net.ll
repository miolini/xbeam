; ============================================================================
; xbeam Bare-Metal ARM64 VirtIO-MMIO Net + Ethernet/ARP/IPv4/TCP Stack
; Pure LLVM IR (LLVM 23 opaque pointers)
; Guest IP: 10.0.2.15 (QEMU SLIRP user networking), VirtIO-MMIO v1 & v2
; ============================================================================

target triple = "aarch64-unknown-none-elf"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32"

declare ptr  @hal_alloc_pages(i64, i64)
declare i64  @hal_time_ns()
declare void @hal_yield()
declare ptr  @memcpy(ptr, ptr, i64)
declare ptr  @memset(ptr, i32, i64)

; ----------------------------------------------------------------------------
; Global VirtIO-MMIO & Network State
; ----------------------------------------------------------------------------
@g_net_lock        = internal global i64 0, align 8
@g_vnet_probed     = internal global i64 0, align 8
@g_vnet_ready      = internal global i64 0, align 8
@g_vnet_base       = internal global i64 0, align 8
@g_vnet_ver        = internal global i32 0, align 4
@g_vnet_hdr_len    = internal global i64 12, align 8

@g_our_mac         = internal global [6 x i8] zeroinitializer, align 1
@g_our_ip          = internal global i32 167772687, align 4 ; default 10.0.2.15, updated by DHCP
@g_dhcp_state      = internal global i64 0, align 8
@g_dhcp_offered_ip = internal global i32 0, align 4
@g_dhcp_server_ip  = internal global i32 0, align 4
@g_dns_result_ip   = internal global i32 0, align 4
@g_dns_ready       = internal global i64 0, align 8
@g_listen_port     = internal global i16 0, align 2
@g_tcp_isn         = internal global i32 65536, align 4
@g_tcp_eph_port    = internal global i16 49152, align 2
@g_ip_id           = internal global i16 1, align 2
@g_kq_fds          = internal global [16 x i32] zeroinitializer, align 4
@g_kq_udata        = internal global [16 x i64] zeroinitializer, align 8
@g_kq_active       = internal global [16 x i64] zeroinitializer, align 8

; Virtqueue pointers (16 descriptors each)
@g_rx_desc         = internal global ptr null, align 8
@g_rx_avail        = internal global ptr null, align 8
@g_rx_used         = internal global ptr null, align 8
@g_rx_bufs         = internal global ptr null, align 8
@g_rx_last_used    = internal global i16 0, align 2

@g_tx_desc         = internal global ptr null, align 8
@g_tx_avail        = internal global ptr null, align 8
@g_tx_used         = internal global ptr null, align 8
@g_tx_bufs         = internal global ptr null, align 8
@g_tx_next         = internal global i16 0, align 2

; Scratch TX Ethernet frame buffer (protected by @g_net_lock)
@g_tx_frame        = internal global [1600 x i8] zeroinitializer, align 8

; TCP Connection Table: 8 concurrent connections (client fds 1..8)
; state: 0=FREE, 1=ESTABLISHED_UNACCEPTED, 2=ESTABLISHED
@g_conn_state      = internal global [8 x i64] zeroinitializer, align 8
@g_conn_rmac       = internal global [8 x [6 x i8]] zeroinitializer, align 1
@g_conn_rip        = internal global [8 x i32] zeroinitializer, align 4
@g_conn_rport      = internal global [8 x i16] zeroinitializer, align 2
@g_conn_lport      = internal global [8 x i16] zeroinitializer, align 2
@g_conn_seq        = internal global [8 x i32] zeroinitializer, align 4
@g_conn_ack        = internal global [8 x i32] zeroinitializer, align 4
@g_conn_rx_buf     = internal global [8 x [8192 x i8]] zeroinitializer, align 8
@g_conn_rx_head    = internal global [8 x i64] zeroinitializer, align 8
@g_conn_rx_tail    = internal global [8 x i64] zeroinitializer, align 8
@g_conn_fin        = internal global [8 x i64] zeroinitializer, align 8

; TCP TX retransmission state per connection (retransmit if unacked > 200ms)
@g_conn_retx_buf   = internal global [8 x [1500 x i8]] zeroinitializer, align 8
@g_conn_retx_len   = internal global [8 x i64] zeroinitializer, align 8
@g_conn_retx_seq   = internal global [8 x i32] zeroinitializer, align 4
@g_conn_retx_flags = internal global [8 x i8] zeroinitializer, align 1
@g_conn_retx_ts    = internal global [8 x i64] zeroinitializer, align 8

; UDP socket state (single bound UDP port on fd 10)
@g_udp_port        = internal global i16 0, align 2
@g_udp_rx_ready    = internal global i64 0, align 8
@g_udp_rx_len      = internal global i64 0, align 8
@g_udp_rx_ip       = internal global i32 0, align 4
@g_udp_rx_port     = internal global i16 0, align 2
@g_udp_rx_mac      = internal global [6 x i8] [ i8 -1, i8 -1, i8 -1, i8 -1, i8 -1, i8 -1 ], align 1
@g_udp_rx_buf      = internal global [2048 x i8] zeroinitializer, align 8

; ----------------------------------------------------------------------------
; Spinlock & Byte-Order / Checksum Helpers
; ----------------------------------------------------------------------------

define internal void @net_lock() {
entry:
  br label %try

try:
  %r = cmpxchg ptr @g_net_lock, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %r, 1
  br i1 %ok, label %done, label %spin

spin:
  call void asm sideeffect "yield", ""()
  br label %try

done:
  ret void
}

define internal void @net_unlock() {
entry:
  store atomic i64 0, ptr @g_net_lock release, align 8
  ret void
}

define internal i32 @mmio_read32(i64 %base, i64 %off) {
entry:
  %addr = add i64 %base, %off
  %p = inttoptr i64 %addr to ptr
  %v = load volatile i32, ptr %p, align 4
  ret i32 %v
}

define internal void @mmio_write32(i64 %base, i64 %off, i32 %val) {
entry:
  %addr = add i64 %base, %off
  %p = inttoptr i64 %addr to ptr
  store volatile i32 %val, ptr %p, align 4
  ret void
}

define internal i8 @mmio_read8(i64 %base, i64 %off) {
entry:
  %addr = add i64 %base, %off
  %p = inttoptr i64 %addr to ptr
  %v = load volatile i8, ptr %p, align 1
  ret i8 %v
}

define internal i16 @get_be16(ptr %p) {
entry:
  %p1 = getelementptr i8, ptr %p, i64 1
  %b0 = load i8, ptr %p, align 1
  %b1 = load i8, ptr %p1, align 1
  %h = zext i8 %b0 to i16
  %l = zext i8 %b1 to i16
  %hs = shl i16 %h, 8
  %v = or i16 %hs, %l
  ret i16 %v
}

define internal void @put_be16(ptr %p, i16 %v) {
entry:
  %hi = lshr i16 %v, 8
  %b0 = trunc i16 %hi to i8
  %b1 = trunc i16 %v to i8
  %p1 = getelementptr i8, ptr %p, i64 1
  store i8 %b0, ptr %p, align 1
  store i8 %b1, ptr %p1, align 1
  ret void
}

define internal i32 @get_be32(ptr %p) {
entry:
  %p1 = getelementptr i8, ptr %p, i64 1
  %p2 = getelementptr i8, ptr %p, i64 2
  %p3 = getelementptr i8, ptr %p, i64 3
  %b0 = load i8, ptr %p, align 1
  %b1 = load i8, ptr %p1, align 1
  %b2 = load i8, ptr %p2, align 1
  %b3 = load i8, ptr %p3, align 1
  %z0 = zext i8 %b0 to i32
  %z1 = zext i8 %b1 to i32
  %z2 = zext i8 %b2 to i32
  %z3 = zext i8 %b3 to i32
  %s0 = shl i32 %z0, 24
  %s1 = shl i32 %z1, 16
  %s2 = shl i32 %z2, 8
  %a01 = or i32 %s0, %s1
  %a23 = or i32 %s2, %z3
  %v = or i32 %a01, %a23
  ret i32 %v
}

define internal void @put_be32(ptr %p, i32 %v) {
entry:
  %s0 = lshr i32 %v, 24
  %s1 = lshr i32 %v, 16
  %s2 = lshr i32 %v, 8
  %b0 = trunc i32 %s0 to i8
  %b1 = trunc i32 %s1 to i8
  %b2 = trunc i32 %s2 to i8
  %b3 = trunc i32 %v to i8
  %p1 = getelementptr i8, ptr %p, i64 1
  %p2 = getelementptr i8, ptr %p, i64 2
  %p3 = getelementptr i8, ptr %p, i64 3
  store i8 %b0, ptr %p, align 1
  store i8 %b1, ptr %p1, align 1
  store i8 %b2, ptr %p2, align 1
  store i8 %b3, ptr %p3, align 1
  ret void
}

; Ones-complement accumulator over big-endian 16-bit words
define internal i64 @cksum_add(ptr %buf, i64 %len, i64 %init) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i2, %word ]
  %sum = phi i64 [ %init, %entry ], [ %sum2, %word ]
  %ip1 = add i64 %i, 1
  %has2 = icmp slt i64 %ip1, %len
  br i1 %has2, label %word, label %chk_odd

word:
  %p = getelementptr i8, ptr %buf, i64 %i
  %w16 = call i16 @get_be16(ptr %p)
  %w64 = zext i16 %w16 to i64
  %sum2 = add i64 %sum, %w64
  %i2 = add i64 %i, 2
  br label %loop

chk_odd:
  %has1 = icmp slt i64 %i, %len
  br i1 %has1, label %odd, label %done

odd:
  %po = getelementptr i8, ptr %buf, i64 %i
  %bo = load i8, ptr %po, align 1
  %bo64 = zext i8 %bo to i64
  %wo = shl i64 %bo64, 8
  %sum_odd = add i64 %sum, %wo
  ret i64 %sum_odd

done:
  ret i64 %sum
}

define internal i16 @cksum_fold(i64 %sum) {
entry:
  br label %fold

fold:
  %s = phi i64 [ %sum, %entry ], [ %s2, %fold_step ]
  %hi = lshr i64 %s, 16
  %more = icmp ne i64 %hi, 0
  br i1 %more, label %fold_step, label %done

fold_step:
  %lo = and i64 %s, 65535
  %s2 = add i64 %lo, %hi
  br label %fold

done:
  %s16 = trunc i64 %s to i16
  %inv = xor i16 %s16, -1
  ret i16 %inv
}

; ----------------------------------------------------------------------------
; VirtIO-MMIO Initialization & Raw Frame TX/RX
; ----------------------------------------------------------------------------

define internal void @vnet_setup_queue(i64 %base, i32 %ver, i32 %qidx, ptr %out_desc, ptr %out_avail, ptr %out_used) {
entry:
  call void @mmio_write32(i64 %base, i64 48, i32 %qidx) ; QueueSel (+0x30)
  call void @mmio_write32(i64 %base, i64 56, i32 16)    ; QueueNum (+0x38) = 16
  ; Allocate 2 pages (8192 bytes, 4096-aligned): desc@0, avail@256, used@4096
  %mem = call ptr @hal_alloc_pages(i64 2, i64 0)
  %addr = ptrtoint ptr %mem to i64
  %avail_addr = add i64 %addr, 256
  %used_addr = add i64 %addr, 4096
  %avail_p = inttoptr i64 %avail_addr to ptr
  %used_p = inttoptr i64 %used_addr to ptr
  store ptr %mem, ptr %out_desc, align 8
  store ptr %avail_p, ptr %out_avail, align 8
  store ptr %used_p, ptr %out_used, align 8

  %is_v2 = icmp eq i32 %ver, 2
  br i1 %is_v2, label %init_v2, label %init_v1

init_v2:
  %dl = trunc i64 %addr to i32
  %dh64 = lshr i64 %addr, 32
  %dh = trunc i64 %dh64 to i32
  call void @mmio_write32(i64 %base, i64 128, i32 %dl) ; QueueDescLow (+0x80)
  call void @mmio_write32(i64 %base, i64 132, i32 %dh) ; QueueDescHigh (+0x84)

  %al = trunc i64 %avail_addr to i32
  %ah64 = lshr i64 %avail_addr, 32
  %ah = trunc i64 %ah64 to i32
  call void @mmio_write32(i64 %base, i64 144, i32 %al) ; QueueDriverLow (+0x90)
  call void @mmio_write32(i64 %base, i64 148, i32 %ah) ; QueueDriverHigh (+0x94)

  %ul = trunc i64 %used_addr to i32
  %uh64 = lshr i64 %used_addr, 32
  %uh = trunc i64 %uh64 to i32
  call void @mmio_write32(i64 %base, i64 160, i32 %ul) ; QueueDeviceLow (+0xA0)
  call void @mmio_write32(i64 %base, i64 164, i32 %uh) ; QueueDeviceHigh (+0xA4)

  call void @mmio_write32(i64 %base, i64 68, i32 1)    ; QueueReady (+0x44) = 1
  ret void

init_v1:
  call void @mmio_write32(i64 %base, i64 60, i32 4096) ; QueueAlign (+0x3C)
  %pfn64 = lshr i64 %addr, 12
  %pfn = trunc i64 %pfn64 to i32
  call void @mmio_write32(i64 %base, i64 64, i32 %pfn) ; QueuePFN (+0x40)
  ret void
}

; Caller holds @g_net_lock. Probes 0x0a000000..0x0a003e00 for VirtIO-Net (DeviceID=1).
define internal i1 @vnet_init_locked() {
entry:
  %probed = load i64, ptr @g_vnet_probed, align 8
  %was_probed = icmp ne i64 %probed, 0
  br i1 %was_probed, label %ret_cached, label %scan

ret_cached:
  %rdy = load i64, ptr @g_vnet_ready, align 8
  %ok = icmp ne i64 %rdy, 0
  ret i1 %ok

scan:
  store i64 1, ptr @g_vnet_probed, align 8
  br label %slot_loop

slot_loop:
  %i = phi i64 [ 0, %scan ], [ %i_next, %slot_next ]
  %more = icmp slt i64 %i, 32
  br i1 %more, label %chk_slot, label %not_found

chk_slot:
  %off = shl i64 %i, 9 ; i * 0x200
  %base = add i64 167772160, %off ; 0x0a000000 + i*0x200
  %magic = call i32 @mmio_read32(i64 %base, i64 0)
  %is_virt = icmp eq i32 %magic, 1953655158 ; 0x74726976 ("virt")
  br i1 %is_virt, label %chk_dev, label %slot_next

chk_dev:
  %devid = call i32 @mmio_read32(i64 %base, i64 8)
  %is_net = icmp eq i32 %devid, 1
  br i1 %is_net, label %found, label %slot_next

slot_next:
  %i_next = add i64 %i, 1
  br label %slot_loop

not_found:
  ret i1 false

found:
  %ver = call i32 @mmio_read32(i64 %base, i64 4)
  store i64 %base, ptr @g_vnet_base, align 8
  store i32 %ver, ptr @g_vnet_ver, align 4

  ; Reset -> ACKNOWLEDGE(1) -> DRIVER(2)
  call void @mmio_write32(i64 %base, i64 112, i32 0)
  call void @mmio_write32(i64 %base, i64 112, i32 1)
  call void @mmio_write32(i64 %base, i64 112, i32 3)

  %is_v2 = icmp eq i32 %ver, 2
  br i1 %is_v2, label %feat_v2, label %feat_v1

feat_v2:
  store i64 12, ptr @g_vnet_hdr_len, align 8
  ; DriverFeatures: sel 0 = 0, sel 1 = 1 (VIRTIO_F_VERSION_1)
  call void @mmio_write32(i64 %base, i64 36, i32 0)
  call void @mmio_write32(i64 %base, i64 32, i32 0)
  call void @mmio_write32(i64 %base, i64 36, i32 1)
  call void @mmio_write32(i64 %base, i64 32, i32 1)
  ; Status |= FEATURES_OK (8) -> 11
  call void @mmio_write32(i64 %base, i64 112, i32 11)
  br label %read_mac

feat_v1:
  store i64 10, ptr @g_vnet_hdr_len, align 8
  call void @mmio_write32(i64 %base, i64 32, i32 0)
  call void @mmio_write32(i64 %base, i64 40, i32 4096) ; GuestPageSize = 4096
  br label %read_mac

read_mac:
  ; Read 6-byte MAC from Config (+0x100..+0x105)
  br label %mac_loop

mac_loop:
  %mi = phi i64 [ 0, %read_mac ], [ %mi_next, %mac_body ]
  %mmore = icmp slt i64 %mi, 6
  br i1 %mmore, label %mac_body, label %setup_qs

mac_body:
  %moff = add i64 256, %mi
  %mb = call i8 @mmio_read8(i64 %base, i64 %moff)
  %mp = getelementptr [6 x i8], ptr @g_our_mac, i64 0, i64 %mi
  store i8 %mb, ptr %mp, align 1
  %mi_next = add i64 %mi, 1
  br label %mac_loop

setup_qs:
  ; Queue 0 = RX, Queue 1 = TX
  call void @vnet_setup_queue(i64 %base, i32 %ver, i32 0, ptr @g_rx_desc, ptr @g_rx_avail, ptr @g_rx_used)
  call void @vnet_setup_queue(i64 %base, i32 %ver, i32 1, ptr @g_tx_desc, ptr @g_tx_avail, ptr @g_tx_used)

  ; Allocate 32 KB (8 pages) for 16x2048B RX buffers and 32 KB for 16x2048B TX buffers
  %rxb = call ptr @hal_alloc_pages(i64 8, i64 0)
  %txb = call ptr @hal_alloc_pages(i64 8, i64 0)
  store ptr %rxb, ptr @g_rx_bufs, align 8
  store ptr %txb, ptr @g_tx_bufs, align 8

  ; Populate all 16 RX descriptors (VIRTQ_DESC_F_WRITE = 2)
  %rdesc = load ptr, ptr @g_rx_desc, align 8
  %ravail = load ptr, ptr @g_rx_avail, align 8
  %rxb_addr = ptrtoint ptr %rxb to i64
  br label %rx_init_loop

rx_init_loop:
  %ri = phi i64 [ 0, %setup_qs ], [ %ri_next, %rx_init_body ]
  %rmore = icmp slt i64 %ri, 16
  br i1 %rmore, label %rx_init_body, label %rx_init_done

rx_init_body:
  %doff = shl i64 %ri, 4 ; ri * 16
  %boff = shl i64 %ri, 11 ; ri * 2048
  %baddr = add i64 %rxb_addr, %boff
  %dp = getelementptr i8, ptr %rdesc, i64 %doff
  store i64 %baddr, ptr %dp, align 8
  %dlp = getelementptr i8, ptr %dp, i64 8
  store i32 2048, ptr %dlp, align 4
  %dfp = getelementptr i8, ptr %dp, i64 12
  store i16 2, ptr %dfp, align 2 ; VIRTQ_DESC_F_WRITE
  %dnp = getelementptr i8, ptr %dp, i64 14
  store i16 0, ptr %dnp, align 2
  ; avail->ring[ri] = ri (avail->ring starts at +4)
  %ring_off = shl i64 %ri, 1
  %ring_off4 = add i64 4, %ring_off
  %rp = getelementptr i8, ptr %ravail, i64 %ring_off4
  %ri16 = trunc i64 %ri to i16
  store i16 %ri16, ptr %rp, align 2
  %ri_next = add i64 %ri, 1
  br label %rx_init_loop

rx_init_done:
  call void asm sideeffect "dsb sy", ""()
  %aidx_p = getelementptr i8, ptr %ravail, i64 2
  store volatile i16 16, ptr %aidx_p, align 2
  call void asm sideeffect "dsb sy", ""()

  ; Set DRIVER_OK (4): 15 for v2, 7 for v1
  %ok_status = select i1 %is_v2, i32 15, i32 7
  call void @mmio_write32(i64 %base, i64 112, i32 %ok_status)
  call void asm sideeffect "dsb sy", ""()
  ; Notify RX queue (0)
  call void @mmio_write32(i64 %base, i64 80, i32 0)
  store i64 1, ptr @g_vnet_ready, align 8
  ret i1 true
}

; Caller holds @g_net_lock. Sends Ethernet frame via TX virtqueue (queue 1).
define internal void @vnet_send_eth(ptr %frame, i64 %frame_len) {
entry:
  %hdr_len = load i64, ptr @g_vnet_hdr_len, align 8
  %tnext = load i16, ptr @g_tx_next, align 2
  %slot16 = and i16 %tnext, 15
  %slot = zext i16 %slot16 to i64
  %tnext2 = add i16 %tnext, 1
  store i16 %tnext2, ptr @g_tx_next, align 2

  %txb = load ptr, ptr @g_tx_bufs, align 8
  %boff = shl i64 %slot, 11
  %dst = getelementptr i8, ptr %txb, i64 %boff
  ; Zero VirtIO net header (10 or 12 bytes)
  %z = call ptr @memset(ptr %dst, i32 0, i64 %hdr_len)
  %dst_f = getelementptr i8, ptr %dst, i64 %hdr_len
  %mc = call ptr @memcpy(ptr %dst_f, ptr %frame, i64 %frame_len)

  %tdesc = load ptr, ptr @g_tx_desc, align 8
  %doff = shl i64 %slot, 4
  %dp = getelementptr i8, ptr %tdesc, i64 %doff
  %daddr = ptrtoint ptr %dst to i64
  %tot_len = add i64 %hdr_len, %frame_len
  %tot32 = trunc i64 %tot_len to i32
  store i64 %daddr, ptr %dp, align 8
  %dlp = getelementptr i8, ptr %dp, i64 8
  store i32 %tot32, ptr %dlp, align 4
  %dfp = getelementptr i8, ptr %dp, i64 12
  store i16 0, ptr %dfp, align 2
  %dnp = getelementptr i8, ptr %dp, i64 14
  store i16 0, ptr %dnp, align 2

  %tavail = load ptr, ptr @g_tx_avail, align 8
  %aidx_p = getelementptr i8, ptr %tavail, i64 2
  %aidx = load i16, ptr %aidx_p, align 2
  %rslot = and i16 %aidx, 15
  %rslot64 = zext i16 %rslot to i64
  %roff = shl i64 %rslot64, 1
  %roff4 = add i64 4, %roff
  %rp = getelementptr i8, ptr %tavail, i64 %roff4
  store i16 %slot16, ptr %rp, align 2
  call void asm sideeffect "dsb sy", ""()
  %aidx2 = add i16 %aidx, 1
  store volatile i16 %aidx2, ptr %aidx_p, align 2
  call void asm sideeffect "dsb sy", ""()
  %base = load i64, ptr @g_vnet_base, align 8
  call void @mmio_write32(i64 %base, i64 80, i32 1) ; QueueNotify(1)
  ret void
}

; ----------------------------------------------------------------------------
; Minimal Ethernet / ARP / IPv4 / TCP Protocol Handlers (caller holds @g_net_lock)
; ----------------------------------------------------------------------------

define internal void @net_handle_arp(ptr %frame, i64 %flen) {
entry:
  %ok_len = icmp sge i64 %flen, 42
  br i1 %ok_len, label %chk_arp, label %done

chk_arp:
  ; ARP oper at +20 (1 = Request), target IP at +38 (10.0.2.15 = 0x0A00020F = 167772687)
  %oper_p = getelementptr i8, ptr %frame, i64 20
  %oper = call i16 @get_be16(ptr %oper_p)
  %is_req = icmp eq i16 %oper, 1
  %tip_p = getelementptr i8, ptr %frame, i64 38
  %tip = call i32 @get_be32(ptr %tip_p)
  %is_us = icmp eq i32 %tip, 167772687
  %do_rep = and i1 %is_req, %is_us
  br i1 %do_rep, label %send_reply, label %done

send_reply:
  %tx = getelementptr [1600 x i8], ptr @g_tx_frame, i64 0, i64 0
  ; Dst MAC = requester MAC (frame+22), Src MAC = @g_our_mac, EtherType = 0x0806
  %req_mac = getelementptr i8, ptr %frame, i64 22
  %req_ip = getelementptr i8, ptr %frame, i64 28
  %c1 = call ptr @memcpy(ptr %tx, ptr %req_mac, i64 6)
  %tx6 = getelementptr i8, ptr %tx, i64 6
  %c2 = call ptr @memcpy(ptr %tx6, ptr @g_our_mac, i64 6)
  %tx12 = getelementptr i8, ptr %tx, i64 12
  call void @put_be16(ptr %tx12, i16 2054) ; 0x0806
  ; ARP header: HTYPE=1, PTYPE=0x0800, HLEN=6, PLEN=4, OPER=2
  %tx14 = getelementptr i8, ptr %tx, i64 14
  call void @put_be16(ptr %tx14, i16 1)
  %tx16 = getelementptr i8, ptr %tx, i64 16
  call void @put_be16(ptr %tx16, i16 2048) ; 0x0800
  %tx18 = getelementptr i8, ptr %tx, i64 18
  store i8 6, ptr %tx18, align 1
  %tx19 = getelementptr i8, ptr %tx, i64 19
  store i8 4, ptr %tx19, align 1
  %tx20 = getelementptr i8, ptr %tx, i64 20
  call void @put_be16(ptr %tx20, i16 2) ; Reply
  ; Sender MAC = ours, Sender IP = 10.0.2.15
  %tx22 = getelementptr i8, ptr %tx, i64 22
  %c3 = call ptr @memcpy(ptr %tx22, ptr @g_our_mac, i64 6)
  %tx28 = getelementptr i8, ptr %tx, i64 28
  call void @put_be32(ptr %tx28, i32 167772687)
  ; Target MAC = requester MAC, Target IP = requester IP
  %tx32 = getelementptr i8, ptr %tx, i64 32
  %c4 = call ptr @memcpy(ptr %tx32, ptr %req_mac, i64 6)
  %tx38 = getelementptr i8, ptr %tx, i64 38
  %c5 = call ptr @memcpy(ptr %tx38, ptr %req_ip, i64 4)
  call void @vnet_send_eth(ptr %tx, i64 42)
  br label %done

done:
  ret void
}

; Build and transmit Ethernet + IPv4 + TCP segment for connection slot 0..7
define internal void @net_send_tcp(i64 %slot, i8 %flags, ptr %payload, i64 %plen) {
entry:
  %tx = getelementptr [1600 x i8], ptr @g_tx_frame, i64 0, i64 0
  ; Ethernet header (14B)
  %rmac = getelementptr [8 x [6 x i8]], ptr @g_conn_rmac, i64 0, i64 %slot, i64 0
  %c1 = call ptr @memcpy(ptr %tx, ptr %rmac, i64 6)
  %tx6 = getelementptr i8, ptr %tx, i64 6
  %c2 = call ptr @memcpy(ptr %tx6, ptr @g_our_mac, i64 6)
  %tx12 = getelementptr i8, ptr %tx, i64 12
  call void @put_be16(ptr %tx12, i16 2048) ; 0x0800 IPv4

  ; IPv4 header (20B at tx+14)
  %ip = getelementptr i8, ptr %tx, i64 14
  store i8 69, ptr %ip, align 1 ; 0x45 (IPv4, IHL=5)
  %ip1 = getelementptr i8, ptr %ip, i64 1
  store i8 0, ptr %ip1, align 1
  %tcp_len = add i64 20, %plen
  %ip_tot = add i64 20, %tcp_len
  %ip_tot16 = trunc i64 %ip_tot to i16
  %ip2 = getelementptr i8, ptr %ip, i64 2
  call void @put_be16(ptr %ip2, i16 %ip_tot16)
  %id = load i16, ptr @g_ip_id, align 2
  %id2 = add i16 %id, 1
  store i16 %id2, ptr @g_ip_id, align 2
  %ip4 = getelementptr i8, ptr %ip, i64 4
  call void @put_be16(ptr %ip4, i16 %id)
  %ip6 = getelementptr i8, ptr %ip, i64 6
  call void @put_be16(ptr %ip6, i16 16384) ; DF (0x4000)
  %ip8 = getelementptr i8, ptr %ip, i64 8
  store i8 64, ptr %ip8, align 1 ; TTL = 64
  %ip9 = getelementptr i8, ptr %ip, i64 9
  store i8 6, ptr %ip9, align 1 ; Proto = TCP (6)
  %ip10 = getelementptr i8, ptr %ip, i64 10
  call void @put_be16(ptr %ip10, i16 0) ; cksum = 0 before calc
  %ip12 = getelementptr i8, ptr %ip, i64 12
  call void @put_be32(ptr %ip12, i32 167772687) ; src = 10.0.2.15
  %rip_p = getelementptr [8 x i32], ptr @g_conn_rip, i64 0, i64 %slot
  %rip = load i32, ptr %rip_p, align 4
  %ip16 = getelementptr i8, ptr %ip, i64 16
  call void @put_be32(ptr %ip16, i32 %rip)
  %ip_sum = call i64 @cksum_add(ptr %ip, i64 20, i64 0)
  %ip_ck = call i16 @cksum_fold(i64 %ip_sum)
  call void @put_be16(ptr %ip10, i16 %ip_ck)

  ; TCP header (20B at tx+34)
  %tcp = getelementptr i8, ptr %tx, i64 34
  %lp_p = getelementptr [8 x i16], ptr @g_conn_lport, i64 0, i64 %slot
  %rp_p = getelementptr [8 x i16], ptr @g_conn_rport, i64 0, i64 %slot
  %seq_p = getelementptr [8 x i32], ptr @g_conn_seq, i64 0, i64 %slot
  %ack_p = getelementptr [8 x i32], ptr @g_conn_ack, i64 0, i64 %slot
  %lport = load i16, ptr %lp_p, align 2
  %rport = load i16, ptr %rp_p, align 2
  %seq = load i32, ptr %seq_p, align 4
  %ack = load i32, ptr %ack_p, align 4

  call void @put_be16(ptr %tcp, i16 %lport)
  %tcp2 = getelementptr i8, ptr %tcp, i64 2
  call void @put_be16(ptr %tcp2, i16 %rport)
  %tcp4 = getelementptr i8, ptr %tcp, i64 4
  call void @put_be32(ptr %tcp4, i32 %seq)
  %tcp8 = getelementptr i8, ptr %tcp, i64 8
  call void @put_be32(ptr %tcp8, i32 %ack)
  %tcp12 = getelementptr i8, ptr %tcp, i64 12
  store i8 80, ptr %tcp12, align 1 ; 0x50 (data offset = 5 words = 20B)
  %tcp13 = getelementptr i8, ptr %tcp, i64 13
  store i8 %flags, ptr %tcp13, align 1
  %tcp14 = getelementptr i8, ptr %tcp, i64 14
  call void @put_be16(ptr %tcp14, i16 8192) ; window = 8192
  %tcp16 = getelementptr i8, ptr %tcp, i64 16
  call void @put_be16(ptr %tcp16, i16 0) ; cksum = 0
  %tcp18 = getelementptr i8, ptr %tcp, i64 18
  call void @put_be16(ptr %tcp18, i16 0) ; urgent = 0

  %has_p = icmp sgt i64 %plen, 0
  br i1 %has_p, label %copy_pl, label %calc_tcp_ck

copy_pl:
  %tcp20 = getelementptr i8, ptr %tcp, i64 20
  %cp = call ptr @memcpy(ptr %tcp20, ptr %payload, i64 %plen)
  br label %calc_tcp_ck

calc_tcp_ck:
  ; RFC 793 TCP pseudo-header: src_ip(4) + dst_ip(4) + proto(6) + tcp_len
  %ps1 = call i64 @cksum_add(ptr %ip12, i64 8, i64 0)
  %ps2 = add i64 %ps1, 6
  %ps3 = add i64 %ps2, %tcp_len
  %t_sum = call i64 @cksum_add(ptr %tcp, i64 %tcp_len, i64 %ps3)
  %t_ck = call i16 @cksum_fold(i64 %t_sum)
  call void @put_be16(ptr %tcp16, i16 %t_ck)

  %frame_len = add i64 14, %ip_tot
  call void @vnet_send_eth(ptr %tx, i64 %frame_len)
  ret void
}

define internal i64 @net_find_conn(i32 %rip, i16 %rport, i16 %lport) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %more = icmp slt i64 %i, 8
  br i1 %more, label %body, label %not_found

body:
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %i
  %st = load i64, ptr %sp, align 8
  %active = icmp ne i64 %st, 0
  br i1 %active, label %chk, label %cont

chk:
  %ipp = getelementptr [8 x i32], ptr @g_conn_rip, i64 0, i64 %i
  %rpp = getelementptr [8 x i16], ptr @g_conn_rport, i64 0, i64 %i
  %lpp = getelementptr [8 x i16], ptr @g_conn_lport, i64 0, i64 %i
  %c_ip = load i32, ptr %ipp, align 4
  %c_rp = load i16, ptr %rpp, align 2
  %c_lp = load i16, ptr %lpp, align 2
  %m1 = icmp eq i32 %c_ip, %rip
  %m2 = icmp eq i16 %c_rp, %rport
  %m3 = icmp eq i16 %c_lp, %lport
  %m12 = and i1 %m1, %m2
  %all = and i1 %m12, %m3
  br i1 %all, label %found, label %cont

found:
  ret i64 %i

cont:
  %next = add i64 %i, 1
  br label %loop

not_found:
  ret i64 -1
}

define internal i64 @net_alloc_conn() {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %more = icmp slt i64 %i, 8
  br i1 %more, label %body, label %full

body:
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %i
  %st = load i64, ptr %sp, align 8
  %is_free = icmp eq i64 %st, 0
  br i1 %is_free, label %found, label %cont

found:
  ret i64 %i

cont:
  %next = add i64 %i, 1
  br label %loop

full:
  ret i64 -1
}

define internal void @net_handle_ipv4(ptr %frame, i64 %flen) {
entry:
  %ok_min = icmp sge i64 %flen, 54 ; 14 + 20 + 20
  br i1 %ok_min, label %chk_ip, label %done

chk_ip:
  %ip = getelementptr i8, ptr %frame, i64 14
  %vihl = load i8, ptr %ip, align 1
  %ver4 = lshr i8 %vihl, 4
  %is_v4 = icmp eq i8 %ver4, 4
  %ihl4 = and i8 %vihl, 15
  %ihl64 = zext i8 %ihl4 to i64
  %ihl = shl i64 %ihl64, 2
  %ihl_ok = icmp sge i64 %ihl, 20
  %proto_p = getelementptr i8, ptr %ip, i64 9
  %proto = load i8, ptr %proto_p, align 1
  %dip_p = getelementptr i8, ptr %ip, i64 16
  %dip = call i32 @get_be32(ptr %dip_p)
  %our_ip = load i32, ptr @g_our_ip, align 4
  %is_us = icmp eq i32 %dip, %our_ip
  %is_bcast = icmp eq i32 %dip, -1
  %ip_match = or i1 %is_us, %is_bcast
  %a1 = and i1 %is_v4, %ihl_ok
  %ok_base = and i1 %a1, %ip_match
  br i1 %ok_base, label %chk_proto, label %done

chk_proto:
  %is_tcp = icmp eq i8 %proto, 6
  br i1 %is_tcp, label %parse_tcp, label %chk_udp

chk_udp:
  %is_udp = icmp eq i8 %proto, 17
  br i1 %is_udp, label %parse_udp, label %done

parse_udp:
  %uoff = add i64 14, %ihl
  %umin = add i64 %uoff, 8
  %uok = icmp sle i64 %umin, %flen
  br i1 %uok, label %do_udp, label %done

do_udp:
  %uhdr = getelementptr i8, ptr %frame, i64 %uoff
  %usport = call i16 @get_be16(ptr %uhdr)
  %udport_p = getelementptr i8, ptr %uhdr, i64 2
  %udport = call i16 @get_be16(ptr %udport_p)
  %ulen_p = getelementptr i8, ptr %uhdr, i64 4
  %ulen16 = call i16 @get_be16(ptr %ulen_p)
  %ulen = zext i16 %ulen16 to i64
  %is_dhcp_p = icmp eq i16 %udport, 68
  %is_dhcp_s = icmp eq i16 %usport, 67
  %is_dhcp = and i1 %is_dhcp_p, %is_dhcp_s
  br i1 %is_dhcp, label %handle_dhcp_rx, label %chk_dns_rx

handle_dhcp_rx:
  %dpay = getelementptr i8, ptr %frame, i64 %umin
  %dplen = sub i64 %flen, %umin
  %dok = icmp sge i64 %dplen, 240
  br i1 %dok, label %parse_dhcp, label %done

parse_dhcp:
  %dop = load i8, ptr %dpay, align 1
  %is_rep = icmp eq i8 %dop, 2
  br i1 %is_rep, label %take_dhcp, label %done

take_dhcp:
  %yi_p = getelementptr i8, ptr %dpay, i64 16
  %yi = call i32 @get_be32(ptr %yi_p)
  %si_p = getelementptr i8, ptr %dpay, i64 20
  %si = call i32 @get_be32(ptr %si_p)
  %yi_nz = icmp ne i32 %yi, 0
  br i1 %yi_nz, label %store_dhcp, label %done

store_dhcp:
  store i32 %yi, ptr @g_dhcp_offered_ip, align 4
  store i32 %si, ptr @g_dhcp_server_ip, align 4
  %dst = load i64, ptr @g_dhcp_state, align 8
  %dst2 = add i64 %dst, 1
  store i64 %dst2, ptr @g_dhcp_state, align 8
  br label %done

chk_dns_rx:
  %is_dns_s = icmp eq i16 %usport, 53
  %is_dns_d = icmp eq i16 %udport, -12483
  %is_dns = and i1 %is_dns_s, %is_dns_d
  br i1 %is_dns, label %handle_dns_rx, label %chk_app_udp

handle_dns_rx:
  %dnsp = getelementptr i8, ptr %frame, i64 %umin
  %dnslen = sub i64 %flen, %umin
  %dns_ok = icmp sge i64 %dnslen, 16
  br i1 %dns_ok, label %take_dns, label %done

take_dns:
  %aoff = sub i64 %dnslen, 4
  %ap = getelementptr i8, ptr %dnsp, i64 %aoff
  %aip = call i32 @get_be32(ptr %ap)
  store i32 %aip, ptr @g_dns_result_ip, align 4
  store i64 1, ptr @g_dns_ready, align 8
  br label %done

chk_app_udp:
  %bound_p = load i16, ptr @g_udp_port, align 2
  %match_up = icmp eq i16 %udport, %bound_p
  %up_nz = icmp ne i16 %bound_p, 0
  %ulen_ok = icmp sge i64 %ulen, 8
  %u1 = and i1 %match_up, %up_nz
  %u2 = and i1 %u1, %ulen_ok
  br i1 %u2, label %take_udp, label %done

take_udp:
  %uplen0 = sub i64 %ulen, 8
  %umax = sub i64 %flen, %umin
  %uclamp1 = icmp sgt i64 %uplen0, %umax
  %uplen1 = select i1 %uclamp1, i64 %umax, i64 %uplen0
  %uclamp2 = icmp sgt i64 %uplen1, 2048
  %uplen = select i1 %uclamp2, i64 2048, i64 %uplen1
  %usip_p = getelementptr i8, ptr %ip, i64 12
  %usip = call i32 @get_be32(ptr %usip_p)
  store i32 %usip, ptr @g_udp_rx_ip, align 4
  store i16 %usport, ptr @g_udp_rx_port, align 2
  %usrc_mac = getelementptr i8, ptr %frame, i64 6
  %umc1 = call ptr @memcpy(ptr @g_udp_rx_mac, ptr %usrc_mac, i64 6)
  %udata = getelementptr i8, ptr %frame, i64 %umin
  %umc2 = call ptr @memcpy(ptr @g_udp_rx_buf, ptr %udata, i64 %uplen)
  store i64 %uplen, ptr @g_udp_rx_len, align 8
  store i64 1, ptr @g_udp_rx_ready, align 8
  br label %done

parse_tcp:
  %ip_len_p = getelementptr i8, ptr %ip, i64 2
  %ip_len16 = call i16 @get_be16(ptr %ip_len_p)
  %ip_len = zext i16 %ip_len16 to i64
  %tcp_off = add i64 14, %ihl
  %tcp_end = add i64 14, %ip_len
  %bounds_ok1 = icmp sle i64 %tcp_end, %flen
  %tcp_min = add i64 %tcp_off, 20
  %bounds_ok2 = icmp sle i64 %tcp_min, %tcp_end
  %bounds_ok = and i1 %bounds_ok1, %bounds_ok2
  br i1 %bounds_ok, label %read_tcp, label %done

read_tcp:
  %sip_p = getelementptr i8, ptr %ip, i64 12
  %sip = call i32 @get_be32(ptr %sip_p)
  %tcp = getelementptr i8, ptr %frame, i64 %tcp_off
  %sport = call i16 @get_be16(ptr %tcp)
  %dport_p = getelementptr i8, ptr %tcp, i64 2
  %dport = call i16 @get_be16(ptr %dport_p)
  %seq_p = getelementptr i8, ptr %tcp, i64 4
  %seq = call i32 @get_be32(ptr %seq_p)
  %doff_p = getelementptr i8, ptr %tcp, i64 12
  %doff_b = load i8, ptr %doff_p, align 1
  %doff_w = lshr i8 %doff_b, 4
  %doff_w64 = zext i8 %doff_w to i64
  %thl = shl i64 %doff_w64, 2
  %thl_ok = icmp sge i64 %thl, 20
  br i1 %thl_ok, label %check_flags, label %done

check_flags:
  %flags_p = getelementptr i8, ptr %tcp, i64 13
  %flags = load i8, ptr %flags_p, align 1
  %syn_b = and i8 %flags, 2
  %ack_b = and i8 %flags, 16
  %is_syn = icmp ne i8 %syn_b, 0
  %no_ack = icmp eq i8 %ack_b, 0
  %pure_syn = and i1 %is_syn, %no_ack
  br i1 %pure_syn, label %handle_syn, label %handle_existing

handle_syn:
  %lport = load i16, ptr @g_listen_port, align 2
  %match_lp = icmp eq i16 %dport, %lport
  %lp_nz = icmp ne i16 %lport, 0
  %accept_syn = and i1 %match_lp, %lp_nz
  br i1 %accept_syn, label %do_syn, label %done

do_syn:
  %ex = call i64 @net_find_conn(i32 %sip, i16 %sport, i16 %dport)
  %has_ex = icmp sge i64 %ex, 0
  br i1 %has_ex, label %alloc_done, label %alloc_new

alloc_new:
  %ns = call i64 @net_alloc_conn()
  %got_ns = icmp sge i64 %ns, 0
  br i1 %got_ns, label %alloc_done, label %done

alloc_done:
  %slot = phi i64 [ %ex, %do_syn ], [ %ns, %alloc_new ]
  ; Initialize connection state
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %slot
  store i64 1, ptr %sp, align 8 ; ESTABLISHED_UNACCEPTED
  %src_mac = getelementptr i8, ptr %frame, i64 6
  %rmac_p = getelementptr [8 x [6 x i8]], ptr @g_conn_rmac, i64 0, i64 %slot, i64 0
  %mc = call ptr @memcpy(ptr %rmac_p, ptr %src_mac, i64 6)
  %rip_p = getelementptr [8 x i32], ptr @g_conn_rip, i64 0, i64 %slot
  %rport_p = getelementptr [8 x i16], ptr @g_conn_rport, i64 0, i64 %slot
  %lport_p = getelementptr [8 x i16], ptr @g_conn_lport, i64 0, i64 %slot
  store i32 %sip, ptr %rip_p, align 4
  store i16 %sport, ptr %rport_p, align 2
  store i16 %dport, ptr %lport_p, align 2
  %isn = load i32, ptr @g_tcp_isn, align 4
  %isn2 = add i32 %isn, 4096
  store i32 %isn2, ptr @g_tcp_isn, align 4
  %cseq_p = getelementptr [8 x i32], ptr @g_conn_seq, i64 0, i64 %slot
  %cack_p = getelementptr [8 x i32], ptr @g_conn_ack, i64 0, i64 %slot
  %ack_v = add i32 %seq, 1
  store i32 %isn, ptr %cseq_p, align 4
  store i32 %ack_v, ptr %cack_p, align 4
  %rh_p = getelementptr [8 x i64], ptr @g_conn_rx_head, i64 0, i64 %slot
  %rt_p = getelementptr [8 x i64], ptr @g_conn_rx_tail, i64 0, i64 %slot
  %rf_p = getelementptr [8 x i64], ptr @g_conn_fin, i64 0, i64 %slot
  store i64 0, ptr %rh_p, align 8
  store i64 0, ptr %rt_p, align 8
  store i64 0, ptr %rf_p, align 8
  ; Send SYN+ACK (0x12) and advance seq by 1
  call void @net_send_tcp(i64 %slot, i8 18, ptr null, i64 0)
  %seq_after = add i32 %isn, 1
  store i32 %seq_after, ptr %cseq_p, align 4
  br label %done

handle_existing:
  %cslot = call i64 @net_find_conn(i32 %sip, i16 %sport, i16 %dport)
  %found_c = icmp sge i64 %cslot, 0
  br i1 %found_c, label %proc_pkt, label %done

proc_pkt:
  ; Check RST (0x04)
  %rst_b = and i8 %flags, 4
  %is_rst = icmp ne i8 %rst_b, 0
  br i1 %is_rst, label %on_rst, label %chk_synack

chk_synack:
  %cs_st_p = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %cslot
  %cs_st = load i64, ptr %cs_st_p, align 8
  %is_synsent = icmp eq i64 %cs_st, 3
  %sa_mask = and i8 %flags, 18
  %is_sa = icmp eq i8 %sa_mask, 18
  %do_sa = and i1 %is_synsent, %is_sa
  br i1 %do_sa, label %on_synack, label %chk_data

on_synack:
  %sa_smac = getelementptr i8, ptr %frame, i64 6
  %sa_rmac = getelementptr [8 x [6 x i8]], ptr @g_conn_rmac, i64 0, i64 %cslot, i64 0
  %sa_mc = call ptr @memcpy(ptr %sa_rmac, ptr %sa_smac, i64 6)
  %sa_ack_p = getelementptr [8 x i32], ptr @g_conn_ack, i64 0, i64 %cslot
  %sa_ack = add i32 %seq, 1
  store i32 %sa_ack, ptr %sa_ack_p, align 4
  store i64 2, ptr %cs_st_p, align 8 ; ESTABLISHED_ACCEPTED
  call void @net_send_tcp(i64 %cslot, i8 16, ptr null, i64 0) ; ACK
  br label %done

on_rst:
  %rfp_r = getelementptr [8 x i64], ptr @g_conn_fin, i64 0, i64 %cslot
  store i64 1, ptr %rfp_r, align 8
  br label %done

chk_data:
  %ack_flag = and i8 %flags, 16
  %has_ack = icmp ne i8 %ack_flag, 0
  br i1 %has_ack, label %chk_retx_ack, label %chk_data2

chk_retx_ack:
  %rlen_p = getelementptr [8 x i64], ptr @g_conn_retx_len, i64 0, i64 %cslot
  %rlen = load i64, ptr %rlen_p, align 8
  %has_retx = icmp sgt i64 %rlen, 0
  br i1 %has_retx, label %cmp_retx_ack, label %chk_data2

cmp_retx_ack:
  %pack_p = getelementptr i8, ptr %tcp, i64 8
  %pack = call i32 @get_be32(ptr %pack_p)
  %rseq_p = getelementptr [8 x i32], ptr @g_conn_retx_seq, i64 0, i64 %cslot
  %rseq = load i32, ptr %rseq_p, align 4
  %rlen32 = trunc i64 %rlen to i32
  %rend = add i32 %rseq, %rlen32
  %diff = sub i32 %pack, %rend
  %acked = icmp sge i32 %diff, 0
  br i1 %acked, label %clear_retx, label %chk_data2

clear_retx:
  store i64 0, ptr %rlen_p, align 8
  br label %chk_data2

chk_data2:
  %data_off = add i64 %tcp_off, %thl
  %plen = sub i64 %tcp_end, %data_off
  %has_data = icmp sgt i64 %plen, 0
  %eack_p = getelementptr [8 x i32], ptr @g_conn_ack, i64 0, i64 %cslot
  %eack = load i32, ptr %eack_p, align 4
  %seq_match = icmp eq i32 %seq, %eack
  %take_data = and i1 %has_data, %seq_match
  br i1 %take_data, label %recv_data, label %chk_fin

recv_data:
  %rt_p2 = getelementptr [8 x i64], ptr @g_conn_rx_tail, i64 0, i64 %cslot
  %rt = load i64, ptr %rt_p2, align 8
  %room = sub i64 8192, %rt
  %gt_room = icmp sgt i64 %plen, %room
  %copy_n = select i1 %gt_room, i64 %room, i64 %plen
  %pos_n = icmp sgt i64 %copy_n, 0
  br i1 %pos_n, label %do_copy_data, label %chk_fin

do_copy_data:
  %rxb_p = getelementptr [8 x [8192 x i8]], ptr @g_conn_rx_buf, i64 0, i64 %cslot, i64 %rt
  %src_d = getelementptr i8, ptr %frame, i64 %data_off
  %mc2 = call ptr @memcpy(ptr %rxb_p, ptr %src_d, i64 %copy_n)
  %rt_new = add i64 %rt, %copy_n
  store i64 %rt_new, ptr %rt_p2, align 8
  %copy32 = trunc i64 %copy_n to i32
  %eack2 = add i32 %eack, %copy32
  store i32 %eack2, ptr %eack_p, align 4
  call void @net_send_tcp(i64 %cslot, i8 16, ptr null, i64 0) ; ACK
  br label %chk_fin

chk_fin:
  %fin_b = and i8 %flags, 1
  %is_fin = icmp ne i8 %fin_b, 0
  br i1 %is_fin, label %on_fin, label %done

on_fin:
  %eack_f = load i32, ptr %eack_p, align 4
  %eack_f2 = add i32 %eack_f, 1
  store i32 %eack_f2, ptr %eack_p, align 4
  %rfp_f = getelementptr [8 x i64], ptr @g_conn_fin, i64 0, i64 %cslot
  store i64 1, ptr %rfp_f, align 8
  call void @net_send_tcp(i64 %cslot, i8 16, ptr null, i64 0) ; ACK
  br label %done

done:
  ret void
}

; Caller holds @g_net_lock. Drains all newly received RX virtqueue frames.
define internal void @net_poll_locked() {
entry:
  %rdy = load i64, ptr @g_vnet_ready, align 8
  %ok = icmp ne i64 %rdy, 0
  br i1 %ok, label %poll_start, label %done

poll_start:
  %rused = load ptr, ptr @g_rx_used, align 8
  %ravail = load ptr, ptr @g_rx_avail, align 8
  %rxb = load ptr, ptr @g_rx_bufs, align 8
  %hdr_len = load i64, ptr @g_vnet_hdr_len, align 8
  %uidx_p = getelementptr i8, ptr %rused, i64 2
  %aidx_p = getelementptr i8, ptr %ravail, i64 2
  br label %loop

loop:
  call void asm sideeffect "dsb sy", ""()
  %uidx = load volatile i16, ptr %uidx_p, align 2
  %last = load i16, ptr @g_rx_last_used, align 2
  %has_pkt = icmp ne i16 %uidx, %last
  br i1 %has_pkt, label %process, label %done

process:
  %uslot16 = and i16 %last, 15
  %uslot = zext i16 %uslot16 to i64
  %last2 = add i16 %last, 1
  store i16 %last2, ptr @g_rx_last_used, align 2

  ; used->ring[uslot] at +4 + uslot*8: { u32 id, u32 len }
  %uoff = shl i64 %uslot, 3
  %uoff4 = add i64 4, %uoff
  %uep = getelementptr i8, ptr %rused, i64 %uoff4
  %did = load i32, ptr %uep, align 4
  %ulen_p = getelementptr i8, ptr %uep, i64 4
  %ulen32 = load i32, ptr %ulen_p, align 4
  %ulen = zext i32 %ulen32 to i64
  %did64 = zext i32 %did to i64
  %did_ok = icmp ult i64 %did64, 16
  %len_ok = icmp sgt i64 %ulen, %hdr_len
  %valid = and i1 %did_ok, %len_ok
  br i1 %valid, label %dispatch, label %repost

dispatch:
  %boff = shl i64 %did64, 11
  %pkt = getelementptr i8, ptr %rxb, i64 %boff
  %frame = getelementptr i8, ptr %pkt, i64 %hdr_len
  %flen = sub i64 %ulen, %hdr_len
  %has_eth = icmp sge i64 %flen, 14
  br i1 %has_eth, label %chk_eth, label %repost

chk_eth:
  %et_p = getelementptr i8, ptr %frame, i64 12
  %etype = call i16 @get_be16(ptr %et_p)
  %is_arp = icmp eq i16 %etype, 2054 ; 0x0806
  br i1 %is_arp, label %do_arp, label %chk_ipv4

do_arp:
  call void @net_handle_arp(ptr %frame, i64 %flen)
  br label %repost

chk_ipv4:
  %is_ip = icmp eq i16 %etype, 2048 ; 0x0800
  br i1 %is_ip, label %do_ipv4, label %repost

do_ipv4:
  call void @net_handle_ipv4(ptr %frame, i64 %flen)
  br label %repost

repost:
  ; Re-post descriptor %did into RX avail ring
  %aidx = load i16, ptr %aidx_p, align 2
  %aslot16 = and i16 %aidx, 15
  %aslot = zext i16 %aslot16 to i64
  %aoff = shl i64 %aslot, 1
  %aoff4 = add i64 4, %aoff
  %arp = getelementptr i8, ptr %ravail, i64 %aoff4
  %did16 = trunc i32 %did to i16
  store i16 %did16, ptr %arp, align 2
  call void asm sideeffect "dsb sy", ""()
  %aidx2 = add i16 %aidx, 1
  store volatile i16 %aidx2, ptr %aidx_p, align 2
  call void asm sideeffect "dsb sy", ""()
  %base = load i64, ptr @g_vnet_base, align 8
  call void @mmio_write32(i64 %base, i64 80, i32 0) ; QueueNotify(0)
  br label %loop

done:
  call void @net_check_retx_locked()
  ret void
}

; ----------------------------------------------------------------------------
; Public HAL TCP Socket API (docs/ABI.md)
; ----------------------------------------------------------------------------

define i32 @hal_tcp_listen(i32 %port) {
entry:
  %b1 = icmp sle i32 %port, 0
  %b2 = icmp sgt i32 %port, 65535
  %bad = or i1 %b1, %b2
  br i1 %bad, label %fail, label %do_init

do_init:
  call void @net_lock()
  %ok = call i1 @vnet_init_locked()
  br i1 %ok, label %set_port, label %unlock_fail

set_port:
  %p16 = trunc i32 %port to i16
  store i16 %p16, ptr @g_listen_port, align 2
  call void @net_unlock()
  ret i32 0 ; listen fd = 0

unlock_fail:
  call void @net_unlock()
  br label %fail

fail:
  ret i32 -1
}

define internal i64 @find_unaccepted_locked() {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %more = icmp slt i64 %i, 8
  br i1 %more, label %body, label %none

body:
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %i
  %st = load i64, ptr %sp, align 8
  %is1 = icmp eq i64 %st, 1
  br i1 %is1, label %found, label %cont

found:
  ret i64 %i

cont:
  %next = add i64 %i, 1
  br label %loop

none:
  ret i64 -1
}

define i32 @hal_tcp_poll_read(i32 %fd, i32 %timeout_ms) {
entry:
  %bad_fd = icmp slt i32 %fd, 0
  %bad_hi = icmp sgt i32 %fd, 8
  %bad_to = icmp slt i32 %timeout_ms, -1
  %b1 = or i1 %bad_fd, %bad_hi
  %bad = or i1 %b1, %bad_to
  br i1 %bad, label %err, label %chk_ready

chk_ready:
  %rdy = load i64, ptr @g_vnet_ready, align 8
  %is_rdy = icmp ne i64 %rdy, 0
  br i1 %is_rdy, label %start, label %err

start:
  %t0 = call i64 @hal_time_ns()
  %to64 = sext i32 %timeout_ms to i64
  %to_ns = mul i64 %to64, 1000000
  %deadline = add i64 %t0, %to_ns
  br label %poll_loop

poll_loop:
  call void @net_lock()
  call void @net_poll_locked()
  %is_listen = icmp eq i32 %fd, 0
  br i1 %is_listen, label %chk_listen, label %chk_client

chk_listen:
  %ua = call i64 @find_unaccepted_locked()
  call void @net_unlock()
  %has_ua = icmp sge i64 %ua, 0
  br i1 %has_ua, label %ret_ready, label %chk_time

chk_client:
  %fd64 = zext i32 %fd to i64
  %slot = sub i64 %fd64, 1
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %slot
  %st = load i64, ptr %sp, align 8
  %rh_p = getelementptr [8 x i64], ptr @g_conn_rx_head, i64 0, i64 %slot
  %rt_p = getelementptr [8 x i64], ptr @g_conn_rx_tail, i64 0, i64 %slot
  %rf_p = getelementptr [8 x i64], ptr @g_conn_fin, i64 0, i64 %slot
  %rh = load i64, ptr %rh_p, align 8
  %rt = load i64, ptr %rt_p, align 8
  %rf = load i64, ptr %rf_p, align 8
  call void @net_unlock()
  %closed = icmp eq i64 %st, 0
  br i1 %closed, label %err, label %chk_client_rdy

chk_client_rdy:
  %has_bytes = icmp sgt i64 %rt, %rh
  %has_fin = icmp ne i64 %rf, 0
  %is_readable = or i1 %has_bytes, %has_fin
  br i1 %is_readable, label %ret_ready, label %chk_time

chk_time:
  %imm = icmp eq i32 %timeout_ms, 0
  br i1 %imm, label %ret_timeout, label %chk_inf

chk_inf:
  %inf = icmp slt i32 %timeout_ms, 0
  br i1 %inf, label %yield_loop, label %chk_dead

chk_dead:
  %now = call i64 @hal_time_ns()
  %expired = icmp uge i64 %now, %deadline
  br i1 %expired, label %ret_timeout, label %yield_loop

yield_loop:
  call void @hal_yield()
  br label %poll_loop

ret_ready:
  ret i32 1

ret_timeout:
  ret i32 0

err:
  ret i32 -1
}

define i32 @hal_tcp_accept(i32 %listen_fd) {
entry:
  %bad = icmp ne i32 %listen_fd, 0
  %rdy = load i64, ptr @g_vnet_ready, align 8
  %not_rdy = icmp eq i64 %rdy, 0
  %fail_c = or i1 %bad, %not_rdy
  br i1 %fail_c, label %fail, label %loop

loop:
  call void @net_lock()
  call void @net_poll_locked()
  %slot = call i64 @find_unaccepted_locked()
  %found = icmp sge i64 %slot, 0
  br i1 %found, label %take, label %wait

take:
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %slot
  store i64 2, ptr %sp, align 8 ; ESTABLISHED
  call void @net_unlock()
  %fd64 = add i64 %slot, 1
  %fd32 = trunc i64 %fd64 to i32
  ret i32 %fd32

wait:
  call void @net_unlock()
  call void @hal_yield()
  br label %loop

fail:
  ret i32 -1
}

define i64 @hal_tcp_recv(i32 %fd, ptr %buf, i64 %len) {
entry:
  %b1 = icmp slt i32 %fd, 1
  %b2 = icmp sgt i32 %fd, 8
  %b3 = icmp eq ptr %buf, null
  %b4 = icmp sle i64 %len, 0
  %ba = or i1 %b1, %b2
  %bb = or i1 %b3, %b4
  %bad = or i1 %ba, %bb
  br i1 %bad, label %fail, label %loop

loop:
  %fd64 = zext i32 %fd to i64
  %slot = sub i64 %fd64, 1
  call void @net_lock()
  call void @net_poll_locked()
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %slot
  %st = load i64, ptr %sp, align 8
  %dead = icmp eq i64 %st, 0
  br i1 %dead, label %unlock_fail, label %chk_buf

chk_buf:
  %rh_p = getelementptr [8 x i64], ptr @g_conn_rx_head, i64 0, i64 %slot
  %rt_p = getelementptr [8 x i64], ptr @g_conn_rx_tail, i64 0, i64 %slot
  %rh = load i64, ptr %rh_p, align 8
  %rt = load i64, ptr %rt_p, align 8
  %avail = sub i64 %rt, %rh
  %has = icmp sgt i64 %avail, 0
  br i1 %has, label %copy_out, label %chk_fin

copy_out:
  %gt = icmp sgt i64 %len, %avail
  %n = select i1 %gt, i64 %avail, i64 %len
  %src = getelementptr [8 x [8192 x i8]], ptr @g_conn_rx_buf, i64 0, i64 %slot, i64 %rh
  %mc = call ptr @memcpy(ptr %buf, ptr %src, i64 %n)
  %rh2 = add i64 %rh, %n
  %empty = icmp eq i64 %rh2, %rt
  br i1 %empty, label %reset_ptrs, label %adv_head

reset_ptrs:
  store i64 0, ptr %rh_p, align 8
  store i64 0, ptr %rt_p, align 8
  call void @net_unlock()
  ret i64 %n

adv_head:
  store i64 %rh2, ptr %rh_p, align 8
  call void @net_unlock()
  ret i64 %n

chk_fin:
  %rf_p = getelementptr [8 x i64], ptr @g_conn_fin, i64 0, i64 %slot
  %rf = load i64, ptr %rf_p, align 8
  %is_fin = icmp ne i64 %rf, 0
  call void @net_unlock()
  br i1 %is_fin, label %eof, label %wait

eof:
  ret i64 0

wait:
  call void @hal_yield()
  br label %loop

unlock_fail:
  call void @net_unlock()
  br label %fail

fail:
  ret i64 -1
}

define i64 @hal_tcp_send(i32 %fd, ptr %buf, i64 %len) {
entry:
  %b1 = icmp slt i32 %fd, 1
  %b2 = icmp sgt i32 %fd, 8
  %b3 = icmp slt i64 %len, 0
  %ba = or i1 %b1, %b2
  %bad = or i1 %ba, %b3
  br i1 %bad, label %fail, label %chk_zero

chk_zero:
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ret0, label %chk_buf

chk_buf:
  %is_null = icmp eq ptr %buf, null
  br i1 %is_null, label %fail, label %send_start

ret0:
  ret i64 0

send_start:
  %fd64 = zext i32 %fd to i64
  %slot = sub i64 %fd64, 1
  call void @net_lock()
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %slot
  %st = load i64, ptr %sp, align 8
  %dead = icmp eq i64 %st, 0
  br i1 %dead, label %unlock_fail, label %send_loop

send_loop:
  %sent = phi i64 [ 0, %send_start ], [ %sent2, %send_body ]
  %more = icmp slt i64 %sent, %len
  br i1 %more, label %send_body, label %send_done

send_body:
  %rem = sub i64 %len, %sent
  %gt_mss = icmp sgt i64 %rem, 1400
  %chunk = select i1 %gt_mss, i64 1400, i64 %rem
  %src = getelementptr i8, ptr %buf, i64 %sent
  %seq_p = getelementptr [8 x i32], ptr @g_conn_seq, i64 0, i64 %slot
  %seq = load i32, ptr %seq_p, align 4
  %rbuf_p = getelementptr [8 x [1500 x i8]], ptr @g_conn_retx_buf, i64 0, i64 %slot, i64 0
  %rmc = call ptr @memcpy(ptr %rbuf_p, ptr %src, i64 %chunk)
  %rlen_p = getelementptr [8 x i64], ptr @g_conn_retx_len, i64 0, i64 %slot
  %rseq_p = getelementptr [8 x i32], ptr @g_conn_retx_seq, i64 0, i64 %slot
  %rflg_p = getelementptr [8 x i8], ptr @g_conn_retx_flags, i64 0, i64 %slot
  %rts_p  = getelementptr [8 x i64], ptr @g_conn_retx_ts, i64 0, i64 %slot
  store i64 %chunk, ptr %rlen_p, align 8
  store i32 %seq, ptr %rseq_p, align 4
  store i8 24, ptr %rflg_p, align 1
  %now_tx = call i64 @hal_time_ns()
  store i64 %now_tx, ptr %rts_p, align 8
  call void @net_send_tcp(i64 %slot, i8 24, ptr %src, i64 %chunk)
  %c32 = trunc i64 %chunk to i32
  %seq2 = add i32 %seq, %c32
  store i32 %seq2, ptr %seq_p, align 4
  %sent2 = add i64 %sent, %chunk
  br label %send_loop

send_done:
  call void @net_poll_locked()
  call void @net_unlock()
  ret i64 %len

unlock_fail:
  call void @net_unlock()
  br label %fail

fail:
  ret i64 -1
}

define void @hal_tcp_close(i32 %fd) {
entry:
  %b1 = icmp slt i32 %fd, 1
  %b2 = icmp sgt i32 %fd, 8
  %bad = or i1 %b1, %b2
  br i1 %bad, label %done, label %do_close

do_close:
  %fd64 = zext i32 %fd to i64
  %slot = sub i64 %fd64, 1
  call void @net_lock()
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %slot
  %st = load i64, ptr %sp, align 8
  %active = icmp ne i64 %st, 0
  br i1 %active, label %send_fin, label %unlock_done

send_fin:
  ; Send FIN+ACK (0x11 = 17)
  call void @net_send_tcp(i64 %slot, i8 17, ptr null, i64 0)
  %seq_p = getelementptr [8 x i32], ptr @g_conn_seq, i64 0, i64 %slot
  %seq = load i32, ptr %seq_p, align 4
  %seq2 = add i32 %seq, 1
  store i32 %seq2, ptr %seq_p, align 4
  store i64 0, ptr %sp, align 8
  br label %unlock_done

unlock_done:
  call void @net_unlock()
  br label %done

done:
  ret void
}

define internal i32 @vnet_parse_ipv4(ptr %s, i64 %len) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %i1, %next ]
  %oct = phi i32 [ 0, %entry ], [ %oct_n, %next ]
  %acc = phi i32 [ 0, %entry ], [ %acc_n, %next ]
  %dots = phi i32 [ 0, %entry ], [ %dots_n, %next ]
  %c = icmp slt i64 %i, %len
  br i1 %c, label %body, label %done
body:
  %p = getelementptr i8, ptr %s, i64 %i
  %ch = load i8, ptr %p, align 1
  %is_dot = icmp eq i8 %ch, 46
  br i1 %is_dot, label %on_dot, label %chk_dig
on_dot:
  %d_ok = icmp slt i32 %dots, 3
  %o_ok = icmp ule i32 %oct, 255
  %ok1 = and i1 %d_ok, %o_ok
  br i1 %ok1, label %push_oct, label %fail
push_oct:
  %sh1 = shl i32 %acc, 8
  %acc1 = or i32 %sh1, %oct
  %dots1 = add i32 %dots, 1
  br label %next
chk_dig:
  %ge0 = icmp uge i8 %ch, 48
  %le9 = icmp ule i8 %ch, 57
  %is_d = and i1 %ge0, %le9
  br i1 %is_d, label %add_dig, label %fail
add_dig:
  %dv = sub i8 %ch, 48
  %dv32 = zext i8 %dv to i32
  %o10 = mul i32 %oct, 10
  %oct1 = add i32 %o10, %dv32
  br label %next
next:
  %oct_n = phi i32 [ 0, %push_oct ], [ %oct1, %add_dig ]
  %acc_n = phi i32 [ %acc1, %push_oct ], [ %acc, %add_dig ]
  %dots_n = phi i32 [ %dots1, %push_oct ], [ %dots, %add_dig ]
  %i1 = add i64 %i, 1
  br label %loop
done:
  %d3 = icmp eq i32 %dots, 3
  %of_ok = icmp ule i32 %oct, 255
  %all_ok = and i1 %d3, %of_ok
  br i1 %all_ok, label %ret_ip, label %fail
ret_ip:
  %shf = shl i32 %acc, 8
  %ip = or i32 %shf, %oct
  ret i32 %ip
fail:
  ret i32 0
}

define i32 @hal_tcp_connect(ptr %host, i64 %host_len, i32 %port) {
entry:
  %b1 = icmp sle i32 %port, 0
  %b2 = icmp sgt i32 %port, 65535
  %b3 = icmp eq ptr %host, null
  %ba = or i1 %b1, %b2
  %bad = or i1 %ba, %b3
  br i1 %bad, label %fail, label %resolve

resolve:
  %ip_lit = call i32 @vnet_parse_ipv4(ptr %host, i64 %host_len)
  %has_lit = icmp ne i32 %ip_lit, 0
  br i1 %has_lit, label %got_ip, label %resolve_dns

resolve_dns:
  %ip_dns = call i32 @vnet_dns_resolve(ptr %host, i64 %host_len)
  br label %got_ip

got_ip:
  %rip = phi i32 [ %ip_lit, %resolve ], [ %ip_dns, %resolve_dns ]
  %no_ip = icmp eq i32 %rip, 0
  br i1 %no_ip, label %fail, label %do_init

do_init:
  call void @net_lock()
  %ok = call i1 @vnet_init_locked()
  br i1 %ok, label %alloc_slot, label %unlock_fail

alloc_slot:
  %slot = call i64 @net_alloc_conn()
  %got_s = icmp sge i64 %slot, 0
  br i1 %got_s, label %setup_syn, label %unlock_fail

setup_syn:
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %slot
  store i64 3, ptr %sp, align 8 ; SYN_SENT
  %rmac_p = getelementptr [8 x [6 x i8]], ptr @g_conn_rmac, i64 0, i64 %slot, i64 0
  ; Broadcast/SLIRP gateway MAC (updated from SYN+ACK source MAC on reply)
  %rm_set = call ptr @memset(ptr %rmac_p, i32 255, i64 6)
  %rip_p = getelementptr [8 x i32], ptr @g_conn_rip, i64 0, i64 %slot
  %rport_p = getelementptr [8 x i16], ptr @g_conn_rport, i64 0, i64 %slot
  %lport_p = getelementptr [8 x i16], ptr @g_conn_lport, i64 0, i64 %slot
  %ep0 = load i16, ptr @g_tcp_eph_port, align 2
  %ep1 = add i16 %ep0, 1
  %ep_lo = icmp ult i16 %ep1, 49152
  %ep_next = select i1 %ep_lo, i16 49152, i16 %ep1
  store i16 %ep_next, ptr @g_tcp_eph_port, align 2
  %rp16 = trunc i32 %port to i16
  store i32 %rip, ptr %rip_p, align 4
  store i16 %rp16, ptr %rport_p, align 2
  store i16 %ep0, ptr %lport_p, align 2
  %isn = load i32, ptr @g_tcp_isn, align 4
  %isn2 = add i32 %isn, 4096
  store i32 %isn2, ptr @g_tcp_isn, align 4
  %cseq_p = getelementptr [8 x i32], ptr @g_conn_seq, i64 0, i64 %slot
  %cack_p = getelementptr [8 x i32], ptr @g_conn_ack, i64 0, i64 %slot
  store i32 %isn, ptr %cseq_p, align 4
  store i32 0, ptr %cack_p, align 4
  %rh_p = getelementptr [8 x i64], ptr @g_conn_rx_head, i64 0, i64 %slot
  %rt_p = getelementptr [8 x i64], ptr @g_conn_rx_tail, i64 0, i64 %slot
  %rf_p = getelementptr [8 x i64], ptr @g_conn_fin, i64 0, i64 %slot
  store i64 0, ptr %rh_p, align 8
  store i64 0, ptr %rt_p, align 8
  store i64 0, ptr %rf_p, align 8
  ; Send SYN (0x02) and advance seq by 1
  call void @net_send_tcp(i64 %slot, i8 2, ptr null, i64 0)
  %seq1 = add i32 %isn, 1
  store i32 %seq1, ptr %cseq_p, align 4
  %t0 = call i64 @hal_time_ns()
  %dl = add i64 %t0, 2000000000 ; 2s connect timeout
  br label %wait_sa

wait_sa:
  call void @net_poll_locked()
  %st_now = load i64, ptr %sp, align 8
  %est = icmp eq i64 %st_now, 2
  br i1 %est, label %connected, label %chk_rst

chk_rst:
  %fin_now = load i64, ptr %rf_p, align 8
  %got_rst = icmp ne i64 %fin_now, 0
  br i1 %got_rst, label %abort_conn, label %chk_to

chk_to:
  %now = call i64 @hal_time_ns()
  %exp = icmp uge i64 %now, %dl
  br i1 %exp, label %abort_conn, label %yield_wait

yield_wait:
  call void @net_unlock()
  call void @hal_yield()
  call void @net_lock()
  br label %wait_sa

connected:
  call void @net_unlock()
  %fd64 = add i64 %slot, 1
  %fd32 = trunc i64 %fd64 to i32
  ret i32 %fd32

abort_conn:
  store i64 0, ptr %sp, align 8
  br label %unlock_fail

unlock_fail:
  call void @net_unlock()
  br label %fail

fail:
  ret i32 -1
}

; ----------------------------------------------------------------------------
; Public HAL UDP Socket API (IPv4 proto 17 over VirtIO-Net)
; ----------------------------------------------------------------------------

define i32 @hal_udp_open(i32 %port) {
entry:
  %b1 = icmp slt i32 %port, 0
  %b2 = icmp sgt i32 %port, 65535
  %bad = or i1 %b1, %b2
  br i1 %bad, label %fail, label %do_init

do_init:
  call void @net_lock()
  %ok = call i1 @vnet_init_locked()
  br i1 %ok, label %bind_p, label %unlock_fail

bind_p:
  %is0 = icmp eq i32 %port, 0
  %p32 = select i1 %is0, i32 50000, i32 %port
  %p16 = trunc i32 %p32 to i16
  store i16 %p16, ptr @g_udp_port, align 2
  store i64 0, ptr @g_udp_rx_ready, align 8
  call void @net_unlock()
  ret i32 10

unlock_fail:
  call void @net_unlock()
  br label %fail

fail:
  ret i32 -1
}

define i64 @hal_udp_send(i32 %fd, ptr %host, i64 %hlen, i32 %port, ptr %buf, i64 %len) {
entry:
  %b1 = icmp ne i32 %fd, 10
  %b2 = icmp sle i32 %port, 0
  %b3 = icmp sgt i32 %port, 65535
  %b4 = icmp slt i64 %len, 0
  %b5 = icmp sgt i64 %len, 1400
  %ba = or i1 %b1, %b2
  %bb = or i1 %b3, %b4
  %bc = or i1 %ba, %bb
  %bad = or i1 %bc, %b5
  br i1 %bad, label %fail, label %do_send

do_send:
  call void @net_lock()
  %rdy = load i64, ptr @g_vnet_ready, align 8
  %ok = icmp ne i64 %rdy, 0
  br i1 %ok, label %build, label %unlock_fail

build:
  %tx = getelementptr [1600 x i8], ptr @g_tx_frame, i64 0, i64 0
  %c1 = call ptr @memcpy(ptr %tx, ptr @g_udp_rx_mac, i64 6)
  %tx6 = getelementptr i8, ptr %tx, i64 6
  %c2 = call ptr @memcpy(ptr %tx6, ptr @g_our_mac, i64 6)
  %tx12 = getelementptr i8, ptr %tx, i64 12
  call void @put_be16(ptr %tx12, i16 2048)

  %ip = getelementptr i8, ptr %tx, i64 14
  store i8 69, ptr %ip, align 1
  %ip1 = getelementptr i8, ptr %ip, i64 1
  store i8 0, ptr %ip1, align 1
  %udp_len = add i64 8, %len
  %ip_tot = add i64 20, %udp_len
  %ip_tot16 = trunc i64 %ip_tot to i16
  %ip2 = getelementptr i8, ptr %ip, i64 2
  call void @put_be16(ptr %ip2, i16 %ip_tot16)
  %id = load i16, ptr @g_ip_id, align 2
  %id2 = add i16 %id, 1
  store i16 %id2, ptr @g_ip_id, align 2
  %ip4 = getelementptr i8, ptr %ip, i64 4
  call void @put_be16(ptr %ip4, i16 %id)
  %ip6 = getelementptr i8, ptr %ip, i64 6
  call void @put_be16(ptr %ip6, i16 16384)
  %ip8 = getelementptr i8, ptr %ip, i64 8
  store i8 64, ptr %ip8, align 1
  %ip9 = getelementptr i8, ptr %ip, i64 9
  store i8 17, ptr %ip9, align 1 ; Proto = UDP (17)
  %ip10 = getelementptr i8, ptr %ip, i64 10
  call void @put_be16(ptr %ip10, i16 0)
  %ip12 = getelementptr i8, ptr %ip, i64 12
  call void @put_be32(ptr %ip12, i32 167772687) ; 10.0.2.15
  %dip_v = load i32, ptr @g_udp_rx_ip, align 4
  %dip_nz = icmp ne i32 %dip_v, 0
  %dip = select i1 %dip_nz, i32 %dip_v, i32 167772674 ; 10.0.2.2 gateway fallback
  %ip16 = getelementptr i8, ptr %ip, i64 16
  call void @put_be32(ptr %ip16, i32 %dip)
  %ip_sum = call i64 @cksum_add(ptr %ip, i64 20, i64 0)
  %ip_ck = call i16 @cksum_fold(i64 %ip_sum)
  call void @put_be16(ptr %ip10, i16 %ip_ck)

  %udp = getelementptr i8, ptr %tx, i64 34
  %sport = load i16, ptr @g_udp_port, align 2
  %dport = trunc i32 %port to i16
  %ulen16 = trunc i64 %udp_len to i16
  call void @put_be16(ptr %udp, i16 %sport)
  %u2 = getelementptr i8, ptr %udp, i64 2
  call void @put_be16(ptr %u2, i16 %dport)
  %u4 = getelementptr i8, ptr %udp, i64 4
  call void @put_be16(ptr %u4, i16 %ulen16)
  %u6 = getelementptr i8, ptr %udp, i64 6
  call void @put_be16(ptr %u6, i16 0) ; optional UDP cksum = 0
  %has_d = icmp sgt i64 %len, 0
  br i1 %has_d, label %cp_d, label %tx_now

cp_d:
  %u8 = getelementptr i8, ptr %udp, i64 8
  %mc = call ptr @memcpy(ptr %u8, ptr %buf, i64 %len)
  br label %tx_now

tx_now:
  %flen = add i64 14, %ip_tot
  call void @vnet_send_eth(ptr %tx, i64 %flen)
  call void @net_unlock()
  ret i64 %len

unlock_fail:
  call void @net_unlock()
  br label %fail

fail:
  ret i64 -1
}

define i64 @hal_udp_recv(i32 %fd, ptr %buf, i64 %len, ptr %out_ip, ptr %out_port, i32 %timeout_ms) {
entry:
  %b1 = icmp ne i32 %fd, 10
  %b2 = icmp eq ptr %buf, null
  %b3 = icmp sle i64 %len, 0
  %ba = or i1 %b1, %b2
  %bad = or i1 %ba, %b3
  br i1 %bad, label %fail, label %start

start:
  %t0 = call i64 @hal_time_ns()
  %to64 = sext i32 %timeout_ms to i64
  %to_ns = mul i64 %to64, 1000000
  %deadline = add i64 %t0, %to_ns
  br label %loop

loop:
  call void @net_lock()
  call void @net_poll_locked()
  %rdy = load i64, ptr @g_udp_rx_ready, align 8
  %has = icmp ne i64 %rdy, 0
  br i1 %has, label %take, label %chk_time

take:
  %rlen = load i64, ptr @g_udp_rx_len, align 8
  %gt = icmp sgt i64 %rlen, %len
  %n = select i1 %gt, i64 %len, i64 %rlen
  %mc = call ptr @memcpy(ptr %buf, ptr @g_udp_rx_buf, i64 %n)
  %rip = load i32, ptr @g_udp_rx_ip, align 4
  %rp16 = load i16, ptr @g_udp_rx_port, align 2
  %rp32 = zext i16 %rp16 to i32
  store i64 0, ptr @g_udp_rx_ready, align 8
  call void @net_unlock()
  %has_ip = icmp ne ptr %out_ip, null
  br i1 %has_ip, label %st_ip, label %chk_pt

st_ip:
  store i32 %rip, ptr %out_ip, align 4
  br label %chk_pt

chk_pt:
  %has_pt = icmp ne ptr %out_port, null
  br i1 %has_pt, label %st_pt, label %done

st_pt:
  store i32 %rp32, ptr %out_port, align 4
  br label %done

done:
  ret i64 %n

chk_time:
  call void @net_unlock()
  %imm = icmp eq i32 %timeout_ms, 0
  br i1 %imm, label %timeout, label %chk_inf

chk_inf:
  %inf = icmp slt i32 %timeout_ms, 0
  br i1 %inf, label %y_loop, label %chk_dead

chk_dead:
  %now = call i64 @hal_time_ns()
  %exp = icmp uge i64 %now, %deadline
  br i1 %exp, label %timeout, label %y_loop

y_loop:
  call void @hal_yield()
  br label %loop

timeout:
  ret i64 -2

fail:
  ret i64 -1
}

define void @hal_udp_close(i32 %fd) {
entry:
  %ok = icmp eq i32 %fd, 10
  br i1 %ok, label %do_c, label %done

do_c:
  call void @net_lock()
  store i16 0, ptr @g_udp_port, align 2
  store i64 0, ptr @g_udp_rx_ready, align 8
  call void @net_unlock()
  br label %done

done:
  ret void
}

; TCP TX retransmission check (retransmit unacked segment after 200ms)
define internal void @net_check_retx_locked() {
entry:
  %now = call i64 @hal_time_ns()
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %cont ]
  %more = icmp slt i64 %i, 8
  br i1 %more, label %body, label %done

body:
  %sp = getelementptr [8 x i64], ptr @g_conn_state, i64 0, i64 %i
  %st = load i64, ptr %sp, align 8
  %rlen_p = getelementptr [8 x i64], ptr @g_conn_retx_len, i64 0, i64 %i
  %rlen = load i64, ptr %rlen_p, align 8
  %act = icmp ne i64 %st, 0
  %has = icmp sgt i64 %rlen, 0
  %chk = and i1 %act, %has
  br i1 %chk, label %chk_age, label %cont

chk_age:
  %rts_p = getelementptr [8 x i64], ptr @g_conn_retx_ts, i64 0, i64 %i
  %rts = load i64, ptr %rts_p, align 8
  %age = sub i64 %now, %rts
  %expired = icmp uge i64 %age, 200000000
  br i1 %expired, label %do_retx, label %cont

do_retx:
  store i64 %now, ptr %rts_p, align 8
  %seq_p = getelementptr [8 x i32], ptr @g_conn_seq, i64 0, i64 %i
  %saved_seq = load i32, ptr %seq_p, align 4
  %rseq_p = getelementptr [8 x i32], ptr @g_conn_retx_seq, i64 0, i64 %i
  %rseq = load i32, ptr %rseq_p, align 4
  %rflg_p = getelementptr [8 x i8], ptr @g_conn_retx_flags, i64 0, i64 %i
  %rflg = load i8, ptr %rflg_p, align 1
  %rbuf = getelementptr [8 x [1500 x i8]], ptr @g_conn_retx_buf, i64 0, i64 %i, i64 0
  store i32 %rseq, ptr %seq_p, align 4
  call void @net_send_tcp(i64 %i, i8 %rflg, ptr %rbuf, i64 %rlen)
  store i32 %saved_seq, ptr %seq_p, align 4
  br label %cont

cont:
  %inext = add i64 %i, 1
  br label %loop

done:
  ret void
}

; DHCP Client (UDP 68->67 DISCOVER/OFFER) & DNS A-Record Resolver Helper
define void @vnet_dhcp_acquire() {
entry:
  call void @net_lock()
  %ok = call i1 @vnet_init_locked()
  br i1 %ok, label %send_disc, label %unlock_done

send_disc:
  store i64 0, ptr @g_dhcp_state, align 8
  %tx = getelementptr [1600 x i8], ptr @g_tx_frame, i64 0, i64 0
  %z = call ptr @memset(ptr %tx, i32 0, i64 300)
  %bcast = call ptr @memset(ptr %tx, i32 255, i64 6)
  %tx6 = getelementptr i8, ptr %tx, i64 6
  %c1 = call ptr @memcpy(ptr %tx6, ptr @g_our_mac, i64 6)
  %tx12 = getelementptr i8, ptr %tx, i64 12
  call void @put_be16(ptr %tx12, i16 2048)
  %ip = getelementptr i8, ptr %tx, i64 14
  store i8 69, ptr %ip, align 1
  %ip2 = getelementptr i8, ptr %ip, i64 2
  call void @put_be16(ptr %ip2, i16 276)
  %ip8 = getelementptr i8, ptr %ip, i64 8
  store i8 64, ptr %ip8, align 1
  %ip9 = getelementptr i8, ptr %ip, i64 9
  store i8 17, ptr %ip9, align 1
  %ip16 = getelementptr i8, ptr %ip, i64 16
  call void @put_be32(ptr %ip16, i32 -1)
  %ip10 = getelementptr i8, ptr %ip, i64 10
  %isum = call i64 @cksum_add(ptr %ip, i64 20, i64 0)
  %ick = call i16 @cksum_fold(i64 %isum)
  call void @put_be16(ptr %ip10, i16 %ick)
  %udp = getelementptr i8, ptr %tx, i64 34
  call void @put_be16(ptr %udp, i16 68)
  %u2 = getelementptr i8, ptr %udp, i64 2
  call void @put_be16(ptr %u2, i16 67)
  %u4 = getelementptr i8, ptr %udp, i64 4
  call void @put_be16(ptr %u4, i16 256)
  %dp = getelementptr i8, ptr %tx, i64 42
  store i8 1, ptr %dp, align 1
  %dp1 = getelementptr i8, ptr %dp, i64 1
  store i8 1, ptr %dp1, align 1
  %dp2 = getelementptr i8, ptr %dp, i64 2
  store i8 6, ptr %dp2, align 1
  %dp4 = getelementptr i8, ptr %dp, i64 4
  call void @put_be32(ptr %dp4, i32 1480740097)
  %dp28 = getelementptr i8, ptr %dp, i64 28
  %cm = call ptr @memcpy(ptr %dp28, ptr @g_our_mac, i64 6)
  %dp236 = getelementptr i8, ptr %dp, i64 236
  call void @put_be32(ptr %dp236, i32 1669485411)
  %dp240 = getelementptr i8, ptr %dp, i64 240
  store i8 53, ptr %dp240, align 1
  %dp241 = getelementptr i8, ptr %dp, i64 241
  store i8 1, ptr %dp241, align 1
  %dp242 = getelementptr i8, ptr %dp, i64 242
  store i8 1, ptr %dp242, align 1
  %dp243 = getelementptr i8, ptr %dp, i64 243
  store i8 -1, ptr %dp243, align 1
  call void @vnet_send_eth(ptr %tx, i64 290)

  %t0 = call i64 @hal_time_ns()
  %dl = add i64 %t0, 50000000
  br label %wait_offer

wait_offer:
  call void @net_poll_locked()
  %st = load i64, ptr @g_dhcp_state, align 8
  %got = icmp sge i64 %st, 1
  br i1 %got, label %got_offer, label %chk_to

chk_to:
  %now = call i64 @hal_time_ns()
  %exp = icmp uge i64 %now, %dl
  br i1 %exp, label %unlock_done, label %wait_offer

got_offer:
  %off_ip = load i32, ptr @g_dhcp_offered_ip, align 4
  store i32 %off_ip, ptr @g_our_ip, align 4
  br label %unlock_done

unlock_done:
  call void @net_unlock()
  ret void
}

define i32 @vnet_dns_resolve(ptr %name, i64 %len) {
entry:
  %b1 = icmp eq ptr %name, null
  %b2 = icmp sle i64 %len, 0
  %b3 = icmp sgt i64 %len, 200
  %ba = or i1 %b1, %b2
  %bad = or i1 %ba, %b3
  br i1 %bad, label %ret0, label %do_q

do_q:
  call void @net_lock()
  %ok = call i1 @vnet_init_locked()
  br i1 %ok, label %build, label %unlock0

build:
  store i64 0, ptr @g_dns_ready, align 8
  store i32 0, ptr @g_dns_result_ip, align 4
  %tx = getelementptr [1600 x i8], ptr @g_tx_frame, i64 0, i64 0
  %z = call ptr @memset(ptr %tx, i32 0, i64 300)
  %bc = call ptr @memset(ptr %tx, i32 255, i64 6)
  %tx6 = getelementptr i8, ptr %tx, i64 6
  %c1 = call ptr @memcpy(ptr %tx6, ptr @g_our_mac, i64 6)
  %tx12 = getelementptr i8, ptr %tx, i64 12
  call void @put_be16(ptr %tx12, i16 2048)
  %dns = getelementptr i8, ptr %tx, i64 42
  call void @put_be16(ptr %dns, i16 4660)
  %d2 = getelementptr i8, ptr %dns, i64 2
  call void @put_be16(ptr %d2, i16 256)
  %d4 = getelementptr i8, ptr %dns, i64 4
  call void @put_be16(ptr %d4, i16 1)
  %qlen = add i64 %len, 2
  %d12 = getelementptr i8, ptr %dns, i64 12
  %l8 = trunc i64 %len to i8
  store i8 %l8, ptr %d12, align 1
  %d13 = getelementptr i8, ptr %dns, i64 13
  %cm = call ptr @memcpy(ptr %d13, ptr %name, i64 %len)
  %qend = add i64 12, %qlen
  %qt = getelementptr i8, ptr %dns, i64 %qend
  call void @put_be16(ptr %qt, i16 1)
  %qc = getelementptr i8, ptr %qt, i64 2
  call void @put_be16(ptr %qc, i16 1)
  %dns_len = add i64 %qend, 4
  %udp_len = add i64 8, %dns_len
  %ip_len = add i64 20, %udp_len

  %ip = getelementptr i8, ptr %tx, i64 14
  store i8 69, ptr %ip, align 1
  %ip2 = getelementptr i8, ptr %ip, i64 2
  %ip_len16 = trunc i64 %ip_len to i16
  call void @put_be16(ptr %ip2, i16 %ip_len16)
  %ip8 = getelementptr i8, ptr %ip, i64 8
  store i8 64, ptr %ip8, align 1
  %ip9 = getelementptr i8, ptr %ip, i64 9
  store i8 17, ptr %ip9, align 1
  %ip12 = getelementptr i8, ptr %ip, i64 12
  %our_ip = load i32, ptr @g_our_ip, align 4
  call void @put_be32(ptr %ip12, i32 %our_ip)
  %ip16 = getelementptr i8, ptr %ip, i64 16
  call void @put_be32(ptr %ip16, i32 167772675)
  %ip10 = getelementptr i8, ptr %ip, i64 10
  %isum = call i64 @cksum_add(ptr %ip, i64 20, i64 0)
  %ick = call i16 @cksum_fold(i64 %isum)
  call void @put_be16(ptr %ip10, i16 %ick)

  %udp = getelementptr i8, ptr %tx, i64 34
  call void @put_be16(ptr %udp, i16 -12483)
  %u2 = getelementptr i8, ptr %udp, i64 2
  call void @put_be16(ptr %u2, i16 53)
  %u4 = getelementptr i8, ptr %udp, i64 4
  %ulen16 = trunc i64 %udp_len to i16
  call void @put_be16(ptr %u4, i16 %ulen16)
  %flen = add i64 14, %ip_len
  call void @vnet_send_eth(ptr %tx, i64 %flen)

  %t0 = call i64 @hal_time_ns()
  %dl = add i64 %t0, 100000000
  br label %wait_dns

wait_dns:
  call void @net_poll_locked()
  %drdy = load i64, ptr @g_dns_ready, align 8
  %got = icmp ne i64 %drdy, 0
  br i1 %got, label %got_dns, label %chk_dto

chk_dto:
  %now = call i64 @hal_time_ns()
  %exp = icmp uge i64 %now, %dl
  br i1 %exp, label %unlock0, label %wait_dns

got_dns:
  %res = load i32, ptr @g_dns_result_ip, align 4
  call void @net_unlock()
  ret i32 %res

unlock0:
  call void @net_unlock()
  br label %ret0

ret0:
  ret i32 0
}

; VirtIO-Net-backed kqueue event poller for bare-metal ARM64 unikernel
define i32 @hal_kq_create() {
entry:
  ret i32 1
}

define i32 @hal_kq_watch_read(i32 %kq, i32 %fd, i64 %udata) {
entry:
  call void @net_lock()
  br label %find_existing

find_existing:
  %i = phi i64 [ 0, %entry ], [ %i1, %fe_next ]
  %c = icmp slt i64 %i, 16
  br i1 %c, label %fe_body, label %find_free

fe_body:
  %ap = getelementptr [16 x i64], ptr @g_kq_active, i64 0, i64 %i
  %av = load i64, ptr %ap, align 8
  %act = icmp ne i64 %av, 0
  br i1 %act, label %fe_chk_fd, label %fe_next

fe_chk_fd:
  %fp = getelementptr [16 x i32], ptr @g_kq_fds, i64 0, i64 %i
  %fv = load i32, ptr %fp, align 4
  %eq = icmp eq i32 %fv, %fd
  br i1 %eq, label %update_slot, label %fe_next

fe_next:
  %i1 = add i64 %i, 1
  br label %find_existing

find_free:
  %j = phi i64 [ 0, %find_existing ], [ %j1, %ff_next ]
  %jc = icmp slt i64 %j, 16
  br i1 %jc, label %ff_body, label %full

ff_body:
  %jap = getelementptr [16 x i64], ptr @g_kq_active, i64 0, i64 %j
  %jav = load i64, ptr %jap, align 8
  %free = icmp eq i64 %jav, 0
  br i1 %free, label %store_slot, label %ff_next

ff_next:
  %j1 = add i64 %j, 1
  br label %find_free

update_slot:
  %up = getelementptr [16 x i64], ptr @g_kq_udata, i64 0, i64 %i
  store i64 %udata, ptr %up, align 8
  call void @net_unlock()
  ret i32 0

store_slot:
  %sfp = getelementptr [16 x i32], ptr @g_kq_fds, i64 0, i64 %j
  %sup = getelementptr [16 x i64], ptr @g_kq_udata, i64 0, i64 %j
  store i32 %fd, ptr %sfp, align 4
  store i64 %udata, ptr %sup, align 8
  store i64 1, ptr %jap, align 8
  call void @net_unlock()
  ret i32 0

full:
  call void @net_unlock()
  ret i32 -1
}

define i32 @hal_kq_unwatch(i32 %kq, i32 %fd) {
entry:
  call void @net_lock()
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i1, %next ]
  %c = icmp slt i64 %i, 16
  br i1 %c, label %body, label %done

body:
  %ap = getelementptr [16 x i64], ptr @g_kq_active, i64 0, i64 %i
  %av = load i64, ptr %ap, align 8
  %act = icmp ne i64 %av, 0
  br i1 %act, label %chk_fd, label %next

chk_fd:
  %fp = getelementptr [16 x i32], ptr @g_kq_fds, i64 0, i64 %i
  %fv = load i32, ptr %fp, align 4
  %eq = icmp eq i32 %fv, %fd
  br i1 %eq, label %clear, label %next

clear:
  store i64 0, ptr %ap, align 8
  br label %next

next:
  %i1 = add i64 %i, 1
  br label %loop

done:
  call void @net_unlock()
  ret i32 0
}

define i64 @hal_kq_poll(i32 %kq, ptr %out_fds, ptr %out_udata, i64 %max_ev, i32 %timeout_ms) {
entry:
  %bad = icmp sle i64 %max_ev, 0
  br i1 %bad, label %ret0, label %start

start:
  %t0 = call i64 @hal_time_ns()
  %to64 = sext i32 %timeout_ms to i64
  %has_to = icmp sgt i64 %to64, 0
  %to_ns = mul i64 %to64, 1000000
  %dl = add i64 %t0, %to_ns
  br label %poll_round

poll_round:
  call void @net_lock()
  call void @net_poll_locked()
  br label %scan

scan:
  %i = phi i64 [ 0, %poll_round ], [ %i1, %scan_next ]
  %cnt = phi i64 [ 0, %poll_round ], [ %cnt_next, %scan_next ]
  %more_i = icmp slt i64 %i, 16
  %more_c = icmp slt i64 %cnt, %max_ev
  %go = and i1 %more_i, %more_c
  br i1 %go, label %scan_body, label %scan_done

scan_body:
  %ap = getelementptr [16 x i64], ptr @g_kq_active, i64 0, i64 %i
  %av = load i64, ptr %ap, align 8
  %act = icmp ne i64 %av, 0
  br i1 %act, label %chk_ready, label %scan_skip

chk_ready:
  %fp = getelementptr [16 x i32], ptr @g_kq_fds, i64 0, i64 %i
  %fd = load i32, ptr %fp, align 4
  %is_listen = icmp eq i32 %fd, 0
  br i1 %is_listen, label %chk_listen, label %chk_tcp

chk_listen:
  %ls = call i64 @find_unaccepted_locked()
  %l_rdy = icmp sge i64 %ls, 0
  br i1 %l_rdy, label %emit_ev, label %scan_skip

chk_tcp:
  %ge1 = icmp sge i32 %fd, 1
  %le8 = icmp sle i32 %fd, 8
  %is_t = and i1 %ge1, %le8
  br i1 %is_t, label %chk_tcp_buf, label %chk_udp

chk_tcp_buf:
  %fd64 = zext i32 %fd to i64
  %slot = sub i64 %fd64, 1
  %rhp = getelementptr [8 x i64], ptr @g_conn_rx_head, i64 0, i64 %slot
  %rtp = getelementptr [8 x i64], ptr @g_conn_rx_tail, i64 0, i64 %slot
  %rfp = getelementptr [8 x i64], ptr @g_conn_fin, i64 0, i64 %slot
  %rh = load i64, ptr %rhp, align 8
  %rt = load i64, ptr %rtp, align 8
  %rf = load i64, ptr %rfp, align 8
  %has_d = icmp slt i64 %rh, %rt
  %has_f = icmp ne i64 %rf, 0
  %t_rdy = or i1 %has_d, %has_f
  br i1 %t_rdy, label %emit_ev, label %scan_skip

chk_udp:
  %is_u = icmp eq i32 %fd, 10
  br i1 %is_u, label %chk_udp_rdy, label %scan_skip

chk_udp_rdy:
  %ur = load i64, ptr @g_udp_rx_ready, align 8
  %u_rdy = icmp ne i64 %ur, 0
  br i1 %u_rdy, label %emit_ev, label %scan_skip

emit_ev:
  %up = getelementptr [16 x i64], ptr @g_kq_udata, i64 0, i64 %i
  %ud = load i64, ptr %up, align 8
  %ofp = getelementptr i32, ptr %out_fds, i64 %cnt
  %oup = getelementptr i64, ptr %out_udata, i64 %cnt
  store i32 %fd, ptr %ofp, align 4
  store i64 %ud, ptr %oup, align 8
  %cnt1 = add i64 %cnt, 1
  br label %scan_next

scan_skip:
  br label %scan_next

scan_next:
  %cnt_next = phi i64 [ %cnt1, %emit_ev ], [ %cnt, %scan_skip ]
  %i1 = add i64 %i, 1
  br label %scan

scan_done:
  call void @net_unlock()
  %got_any = icmp sgt i64 %cnt, 0
  br i1 %got_any, label %ret_cnt, label %chk_wait

chk_wait:
  br i1 %has_to, label %chk_exp, label %ret0

chk_exp:
  %now = call i64 @hal_time_ns()
  %exp = icmp uge i64 %now, %dl
  br i1 %exp, label %ret0, label %do_yield

do_yield:
  call void @hal_yield()
  br label %poll_round

ret_cnt:
  ret i64 %cnt

ret0:
  ret i64 0
}

define ptr @hal_dlopen(ptr %path, i64 %len) {
entry:
  ret ptr null
}

define ptr @hal_dlsym(ptr %handle, ptr %sym, i64 %len) {
entry:
  ret ptr null
}
