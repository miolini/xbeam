; =============================================================================
; ir/core/crypto.ll — Pure LLVM 23 IR Cryptography
;   FIPS 180-4 SHA-256 & SHA-512
;   RFC 2104   HMAC (SHA-1, SHA-256, SHA-512)
;   FIPS 197   AES-128 / AES-192 / AES-256 (CTR & CBC modes)
; Target-independent (no target triple / datalayout), opaque pointers only.
; =============================================================================

; -----------------------------------------------------------------------------
; Constants: SHA-256 Round Constants (FIPS 180-4)
; -----------------------------------------------------------------------------
@.sha256_k = private unnamed_addr constant [64 x i32] [
  i32 1116352408, i32 1899447441, i32 -1245643825, i32 -373957723,
  i32 961987163,  i32 1508970993, i32 -1841331548, i32 -1424204075,
  i32 -670586216, i32 310598401,  i32 607225278,   i32 1426881987,
  i32 1925078388, i32 -2132889090, i32 -1680079193, i32 -1046744716,
  i32 -459576895, i32 -272742522, i32 264347078,   i32 604807628,
  i32 770255983,  i32 1249150122, i32 1555081692,  i32 1996064986,
  i32 -1740746414, i32 -1473132947, i32 -1341970488, i32 -1084653625,
  i32 -958395405, i32 -710438585, i32 113926993,   i32 338241895,
  i32 666307205,  i32 773529912,  i32 1294757372,  i32 1396182291,
  i32 1695183700, i32 1986661051, i32 -2117940946, i32 -1838011259,
  i32 -1564481375, i32 -1474664885, i32 -1035236496, i32 -949202525,
  i32 -778901479, i32 -694614492, i32 -200395387,  i32 275423344,
  i32 430227734,  i32 506948616,  i32 659060556,   i32 883997877,
  i32 958139571,  i32 1322822218, i32 1537002063,  i32 1747873779,
  i32 1955562222, i32 2024104815, i32 -2067236844, i32 -1933114872,
  i32 -1866530822, i32 -1538233109, i32 -1090935817, i32 -965641998
]

; -----------------------------------------------------------------------------
; Constants: SHA-512 Round Constants (FIPS 180-4)
; -----------------------------------------------------------------------------
@.sha512_k = private unnamed_addr constant [80 x i64] [
  i64 4794697086780616226, i64 8158064640168781261,
  i64 -5349999486874862801, i64 -1606136188198331460,
  i64 4131703408338449720, i64 6480981068601479193,
  i64 -7908458776815382629, i64 -6116909921290321640,
  i64 -2880145864133508542, i64 1334009975649890238,
  i64 2608012711638119052, i64 6128411473006802146,
  i64 8268148722764581231, i64 -9160688886553864527,
  i64 -7215885187991268811, i64 -4495734319001033068,
  i64 -1973867731355612462, i64 -1171420211273849373,
  i64 1135362057144423861, i64 2597628984639134821,
  i64 3308224258029322869, i64 5365058923640841347,
  i64 6679025012923562964, i64 8573033837759648693,
  i64 -7476448914759557205, i64 -6327057829258317296,
  i64 -5763719355590565569, i64 -4658551843659510044,
  i64 -4116276920077217854, i64 -3051310485924567259,
  i64 489312712824947311, i64 1452737877330783856,
  i64 2861767655752347644, i64 3322285676063803686,
  i64 5560940570517711597, i64 5996557281743188959,
  i64 7280758554555802590, i64 8532644243296465576,
  i64 -9096487096722542874, i64 -7894198246740708037,
  i64 -6719396339535248540, i64 -6333637450476146687,
  i64 -4446306890439682159, i64 -4076793802049405392,
  i64 -3345356375505022440, i64 -2983346525034927856,
  i64 -860691631967231958, i64 1182934255886127544,
  i64 1847814050463011016, i64 2177327727835720531,
  i64 2830643537854262169, i64 3796741975233480872,
  i64 4115178125766777443, i64 5681478168544905931,
  i64 6601373596472566643, i64 7507060721942968483,
  i64 8399075790359081724, i64 8693463985226723168,
  i64 -8878714635349349518, i64 -8302665154208450068,
  i64 -8016688836872298968, i64 -6606660893046293015,
  i64 -4685533653050689259, i64 -4147400797238176981,
  i64 -3880063495543823972, i64 -3348786107499101689,
  i64 -1523767162380948706, i64 -757361751448694408,
  i64 500013540394364858, i64 748580250866718886,
  i64 1242879168328830382, i64 1977374033974150939,
  i64 2944078676154940804, i64 3659926193048069267,
  i64 4368137639120453308, i64 4836135668995329356,
  i64 5532061633213252278, i64 6448918945643986474,
  i64 6902733635092675308, i64 7801388544844847127
]

; -----------------------------------------------------------------------------
; Constants: FIPS 197 AES S-Box, Inverse S-Box, and Rcon
; -----------------------------------------------------------------------------
@.aes_sbox = private unnamed_addr constant [256 x i8] [
  i8 99,  i8 124, i8 119, i8 123, i8 -14, i8 107, i8 111, i8 -59,
  i8 48,  i8 1,   i8 103, i8 43,  i8 -2,  i8 -41, i8 -85, i8 118,
  i8 -54, i8 -126, i8 -55, i8 125, i8 -6,  i8 89,  i8 71,  i8 -16,
  i8 -83, i8 -44, i8 -94, i8 -81, i8 -100, i8 -92, i8 114, i8 -64,
  i8 -73, i8 -3,  i8 -109, i8 38,  i8 54,  i8 63,  i8 -9,  i8 -52,
  i8 52,  i8 -91, i8 -27, i8 -15, i8 113, i8 -40, i8 49,  i8 21,
  i8 4,   i8 -57, i8 35,  i8 -61, i8 24,  i8 -106, i8 5,   i8 -102,
  i8 7,   i8 18,  i8 -128, i8 -30, i8 -21, i8 39,  i8 -78, i8 117,
  i8 9,   i8 -125, i8 44,  i8 26,  i8 27,  i8 110, i8 90,  i8 -96,
  i8 82,  i8 59,  i8 -42, i8 -77, i8 41,  i8 -29, i8 47,  i8 -124,
  i8 83,  i8 -47, i8 0,   i8 -19, i8 32,  i8 -4,  i8 -79, i8 91,
  i8 106, i8 -53, i8 -66, i8 57,  i8 74,  i8 76,  i8 88,  i8 -49,
  i8 -48, i8 -17, i8 -86, i8 -5,  i8 67,  i8 77,  i8 51,  i8 -123,
  i8 69,  i8 -7,  i8 2,   i8 127, i8 80,  i8 60,  i8 -97, i8 -88,
  i8 81,  i8 -93, i8 64,  i8 -113, i8 -110, i8 -99, i8 56,  i8 -11,
  i8 -68, i8 -74, i8 -38, i8 33,  i8 16,  i8 -1,  i8 -13, i8 -46,
  i8 -51, i8 12,  i8 19,  i8 -20, i8 95,  i8 -105, i8 68,  i8 23,
  i8 -60, i8 -89, i8 126, i8 61,  i8 100, i8 93,  i8 25,  i8 115,
  i8 96,  i8 -127, i8 79,  i8 -36, i8 34,  i8 42,  i8 -112, i8 -120,
  i8 70,  i8 -18, i8 -72, i8 20,  i8 -34, i8 94,  i8 11,  i8 -37,
  i8 -32, i8 50,  i8 58,  i8 10,  i8 73,  i8 6,   i8 36,  i8 92,
  i8 -62, i8 -45, i8 -84, i8 98,  i8 -111, i8 -107, i8 -28, i8 121,
  i8 -25, i8 -56, i8 55,  i8 109, i8 -115, i8 -43, i8 78,  i8 -87,
  i8 108, i8 86,  i8 -12, i8 -22, i8 101, i8 122, i8 -82, i8 8,
  i8 -70, i8 120, i8 37,  i8 46,  i8 28,  i8 -90, i8 -76, i8 -58,
  i8 -24, i8 -35, i8 116, i8 31,  i8 75,  i8 -67, i8 -117, i8 -118,
  i8 112, i8 62,  i8 -75, i8 102, i8 72,  i8 3,   i8 -10, i8 14,
  i8 97,  i8 53,  i8 87,  i8 -71, i8 -122, i8 -63, i8 29,  i8 -98,
  i8 -31, i8 -8,  i8 -104, i8 17,  i8 105, i8 -39, i8 -114, i8 -108,
  i8 -101, i8 30,  i8 -121, i8 -23, i8 -50, i8 85,  i8 40,  i8 -33,
  i8 -116, i8 -95, i8 -119, i8 13,  i8 -65, i8 -26, i8 66,  i8 104,
  i8 65,  i8 -103, i8 45,  i8 15,  i8 -80, i8 84,  i8 -69, i8 22
]

