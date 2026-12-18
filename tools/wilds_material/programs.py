"""Content-addressed draw stage cache. Revalidate every hit before use."""
import hashlib

def digest(b):
    return hashlib.sha256(b).hexdigest()


class Programs:
    def __init__(self, cache=None):
        self.cache = cache
        self.reused = 0

    def lookup(self, key, dxc):
        if self.cache:
            path = self.cache / key
            try:
                with path.open("rb") as src:
                    raw = src.read((4 << 20) + 33)
                if (len(raw) <= (4 << 20) + 32 and raw[32:36] == b"DXBC" and
                        raw[:32] == hashlib.sha256(key.encode() + raw[32:]).digest() and
                        dxc.invoke(3, raw[32:]) == raw[32:]):
                    self.reused += 1
                    return raw[32:]
            except (OSError, ValueError):
                pass

    def save(self, key, program):
        if self.cache:
            try:
                self.cache.mkdir(exist_ok=True)
                tmp = self.cache / (key + ".tmp")
                tmp.write_bytes(hashlib.sha256(key.encode() + program).digest() + program)
                tmp.replace(self.cache / key)
            except OSError:
                pass
