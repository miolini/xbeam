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

; =============================================================================
; Internal Little-Endian & Constant-Time Helpers (for AEAD / X25519 / Ed25519)
; =============================================================================

define internal i32 @cr_load_le32(ptr %p) {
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
  %s1 = shl i32 %z1, 8
  %s2 = shl i32 %z2, 16
  %s3 = shl i32 %z3, 24
  %r0 = or i32 %z0, %s1
  %r1 = or i32 %r0, %s2
  %r2 = or i32 %r1, %s3
  ret i32 %r2
}

define internal void @cr_store_le32(ptr %p, i32 %v) {
entry:
  %b0 = trunc i32 %v to i8
  %s1 = lshr i32 %v, 8
  %s2 = lshr i32 %v, 16
  %s3 = lshr i32 %v, 24
  %b1 = trunc i32 %s1 to i8
  %b2 = trunc i32 %s2 to i8
  %b3 = trunc i32 %s3 to i8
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

define internal i64 @cr_load_le64(ptr %p) {
entry:
  %lo = call i32 @cr_load_le32(ptr %p)
  %p4 = getelementptr i8, ptr %p, i64 4
  %hi = call i32 @cr_load_le32(ptr %p4)
  %lo64 = zext i32 %lo to i64
  %hi64 = zext i32 %hi to i64
  %sh = shl i64 %hi64, 32
  %r = or i64 %lo64, %sh
  ret i64 %r
}

define internal void @cr_store_le64(ptr %p, i64 %v) {
entry:
  %lo = trunc i64 %v to i32
  %hi64 = lshr i64 %v, 32
  %hi = trunc i64 %hi64 to i32
  call void @cr_store_le32(ptr %p, i32 %lo)
  %p4 = getelementptr i8, ptr %p, i64 4
  call void @cr_store_le32(ptr %p4, i32 %hi)
  ret void
}

; Constant-time byte compare: returns 0 if equal, non-zero if different.
define internal i32 @cr_ct_memcmp(ptr %a, ptr %b, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %diff = phi i32 [ 0, %entry ], [ %ndiff, %body ]
  %c = icmp slt i64 %i, %n
  br i1 %c, label %body, label %done
body:
  %ap = getelementptr i8, ptr %a, i64 %i
  %bp = getelementptr i8, ptr %b, i64 %i
  %av = load i8, ptr %ap
  %bv = load i8, ptr %bp
  %x  = xor i8 %av, %bv
  %xz = zext i8 %x to i32
  %ndiff = or i32 %diff, %xz
  %ni = add i64 %i, 1
  br label %loop
done:
  ret i32 %diff
}

; =============================================================================
; NIST SP 800-38D AES-GCM (AES-128 / AES-192 / AES-256)
; =============================================================================

; GF(2^128) multiplication: out = x * y (NIST SP 800-38D Algorithm 1)
define internal void @gcm_mul(ptr %x16, ptr %y16, ptr %out16) {
entry:
  %vh0 = call i64 @cr_load_be64(ptr %y16)
  %yp8 = getelementptr i8, ptr %y16, i64 8
  %vl0 = call i64 @cr_load_be64(ptr %yp8)
  br label %loop
loop:
  %i  = phi i64 [ 0, %entry ], [ %ni, %body ]
  %zh = phi i64 [ 0, %entry ], [ %nzh, %body ]
  %zl = phi i64 [ 0, %entry ], [ %nzl, %body ]
  %vh = phi i64 [ %vh0, %entry ], [ %nvh, %body ]
  %vl = phi i64 [ %vl0, %entry ], [ %nvl, %body ]
  %c  = icmp slt i64 %i, 128
  br i1 %c, label %body, label %done
body:
  %byte_i = lshr i64 %i, 3
  %bit_i  = and i64 %i, 7
  %shift  = sub i64 7, %bit_i
  %xp     = getelementptr i8, ptr %x16, i64 %byte_i
  %xb     = load i8, ptr %xp
  %x64    = zext i8 %xb to i64
  %xs     = lshr i64 %x64, %shift
  %xbit   = and i64 %xs, 1
  %is1    = icmp ne i64 %xbit, 0
  %zhx    = xor i64 %zh, %vh
  %zlx    = xor i64 %zl, %vl
  %nzh    = select i1 %is1, i64 %zhx, i64 %zh
  %nzl    = select i1 %is1, i64 %zlx, i64 %zl
  %lsb    = and i64 %vl, 1
  %vl_s   = lshr i64 %vl, 1
  %vh_c   = shl i64 %vh, 63
  %nvl    = or i64 %vl_s, %vh_c
  %vh_s   = lshr i64 %vh, 1
  %vh_r   = xor i64 %vh_s, -2233785415175766016 ; 0xE100000000000000
  %has_r  = icmp ne i64 %lsb, 0
  %nvh    = select i1 %has_r, i64 %vh_r, i64 %vh_s
  %ni     = add i64 %i, 1
  br label %loop
done:
  call void @cr_store_be64(ptr %out16, i64 %zh)
  %op8 = getelementptr i8, ptr %out16, i64 8
  call void @cr_store_be64(ptr %op8, i64 %zl)
  ret void
}

define internal void @gcm_ghash_update(ptr %state16, ptr %h16, ptr %data, i64 %len) {
entry:
  %blk = alloca [16 x i8], align 8
  br label %loop
loop:
  %off = phi i64 [ 0, %entry ], [ %noff, %after_mul ]
  %c   = icmp slt i64 %off, %len
  br i1 %c, label %body, label %done
body:
  call void @cr_zero(ptr %blk, i64 16)
  %rem  = sub i64 %len, %off
  %lt16 = icmp slt i64 %rem, 16
  %take = select i1 %lt16, i64 %rem, i64 16
  %dp   = getelementptr i8, ptr %data, i64 %off
  call void @cr_copy(ptr %blk, ptr %dp, i64 %take)
  br label %xloop
xloop:
  %j  = phi i64 [ 0, %body ], [ %nj, %xbody ]
  %xc = icmp slt i64 %j, 16
  br i1 %xc, label %xbody, label %after_mul
xbody:
  %sp = getelementptr i8, ptr %state16, i64 %j
  %bp = getelementptr i8, ptr %blk, i64 %j
  %sv = load i8, ptr %sp
  %bv = load i8, ptr %bp
  %xv = xor i8 %sv, %bv
  store i8 %xv, ptr %sp
  %nj = add i64 %j, 1
  br label %xloop
after_mul:
  call void @gcm_mul(ptr %state16, ptr %h16, ptr %state16)
  %noff = add i64 %off, 16
  br label %loop
done:
  ret void
}

define internal void @gcm_inc32(ptr %ctr16) {
entry:
  %p12 = getelementptr i8, ptr %ctr16, i64 12
  %v   = call i32 @cr_load_be32(ptr %p12)
  %nv  = add i32 %v, 1
  call void @cr_store_be32(ptr %p12, i32 %nv)
  ret void
}

define internal void @gcm_gctr(ptr %rk, i32 %nr, ptr %icb16, ptr %in, ptr %out, i64 %len) {
entry:
  %ctr = alloca [16 x i8], align 4
  %ks  = alloca [16 x i8], align 4
  call void @cr_copy(ptr %ctr, ptr %icb16, i64 16)
  br label %bloop
bloop:
  %off  = phi i64 [ 0, %entry ], [ %noff, %bnext ]
  %more = icmp slt i64 %off, %len
  br i1 %more, label %bbody, label %done
bbody:
  call void @aes_encrypt_block(ptr %ctr, ptr %ks, ptr %rk, i32 %nr)
  %rem   = sub i64 %len, %off
  %lt16  = icmp slt i64 %rem, 16
  %chunk = select i1 %lt16, i64 %rem, i64 16
  br label %xloop
xloop:
  %j  = phi i64 [ 0, %bbody ], [ %nj, %xbody ]
  %xc = icmp slt i64 %j, %chunk
  br i1 %xc, label %xbody, label %bnext
xbody:
  %ioff = add i64 %off, %j
  %ip   = getelementptr i8, ptr %in, i64 %ioff
  %kp   = getelementptr i8, ptr %ks, i64 %j
  %op   = getelementptr i8, ptr %out, i64 %ioff
  %iv   = load i8, ptr %ip
  %kv   = load i8, ptr %kp
  %xv   = xor i8 %iv, %kv
  store i8 %xv, ptr %op
  %nj   = add i64 %j, 1
  br label %xloop
bnext:
  call void @gcm_inc32(ptr %ctr)
  %noff = add i64 %off, 16
  br label %bloop
done:
  ret void
}

define i64 @crypto_aes_gcm(ptr %key, i32 %kbits, ptr %iv, i64 %iv_len,
                           ptr %aad, i64 %aad_len, ptr %in, i64 %len,
                           ptr %out, ptr %tag16, i32 %encrypt) {
entry:
  %bad_iv = icmp sle i64 %iv_len, 0
  %bad_l  = icmp slt i64 %len, 0
  %bad_a  = icmp slt i64 %aad_len, 0
  %b0 = or i1 %bad_iv, %bad_l
  %b1 = or i1 %b0, %bad_a
  br i1 %b1, label %err, label %expand
err:
  ret i64 -1
expand:
  %rk   = alloca [60 x i32], align 4
  %zero = alloca [16 x i8], align 8
  %h    = alloca [16 x i8], align 8
  %j0   = alloca [16 x i8], align 8
  %ctr  = alloca [16 x i8], align 8
  %s    = alloca [16 x i8], align 8
  %lb   = alloca [16 x i8], align 8
  %ctag = alloca [16 x i8], align 8
  %nr   = call i32 @aes_key_expand(ptr %key, i32 %kbits, ptr %rk)
  %ok   = icmp sgt i32 %nr, 0
  br i1 %ok, label %init_h, label %err
init_h:
  call void @cr_zero(ptr %zero, i64 16)
  call void @aes_encrypt_block(ptr %zero, ptr %h, ptr %rk, i32 %nr)
  %is12 = icmp eq i64 %iv_len, 12
  br i1 %is12, label %j0_12, label %j0_gen
j0_12:
  call void @cr_copy(ptr %j0, ptr %iv, i64 12)
  %j12 = getelementptr i8, ptr %j0, i64 12
  call void @cr_store_be32(ptr %j12, i32 1)
  br label %run
j0_gen:
  call void @cr_zero(ptr %j0, i64 16)
  call void @gcm_ghash_update(ptr %j0, ptr %h, ptr %iv, i64 %iv_len)
  call void @cr_zero(ptr %lb, i64 8)
  %iv_bits = shl i64 %iv_len, 3
  %lb8 = getelementptr i8, ptr %lb, i64 8
  call void @cr_store_be64(ptr %lb8, i64 %iv_bits)
  call void @gcm_ghash_update(ptr %j0, ptr %h, ptr %lb, i64 16)
  br label %run
run:
  call void @cr_copy(ptr %ctr, ptr %j0, i64 16)
  call void @gcm_inc32(ptr %ctr)
  %is_enc = icmp ne i32 %encrypt, 0
  br i1 %is_enc, label %do_enc, label %do_dec
do_enc:
  call void @gcm_gctr(ptr %rk, i32 %nr, ptr %ctr, ptr %in, ptr %out, i64 %len)
  call void @cr_zero(ptr %s, i64 16)
  call void @gcm_ghash_update(ptr %s, ptr %h, ptr %aad, i64 %aad_len)
  call void @gcm_ghash_update(ptr %s, ptr %h, ptr %out, i64 %len)
  %ab_e = shl i64 %aad_len, 3
  %cb_e = shl i64 %len, 3
  call void @cr_store_be64(ptr %lb, i64 %ab_e)
  %lbe8 = getelementptr i8, ptr %lb, i64 8
  call void @cr_store_be64(ptr %lbe8, i64 %cb_e)
  call void @gcm_ghash_update(ptr %s, ptr %h, ptr %lb, i64 16)
  call void @gcm_gctr(ptr %rk, i32 %nr, ptr %j0, ptr %s, ptr %tag16, i64 16)
  ret i64 0
do_dec:
  call void @cr_zero(ptr %s, i64 16)
  call void @gcm_ghash_update(ptr %s, ptr %h, ptr %aad, i64 %aad_len)
  call void @gcm_ghash_update(ptr %s, ptr %h, ptr %in, i64 %len)
  %ab_d = shl i64 %aad_len, 3
  %cb_d = shl i64 %len, 3
  call void @cr_store_be64(ptr %lb, i64 %ab_d)
  %lbd8 = getelementptr i8, ptr %lb, i64 8
  call void @cr_store_be64(ptr %lbd8, i64 %cb_d)
  call void @gcm_ghash_update(ptr %s, ptr %h, ptr %lb, i64 16)
  call void @gcm_gctr(ptr %rk, i32 %nr, ptr %j0, ptr %s, ptr %ctag, i64 16)
  %diff = call i32 @cr_ct_memcmp(ptr %ctag, ptr %tag16, i64 16)
  %bad_tag = icmp ne i32 %diff, 0
  br i1 %bad_tag, label %err, label %dec_ok
dec_ok:
  call void @gcm_gctr(ptr %rk, i32 %nr, ptr %ctr, ptr %in, ptr %out, i64 %len)
  ret i64 0
}

; =============================================================================
; RFC 8439 ChaCha20-Poly1305 AEAD
; =============================================================================

define internal void @chacha_qr(ptr %st, i64 %ai, i64 %bi, i64 %ci, i64 %di) {
entry:
  %pa = getelementptr i32, ptr %st, i64 %ai
  %pb = getelementptr i32, ptr %st, i64 %bi
  %pc = getelementptr i32, ptr %st, i64 %ci
  %pd = getelementptr i32, ptr %st, i64 %di
  %a0 = load i32, ptr %pa
  %b0 = load i32, ptr %pb
  %c0 = load i32, ptr %pc
  %d0 = load i32, ptr %pd
  ; a += b; d ^= a; d <<<= 16
  %a1 = add i32 %a0, %b0
  %d1 = xor i32 %d0, %a1
  %d2 = call i32 @cr_rotl32(i32 %d1, i32 16)
  ; c += d; b ^= c; b <<<= 12
  %c1 = add i32 %c0, %d2
  %b1 = xor i32 %b0, %c1
  %b2 = call i32 @cr_rotl32(i32 %b1, i32 12)
  ; a += b; d ^= a; d <<<= 8
  %a2 = add i32 %a1, %b2
  %d3 = xor i32 %d2, %a2
  %d4 = call i32 @cr_rotl32(i32 %d3, i32 8)
  ; c += d; b ^= c; b <<<= 7
  %c2 = add i32 %c1, %d4
  %b3 = xor i32 %b2, %c2
  %b4 = call i32 @cr_rotl32(i32 %b3, i32 7)
  store i32 %a2, ptr %pa
  store i32 %b4, ptr %pb
  store i32 %c2, ptr %pc
  store i32 %d4, ptr %pd
  ret void
}

define internal void @chacha20_block(ptr %key32, i32 %counter, ptr %nonce12, ptr %out64) {
entry:
  %init = alloca [16 x i32], align 4
  %work = alloca [16 x i32], align 4
  ; Constants "expand 32-byte k"
  %i0 = getelementptr i32, ptr %init, i64 0
  %i1 = getelementptr i32, ptr %init, i64 1
  %i2 = getelementptr i32, ptr %init, i64 2
  %i3 = getelementptr i32, ptr %init, i64 3
  store i32 1634760805, ptr %i0
  store i32 857760878,  ptr %i1
  store i32 2036477234, ptr %i2
  store i32 1797285236, ptr %i3
  br label %kloop
kloop:
  %ki = phi i64 [ 0, %entry ], [ %nki, %kbody ]
  %kc = icmp slt i64 %ki, 8
  br i1 %kc, label %kbody, label %set_cn
kbody:
  %ko = shl i64 %ki, 2
  %kp = getelementptr i8, ptr %key32, i64 %ko
  %kv = call i32 @cr_load_le32(ptr %kp)
  %ti = add i64 %ki, 4
  %ip = getelementptr i32, ptr %init, i64 %ti
  store i32 %kv, ptr %ip
  %nki = add i64 %ki, 1
  br label %kloop
set_cn:
  %i12 = getelementptr i32, ptr %init, i64 12
  store i32 %counter, ptr %i12
  %n0 = call i32 @cr_load_le32(ptr %nonce12)
  %np4 = getelementptr i8, ptr %nonce12, i64 4
  %n1 = call i32 @cr_load_le32(ptr %np4)
  %np8 = getelementptr i8, ptr %nonce12, i64 8
  %n2 = call i32 @cr_load_le32(ptr %np8)
  %i13 = getelementptr i32, ptr %init, i64 13
  %i14 = getelementptr i32, ptr %init, i64 14
  %i15 = getelementptr i32, ptr %init, i64 15
  store i32 %n0, ptr %i13
  store i32 %n1, ptr %i14
  store i32 %n2, ptr %i15
  call void @cr_copy(ptr %work, ptr %init, i64 64)
  br label %rloop
rloop:
  %r = phi i32 [ 0, %set_cn ], [ %nr, %rbody ]
  %rc = icmp slt i32 %r, 10
  br i1 %rc, label %rbody, label %add_init
rbody:
  call void @chacha_qr(ptr %work, i64 0, i64 4, i64 8,  i64 12)
  call void @chacha_qr(ptr %work, i64 1, i64 5, i64 9,  i64 13)
  call void @chacha_qr(ptr %work, i64 2, i64 6, i64 10, i64 14)
  call void @chacha_qr(ptr %work, i64 3, i64 7, i64 11, i64 15)
  call void @chacha_qr(ptr %work, i64 0, i64 5, i64 10, i64 15)
  call void @chacha_qr(ptr %work, i64 1, i64 6, i64 11, i64 12)
  call void @chacha_qr(ptr %work, i64 2, i64 7, i64 8,  i64 13)
  call void @chacha_qr(ptr %work, i64 3, i64 4, i64 9,  i64 14)
  %nr = add i32 %r, 1
  br label %rloop
add_init:
  br label %eloop
eloop:
  %ei = phi i64 [ 0, %add_init ], [ %nei, %ebody ]
  %ec = icmp slt i64 %ei, 16
  br i1 %ec, label %ebody, label %done
ebody:
  %wp = getelementptr i32, ptr %work, i64 %ei
  %sp = getelementptr i32, ptr %init, i64 %ei
  %wv = load i32, ptr %wp
  %sv = load i32, ptr %sp
  %av = add i32 %wv, %sv
  %oo = shl i64 %ei, 2
  %op = getelementptr i8, ptr %out64, i64 %oo
  call void @cr_store_le32(ptr %op, i32 %av)
  %nei = add i64 %ei, 1
  br label %eloop
done:
  ret void
}

define internal void @chacha20_xor(ptr %key32, i32 %init_ctr, ptr %nonce12, ptr %in, ptr %out, i64 %len) {
entry:
  %ks = alloca [64 x i8], align 4
  br label %bloop
bloop:
  %off  = phi i64 [ 0, %entry ], [ %noff, %bnext ]
  %ctr  = phi i32 [ %init_ctr, %entry ], [ %nctr, %bnext ]
  %more = icmp slt i64 %off, %len
  br i1 %more, label %bbody, label %done
bbody:
  call void @chacha20_block(ptr %key32, i32 %ctr, ptr %nonce12, ptr %ks)
  %rem   = sub i64 %len, %off
  %lt64  = icmp slt i64 %rem, 64
  %chunk = select i1 %lt64, i64 %rem, i64 64
  br label %xloop
xloop:
  %j  = phi i64 [ 0, %bbody ], [ %nj, %xbody ]
  %xc = icmp slt i64 %j, %chunk
  br i1 %xc, label %xbody, label %bnext
xbody:
  %ioff = add i64 %off, %j
  %ip   = getelementptr i8, ptr %in, i64 %ioff
  %kp   = getelementptr i8, ptr %ks, i64 %j
  %op   = getelementptr i8, ptr %out, i64 %ioff
  %iv   = load i8, ptr %ip
  %kv   = load i8, ptr %kp
  %xv   = xor i8 %iv, %kv
  store i8 %xv, ptr %op
  %nj   = add i64 %j, 1
  br label %xloop
bnext:
  %nctr = add i32 %ctr, 1
  %noff = add i64 %off, 64
  br label %bloop
done:
  ret void
}

; Poly1305 single 16-byte block accumulate (5x26-bit limbs, pure i64, zero udiv i128)
; h[0..4], r[0..4] (clamped), s[0..3] = 5*r[1..4], blk16 (16 bytes), hibit = 1<<24 or 0
define internal void @poly1305_block(ptr %h, ptr %r, ptr %blk16, i64 %hibit) {
entry:
  %t0 = call i32 @cr_load_le32(ptr %blk16)
  %p4 = getelementptr i8, ptr %blk16, i64 4
  %t1 = call i32 @cr_load_le32(ptr %p4)
  %p8 = getelementptr i8, ptr %blk16, i64 8
  %t2 = call i32 @cr_load_le32(ptr %p8)
  %p12 = getelementptr i8, ptr %blk16, i64 12
  %t3 = call i32 @cr_load_le32(ptr %p12)
  %u0 = zext i32 %t0 to i64
  %u1 = zext i32 %t1 to i64
  %u2 = zext i32 %t2 to i64
  %u3 = zext i32 %t3 to i64
  ; Unpack 128-bit block into 5x26-bit limbs + hibit
  %b0 = and i64 %u0, 67108863
  %b1a = lshr i64 %u0, 26
  %b1b = shl i64 %u1, 6
  %b1c = or i64 %b1a, %b1b
  %b1 = and i64 %b1c, 67108863
  %b2a = lshr i64 %u1, 20
  %b2b = shl i64 %u2, 12
  %b2c = or i64 %b2a, %b2b
  %b2 = and i64 %b2c, 67108863
  %b3a = lshr i64 %u2, 14
  %b3b = shl i64 %u3, 18
  %b3c = or i64 %b3a, %b3b
  %b3 = and i64 %b3c, 67108863
  %b4a = lshr i64 %u3, 8
  %b4  = or i64 %b4a, %hibit
  ; Load h[0..4] and add block
  %hp0 = getelementptr i64, ptr %h, i64 0
  %hp1 = getelementptr i64, ptr %h, i64 1
  %hp2 = getelementptr i64, ptr %h, i64 2
  %hp3 = getelementptr i64, ptr %h, i64 3
  %hp4 = getelementptr i64, ptr %h, i64 4
  %hv0 = load i64, ptr %hp0
  %hv1 = load i64, ptr %hp1
  %hv2 = load i64, ptr %hp2
  %hv3 = load i64, ptr %hp3
  %hv4 = load i64, ptr %hp4
  %h0 = add i64 %hv0, %b0
  %h1 = add i64 %hv1, %b1
  %h2 = add i64 %hv2, %b2
  %h3 = add i64 %hv3, %b3
  %h4 = add i64 %hv4, %b4
  ; Load r[0..4] and compute s1..s4 = 5 * r[1..4]
  %rp0 = getelementptr i64, ptr %r, i64 0
  %rp1 = getelementptr i64, ptr %r, i64 1
  %rp2 = getelementptr i64, ptr %r, i64 2
  %rp3 = getelementptr i64, ptr %r, i64 3
  %rp4 = getelementptr i64, ptr %r, i64 4
  %r0 = load i64, ptr %rp0
  %r1 = load i64, ptr %rp1
  %r2 = load i64, ptr %rp2
  %r3 = load i64, ptr %rp3
  %r4 = load i64, ptr %rp4
  %s1 = mul i64 %r1, 5
  %s2 = mul i64 %r2, 5
  %s3 = mul i64 %r3, 5
  %s4 = mul i64 %r4, 5
  ; d0 = h0*r0 + h1*s4 + h2*s3 + h3*s2 + h4*s1
  %m00 = mul i64 %h0, %r0
  %m01 = mul i64 %h1, %s4
  %m02 = mul i64 %h2, %s3
  %m03 = mul i64 %h3, %s2
  %m04 = mul i64 %h4, %s1
  %d0a = add i64 %m00, %m01
  %d0b = add i64 %d0a, %m02
  %d0c = add i64 %d0b, %m03
  %d0  = add i64 %d0c, %m04
  ; d1 = h0*r1 + h1*r0 + h2*s4 + h3*s3 + h4*s2
  %m10 = mul i64 %h0, %r1
  %m11 = mul i64 %h1, %r0
  %m12 = mul i64 %h2, %s4
  %m13 = mul i64 %h3, %s3
  %m14 = mul i64 %h4, %s2
  %d1a = add i64 %m10, %m11
  %d1b = add i64 %d1a, %m12
  %d1c = add i64 %d1b, %m13
  %d1  = add i64 %d1c, %m14
  ; d2 = h0*r2 + h1*r1 + h2*r0 + h3*s4 + h4*s3
  %m20 = mul i64 %h0, %r2
  %m21 = mul i64 %h1, %r1
  %m22 = mul i64 %h2, %r0
  %m23 = mul i64 %h3, %s4
  %m24 = mul i64 %h4, %s3
  %d2a = add i64 %m20, %m21
  %d2b = add i64 %d2a, %m22
  %d2c = add i64 %d2b, %m23
  %d2  = add i64 %d2c, %m24
  ; d3 = h0*r3 + h1*r2 + h2*r1 + h3*r0 + h4*s4
  %m30 = mul i64 %h0, %r3
  %m31 = mul i64 %h1, %r2
  %m32 = mul i64 %h2, %r1
  %m33 = mul i64 %h3, %r0
  %m34 = mul i64 %h4, %s4
  %d3a = add i64 %m30, %m31
  %d3b = add i64 %d3a, %m32
  %d3c = add i64 %d3b, %m33
  %d3  = add i64 %d3c, %m34
  ; d4 = h0*r4 + h1*r3 + h2*r2 + h3*r1 + h4*r0
  %m40 = mul i64 %h0, %r4
  %m41 = mul i64 %h1, %r3
  %m42 = mul i64 %h2, %r2
  %m43 = mul i64 %h3, %r1
  %m44 = mul i64 %h4, %r0
  %d4a = add i64 %m40, %m41
  %d4b = add i64 %d4a, %m42
  %d4c = add i64 %d4b, %m43
  %d4  = add i64 %d4c, %m44
  ; Carry propagation
  %c0 = lshr i64 %d0, 26
  %nh0 = and i64 %d0, 67108863
  %d1_ = add i64 %d1, %c0
  %c1 = lshr i64 %d1_, 26
  %nh1 = and i64 %d1_, 67108863
  %d2_ = add i64 %d2, %c1
  %c2 = lshr i64 %d2_, 26
  %nh2 = and i64 %d2_, 67108863
  %d3_ = add i64 %d3, %c2
  %c3 = lshr i64 %d3_, 26
  %nh3 = and i64 %d3_, 67108863
  %d4_ = add i64 %d4, %c3
  %c4 = lshr i64 %d4_, 26
  %nh4 = and i64 %d4_, 67108863
  %c4_5 = mul i64 %c4, 5
  %fh0a = add i64 %nh0, %c4_5
  %c5 = lshr i64 %fh0a, 26
  %fh0 = and i64 %fh0a, 67108863
  %fh1 = add i64 %nh1, %c5
  store i64 %fh0, ptr %hp0
  store i64 %fh1, ptr %hp1
  store i64 %nh2, ptr %hp2
  store i64 %nh3, ptr %hp3
  store i64 %nh4, ptr %hp4
  ret void
}

define internal void @poly1305_update_padded(ptr %h, ptr %r, ptr %data, i64 %len) {
entry:
  %blk = alloca [16 x i8], align 8
  br label %loop
loop:
  %off = phi i64 [ 0, %entry ], [ %noff, %body ]
  %c   = icmp slt i64 %off, %len
  br i1 %c, label %body, label %done
body:
  call void @cr_zero(ptr %blk, i64 16)
  %rem  = sub i64 %len, %off
  %lt16 = icmp slt i64 %rem, 16
  %take = select i1 %lt16, i64 %rem, i64 16
  %dp   = getelementptr i8, ptr %data, i64 %off
  call void @cr_copy(ptr %blk, ptr %dp, i64 %take)
  call void @poly1305_block(ptr %h, ptr %r, ptr %blk, i64 16777216) ; 1 << 24
  %noff = add i64 %off, 16
  br label %loop
done:
  ret void
}

define internal void @poly1305_aead_mac(ptr %otk32, ptr %aad, i64 %aad_len,
                                        ptr %ct, i64 %ct_len, ptr %tag16) {
entry:
  %h  = alloca [5 x i64], align 8
  %r  = alloca [5 x i64], align 8
  %lb = alloca [16 x i8], align 8
  ; Zero h[0..4]
  %hz0 = getelementptr i64, ptr %h, i64 0
  %hz1 = getelementptr i64, ptr %h, i64 1
  %hz2 = getelementptr i64, ptr %h, i64 2
  %hz3 = getelementptr i64, ptr %h, i64 3
  %hz4 = getelementptr i64, ptr %h, i64 4
  store i64 0, ptr %hz0
  store i64 0, ptr %hz1
  store i64 0, ptr %hz2
  store i64 0, ptr %hz3
  store i64 0, ptr %hz4
  ; Load & clamp r (otk32[0..15]) into 5x26-bit limbs
  %t0_raw = call i32 @cr_load_le32(ptr %otk32)
  %op4 = getelementptr i8, ptr %otk32, i64 4
  %t1_raw = call i32 @cr_load_le32(ptr %op4)
  %op8 = getelementptr i8, ptr %otk32, i64 8
  %t2_raw = call i32 @cr_load_le32(ptr %op8)
  %op12 = getelementptr i8, ptr %otk32, i64 12
  %t3_raw = call i32 @cr_load_le32(ptr %op12)
  %t0 = and i32 %t0_raw, 268435455  ; 0x0fffffff
  %t1 = and i32 %t1_raw, 268435452  ; 0x0ffffffc
  %t2 = and i32 %t2_raw, 268435452  ; 0x0ffffffc
  %t3 = and i32 %t3_raw, 268435452  ; 0x0ffffffc
  %u0 = zext i32 %t0 to i64
  %u1 = zext i32 %t1 to i64
  %u2 = zext i32 %t2 to i64
  %u3 = zext i32 %t3 to i64
  %r0 = and i64 %u0, 67108863
  %r1a = lshr i64 %u0, 26
  %r1b = shl i64 %u1, 6
  %r1c = or i64 %r1a, %r1b
  %r1 = and i64 %r1c, 67108863
  %r2a = lshr i64 %u1, 20
  %r2b = shl i64 %u2, 12
  %r2c = or i64 %r2a, %r2b
  %r2 = and i64 %r2c, 67108863
  %r3a = lshr i64 %u2, 14
  %r3b = shl i64 %u3, 18
  %r3c = or i64 %r3a, %r3b
  %r3 = and i64 %r3c, 67108863
  %r4 = lshr i64 %u3, 8
  %rp0 = getelementptr i64, ptr %r, i64 0
  %rp1 = getelementptr i64, ptr %r, i64 1
  %rp2 = getelementptr i64, ptr %r, i64 2
  %rp3 = getelementptr i64, ptr %r, i64 3
  %rp4 = getelementptr i64, ptr %r, i64 4
  store i64 %r0, ptr %rp0
  store i64 %r1, ptr %rp1
  store i64 %r2, ptr %rp2
  store i64 %r3, ptr %rp3
  store i64 %r4, ptr %rp4
  ; Process padded AAD, padded CT, and lengths block
  call void @poly1305_update_padded(ptr %h, ptr %r, ptr %aad, i64 %aad_len)
  call void @poly1305_update_padded(ptr %h, ptr %r, ptr %ct, i64 %ct_len)
  call void @cr_store_le64(ptr %lb, i64 %aad_len)
  %lb8 = getelementptr i8, ptr %lb, i64 8
  call void @cr_store_le64(ptr %lb8, i64 %ct_len)
  call void @poly1305_block(ptr %h, ptr %r, ptr %lb, i64 16777216)
  ; Final carry & conditional subtract (2^130 - 5)
  %h0a = load i64, ptr %hz0
  %h1a = load i64, ptr %hz1
  %h2a = load i64, ptr %hz2
  %h3a = load i64, ptr %hz3
  %h4a = load i64, ptr %hz4
  %c1 = lshr i64 %h1a, 26
  %h1b = and i64 %h1a, 67108863
  %h2b = add i64 %h2a, %c1
  %c2 = lshr i64 %h2b, 26
  %h2c = and i64 %h2b, 67108863
  %h3b = add i64 %h3a, %c2
  %c3 = lshr i64 %h3b, 26
  %h3c = and i64 %h3b, 67108863
  %h4b = add i64 %h4a, %c3
  %c4 = lshr i64 %h4b, 26
  %h4c = and i64 %h4b, 67108863
  %c4_5 = mul i64 %c4, 5
  %h0b = add i64 %h0a, %c4_5
  %c0 = lshr i64 %h0b, 26
  %h0c = and i64 %h0b, 67108863
  %h1c = add i64 %h1b, %c0
  ; Compute g = h + 5 - 2^130
  %g0a = add i64 %h0c, 5
  %gc0 = lshr i64 %g0a, 26
  %g0  = and i64 %g0a, 67108863
  %g1a = add i64 %h1c, %gc0
  %gc1 = lshr i64 %g1a, 26
  %g1  = and i64 %g1a, 67108863
  %g2a = add i64 %h2c, %gc1
  %gc2 = lshr i64 %g2a, 26
  %g2  = and i64 %g2a, 67108863
  %g3a = add i64 %h3c, %gc2
  %gc3 = lshr i64 %g3a, 26
  %g3  = and i64 %g3a, 67108863
  %g4a = add i64 %h4c, %gc3
  %g4  = sub i64 %g4a, 67108864
  %use_g = icmp sge i64 %g4, 0
  %f0 = select i1 %use_g, i64 %g0, i64 %h0c
  %f1 = select i1 %use_g, i64 %g1, i64 %h1c
  %f2 = select i1 %use_g, i64 %g2, i64 %h2c
  %f3 = select i1 %use_g, i64 %g3, i64 %h3c
  %f4 = select i1 %use_g, i64 %g4, i64 %h4c
  ; Pack f[0..4] into two 64-bit LE words (lo64, hi64)
  %f1_s = shl i64 %f1, 26
  %f2_s = shl i64 %f2, 52
  %lo0  = or i64 %f0, %f1_s
  %lo64 = or i64 %lo0, %f2_s
  %f2_h = lshr i64 %f2, 12
  %f3_s = shl i64 %f3, 14
  %f4_s = shl i64 %f4, 40
  %hi0  = or i64 %f2_h, %f3_s
  %hi64 = or i64 %hi0, %f4_s
  ; Add pad s (otk32[16..31]) mod 2^128
  %sp0  = getelementptr i8, ptr %otk32, i64 16
  %sp8  = getelementptr i8, ptr %otk32, i64 24
  %slo  = call i64 @cr_load_le64(ptr %sp0)
  %shi  = call i64 @cr_load_le64(ptr %sp8)
  %lo128 = zext i64 %lo64 to i128
  %slo128 = zext i64 %slo to i128
  %sum_lo = add i128 %lo128, %slo128
  %out_lo = trunc i128 %sum_lo to i64
  %carry  = lshr i128 %sum_lo, 64
  %carry64 = trunc i128 %carry to i64
  %hi_a   = add i64 %hi64, %shi
  %out_hi = add i64 %hi_a, %carry64
  call void @cr_store_le64(ptr %tag16, i64 %out_lo)
  %tp8 = getelementptr i8, ptr %tag16, i64 8
  call void @cr_store_le64(ptr %tp8, i64 %out_hi)
  ret void
}

define i64 @crypto_chacha20_poly1305(ptr %key32, ptr %nonce12, ptr %aad, i64 %aad_len,
                                     ptr %in, i64 %len, ptr %out, ptr %tag16, i32 %encrypt) {
entry:
  %bad_l = icmp slt i64 %len, 0
  %bad_a = icmp slt i64 %aad_len, 0
  %bad = or i1 %bad_l, %bad_a
  br i1 %bad, label %err, label %go
err:
  ret i64 -1
go:
  %otk  = alloca [64 x i8], align 4
  %ctag = alloca [16 x i8], align 8
  call void @chacha20_block(ptr %key32, i32 0, ptr %nonce12, ptr %otk)
  %is_enc = icmp ne i32 %encrypt, 0
  br i1 %is_enc, label %do_enc, label %do_dec
do_enc:
  call void @chacha20_xor(ptr %key32, i32 1, ptr %nonce12, ptr %in, ptr %out, i64 %len)
  call void @poly1305_aead_mac(ptr %otk, ptr %aad, i64 %aad_len, ptr %out, i64 %len, ptr %tag16)
  ret i64 0
do_dec:
  call void @poly1305_aead_mac(ptr %otk, ptr %aad, i64 %aad_len, ptr %in, i64 %len, ptr %ctag)
  %diff = call i32 @cr_ct_memcmp(ptr %ctag, ptr %tag16, i64 16)
  %bad_tag = icmp ne i32 %diff, 0
  br i1 %bad_tag, label %err, label %dec_ok
dec_ok:
  call void @chacha20_xor(ptr %key32, i32 1, ptr %nonce12, ptr %in, ptr %out, i64 %len)
  ret i64 0
}

; =============================================================================
; GF(2^255 - 19) Field Arithmetic (5 x 51-bit limbs, zero udiv i128)
; =============================================================================

@.ed_d = private unnamed_addr constant [5 x i64] [
  i64 929955233495203, i64 466365720129213, i64 1662059464998953,
  i64 2033849074728123, i64 1442794654840575
]
@.ed_d2 = private unnamed_addr constant [5 x i64] [
  i64 1859910466990425, i64 932731440258426, i64 1072319116312658,
  i64 1815898335770999, i64 633789495995903
]
@.ed_sqrtm1 = private unnamed_addr constant [5 x i64] [
  i64 1718705420411056, i64 234908883556509, i64 2233514472574048,
  i64 2117202627021982, i64 765476049583133
]
@.ed_Bx = private unnamed_addr constant [5 x i64] [
  i64 1738742601995546, i64 1146398526822698, i64 2070867633025821,
  i64 562264141797630, i64 587772402128613
]
@.ed_By = private unnamed_addr constant [5 x i64] [
  i64 1801439850948184, i64 1351079888211148, i64 450359962737049,
  i64 900719925474099, i64 1801439850948198
]
@.ed_Bt = private unnamed_addr constant [5 x i64] [
  i64 1841354044333475, i64 16398895984059, i64 755974180946558,
  i64 900171276175154, i64 1821297809914039
]
@.ed_L = private unnamed_addr constant [4 x i64] [
  i64 6346243789798364141, i64 1503914060200516822,
  i64 0, i64 1152921504606846976
]

define internal void @fe_zero(ptr %out) {
entry:
  %p0 = getelementptr i64, ptr %out, i64 0
  %p1 = getelementptr i64, ptr %out, i64 1
  %p2 = getelementptr i64, ptr %out, i64 2
  %p3 = getelementptr i64, ptr %out, i64 3
  %p4 = getelementptr i64, ptr %out, i64 4
  store i64 0, ptr %p0
  store i64 0, ptr %p1
  store i64 0, ptr %p2
  store i64 0, ptr %p3
  store i64 0, ptr %p4
  ret void
}

define internal void @fe_one(ptr %out) {
entry:
  %p0 = getelementptr i64, ptr %out, i64 0
  %p1 = getelementptr i64, ptr %out, i64 1
  %p2 = getelementptr i64, ptr %out, i64 2
  %p3 = getelementptr i64, ptr %out, i64 3
  %p4 = getelementptr i64, ptr %out, i64 4
  store i64 1, ptr %p0
  store i64 0, ptr %p1
  store i64 0, ptr %p2
  store i64 0, ptr %p3
  store i64 0, ptr %p4
  ret void
}

define internal void @fe_copy(ptr %dst, ptr %src) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, 5
  br i1 %c, label %body, label %done
body:
  %sp = getelementptr i64, ptr %src, i64 %i
  %dp = getelementptr i64, ptr %dst, i64 %i
  %v  = load i64, ptr %sp
  store i64 %v, ptr %dp
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

define internal void @fe_carry(ptr %h) {
entry:
  %p0 = getelementptr i64, ptr %h, i64 0
  %p1 = getelementptr i64, ptr %h, i64 1
  %p2 = getelementptr i64, ptr %h, i64 2
  %p3 = getelementptr i64, ptr %h, i64 3
  %p4 = getelementptr i64, ptr %h, i64 4
  %h0 = load i64, ptr %p0
  %h1 = load i64, ptr %p1
  %h2 = load i64, ptr %p2
  %h3 = load i64, ptr %p3
  %h4 = load i64, ptr %p4
  %c0 = lshr i64 %h0, 51
  %r0 = and i64 %h0, 2251799813685247
  %a1 = add i64 %h1, %c0
  %c1 = lshr i64 %a1, 51
  %r1 = and i64 %a1, 2251799813685247
  %a2 = add i64 %h2, %c1
  %c2 = lshr i64 %a2, 51
  %r2 = and i64 %a2, 2251799813685247
  %a3 = add i64 %h3, %c2
  %c3 = lshr i64 %a3, 51
  %r3 = and i64 %a3, 2251799813685247
  %a4 = add i64 %h4, %c3
  %c4 = lshr i64 %a4, 51
  %r4 = and i64 %a4, 2251799813685247
  %c4_19 = mul i64 %c4, 19
  %a0 = add i64 %r0, %c4_19
  %c0b = lshr i64 %a0, 51
  %f0 = and i64 %a0, 2251799813685247
  %f1 = add i64 %r1, %c0b
  store i64 %f0, ptr %p0
  store i64 %f1, ptr %p1
  store i64 %r2, ptr %p2
  store i64 %r3, ptr %p3
  store i64 %r4, ptr %p4
  ret void
}

define internal void @fe_add(ptr %a, ptr %b, ptr %out) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, 5
  br i1 %c, label %body, label %done
body:
  %ap = getelementptr i64, ptr %a, i64 %i
  %bp = getelementptr i64, ptr %b, i64 %i
  %op = getelementptr i64, ptr %out, i64 %i
  %av = load i64, ptr %ap
  %bv = load i64, ptr %bp
  %s  = add i64 %av, %bv
  store i64 %s, ptr %op
  %ni = add i64 %i, 1
  br label %loop
done:
  call void @fe_carry(ptr %out)
  ret void
}

