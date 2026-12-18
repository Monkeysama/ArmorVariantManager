"""Small Windows DXC client for the standalone Wilds material worker."""

import ctypes as ct
from uuid import UUID

P = ct.c_void_p
U = ct.c_uint32
H = ct.c_int32


def call(obj, index, result, args=(), *values):
    address = ct.cast(obj, ct.POINTER(ct.POINTER(P)))[0][index]
    ret = ct.WINFUNCTYPE(result, P, *args)(address)(obj, *values)
    if result == H and ret < 0:
        raise ValueError(f"DXC call {index} failed (0x{ret & 0xffffffff:08x})")
    return ret


def read(blob):
    if not blob:
        return b""
    size = call(blob, 4, ct.c_size_t)
    return ct.string_at(call(blob, 3, P), size)


class Dxc:
    def __init__(self, folder):
        self.module = ct.WinDLL(str(folder / "dxcompiler.dll"), winmode=0x900)
        create = self.module.DxcCreateInstance
        create.argtypes = [P, P, P]
        create.restype = H
        self.objects = []
        for cls, iid in (
            ("6245d6af-66e0-48fd-80b4-4d271796748c", "e5204dc7-d18c-4c3c-bdfb-851673980fe7"),
            ("73e22d93-e6ce-47f3-b5bf-f0664f39c1b0", "8c210bf3-011f-4422-8d70-6f9acb8db617"),
            ("d728db68-f903-4f80-94cd-dccf76ec7151", "091f7a26-1c1f-4948-904b-e6e3a8a771d5"),
            ("8ca3e215-f728-4cf3-8cdd-88af917587a1", "a6e82bd2-1fd7-4826-9811-2857e797f49a"),
        ):
            obj = P()
            if create(UUID(cls).bytes_le, UUID(iid).bytes_le, ct.byref(obj)) < 0 or not obj:
                raise ValueError("DXC initialization failed")
            self.objects.append(obj)

    def close(self):
        while self.objects:
            call(self.objects.pop(), 2, U)

    def invoke(self, action, raw):
        # Keep raw alive until DXC has released the pinned source blob.
        source, result, output = P(), P(), P()
        try:
            call(self.objects[0], 6, H, (P, U, U, P), raw, len(raw), 65001, ct.byref(source))
            if action == 1:
                call(self.objects[1], 5, H, (P, P), source, ct.byref(output))
                return read(output).rstrip(b"\0").decode()
            if action == 2:
                call(self.objects[2], 3, H, (P, P), source, ct.byref(result))
            else:
                call(self.objects[3], 3, H, (P, U, P), source, 0, ct.byref(result))
            status = H()
            call(result, 3, H, (P,), ct.byref(status))
            if status.value < 0:
                call(result, 5, H, (P,), ct.byref(output))
                raise ValueError(f"DXC operation {action} rejected program {read(output)[:400]!r}")
            call(result, 4, H, (P,), ct.byref(output))
            return read(output)
        finally:
            for obj in (output, result, source):
                if obj:
                    call(obj, 2, U)

    def disassemble(self, raw):
        return self.invoke(1, raw)

    def assemble(self, text):
        compiled = self.invoke(2, text.encode())
        validated = self.invoke(3, compiled)
        if validated[:4] != b"DXBC" or not any(validated[4:20]):
            raise ValueError("missing signed DXIL container")
        return validated
