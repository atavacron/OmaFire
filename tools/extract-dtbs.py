#!/usr/bin/env python3
"""Extract and decompile Flattened Device Trees from Android boot/dtbo/vendor_boot images."""
from __future__ import annotations

import argparse
import hashlib
import struct
from pathlib import Path

import fdt

FDT_MAGIC = b"\xd0\x0d\xfe\xed"
DTBO_MAGIC = 0xD7B7AB1E


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def extract_fdt_at(buf: bytes, offset: int) -> bytes | None:
    if offset + 8 > len(buf) or buf[offset : offset + 4] != FDT_MAGIC:
        return None
    total = struct.unpack(">I", buf[offset + 4 : offset + 8])[0]
    if total < 8 or offset + total > len(buf):
        return None
    return buf[offset : offset + total]


def scan_embedded_fdts(buf: bytes) -> list[tuple[int, bytes]]:
    found: list[tuple[int, bytes]] = []
    start = 0
    while True:
        idx = buf.find(FDT_MAGIC, start)
        if idx < 0:
            break
        blob = extract_fdt_at(buf, idx)
        if blob:
            found.append((idx, blob))
            start = idx + max(len(blob), 4)
        else:
            start = idx + 4
    return found


def parse_dtbo(buf: bytes) -> list[tuple[int, dict, bytes]]:
    if len(buf) < 32:
        return []
    magic, total_size, header_size, dt_entry_size, dt_entry_count, dt_entries_offset, page_size, version = struct.unpack(
        ">8I", buf[:32]
    )
    if magic != DTBO_MAGIC:
        return []
    out = []
    for i in range(dt_entry_count):
        eoff = dt_entries_offset + i * dt_entry_size
        # dt_table_entry: dt_size, dt_offset, id, rev, custom[4]
        fields = struct.unpack(">" + "I" * (dt_entry_size // 4), buf[eoff : eoff + dt_entry_size])
        dt_size, dt_offset, dt_id, dt_rev = fields[:4]
        blob = buf[dt_offset : dt_offset + dt_size]
        if not blob.startswith(FDT_MAGIC):
            continue
        meta = {"id": dt_id, "rev": dt_rev, "custom": fields[4:], "offset": dt_offset, "size": dt_size}
        out.append((i, meta, blob))
    return out


def decompile(blob: bytes) -> str:
    tree = fdt.parse_dtb(blob)
    return tree.to_dts()


def write_blob(out_dir: Path, name: str, blob: bytes) -> Path:
    path = out_dir / name
    path.write_bytes(blob)
    dts = out_dir / (name + ".dts")
    try:
        dts.write_text(decompile(blob), encoding="utf-8")
    except Exception as exc:
        dts.write_text(f"/* decompile failed: {exc} */\n", encoding="utf-8")
    return path


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("images", nargs="+", type=Path)
    ap.add_argument("-o", "--out", type=Path, required=True)
    args = ap.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    index_lines = ["# Extracted DTBs", ""]

    for img in args.images:
        data = img.read_bytes()
        stem = img.stem
        index_lines.append(f"## {img.name} ({len(data)} bytes, sha256 {sha256(data)})")
        if data[:4] == b"ANDR" or True:
            pass
        dtbo = parse_dtbo(data)
        if dtbo:
            index_lines.append(f"DTBO table: {len(dtbo)} entries")
            for i, meta, blob in dtbo:
                name = f"{stem}-dtbo{i}-id{meta['id']:08x}.dtb"
                write_blob(args.out, name, blob)
                index_lines.append(
                    f"- `{name}` offset={meta['offset']} size={meta['size']} id=0x{meta['id']:x} rev={meta['rev']} sha256={sha256(blob)}"
                )
        else:
            found = scan_embedded_fdts(data)
            index_lines.append(f"Embedded FDT count: {len(found)}")
            for n, (off, blob) in enumerate(found):
                name = f"{stem}-fdt{n}-off{off:x}.dtb"
                write_blob(args.out, name, blob)
                index_lines.append(f"- `{name}` offset={off} size={len(blob)} sha256={sha256(blob)}")
        index_lines.append("")

    (args.out / "INDEX.md").write_text("\n".join(index_lines) + "\n", encoding="utf-8")
    print("\n".join(index_lines))


if __name__ == "__main__":
    main()
