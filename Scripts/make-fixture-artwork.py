#!/usr/bin/env python3
"""Fixtures for smoke tests and for trying the tool out.

Deliberately dependency-free — `zlib`, `json` and `struct` are all standard
library, so this runs on a bare CI runner with nothing installed.

Two modes:

    Scripts/make-fixture-artwork.py sprites <dir> [count]
        PNG sprites, the input to `atlaspack pack`.

    Scripts/make-fixture-artwork.py atlas <dir> [name] [compression]
        A finished page and map — including a rotated frame — the input to
        `atlaspack verify`. Written by hand rather than packed, so it can be
        produced where `pack` cannot run: a page is a PVR header plus bytes.
        The compression is one of `pack`'s: none (the default), lzfse, astc4x4.
"""

from __future__ import annotations

import json
import pathlib
import struct
import sys
import zlib


def png_bytes(width: int, height: int, pixels: bytes) -> bytes:
    """Encode RGBA8 pixels (row-major, top row first) as a PNG."""

    def chunk(tag: bytes, payload: bytes) -> bytes:
        return (
            struct.pack(">I", len(payload))
            + tag
            + payload
            + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)
        )

    # Colour type 6 is truecolour with alpha; every scanline gets filter byte 0.
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)
        raw += pixels[y * stride : (y + 1) * stride]

    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + chunk(b"IEND", b"")
    )


def sprite(width: int, height: int, seed: int, margin: int = 0) -> bytes:
    """An asymmetric pattern, optionally inside a fully transparent margin.

    Asymmetric on purpose: a flip, a transposition or an off-by-one placement
    all show up as a mismatch rather than passing by luck.
    """
    pixels = bytearray()
    for y in range(height):
        for x in range(width):
            inside = (
                margin <= x < width - margin and margin <= y < height - margin
            )
            if inside:
                pixels += bytes(
                    [
                        (x * 7 + seed * 31) % 251,
                        (y * 13 + seed * 17) % 241,
                        (x + y * 3 + seed) % 239,
                        255,
                    ]
                )
            else:
                pixels += bytes([0, 0, 0, 0])
    return bytes(pixels)


def write_sprites(out: pathlib.Path, count: int) -> None:
    out.mkdir(parents=True, exist_ok=True)
    for index in range(count):
        width = 8 + (index * 7) % 40
        height = 6 + (index * 11) % 33
        # Give a couple of them a transparent margin, so a trimming packer has
        # something to find.
        margin = 2 if index % 4 == 3 else 0
        data = png_bytes(width, height, sprite(width, height, index, margin))
        (out / f"sprite_{index}.png").write_bytes(data)
    print(f"wrote {count} sprites to {out}")


def lzfse_block(data: bytes) -> bytes:
    """An uncompressed block of an LZFSE stream, which takes no codec."""
    return b"bvx-" + struct.pack("<I", len(data)) + data


def write_atlas(out: pathlib.Path, name: str, compression: str) -> None:
    """A page and map with a rotated frame, buildable without an image decoder."""
    out.mkdir(parents=True, exist_ok=True)
    width = height = 64
    is_astc = compression == "astc4x4"
    is_packed = compression != "none"

    # PVR v3: magic, flags(premultiplied), the pixel format, sRGB, byte-norm,
    # height, width, depth/surfaces/faces/mips, metadata length. Height
    # precedes width. The format is 'rgba' and 8/8/8/8, or the number of ASTC 4x4.
    pixel_format = (27, 0) if is_astc else (0x61626772, 0x08080808)
    header = struct.pack(
        "<IIIIIIIIIIIII",
        0x03525650, 2, *pixel_format, 1, 0,
        height, width, 1, 1, 1, 1, 15,
    )
    # Orientation metadata: fourCC 'PVR\3', key 3, 3 bytes, y = Down.
    header += bytes([0x50, 0x56, 0x52, 0x03]) + struct.pack("<II", 3, 3) + bytes([0, 1, 0])
    # A block of 4x4 ASTC pixels takes as much as four RGBA ones.
    pixels = b"\x00" * (width * height * (1 if is_astc else 4))
    image = f"{name}.1.pvr.lzfse" if is_packed else f"{name}.1.pvr"
    (out / image).write_bytes(
        lzfse_block(header) + lzfse_block(pixels) + b"bvx$" if is_packed else header + pixels
    )

    def frame(x, y, w, h, rotated=False):
        return {
            "frame": {"x": x, "y": y, "w": w, "h": h},
            "rotated": rotated,
            "trimmed": False,
            "spriteSourceSize": {"x": 0, "y": 0, "w": w, "h": h},
            "sourceSize": {"w": w, "h": h},
        }

    (out / f"{name}.1.json").write_text(
        json.dumps(
            {
                "frames": {
                    "flat": frame(0, 0, 32, 60),
                    # Rotated: 40x24 in source orientation, so it occupies
                    # 24x40 on the sheet. Read untransposed it would run off
                    # the right edge — which is the point of including it.
                    "turned": frame(34, 0, 40, 24, rotated=True),
                },
                "meta": {
                    "app": "atlaspack",
                    "version": "1.1" if is_packed else "1.0",
                    "image": image,
                    "format": "ASTC_4x4" if is_astc else "RGBA8888",
                    "size": {"w": width, "h": height},
                    "scale": "1",
                    "modaal": {
                        "atlas": name,
                        "page": 1,
                        "premultiplied": True,
                        "colorSpace": "sRGB",
                    },
                },
            },
            indent=2,
        )
    )
    print(f"wrote atlas '{name}' to {out}")


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__.strip(), file=sys.stderr)
        return 2

    mode = sys.argv[1]
    out = pathlib.Path(sys.argv[2])

    if mode == "sprites":
        write_sprites(out, int(sys.argv[3]) if len(sys.argv) > 3 else 8)
    elif mode == "atlas":
        name = sys.argv[3] if len(sys.argv) > 3 else "Smoke"
        write_atlas(out, name, sys.argv[4] if len(sys.argv) > 4 else "none")
    else:
        print(f"unknown mode '{mode}'", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
