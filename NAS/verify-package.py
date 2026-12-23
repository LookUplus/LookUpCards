"""Check unsigned fnpack output against this build and optionally export a clean FPK."""
import argparse
import gzip
import hashlib
import json
import re
import subprocess
import tarfile
from io import BytesIO
from pathlib import Path

ROOT = None
CONFIG = {'config/privilege', 'config/resource'}
OUTER = CONFIG | {'manifest', 'ICON.PNG', 'ICON_256.PNG', 'wizard/install', 'cmd/main'}
OUTER |= {'cmd/' + op + '_' + when for op in ('config', 'install', 'uninstall', 'upgrade')
          for when in ('init', 'callback')}
INNER = {'lookupcardsd', 'ui/config', 'ui/images/icon_64.png', 'ui/images/icon_256.png'}
INNER |= {'www/' + n for n in ('index.html','style.css','app.js','recovery.js','sw.js','manifest.webmanifest','bridge.html','icon.png')}
INNER |= {'www/BankMarks/' + p.name for p in (Path(__file__).resolve().parent.parent / 'Resources' / 'BankMarks').glob('*.png')}
INNER |= {'www/NetworkMarks/' + p.name for p in (Path(__file__).resolve().parent.parent / 'Resources' / 'NetworkMarks').glob('*.svg')}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def checksum(data):
    # fnpack's manifest field checks the nested archive. Publish SHA-256 separately.
    return hashlib.md5(data, usedforsecurity=False).hexdigest().encode('ascii')


def layer(data, names, public):
    directories = {str(parent) for name in names for parent in Path(name).parents if str(parent) != '.'}
    files = {}
    seen = set()
    with tarfile.open(fileobj=BytesIO(data), mode='r:gz') as archive:
        for entry in archive:
            name = entry.name
            check(name not in seen, 'Duplicate member')
            seen.add(name)
            if public:
                check(not any((entry.uid, entry.gid, entry.uname, entry.gname, entry.mtime,
                               entry.pax_headers)), 'Unexpected archive metadata')
            if entry.isdir():
                check(name in directories, 'Unexpected directory')
            else:
                check(entry.isreg() and name in names, 'Unexpected member')
                files[name] = archive.extractfile(entry).read()
            executable = entry.isdir() or name.startswith('cmd/') or name in ('lookupcardsd',)
            check(entry.mode == (0o755 if executable else 0o644), 'Incorrect mode for ' + name)
    check(seen == names | directories and set(files) == names, 'Unexpected archive layout')
    return files


def verify(data, public=False):
    outer = layer(data, OUTER | {'app.tgz'}, public)
    inner = layer(outer['app.tgz'], INNER | CONFIG, public)
    manifest = (ROOT / 'manifest').read_bytes()
    suffix = outer['manifest'][len(manifest):]
    check(outer['manifest'].startswith(manifest) and
          re.fullmatch(rb'checksum[ \t]*=[ \t]*' + checksum(outer['app.tgz']) + rb'\n?', suffix),
          'Unexpected manifest or checksum')
    for group in (inner, outer):
        for name, body in group.items():
            if name in ('manifest', 'app.tgz'):
                continue
            if name in ('lookupcardsd',):
                check(body[:6] == b'\x7fELF\x02\x01' and body[18:20] == b'>\x00', 'Expected Linux x86-64 ELF')
            path = ROOT / name if name in OUTER else ROOT / 'app' / name
            check(path.read_bytes() == body, 'Content mismatch for ' + name)
    return outer, inner


def pack(files):
    # Only add fresh headers. Copying TarInfo would retain user and group names.
    result = BytesIO()
    with gzip.GzipFile(fileobj=result, mode='wb', mtime=0, compresslevel=6) as compressed:
        with tarfile.open(fileobj=compressed, mode='w', format=tarfile.USTAR_FORMAT) as archive:
            created = set()
            for name, body in sorted(files.items()):
                for parent in reversed(Path(name).parents):
                    if str(parent) != '.' and parent not in created:
                        directory = tarfile.TarInfo(str(parent))
                        directory.type = tarfile.DIRTYPE
                        directory.mode = 0o755
                        archive.addfile(directory)
                        created.add(parent)
                entry = tarfile.TarInfo(name)
                entry.size = len(body)
                if name.startswith('cmd/') or name in ('lookupcardsd',):
                    entry.mode = 0o755
                archive.addfile(entry, BytesIO(body))
    return result.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    global ROOT
    parser.add_argument('stage', type=Path)
    parser.add_argument('package', type=Path)
    parser.add_argument('--export', type=Path, help='Write an unsigned FPK without builder metadata')
    args = parser.parse_args()
    ROOT = args.stage.resolve()
    for name in OUTER:
        if name.startswith('cmd/'):
            subprocess.run(['/bin/bash', '-n', str(ROOT / name)], check=True)
    check(json.loads((ROOT / 'config/privilege').read_text())['defaults']['run-as'] == 'package',
          'The service must run as a package user')
    check(json.loads((ROOT / 'config/resource').read_text()) == {}, 'Unexpected shared resources')
    cfg = json.loads((ROOT / 'app/ui/config').read_text())['.url']['lookupcards.Application']
    check(cfg['gatewayPrefix'] == '/app/lookupcards' and cfg['gatewaySocket'] == 'app.sock' and
          cfg['allUsers'] is False, 'Check gateway and user restrictions')
    check('crossorigin="use-credentials"' in (ROOT / 'app/www/index.html').read_text() and
          json.loads((ROOT / 'app/www/manifest.webmanifest').read_text())['start_url'] == cfg['url'],
          'Invalid mobile entry point')
    data = args.package.read_bytes()
    outer, inner = verify(data, public=not args.export)
    if args.export:
        check(args.export.resolve() != args.package.resolve(), 'Choose a new file')
        old_sum = checksum(outer['app.tgz'])
        outer['app.tgz'] = pack(inner)
        outer['manifest'] = outer['manifest'].replace(old_sum, checksum(outer['app.tgz']))
        data = pack(outer)
        verify(data, public=True)
        args.export.write_bytes(data)
    print('Verified', len(OUTER) + len(INNER), 'files. SHA-256', hashlib.sha256(data).hexdigest())


if __name__ == '__main__':
    main()
