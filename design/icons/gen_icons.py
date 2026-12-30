import json, sys, os
out = sys.argv[1]
def rect(x,y,w,h,r):
    return f"M{x+r} {y}h{w-2*r}a{r} {r} 0 0 1 {r} {r}v{h-2*r}a{r} {r} 0 0 1 -{r} {r}h-{w-2*r}a{r} {r} 0 0 1 -{r} -{r}v-{h-2*r}a{r} {r} 0 0 1 {r} -{r}z"
def circ(cx,cy,r):
    return f"M{cx-r} {cy}a{r} {r} 0 1 0 {2*r} 0a{r} {r} 0 1 0 -{2*r} 0z"
# name: (Korean label, where it is used / what it replaces, [paths], filled?)
I = {
 # media & library
 'cart':   ('ROM 카트리지','목록 썸네일 "ROM" 글자, 필터 칩',["M5 3h14v12l-2 2v4H7v-4l-2-2z","M8 6h8v6H8z","M9.5 18.5v2M12 18.5v2M14.5 18.5v2"],0),
 'floppy': ('디스크','썸네일 "DSK", 미디어 탭 드라이브',["M4 4h13l3 3v13H4z","M8 4v5h7V4","M13 5.5v2",rect(7,13,10,7,1)],0),
 'tape':   ('테이프','썸네일 "CAS", 테이프 재생기',[rect(2.5,5,19,14,2),circ(8,11,2),circ(16,11,2),"M10 11h4","M6 19l1.5-3.5h9L18 19"],0),
 'chip':   ('시스템 ROM · 기종','BIOS 가져오기, 기종 줄, C-BIOS로 켜기',[rect(6,6,12,12,1.5),"M9 3v3M12 3v3M15 3v3M9 18v3M12 18v3M15 18v3M3 9h3M3 12h3M3 15h3M18 9h3M18 12h3M18 15h3"],0),
 'folder-in':('파일 열기','라이브러리 "파일 열기"',["M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z","M12 10.5v6M9.5 14 12 16.5 14.5 14"],0),
 'library':('라이브러리','게임 메뉴의 집 아이콘 대체',[rect(3,3,7,7,1.5),rect(14,3,7,7,1.5),rect(3,14,7,7,1.5),rect(14,14,7,7,1.5)],0),
 'search': ('검색','검색 칸',[circ(11,11,7),"m20 20-3.5-3.5"],0),
 'gear':   ('설정 (앱 전체)','라이브러리 오른쪽 위',["M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z",circ(12,12,3)],0),
 'more':   ('더 (게임별 설정)','목록 줄 끝 슬라이더 아이콘 대체',[circ(12,5,1.2),circ(12,12,1.2),circ(12,19,1.2)],1),
 # in-game tabs
 'game':   ('게임 탭','',[rect(3,3,18,18,3),"M10 8.5v7l6-3.5z"],0),
 'media':  ('미디어 탭 · 넣기','',["M3 15h18v4a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z","M12 3v8M8.5 7.5 12 11l3.5-3.5"],0),
 'monitor':('화면 탭','',[rect(2,4,20,13,2),"M8 21h8M12 17v4"],0),
 'sound':  ('소리 탭','',["M11 5 6 9H2v6h4l5 4z","M15.5 8.5a5 5 0 0 1 0 7M19 5a10 10 0 0 1 0 14"],0),
 'mute':   ('음소거','',["M11 5 6 9H2v6h4l5 4z","M16 9l6 6M22 9l-6 6"],0),
 'gamepad':('입력 탭','',["M6 11h4M8 9v4M15 12h.01M18 10h.01","M17.3 5H6.7a4 4 0 0 0-4 3.6L2 15a3 3 0 0 0 5.2 2.1L9 15h6l1.8 2.1A3 3 0 0 0 22 15l-.7-6.4a4 4 0 0 0-4-3.6z"],0),
 'keyboard':('화면 키보드','',[rect(2,6,20,12,2),"M6 10h.01M10 10h.01M14 10h.01M18 10h.01M7 14h10"],0),
 'speed':  ('속도 탭','',["M12 14l4-4","M3.3 19a10 10 0 1 1 17.4 0"],0),
 'ext':    ('확장 탭','',["M5 3h14v12l-2 2v4H7v-4l-2-2z","M12 7v6M9 10h6"],0),
 'cheat':  ('치트 탭','',["M12 3 4 6v6c0 4.5 3.4 8.3 8 9 4.6-.7 8-4.5 8-9V6z","M12 8v5M12 16h.01"],0),
 'tools':  ('고급 탭','',["M14.7 6.3a4 4 0 0 0-5.4 5.4L3 18v3h3l6.3-6.3a4 4 0 0 0 5.4-5.4l-2.5 2.5-2.4-.6-.6-2.4z"],0),
 # actions
 'play':   ('계속하기 · 시작','▶ 글자 대체',["M7 4v16l13-8z"],1),
 'pause':  ('일시정지','⏸ 글자 대체',["M7 4h3v16H7zM14 4h3v16h-3z"],1),
 'rewind': ('되감기','⏪ 글자 대체',["M11 18 4 12l7-6zM20 18l-7-6 7-6z"],0),
 'ff':     ('빨리감기','',["m13 18 7-6-7-6zM4 18l7-6-7-6z"],0),
 'reset':  ('리셋','',["M3 12a9 9 0 1 0 3-6.7L3 8","M3 3v5h5"],0),
 'power':  ('전원 껐다 켜기','',["M12 2v10","M5.6 6.6a8 8 0 1 0 12.8 0"],0),
 'bookmark-save':('빠른 저장','게임 메뉴의 디스켓 (디스켓은 디스크에만)',["M6 3h12v18l-6-4.5L6 21z","M12 7v6M9 10h6"],0),
 'bookmark-load':('불러오기','게임 메뉴',["M6 3h12v18l-6-4.5L6 21z","M10 7l5 3-5 3z"],0),
 'film':   ('녹화 영상','게임 메뉴',[rect(3,4,18,16,2),"M10 9l5 3-5 3z"],0),
 'sliders':('고급','게임 메뉴',["M4 7h9M17 7h3M4 17h3M11 17h9",circ(15,7,2),circ(9,17,2)],0),
 'save':   ('저장','',["M5 3h11l3 3v15H5z","M8 3v5h7V3M8 21v-7h8v7"],0),
 'load':   ('불러오기','',["M12 3v12M7 10l5 5 5-5","M4 21h16"],0),
 'camera': ('스크린샷','',["M14.5 4h-5L7.5 6.5H4a2 2 0 0 0-2 2V18a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V8.5a2 2 0 0 0-2-2h-3.5z",circ(12,13,3.5)],0),
 'record': ('녹화','',[circ(12,12,9),circ(12,12,4.5)],2),
 'stop':   ('녹화 끝내기','',[circ(12,12,9),"M9 9h6v6H9z"],2),
 'share':  ('공유','',[circ(18,5,2.5),circ(6,12,2.5),circ(18,19,2.5),"M8.2 10.8l7.6-4.4M8.2 13.2l7.6 4.4"],0),
 'eject':  ('꺼내기','',["M12 4 4 13h16z","M4 19h16"],0),
 'trash':  ('지우기','',["M4 7h16M10 11v6M14 11v6","M6 7l1 13h10l1-13M9 7V4h6v3"],0),
 'exit':   ('게임 종료','',["M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4","m16 17 5-5-5-5M21 12H9"],0),
 # overlay buttons on the game screen
 'panel':  ('게임 메뉴 열기','게임 화면 "☰ 메뉴" 대체: 오른쪽 가장자리 패널 모양',[rect(3,4,18,16,2),"M14 4v16","M16.5 9h2M16.5 12h2M16.5 15h2"],0),
 'rotate': ('화면 회전','게임 화면 ⟳ 대체: 폰 + 도는 화살표',[rect(8,6,8,12,1.5),"M11 15h2","M3 10a9 9 0 0 1 6.5-6.7","M7 2.5l2.7.8-.8 2.7","M21 14a9 9 0 0 1-6.5 6.7","M17 21.5l-2.7-.8.8-2.7"],0),
 # navigation & status
 'back':   ('뒤로','',["M19 12H5M12 19l-7-7 7-7"],0),
 'chev':   ('들어가기','줄 끝 › 글자 대체',["m9 18 6-6-6-6"],0),
 'close':  ('닫기','✕ 글자 대체',["M18 6 6 18M6 6l12 12"],0),
 'plus':   ('추가','+ 글자 대체',["M12 5v14M5 12h14"],0),
 'check':  ('완료 · 켜짐','✓ 글자 대체',["M5 12.5 10 17 19 7"],0),
 'warn':   ('주의','이유 줄 · 경고',["M12 3 2 20h20z","M12 10v4M12 17h.01"],0),
 'info':   ('도움말','',[circ(12,12,9),"M12 11v5M12 8h.01"],0),
}
# sprite
sym = []
for k,(lab,where,paths,fill) in I.items():
    attrs = 'fill="currentColor" stroke="none"' if fill else ''
    body = ''.join(f'<path d="{d}"/>' for d in paths)
    if fill == 2:   # an outline around a solid shape
        attrs, body = '', f'<path d="{paths[0]}"/></g><g fill="currentColor" stroke="none"><path d="{paths[1]}"/>'
    sym.append(f'  <symbol id="i-{k}" viewBox="0 0 24 24"><g {attrs}>{body}</g></symbol>')
