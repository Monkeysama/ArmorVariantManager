"""Check the actual C++ decoder against the previous release's separate deltas."""
import argparse
from pathlib import Path
import struct
import subprocess
import tempfile
from zipfile import ZipFile
from compression import zstd
from delta import apply, decode


def verify(args, temporary):
    prefix = temporary / "entry-"
    subprocess.run([str(args.decoder.resolve()), str(args.bundle.resolve()), str(prefix)], check=True)
    with ZipFile(args.reference) as archive:
        for index, name in enumerate(("PL_Default.avmdelta", "Moon_MatCap.avmdelta")):
            previous = archive.read("reframework/autorun/ArmorVariantManager_Core/Games/Rise/bin/" + name)
            native = Path(str(prefix) + str(index)).read_bytes()
            assert native == previous[:84] + zstd.decompress(previous[84:]), name
            if index == 0:
                source = args.stock_source.read_bytes()
                assert apply(source, native[:84], native[84:]) == decode(source, previous)
    bundle = args.bundle.read_bytes()
    malformed = temporary / "malformed.avmdelta"
    for contents in (bundle[:100], bundle[:-4], bundle + b"trailing",
                     bundle[:88] + struct.pack("<I", 0) + bundle[92:],
                     bundle[:172] + struct.pack("<I", 1) + bundle[176:]):
        malformed.write_bytes(contents)
        result = subprocess.run([str(args.decoder.resolve()), str(malformed)], capture_output=True)
        assert result.returncode != 0
    print("PASS: native stock/Moon instructions match, stock shader rebuild matches, damaged bundles rejected")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--decoder", type=Path, required=True)
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--stock-source", type=Path, required=True)
    parser.add_argument("--temp", type=Path, required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=args.temp) as temporary:
        verify(args, Path(temporary))
