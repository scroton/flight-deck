#!/usr/bin/env python3
"""mac/kit/make-kit.py - the kit as one zip to hand to a person with a Mac.

    python mac/kit/make-kit.py --commit <public sha> [--private <sha>] [--to <mail address>] [--name <who>]
                               [--id <kit id>] [--out <zip>]

Small on purpose (no source in it): kit.sh downloads github.com/scroton/flight-deck at --commit, which must be pushed there.
The kit's own files are read from this folder, so run it from a checkout of the same commit. No .js in the zip: mail
services refuse an archive that holds one."""
import argparse, os, re, time, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
FILES = {'READ-ME-FIRST.txt': 0o644, 'START-HERE.md': 0o644, 'TESTS.md': 0o644, 'kit.sh': 0o755,
         'handback.py': 0o644, 'uidrive.swift': 0o644}
ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument('--commit', required=True)
ap.add_argument('--private', default='')
ap.add_argument('--to', default='')
ap.add_argument('--name', default='the sender')
ap.add_argument('--id', default=time.strftime('%Y%m%d'))
ap.add_argument('--out', default='deck-mac-test.zip')
a = ap.parse_args()
assert re.fullmatch(r'[0-9a-f]{40}', a.commit), '--commit: the full public sha'
for v in (a.to, a.name, a.id, a.private):
    assert not re.search(r'["$`\\\n]', v), 'a value with a quote, $, ` or \\'
conf = (f'HANDBACK_TO="{a.to}"\nHANDBACK_NAME="{a.name}"\nKIT_ID="{a.id}"\nREPO="scroton/flight-deck"\n'
        f'COMMIT="{a.commit}"\nPRIVATE_COMMIT="{a.private}"\n')


def put(z, name, data, mode):
    i = zipfile.ZipInfo('deck-mac-test/' + name, time.localtime()[:6])
    i.create_system, i.external_attr, i.compress_type = 3, (0o100000 | mode) << 16, zipfile.ZIP_DEFLATED
    z.writestr(i, data)


with zipfile.ZipFile(a.out, 'w') as z:
    for n, mode in FILES.items():
        data = open(os.path.join(HERE, n), 'rb').read().replace(b'\r\n', b'\n')     # a Windows checkout: bash refuses CRLF
        put(z, n, data, mode)
    # (kit-CLAUDE.md here: under its real name it would also speak to every session that works on this repo)
    put(z, 'CLAUDE.md', open(os.path.join(HERE, 'kit-CLAUDE.md'), 'rb').read().replace(b'\r\n', b'\n'), 0o644)
    put(z, '.claude/settings.json', open(os.path.join(HERE, 'settings.json'), 'rb').read().replace(b'\r\n', b'\n'), 0o644)
    put(z, 'kit.conf', conf.encode(), 0o644)
print(f'{a.out}: {os.path.getsize(a.out)} bytes, {len(FILES) + 3} files, code at {a.commit[:12]}')