define internal void @fe_sub(ptr %a, ptr %b, ptr %out) {
entry:
  ; Add 4*p bias before subtracting so all limbs stay positive even if b < 4*p
  %ap0 = getelementptr i64, ptr %a, i64 0
  %ap1 = getelementptr i64, ptr %a, i64 1
  %ap2 = getelementptr i64, ptr %a, i64 2
  %ap3 = getelementptr i64, ptr %a, i64 3
  %ap4 = getelementptr i64, ptr %a, i64 4
  %bp0 = getelementptr i64, ptr %b, i64 0
  %bp1 = getelementptr i64, ptr %b, i64 1
  %bp2 = getelementptr i64, ptr %b, i64 2
  %bp3 = getelementptr i64, ptr %b, i64 3
  %bp4 = getelementptr i64, ptr %b, i64 4
  %op0 = getelementptr i64, ptr %out, i64 0
  %op1 = getelementptr i64, ptr %out, i64 1
  %op2 = getelementptr i64, ptr %out, i64 2
  %op3 = getelementptr i64, ptr %out, i64 3
  %op4 = getelementptr i64, ptr %out, i64 4
  %a0 = load i64, ptr %ap0
  %a1 = load i64, ptr %ap1
  %a2 = load i64, ptr %ap2
  %a3 = load i64, ptr %ap3
  %a4 = load i64, ptr %ap4
  %b0 = load i64, ptr %bp0
  %b1 = load i64, ptr %bp1
  %b2 = load i64, ptr %bp2
  %b3 = load i64, ptr %bp3
  %b4 = load i64, ptr %bp4
  %t0 = add i64 %a0, 9007199254740916 ; 4*(2^51 - 19)
  %t1 = add i64 %a1, 9007199254740988 ; 4*(2^51 - 1)
  %t2 = add i64 %a2, 9007199254740988
  %t3 = add i64 %a3, 9007199254740988
  %t4 = add i64 %a4, 9007199254740988
  %r0 = sub i64 %t0, %b0
  %r1 = sub i64 %t1, %b1
  %r2 = sub i64 %t2, %b2
  %r3 = sub i64 %t3, %b3
  %r4 = sub i64 %t4, %b4
  store i64 %r0, ptr %op0
  store i64 %r1, ptr %op1
  store i64 %r2, ptr %op2
  store i64 %r3, ptr %op3
  store i64 %r4, ptr %op4
  call void @fe_carry(ptr %out)
  ret void
}