sprite = ('<svg xmlns="http://www.w3.org/2000/svg" style="display:none">\n'
  '  <!-- OmniMSX icon set v1: 24 grid, stroke 1.75, round caps/joins. Use: <svg class="i"><use href="icons.svg#i-NAME"/></svg>\n'
  '       CSS: svg.i{width:24px;height:24px;fill:none;stroke:currentColor;stroke-width:1.75;stroke-linecap:round;stroke-linejoin:round} -->\n'
  + '\n'.join(sym) + '\n</svg>\n')
open(os.path.join(out,'icons.svg'),'w').write(sprite)
json.dump({k:{'label':v[0],'replaces':v[1]} for k,v in I.items()}, open(os.path.join(out,'icons.json'),'w'), ensure_ascii=False, indent=1)
# android vector drawables for the overlay buttons
for k in ['panel','rotate','play','pause','ff']:
    lab,where,paths,fill = I[k]
    ps = ''.join(
      (f'  <path android:fillColor="#FFFFFFFF" android:pathData="{d}"/>\n' if fill else
       f'  <path android:strokeColor="#FFFFFFFF" android:strokeWidth="1.75" android:strokeLineCap="round" android:strokeLineJoin="round" android:fillColor="#00000000" android:pathData="{d}"/>\n')
      for d in paths)
    xml = ('<?xml version="1.0" encoding="utf-8"?>\n<!-- OmniMSX icon set v1: '+k+' ('+lab+') -->\n'
      '<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24">\n'
      + ps + '</vector>\n')
    open(os.path.join(out,'android',f'ic_omni_{k.replace("-","_")}.xml'),'w').write(xml)
