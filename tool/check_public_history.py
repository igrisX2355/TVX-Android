import os
import re
import subprocess
import sys
from urllib.parse import urlsplit


PRIVATE_FILE = re.compile(
    rb'(^|/)(\.env(\..*)?|key\.properties|mapping\.txt|.*\.(jks|keystore|p12|symbols|map\.json|apk))$', re.I)
CREDENTIAL = re.compile(
    rb'-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----\s+[A-Za-z0-9+/]{32,}|'
    rb'\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{80,}|AKIA[A-Z0-9]{16}|AIza[\w-]{35})\b|'
    rb'(?i:api[_-]?key|client[_-]?secret|bot[_-]?token)["\']?\s*[:=]\s*["\'][\w./:+-]{24,}["\']')


def git(*args):
    return subprocess.check_output(['git', '--no-replace-objects', *args])


def check(candidate):
    host = urlsplit(os.environ['TVX_API_ORIGIN']).hostname
    if not host or host.endswith('.example.com'):
        raise SystemExit('Set the private deployment origin before scanning')
    hostname = host.encode().lower()
    if git('rev-parse', '--is-shallow-repository').strip() != b'false':
        raise SystemExit('A complete public history is required')
    refs = git('for-each-ref', '--format=%(refname)', 'refs/tvx-audit/').splitlines()
    if b'refs/tvx-audit/heads/main' not in refs:
        raise SystemExit('Fetch the public heads and tags first')
    tips = [git('rev-parse', '--verify', candidate + '^{commit}').strip(), *refs]
    commits = git('rev-list', *tips).splitlines()
    for commit in commits:
        paths = git('ls-tree', '-rz', '--name-only', commit).split(b'\0')
        if any(PRIVATE_FILE.search(path) or hostname in path.lower() for path in paths):
            raise SystemExit(f'Private path in commit {commit.decode()}')
    objects = git('rev-list', '--objects', '--no-object-names', *tips).splitlines()
    with subprocess.Popen(['git', '--no-replace-objects', 'cat-file', '--batch'],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as batch:
        for oid in objects:
            batch.stdin.write(oid + b'\n')
            batch.stdin.flush()
            actual, kind, size = batch.stdout.readline().split()
            body = batch.stdout.read(int(size))
            if oid != actual or len(body) != int(size) or batch.stdout.read(1) != b'\n':
                raise SystemExit('Incomplete object scan')
            if hostname in body.lower() or CREDENTIAL.search(body):
                raise SystemExit(f'Private data pattern in {kind.decode()} {oid.decode()}')
        batch.stdin.close()
        if batch.wait():
            raise SystemExit('Git object scan failed')
    print(f'Checked {len(refs)} public refs plus candidate, {len(commits)} commits, {len(objects)} objects.')


if __name__ == '__main__':
    check(sys.argv[1])