@.aes_inv_sbox = private unnamed_addr constant [256 x i8] [
  i8 82,  i8 9,   i8 106, i8 -43, i8 48,  i8 54,  i8 -91, i8 56,
  i8 -65, i8 64,  i8 -93, i8 -98, i8 -127, i8 -13, i8 -41, i8 -5,
  i8 124, i8 -29, i8 57,  i8 -126, i8 -101, i8 47,  i8 -1,  i8 -121,
  i8 52,  i8 -114, i8 67,  i8 68,  i8 -60, i8 -34, i8 -23, i8 -53,
  i8 84,  i8 123, i8 -108, i8 50,  i8 -90, i8 -62, i8 35,  i8 61,
  i8 -18, i8 76,  i8 -107, i8 11,  i8 66,  i8 -6,  i8 -61, i8 78,
  i8 8,   i8 46,  i8 -95, i8 102, i8 40,  i8 -39, i8 36,  i8 -78,
  i8 118, i8 91,  i8 -94, i8 73,  i8 109, i8 -117, i8 -47, i8 37,
  i8 114, i8 -8,  i8 -10, i8 100, i8 -122, i8 104, i8 -104, i8 22,
  i8 -44, i8 -92, i8 92,  i8 -52, i8 93,  i8 101, i8 -74, i8 -110,
  i8 108, i8 112, i8 72,  i8 80,  i8 -3,  i8 -19, i8 -71, i8 -38,
  i8 94,  i8 21,  i8 70,  i8 87,  i8 -89, i8 -115, i8 -99, i8 -124,
  i8 -112, i8 -40, i8 -85, i8 0,   i8 -116, i8 -68, i8 -45, i8 10,
  i8 -9,  i8 -28, i8 88,  i8 5,   i8 -72, i8 -77, i8 69,  i8 6,
  i8 -48, i8 44,  i8 30,  i8 -113, i8 -54, i8 63,  i8 15,  i8 2,
  i8 -63, i8 -81, i8 -67, i8 3,   i8 1,   i8 19,  i8 -118, i8 107,
  i8 58,  i8 -111, i8 17,  i8 65,  i8 79,  i8 103, i8 -36, i8 -22,
  i8 -105, i8 -14, i8 -49, i8 -50, i8 -16, i8 -76, i8 -26, i8 115,
  i8 -106, i8 -84, i8 116, i8 34,  i8 -25, i8 -83, i8 53,  i8 -123,
  i8 -30, i8 -7,  i8 55,  i8 -24, i8 28,  i8 117, i8 -33, i8 110,
  i8 71,  i8 -15, i8 26,  i8 113, i8 29,  i8 41,  i8 -59, i8 -119,
  i8 111, i8 -73, i8 98,  i8 14,  i8 -86, i8 24,  i8 -66, i8 27,
  i8 -4,  i8 86,  i8 62,  i8 75,  i8 -58, i8 -46, i8 121, i8 32,
  i8 -102, i8 -37, i8 -64, i8 -2,  i8 120, i8 -51, i8 90,  i8 -12,
  i8 31,  i8 -35, i8 -88, i8 51,  i8 -120, i8 7,   i8 -57, i8 49,
  i8 -79, i8 18,  i8 16,  i8 89,  i8 39,  i8 -128, i8 -20, i8 95,
  i8 96,  i8 81,  i8 127, i8 -87, i8 25,  i8 -75, i8 74,  i8 13,
  i8 45,  i8 -27, i8 122, i8 -97, i8 -109, i8 -55, i8 -100, i8 -17,
  i8 -96, i8 -32, i8 59,  i8 77,  i8 -82, i8 42,  i8 -11, i8 -80,
  i8 -56, i8 -21, i8 -69, i8 60,  i8 -125, i8 83,  i8 -103, i8 97,
  i8 23,  i8 43,  i8 4,   i8 126, i8 -70, i8 119, i8 -42, i8 38,
  i8 -31, i8 105, i8 20,  i8 99,  i8 85,  i8 33,  i8 12,  i8 125
]

@.aes_rcon = private unnamed_addr constant [10 x i8] [
  i8 1, i8 2, i8 4, i8 8, i8 16, i8 32, i8 64, i8 -128, i8 27, i8 54
]

; =============================================================================
; Internal Byte Helpers (self-contained, zero external deps)
; =============================================================================

