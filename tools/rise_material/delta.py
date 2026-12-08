"""Encode and verify the copy/literal delta used by the Rise native helper."""
import argparse
import hashlib
from pathlib import Path
import struct
from compression import zstd

HEADER = struct.Struct("<8s32s32sIII")
MAGIC = b"AVMSHD02"
BUNDLE_MAGIC = b"AVMSHB01"
WINDOW = 16


def encode(source, target):
    positions = {}
    for offset in range(0, len(source) - WINDOW + 1, WINDOW):
        locations = positions.setdefault(source[offset:offset + WINDOW], [])
        if len(locations) < 4:
            locations.append(offset)

    operations = bytearray()

    def literal(start, end):
        if end > start:
            operations.extend(struct.pack("<BI", 1, end - start))
            operations.extend(target[start:end])

    cursor = pending = copied = 0
    while cursor + WINDOW <= len(target):
        best_length = best_offset = 0
        for start in positions.get(target[cursor:cursor + WINDOW], ()):
            maximum = min(len(source) - start, len(target) - cursor)
            length = step = WINDOW

            def equal_chunk(length, step):
                return (length + step <= maximum and
                        source[start + length:start + length + step] == target[cursor + length:cursor + length + step])

            while equal_chunk(length, step):
                length += step
                step *= 2
            while step:
                if equal_chunk(length, step):
                    length += step
                step //= 2
            if length > best_length:
                best_length, best_offset = length, start
        if not best_length:
            cursor += 1
            continue
        while cursor > pending and best_offset and target[cursor - 1] == source[best_offset - 1]:
            cursor -= 1
            best_offset -= 1
            best_length += 1
        literal(pending, cursor)
        operations.extend(struct.pack("<BII", 0, best_offset, best_length))
        copied += best_length
        cursor += best_length
        pending = cursor
    literal(pending, len(target))
    header = HEADER.pack(MAGIC, hashlib.sha256(source).digest(), hashlib.sha256(target).digest(),
                         len(source), len(target), len(operations))
    return header + zstd.compress(operations, level=19), copied


def decode(source, patch):
    return apply(source, patch[:HEADER.size], zstd.decompress(patch[HEADER.size:]))


def apply(source, header, ops):
    magic, before, after, size, target_size, op_size = HEADER.unpack(header)
    if magic != MAGIC or size != len(source) or before != hashlib.sha256(source).digest():
        raise ValueError("Unexpected source material or delta format")
    if len(ops) != op_size:
        raise ValueError("Unexpected decoded operations size")
    cursor = 0
    target = bytearray()
    while cursor < len(ops):
        op, first = struct.unpack_from("<BI", ops, cursor)
        cursor += 5
        if op == 0:
            length, = struct.unpack_from("<I", ops, cursor)
            cursor += 4
            if first + length > len(source):
                raise ValueError("Source slice outside material")
            target.extend(source[first:first + length])
        elif op == 1:
            if cursor + first > len(ops):
                raise ValueError("Truncated literal")
            target.extend(ops[cursor:cursor + first])
            cursor += first
        else:
            raise ValueError(f"Unknown delta operation {op}")
    if len(target) != target_size or hashlib.sha256(target).digest() != after:
        raise ValueError("Material digest mismatch")
    return bytes(target)


def pack(patches):
    if len(patches) != 2:
        raise ValueError("Expected stock and Moon material deltas")
    parts = []
    for patch in patches:
        header = patch[:HEADER.size]
        magic, _, _, _, _, op_size = HEADER.unpack(header)
        ops = zstd.decompress(patch[HEADER.size:])
        if magic != MAGIC or not op_size or len(ops) != op_size:
            raise ValueError("Invalid material delta")
        parts.append((header, ops))
    bundle = BUNDLE_MAGIC + b"".join(header for header, _ in parts) + zstd.compress(
        b"".join(ops for _, ops in parts), level=19)
    if unpack(bundle) != parts:
        raise ValueError("Combined material delta round trip failed")
    return bundle


def unpack(bundle):
    if bundle[:8] != BUNDLE_MAGIC:
        raise ValueError("Unexpected material bundle format")
    headers = [bundle[8 + i*HEADER.size:8 + (i+1)*HEADER.size] for i in range(2)]
    sizes = []
    for header in headers:
        magic, _, _, _, _, size = HEADER.unpack(header)
        if magic != MAGIC or not 0 < size < 32*1024*1024:
            raise ValueError("Invalid bundled material delta")
        sizes.append(size)
    ops = zstd.decompress(bundle[8 + 2*HEADER.size:])
    if len(ops) != sum(sizes):
        raise ValueError("Unexpected bundled operations size")
    return [(headers[0], ops[:sizes[0]]), (headers[1], ops[sizes[0]:])]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "compiled", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    source = args.source.read_bytes()
    target = args.compiled.read_bytes()
    patch, copied = encode(source, target)
    if decode(source, patch) != target:
        raise ValueError("Delta round trip failed")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(patch)
    print(f"{len(source):,} source, {len(target):,} target, {copied:,} bytes copied, {len(patch):,} bytes delta")
