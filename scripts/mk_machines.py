import json, sys
d = json.load(open(sys.argv[1]))
out = []
for k, v in sorted(d['configs'].items()):
    if v.get('kind') != 'machine': continue
    if v.get('type') not in ('MSX', 'MSX2', 'MSX2+', 'MSXturboR'): continue
    out.append({'id': k, 'mf': v.get('manufacturer', ''), 'code': v.get('code', ''), 'type': v.get('type', ''),
                'region': v.get('region', ''), 'year': v.get('release_year', ''),
                'roms': [[r.get('device', ''), r.get('sha1', [])] for r in v.get('roms', [])]})
json.dump(out, open(sys.argv[2], 'w'), ensure_ascii=False, separators=(',', ':'))
print(len(out))