# sheet
cells=[]
for k,(lab,where,paths,fill) in I.items():
    cells.append(f'<div class="ic"><svg class="i{" f" if fill == 1 else ""}"><use href="#i-{k}"/></svg><b>{lab}</b><code>{k}</code>{"<span>"+where+"</span>" if where else ""}</div>')
sizes=''.join(f'<div class="sz"><svg class="i" style="width:{s}px;height:{s}px"><use href="#i-{k}"/></svg></div>' for s in (18,20,24,32) for k in ('cart','floppy','tape','rotate','panel'))
html=f'''<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>OmniMSX 아이콘 세트 v1</title><style>
body{{margin:0;background:#0A0B0E;color:#E8EAF0;font-family:system-ui,"Noto Sans KR",sans-serif}}
.wrap{{max-width:1200px;margin:0 auto;padding:32px 24px 56px}}
h1{{font-size:28px;margin:0 0 6px}} p{{color:#9AA0AE;line-height:1.6;margin:0 0 18px}} h2{{color:#F2A93B;font-size:18px;margin:30px 0 12px}}
svg.i{{width:28px;height:28px;fill:none;stroke:currentColor;stroke-width:1.75;stroke-linecap:round;stroke-linejoin:round}}
.grid{{display:grid;grid-template-columns:repeat(6,1fr);gap:10px}}
.ic{{background:#171A21;border:1px solid #2A2E3A;border-radius:14px;min-height:132px;padding:14px 8px 10px;display:flex;flex-direction:column;align-items:center;gap:6px;text-align:center;font-size:13px}}
.ic b{{font-weight:600}} .ic code{{font-size:11px;color:#9AA0AE}} .ic span{{font-size:11px;color:#F2A93B;line-height:1.35}}
.sizes{{display:grid;grid-template-columns:repeat(5,64px);gap:6px;background:#171A21;border:1px solid #2A2E3A;border-radius:14px;padding:12px;width:max-content}}
.sz{{height:56px;display:flex;align-items:center;justify-content:center;color:#C4C8D4}}
.ov{{display:flex;gap:14px;align-items:center}}
.pill{{height:44px;padding:0 16px 0 12px;border-radius:22px;background:#101217cc;border:1px solid #3A3F4D;display:flex;align-items:center;gap:8px;font-size:14px}}
.round{{width:44px;height:44px;border-radius:22px;background:#101217cc;border:1px solid #3A3F4D;display:flex;align-items:center;justify-content:center}}
.round svg.i,.pill svg.i{{width:22px;height:22px}}
.scene{{width:560px;height:150px;border-radius:16px;background:linear-gradient(#141c4a,#25307a 78%,#2f7a2f 78%);position:relative;padding:12px;display:flex;justify-content:flex-end;align-items:flex-start;gap:10px}}
</style></head><body>{sprite}<div class="wrap">
<h1>OmniMSX 아이콘 세트 v1</h1>
<p>한 벌 {len(I)}개. 24 격자, 선 굵기 1.75, 끝과 모서리는 둥글게. 채움은 재생·일시정지처럼 원래 꽉 찬 기호만. 앱 안의 글자 기호(›, ▶, ⟳, ☰, ✕, ⏪, ⏸, +, ✓)는 모두 이 세트로 바꿉니다. 호박색 글씨는 지금 무엇을 대체하는지입니다.</p>
<div class="grid">{''.join(cells)}</div>
<h2>크기별로 보기 (18 · 20 · 24 · 32)</h2>
<div class="sizes">{sizes}</div>
<h2>게임 화면 위 버튼</h2>
<p>"☰ 메뉴"는 위에서 내려오는 메뉴처럼 읽히기 쉬워서, 실제로 열리는 모양(오른쪽 가장자리 패널)을 그린 아이콘으로 바꿉니다. 회전 ⟳은 새로고침과 헷갈려서 폰 + 도는 화살표로 바꿉니다. 두 버튼은 Android 벡터 파일로도 넣었습니다(android/ic_omni_panel.xml, ic_omni_rotate.xml).</p>
<div class="scene"><div class="round"><svg class="i"><use href="#i-rotate"/></svg></div><div class="pill"><svg class="i"><use href="#i-panel"/></svg>메뉴</div></div>
</div></body></html>'''
open(os.path.join(out,'icon-sheet.html'),'w').write(html)
print(len(I))