define internal void @fe_neg(ptr %a, ptr %out) {
entry:
  %z = alloca [5 x i64], align 8
  call void @fe_zero(ptr %z)
  call void @fe_sub(ptr %z, ptr %a, ptr %out)
  ret void
}

define internal void @fe_mul(ptr %a, ptr %b, ptr %out) {
entry:
  %ap0 = getelementptr i64, ptr %a, i64 0
  %ap1 = getelementptr i64, ptr %a, i64 1
  %ap2 = getelementptr i64, ptr %a, i64 2
  %ap3 = getelementptr i64, ptr %a, i64 3
  %ap4 = getelementptr i64, ptr %a, i64 4
  %bp0 = getelementptr i64, ptr %b, i64 0
  %bp1 = getelementptr i64, ptr %b, i64 1
  %bp2 = getelementptr i64, ptr %b, i64 2
  %bp3 = getelementptr i64, ptr %b, i64 3
  %bp4 = getelementptr i64, ptr %b, i64 4
  %la0 = load i64, ptr %ap0
  %la1 = load i64, ptr %ap1
  %la2 = load i64, ptr %ap2
  %la3 = load i64, ptr %ap3
  %la4 = load i64, ptr %ap4
  %lb0 = load i64, ptr %bp0
  %lb1 = load i64, ptr %bp1
  %lb2 = load i64, ptr %bp2
  %lb3 = load i64, ptr %bp3
  %lb4 = load i64, ptr %bp4
  %za0 = zext i64 %la0 to i128
  %za1 = zext i64 %la1 to i128
  %za2 = zext i64 %la2 to i128
  %za3 = zext i64 %la3 to i128
  %za4 = zext i64 %la4 to i128
  %zb0 = zext i64 %lb0 to i128
  %zb1 = zext i64 %lb1 to i128
  %zb2 = zext i64 %lb2 to i128
  %zb3 = zext i64 %lb3 to i128
  %zb4 = zext i64 %lb4 to i128
  %b1_19 = mul i128 %zb1, 19
  %b2_19 = mul i128 %zb2, 19
  %b3_19 = mul i128 %zb3, 19
  %b4_19 = mul i128 %zb4, 19
  ; t0 = a0*b0 + 19*(a1*b4 + a2*b3 + a3*b2 + a4*b1)
  %t0_0 = mul i128 %za0, %zb0
  %t0_1 = mul i128 %za1, %b4_19
  %t0_2 = mul i128 %za2, %b3_19
  %t0_3 = mul i128 %za3, %b2_19
  %t0_4 = mul i128 %za4, %b1_19
  %t0a  = add i128 %t0_0, %t0_1
  %t0b  = add i128 %t0a, %t0_2
  %t0c  = add i128 %t0b, %t0_3
  %t0   = add i128 %t0c, %t0_4
  ; t1 = a0*b1 + a1*b0 + 19*(a2*b4 + a3*b3 + a4*b2)
  %t1_0 = mul i128 %za0, %zb1
  %t1_1 = mul i128 %za1, %zb0
  %t1_2 = mul i128 %za2, %b4_19
  %t1_3 = mul i128 %za3, %b3_19
  %t1_4 = mul i128 %za4, %b2_19
  %t1a  = add i128 %t1_0, %t1_1
  %t1b  = add i128 %t1a, %t1_2
  %t1c  = add i128 %t1b, %t1_3
  %t1   = add i128 %t1c, %t1_4
  ; t2 = a0*b2 + a1*b1 + a2*b0 + 19*(a3*b4 + a4*b3)
  %t2_0 = mul i128 %za0, %zb2
  %t2_1 = mul i128 %za1, %zb1
  %t2_2 = mul i128 %za2, %zb0
  %t2_3 = mul i128 %za3, %b4_19
  %t2_4 = mul i128 %za4, %b3_19
  %t2a  = add i128 %t2_0, %t2_1
  %t2b  = add i128 %t2a, %t2_2
  %t2c  = add i128 %t2b, %t2_3
  %t2   = add i128 %t2c, %t2_4
  ; t3 = a0*b3 + a1*b2 + a2*b1 + a3*b0 + 19*(a4*b4)
  %t3_0 = mul i128 %za0, %zb3
  %t3_1 = mul i128 %za1, %zb2
  %t3_2 = mul i128 %za2, %zb1
  %t3_3 = mul i128 %za3, %zb0
  %t3_4 = mul i128 %za4, %b4_19
  %t3a  = add i128 %t3_0, %t3_1
  %t3b  = add i128 %t3a, %t3_2
  %t3c  = add i128 %t3b, %t3_3
  %t3   = add i128 %t3c, %t3_4
  ; t4 = a0*b4 + a1*b3 + a2*b2 + a3*b1 + a4*b0
  %t4_0 = mul i128 %za0, %zb4
  %t4_1 = mul i128 %za1, %zb3
  %t4_2 = mul i128 %za2, %zb2
  %t4_3 = mul i128 %za3, %zb1
  %t4_4 = mul i128 %za4, %zb0
  %t4a  = add i128 %t4_0, %t4_1
  %t4b  = add i128 %t4a, %t4_2
  %t4c  = add i128 %t4b, %t4_3
  %t4   = add i128 %t4c, %t4_4
  ; Carry reduce in i128
  %c0   = lshr i128 %t0, 51
  %r0   = and i128 %t0, 2251799813685247
  %s1   = add i128 %t1, %c0
  %c1   = lshr i128 %s1, 51
  %r1   = and i128 %s1, 2251799813685247
  %s2   = add i128 %t2, %c1
  %c2   = lshr i128 %s2, 51
  %r2   = and i128 %s2, 2251799813685247
  %s3   = add i128 %t3, %c2
  %c3   = lshr i128 %s3, 51
  %r3   = and i128 %s3, 2251799813685247
  %s4   = add i128 %t4, %c3
  %c4   = lshr i128 %s4, 51
  %r4   = and i128 %s4, 2251799813685247
  %c4_19 = mul i128 %c4, 19
  %s0b  = add i128 %r0, %c4_19
  %c0b  = lshr i128 %s0b, 51
  %f0_128 = and i128 %s0b, 2251799813685247
  %f1_128 = add i128 %r1, %c0b
  %f0 = trunc i128 %f0_128 to i64
  %f1 = trunc i128 %f1_128 to i64
  %f2 = trunc i128 %r2 to i64
  %f3 = trunc i128 %r3 to i64
  %f4 = trunc i128 %r4 to i64
  %op0 = getelementptr i64, ptr %out, i64 0
  %op1 = getelementptr i64, ptr %out, i64 1
  %op2 = getelementptr i64, ptr %out, i64 2
  %op3 = getelementptr i64, ptr %out, i64 3
  %op4 = getelementptr i64, ptr %out, i64 4
  store i64 %f0, ptr %op0
  store i64 %f1, ptr %op1
  store i64 %f2, ptr %op2
  store i64 %f3, ptr %op3
  store i64 %f4, ptr %op4
  ret void
}

