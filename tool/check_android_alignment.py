#!/usr/bin/env python3
"""Verify ELF PT_LOAD alignment and APK stored-library ZIP alignment.

Usage: python tool/check_android_alignment.py app.apk [--json]
       python tool/check_android_alignment.py libduckdb.so

Compressed APK libraries are extracted at install time. Their ZIP offsets
are informational. Stored libraries must be aligned within the APK.
This checks artifacts; it cannot prove runtime behavior on a 16 KB device.
"""
import argparse
import json
import struct
import sys
import zipfile
from pathlib import Path

PAGE_SIZE = 16384


def check_elf(data, page_size=PAGE_SIZE):
    if len(data) < 16 or data[:4] != b'\x7fELF':
        raise ValueError('Not an ELF library')
    elf_class, encoding = data[4], data[5]
    if encoding not in (1, 2):
        raise ValueError('Unknown ELF byte order')
    order = '<' if encoding == 1 else '>'
    if elf_class == 2:
        header = struct.unpack_from(order + 'HHIQQQIHHHHHH', data, 16)
        ph_fmt = order + 'IIQQQQQQ'
    elif elf_class == 1:
        header = struct.unpack_from(order + 'HHIIIIIHHHHHH', data, 16)
        ph_fmt = order + 'IIIIIIII'
    else:
        raise ValueError('Unknown ELF class')
    ph_offset, ph_size, ph_count = header[4], header[8], header[9]
    if ph_size < struct.calcsize(ph_fmt) or ph_count in (0, 0xffff):
        raise ValueError('Invalid or unsupported ELF program header table')
    if ph_offset + ph_size * ph_count > len(data):
        raise ValueError('Truncated ELF program header table')
    loads = []
    for i in range(ph_count):
        fields = struct.unpack_from(ph_fmt, data, ph_offset + i * ph_size)
        if fields[0] != 1:
            continue
        if elf_class == 2:
            offset, vaddr, alignment = fields[2], fields[3], fields[7]
        else:
            offset, vaddr, alignment = fields[1], fields[2], fields[7]
        aligned = alignment >= page_size and alignment & (alignment - 1) == 0
        congruent = offset % page_size == vaddr % page_size
        loads.append(dict(offset=offset, vaddr=vaddr, alignment=alignment,
                          passed=aligned and congruent))
    if not loads:
        raise ValueError('ELF has no PT_LOAD segments')
    return dict(elfClass=32 if elf_class == 1 else 64, loads=loads,
                elfPassed=all(load['passed'] for load in loads))


def check_apk(path):
    records = []
    with zipfile.ZipFile(path) as archive, path.open('rb') as raw:
        for info in archive.infolist():
            if not (info.filename.startswith('lib/') and info.filename.endswith('.so')):
                continue
            record = {'path': info.filename}
            try:
                record.update(check_elf(archive.read(info)))
                raw.seek(info.header_offset)
                header = raw.read(30)
                if len(header) != 30 or header[:4] != b'PK\x03\x04':
                    raise ValueError('Invalid ZIP local file header')
                name_size, extra_size = struct.unpack_from('<HH', header, 26)
                offset = info.header_offset + 30 + name_size + extra_size
                stored = info.compress_type == zipfile.ZIP_STORED
                record.update(zipOffset=offset, zipStored=stored,
                              zipPassed=not stored or offset % PAGE_SIZE == 0)
                record['passed'] = record['elfPassed'] and record['zipPassed']
            except (ValueError, struct.error, zipfile.BadZipFile) as error:
                record.update(passed=False, error=str(error))
            records.append(record)
    if not records:
        raise ValueError('No native libraries found in APK')
    return records


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('artifact', type=Path)
    parser.add_argument('--json', action='store_true', dest='json_output')
    args = parser.parse_args()
    try:
        if args.artifact.suffix.lower() in ('.apk', '.zip'):
            records = check_apk(args.artifact)
        else:
            record = {'path': str(args.artifact)}
            record.update(check_elf(args.artifact.read_bytes()))
            record['passed'] = record['elfPassed']
            records = [record]
    except (OSError, ValueError, struct.error, zipfile.BadZipFile) as error:
        parser.exit(2, f'{args.artifact}: {error}\n')
    if args.json_output:
        print(json.dumps(dict(pageSize=PAGE_SIZE,
                              passed=all(r['passed'] for r in records),
                              libraries=records), indent=2))
    else:
        for record in records:
            aligns = ','.join(hex(load['alignment']) for load in record.get('loads', []))
            detail = record.get('error', f'PT_LOAD alignment: {aligns}')
            if record.get('zipStored'):
                state = 'aligned' if record['zipPassed'] else 'MISALIGNED'
                detail += f"; APK offset: {record['zipOffset']} ({state})"
            elif 'zipStored' in record:
                detail += '; compressed/extracted at install'
            state = 'PASS' if record['passed'] else 'FAIL'
            print(f"{state} {record['path']}: {detail}")
    return 0 if all(record['passed'] for record in records) else 1


if __name__ == '__main__':
    sys.exit(main())
