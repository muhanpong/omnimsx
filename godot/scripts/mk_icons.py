# Split design/icons/icons.svg (the OmniMSX icon sprite) into one SVG per
# icon for Godot: godot/app/icons/<name>.svg, white strokes (tinted with
# modulate in the app), drawn at 48 px so they stay sharp at 2x.
import re, sys, pathlib
root = pathlib.Path(__file__).resolve().parents[2]
src = (root / "design/icons/icons.svg").read_text()
out = root / "godot/app/icons"
out.mkdir(exist_ok=True)
n = 0
for name, body in re.findall(r'<symbol id="i-([\w-]+)" viewBox="0 0 24 24">(.*?)</symbol>', src, re.S):
    svg = ('<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 24 24" '
           'fill="none" stroke="#ffffff" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">'
           + body.replace('currentColor', '#ffffff') + '</svg>\n')   # currentColor is black here
    (out / f"{name}.svg").write_text(svg)
    n += 1
print(n, "icons ->", out)