define internal void @fe_sq(ptr %a, ptr %out) {
entry:
  call void @fe_mul(ptr %a, ptr %a, ptr %out)
  ret void
}

define internal void @fe_sq_n(ptr %a, i32 %n, ptr %out) {
entry:
  call void @fe_copy(ptr %out, ptr %a)
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i32 %i, %n
  br i1 %c, label %body, label %done
body:
  call void @fe_sq(ptr %out, ptr %out)
  %ni = add i32 %i, 1
  br label %loop
done:
  ret void
}

define internal void @fe_mul_a24(ptr %a, ptr %out) {
entry:
  %c24 = alloca [5 x i64], align 8
  call void @fe_zero(ptr %c24)
  store i64 121665, ptr %c24
  call void @fe_mul(ptr %a, ptr %c24, ptr %out)
  ret void
}

define internal void @fe_cswap(ptr %a, ptr %b, i64 %swap) {
entry:
  %mask = sub i64 0, %swap
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, 5
  br i1 %c, label %body, label %done
body:
  %ap = getelementptr i64, ptr %a, i64 %i
  %bp = getelementptr i64, ptr %b, i64 %i
  %av = load i64, ptr %ap
  %bv = load i64, ptr %bp
  %x0 = xor i64 %av, %bv
  %x1 = and i64 %x0, %mask
  %na = xor i64 %av, %x1
  %nb = xor i64 %bv, %x1
  store i64 %na, ptr %ap
  store i64 %nb, ptr %bp
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

; Computes z^(2^252 - 3) mod (2^255 - 19)
define internal void @fe_pow22523(ptr %z, ptr %out) {
entry:
  %t0 = alloca [5 x i64], align 8
  %t1 = alloca [5 x i64], align 8
  %t2 = alloca [5 x i64], align 8
  call void @fe_sq(ptr %z, ptr %t0)            ; z^2
  call void @fe_sq_n(ptr %t0, i32 2, ptr %t1)  ; z^8
  call void @fe_mul(ptr %z, ptr %t1, ptr %t1)  ; z^9
  call void @fe_mul(ptr %t0, ptr %t1, ptr %t0) ; z^11
  call void @fe_sq(ptr %t0, ptr %t0)           ; z^22
  call void @fe_mul(ptr %t1, ptr %t0, ptr %t0) ; z^(2^5 - 1)
  call void @fe_sq_n(ptr %t0, i32 5, ptr %t1)
  call void @fe_mul(ptr %t1, ptr %t0, ptr %t0) ; z^(2^10 - 1)
  call void @fe_sq_n(ptr %t0, i32 10, ptr %t1)
  call void @fe_mul(ptr %t1, ptr %t0, ptr %t1) ; z^(2^20 - 1)
  call void @fe_sq_n(ptr %t1, i32 20, ptr %t2)
  call void @fe_mul(ptr %t2, ptr %t1, ptr %t1) ; z^(2^40 - 1)
  call void @fe_sq_n(ptr %t1, i32 10, ptr %t1)
  call void @fe_mul(ptr %t1, ptr %t0, ptr %t0) ; z^(2^50 - 1)
  call void @fe_sq_n(ptr %t0, i32 50, ptr %t1)
  call void @fe_mul(ptr %t1, ptr %t0, ptr %t1) ; z^(2^100 - 1)
  call void @fe_sq_n(ptr %t1, i32 100, ptr %t2)
  call void @fe_mul(ptr %t2, ptr %t1, ptr %t1) ; z^(2^200 - 1)
  call void @fe_sq_n(ptr %t1, i32 50, ptr %t1)
  call void @fe_mul(ptr %t1, ptr %t0, ptr %t0) ; z^(2^250 - 1)
  call void @fe_sq_n(ptr %t0, i32 2, ptr %t0)  ; z^(2^252 - 4)
  call void @fe_mul(ptr %t0, ptr %z, ptr %out) ; z^(2^252 - 3)
  ret void
}

; Computes z^(p - 2) = z^(2^255 - 21) mod (2^255 - 19)
define internal void @fe_inv(ptr %z, ptr %out) {
entry:
  %t0 = alloca [5 x i64], align 8
  %z2 = alloca [5 x i64], align 8
  %z3 = alloca [5 x i64], align 8
  call void @fe_pow22523(ptr %z, ptr %t0)      ; z^(2^252 - 3)
  call void @fe_sq_n(ptr %t0, i32 3, ptr %t0)  ; z^(2^255 - 24)
  call void @fe_sq(ptr %z, ptr %z2)            ; z^2
  call void @fe_mul(ptr %z2, ptr %z, ptr %z3)  ; z^3
  call void @fe_mul(ptr %t0, ptr %z3, ptr %out); z^(2^255 - 21)
  ret void
}

define internal void @fe_frombytes(ptr %in32, ptr %out) {
entry:
  %w0 = call i64 @cr_load_le64(ptr %in32)
  %p8 = getelementptr i8, ptr %in32, i64 8
  %w1 = call i64 @cr_load_le64(ptr %p8)
  %p16 = getelementptr i8, ptr %in32, i64 16
  %w2 = call i64 @cr_load_le64(ptr %p16)
  %p24 = getelementptr i8, ptr %in32, i64 24
  %w3_raw = call i64 @cr_load_le64(ptr %p24)
  %w3 = and i64 %w3_raw, 9223372036854775807 ; clear bit 255
  %h0 = and i64 %w0, 2251799813685247
  %h1a = lshr i64 %w0, 51
  %h1b = shl i64 %w1, 13
  %h1c = or i64 %h1a, %h1b
  %h1 = and i64 %h1c, 2251799813685247
  %h2a = lshr i64 %w1, 38
  %h2b = shl i64 %w2, 26
  %h2c = or i64 %h2a, %h2b
  %h2 = and i64 %h2c, 2251799813685247
  %h3a = lshr i64 %w2, 25
  %h3b = shl i64 %w3, 39
  %h3c = or i64 %h3a, %h3b
  %h3 = and i64 %h3c, 2251799813685247
  %h4 = lshr i64 %w3, 12
  %op0 = getelementptr i64, ptr %out, i64 0
  %op1 = getelementptr i64, ptr %out, i64 1
  %op2 = getelementptr i64, ptr %out, i64 2
  %op3 = getelementptr i64, ptr %out, i64 3
  %op4 = getelementptr i64, ptr %out, i64 4
  store i64 %h0, ptr %op0
  store i64 %h1, ptr %op1
  store i64 %h2, ptr %op2
  store i64 %h3, ptr %op3
  store i64 %h4, ptr %op4
  ret void
}

define internal void @fe_tobytes(ptr %a, ptr %out32) {
entry:
  %t = alloca [5 x i64], align 8
  call void @fe_copy(ptr %t, ptr %a)
  call void @fe_carry(ptr %t)
  call void @fe_carry(ptr %t)
  %p0 = getelementptr i64, ptr %t, i64 0
  %p1 = getelementptr i64, ptr %t, i64 1
  %p2 = getelementptr i64, ptr %t, i64 2
  %p3 = getelementptr i64, ptr %t, i64 3
  %p4 = getelementptr i64, ptr %t, i64 4
  %h0 = load i64, ptr %p0
  %h1 = load i64, ptr %p1
  %h2 = load i64, ptr %p2
  %h3 = load i64, ptr %p3
  %h4 = load i64, ptr %p4
  ; q = (h + 19) >> 255 (1 if h >= p, else 0)
  %q0 = add i64 %h0, 19
  %c0 = lshr i64 %q0, 51
  %q1 = add i64 %h1, %c0
  %c1 = lshr i64 %q1, 51
  %q2 = add i64 %h2, %c1
  %c2 = lshr i64 %q2, 51
  %q3 = add i64 %h3, %c2
  %c3 = lshr i64 %q3, 51
  %q4 = add i64 %h4, %c3
  %q  = lshr i64 %q4, 51
  %q19 = mul i64 %q, 19
  %s0 = add i64 %h0, %q19
  %d0 = lshr i64 %s0, 51
  %f0 = and i64 %s0, 2251799813685247
  %s1 = add i64 %h1, %d0
  %d1 = lshr i64 %s1, 51
  %f1 = and i64 %s1, 2251799813685247
  %s2 = add i64 %h2, %d1
  %d2 = lshr i64 %s2, 51
  %f2 = and i64 %s2, 2251799813685247
  %s3 = add i64 %h3, %d2
  %d3 = lshr i64 %s3, 51
  %f3 = and i64 %s3, 2251799813685247
  %s4 = add i64 %h4, %d3
  %f4 = and i64 %s4, 2251799813685247
  ; Pack 5x51-bit limbs into 4x64-bit LE words
  %w0a = shl i64 %f1, 51
  %w0  = or i64 %f0, %w0a
  %w1a = lshr i64 %f1, 13
  %w1b = shl i64 %f2, 38
  %w1  = or i64 %w1a, %w1b
  %w2a = lshr i64 %f2, 26
  %w2b = shl i64 %f3, 25
  %w2  = or i64 %w2a, %w2b
  %w3a = lshr i64 %f3, 39
  %w3b = shl i64 %f4, 12
  %w3  = or i64 %w3a, %w3b
  call void @cr_store_le64(ptr %out32, i64 %w0)
  %o8  = getelementptr i8, ptr %out32, i64 8
  %o16 = getelementptr i8, ptr %out32, i64 16
  %o24 = getelementptr i8, ptr %out32, i64 24
  call void @cr_store_le64(ptr %o8,  i64 %w1)
  call void @cr_store_le64(ptr %o16, i64 %w2)
  call void @cr_store_le64(ptr %o24, i64 %w3)
  ret void
}

define internal i1 @fe_is_zero(ptr %a) {
entry:
  %b = alloca [32 x i8], align 8
  %z = alloca [32 x i8], align 8
  call void @fe_tobytes(ptr %a, ptr %b)
  call void @cr_zero(ptr %z, i64 32)
  %d = call i32 @cr_ct_memcmp(ptr %b, ptr %z, i64 32)
  %eq = icmp eq i32 %d, 0
  ret i1 %eq
}

define internal i1 @fe_equal(ptr %a, ptr %b) {
entry:
  %ba = alloca [32 x i8], align 8
  %bb = alloca [32 x i8], align 8
  call void @fe_tobytes(ptr %a, ptr %ba)
  call void @fe_tobytes(ptr %b, ptr %bb)
  %d = call i32 @cr_ct_memcmp(ptr %ba, ptr %bb, i64 32)
  %eq = icmp eq i32 %d, 0
  ret i1 %eq
}

; =============================================================================
; RFC 7748 X25519 (Curve25519 Montgomery Ladder)
; =============================================================================

define void @crypto_x25519(ptr %scalar32, ptr %u32, ptr %out32) {
entry:
  %e  = alloca [32 x i8], align 8
  %x1 = alloca [5 x i64], align 8
  %x2 = alloca [5 x i64], align 8
  %z2 = alloca [5 x i64], align 8
  %x3 = alloca [5 x i64], align 8
  %z3 = alloca [5 x i64], align 8
  %A  = alloca [5 x i64], align 8
  %AA = alloca [5 x i64], align 8
  %B  = alloca [5 x i64], align 8
  %BB = alloca [5 x i64], align 8
  %E  = alloca [5 x i64], align 8
  %C  = alloca [5 x i64], align 8
  %D  = alloca [5 x i64], align 8
  %DA = alloca [5 x i64], align 8
  %CB = alloca [5 x i64], align 8
  %t0 = alloca [5 x i64], align 8
  %t1 = alloca [5 x i64], align 8
  call void @cr_copy(ptr %e, ptr %scalar32, i64 32)
  ; Clamp scalar
  %e0 = load i8, ptr %e
  %e0c = and i8 %e0, -8     ; 0xF8
  store i8 %e0c, ptr %e
  %ep31 = getelementptr i8, ptr %e, i64 31
  %e31 = load i8, ptr %ep31
  %e31a = and i8 %e31, 127  ; 0x7F
  %e31b = or i8 %e31a, 64   ; 0x40
  store i8 %e31b, ptr %ep31
  call void @fe_frombytes(ptr %u32, ptr %x1)
  call void @fe_one(ptr %x2)
  call void @fe_zero(ptr %z2)
  call void @fe_copy(ptr %x3, ptr %x1)
  call void @fe_one(ptr %z3)
  br label %loop
loop:
  %t = phi i64 [ 254, %entry ], [ %nt, %body ]
  %swap = phi i64 [ 0, %entry ], [ %kt, %body ]
  %c = icmp sge i64 %t, 0
  br i1 %c, label %body, label %done
body:
  %bi = lshr i64 %t, 3
  %si = and i64 %t, 7
  %ep = getelementptr i8, ptr %e, i64 %bi
  %eb = load i8, ptr %ep
  %e64 = zext i8 %eb to i64
  %es = lshr i64 %e64, %si
  %kt = and i64 %es, 1
  %sw = xor i64 %swap, %kt
  call void @fe_cswap(ptr %x2, ptr %x3, i64 %sw)
  call void @fe_cswap(ptr %z2, ptr %z3, i64 %sw)
  ; Ladder step
  call void @fe_add(ptr %x2, ptr %z2, ptr %A)
  call void @fe_sq(ptr %A, ptr %AA)
  call void @fe_sub(ptr %x2, ptr %z2, ptr %B)
  call void @fe_sq(ptr %B, ptr %BB)
  call void @fe_sub(ptr %AA, ptr %BB, ptr %E)
  call void @fe_add(ptr %x3, ptr %z3, ptr %C)
  call void @fe_sub(ptr %x3, ptr %z3, ptr %D)
  call void @fe_mul(ptr %D, ptr %A, ptr %DA)
  call void @fe_mul(ptr %C, ptr %B, ptr %CB)
  call void @fe_add(ptr %DA, ptr %CB, ptr %t0)
  call void @fe_sq(ptr %t0, ptr %x3)
  call void @fe_sub(ptr %DA, ptr %CB, ptr %t0)
  call void @fe_sq(ptr %t0, ptr %t1)
  call void @fe_mul(ptr %x1, ptr %t1, ptr %z3)
  call void @fe_mul(ptr %AA, ptr %BB, ptr %x2)
  call void @fe_mul_a24(ptr %E, ptr %t0)
  call void @fe_add(ptr %AA, ptr %t0, ptr %t1)
  call void @fe_mul(ptr %E, ptr %t1, ptr %z2)
  %nt = sub i64 %t, 1
  br label %loop
done:
  call void @fe_cswap(ptr %x2, ptr %x3, i64 %swap)
  call void @fe_cswap(ptr %z2, ptr %z3, i64 %swap)
  call void @fe_inv(ptr %z2, ptr %t0)
  call void @fe_mul(ptr %x2, ptr %t0, ptr %t1)
  call void @fe_tobytes(ptr %t1, ptr %out32)
  ret void
}

; =============================================================================
; RFC 8032 Ed25519 (Twisted Edwards Group Ops + Scalar Mod L + Sign/Verify)
; =============================================================================

; Streaming SHA-512 of (prefix[0..plen-1] || msg[0..mlen-1]) where plen <= 128
define internal void @ed_sha512_2(ptr %pref, i64 %plen, ptr %msg, i64 %mlen, ptr %out64) {
entry:
  %h   = alloca [8 x i64], align 8
  %blk = alloca [128 x i8], align 8
  call void @cr_sha512_init(ptr %h)
  %total = add i64 %plen, %mlen
  %space = sub i64 128, %plen
  %full  = icmp sge i64 %mlen, %space
  br i1 %full, label %fill_first, label %short_all
fill_first:
  call void @cr_copy(ptr %blk, ptr %pref, i64 %plen)
  %bp = getelementptr i8, ptr %blk, i64 %plen
  call void @cr_copy(ptr %bp, ptr %msg, i64 %space)
  call void @cr_sha512_block(ptr %h, ptr %blk)
  %m_rest = getelementptr i8, ptr %msg, i64 %space
  %l_rest = sub i64 %mlen, %space
  call void @cr_sha512_finish(ptr %h, ptr %m_rest, i64 %l_rest, i64 %total, ptr %out64)
  ret void
short_all:
  call void @cr_copy(ptr %blk, ptr %pref, i64 %plen)
  %bp2 = getelementptr i8, ptr %blk, i64 %plen
  call void @cr_copy(ptr %bp2, ptr %msg, i64 %mlen)
  call void @cr_sha512_finish(ptr %h, ptr %blk, i64 %total, i64 %total, ptr %out64)
  ret void
}

; Extended point layout: [20 x i64] = { X[0..4], Y[5..9], Z[10..14], T[15..19] }
define internal void @ed_point_neutral(ptr %p) {
entry:
  %px = getelementptr i64, ptr %p, i64 0
  %py = getelementptr i64, ptr %p, i64 5
  %pz = getelementptr i64, ptr %p, i64 10
  %pt = getelementptr i64, ptr %p, i64 15
  call void @fe_zero(ptr %px)
  call void @fe_one(ptr %py)
  call void @fe_one(ptr %pz)
  call void @fe_zero(ptr %pt)
  ret void
}

define internal void @ed_point_base(ptr %p) {
entry:
  %px = getelementptr i64, ptr %p, i64 0
  %py = getelementptr i64, ptr %p, i64 5
  %pz = getelementptr i64, ptr %p, i64 10
  %pt = getelementptr i64, ptr %p, i64 15
  call void @fe_copy(ptr %px, ptr @.ed_Bx)
  call void @fe_copy(ptr %py, ptr @.ed_By)
  call void @fe_one(ptr %pz)
  call void @fe_copy(ptr %pt, ptr @.ed_Bt)
  ret void
}

define internal void @ed_point_copy(ptr %dst, ptr %src) {
entry:
  call void @cr_copy(ptr %dst, ptr %src, i64 160)
  ret void
}

; Complete unified twisted Edwards addition (RFC 8032 §5.1.4)
define internal void @ed_point_add(ptr %p1, ptr %p2, ptr %out) {
entry:
  %x1 = getelementptr i64, ptr %p1, i64 0
  %y1 = getelementptr i64, ptr %p1, i64 5
  %z1 = getelementptr i64, ptr %p1, i64 10
  %t1 = getelementptr i64, ptr %p1, i64 15
  %x2 = getelementptr i64, ptr %p2, i64 0
  %y2 = getelementptr i64, ptr %p2, i64 5
  %z2 = getelementptr i64, ptr %p2, i64 10
  %t2 = getelementptr i64, ptr %p2, i64 15
  %a0 = alloca [5 x i64], align 8
  %a1 = alloca [5 x i64], align 8
  %A  = alloca [5 x i64], align 8
  %B  = alloca [5 x i64], align 8
  %C  = alloca [5 x i64], align 8
  %D  = alloca [5 x i64], align 8
  %E  = alloca [5 x i64], align 8
  %F  = alloca [5 x i64], align 8
  %G  = alloca [5 x i64], align 8
  %H  = alloca [5 x i64], align 8
  call void @fe_sub(ptr %y1, ptr %x1, ptr %a0)
  call void @fe_sub(ptr %y2, ptr %x2, ptr %a1)
  call void @fe_mul(ptr %a0, ptr %a1, ptr %A)
  call void @fe_add(ptr %y1, ptr %x1, ptr %a0)
  call void @fe_add(ptr %y2, ptr %x2, ptr %a1)
  call void @fe_mul(ptr %a0, ptr %a1, ptr %B)
  call void @fe_mul(ptr %t1, ptr @.ed_d2, ptr %a0)
  call void @fe_mul(ptr %a0, ptr %t2, ptr %C)
  call void @fe_mul(ptr %z1, ptr %z2, ptr %a0)
  call void @fe_add(ptr %a0, ptr %a0, ptr %D)
  call void @fe_sub(ptr %B, ptr %A, ptr %E)
  call void @fe_sub(ptr %D, ptr %C, ptr %F)
  call void @fe_add(ptr %D, ptr %C, ptr %G)
  call void @fe_add(ptr %B, ptr %A, ptr %H)
  %ox = getelementptr i64, ptr %out, i64 0
  %oy = getelementptr i64, ptr %out, i64 5
  %oz = getelementptr i64, ptr %out, i64 10
  %ot = getelementptr i64, ptr %out, i64 15
  call void @fe_mul(ptr %E, ptr %F, ptr %ox)
  call void @fe_mul(ptr %G, ptr %H, ptr %oy)
  call void @fe_mul(ptr %F, ptr %G, ptr %oz)
  call void @fe_mul(ptr %E, ptr %H, ptr %ot)
  ret void
}

define internal void @ed_scalarmult(ptr %scalar32, ptr %base, ptr %out) {
entry:
  %acc = alloca [20 x i64], align 8
  %cur = alloca [20 x i64], align 8
  %tmp = alloca [20 x i64], align 8
  call void @ed_point_neutral(ptr %acc)
  call void @ed_point_copy(ptr %cur, ptr %base)
  br label %loop
loop:
  %bit = phi i64 [ 0, %entry ], [ %nbit, %step ]
  %c   = icmp slt i64 %bit, 256
  br i1 %c, label %body, label %done
body:
  %bi  = lshr i64 %bit, 3
  %si  = and i64 %bit, 7
  %sp  = getelementptr i8, ptr %scalar32, i64 %bi
  %sb  = load i8, ptr %sp
  %s64 = zext i8 %sb to i64
  %ss  = lshr i64 %s64, %si
  %b   = and i64 %ss, 1
  %is1 = icmp ne i64 %b, 0
  br i1 %is1, label %do_add, label %step
do_add:
  call void @ed_point_add(ptr %acc, ptr %cur, ptr %tmp)
  call void @ed_point_copy(ptr %acc, ptr %tmp)
  br label %step
step:
  call void @ed_point_add(ptr %cur, ptr %cur, ptr %tmp)
  call void @ed_point_copy(ptr %cur, ptr %tmp)
  %nbit = add i64 %bit, 1
  br label %loop
done:
  call void @ed_point_copy(ptr %out, ptr %acc)
  ret void
}

define internal void @ed_point_encode(ptr %p, ptr %out32) {
entry:
  %px = getelementptr i64, ptr %p, i64 0
  %py = getelementptr i64, ptr %p, i64 5
  %pz = getelementptr i64, ptr %p, i64 10
  %zinv = alloca [5 x i64], align 8
  %x    = alloca [5 x i64], align 8
  %y    = alloca [5 x i64], align 8
  %xb   = alloca [32 x i8], align 8
  call void @fe_inv(ptr %pz, ptr %zinv)
  call void @fe_mul(ptr %px, ptr %zinv, ptr %x)
  call void @fe_mul(ptr %py, ptr %zinv, ptr %y)
  call void @fe_tobytes(ptr %y, ptr %out32)
  call void @fe_tobytes(ptr %x, ptr %xb)
  %x0   = load i8, ptr %xb
  %xlsb = and i8 %x0, 1
  %sbit = shl i8 %xlsb, 7
  %o31p = getelementptr i8, ptr %out32, i64 31
  %o31  = load i8, ptr %o31p
  %o31n = or i8 %o31, %sbit
  store i8 %o31n, ptr %o31p
  ret void
}

; RFC 8032 §5.1.3 Point decompression (strict canonical y < p check)
define internal i1 @ed_point_decode(ptr %in32, ptr %out) {
entry:
  %y     = alloca [5 x i64], align 8
  %y_chk = alloca [32 x i8], align 8
  %in_cl = alloca [32 x i8], align 8
  %y2    = alloca [5 x i64], align 8
  %one   = alloca [5 x i64], align 8
  %u     = alloca [5 x i64], align 8
  %v     = alloca [5 x i64], align 8
  %v2    = alloca [5 x i64], align 8
  %v3    = alloca [5 x i64], align 8
  %v4    = alloca [5 x i64], align 8
  %v7    = alloca [5 x i64], align 8
  %uv7   = alloca [5 x i64], align 8
  %uv3   = alloca [5 x i64], align 8
  %pow   = alloca [5 x i64], align 8
  %x     = alloca [5 x i64], align 8
  %x2    = alloca [5 x i64], align 8
  %vx2   = alloca [5 x i64], align 8
  %neg_u = alloca [5 x i64], align 8
  %xb    = alloca [32 x i8], align 8
  ; Extract sign bit & verify canonical y < p
  call void @cr_copy(ptr %in_cl, ptr %in32, i64 32)
  %p31 = getelementptr i8, ptr %in_cl, i64 31
  %b31 = load i8, ptr %p31
  %sign_bit = lshr i8 %b31, 7
  %b31c = and i8 %b31, 127
  store i8 %b31c, ptr %p31
  call void @fe_frombytes(ptr %in_cl, ptr %y)
  call void @fe_tobytes(ptr %y, ptr %y_chk)
  %y_diff = call i32 @cr_ct_memcmp(ptr %in_cl, ptr %y_chk, i64 32)
  %y_bad  = icmp ne i32 %y_diff, 0
  br i1 %y_bad, label %fail, label %comp_x
fail:
  ret i1 false
comp_x:
  call void @fe_one(ptr %one)
  call void @fe_sq(ptr %y, ptr %y2)
  call void @fe_sub(ptr %y2, ptr %one, ptr %u)       ; u = y^2 - 1
  call void @fe_mul(ptr %y2, ptr @.ed_d, ptr %v)
  call void @fe_add(ptr %v, ptr %one, ptr %v)        ; v = d*y^2 + 1
  call void @fe_sq(ptr %v, ptr %v2)
  call void @fe_mul(ptr %v2, ptr %v, ptr %v3)        ; v^3
  call void @fe_sq(ptr %v2, ptr %v4)
  call void @fe_mul(ptr %v4, ptr %v3, ptr %v7)       ; v^7
  call void @fe_mul(ptr %u, ptr %v7, ptr %uv7)       ; u*v^7
  call void @fe_pow22523(ptr %uv7, ptr %pow)         ; (u*v^7)^((p-5)/8)
  call void @fe_mul(ptr %u, ptr %v3, ptr %uv3)       ; u*v^3
  call void @fe_mul(ptr %uv3, ptr %pow, ptr %x)      ; x = u*v^3*(u*v^7)^((p-5)/8)
  ; Check v*x^2 == u or v*x^2 == -u
  call void @fe_sq(ptr %x, ptr %x2)
  call void @fe_mul(ptr %v, ptr %x2, ptr %vx2)
  %eq_u = call i1 @fe_equal(ptr %vx2, ptr %u)
  br i1 %eq_u, label %x_ok, label %chk_negu
chk_negu:
  call void @fe_neg(ptr %u, ptr %neg_u)
  %eq_nu = call i1 @fe_equal(ptr %vx2, ptr %neg_u)
  br i1 %eq_nu, label %mul_sqrt, label %fail
mul_sqrt:
  call void @fe_mul(ptr %x, ptr @.ed_sqrtm1, ptr %x)
  br label %x_ok
x_ok:
  %xz = call i1 @fe_is_zero(ptr %x)
  %s1 = icmp ne i8 %sign_bit, 0
  %bad_zero = and i1 %xz, %s1
  br i1 %bad_zero, label %fail, label %fix_sign
fix_sign:
  call void @fe_tobytes(ptr %x, ptr %xb)
  %x0 = load i8, ptr %xb
  %xlsb = and i8 %x0, 1
  %need_neg = icmp ne i8 %xlsb, %sign_bit
  br i1 %need_neg, label %do_neg, label %store_pt
do_neg:
  call void @fe_neg(ptr %x, ptr %x)
  br label %store_pt
store_pt:
  %ox = getelementptr i64, ptr %out, i64 0
  %oy = getelementptr i64, ptr %out, i64 5
  %oz = getelementptr i64, ptr %out, i64 10
  %ot = getelementptr i64, ptr %out, i64 15
  call void @fe_copy(ptr %ox, ptr %x)
  call void @fe_copy(ptr %oy, ptr %y)
  call void @fe_one(ptr %oz)
  call void @fe_mul(ptr %x, ptr %y, ptr %ot)
  ret i1 true
}

; Scalar mod L helpers (4x64-bit LE limbs, exact binary reduction, zero udiv i128)
; Returns true if 256-bit unsigned a[0..3] >= L[0..3]
define internal i1 @sc_ge_L(ptr %a4) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 3, %entry ], [ %ni, %eq_step ]
  %c = icmp sge i64 %i, 0
  br i1 %c, label %body, label %ret_true
