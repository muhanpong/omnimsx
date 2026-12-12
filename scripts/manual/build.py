#!/usr/bin/env python3
"""Builds the OmniMSX user manual from docs/manual/src/*.md.

  python3 scripts/manual/build.py html            -> docs/manual/index.html
  python3 scripts/manual/build.py wiki <dir>      -> GitHub wiki pages in <dir>
  node scripts/manual/pdf.cjs                      -> PDF from index.html

Source files are NN-<Page-Name>.md. Links between chapters use the wiki page
name, e.g. [설치](설치와-업데이트), so the same text works as wiki pages; the
HTML build turns them into #anchors. Needs: pip install markdown
"""
import html
import pathlib
import re
import shutil
import sys

import markdown

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / 'docs' / 'manual' / 'src'
OUT = ROOT / 'docs' / 'manual'
WIKI_IMG = 'https://raw.githubusercontent.com/wiki/muhanpong/omnimsx/img/'


def chapters():
    out = []
    for p in sorted(SRC.glob('[0-9][0-9]-*.md')):
        name = re.sub(r'^\d\d-', '', p.stem)
        text = p.read_text(encoding='utf-8')
        title = re.search(r'^# (.+)$', text, re.M).group(1).strip()
        out.append({'name': name, 'title': title, 'text': text})
    return out


def link_re(names):
    return re.compile(r'\]\((' + '|'.join(re.escape(n) for n in names) + r')\)')


def build_html():
    chs = chapters()
    names = [c['name'] for c in chs]
    lre = link_re(names)
    md = markdown.Markdown(extensions=['tables', 'sane_lists'])
    sections, toc = [], []
    for c in chs:
        text = lre.sub(lambda m: '](#' + m.group(1) + ')', c['text'])
        body = md.reset().convert(text)
        # wrap each image paragraph as a figure with its alt text as caption
        body = re.sub(r'<p><img alt="([^"]*)" src="([^"]+)" ?/?></p>',
                      lambda m: f'<figure><img src="{m.group(2)}" alt="{m.group(1)}" loading="lazy"><figcaption>{m.group(1)}</figcaption></figure>', body)
        sections.append(f'<section class="chapter" id="{html.escape(c["name"])}">\n{body}\n</section>')
        if c['name'] != 'Home':
            toc.append(f'<li><a href="#{html.escape(c["name"])}">{html.escape(c["title"])}</a></li>')
    page = TEMPLATE.replace('{{TOC}}', '\n'.join(toc)).replace('{{BODY}}', '\n'.join(sections))
    (OUT / 'index.html').write_text(page, encoding='utf-8')
    print('wrote', OUT / 'index.html')


def build_wiki(dest):
    dest = pathlib.Path(dest)
    dest.mkdir(parents=True, exist_ok=True)
    chs = chapters()
    for c in chs:
        text = re.sub(r'\]\(img/', '](' + WIKI_IMG, c['text'])
        # the wiki shows the page name as its title: drop the duplicate H1
        text = re.sub(r'^# .+\n+', '', text, count=1)
        text += '\n\n---\n_이 페이지는 저장소의 `docs/manual/src/` 에서 자동으로 만들어집니다. 고칠 내용은 그 파일에 반영해 주세요._\n'
        (dest / (c['name'] + '.md')).write_text(text, encoding='utf-8')
    side = ['**[OmniMSX 사용 설명서](Home)**', '']
    for i, c in enumerate(chs[1:], 1):
        side.append(f'{i}. [{c["title"]}]({c["name"]})')
    (dest / '_Sidebar.md').write_text('\n'.join(side) + '\n', encoding='utf-8')
    img = dest / 'img'
    if img.exists():
        shutil.rmtree(img)
    shutil.copytree(OUT / 'img', img)
    print('wrote', len(chs), 'wiki pages to', dest)


