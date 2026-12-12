#!/usr/bin/env python3
"""System ROM sha1 list for the Android side (OpenWithActivity sorts received
BIOS files into share/systemroms). Run after mk_machines.py / mk_extensions.py."""
import json, os
here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(here)
shas = set()
for f in ('machines.json', 'extensions.json'):
    for e in json.load(open(os.path.join(root, 'dist', f))):
        for _, ss in e.get('roms', []):
            shas.update(s.lower() for s in ss)
out = os.path.join(root, 'src-tauri/gen/android/app/src/main/assets/sysrom-sha1.txt')
with open(out, 'w') as o:
    o.write('\n'.join(sorted(shas)) + '\n')
print(len(shas), 'sha1 ->', out)