define internal void @cr_zero(ptr %dst, i64 %n) {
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

define internal void @cr_copy(ptr %dst, ptr %src, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, %n
  br i1 %c, label %body, label %done
body:
  %sp = getelementptr i8, ptr %src, i64 %i
  %v = load i8, ptr %sp
  %dp = getelementptr i8, ptr %dst, i64 %i
  store i8 %v, ptr %dp
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

define internal i32 @cr_load_be32(ptr %p) {
entry:
  %p0 = getelementptr i8, ptr %p, i64 0
  %p1 = getelementptr i8, ptr %p, i64 1
  %p2 = getelementptr i8, ptr %p, i64 2
  %p3 = getelementptr i8, ptr %p, i64 3
  %b0 = load i8, ptr %p0
  %b1 = load i8, ptr %p1
  %b2 = load i8, ptr %p2
  %b3 = load i8, ptr %p3
  %z0 = zext i8 %b0 to i32
  %z1 = zext i8 %b1 to i32
  %z2 = zext i8 %b2 to i32
  %z3 = zext i8 %b3 to i32
  %s0 = shl i32 %z0, 24
  %s1 = shl i32 %z1, 16
  %s2 = shl i32 %z2, 8
  %r0 = or i32 %s0, %s1
  %r1 = or i32 %r0, %s2
  %r2 = or i32 %r1, %z3
  ret i32 %r2
}

define internal void @cr_store_be32(ptr %p, i32 %v) {
entry:
  %s0 = lshr i32 %v, 24
  %s1 = lshr i32 %v, 16
  %s2 = lshr i32 %v, 8
  %b0 = trunc i32 %s0 to i8
  %b1 = trunc i32 %s1 to i8
  %b2 = trunc i32 %s2 to i8
  %b3 = trunc i32 %v to i8
  %p0 = getelementptr i8, ptr %p, i64 0
  %p1 = getelementptr i8, ptr %p, i64 1
  %p2 = getelementptr i8, ptr %p, i64 2
  %p3 = getelementptr i8, ptr %p, i64 3
  store i8 %b0, ptr %p0
  store i8 %b1, ptr %p1
  store i8 %b2, ptr %p2
  store i8 %b3, ptr %p3
  ret void
}

define internal i64 @cr_load_be64(ptr %p) {
entry:
  %hi = call i32 @cr_load_be32(ptr %p)
  %p4 = getelementptr i8, ptr %p, i64 4
  %lo = call i32 @cr_load_be32(ptr %p4)
  %hi64 = zext i32 %hi to i64
  %lo64 = zext i32 %lo to i64
  %sh = shl i64 %hi64, 32
  %r = or i64 %sh, %lo64
  ret i64 %r
}

define internal void @cr_store_be64(ptr %p, i64 %v) {
entry:
  %hi64 = lshr i64 %v, 32
  %hi = trunc i64 %hi64 to i32
  %lo = trunc i64 %v to i32
  call void @cr_store_be32(ptr %p, i32 %hi)
  %p4 = getelementptr i8, ptr %p, i64 4
  call void @cr_store_be32(ptr %p4, i32 %lo)
  ret void
}

define internal i32 @cr_rotr32(i32 %x, i32 %n) {
entry:
  %r = lshr i32 %x, %n
  %m = sub i32 32, %n
  %l = shl i32 %x, %m
  %o = or i32 %r, %l
  ret i32 %o
}

define internal i32 @cr_rotl32(i32 %x, i32 %n) {
entry:
  %l = shl i32 %x, %n
  %m = sub i32 32, %n
  %r = lshr i32 %x, %m
  %o = or i32 %l, %r
  ret i32 %o
}

define internal i64 @cr_rotr64(i64 %x, i64 %n) {
entry:
  %r = lshr i64 %x, %n
  %m = sub i64 64, %n
  %l = shl i64 %x, %m
  %o = or i64 %r, %l
  ret i64 %o
}

; =============================================================================
; Internal SHA-1 (for HMAC-SHA1)
; =============================================================================

define internal void @cr_sha1_init(ptr %h) {
entry:
  %p0 = getelementptr i32, ptr %h, i64 0
  %p1 = getelementptr i32, ptr %h, i64 1
  %p2 = getelementptr i32, ptr %h, i64 2
  %p3 = getelementptr i32, ptr %h, i64 3
  %p4 = getelementptr i32, ptr %h, i64 4
  store i32 1732584193, ptr %p0
  store i32 -271733879, ptr %p1
  store i32 -1732584194, ptr %p2
  store i32 271733878, ptr %p3
  store i32 -1009589776, ptr %p4
  ret void
}

define internal void @cr_sha1_block(ptr %h, ptr %blk) {
entry:
  %w = alloca [80 x i32], align 4
  br label %load_w
load_w:
  %i = phi i64 [ 0, %entry ], [ %ni, %load_body ]
  %lc = icmp slt i64 %i, 16
  br i1 %lc, label %load_body, label %expand_w
load_body:
  %off = shl i64 %i, 2
  %bp = getelementptr i8, ptr %blk, i64 %off
  %wv = call i32 @cr_load_be32(ptr %bp)
  %wp = getelementptr i32, ptr %w, i64 %i
  store i32 %wv, ptr %wp
  %ni = add i64 %i, 1
  br label %load_w
expand_w:
  %ei = phi i64 [ 16, %load_w ], [ %nei, %expand_body ]
  %ec = icmp slt i64 %ei, 80
  br i1 %ec, label %expand_body, label %rounds_init
expand_body:
  %i3  = sub i64 %ei, 3
  %i8  = sub i64 %ei, 8
  %i14 = sub i64 %ei, 14
  %i16 = sub i64 %ei, 16
  %p3  = getelementptr i32, ptr %w, i64 %i3
  %p8  = getelementptr i32, ptr %w, i64 %i8
  %p14 = getelementptr i32, ptr %w, i64 %i14
  %p16 = getelementptr i32, ptr %w, i64 %i16
  %v3  = load i32, ptr %p3
  %v8  = load i32, ptr %p8
  %v14 = load i32, ptr %p14
  %v16 = load i32, ptr %p16
  %x0 = xor i32 %v3, %v8
  %x1 = xor i32 %x0, %v14
  %x2 = xor i32 %x1, %v16
  %xr = call i32 @cr_rotl32(i32 %x2, i32 1)
  %ep = getelementptr i32, ptr %w, i64 %ei
  store i32 %xr, ptr %ep
  %nei = add i64 %ei, 1
  br label %expand_w
rounds_init:
  %hp0 = getelementptr i32, ptr %h, i64 0
  %hp1 = getelementptr i32, ptr %h, i64 1
  %hp2 = getelementptr i32, ptr %h, i64 2
  %hp3 = getelementptr i32, ptr %h, i64 3
  %hp4 = getelementptr i32, ptr %h, i64 4
  %a0 = load i32, ptr %hp0
  %b0 = load i32, ptr %hp1
  %c0 = load i32, ptr %hp2
  %d0 = load i32, ptr %hp3
  %e0 = load i32, ptr %hp4
  br label %rloop
rloop:
  %ri = phi i64 [ 0, %rounds_init ], [ %nri, %rstep ]
  %a  = phi i32 [ %a0, %rounds_init ], [ %na, %rstep ]
  %b  = phi i32 [ %b0, %rounds_init ], [ %nb, %rstep ]
  %c  = phi i32 [ %c0, %rounds_init ], [ %nc, %rstep ]
  %d  = phi i32 [ %d0, %rounds_init ], [ %nd, %rstep ]
  %e  = phi i32 [ %e0, %rounds_init ], [ %ne, %rstep ]
  %rc = icmp slt i64 %ri, 80
  br i1 %rc, label %rbody, label %rdone
rbody:
  %lt20 = icmp slt i64 %ri, 20
  br i1 %lt20, label %r0, label %chk40
r0:
  %bc0 = and i32 %b, %c
  %nb0 = xor i32 %b, -1
  %nd0 = and i32 %nb0, %d
  %f0  = or i32 %bc0, %nd0
  br label %rstep
chk40:
  %lt40 = icmp slt i64 %ri, 40
  br i1 %lt40, label %r1, label %chk60
r1:
  %bc1 = xor i32 %b, %c
  %f1  = xor i32 %bc1, %d
  br label %rstep
chk60:
  %lt60 = icmp slt i64 %ri, 60
  br i1 %lt60, label %r2, label %r3
r2:
  %bc2 = and i32 %b, %c
  %bd2 = and i32 %b, %d
  %cd2 = and i32 %c, %d
  %o2  = or i32 %bc2, %bd2
  %f2  = or i32 %o2, %cd2
  br label %rstep
r3:
  %bc3 = xor i32 %b, %c
  %f3  = xor i32 %bc3, %d
  br label %rstep
rstep:
  %f = phi i32 [ %f0, %r0 ], [ %f1, %r1 ], [ %f2, %r2 ], [ %f3, %r3 ]
  %k = phi i32 [ 1518500249, %r0 ], [ 1859775393, %r1 ], [ -1894007588, %r2 ], [ -899497514, %r3 ]
  %ar5 = call i32 @cr_rotl32(i32 %a, i32 5)
  %rwp = getelementptr i32, ptr %w, i64 %ri
  %rwv = load i32, ptr %rwp
  %t0 = add i32 %ar5, %f
  %t1 = add i32 %t0, %e
  %t2 = add i32 %t1, %k
  %na = add i32 %t2, %rwv
  %ne = add i32 %d, 0
  %nd = add i32 %c, 0
  %nc = call i32 @cr_rotl32(i32 %b, i32 30)
  %nb = add i32 %a, 0
  %nri = add i64 %ri, 1
  br label %rloop
rdone:
  %fa = add i32 %a0, %a
  %fb = add i32 %b0, %b
  %fc = add i32 %c0, %c
  %fd = add i32 %d0, %d
  %fe = add i32 %e0, %e
  store i32 %fa, ptr %hp0
  store i32 %fb, ptr %hp1
  store i32 %fc, ptr %hp2
  store i32 %fd, ptr %hp3
  store i32 %fe, ptr %hp4
  ret void
}

define internal void @cr_sha1_finish(ptr %h, ptr %data, i64 %len, i64 %total_len, ptr %out20) {
entry:
  %pad = alloca [128 x i8], align 8
  br label %bloop
bloop:
  %off = phi i64 [ 0, %entry ], [ %noff, %bbody ]
  %rem = sub i64 %len, %off
  %has64 = icmp sge i64 %rem, 64
  br i1 %has64, label %bbody, label %tail
bbody:
  %bp = getelementptr i8, ptr %data, i64 %off
  call void @cr_sha1_block(ptr %h, ptr %bp)
  %noff = add i64 %off, 64
  br label %bloop
tail:
  call void @cr_zero(ptr %pad, i64 128)
  %tp = getelementptr i8, ptr %data, i64 %off
  call void @cr_copy(ptr %pad, ptr %tp, i64 %rem)
  %p80 = getelementptr i8, ptr %pad, i64 %rem
  store i8 -128, ptr %p80
  %bits = shl i64 %total_len, 3
  %one_blk = icmp slt i64 %rem, 56
  br i1 %one_blk, label %do1, label %do2
do1:
  %lp1 = getelementptr i8, ptr %pad, i64 56
  call void @cr_store_be64(ptr %lp1, i64 %bits)
  call void @cr_sha1_block(ptr %h, ptr %pad)
  br label %emit
do2:
  %lp2 = getelementptr i8, ptr %pad, i64 120
  call void @cr_store_be64(ptr %lp2, i64 %bits)
  call void @cr_sha1_block(ptr %h, ptr %pad)
  %pad64 = getelementptr i8, ptr %pad, i64 64
  call void @cr_sha1_block(ptr %h, ptr %pad64)
  br label %emit
emit:
  br label %eloop
eloop:
  %ei = phi i64 [ 0, %emit ], [ %nei, %ebody ]
  %ec = icmp slt i64 %ei, 5
  br i1 %ec, label %ebody, label %done
ebody:
  %hp = getelementptr i32, ptr %h, i64 %ei
  %hv = load i32, ptr %hp
  %oo = shl i64 %ei, 2
  %op = getelementptr i8, ptr %out20, i64 %oo
  call void @cr_store_be32(ptr %op, i32 %hv)
  %nei = add i64 %ei, 1
  br label %eloop
done:
  ret void
}

; =============================================================================
; FIPS 180-4 SHA-256
; =============================================================================

define internal void @cr_sha256_init(ptr %h) {
entry:
  %p0 = getelementptr i32, ptr %h, i64 0
  %p1 = getelementptr i32, ptr %h, i64 1
  %p2 = getelementptr i32, ptr %h, i64 2
  %p3 = getelementptr i32, ptr %h, i64 3
  %p4 = getelementptr i32, ptr %h, i64 4
  %p5 = getelementptr i32, ptr %h, i64 5
  %p6 = getelementptr i32, ptr %h, i64 6
  %p7 = getelementptr i32, ptr %h, i64 7
  store i32 1779033703,  ptr %p0
  store i32 -1150833019, ptr %p1
  store i32 1013904242,  ptr %p2
  store i32 -1521486534, ptr %p3
  store i32 1359893119,  ptr %p4
  store i32 -1694144372, ptr %p5
  store i32 528734635,   ptr %p6
  store i32 1541459225,  ptr %p7
  ret void
}

define internal void @cr_sha256_block(ptr %h, ptr %blk) {
entry:
  %w = alloca [64 x i32], align 4
  br label %load_w
load_w:
  %i = phi i64 [ 0, %entry ], [ %ni, %load_body ]
  %lc = icmp slt i64 %i, 16
  br i1 %lc, label %load_body, label %expand_w
load_body:
  %off = shl i64 %i, 2
  %bp = getelementptr i8, ptr %blk, i64 %off
  %wv = call i32 @cr_load_be32(ptr %bp)
  %wp = getelementptr i32, ptr %w, i64 %i
  store i32 %wv, ptr %wp
  %ni = add i64 %i, 1
  br label %load_w
expand_w:
  %ei = phi i64 [ 16, %load_w ], [ %nei, %expand_body ]
  %ec = icmp slt i64 %ei, 64
  br i1 %ec, label %expand_body, label %rounds_init
expand_body:
  %i15 = sub i64 %ei, 15
  %i2  = sub i64 %ei, 2
  %i16 = sub i64 %ei, 16
  %i7  = sub i64 %ei, 7
  %p15 = getelementptr i32, ptr %w, i64 %i15
  %p2  = getelementptr i32, ptr %w, i64 %i2
  %p16 = getelementptr i32, ptr %w, i64 %i16
  %p7  = getelementptr i32, ptr %w, i64 %i7
  %v15 = load i32, ptr %p15
  %v2  = load i32, ptr %p2
  %v16 = load i32, ptr %p16
  %v7  = load i32, ptr %p7
  ; s0 = rotr(v15, 7) ^ rotr(v15, 18) ^ (v15 >> 3)
  %s0a = call i32 @cr_rotr32(i32 %v15, i32 7)
  %s0b = call i32 @cr_rotr32(i32 %v15, i32 18)
  %s0c = lshr i32 %v15, 3
  %s0x = xor i32 %s0a, %s0b
  %s0  = xor i32 %s0x, %s0c
  ; s1 = rotr(v2, 17) ^ rotr(v2, 19) ^ (v2 >> 10)
  %s1a = call i32 @cr_rotr32(i32 %v2, i32 17)
  %s1b = call i32 @cr_rotr32(i32 %v2, i32 19)
  %s1c = lshr i32 %v2, 10
  %s1x = xor i32 %s1a, %s1b
  %s1  = xor i32 %s1x, %s1c
  %sum0 = add i32 %v16, %s0
  %sum1 = add i32 %sum0, %v7
  %sum2 = add i32 %sum1, %s1
  %ep = getelementptr i32, ptr %w, i64 %ei
  store i32 %sum2, ptr %ep
  %nei = add i64 %ei, 1
  br label %expand_w
rounds_init:
  %hp0 = getelementptr i32, ptr %h, i64 0
  %hp1 = getelementptr i32, ptr %h, i64 1
  %hp2 = getelementptr i32, ptr %h, i64 2
  %hp3 = getelementptr i32, ptr %h, i64 3
  %hp4 = getelementptr i32, ptr %h, i64 4
  %hp5 = getelementptr i32, ptr %h, i64 5
  %hp6 = getelementptr i32, ptr %h, i64 6
  %hp7 = getelementptr i32, ptr %h, i64 7
  %a0 = load i32, ptr %hp0
  %b0 = load i32, ptr %hp1
  %c0 = load i32, ptr %hp2
  %d0 = load i32, ptr %hp3
  %e0 = load i32, ptr %hp4
  %f0 = load i32, ptr %hp5
  %g0 = load i32, ptr %hp6
  %h0 = load i32, ptr %hp7
  br label %rloop
rloop:
  %ri = phi i64 [ 0, %rounds_init ], [ %nri, %rbody ]
  %a  = phi i32 [ %a0, %rounds_init ], [ %na, %rbody ]
  %b  = phi i32 [ %b0, %rounds_init ], [ %nb, %rbody ]
  %c  = phi i32 [ %c0, %rounds_init ], [ %nc, %rbody ]
  %d  = phi i32 [ %d0, %rounds_init ], [ %nd, %rbody ]
  %e  = phi i32 [ %e0, %rounds_init ], [ %ne, %rbody ]
  %f  = phi i32 [ %f0, %rounds_init ], [ %nf, %rbody ]
  %g  = phi i32 [ %g0, %rounds_init ], [ %ng, %rbody ]
  %hv = phi i32 [ %h0, %rounds_init ], [ %nh, %rbody ]
  %rc = icmp slt i64 %ri, 64
  br i1 %rc, label %rbody, label %rdone
rbody:
  ; S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
  %e6  = call i32 @cr_rotr32(i32 %e, i32 6)
  %e11 = call i32 @cr_rotr32(i32 %e, i32 11)
  %e25 = call i32 @cr_rotr32(i32 %e, i32 25)
  %S1x = xor i32 %e6, %e11
  %S1  = xor i32 %S1x, %e25
  ; ch = (e & f) ^ ((~e) & g)
  %ef  = and i32 %e, %f
  %ne_ = xor i32 %e, -1
  %eg  = and i32 %ne_, %g
  %ch  = xor i32 %ef, %eg
  %kp  = getelementptr [64 x i32], ptr @.sha256_k, i64 0, i64 %ri
  %kv  = load i32, ptr %kp
  %rwp = getelementptr i32, ptr %w, i64 %ri
  %rwv = load i32, ptr %rwp
  %t1a = add i32 %hv, %S1
  %t1b = add i32 %t1a, %ch
  %t1c = add i32 %t1b, %kv
  %t1  = add i32 %t1c, %rwv
  ; S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
  %a2  = call i32 @cr_rotr32(i32 %a, i32 2)
  %a13 = call i32 @cr_rotr32(i32 %a, i32 13)
  %a22 = call i32 @cr_rotr32(i32 %a, i32 22)
  %S0x = xor i32 %a2, %a13
  %S0  = xor i32 %S0x, %a22
  ; maj = (a & b) ^ (a & c) ^ (b & c)
  %ab  = and i32 %a, %b
  %ac  = and i32 %a, %c
  %bc  = and i32 %b, %c
  %mx  = xor i32 %ab, %ac
  %maj = xor i32 %mx, %bc
  %t2  = add i32 %S0, %maj
  %nh  = add i32 %g, 0
  %ng  = add i32 %f, 0
  %nf  = add i32 %e, 0
  %ne  = add i32 %d, %t1
  %nd  = add i32 %c, 0
  %nc  = add i32 %b, 0
  %nb  = add i32 %a, 0
  %na  = add i32 %t1, %t2
  %nri = add i64 %ri, 1
  br label %rloop
rdone:
  %fa = add i32 %a0, %a
  %fb = add i32 %b0, %b
  %fc = add i32 %c0, %c
  %fd = add i32 %d0, %d
  %fe = add i32 %e0, %e
  %ff = add i32 %f0, %f
  %fg = add i32 %g0, %g
  %fh = add i32 %h0, %hv
  store i32 %fa, ptr %hp0
  store i32 %fb, ptr %hp1
  store i32 %fc, ptr %hp2
  store i32 %fd, ptr %hp3
  store i32 %fe, ptr %hp4
  store i32 %ff, ptr %hp5
  store i32 %fg, ptr %hp6
  store i32 %fh, ptr %hp7
  ret void
}

define internal void @cr_sha256_finish(ptr %h, ptr %data, i64 %len, i64 %total_len, ptr %out32) {
entry:
  %pad = alloca [128 x i8], align 8
  br label %bloop
bloop:
  %off = phi i64 [ 0, %entry ], [ %noff, %bbody ]
  %rem = sub i64 %len, %off
  %has64 = icmp sge i64 %rem, 64
  br i1 %has64, label %bbody, label %tail
bbody:
  %bp = getelementptr i8, ptr %data, i64 %off
  call void @cr_sha256_block(ptr %h, ptr %bp)
  %noff = add i64 %off, 64
  br label %bloop
tail:
  call void @cr_zero(ptr %pad, i64 128)
  %tp = getelementptr i8, ptr %data, i64 %off
  call void @cr_copy(ptr %pad, ptr %tp, i64 %rem)
  %p80 = getelementptr i8, ptr %pad, i64 %rem
  store i8 -128, ptr %p80
  %bits = shl i64 %total_len, 3
  %one_blk = icmp slt i64 %rem, 56
  br i1 %one_blk, label %do1, label %do2
do1:
  %lp1 = getelementptr i8, ptr %pad, i64 56
  call void @cr_store_be64(ptr %lp1, i64 %bits)
  call void @cr_sha256_block(ptr %h, ptr %pad)
  br label %emit
do2:
  %lp2 = getelementptr i8, ptr %pad, i64 120
  call void @cr_store_be64(ptr %lp2, i64 %bits)
  call void @cr_sha256_block(ptr %h, ptr %pad)
  %pad64 = getelementptr i8, ptr %pad, i64 64
  call void @cr_sha256_block(ptr %h, ptr %pad64)
  br label %emit
emit:
  br label %eloop
eloop:
  %ei = phi i64 [ 0, %emit ], [ %nei, %ebody ]
  %ec = icmp slt i64 %ei, 8
  br i1 %ec, label %ebody, label %done
ebody:
  %hp = getelementptr i32, ptr %h, i64 %ei
  %hv = load i32, ptr %hp
  %oo = shl i64 %ei, 2
  %op = getelementptr i8, ptr %out32, i64 %oo
  call void @cr_store_be32(ptr %op, i32 %hv)
  %nei = add i64 %ei, 1
  br label %eloop
done:
  ret void
}

define void @crypto_sha256(ptr %data, i64 %len, ptr %out32) {
entry:
  %h = alloca [8 x i32], align 4
  call void @cr_sha256_init(ptr %h)
  call void @cr_sha256_finish(ptr %h, ptr %data, i64 %len, i64 %len, ptr %out32)
  ret void
}

; =============================================================================
; FIPS 180-4 SHA-512
; =============================================================================

define internal void @cr_sha512_init(ptr %h) {
entry:
  %p0 = getelementptr i64, ptr %h, i64 0
  %p1 = getelementptr i64, ptr %h, i64 1
  %p2 = getelementptr i64, ptr %h, i64 2
  %p3 = getelementptr i64, ptr %h, i64 3
  %p4 = getelementptr i64, ptr %h, i64 4
  %p5 = getelementptr i64, ptr %h, i64 5
  %p6 = getelementptr i64, ptr %h, i64 6
  %p7 = getelementptr i64, ptr %h, i64 7
  store i64 7640891576956012808,  ptr %p0
  store i64 -4942790177534073029, ptr %p1
  store i64 4354685564936845355,  ptr %p2
  store i64 -6534734903238641935, ptr %p3
  store i64 5840696475078001361,  ptr %p4
  store i64 -7276294671716946913, ptr %p5
  store i64 2270897969802886507,  ptr %p6
  store i64 6620516959819538809,  ptr %p7
  ret void
}

define internal void @cr_sha512_block(ptr %h, ptr %blk) {
entry:
  %w = alloca [80 x i64], align 8
  br label %load_w
load_w:
  %i = phi i64 [ 0, %entry ], [ %ni, %load_body ]
  %lc = icmp slt i64 %i, 16
  br i1 %lc, label %load_body, label %expand_w
load_body:
  %off = shl i64 %i, 3
  %bp = getelementptr i8, ptr %blk, i64 %off
  %wv = call i64 @cr_load_be64(ptr %bp)
  %wp = getelementptr i64, ptr %w, i64 %i
  store i64 %wv, ptr %wp
  %ni = add i64 %i, 1
  br label %load_w
expand_w:
  %ei = phi i64 [ 16, %load_w ], [ %nei, %expand_body ]
  %ec = icmp slt i64 %ei, 80
  br i1 %ec, label %expand_body, label %rounds_init
expand_body:
  %i15 = sub i64 %ei, 15
  %i2  = sub i64 %ei, 2
  %i16 = sub i64 %ei, 16
  %i7  = sub i64 %ei, 7
  %p15 = getelementptr i64, ptr %w, i64 %i15
  %p2  = getelementptr i64, ptr %w, i64 %i2
  %p16 = getelementptr i64, ptr %w, i64 %i16
  %p7  = getelementptr i64, ptr %w, i64 %i7
  %v15 = load i64, ptr %p15
  %v2  = load i64, ptr %p2
  %v16 = load i64, ptr %p16
  %v7  = load i64, ptr %p7
  ; s0 = rotr(v15, 1) ^ rotr(v15, 8) ^ (v15 >> 7)
  %s0a = call i64 @cr_rotr64(i64 %v15, i64 1)
  %s0b = call i64 @cr_rotr64(i64 %v15, i64 8)
  %s0c = lshr i64 %v15, 7
  %s0x = xor i64 %s0a, %s0b
  %s0  = xor i64 %s0x, %s0c
  ; s1 = rotr(v2, 19) ^ rotr(v2, 61) ^ (v2 >> 6)
  %s1a = call i64 @cr_rotr64(i64 %v2, i64 19)
  %s1b = call i64 @cr_rotr64(i64 %v2, i64 61)
  %s1c = lshr i64 %v2, 6
  %s1x = xor i64 %s1a, %s1b
  %s1  = xor i64 %s1x, %s1c
  %sum0 = add i64 %v16, %s0
  %sum1 = add i64 %sum0, %v7
  %sum2 = add i64 %sum1, %s1
  %ep = getelementptr i64, ptr %w, i64 %ei
  store i64 %sum2, ptr %ep
  %nei = add i64 %ei, 1
  br label %expand_w
rounds_init:
  %hp0 = getelementptr i64, ptr %h, i64 0
  %hp1 = getelementptr i64, ptr %h, i64 1
  %hp2 = getelementptr i64, ptr %h, i64 2
  %hp3 = getelementptr i64, ptr %h, i64 3
  %hp4 = getelementptr i64, ptr %h, i64 4
  %hp5 = getelementptr i64, ptr %h, i64 5
  %hp6 = getelementptr i64, ptr %h, i64 6
  %hp7 = getelementptr i64, ptr %h, i64 7
  %a0 = load i64, ptr %hp0
  %b0 = load i64, ptr %hp1
  %c0 = load i64, ptr %hp2
  %d0 = load i64, ptr %hp3
  %e0 = load i64, ptr %hp4
  %f0 = load i64, ptr %hp5
  %g0 = load i64, ptr %hp6
  %h0 = load i64, ptr %hp7
  br label %rloop
rloop:
  %ri = phi i64 [ 0, %rounds_init ], [ %nri, %rbody ]
  %a  = phi i64 [ %a0, %rounds_init ], [ %na, %rbody ]
  %b  = phi i64 [ %b0, %rounds_init ], [ %nb, %rbody ]
  %c  = phi i64 [ %c0, %rounds_init ], [ %nc, %rbody ]
  %d  = phi i64 [ %d0, %rounds_init ], [ %nd, %rbody ]
  %e  = phi i64 [ %e0, %rounds_init ], [ %ne, %rbody ]
  %f  = phi i64 [ %f0, %rounds_init ], [ %nf, %rbody ]
  %g  = phi i64 [ %g0, %rounds_init ], [ %ng, %rbody ]
  %hv = phi i64 [ %h0, %rounds_init ], [ %nh, %rbody ]
  %rc = icmp slt i64 %ri, 80
  br i1 %rc, label %rbody, label %rdone
rbody:
  ; S1 = rotr(e, 14) ^ rotr(e, 18) ^ rotr(e, 41)
  %e14 = call i64 @cr_rotr64(i64 %e, i64 14)
  %e18 = call i64 @cr_rotr64(i64 %e, i64 18)
  %e41 = call i64 @cr_rotr64(i64 %e, i64 41)
  %S1x = xor i64 %e14, %e18
  %S1  = xor i64 %S1x, %e41
  ; ch = (e & f) ^ ((~e) & g)
  %ef  = and i64 %e, %f
  %ne_ = xor i64 %e, -1
  %eg  = and i64 %ne_, %g
  %ch  = xor i64 %ef, %eg
  %kp  = getelementptr [80 x i64], ptr @.sha512_k, i64 0, i64 %ri
  %kv  = load i64, ptr %kp
  %rwp = getelementptr i64, ptr %w, i64 %ri
  %rwv = load i64, ptr %rwp
  %t1a = add i64 %hv, %S1
  %t1b = add i64 %t1a, %ch
  %t1c = add i64 %t1b, %kv
  %t1  = add i64 %t1c, %rwv
  ; S0 = rotr(a, 28) ^ rotr(a, 34) ^ rotr(a, 39)
  %a28 = call i64 @cr_rotr64(i64 %a, i64 28)
  %a34 = call i64 @cr_rotr64(i64 %a, i64 34)
  %a39 = call i64 @cr_rotr64(i64 %a, i64 39)
  %S0x = xor i64 %a28, %a34
  %S0  = xor i64 %S0x, %a39
  ; maj = (a & b) ^ (a & c) ^ (b & c)
  %ab  = and i64 %a, %b
  %ac  = and i64 %a, %c
  %bc  = and i64 %b, %c
  %mx  = xor i64 %ab, %ac
  %maj = xor i64 %mx, %bc
  %t2  = add i64 %S0, %maj
  %nh  = add i64 %g, 0
  %ng  = add i64 %f, 0
  %nf  = add i64 %e, 0
  %ne  = add i64 %d, %t1
  %nd  = add i64 %c, 0
  %nc  = add i64 %b, 0
  %nb  = add i64 %a, 0
  %na  = add i64 %t1, %t2
  %nri = add i64 %ri, 1
  br label %rloop
rdone:
  %fa = add i64 %a0, %a
  %fb = add i64 %b0, %b
  %fc = add i64 %c0, %c
  %fd = add i64 %d0, %d
  %fe = add i64 %e0, %e
  %ff = add i64 %f0, %f
  %fg = add i64 %g0, %g
  %fh = add i64 %h0, %hv
  store i64 %fa, ptr %hp0
  store i64 %fb, ptr %hp1
  store i64 %fc, ptr %hp2
  store i64 %fd, ptr %hp3
  store i64 %fe, ptr %hp4
  store i64 %ff, ptr %hp5
  store i64 %fg, ptr %hp6
  store i64 %fh, ptr %hp7
  ret void
}

define internal void @cr_sha512_finish(ptr %h, ptr %data, i64 %len, i64 %total_len, ptr %out64) {
entry:
  %pad = alloca [256 x i8], align 8
  br label %bloop
bloop:
  %off = phi i64 [ 0, %entry ], [ %noff, %bbody ]
  %rem = sub i64 %len, %off
  %has128 = icmp sge i64 %rem, 128
  br i1 %has128, label %bbody, label %tail
bbody:
  %bp = getelementptr i8, ptr %data, i64 %off
  call void @cr_sha512_block(ptr %h, ptr %bp)
  %noff = add i64 %off, 128
  br label %bloop
tail:
  call void @cr_zero(ptr %pad, i64 256)
  %tp = getelementptr i8, ptr %data, i64 %off
  call void @cr_copy(ptr %pad, ptr %tp, i64 %rem)
  %p80 = getelementptr i8, ptr %pad, i64 %rem
  store i8 -128, ptr %p80
  %bits_hi = lshr i64 %total_len, 61
  %bits_lo = shl i64 %total_len, 3
  %one_blk = icmp slt i64 %rem, 112
  br i1 %one_blk, label %do1, label %do2
do1:
  %lp1h = getelementptr i8, ptr %pad, i64 112
  %lp1l = getelementptr i8, ptr %pad, i64 120
  call void @cr_store_be64(ptr %lp1h, i64 %bits_hi)
  call void @cr_store_be64(ptr %lp1l, i64 %bits_lo)
  call void @cr_sha512_block(ptr %h, ptr %pad)
  br label %emit
do2:
  %lp2h = getelementptr i8, ptr %pad, i64 240
  %lp2l = getelementptr i8, ptr %pad, i64 248
  call void @cr_store_be64(ptr %lp2h, i64 %bits_hi)
  call void @cr_store_be64(ptr %lp2l, i64 %bits_lo)
  call void @cr_sha512_block(ptr %h, ptr %pad)
  %pad128 = getelementptr i8, ptr %pad, i64 128
  call void @cr_sha512_block(ptr %h, ptr %pad128)
  br label %emit
emit:
  br label %eloop
eloop:
  %ei = phi i64 [ 0, %emit ], [ %nei, %ebody ]
  %ec = icmp slt i64 %ei, 8
  br i1 %ec, label %ebody, label %done
ebody:
  %hp = getelementptr i64, ptr %h, i64 %ei
  %hv = load i64, ptr %hp
  %oo = shl i64 %ei, 3
  %op = getelementptr i8, ptr %out64, i64 %oo
  call void @cr_store_be64(ptr %op, i64 %hv)
  %nei = add i64 %ei, 1
  br label %eloop
done:
  ret void
}

define void @crypto_sha512(ptr %data, i64 %len, ptr %out64) {
entry:
  %h = alloca [8 x i64], align 8
  call void @cr_sha512_init(ptr %h)
  call void @cr_sha512_finish(ptr %h, ptr %data, i64 %len, i64 %len, ptr %out64)
  ret void
}

; =============================================================================
; RFC 2104 HMAC (alg: 1=sha1 [20B], 2=sha256 [32B], 3=sha512 [64B])
; =============================================================================

define i64 @crypto_hmac(i32 %alg, ptr %key, i64 %klen, ptr %data, i64 %dlen, ptr %out) {
entry:
  %kblk  = alloca [128 x i8], align 8
  %ipad  = alloca [128 x i8], align 8
  %opad  = alloca [128 x i8], align 8
  %inner = alloca [64 x i8], align 8
  %h32   = alloca [8 x i32], align 4
  %h64   = alloca [8 x i64], align 8
  call void @cr_zero(ptr %kblk, i64 128)
  %is1 = icmp eq i32 %alg, 1
  br i1 %is1, label %setup1, label %chk2
chk2:
  %is2 = icmp eq i32 %alg, 2
  br i1 %is2, label %setup2, label %chk3
chk3:
  %is3 = icmp eq i32 %alg, 3
  br i1 %is3, label %setup3, label %bad_alg
bad_alg:
  ret i64 0

setup1:
  %gt1 = icmp sgt i64 %klen, 64
  br i1 %gt1, label %hash_k1, label %copy_k1
hash_k1:
  call void @cr_sha1_init(ptr %h32)
  call void @cr_sha1_finish(ptr %h32, ptr %key, i64 %klen, i64 %klen, ptr %kblk)
  br label %make_pads
copy_k1:
  call void @cr_copy(ptr %kblk, ptr %key, i64 %klen)
  br label %make_pads

setup2:
  %gt2 = icmp sgt i64 %klen, 64
  br i1 %gt2, label %hash_k2, label %copy_k2
hash_k2:
  call void @crypto_sha256(ptr %key, i64 %klen, ptr %kblk)
  br label %make_pads
copy_k2:
  call void @cr_copy(ptr %kblk, ptr %key, i64 %klen)
  br label %make_pads

setup3:
  %gt3 = icmp sgt i64 %klen, 128
  br i1 %gt3, label %hash_k3, label %copy_k3
hash_k3:
  call void @crypto_sha512(ptr %key, i64 %klen, ptr %kblk)
  br label %make_pads
copy_k3:
  call void @cr_copy(ptr %kblk, ptr %key, i64 %klen)
  br label %make_pads

make_pads:
  %bsz = phi i64 [ 64, %hash_k1 ], [ 64, %copy_k1 ], [ 64, %hash_k2 ], [ 64, %copy_k2 ], [ 128, %hash_k3 ], [ 128, %copy_k3 ]
  br label %ploop
ploop:
  %pi = phi i64 [ 0, %make_pads ], [ %npi, %pbody ]
  %pc = icmp slt i64 %pi, %bsz
  br i1 %pc, label %pbody, label %run_hmac
pbody:
  %kp = getelementptr i8, ptr %kblk, i64 %pi
  %kv = load i8, ptr %kp
  %iv = xor i8 %kv, 54   ; 0x36
  %ov = xor i8 %kv, 92   ; 0x5c
  %ip = getelementptr i8, ptr %ipad, i64 %pi
  %op = getelementptr i8, ptr %opad, i64 %pi
  store i8 %iv, ptr %ip
  store i8 %ov, ptr %op
  %npi = add i64 %pi, 1
  br label %ploop

run_hmac:
  %t_in = add i64 %bsz, %dlen
  %r1 = icmp eq i32 %alg, 1
  br i1 %r1, label %hmac1, label %chk_r2
chk_r2:
  %r2 = icmp eq i32 %alg, 2
  br i1 %r2, label %hmac2, label %hmac3

hmac1:
  call void @cr_sha1_init(ptr %h32)
  call void @cr_sha1_block(ptr %h32, ptr %ipad)
  call void @cr_sha1_finish(ptr %h32, ptr %data, i64 %dlen, i64 %t_in, ptr %inner)
  call void @cr_sha1_init(ptr %h32)
  call void @cr_sha1_block(ptr %h32, ptr %opad)
  call void @cr_sha1_finish(ptr %h32, ptr %inner, i64 20, i64 84, ptr %out)
  ret i64 20

hmac2:
  call void @cr_sha256_init(ptr %h32)
  call void @cr_sha256_block(ptr %h32, ptr %ipad)
  call void @cr_sha256_finish(ptr %h32, ptr %data, i64 %dlen, i64 %t_in, ptr %inner)
  call void @cr_sha256_init(ptr %h32)
  call void @cr_sha256_block(ptr %h32, ptr %opad)
  call void @cr_sha256_finish(ptr %h32, ptr %inner, i64 32, i64 96, ptr %out)
  ret i64 32

hmac3:
  call void @cr_sha512_init(ptr %h64)
  call void @cr_sha512_block(ptr %h64, ptr %ipad)
  call void @cr_sha512_finish(ptr %h64, ptr %data, i64 %dlen, i64 %t_in, ptr %inner)
  call void @cr_sha512_init(ptr %h64)
  call void @cr_sha512_block(ptr %h64, ptr %opad)
  call void @cr_sha512_finish(ptr %h64, ptr %inner, i64 64, i64 192, ptr %out)
  ret i64 64
}

; =============================================================================
; FIPS 197 AES-128 / AES-192 / AES-256 (Key Expansion, Block Enc/Dec, CTR, CBC)
; =============================================================================

define internal i8 @aes_xtime(i8 %x) {
entry:
  %xi = zext i8 %x to i32
  %s  = shl i32 %xi, 1
  %hi = and i32 %xi, 128
  %c  = icmp ne i32 %hi, 0
  %r0 = xor i32 %s, 27
  %r1 = select i1 %c, i32 %r0, i32 %s
  %rt = trunc i32 %r1 to i8
  ret i8 %rt
}

define internal i8 @aes_gmul(i8 %a, i8 %b) {
entry:
  br label %loop
loop:
  %i   = phi i32 [ 0, %entry ], [ %ni, %body ]
  %av  = phi i8  [ %a, %entry ], [ %nav, %body ]
  %bv  = phi i8  [ %b, %entry ], [ %nbv, %body ]
  %acc = phi i8  [ 0, %entry ], [ %nacc, %body ]
  %c   = icmp slt i32 %i, 8
  br i1 %c, label %body, label %done
body:
  %bit  = and i8 %bv, 1
  %is1  = icmp ne i8 %bit, 0
  %ax   = xor i8 %acc, %av
  %nacc = select i1 %is1, i8 %ax, i8 %acc
  %nav  = call i8 @aes_xtime(i8 %av)
  %nbv  = lshr i8 %bv, 1
  %ni   = add i32 %i, 1
  br label %loop
done:
  ret i8 %acc
}

define internal i32 @aes_sub_word(i32 %w) {
entry:
  %b0 = lshr i32 %w, 24
  %b1 = lshr i32 %w, 16
  %b2 = lshr i32 %w, 8
  %i0 = and i32 %b0, 255
  %i1 = and i32 %b1, 255
  %i2 = and i32 %b2, 255
  %i3 = and i32 %w, 255
  %z0 = zext i32 %i0 to i64
  %z1 = zext i32 %i1 to i64
  %z2 = zext i32 %i2 to i64
  %z3 = zext i32 %i3 to i64
  %p0 = getelementptr [256 x i8], ptr @.aes_sbox, i64 0, i64 %z0
  %p1 = getelementptr [256 x i8], ptr @.aes_sbox, i64 0, i64 %z1
  %p2 = getelementptr [256 x i8], ptr @.aes_sbox, i64 0, i64 %z2
  %p3 = getelementptr [256 x i8], ptr @.aes_sbox, i64 0, i64 %z3
  %s0 = load i8, ptr %p0
  %s1 = load i8, ptr %p1
  %s2 = load i8, ptr %p2
  %s3 = load i8, ptr %p3
  %u0 = zext i8 %s0 to i32
  %u1 = zext i8 %s1 to i32
  %u2 = zext i8 %s2 to i32
  %u3 = zext i8 %s3 to i32
  %sh0 = shl i32 %u0, 24
  %sh1 = shl i32 %u1, 16
  %sh2 = shl i32 %u2, 8
  %r0  = or i32 %sh0, %sh1
  %r1  = or i32 %r0, %sh2
  %r2  = or i32 %r1, %u3
  ret i32 %r2
}

; Returns Nr (10 for 128, 12 for 192, 14 for 256, or 0 on invalid kbits).
; rk_out is [60 x i32] (stores 4*(Nr+1) big-endian u32 words).
define internal i32 @aes_key_expand(ptr %key, i32 %kbits, ptr %rk_out) {
entry:
  %is128 = icmp eq i32 %kbits, 128
  br i1 %is128, label %k128, label %chk192
chk192:
  %is192 = icmp eq i32 %kbits, 192
  br i1 %is192, label %k192, label %chk256
chk256:
  %is256 = icmp eq i32 %kbits, 256
  br i1 %is256, label %k256, label %bad
bad:
  ret i32 0
k128:
  br label %init
k192:
  br label %init
k256:
  br label %init
init:
  %nk = phi i32 [ 4, %k128 ], [ 6, %k192 ], [ 8, %k256 ]
  %nr = phi i32 [ 10, %k128 ], [ 12, %k192 ], [ 14, %k256 ]
  %nr1 = add i32 %nr, 1
  %total_w = shl i32 %nr1, 2
  br label %load_k
load_k:
  %i = phi i32 [ 0, %init ], [ %ni, %load_body ]
  %lc = icmp slt i32 %i, %nk
  br i1 %lc, label %load_body, label %exp_loop
load_body:
  %i64 = zext i32 %i to i64
  %off = shl i64 %i64, 2
  %kp = getelementptr i8, ptr %key, i64 %off
  %wv = call i32 @cr_load_be32(ptr %kp)
  %rp = getelementptr i32, ptr %rk_out, i64 %i64
  store i32 %wv, ptr %rp
  %ni = add i32 %i, 1
  br label %load_k
exp_loop:
  %ei = phi i32 [ %nk, %load_k ], [ %nei, %exp_store ]
  %ec = icmp slt i32 %ei, %total_w
  br i1 %ec, label %exp_body, label %done
exp_body:
  %im1 = sub i32 %ei, 1
  %im1_64 = zext i32 %im1 to i64
  %pm1 = getelementptr i32, ptr %rk_out, i64 %im1_64
  %temp0 = load i32, ptr %pm1
  %rem = srem i32 %ei, %nk
  %is_mod0 = icmp eq i32 %rem, 0
  br i1 %is_mod0, label %do_rot_sub, label %chk_nk8
do_rot_sub:
  %rot = call i32 @cr_rotl32(i32 %temp0, i32 8)
  %sub = call i32 @aes_sub_word(i32 %rot)
  %q   = sdiv i32 %ei, %nk
  %qm1 = sub i32 %q, 1
  %q64 = zext i32 %qm1 to i64
  %rcp = getelementptr [10 x i8], ptr @.aes_rcon, i64 0, i64 %q64
  %rcb = load i8, ptr %rcp
  %rc32 = zext i8 %rcb to i32
  %rcsh = shl i32 %rc32, 24
  %temp1 = xor i32 %sub, %rcsh
  br label %exp_store
chk_nk8:
  %is_nk8 = icmp eq i32 %nk, 8
  %is_rem4 = icmp eq i32 %rem, 4
  %do_sub2 = and i1 %is_nk8, %is_rem4
  br i1 %do_sub2, label %do_sub_only, label %exp_store
do_sub_only:
  %temp2 = call i32 @aes_sub_word(i32 %temp0)
  br label %exp_store
exp_store:
  %temp = phi i32 [ %temp1, %do_rot_sub ], [ %temp2, %do_sub_only ], [ %temp0, %chk_nk8 ]
  %imk = sub i32 %ei, %nk
  %imk64 = zext i32 %imk to i64
  %pmk = getelementptr i32, ptr %rk_out, i64 %imk64
  %prev = load i32, ptr %pmk
  %nw = xor i32 %prev, %temp
  %ei64 = zext i32 %ei to i64
  %ep = getelementptr i32, ptr %rk_out, i64 %ei64
  store i32 %nw, ptr %ep
  %nei = add i32 %ei, 1
  br label %exp_loop
done:
  ret i32 %nr
}

define internal void @aes_add_round_key(ptr %st, ptr %rk, i32 %round) {
entry:
  %base = shl i32 %round, 2
  br label %loop
loop:
  %col = phi i32 [ 0, %entry ], [ %ncol, %body ]
  %c = icmp slt i32 %col, 4
  br i1 %c, label %body, label %done
body:
  %idx = add i32 %base, %col
  %idx64 = zext i32 %idx to i64
  %rkp = getelementptr i32, ptr %rk, i64 %idx64
  %rkv = load i32, ptr %rkp
  %c64 = zext i32 %col to i64
  %off = shl i64 %c64, 2
  %sp = getelementptr i8, ptr %st, i64 %off
  %sv = call i32 @cr_load_be32(ptr %sp)
  %xv = xor i32 %sv, %rkv
  call void @cr_store_be32(ptr %sp, i32 %xv)
  %ncol = add i32 %col, 1
  br label %loop
done:
  ret void
}

define internal void @aes_sub_bytes(ptr %st, ptr %sbox) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, 16
  br i1 %c, label %body, label %done
body:
  %sp = getelementptr i8, ptr %st, i64 %i
  %v  = load i8, ptr %sp
  %vi = zext i8 %v to i64
  %bp = getelementptr i8, ptr %sbox, i64 %vi
  %sv = load i8, ptr %bp
  store i8 %sv, ptr %sp
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

; Column-major state: byte(r, c) = st[4*c + r]
define internal void @aes_shift_rows(ptr %st) {
entry:
  ; Row 1: left by 1: (1,5,9,13) -> (5,9,13,1)
  %p1  = getelementptr i8, ptr %st, i64 1
  %p5  = getelementptr i8, ptr %st, i64 5
  %p9  = getelementptr i8, ptr %st, i64 9
  %p13 = getelementptr i8, ptr %st, i64 13
  %v1  = load i8, ptr %p1
  %v5  = load i8, ptr %p5
  %v9  = load i8, ptr %p9
  %v13 = load i8, ptr %p13
  store i8 %v5,  ptr %p1
  store i8 %v9,  ptr %p5
  store i8 %v13, ptr %p9
  store i8 %v1,  ptr %p13
  ; Row 2: left by 2: (2,6,10,14) -> (10,14,2,6)
  %p2  = getelementptr i8, ptr %st, i64 2
  %p6  = getelementptr i8, ptr %st, i64 6
  %p10 = getelementptr i8, ptr %st, i64 10
  %p14 = getelementptr i8, ptr %st, i64 14
  %v2  = load i8, ptr %p2
  %v6  = load i8, ptr %p6
  %v10 = load i8, ptr %p10
  %v14 = load i8, ptr %p14
  store i8 %v10, ptr %p2
  store i8 %v14, ptr %p6
  store i8 %v2,  ptr %p10
  store i8 %v6,  ptr %p14
  ; Row 3: left by 3 (right by 1): (3,7,11,15) -> (15,3,7,11)
  %p3  = getelementptr i8, ptr %st, i64 3
  %p7  = getelementptr i8, ptr %st, i64 7
  %p11 = getelementptr i8, ptr %st, i64 11
  %p15 = getelementptr i8, ptr %st, i64 15
  %v3  = load i8, ptr %p3
  %v7  = load i8, ptr %p7
  %v11 = load i8, ptr %p11
  %v15 = load i8, ptr %p15
  store i8 %v15, ptr %p3
  store i8 %v3,  ptr %p7
  store i8 %v7,  ptr %p11
  store i8 %v11, ptr %p15
  ret void
}

define internal void @aes_inv_shift_rows(ptr %st) {
entry:
  ; Row 1: right by 1: (1,5,9,13) -> (13,1,5,9)
  %p1  = getelementptr i8, ptr %st, i64 1
  %p5  = getelementptr i8, ptr %st, i64 5
  %p9  = getelementptr i8, ptr %st, i64 9
  %p13 = getelementptr i8, ptr %st, i64 13
  %v1  = load i8, ptr %p1
  %v5  = load i8, ptr %p5
  %v9  = load i8, ptr %p9
  %v13 = load i8, ptr %p13
  store i8 %v13, ptr %p1
  store i8 %v1,  ptr %p5
  store i8 %v5,  ptr %p9
  store i8 %v9,  ptr %p13
  ; Row 2: right by 2: (2,6,10,14) -> (10,14,2,6)
  %p2  = getelementptr i8, ptr %st, i64 2
  %p6  = getelementptr i8, ptr %st, i64 6
  %p10 = getelementptr i8, ptr %st, i64 10
  %p14 = getelementptr i8, ptr %st, i64 14
  %v2  = load i8, ptr %p2
  %v6  = load i8, ptr %p6
  %v10 = load i8, ptr %p10
  %v14 = load i8, ptr %p14
  store i8 %v10, ptr %p2
  store i8 %v14, ptr %p6
  store i8 %v2,  ptr %p10
  store i8 %v6,  ptr %p14
  ; Row 3: right by 3 (left by 1): (3,7,11,15) -> (7,11,15,3)
  %p3  = getelementptr i8, ptr %st, i64 3
  %p7  = getelementptr i8, ptr %st, i64 7
  %p11 = getelementptr i8, ptr %st, i64 11
  %p15 = getelementptr i8, ptr %st, i64 15
  %v3  = load i8, ptr %p3
  %v7  = load i8, ptr %p7
  %v11 = load i8, ptr %p11
  %v15 = load i8, ptr %p15
  store i8 %v7,  ptr %p3
  store i8 %v11, ptr %p7
  store i8 %v15, ptr %p11
  store i8 %v3,  ptr %p15
  ret void
}

define internal void @aes_mix_columns(ptr %st) {
entry:
  br label %loop
loop:
  %col = phi i64 [ 0, %entry ], [ %ncol, %body ]
  %c = icmp slt i64 %col, 4
  br i1 %c, label %body, label %done
body:
  %off = shl i64 %col, 2
  %p0 = getelementptr i8, ptr %st, i64 %off
  %o1 = add i64 %off, 1
  %o2 = add i64 %off, 2
  %o3 = add i64 %off, 3
  %p1 = getelementptr i8, ptr %st, i64 %o1
  %p2 = getelementptr i8, ptr %st, i64 %o2
  %p3 = getelementptr i8, ptr %st, i64 %o3
  %s0 = load i8, ptr %p0
  %s1 = load i8, ptr %p1
  %s2 = load i8, ptr %p2
  %s3 = load i8, ptr %p3
  %t01 = xor i8 %s0, %s1
  %t23 = xor i8 %s2, %s3
  %t   = xor i8 %t01, %t23
  %d0  = xor i8 %s0, %s1
  %x0  = call i8 @aes_xtime(i8 %d0)
  %n0a = xor i8 %s0, %t
  %n0  = xor i8 %n0a, %x0
  %d1  = xor i8 %s1, %s2
  %x1  = call i8 @aes_xtime(i8 %d1)
  %n1a = xor i8 %s1, %t
  %n1  = xor i8 %n1a, %x1
  %d2  = xor i8 %s2, %s3
  %x2  = call i8 @aes_xtime(i8 %d2)
  %n2a = xor i8 %s2, %t
  %n2  = xor i8 %n2a, %x2
  %d3  = xor i8 %s3, %s0
  %x3  = call i8 @aes_xtime(i8 %d3)
  %n3a = xor i8 %s3, %t
  %n3  = xor i8 %n3a, %x3
  store i8 %n0, ptr %p0
  store i8 %n1, ptr %p1
  store i8 %n2, ptr %p2
  store i8 %n3, ptr %p3
  %ncol = add i64 %col, 1
  br label %loop
done:
  ret void
}

define internal void @aes_inv_mix_columns(ptr %st) {
entry:
  br label %loop
loop:
  %col = phi i64 [ 0, %entry ], [ %ncol, %body ]
  %c = icmp slt i64 %col, 4
  br i1 %c, label %body, label %done
body:
  %off = shl i64 %col, 2
  %p0 = getelementptr i8, ptr %st, i64 %off
  %o1 = add i64 %off, 1
  %o2 = add i64 %off, 2
  %o3 = add i64 %off, 3
  %p1 = getelementptr i8, ptr %st, i64 %o1
  %p2 = getelementptr i8, ptr %st, i64 %o2
  %p3 = getelementptr i8, ptr %st, i64 %o3
  %s0 = load i8, ptr %p0
  %s1 = load i8, ptr %p1
  %s2 = load i8, ptr %p2
  %s3 = load i8, ptr %p3
  ; n0 = 14*s0 ^ 11*s1 ^ 13*s2 ^ 9*s3
  %a0 = call i8 @aes_gmul(i8 %s0, i8 14)
  %a1 = call i8 @aes_gmul(i8 %s1, i8 11)
  %a2 = call i8 @aes_gmul(i8 %s2, i8 13)
  %a3 = call i8 @aes_gmul(i8 %s3, i8 9)
  %n0x = xor i8 %a0, %a1
  %n0y = xor i8 %a2, %a3
  %n0  = xor i8 %n0x, %n0y
  ; n1 = 9*s0 ^ 14*s1 ^ 11*s2 ^ 13*s3
  %b0 = call i8 @aes_gmul(i8 %s0, i8 9)
  %b1 = call i8 @aes_gmul(i8 %s1, i8 14)
  %b2 = call i8 @aes_gmul(i8 %s2, i8 11)
  %b3 = call i8 @aes_gmul(i8 %s3, i8 13)
  %n1x = xor i8 %b0, %b1
  %n1y = xor i8 %b2, %b3
  %n1  = xor i8 %n1x, %n1y
  ; n2 = 13*s0 ^ 9*s1 ^ 14*s2 ^ 11*s3
  %c0 = call i8 @aes_gmul(i8 %s0, i8 13)
  %c1 = call i8 @aes_gmul(i8 %s1, i8 9)
  %c2 = call i8 @aes_gmul(i8 %s2, i8 14)
  %c3 = call i8 @aes_gmul(i8 %s3, i8 11)
  %n2x = xor i8 %c0, %c1
  %n2y = xor i8 %c2, %c3
  %n2  = xor i8 %n2x, %n2y
  ; n3 = 11*s0 ^ 13*s1 ^ 9*s2 ^ 14*s3
  %d0 = call i8 @aes_gmul(i8 %s0, i8 11)
  %d1 = call i8 @aes_gmul(i8 %s1, i8 13)
  %d2 = call i8 @aes_gmul(i8 %s2, i8 9)
  %d3 = call i8 @aes_gmul(i8 %s3, i8 14)
  %n3x = xor i8 %d0, %d1
  %n3y = xor i8 %d2, %d3
  %n3  = xor i8 %n3x, %n3y
  store i8 %n0, ptr %p0
  store i8 %n1, ptr %p1
  store i8 %n2, ptr %p2
  store i8 %n3, ptr %p3
  %ncol = add i64 %col, 1
  br label %loop
done:
  ret void
}

define internal void @aes_encrypt_block(ptr %in16, ptr %out16, ptr %rk, i32 %nr) {
entry:
  %st = alloca [16 x i8], align 4
  call void @cr_copy(ptr %st, ptr %in16, i64 16)
  call void @aes_add_round_key(ptr %st, ptr %rk, i32 0)
  br label %rloop
rloop:
  %r = phi i32 [ 1, %entry ], [ %nr_next, %rbody ]
  %c = icmp slt i32 %r, %nr
  br i1 %c, label %rbody, label %final
rbody:
  call void @aes_sub_bytes(ptr %st, ptr @.aes_sbox)
  call void @aes_shift_rows(ptr %st)
  call void @aes_mix_columns(ptr %st)
  call void @aes_add_round_key(ptr %st, ptr %rk, i32 %r)
  %nr_next = add i32 %r, 1
  br label %rloop
final:
  call void @aes_sub_bytes(ptr %st, ptr @.aes_sbox)
  call void @aes_shift_rows(ptr %st)
  call void @aes_add_round_key(ptr %st, ptr %rk, i32 %nr)
  call void @cr_copy(ptr %out16, ptr %st, i64 16)
  ret void
}

define internal void @aes_decrypt_block(ptr %in16, ptr %out16, ptr %rk, i32 %nr) {
entry:
  %st = alloca [16 x i8], align 4
  call void @cr_copy(ptr %st, ptr %in16, i64 16)
  call void @aes_add_round_key(ptr %st, ptr %rk, i32 %nr)
  %r0 = sub i32 %nr, 1
  br label %rloop
rloop:
  %r = phi i32 [ %r0, %entry ], [ %rnext, %rbody ]
  %c = icmp sgt i32 %r, 0
  br i1 %c, label %rbody, label %final
rbody:
  call void @aes_inv_shift_rows(ptr %st)
  call void @aes_sub_bytes(ptr %st, ptr @.aes_inv_sbox)
  call void @aes_add_round_key(ptr %st, ptr %rk, i32 %r)
  call void @aes_inv_mix_columns(ptr %st)
  %rnext = sub i32 %r, 1
  br label %rloop
final:
  call void @aes_inv_shift_rows(ptr %st)
  call void @aes_sub_bytes(ptr %st, ptr @.aes_inv_sbox)
  call void @aes_add_round_key(ptr %st, ptr %rk, i32 0)
  call void @cr_copy(ptr %out16, ptr %st, i64 16)
  ret void
}

define internal void @aes_inc_ctr(ptr %ctr) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 15, %entry ], [ %ni, %carry ]
  %c = icmp sge i64 %i, 0
  br i1 %c, label %body, label %done
body:
  %p = getelementptr i8, ptr %ctr, i64 %i
  %v = load i8, ptr %p
  %nv = add i8 %v, 1
  store i8 %nv, ptr %p
  %wrap = icmp eq i8 %nv, 0
  br i1 %wrap, label %carry, label %done
carry:
  %ni = sub i64 %i, 1
  br label %loop
done:
  ret void
}

