"""Exercise the shipping copy/literal encoding with the Zstd payload."""
import unittest

from compression import zstd
from delta import apply, decode, encode, pack, unpack


class ShaderDeltaTest(unittest.TestCase):
    def test_rebuild_and_source_check(self):
        source = bytes(range(256)) * 64
        target = source[300:9000] + b"new shader parameters" * 200 + source[12000:]
        patch, copied = encode(source, target)
        self.assertTrue(patch.startswith(b"AVMSHD02"))
        self.assertGreater(copied, 8000)
        self.assertEqual(decode(source, patch), target)
        with self.assertRaises(ValueError):
            decode(source[:-1] + b"x", patch)

    def test_truncated_payload(self):
        source = b"original material"
        patch, _ = encode(source, b"changed material")
        with self.assertRaises(zstd.ZstdError):
            decode(source, patch[:-4])

    def test_independent_materials_share_one_payload(self):
        sources = [bytes(range(256)) * 8, b"optional Moon material" * 250]
        targets = [source[64:] + b"shared dissolve code" * 200 for source in sources]
        patches = [encode(source, target)[0] for source, target in zip(sources, targets)]
        bundle = pack(patches)
        parts = unpack(bundle)
        for index, (header, ops) in enumerate(parts):
            self.assertEqual(apply(sources[index], header, ops), targets[index])
            with self.assertRaises(ValueError):
                apply(sources[1-index], header, ops)
        with self.assertRaises(zstd.ZstdError):
            unpack(bundle[:-4])
        with self.assertRaises(ValueError):
            pack(patches[:1])


if __name__ == "__main__":
    unittest.main()
