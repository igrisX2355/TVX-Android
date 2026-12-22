import struct
import tempfile
import unittest
import zipfile
from pathlib import Path
from check_android_alignment import check_elf, check_apk


def elf(align=16384, offset=0, vaddr=0, elf_class=2):
    ident = b'\x7fELF' + bytes([elf_class, 1, 1]) + bytes(9)
    if elf_class == 2:
        header = struct.pack('<HHIQQQIHHHHHH', 3, 183, 1, 0, 64, 0, 0,
                             64, 56, 1, 0, 0, 0)
        segment = struct.pack('<IIQQQQQQ', 1, 5, offset, vaddr, 0, 120, 120, align)
    else:
        header = struct.pack('<HHIIIIIHHHHHH', 3, 40, 1, 0, 52, 0, 0,
                             52, 32, 1, 0, 0, 0)
        segment = struct.pack('<IIIIIIII', 1, offset, vaddr, 0, 84, 84, 5, align)
    return ident + header + segment


class AlignmentTest(unittest.TestCase):
    def test_load_alignment(self):
        self.assertTrue(check_elf(elf())['elfPassed'])
        self.assertFalse(check_elf(elf(4096))['elfPassed'])
        self.assertTrue(check_elf(elf(65536))['elfPassed'])
        self.assertFalse(check_elf(elf(24576))['elfPassed'])

    def test_load_offset_congruence(self):
        self.assertFalse(check_elf(elf(offset=4096, vaddr=0))['elfPassed'])
        self.assertTrue(check_elf(elf(offset=4096, vaddr=4096))['elfPassed'])

    def test_elf32(self):
        self.assertEqual(check_elf(elf(elf_class=1))['elfClass'], 32)
        self.assertFalse(check_elf(elf(4096, elf_class=1))['elfPassed'])

    def test_malformed(self):
        with self.assertRaises(ValueError):
            check_elf(b'not ELF')
        with self.assertRaises((ValueError, struct.error)):
            check_elf(elf()[:-1])

    def test_zip_alignment_and_compression(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent) as tmp:
            apk = Path(tmp) / 'test.apk'
            with zipfile.ZipFile(apk, 'w') as archive:
                archive.writestr('lib/arm64-v8a/libstored.so', elf())
                archive.writestr('lib/arm64-v8a/libcompressed.so', elf(),
                                 compress_type=zipfile.ZIP_DEFLATED)
            stored, compressed = check_apk(apk)
            self.assertFalse(stored['passed'])
            self.assertTrue(stored['elfPassed'])
            self.assertFalse(stored['zipPassed'])
            self.assertTrue(compressed['passed'])

    def test_empty_zip_rejected(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent) as tmp:
            apk = Path(tmp) / 'empty.apk'
            with zipfile.ZipFile(apk, 'w'):
                pass
            with self.assertRaises(ValueError):
                check_apk(apk)


if __name__ == '__main__':
    unittest.main()
