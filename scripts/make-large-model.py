#!/usr/bin/env python3
"""Write a valid glTF 2.0 binary (.glb) of roughly a target size.

Usage: python3 -I scripts/make-large-model.py samples/Generated/large-50mb.glb --mb 50

The model is one dense indexed grid mesh (POSITION float3, NORMAL float3,
uint32 indices) with a single material. Standard library only.
"""
import argparse
import json
import math
import struct
import sys

BYTES_PER_VERTEX = 24          # POSITION + NORMAL, 3 x float32 each
BYTES_PER_CELL = 2 * 3 * 4     # two triangles per cell, uint32 indices
# Roughly 1 vertex per cell, so the byte budget per cell:
BYTES_PER_GRID_CELL = BYTES_PER_VERTEX + BYTES_PER_CELL


def pad4(data: bytes, fill: bytes) -> bytes:
    return data + fill * (-len(data) % 4)


def build(target_bytes: int) -> bytes:
    n = max(2, int(math.sqrt(target_bytes / BYTES_PER_GRID_CELL)))  # vertices per side
    nverts = n * n
    ncells = (n - 1) * (n - 1)
    size = 10.0
    step = size / (n - 1)

    pos = bytearray()
    nrm = bytearray()
    lo = [math.inf] * 3
    hi = [-math.inf] * 3
    for j in range(n):
        z = -size / 2 + j * step
        for i in range(n):
            x = -size / 2 + i * step
            y = 0.5 * math.sin(x) * math.cos(z)
            pos += struct.pack("<3f", x, y, z)
            for k, v in enumerate((x, y, z)):
                lo[k] = min(lo[k], v)
                hi[k] = max(hi[k], v)
            # Normal of the surface y = 0.5 sin(x) cos(z): (-dy/dx, 1, -dy/dz).
            nx, ny, nz = -0.5 * math.cos(x) * math.cos(z), 1.0, 0.5 * math.sin(x) * math.sin(z)
            inv = 1.0 / math.sqrt(nx * nx + ny * ny + nz * nz)
            nrm += struct.pack("<3f", nx * inv, ny * inv, nz * inv)

    idx = bytearray()
    for j in range(n - 1):
        for i in range(n - 1):
            a = j * n + i
            b = a + 1
            c = a + n
            d = c + 1
            idx += struct.pack("<6I", a, c, b, b, c, d)

    # Each part is a multiple of 4 bytes already (float3 = 12, uint32 indices).
    blob = bytes(pos) + bytes(nrm) + bytes(idx)
    gltf = {
        "asset": {"version": "2.0", "generator": "make-large-model.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"mesh": 0, "name": "LargeGrid"}],
        "meshes": [{"primitives": [{
            "attributes": {"POSITION": 0, "NORMAL": 1},
            "indices": 2, "material": 0, "mode": 4}]}],
        "materials": [{"name": "Grey", "pbrMetallicRoughness": {
            "baseColorFactor": [0.6, 0.65, 0.7, 1.0],
            "metallicFactor": 0.1, "roughnessFactor": 0.6}}],
        "buffers": [{"byteLength": len(blob)}],
        "bufferViews": [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(pos), "target": 34962},
            {"buffer": 0, "byteOffset": len(pos), "byteLength": len(nrm), "target": 34962},
            {"buffer": 0, "byteOffset": len(pos) + len(nrm), "byteLength": len(idx), "target": 34963},
        ],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": nverts, "type": "VEC3",
             "min": lo, "max": hi},
            {"bufferView": 1, "componentType": 5126, "count": nverts, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5125, "count": ncells * 6, "type": "SCALAR"},
        ],
    }
    json_chunk = pad4(json.dumps(gltf, separators=(",", ":")).encode("utf-8"), b" ")
    bin_chunk = pad4(blob, b"\x00")
    total = 12 + 8 + len(json_chunk) + 8 + len(bin_chunk)
    return b"".join([
        struct.pack("<4sII", b"glTF", 2, total),
        struct.pack("<I4s", len(json_chunk), b"JSON"), json_chunk,
        struct.pack("<I4s", len(bin_chunk), b"BIN\x00"), bin_chunk,
    ])


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("output", help="path of the .glb to write")
    ap.add_argument("--mb", type=float, default=50.0, help="target size in MB (default 50)")
    args = ap.parse_args()
    data = build(int(args.mb * 1_000_000))
    with open(args.output, "wb") as f:
        f.write(data)
    print(f"wrote {args.output}: {len(data)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