body:
  %ap = getelementptr i64, ptr %a4, i64 %i
  %lp = getelementptr [4 x i64], ptr @.ed_L, i64 0, i64 %i
  %av = load i64, ptr %ap
  %lv = load i64, ptr %lp
  %gt = icmp ugt i64 %av, %lv
  br i1 %gt, label %ret_true, label %chk_lt
chk_lt:
  %lt = icmp ult i64 %av, %lv
  br i1 %lt, label %ret_false, label %eq_step
eq_step:
  %ni = sub i64 %i, 1
  br label %loop
ret_true:
  ret i1 true
ret_false:
  ret i1 false
}

; Subtract L from 256-bit a[0..3] (in-place)
define internal void @sc_sub_L(ptr %a4) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %borrow = phi i128 [ 0, %entry ], [ %nborrow, %body ]
  %c = icmp slt i64 %i, 4
  br i1 %c, label %body, label %done
body:
  %ap = getelementptr i64, ptr %a4, i64 %i
  %lp = getelementptr [4 x i64], ptr @.ed_L, i64 0, i64 %i
  %av = load i64, ptr %ap
  %lv = load i64, ptr %lp
  %a128 = zext i64 %av to i128
  %l128 = zext i64 %lv to i128
  %sub0 = add i128 %l128, %borrow
  %lt   = icmp ult i128 %a128, %sub0
  %aext = add i128 %a128, 18446744073709551616
  %ause = select i1 %lt, i128 %aext, i128 %a128
  %diff = sub i128 %ause, %sub0
  %lo   = trunc i128 %diff to i64
  %nborrow = select i1 %lt, i128 1, i128 0
  store i64 %lo, ptr %ap
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

