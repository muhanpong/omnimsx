"""Build dist/extensions.json and add slot/feature info to dist/machines.json.

usage: mk_extensions.py <share dir> <rom-index.json> <dist dir>
Extensions are the ones shipped in share/extensions (what the app can load).
slot: 1 if the extension takes a cartridge slot (slot="any"), else 0 (I/O only).
machines.json gets slots (external cartridge slots) and has (built-in fdc/fm/audio/...).
"""
import gzip, hashlib, json, os, re, sys

share, index, dist = sys.argv[1:4]
idx = json.load(open(index))['configs']

def read(p):
    return gzip.open(p).read().decode('utf-8', 'replace') if p.endswith('.gz') else open(p, encoding='utf-8', errors='replace').read()

FEAT = [('fdc', r'<(WD27\d\d|WD17\d\d|TC8566AF|MB8877A|[A-Za-z]*FDC)\b'),
        ('fm', r'<MSX-MUSIC(-WX)?\b'), ('audio', r'<MSX-AUDIO\b'), ('scc', r'<(SCC|SCCplus|KonamiUltimateCollection)\b|mappertype>(SCC|KonamiSCC|Manbow2|SCC\+)'),
        ('moon', r'<(MoonSound|YMF278)\b'), ('opl3', r'<(OPL3Cartridge|YMF262)\b'), ('psg', r'<(PSG|SNPSG)\b'),
        ('ram', r'<(MemoryMapper|RAM|MegaRam|PanasonicRAM)\b'), ('ide', r'<(SunriseIDE|BeerIDE|Nowind|GoudaSCSI|MegaSCSI|ESE_RAM|SdCard|IDECDROM|CompactFlash)|ide|scsi|nextor', ),
        ('midi', r'<(MSX-MIDI|MusicModuleMIDI|YamahaSFG)\b|MIDI'), ('gfx', r'<(V9990|Video9000|V9968|Franky|VDP)\b'),
        ('kanji', r'<Kanji(12)?\b'), ('net', r'<(GR8NET|UnapiNet|MSXPi|SMXWiFi)\b|unapinet|wifi')]

def feats(text, skip=()):
    return [f for f, rx in FEAT if f not in skip and re.search(rx, text, re.I if f in ('ide', 'net') else 0)]

# sha1 of files bundled in share (count as present)
bundled = set()
for root, _, files in os.walk(share):
    for f in files:
        if re.search(r'\.(rom|bin)(\.gz)?$', f, re.I):
            b = open(os.path.join(root, f), 'rb').read()
            if f.endswith('.gz'): b = gzip.decompress(b)
            bundled.add(hashlib.sha1(b).hexdigest())

out = []
for f in sorted(os.listdir(os.path.join(share, 'extensions'))):
    if not f.endswith('.xml'): continue
    eid = f[:-4]; text = read(os.path.join(share, 'extensions', f))
    info = idx.get(eid, {})
    roms = [[r.get('device', ''), r.get('sha1', [])] for r in info.get('roms', [])]
    roms = [r for r in roms if r[1] and not any(s in bundled for s in r[1])]
    e = {'id': eid, 'mf': info.get('manufacturer', ''), 'code': info.get('code', ''), 'type': info.get('type', ''),
         'year': info.get('release_year', ''), 'slot': 1 if 'slot="any"' in text else 0, 'roms': roms}
    if eid == 'slotexpander': e['adds'] = 4
    out.append(e)
json.dump(out, open(os.path.join(dist, 'extensions.json'), 'w'), ensure_ascii=False, separators=(',', ':'))
# categories + display names, and the in-game copy (scripts/ext_cat.py)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ext_cat
ext_cat.annotate(os.path.join(dist, 'extensions.json'),
                 os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'src-tauri/gen/android/app/src/main/assets/ingame/extensions.js'))

mpath = os.path.join(dist, 'machines.json')
ms = json.load(open(mpath))
def minfo(mid):
    p = os.path.join(share, 'machines', mid + '.xml')
    if not os.path.exists(p): return None
    t = read(p)
    slots = len(re.findall(r'<(primary|secondary)[^>]*external="true"', t))
    return {'slots': slots, 'has': [x for x in feats(t) if x in ('fdc', 'fm', 'audio', 'kanji', 'moon', 'scc')]}
for m in ms:
    i = minfo(m['id'])
    if i: m.update(i)
json.dump(ms, open(mpath, 'w'), ensure_ascii=False, separators=(',', ':'))
cb = {mid: minfo(mid) for mid in ('C-BIOS_MSX1', 'C-BIOS_MSX2', 'C-BIOS_MSX2+', 'C-BIOS_MSX2+_JP')}
print(len(out), 'extensions;', sum(1 for m in ms if 'slots' in m), 'machines with slot info; C-BIOS', cb)
