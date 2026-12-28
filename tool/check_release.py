import json
import os
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def verify(apk, symbols):
    origin = os.environ['TVX_API_ORIGIN']
    require(re.fullmatch(r'https://[\w.-]+(:\d+)?/?', origin), 'Invalid HTTPS origin')
    require((symbols / 'app.android-arm64.symbols').stat().st_size > 0, 'Missing Dart symbols')
    names = json.loads((symbols / 'app.arm64.map.json').read_text())
    require(isinstance(names, list) and len(names) % 2 == 0 and
            any(before == 'TradingBook' and before != after
                for before, after in zip(names[::2], names[1::2])), 'Dart obfuscation not verified')
    mapping = (symbols / 'mapping.txt').read_text()
    require('# compiler: R8' in mapping and any(
        before != after for before, after in re.findall(r'^(\S+) -> (\S+):$', mapping, re.M)
    ), 'R8 obfuscation not verified')
    badging = subprocess.check_output(['aapt2', 'dump', 'badging', apk], text=True)
    require('application-debuggable' not in badging, 'Debug APK')
    require("native-code: 'arm64-v8a'" in badging, 'Missing ARM64 ABI')
    exports = {
        'libnodebridge.so': 'Java_local_tvx_tvx_1pro_DukaNodePlugin_startNode',
        'libnode.so': '_ZN4node5StartEiPPc',
        'libduckdb.so': 'duckdb_open',
        'libapp.so': '_kDartSnapshotText',
        'libflutter.so': 'JNI_OnLoad',
    }
    with zipfile.ZipFile(apk) as archive, tempfile.TemporaryDirectory() as temp:
        for entry in archive.namelist():
            require(not entry.endswith(('.symbols', '.map.json', '/mapping.txt', '.dbg', '.sym', '.jks', '.keystore')),
                    'Private build metadata in APK')
            if not entry.startswith('lib/') or not entry.endswith('.so'):
                continue
            require(entry.startswith('lib/arm64-v8a/'), 'Unexpected ABI')
            library = Path(temp) / Path(entry).name
            library.write_bytes(archive.read(entry))
            sections = subprocess.check_output(['llvm-readelf', '-SW', library], text=True)
            require(not re.search(r'\s\.(z?debug\w*|symtab)\s', sections), f'Unstripped {library.name}')
            if library.name in exports:
                dynamic = subprocess.check_output(['llvm-nm', '-D', '--defined-only', library])
                require(exports.pop(library.name).encode() in dynamic.split(), f'Missing export in {library.name}')
            if library.name == 'libapp.so':
                require(b'_kDartSnapshotData' in dynamic.split(), 'Missing Dart snapshot data')
                require(origin.encode() in library.read_bytes(), 'Configured API origin missing')
            library.unlink()
    require(not exports, 'Required native libraries missing')
    print('Verified ARM64 release, Dart and R8 obfuscation, native stripping, exports and origin.')


if __name__ == '__main__':
    verify(Path(sys.argv[1]), Path(sys.argv[2]))