TEMPLATE = r'''<!doctype html>
<html lang="ko">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>OmniMSX 사용 설명서</title>
<style>
:root { --fg:#1d2230; --muted:#5b6275; --line:#e3e6ee; --amber:#c97f00; --bg:#fff; --code:#f4f5f8; }
* { box-sizing: border-box; }
html { scroll-padding-top: 16px; }
body { margin:0; font: 16px/1.7 "Noto Sans KR", "Noto Sans CJK KR", "Apple SD Gothic Neo", "Malgun Gothic", system-ui, sans-serif; color:var(--fg); background:var(--bg); }
.wrap { display:grid; grid-template-columns: 260px minmax(0, 1fr); max-width: 1180px; margin: 0 auto; }
nav.toc { position: sticky; top: 0; align-self: start; height: 100vh; overflow:auto; padding: 28px 20px; border-right:1px solid var(--line); font-size:14px; }
nav.toc .brand { font-weight:700; font-size:17px; margin-bottom:14px; }
nav.toc .brand a { color:var(--fg); text-decoration:none; }
nav.toc ol { padding-left: 20px; margin:0; }
nav.toc li { margin: 6px 0; }
nav.toc .dl { margin-top: 18px; }
nav.toc a { color: var(--fg); text-decoration:none; }
nav.toc a:hover { color: var(--amber); }
main { padding: 28px 40px 80px; min-width:0; }
section.chapter { padding-bottom: 32px; border-bottom: 1px solid var(--line); margin-bottom: 32px; }
h1 { font-size: 28px; line-height:1.3; margin: 8px 0 16px; }
h2 { font-size: 21px; margin: 32px 0 10px; }
h3 { font-size: 17px; margin: 24px 0 8px; }
a { color: #1f5fbf; }
blockquote { margin: 16px 0; padding: 10px 16px; background:#fff8e6; border-left: 4px solid var(--amber); color:#3d3420; }
blockquote p { margin: 4px 0; }
code { background: var(--code); padding: 1px 5px; border-radius: 4px; font-size: .92em; }
table { border-collapse: collapse; width: 100%; margin: 12px 0; font-size: 15px; }
th, td { border: 1px solid var(--line); padding: 7px 10px; text-align: left; vertical-align: top; }
th { background: #f6f7fa; }
figure { margin: 18px 0; text-align:center; }
figure img { max-width: min(100%, 340px); max-height: 640px; border-radius: 12px; border:1px solid var(--line); box-shadow: 0 2px 10px rgba(0,0,0,.08); }
figure img[src$=".svg"] { max-width: 100%; max-height: none; border:0; box-shadow:none; border-radius:0; }
figcaption { font-size: 13px; color: var(--muted); margin-top: 6px; }
.menu-btn { display:none; }
@media (max-width: 860px) {
  .wrap { display:block; }
  nav.toc { position: static; height:auto; border-right:0; border-bottom:1px solid var(--line); padding: 16px 20px; }
  main { padding: 20px 18px 60px; }
}
@media print {
  @page { size: A4; margin: 16mm 14mm 18mm; }
  body { font-size: 10.5pt; line-height: 1.6; }
  .wrap { display:block; max-width:none; }
  nav.toc { position: static; height:auto; border:0; padding:0 0 0 0; page-break-after: always; font-size: 12pt; }
  nav.toc .brand { font-size: 22pt; margin: 40mm 0 10mm; }
  nav.toc li { margin: 8px 0; }
  nav.toc .dl { display:none; }
  main { padding: 0; }
  section.chapter { page-break-before: always; border:0; }
  section#Home { page-break-before: auto; }
  h1 { font-size: 20pt; }
  h2 { page-break-after: avoid; }
  figure { page-break-inside: avoid; }
  figure img { max-height: 88mm; box-shadow:none; }
  figure img[src$=".svg"] { max-height: 120mm; }
  table, blockquote { page-break-inside: avoid; }
  a { color: inherit; text-decoration: none; }
}
</style>
</head>
<body>
<div class="wrap">
<nav class="toc" aria-label="차례">
  <div class="brand"><a href="#Home">OmniMSX 사용 설명서</a></div>
  <ol>
{{TOC}}
  </ol>
  <p class="dl"><a href="OmniMSX-사용설명서.pdf">PDF로 받기</a></p>
</nav>
<main>
{{BODY}}
</main>
</div>
</body>
</html>
'''

if __name__ == '__main__':
    if len(sys.argv) >= 2 and sys.argv[1] == 'html':
        build_html()
    elif len(sys.argv) >= 3 and sys.argv[1] == 'wiki':
        build_wiki(sys.argv[2])
    else:
        print(__doc__)
        sys.exit(2)
