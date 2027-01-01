#!/usr/bin/env python3
"""docs/menu-map.md from app/data/menu.json: every item, where it is in the app
and where openMSX's own menu has it. --check: fail when the file is out of date."""
import json, pathlib, sys

here = pathlib.Path(__file__).resolve().parent.parent
menu = json.loads((here / "app/data/menu.json").read_text())
settings = json.loads((here / "app/data/openmsx_settings.json").read_text())["settings"]
pages, origin = menu["pages"], menu["origin"]


def rows(page):
    """(heading, item) of a page, in its order"""
    head = ""
    for e in page.get("items", []):
        if isinstance(e, str) and e.startswith("#"):
            head = e.lstrip("# ")
        elif isinstance(e, dict) and "style" in e:
            yield from ((head, x) for x in e["items"])
        elif isinstance(e, str) or "id" in e:
            yield head, e


def name(e):
    i = e if isinstance(e, str) else e["id"]
    if isinstance(e, dict) and e.get("text"):
        return i, e["text"]
    if i.startswith("page:"):
        return i, pages[i[5:]]["title"]
    if i.startswith("setting:"):
        return i, settings[i[8:]]["title"]
    return i, ""


out = ["# 메뉴 지도", "",
       "`app/data/menu.json`에서 `scripts/mk_menu_map.py`로 만듭니다. 직접 고치지 마세요. 규칙은 [MENU.md](MENU.md)에 있습니다.", "",
       "\"원래 openMSX에서\"는 openMSX 자체 메뉴의 자리입니다. `|` 뒤는 다르게 둔 이유입니다.", ""]
for id, page in pages.items():
    items = list(rows(page))
    if not items:
        continue
    out += [f"## {page['title']} (`{id}`)", "", "| 묶음 | 항목 | 이름표 | 원래 openMSX에서 |", "| --- | --- | --- | --- |"]
    for head, e in items:
        i, text = name(e)
        place = origin.get(i, "Settings › Advanced" if i.startswith("setting:") else "")
        out.append(f"| {head} | {text} | `{i}` | " + place.replace("|", "\\|") + " |")
    out.append("")
text = "\n".join(out)
path = here / "docs/menu-map.md"
if "--check" in sys.argv:
    if not path.exists() or path.read_text() != text:
        sys.exit("docs/menu-map.md is out of date: run godot/scripts/mk_menu_map.py")
else:
    path.write_text(text)
