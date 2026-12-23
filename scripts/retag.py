"""Marks the objects of an iOS device archive as Mac Catalyst's, so the app and
its tests can run on a Mac that has no simulator. For testing only.
retag.py in.a out-folder"""
import struct, sys
b = open(sys.argv[1], 'rb').read()
assert b[:8] == b'!<arch>\n'
p = 8; n = 0
while p < len(b):
    name, size = b[p:p + 16].decode().strip(), int(b[p + 48:p + 58])
    d = b[p + 60:p + 60 + size]
    if name.startswith('#1/'): d = d[int(name[3:]):]
    if d[:4] == b'\xcf\xfa\xed\xfe':
        d = bytearray(d); at = 32
        for _ in range(struct.unpack_from('<I', d, 16)[0]):
            command, length = struct.unpack_from('<II', d, at)
            if command == 0x32: struct.pack_into('<III', d, at + 8, 6, 26 << 16, 26 << 16)   # LC_BUILD_VERSION
            at += length
        # By number: members may share a name.
        open(f'{sys.argv[2]}/{n}.o', 'wb').write(d); n += 1
    p += 60 + size + (size & 1)