define void @crypto_aes_ctr(ptr %key, i32 %kbits, ptr %iv16, ptr %in, ptr %out, i64 %len) {
entry:
  %rk  = alloca [60 x i32], align 4
  %ctr = alloca [16 x i8], align 4
  %ks  = alloca [16 x i8], align 4
  %nr  = call i32 @aes_key_expand(ptr %key, i32 %kbits, ptr %rk)
  %ok  = icmp sgt i32 %nr, 0
  br i1 %ok, label %start, label %done
start:
  call void @cr_copy(ptr %ctr, ptr %iv16, i64 16)
  br label %bloop
bloop:
  %off = phi i64 [ 0, %start ], [ %noff, %bnext ]
  %more = icmp slt i64 %off, %len
  br i1 %more, label %bbody, label %done
bbody:
  call void @aes_encrypt_block(ptr %ctr, ptr %ks, ptr %rk, i32 %nr)
  %rem = sub i64 %len, %off
  %lt16 = icmp slt i64 %rem, 16
  %chunk = select i1 %lt16, i64 %rem, i64 16
  br label %xloop
xloop:
  %j = phi i64 [ 0, %bbody ], [ %nj, %xbody ]
  %xc = icmp slt i64 %j, %chunk
  br i1 %xc, label %xbody, label %bnext
xbody:
  %ioff = add i64 %off, %j
  %ip = getelementptr i8, ptr %in, i64 %ioff
  %kp = getelementptr i8, ptr %ks, i64 %j
  %op = getelementptr i8, ptr %out, i64 %ioff
  %iv = load i8, ptr %ip
  %kv = load i8, ptr %kp
  %xv = xor i8 %iv, %kv
  store i8 %xv, ptr %op
  %nj = add i64 %j, 1
  br label %xloop
bnext:
  call void @aes_inc_ctr(ptr %ctr)
  %noff = add i64 %off, 16
  br label %bloop
done:
  ret void
}