; Reduce 512-bit LE bytes (in64) modulo L into 32-byte LE out32
define internal void @sc_reduce64(ptr %in64, ptr %out32) {
entry:
  %rem = alloca [4 x i64], align 8
  %r0 = getelementptr i64, ptr %rem, i64 0
  %r1 = getelementptr i64, ptr %rem, i64 1
  %r2 = getelementptr i64, ptr %rem, i64 2
  %r3 = getelementptr i64, ptr %rem, i64 3
  store i64 0, ptr %r0
  store i64 0, ptr %r1
  store i64 0, ptr %r2
  store i64 0, ptr %r3
  br label %bloop
bloop:
  %bit = phi i64 [ 511, %entry ], [ %nbit, %bnext ]
  %c   = icmp sge i64 %bit, 0
  br i1 %c, label %bbody, label %emit
bbody:
  ; Extract bit `bit` of in64
  %by = lshr i64 %bit, 3
  %si = and i64 %bit, 7
  %ip = getelementptr i8, ptr %in64, i64 %by
  %ib = load i8, ptr %ip
  %i64 = zext i8 %ib to i64
  %is = lshr i64 %i64, %si
  %inbit = and i64 %is, 1
  ; Shift rem[0..3] left by 1 and OR in inbit (note L < 2^253 so rem never overflows 256 bits)
  %v0 = load i64, ptr %r0
  %v1 = load i64, ptr %r1
  %v2 = load i64, ptr %r2
  %v3 = load i64, ptr %r3
  %c0 = lshr i64 %v0, 63
  %c1 = lshr i64 %v1, 63
  %c2 = lshr i64 %v2, 63
  %sh0 = shl i64 %v0, 1
  %sh1 = shl i64 %v1, 1
  %sh2 = shl i64 %v2, 1
  %sh3 = shl i64 %v3, 1
  %n0 = or i64 %sh0, %inbit
  %n1 = or i64 %sh1, %c0
  %n2 = or i64 %sh2, %c1
  %n3 = or i64 %sh3, %c2
  store i64 %n0, ptr %r0
  store i64 %n1, ptr %r1
  store i64 %n2, ptr %r2
  store i64 %n3, ptr %r3
  %ge = call i1 @sc_ge_L(ptr %rem)
  br i1 %ge, label %do_sub, label %bnext
do_sub:
  call void @sc_sub_L(ptr %rem)
  br label %bnext
bnext:
  %nbit = sub i64 %bit, 1
  br label %bloop
emit:
  %f0 = load i64, ptr %r0
  %f1 = load i64, ptr %r1
  %f2 = load i64, ptr %r2
  %f3 = load i64, ptr %r3
  call void @cr_store_le64(ptr %out32, i64 %f0)
  %o8  = getelementptr i8, ptr %out32, i64 8
  %o16 = getelementptr i8, ptr %out32, i64 16
  %o24 = getelementptr i8, ptr %out32, i64 24
  call void @cr_store_le64(ptr %o8,  i64 %f1)
  call void @cr_store_le64(ptr %o16, i64 %f2)
  call void @cr_store_le64(ptr %o24, i64 %f3)
  ret void
}

