#!/usr/bin/env python3
"""Pack one or more .beam files into a pure LLVM IR (.ll) XBMB bundle module.

Exports:
  @_xbeam_bundle_start : [N x i8] constant
  @_xbeam_bundle_end   : alias/pointer immediately after bundle
  @xbeam_bundle_size   : i64 constant (exact byte length N)
"""
import struct
import sys


def encode_llvm_bytes(data: bytes) -> str:
    parts = []
    for b in data:
        if 32 <= b <= 126 and b not in (34, 92):
            parts.append(chr(b))
        else:
            parts.append(f"\\{b:02X}")
    return "".join(parts)


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit("Usage: pack_bundle.py <out.ll> [file1.beam ...]")
    out_ll = sys.argv[1]
    beam_files = sys.argv[2:]

    buf = bytearray()
    if beam_files:
        buf += b"XBMB"
        buf += struct.pack("<I", len(beam_files))
        for path in beam_files:
            with open(path, "rb") as f:
                raw = f.read()
            buf += struct.pack("<I", len(raw))
            buf += raw

    n = len(buf)
    with open(out_ll, "w", encoding="utf-8") as out:
        out.write("; Auto-generated XBMB BEAM bundle (pure LLVM IR)\n")
        if n == 0:
            out.write("@_xbeam_bundle_start = constant [0 x i8] zeroinitializer, align 8\n")
            out.write("@_xbeam_bundle_end = alias [0 x i8], ptr @_xbeam_bundle_start\n")
        else:
            encoded = encode_llvm_bytes(bytes(buf))
            out.write(f"@_xbeam_bundle_start = constant [{n} x i8] c\"{encoded}\", align 8\n")
            out.write(
                f"@_xbeam_bundle_end = alias i8, getelementptr inbounds ([{n} x i8], ptr @_xbeam_bundle_start, i64 0, i64 {n})\n"
            )
        out.write(f"@xbeam_bundle_size = constant i64 {n}, align 8\n")


if __name__ == "__main__":
    main()
