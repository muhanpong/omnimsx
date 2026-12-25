#!/usr/bin/env python3
"""Media data for the Godot app.

  mk_media_data.py machines <openMSX share folder>
      adds to app/data/machines.json what decides which media a machine can
      use: has "mapper" (128 KB or more of mapped RAM, needed by the
      MSX-DOS 2 / Nextor kernels of the hard disk cartridges; the turbo R
      has it built in), "tape" (a cassette port) and "hdd" (its own IDE).

  mk_media_data.py blank <folder>
      writes app/content/blank.json from images made by openMSX itself:
        diskmanipulator create d720.dsk 720
        diskmanipulator create d360.dsk 360
        diskmanipulator create hd32.dsk -nextor 32M
        diskmanipulator create hd96.dsk -nextor 32M 32M 32M
      Only the sectors that hold something are kept (boot sectors, FATs,
      partition table); the fill byte of the data area is not needed.
"""
import base64
import json
import pathlib
import sys
import xml.etree.ElementTree as ET

APP = pathlib.Path(__file__).resolve().parent.parent / "app"


def machines(share):
    path = APP / "data/machines.json"
    text = path.read_text(encoding="utf-8")
    items = json.loads(text)
    for m in items:
        root = ET.parse(pathlib.Path(share) / "machines" / (m["id"] + ".xml")).getroot()
        kb = sum(int(x.findtext("size") or 0) for x in root.iter("MemoryMapper"))
        has = [h for h in m.get("has", []) if h not in ("mapper", "tape", "hdd")]
        if kb >= 128 or "turbo" in m["type"].lower():
            has.append("mapper")
        if next(root.iter("CassettePort"), None) is not None:
            has.append("tape")
        if any(x.findtext("type") in ("IDEHD", "SCSIHD") for x in root.iter()):
            has.append("hdd")
        m["has"] = has
    path.write_text(json.dumps(items, ensure_ascii=False, separators=(",", ":"))
                    + ("\n" if text.endswith("\n") else ""), encoding="utf-8")


def blank(folder):
    out = {}
    for name in ("d720", "d360", "hd32", "hd96"):
        data = (pathlib.Path(folder) / (name + ".dsk")).read_bytes()
        parts, boots = [], []
        for at in range(0, len(data), 512):
            s = data[at:at + 512]
            if s == b"\xe5" * 512 or not any(s):
                continue
            parts.append([at, base64.b64encode(s.rstrip(b"\0")).decode()])
            if s[0] in (0xEB, 0xE9) and s[0x0B:0x0D] == b"\x00\x02":
                boots.append(at)
        out[name] = {"size": len(data), "boots": boots, "parts": parts}
    (APP / "content/blank.json").write_text(json.dumps(out, separators=(",", ":")) + "\n")


if __name__ == "__main__":
    {"machines": machines, "blank": blank}[sys.argv[1]](sys.argv[2])