; out32 = (a32 * b32 + c32) mod L
define internal void @sc_muladd(ptr %a32, ptr %b32, ptr %c32, ptr %out32) {
entry:
  %a  = alloca [4 x i64], align 8
  %b  = alloca [4 x i64], align 8
  %p  = alloca [8 x i64], align 8
  %pb = alloca [64 x i8], align 8
  call void @cr_zero(ptr %p, i64 64)
  br label %load_ab
load_ab:
  %li = phi i64 [ 0, %entry ], [ %nli, %load_body ]
  %lc = icmp slt i64 %li, 4
  br i1 %lc, label %load_body, label %mul_outer
load_body:
  %off = shl i64 %li, 3
  %ap = getelementptr i8, ptr %a32, i64 %off
  %bp = getelementptr i8, ptr %b32, i64 %off
  %cp = getelementptr i8, ptr %c32, i64 %off
  %av = call i64 @cr_load_le64(ptr %ap)
  %bv = call i64 @cr_load_le64(ptr %bp)
  %cv = call i64 @cr_load_le64(ptr %cp)
  %da = getelementptr i64, ptr %a, i64 %li
  %db = getelementptr i64, ptr %b, i64 %li
  %dp = getelementptr i64, ptr %p, i64 %li
  store i64 %av, ptr %da
  store i64 %bv, ptr %db
  store i64 %cv, ptr %dp
  %nli = add i64 %li, 1
  br label %load_ab
mul_outer:
  %i = phi i64 [ 0, %load_ab ], [ %ni, %mul_onext ]
  %oc = icmp slt i64 %i, 4
  br i1 %oc, label %mul_obody, label %pack
mul_obody:
  %iap = getelementptr i64, ptr %a, i64 %i
  %iav = load i64, ptr %iap
  %a128 = zext i64 %iav to i128
  br label %mul_inner
mul_inner:
  %j = phi i64 [ 0, %mul_obody ], [ %nj, %mul_ibody ]
  %carry = phi i128 [ 0, %mul_obody ], [ %ncarry, %mul_ibody ]
  %ic = icmp slt i64 %j, 4
  br i1 %ic, label %mul_ibody, label %mul_onext
mul_ibody:
  %jbp = getelementptr i64, ptr %b, i64 %j
  %jbv = load i64, ptr %jbp
  %b128 = zext i64 %jbv to i128
  %ij = add i64 %i, %j
  %pp = getelementptr i64, ptr %p, i64 %ij
  %pv = load i64, ptr %pp
  %p128 = zext i64 %pv to i128
  %pr = mul i128 %a128, %b128
  %s0 = add i128 %pr, %p128
  %s1 = add i128 %s0, %carry
  %lo = trunc i128 %s1 to i64
  %ncarry = lshr i128 %s1, 64
  store i64 %lo, ptr %pp
  %nj = add i64 %j, 1
  br label %mul_inner
mul_onext:
  %i4 = add i64 %i, 4
  %cp4 = getelementptr i64, ptr %p, i64 %i4
  %cv4 = load i64, ptr %cp4
  %c128 = zext i64 %cv4 to i128
  %cs = add i128 %c128, %carry
  %clo = trunc i128 %cs to i64
  store i64 %clo, ptr %cp4
  %ni = add i64 %i, 1
  br label %mul_outer
pack:
  br label %ploop
ploop:
  %pi = phi i64 [ 0, %pack ], [ %npi, %pbody ]
  %pc = icmp slt i64 %pi, 8
  br i1 %pc, label %pbody, label %reduce
pbody:
  %wp = getelementptr i64, ptr %p, i64 %pi
  %wv = load i64, ptr %wp
  %bo = shl i64 %pi, 3
  %bp2 = getelementptr i8, ptr %pb, i64 %bo
  call void @cr_store_le64(ptr %bp2, i64 %wv)
  %npi = add i64 %pi, 1
  br label %ploop
reduce:
  call void @sc_reduce64(ptr %pb, ptr %out32)
  ret void
}

