#!/usr/bin/env python3
"""Verify a Master 02 ZIP against an unchanged checkout. Never extracts or deploys."""
import argparse
import hashlib
import json
from pathlib import Path
from zipfile import ZipFile, BadZipFile

MANIFEST = 'Docs/Stability/master-02-manifest.json'
ALLOWED = ('Sources/', 'Tests/', 'Docs/Stability/', 'scripts/')


def digest(data):
    return hashlib.sha256(data).hexdigest()


def verify(archive, checkout):
    root = checkout.resolve(strict=True)
    with ZipFile(archive) as z:
        names = z.namelist()
        if len(set(n.casefold() for n in names)) != len(names) or z.testzip():
            raise ValueError('Invalid or duplicate ZIP entries')
        data = json.loads(z.read(MANIFEST))
        files = data['files']
        if data['format'] != 'iumrah-business-master-02' or set(names) != set(files) | {MANIFEST}:
            raise ValueError('Unexpected release or file list')
        anchors = data['anchors']
        if not {'project.yml', 'Resources/EndpointConfig.json', 'Sources/Core/Design.swift',
                'Sources/Core/BusinessRootMasthead.swift'} <= set(anchors):
            raise ValueError('Missing protected inputs')
        for n in list(names) + list(anchors):
            if '\\' in n or any(s in ('', '.', '..') for s in n.split('/')) or root not in (root / n).resolve().parents:
                raise ValueError('Invalid path ' + n)
        for n, current in anchors.items():
            if not (root/n).is_file() or digest((root/n).read_bytes()) != current:
                raise ValueError('Different base or branding ' + n)
        for n, row in files.items():
            if not n.startswith(ALLOWED) or n in anchors or digest(z.read(n)) != row['sha256']:
                raise ValueError('Invalid file or checksum ' + n)
            p = root / n
            if p.is_symlink() or (p.exists() and not p.is_file()):
                raise ValueError('Unsafe destination ' + n)
            old = digest(p.read_bytes()) if p.is_file() else None
            if old not in (row['before'], row['sha256'], *row.get('accepted_preimages', [])):
                raise ValueError('Version conflict, merge before applying ' + n)
        print('PASS: compatible source and payload, no files changed')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('--root', type=Path, required=True)
    args = parser.parse_args()
    try:
        verify(args.archive, args.root)
    except (OSError, ValueError, BadZipFile, KeyError) as problem:
        parser.exit(1, f'STOP: {problem}\n')
