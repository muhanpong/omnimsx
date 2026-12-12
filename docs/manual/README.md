# OmniMSX 사용 설명서 (소스)

- 원고: `src/NN-<페이지-이름>.md` (한국어). 장 사이 링크는 위키 페이지 이름으로 씁니다: `[설치](설치와-업데이트)`.
- 그림: `img/` (화면 사진은 `scripts/manual/capture.cjs`로 앱의 웹 화면 코드를 예시 데이터로 띄워 찍은 것, 배치도는 SVG).
- 만들기:
  - HTML: `pip install markdown && python3 scripts/manual/build.py html` → `index.html`
  - PDF: `node scripts/manual/pdf.cjs` → `OmniMSX-사용설명서.pdf` (Playwright 필요)
  - 위키: `python3 scripts/manual/build.py wiki <폴더>`
- 게시: `main`에 반영되면 `.github/workflows/manual.yml`이 GitHub Pages와 위키에 올립니다.

앱 동작이 바뀌면 해당 장을 고치고 위 명령으로 다시 만드세요.
