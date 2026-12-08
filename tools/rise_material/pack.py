"""Combine the stock and Moon build deltas into the shipping Zstd bundle."""
import argparse
from pathlib import Path
from build import SOURCE_DIGESTS
from delta import HEADER, pack


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stock", type=Path)
    parser.add_argument("moon", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    parts = [args.stock.read_bytes(), args.moon.read_bytes()]
    for template, data in zip(("PL_Default", "Moon_MatCap"), parts):
        if HEADER.unpack_from(data)[1].hex() != SOURCE_DIGESTS[template]:
            raise ValueError(f"Unexpected source material for {template}")
    result = pack(parts)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(result)
    print(f"{args.output}: {len(result):,} bytes")