define i64 @crypto_aes_cbc(ptr %key, i32 %kbits, ptr %iv16, ptr %in, ptr %out, i64 %len, i32 %encrypt) {
entry:
  %neg = icmp slt i64 %len, 0
  %rem = and i64 %len, 15
  %bad_len = icmp ne i64 %rem, 0
  %bad0 = or i1 %neg, %bad_len
  br i1 %bad0, label %err, label %expand
err:
  ret i64 -1
expand:
  %rk   = alloca [60 x i32], align 4
  %prev = alloca [16 x i8], align 4
  %tmp  = alloca [16 x i8], align 4
  %ct   = alloca [16 x i8], align 4
  %nr   = call i32 @aes_key_expand(ptr %key, i32 %kbits, ptr %rk)
  %ok   = icmp sgt i32 %nr, 0
  br i1 %ok, label %init, label %err
init:
  call void @cr_copy(ptr %prev, ptr %iv16, i64 16)
  %is_enc = icmp ne i32 %encrypt, 0
  br i1 %is_enc, label %enc_loop, label %dec_loop

enc_loop:
  %eoff = phi i64 [ 0, %init ], [ %enoff, %enc_next ]
  %ec = icmp slt i64 %eoff, %len
  br i1 %ec, label %enc_xor, label %done
enc_xor:
  %ej = phi i64 [ 0, %enc_loop ], [ %enj, %enc_xbody ]
  %exc = icmp slt i64 %ej, 16
  br i1 %exc, label %enc_xbody, label %enc_next
enc_xbody:
  %eio = add i64 %eoff, %ej
  %eip = getelementptr i8, ptr %in, i64 %eio
  %epp = getelementptr i8, ptr %prev, i64 %ej
  %etp = getelementptr i8, ptr %tmp, i64 %ej
  %eiv = load i8, ptr %eip
  %epv = load i8, ptr %epp
  %exv = xor i8 %eiv, %epv
  store i8 %exv, ptr %etp
  %enj = add i64 %ej, 1
  br label %enc_xor
enc_next:
  %eop = getelementptr i8, ptr %out, i64 %eoff
  call void @aes_encrypt_block(ptr %tmp, ptr %eop, ptr %rk, i32 %nr)
  call void @cr_copy(ptr %prev, ptr %eop, i64 16)
  %enoff = add i64 %eoff, 16
  br label %enc_loop

dec_loop:
  %doff = phi i64 [ 0, %init ], [ %dnoff, %dec_next ]
  %dc = icmp slt i64 %doff, %len
  br i1 %dc, label %dec_blk, label %done
dec_blk:
  %dip = getelementptr i8, ptr %in, i64 %doff
  call void @cr_copy(ptr %ct, ptr %dip, i64 16)
  call void @aes_decrypt_block(ptr %ct, ptr %tmp, ptr %rk, i32 %nr)
  br label %dec_xor
dec_xor:
  %dj = phi i64 [ 0, %dec_blk ], [ %dnj, %dec_xbody ]
  %dxc = icmp slt i64 %dj, 16
  br i1 %dxc, label %dec_xbody, label %dec_next
dec_xbody:
  %dio = add i64 %doff, %dj
  %dtp = getelementptr i8, ptr %tmp, i64 %dj
  %dpp = getelementptr i8, ptr %prev, i64 %dj
  %dop = getelementptr i8, ptr %out, i64 %dio
  %dtv = load i8, ptr %dtp
  %dpv = load i8, ptr %dpp
  %dxv = xor i8 %dtv, %dpv
  store i8 %dxv, ptr %dop
  %dnj = add i64 %dj, 1
  br label %dec_xor
dec_next:
  call void @cr_copy(ptr %prev, ptr %ct, i64 16)
  %dnoff = add i64 %doff, 16
  br label %dec_loop

done:
  ret i64 0
}