define void @crypto_ed25519_pubkey(ptr %seed32, ptr %pub32) {
entry:
  %az = alloca [64 x i8], align 8
  %B  = alloca [20 x i64], align 8
  %A  = alloca [20 x i64], align 8
  call void @crypto_sha512(ptr %seed32, i64 32, ptr %az)
  ; Clamp lower 32 bytes
  %a0 = load i8, ptr %az
  %a0c = and i8 %a0, -8
  store i8 %a0c, ptr %az
  %ap31 = getelementptr i8, ptr %az, i64 31
  %a31 = load i8, ptr %ap31
  %a31a = and i8 %a31, 63
  %a31b = or i8 %a31a, 64
  store i8 %a31b, ptr %ap31
  call void @ed_point_base(ptr %B)
  call void @ed_scalarmult(ptr %az, ptr %B, ptr %A)
  call void @ed_point_encode(ptr %A, ptr %pub32)
  ret void
}

define void @crypto_ed25519_sign(ptr %seed32, ptr %msg, i64 %mlen, ptr %sig64) {
entry:
  %az   = alloca [64 x i8], align 8
  %pub  = alloca [32 x i8], align 8
  %rh   = alloca [64 x i8], align 8
  %r    = alloca [32 x i8], align 8
  %kh   = alloca [64 x i8], align 8
  %k    = alloca [32 x i8], align 8
  %ra   = alloca [64 x i8], align 8
  %B    = alloca [20 x i64], align 8
  %A    = alloca [20 x i64], align 8
  %R    = alloca [20 x i64], align 8
  call void @crypto_sha512(ptr %seed32, i64 32, ptr %az)
  %a0 = load i8, ptr %az
  %a0c = and i8 %a0, -8
  store i8 %a0c, ptr %az
  %ap31 = getelementptr i8, ptr %az, i64 31
  %a31 = load i8, ptr %ap31
  %a31a = and i8 %a31, 63
  %a31b = or i8 %a31a, 64
  store i8 %a31b, ptr %ap31
  call void @ed_point_base(ptr %B)
  call void @ed_scalarmult(ptr %az, ptr %B, ptr %A)
  call void @ed_point_encode(ptr %A, ptr %pub)
  ; r = SHA512(az[32..63] || msg) mod L
  %pref = getelementptr i8, ptr %az, i64 32
  call void @ed_sha512_2(ptr %pref, i64 32, ptr %msg, i64 %mlen, ptr %rh)
  call void @sc_reduce64(ptr %rh, ptr %r)
  ; R = [r]B, sig[0..31] = encode(R)
  call void @ed_scalarmult(ptr %r, ptr %B, ptr %R)
  call void @ed_point_encode(ptr %R, ptr %sig64)
  ; k = SHA512(R || pub || msg) mod L
  call void @cr_copy(ptr %ra, ptr %sig64, i64 32)
  %ra32 = getelementptr i8, ptr %ra, i64 32
  call void @cr_copy(ptr %ra32, ptr %pub, i64 32)
  call void @ed_sha512_2(ptr %ra, i64 64, ptr %msg, i64 %mlen, ptr %kh)
  call void @sc_reduce64(ptr %kh, ptr %k)
  ; S = (k * a + r) mod L -> sig[32..63]
  %sig32 = getelementptr i8, ptr %sig64, i64 32
  call void @sc_muladd(ptr %k, ptr %az, ptr %r, ptr %sig32)
  ret void
}

; Returns 1 if signature is valid, 0 if invalid.
define i32 @crypto_ed25519_verify(ptr %pub32, ptr %msg, i64 %mlen, ptr %sig64) {
entry:
  %s4   = alloca [4 x i64], align 8
  %A    = alloca [20 x i64], align 8
  %R    = alloca [20 x i64], align 8
  %B    = alloca [20 x i64], align 8
  %sB   = alloca [20 x i64], align 8
  %kA   = alloca [20 x i64], align 8
  %rhs  = alloca [20 x i64], align 8
  %ra   = alloca [64 x i8], align 8
  %kh   = alloca [64 x i8], align 8
  %k    = alloca [32 x i8], align 8
  %lhs_b = alloca [32 x i8], align 8
  %rhs_b = alloca [32 x i8], align 8
  ; Check canonical S < L
  %sig32 = getelementptr i8, ptr %sig64, i64 32
  br label %load_s
load_s:
  %i = phi i64 [ 0, %entry ], [ %ni, %load_s_body ]
  %c = icmp slt i64 %i, 4
  br i1 %c, label %load_s_body, label %chk_s
load_s_body:
  %off = shl i64 %i, 3
  %sp  = getelementptr i8, ptr %sig32, i64 %off
  %sv  = call i64 @cr_load_le64(ptr %sp)
  %dp  = getelementptr i64, ptr %s4, i64 %i
  store i64 %sv, ptr %dp
  %ni = add i64 %i, 1
  br label %load_s
chk_s:
  %s_ge = call i1 @sc_ge_L(ptr %s4)
  br i1 %s_ge, label %invalid, label %dec_a
dec_a:
  %a_ok = call i1 @ed_point_decode(ptr %pub32, ptr %A)
  br i1 %a_ok, label %dec_r, label %invalid
dec_r:
  %r_ok = call i1 @ed_point_decode(ptr %sig64, ptr %R)
  br i1 %r_ok, label %check_eq, label %invalid
check_eq:
  call void @cr_copy(ptr %ra, ptr %sig64, i64 32)
  %ra32 = getelementptr i8, ptr %ra, i64 32
  call void @cr_copy(ptr %ra32, ptr %pub32, i64 32)
  call void @ed_sha512_2(ptr %ra, i64 64, ptr %msg, i64 %mlen, ptr %kh)
  call void @sc_reduce64(ptr %kh, ptr %k)
  call void @ed_point_base(ptr %B)
  call void @ed_scalarmult(ptr %sig32, ptr %B, ptr %sB)
  call void @ed_scalarmult(ptr %k, ptr %A, ptr %kA)
  call void @ed_point_add(ptr %R, ptr %kA, ptr %rhs)
  call void @ed_point_encode(ptr %sB, ptr %lhs_b)
  call void @ed_point_encode(ptr %rhs, ptr %rhs_b)
  %diff = call i32 @cr_ct_memcmp(ptr %lhs_b, ptr %rhs_b, i64 32)
  %ok   = icmp eq i32 %diff, 0
  %res  = select i1 %ok, i32 1, i32 0
  ret i32 %res
invalid:
  ret i32 0
}
