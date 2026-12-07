---
name: dok3-naver-blog
description: Playwright MCP 로 네이버 블로그(SmartEditor ONE)에 글을 올리고 관리한다 — 증시 리포트(개장 전·마감) 글 형식, 본문 붙여넣기, 태그(최대 30개), 카테고리 만들기·순서 바꾸기, 발행한 글의 카테고리 옮기기, 임시저장·발행. "네이버 블로그에 올려", "블로그 카테고리 만들어", "카테고리 맨 위로", "태그 넣어줘", "글 카테고리 옮겨" 요청에 쓴다. 본문 문장은 dok3-writer-kr 가 쓰고 이 스킬은 브라우저 조작만 맡는다.
metadata:
  internal: true
---

# dok3-naver-blog

## 역할

네이버 블로그 글쓰기·관리 화면을 Playwright MCP 로 조작한다. 본문 작성과 교정은 `dok3-writer-kr` 에 맡긴다.
2026-11-13 블로그 `diablodok` 에서 실측한 순서다(#122).

## 지키는 것

- **로그인은 사용자가 한다.** 로그인 화면이 나오면 멈추고 Playwright 창에서 직접 로그인해 달라고 한다. 아이디·비밀번호를 입력하지 않는다.
- **발행은 사용자 확인 뒤에만 누른다.** 기본 동작은 임시저장이다. 발행 설정 창의 최종 "발행" 버튼은 "발행해", "ㄱㄱ" 같은 명시 지시가 있을 때만 누른다.
- **카테고리 삭제는 사용자가 이름을 짚어 지시할 때만 한다.** 카테고리를 지우면 그 안의 글과 예약 글이 모두 지워진다(삭제 확인창 문구, 2026-11-13 실측). 글이 1개 이상이면 멈추고 글을 먼저 옮길지 묻는다.
- **강조를 빼고 저장하지 않는다.** 본문·사진 → 원고 대조 → 강조 → 다시 대조 → 임시저장 순서다. 증시 리포트 글의 면책 문장은 빨강 굵게가 필수다.
- **브라우저 프로필이 잡혀 있으면 복사본으로 띄운다.** `Browser is already in use` 가 나오면 다른 세션이 같은 프로필(`~/.cache/playwright-claude`)을 쓰는 중이다. 그 창이 글 수정 화면이면 닫는 순간 고치던 내용이 사라지므로 프로세스를 죽이지 않는다. 기다리지도 않는다. 8절 "프로필이 잡혀 있을 때" 순서대로 프로필 복사본으로 Chrome 을 하나 더 띄워 작업한다(2026-11-18 사용자 지시).
- 파일 저장(스크린샷·스냅샷)은 작업 디렉터리와 `.playwright-mcp/` 안에서만 된다. 스크래치패드 경로는 거부된다. 작업이 끝나면 `.playwright-mcp/` 를 지운다.

## 1. 글쓰기 화면 열기

1. `browser_navigate` 로 `https://blog.naver.com/GoBlogWrite.naver` 를 연다.
2. URL 이 `nid.naver.com/nidlogin` 이면 로그인 대기다. 사용자에게 로그인을 부탁하고 턴을 끝낸다.
3. 로그인 뒤 다시 열면 `blog.naver.com/<블로그ID>?Redirect=Write` 로 바뀐다. 에디터는 `iframe#mainFrame` 안에 있다.

## 2. 제목·본문 넣기

에디터는 마크다운을 렌더하지 않는다. 백틱·`#`·`**` 가 그대로 보이므로 빼고 넣는다.
본문은 HTML 클립보드 붙여넣기로 넣는다. `<h2>` 는 소제목으로, `<p><br></p>` 는 빈 줄로 들어간다.

```js
// browser_run_code_unsafe
async (page) => {
  const title = "제목";
  const blocks = [["p", "첫 문단"], ["h2", "소제목"], ["p", "본문"]];
  const esc = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  const html = blocks.map(([t, s]) => (t === "h2" ? "<p><br></p>" : "") + `<${t}>${esc(s)}</${t}>`).join("");
  const text = blocks.map(([, s]) => s).join("\n\n");
  await page.context().grantPermissions(["clipboard-read", "clipboard-write"], { origin: "https://blog.naver.com" });
  const f = page.frameLocator("#mainFrame");
  const frame = page.frame({ name: "mainFrame" });
  await f.locator(".se-documentTitle .se-text-paragraph").first().click();
  await page.keyboard.press("Meta+A");
  await page.keyboard.press("Backspace");
  await page.keyboard.type(title, { delay: 15 });
  await f.locator(".se-component.se-text .se-text-paragraph").first().click();
  await page.keyboard.press("Meta+A");   // 기존 본문을 지운다
  await page.keyboard.press("Backspace");
  await frame.evaluate(async ({ html, text }) => {
    await navigator.clipboard.write([new ClipboardItem({
      "text/html": new Blob([html], { type: "text/html" }),
      "text/plain": new Blob([text], { type: "text/plain" }),
    })]);
  }, { html, text });
  await page.keyboard.press("Meta+V");
  await page.waitForTimeout(1500);
  const got = await frame.$$eval(".se-component-content .se-text-paragraph",
    els => els.map(e => e.innerText.trim()).filter(Boolean));
  return got;  // [제목, 문단...] — blocks 와 한 줄씩 대조한다
}
```

넣은 뒤 반환값을 원고와 문단 단위로 대조한다. 한 문단이라도 다르면 저장하지 않는다.

붙여넣기로 바뀌는 요소(2026-11-13 실측):

| HTML | 에디터 컴포넌트 |
|---|---|
| `<h2>` | 소제목 |
| `<ul><li>` | 글머리 기호 목록 |
| `<blockquote><p>` | 인용구(`.se-component.se-quotation`). 출처 칸은 비어 있다 |
| `<p><br></p>` | 빈 줄 |

- 인용구 출처는 붙여넣은 뒤 `.se-quotation .se-text-paragraph` 마지막 칸을 눌러 입력한다. 본문 안에 "— 이름" 으로 적지 않는다.
- 여러 줄로 감긴 문단에서 `End` 는 화면상 줄 끝으로만 간다. 문단 끝을 지우려고 `Backspace` 를 반복하면 중간 글자가 지워진다. 문단을 고칠 때는 세 번 클릭(`click({ clickCount: 3 })`)으로 문단을 고른 뒤 다시 입력한다.
- 에디터는 자체 스크롤 영역이다. `window.scrollTo` 는 듣지 않으니 `page.mouse.wheel` 로 움직인다.
- `<b>` 는 굵게로 들어간다. 사진 아래 "사진 설명을 입력하세요." 는 편집 화면의 안내 문구라 발행 글에는 나오지 않는다. 대조할 때는 빼고 센다.
- `browser_run_code_unsafe` 안에서는 `require` 를 쓸 수 없다. 긴 원고는 데이터를 박아 넣은 스크립트 파일을 `.playwright-mcp/` 에 만들고 `filename` 으로 실행한다.

### 사진 넣기 — 구간을 나눠 단계별로

사진은 커서 위치에 들어간다. 원고를 사진 자리에서 구간으로 나누고, 구간마다 아래 세 단계를 반복한다(2026-11-14 실측).

1. `browser_run_code_unsafe`: 직전 구성요소가 사진이면 그 사진을 누르고 `Enter` 로 새 문단을 만든다. 구간 HTML 을 붙여넣는다. 사진 버튼(`button.se-image-toolbar-button`)을 **기다리지 않고** 누른다(`.click().catch(() => {})`).
2. MCP 가 파일 선택 창을 모달로 잡는다. `browser_file_upload` 로 파일 경로를 넘긴다. 경로는 작업 디렉터리 안이어야 한다.
3. 다음 구간으로 간다. 마지막 구간 뒤에는 사진 버튼을 누르지 않는다.

스크립트 안에서 `page.waitForEvent('filechooser')` 로 직접 처리하지 않는다. MCP 가 같은 창을 모달로 잡아 호출이 먼저 반환되고, 스크립트는 뒤에서 계속 돌아 다음 모달을 연다. 결과를 확인할 수 없고 뒤이은 호출이 "modal state" 오류로 막힌다.
끝나면 `.se-component.se-image img` 의 파일 이름 순서로 사진 위치를 확인한다. 첫 사진이 "대표"(썸네일)가 된다.

### 강조 넣기 — 본문과 사진을 다 넣은 뒤

본문 대조가 끝나면 강조를 넣는다. **이 단계를 건너뛰고 저장하지 않는다.** 2026-11-16 저녁 글에서 통째로 빠뜨려 사용자가 지적했다(#133).

`scripts/emphasis.js` 가 글자 범위를 고르고 굵게·색·크기를 입힌 뒤 읽은 값으로 확인한다.

1. 강조할 곳을 `[{para, text, bold?, color?, size?}]` 로 적는다. `para` 는 그 문단에만 있는 글귀, `text` 는 강조할 글자다. 같은 글자가 요약과 본문에 둘 다 있으면 `para` 로 가른다.
2. `scripts/emphasis.js` 의 `const ITEMS = [];` 줄에 그 배열을 넣은 사본을 `.playwright-mcp/` 에 만들고 `browser_run_code_unsafe` 의 `filename` 으로 실행한다.
3. 반환값 `failed` 가 빈 배열이어야 한다. 남으면 그 항목만 담아 다시 돌린다. 이미 된 속성은 건너뛰므로 여러 번 돌려도 된다.
4. 강조 뒤에 본문을 원고와 한 번 더 대조한다. 고르다가 글자가 지워지지 않았는지 본다.

스크립트가 하는 일과 실측(2026-11-16):

- 에디터는 `document.getSelection()` 이 비어 있다. `Range` 의 화면 좌표를 구해 마우스로 드래그해 고른다. 고르기 전에 그 문단을 `scrollIntoView` 로 화면 가운데에 둔다.
- 문단 전체를 고를 때는 드래그 대신 세 번 클릭을 쓴다. 문단 끝까지 드래그하면 크기 적용 때 고르기가 풀렸다.
- 버튼은 본문 위 속성 막대의 것을 누른다. 굵게 `button.se-bold-toolbar-button.se-property-toolbar-toggle-button`, 글자색 `button.se-font-color-toolbar-button.se-property-toolbar-color-picker-button`, 글자 크기 `button.se-font-size-code-toolbar-button.se-property-toolbar-label-select-button`. 같은 클래스 이름의 떠 있는 막대 버튼이 따로 있어 앞 클래스만으로 고르면 엉뚱한 것을 누른다.
- 색은 색상표의 `.se-property-color-picker-container button[data-color="<hex>"]` 를 누른다. 증시 리포트 기본 색상은 빨강 `#ff0010`(상승·순매수·면책), 파랑 `#0078cb`(하락·순매도), 진한 남색 `#004e82`(일반 수치·결론)다.
- 글자 크기 선택지는 `button.se-toolbar-option-text-button[data-value="fs19"]` 로 고른다. 글자가 `19\n19` 로 읽혀 글자로는 못 고른다. 크기는 11·13·15·16·19·24·28·30·34·38 이고 본문 기본은 15 다.
- 굵게는 토글이다. 이미 굵은 글자에 다시 누르면 풀린다. 스크립트는 지금 값을 읽고 필요한 것만 누른다.
- 적용 결과는 그 글자의 `color`·`font-weight`·`font-size` 계산값으로 읽는다. 굵게는 `<span>` 안의 `<b>` 로 들어가므로 `<span>` 이 아니라 글자 노드의 부모를 읽는다.
- 30곳에 약 1분 걸렸다. 첫 실행에서 2곳이 크기·굵게가 빠졌고 다시 돌려 채웠다.

새로 쓰는 원고라면 굵게만은 붙여넣는 HTML 에 `<b>` 로 넣어도 된다. 색과 크기는 붙여넣기로 들어가는지 확인하지 못했으니 스크립트로 넣는다.

### 표와 코드 블록 넣기 — 기술 글

2026-11-18 Codex 설정 글(코드 13개, 표 7개)에서 실측했다.

- `<table><tbody><tr><td>` 를 붙여넣으면 표 컴포넌트(`.se-component.se-table`)가 된다. 머리 행은 `<td><b>` 로 굵게 넣는다.
- 코드는 삽입 막대의 **소스코드** 버튼(`button.se-code-toolbar-button`)으로 커서 자리에 코드 컴포넌트를 만든 뒤, 클립보드에 평문을 쓰고 `Meta+V` 로 붙여넣는다. 줄바꿈이 그대로 남는다. 코드 컴포넌트 뒤에는 빈 문단이 저절로 생기므로 다음 구간은 그 문단에 붙여넣는다.
- 코드 블록을 누르면 뜨는 막대에서 배경을 고른다. 흰 배경은 본문과 구분되지 않으니 **어두운 배경**(`button.se-code-code_black-toolbar-button`)을 쓴다. 적용되면 컴포넌트 class 가 `se-l-code_black` 이 된다. 언어를 고르는 메뉴는 없고 색칠은 에디터가 추측한다.
- 이미 넣은 코드의 글을 바꿀 때는 `.se-code-source` 를 눌러 `textarea.se-code-source-editor` 를 연 뒤 `Meta+A` 와 붙여넣기로 바꾸고, `inputValue()` 로 원고와 대조한다.
- 모바일(폭 390)에서 코드는 가로 스크롤로 숨는다. 긴 줄은 오른쪽이 잘린 것처럼 보인다. 줄을 약 36칸(한글은 2칸)으로 다시 짠다. 줄 끝 주석은 윗줄로 올리고, 긴 출력은 띄어쓰기에서 끊어 들여쓴다. 설정 블록은 `# 파일 경로`, 터미널 블록은 `$ 명령` 으로 시작한다. 다시 짠 설정은 원래 도구로 다시 검증한다(예: `codex --strict-config`).
- 넘침은 모바일 미리보기에서 `.se-module-code` 의 `scrollWidth > clientWidth` 로 센다. 0 이어야 한다.
- 원문 링크는 안내 문장과 주소를 두 줄로 나눈다(2026-11-18 사용자가 직접 이렇게 고쳤다).

## 3. 임시저장

- 저장 버튼은 `#mainFrame` 안의 `button[class*="save_btn"]`, 임시저장 개수는 `button[class*="save_count_btn"]` 다.
- 같은 에디터에서 다시 저장하면 새 글이 생기지 않고 같은 임시저장 글을 덮어쓴다. 개수가 그대로인 것이 정상이다.
- 개수 버튼을 누르면 "임시저장 글" 목록이 뜬다. 제목과 저장 시각으로 확인하고 `Escape` 로 닫는다.

## 4. 태그 넣기

1. 상단 "발행" 버튼(`button[class*="publish_btn"]`)을 누르면 발행 설정 창이 열린다. 이 버튼은 발행하지 않는다.
2. 태그 입력칸은 `input[placeholder*="태그"]` 다. 최대 30개다.
3. 태그마다 입력하고 `Enter` 를 누른다. 띄어쓰기 없이 쓴다.

```js
const input = frame.locator('input[placeholder*="태그"]').first();
await input.click();
for (const t of tags) { await page.keyboard.type(t, { delay: 10 }); await page.keyboard.press("Enter"); }
```

넣은 뒤 `#` 로 시작하는 태그 개수를 세어 확인한다. 태그 하나짜리 요소만 센다(`/^#\S+$/` 에 맞는 것). 태그 묶음 상자도 `#` 로 시작해 함께 세면 하나 많게 나온다(2026-11-16).

## 5. 발행

- 발행 설정 창에서 카테고리·주제·공개 설정·발행 시간을 사용자에게 보여 준다. 카테고리 기본값은 마지막에 쓴 카테고리라 의도와 다를 수 있다.
- 주제는 설정 창의 "주제 선택 안 함 >" 링크(`a[class*="link__"]`)를 눌러 연다. `label[class*="radio_label"]` 중 이름이 맞는 것을 고르고 `button[class*="ok_btn"]` 을 누른다. 증시요약은 "비즈니스·경제" 다.
- 발행하지 않고 설정 창만 닫을 때는 `button[class*="publish_fold_btn"]`("발행 설정 닫기")을 누른 뒤 임시저장한다. 카테고리·주제·태그는 임시저장 글에 남는다.
- 사용자 지시가 있으면 `button[class*="confirm_btn"]` 을 누른다. 발행되면 URL 이 `blog.naver.com/<블로그ID>/<글번호>` 로 바뀐다. 이 URL 을 보고한다.

## 6. 카테고리 만들기와 순서 바꾸기

카테고리 관리 화면은 `https://admin.blog.naver.com/<블로그ID>/config/blog` 다. 편집 영역은 `iframe[name=papermain]` 안에 있다.
`AdminMain.naver?Redirect=CategoryManage` 는 기본 설정으로 가므로 쓰지 않는다.

버튼은 글자가 아니라 이미지다. `alt` 가 아니라 클래스로 누른다.

| 동작 | 선택자 |
|---|---|
| 카테고리 추가 | `img._addCategoryView` |
| 구분선 추가 | `img._addLineView` |
| 삭제 | `img._deleteCategoryView` |
| 위 · 아래 | `img._moveUp` · `img._moveDown` |
| 맨위 · 맨아래 | `img._moveFirst` · `img._moveLast` |
| 이름 | 목록 안 `input.cat_input`, 오른쪽 `#category_name` |
| 저장 | 아래쪽 "확인" 버튼 |

순서는 다음과 같다.

1. 목록에서 **"카테고리 전체보기"** 를 먼저 고른다. 다른 카테고리를 고른 채 추가하면 그 하위 카테고리로 들어간다.
2. `img._addCategoryView` 를 누른다. 목록 맨 아래에 "게시판" 이름으로 생긴다.
3. `input.cat_input` 에 이름을 넣고 `Enter` 를 누른다. `#category_name` 값이 같은지 확인한다.
4. "확인" 을 눌러 저장한다. **저장 전에는 정렬 버튼이 듣지 않는다**(아이콘이 `*2.gif` 회색).
5. 새 카테고리를 다시 고르고 `img._moveFirst` 로 맨 위에 올린다. "확인" 을 한 번 더 누른다.
6. 페이지를 다시 열어 목록 순서를 스크린샷으로 확인한다.

잘못 추가했으면 저장 전에 페이지를 새로고침해 버린다. `beforeunload` 확인 창이 뜨면 수락한다. 삭제 버튼보다 안전하다.

카테고리를 지울 때는 다음 순서를 따른다.

1. 목록에서 카테고리를 고르고 이름 옆 글 개수를 읽는다. `(0)` 이 아니면 멈추고 사용자에게 묻는다.
2. `img._deleteCategoryView` 를 누르면 페이지 안 레이어가 뜬다. 브라우저 대화상자가 아니라서 `dialog` 이벤트로 잡히지 않는다.
3. 레이어 문구 "카테고리에 속한 N개의 글이 모두 삭제됩니다" 의 N 을 다시 확인한다. 0 일 때만 레이어 안 "삭제" 를 누른다.
4. 목록에서 사라진 것을 보고 아래쪽 "확인" 으로 저장한다. 페이지를 다시 열어 목록과 "카테고리 전체보기" 글 수를 확인한다.

글쓰기·수정 화면이 열린 탭에서 관리 화면으로 이동하면 고치던 내용이 사라진다. 관리 작업은 `browser_tabs` 로 새 탭을 열어서 한다.

## 7. 발행한 글의 카테고리 옮기기

1. `https://blog.naver.com/PostUpdateForm.naver?blogId=<블로그ID>&logNo=<글번호>` 를 연다. 이 화면은 iframe 없이 최상위 문서에 에디터가 있다.
2. 상단 "발행" 버튼으로 설정 창을 연다.
3. 카테고리 선택 상자(`button[class*="selectbox_button"]`)를 누르고 `[class*="selectbox"] li` 중 원하는 이름을 고른다. 하위 카테고리는 "하위 카테고리\n이름" 으로 읽힌다.
4. 태그는 유지된다. 개수를 세어 확인한 뒤 `button[class*="confirm_btn"]` 을 누른다.
5. 이동한 URL 에 `categoryNo=` 가 붙는다. 글 화면의 카테고리 이름으로 확인한다.

## 8. 프로필이 잡혀 있을 때 — 복사본 Chrome

Playwright MCP 대신 직접 띄운 Chrome 에 CDP(크롬 원격 디버깅 연결)로 붙어 작업한다. 2026-11-18 에 이 방식으로 글 등록, 발행한 글 수정, 카테고리 추가와 이동을 끝까지 했다.

1. 프로필을 복사한다. 캐시는 뺀다(약 400MB → 22MB).
   ```bash
   rsync -a --exclude 'Default/Cache' --exclude 'Default/Code Cache' --exclude 'Default/Service Worker' \
     --exclude 'Singleton*' ~/.cache/playwright-claude/ ~/.cache/playwright-claude-2/
   ```
2. 복사본으로 Chrome 을 띄운다. **`--use-mock-keychain --password-store=basic` 을 반드시 준다.** Playwright 가 이 옵션으로 쿠키를 암호화해 두어서, 빼면 복사본이 로그인 화면으로 간다(실측).
   ```bash
   "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --user-data-dir="$HOME/.cache/playwright-claude-2" \
     --use-mock-keychain --password-store=basic --remote-debugging-port=9333 \
     --no-first-run --no-default-browser-check "https://blog.naver.com/GoBlogWrite.naver" &
   ```
3. 단계마다 Node 스크립트로 붙는다. `playwright-core` 는 npx 캐시의 `@playwright/mcp` 에 들어 있다(`ls -d <npm 캐시>/_npx/*/node_modules/playwright-core`). `createRequire` 로 불러 `chromium.connectOverCDP("http://127.0.0.1:9333")` 를 쓰고, 끝날 때 `browser.close()` 대신 `process.exit()` 한다. CDP 연결에서 `close()` 는 그 Chrome 을 끌 수 있다.
4. 글쓰기 화면의 에디터는 `iframe#mainFrame` 안, 수정 화면(`PostUpdateForm`)과 관리 화면의 `papermain` 은 위 절차와 같다.
5. 사진은 이 방식에서 `Promise.all([page.waitForEvent("filechooser"), 사진 버튼.click()])` 뒤 `chooser.setFiles(경로)` 로 바로 넣는다. MCP 모달 문제가 없다.
6. "작성 중인 글이 있습니다" 창이 뜨면 원래 프로필을 쓰는 세션의 자동저장본일 수 있다. 취소하면 새 글로 시작하지만 그 자동저장본이 덮일 수 있다. 취소했다면 사용자에게 알린다.
7. 끝나면 복사본 Chrome 을 끄고(`pkill -f 'user-data-dir=.*playwright-claude-2'`) 복사본 폴더를 지운다. 로그인 쿠키가 들어 있다.

발행 여부는 브라우저 없이 `https://rss.blog.naver.com/<블로그ID>.xml` 이나 `m.blog.naver.com/<블로그ID>/<글번호>` 로 확인할 수 있다.

## 에디터 도움말에서 확인한 것

글쓰기·수정 화면 오른쪽 아래 "?" 버튼(`button.se-util-button-guide`)을 누르면 도움말 패널이 열린다. 항목은 27개다.
항목은 `.se-help-content` 안 글자로 열고, 본문은 `.se-help-layer`, 뒤로가기는 `.se-help-layer-button-back` 이다.
2026-11-13 전체를 읽고 자동화에 필요한 것만 옮겼다.

**글자와 문단**
- 제목은 최대 100자다.
- 텍스트 유형은 소제목·본문·인용구 세 가지다. 붙여넣은 `<h2>` 는 소제목이 된다. 이미 넣은 문단은 블록 선택 뒤 속성 도구 막대의 유형 상자에서 바꾼다.
- 인용구에는 "출처" 입력란이 따로 있다. 증권사 연구원 발언처럼 출처가 있는 인용에 쓴다.
- 속성 도구 막대에 "맞춤법" 검사가 있다. 발행 전 점검에 쓸 수 있다.

**자동 변환 — 의도하지 않은 결과가 생길 수 있다**
- 본문에 URL 을 붙여넣으면 링크 카드 컴포넌트가 자동으로 생긴다. 유튜브·네이버TV 주소는 영상으로 임베드된다. 주소만 남기려면 생긴 카드를 지운다.
- 본문에 `#태그명` 을 입력하면 태그가 자동으로 추가된다. 본문에 `#122` 같은 이슈 번호나 `#` 로 시작하는 낱말을 쓰지 않는다. 붙여넣기에도 적용되는지는 확인하지 못했다.
- 추천 템플릿을 고르면 작성 중인 글이 자동 임시저장되고 문서 전체가 템플릿으로 바뀐다. 템플릿 패널은 열지 않는다.

**단축키(macOS)**

| 동작 | 단축키 |
|---|---|
| 임시저장 | `Cmd+Shift+S` |
| 구분선 · 인용구 | `Ctrl+Option+H` · `Ctrl+Option+Q` |
| 사진 첨부 · 템플릿 목록 | `Ctrl+Option+I` · `Ctrl+Option+T` |
| 왼쪽 · 가운데 · 오른쪽 정렬 | `Ctrl+Option+L` · `Ctrl+Option+C` · `Ctrl+Option+R` |
| 굵게 · 실행취소 | `Cmd+B` · `Cmd+Z` |

**발행 설정**
- 공개 범위는 전체·이웃·서로이웃·비공개 네 가지다.
- 발행 설정 항목은 댓글·공감·검색 허용, CCL 표시, 블로그/카페 보내기, 외부 보내기 허용이다.
- 발행 시간은 "현재" 와 "예약" 이다. 예약은 지정한 날짜·시각에 발행한다. "공지사항으로 등록" 도 같은 창에 있다.
- 태그는 입력하고 `Enter` 를 누르면 생기며 최대 30개다.

**검수**
- 오른쪽 아래 "?" 위의 기기 아이콘(`button.__mode-button`)을 누를 때마다 PC → Mobile → Tablet 미리보기로 바뀐다. 현재 모드는 클래스 끝(`-device-desktop`·`-device-mobile`)으로 안다. 발행 전에 모바일 화면을 스크린샷으로 확인한다.
- 수정 화면(`PostUpdateForm`)에는 임시저장 버튼이 없다. 고친 내용은 "발행"을 눌러야 남는다. 사용자 확인 전에는 화면을 닫지 말고 그대로 둔다.
- 임시저장 목록에서 글을 고르면 그 글을 불러온다. 목록에는 "삭제"·"전체삭제" 가 있다. 사용자 지시 없이 누르지 않는다.

## 증시 글을 쓸 때의 데이터 출처

- 지수는 네이버 증권 모바일 API(`m.stock.naver.com/api/index/KOSPI/basic`)가 정규장 값과 같다.
- 같은 API 의 종목 가격은 저녁에 시간외 값을 보여 준다. 2026-11-13 20:20 에 삼성전자는 209,000원(+0.48%)이었다. 기사의 정규장 종가는 20만6000원(-0.96%)이었다. 종목은 정규장 종가를 기사에서 확인한다.
- 투자자별 수급은 출처마다 다르다. 2026-11-13 외국인 순매도는 네이버 화면이 5,419억 원, 파이낸셜뉴스가 7,034억 원이었다. 출처와 시각을 글에 적는다.
- doksamlabs `stock_daily_candles`(yd-stock MCP 원천)에는 지수 코드가 없다. 당일 행은 08:10 장전 수집분이고 `volume=0` 인 자리표시 값이다. 장 마감 요약에 쓰지 않는다.
- 2026-11-14 확인한 네이버 증권 경로(인증 없음, 요청은 몇 건만 보낸다):

| 데이터 | 경로 |
|---|---|
| 지수 1분봉 | `api.stock.naver.com/chart/domestic/index/KOSPI/minute?startDateTime=YYYYMMDD0900&endDateTime=YYYYMMDD1530` |
| 전일·시가·고가·저가·거래대금, 투자자별·프로그램 매매·등락 종목 수 | `m.stock.naver.com/api/index/KOSPI/integration` (`dealTrendInfo`·`programTrendInfo`·`upDownStockInfo`) |
| 미국 지수 일별 마감 | `api.stock.naver.com/index/.INX/price?page=1&pageSize=3` (`.IXIC`·`.DJI` 도 같다) |
| 미국 종목 일별 마감 | `api.stock.naver.com/stock/NVDA.O/price?page=1&pageSize=3` |

## 증시 리포트 글 형식

2026-11-17 에 고쳤다(#141). 옛 이름은 "증시요약"이다. 근거는 2026-11-14 상위 16개 분석(#124)과 2026-11-17 같은 날 글 12개 비교다. 표본이 작고 공감 수는 이웃 수 영향이 커서 인과는 아니다.
본문은 dok3-writer-kr 의 "해설·분석 글" 형식으로 쓰고 `--source` 대조를 통과시킨다.

**전체 단계의 원본은 `busan/naver` 레포의 `AGENTS.yaml` `x-report-flow` 다**(#144). 사람용 설명은 그 레포의 `docs/blog/report-flow.md` 에 있다.
리포트를 쓸 때는 그 맵의 `steps` 21개를 `order` 순서로 따른다. `gate` 가 맞지 않으면 다음 단계로 가지 않고, `stop_if` 에 걸리면 멈춘다. 글에는 `required_sections` 13개가 모두 있어야 한다.
이 절은 글 형식만 다룬다. 단계가 맵과 다르면 맵이 우선한다.

**올리는 순서와 원본**: 글은 blog.doksam.com(`busan/blog-doksam`, 클론 `~/workspace/gitlab.doksam.com/blog-doksam` 의 `site/content/blog/market-{open,close,week}-YYYY-MM-DD.md`)에 먼저 올려 사용자가 확인한다. 네이버 블로그에는 확인이 끝난 뒤 마지막에 올린다(2026-11-17 사용자 지시). **"네이버에 올려" 요청을 받으면 새로 쓰지 않는다.** 먼저 blog-doksam 의 그 날짜 글과 `busan/naver` 의 `out/<날짜>-{evening,morning}/draft.json`·차트 PNG 를 찾고, 있으면 그 원고를 그대로 네이버 포맷으로 옮긴다(네이버 제목만 새로 쓴다). 없을 때만 원고를 만들고, blog.doksam.com 에 먼저 올린 뒤 네이버에 넣는다(2026-12-01 사용자 지시). www.doksam.com 은 지금 dok3search 화면이다. 그 주소가 200 을 줘도 블로그 글이 있다는 뜻이 아니다.

| | 아침: 개장 전 리포트 | 밤: 마감 리포트 |
|---|---|---|
| 제목 | `[MM/DD] 증시 개장 전 리포트: <핵심 수치>, <글의 답>` | `[MM/DD] 증시 마감 리포트: <핵심 수치>, <글의 답>` |
| 재료 | 디스코드 `📊｜국장` 채널의 07:01 개장 전 리포트, 간밤 뉴욕 기사, 전일 원자료 | 같은 채널의 23:01 마감 리포트, 마감 기사, 당일 원자료 |
| 본문 순서 | 간밤 뉴욕 → 재료 → 전일 국내 증시와 수급 → 오늘 장을 가리키는 지표와 해석 → 환율·금리 → 기름값 → 일정 | 지수 → 업종·종목 → 수급과 해석 → 바깥 재료 → 환율·금리 → 기름값 → 일정 |
| 체크포인트 | "오늘 체크포인트 세 가지" | "내일 체크포인트 세 가지" |

두 글에 공통인 것:

- **문체는 합니다체.** 2026-11-14 분석에서 공감 2개 이상인 글 9개가 모두 합니다체 위주였다.
- **제목**: 핵심을 앞 25자 안에 둔다. 검색 결과에서 그 뒤는 잘린다. 검색어인 "증시", "리포트", "코스피"가 들어가게 쓴다.
- **맨 위**: 세 줄 요약(글머리 목록) → 요약 카드 → 인용구로 글을 묶는 질문 → 답 한 문단 → 숫자 표. 첫 사진이 대표 사진이 되니 카드를 맨 앞에 둔다.
- **질문과 해석**: 그날 자료에서 질문 하나를 찾는다. 2026-11-17 마감은 "오늘은 무엇이 5,000선을 무너뜨렸나"였고 답은 "반도체가 아니라 넓어진 매도"였다. 해석에는 틀리는 조건을 적는다.
- **소제목**은 문장으로 쓴다. 예: "외국인은 종목이 아니라 시장을 팔았습니다". 3~4문단마다 하나씩 둔다.
- **표는 두 개 이상.** 맨 위 숫자 표와, 전일·당일이나 지표끼리 견주는 비교 표를 둔다. 2026-11-17 비교에서 잘 쓴 글은 표가 2~6개였다. 표가 에디터에 붙여넣기로 들어가는지는 확인하지 못했다. 안 들어가면 글머리 목록으로 바꾼다.
- **환율과 기름값을 싣는다**(2026-11-17 사용자 지시). 값은 librechat-ops 의 도구 MCP(doksam `127.0.0.1:3082`)에서 받는다. `ssh doksam` 으로 JSON-RPC `tools/call` 을 보낸다.
  - 환율: `/mcp/fx` 의 `exchange_rate`(통화 최대 5개, `date`), `exchange_rate_history`(`days`). 서울외국환중개 매매기준율이다. 장 마감 시세(15:30 기준가)와 다른 값이라 글에서 구별해 적는다.
  - 기름값: `/mcp/oil` 의 `oil_price`. `scope` 는 `national`·`sido`·`recent`·`lowest`, 오피넷은 하루 300건 한도다.
  - 개장 전 글은 그 시각에 나와 있던 전일 값을, 마감 글은 당일 값을 쓴다.
- **출처마다 다른 수치**: 외국인 순매도는 네이버 증권 화면과 기사마다 다르다. 범위를 적고 어느 출처 값을 쓰는지 밝힌다. 전날 글과 같은 출처를 쓴다.
- **강조는 의미별 3색과 크기**로 나눈다(2026-11-25 개정). 넣는 법은 "강조 넣기" 절을 따른다.
  - 문단의 길잡이 문장·항목 머리말(`{g|...}`): 검정 굵게.
  - 본문 핵심 수치(문단당 1~2곳): 상승·순매수는 빨강(`#ff0010`) 굵게(`{up|...}`), 하락·순매도는 파랑(`#0078cb`) 굵게(`{dn|...}`), 일반·중립 수치는 진한 남색(`#004e82`) 굵게(`{n|...}`).
  - 세 줄 요약의 대표 수치와 "정리"의 결론 문장: 굵게 + 글자 크기 19. 상승은 빨강(`#ff0010`, `{bu|...}`), 하락은 파랑(`#0078cb`, `{bd|...}`), 결론·중립은 진한 남색(`#004e82`, `{b|...}`).
- **면책 문장은 반드시 빨강(`#ff0010`) 굵게 + 16(`{d|...}`) 으로 강조한다.** "정리" 끝에 "이 글은 공개 자료를 정리한 것이며 매매 권유가 아닙니다." 를 두고 문단 전체를 강조한다(2026-11-16 사용자 지시).
- **사진 5장 이상.** 요약 카드, 코스피 1분봉, 투자자별 수급, 종목 등락, 환율·기름값 카드다. `busan/naver` 의 `market` 도구로 만든다. 환율·기름값 카드는 덮어쓰기 JSON 의 `board` 로 만든다. 글꼴은 도구에 내장한 SUIT(OFL)다. 네이버 증권 차트 이미지는 쓰지 않는다.
- **이모지는 쓰지 않는다. 과장하는 낱말도 쓰지 않는다.**
- **출처 목록**에는 데이터 출처와 기사 시각만 적는다. "차트는 직접 그렸다" 같은 제작 과정 메모는 넣지 않는다(2026-11-13 사용자 지시).
- **네이버 "나쁜 문서" 기준**: 기계적으로 생성한 내용만으로 된 글, 같은 내용을 반복하는 도배성 글. 정기 글이라도 그날 데이터로 쓴 고유 분석 문장을 넣고, 사람이 확인한 뒤 발행한다.

blog.doksam.com 판에서는 색 강조를 `<strong class="hl">`(핵심 수치), `hl hl-lg`(대표 수치·결론), `hl hl-note`(면책 문장)로 넣는다. 색은 사이트 경고색 변수 `--alert` 다.

## 다른 블로그 글과 비교할 때

- 검색은 librechat-ops 검색 MCP(`/mcp/search` 의 `naver_search`, `kind: blog`)로 한다. 공식 네이버 검색 API 를 탄다.
- `m.blog.naver.com/robots.txt` 는 `/api/` 를 막는다. 검색·공감 수를 주는 `/api/search/post` 를 부르지 않는다(2026-11-17 한 번 부른 뒤 확인해 멈췄다).
- 글 본문은 일반 글 주소(`m.blog.naver.com/<블로그ID>/<글번호>`)로 몇 건만, 사이에 2초 넘게 쉬며 받는다.
- 볼 것: 분량, 사진·표 수, 소제목이 문장인지, 첫머리에 관점이 있는지, 해석과 출처가 있는지. 남의 관점을 가져오지 않고 구성만 참고한다.

## 완료 보고

- 글 URL, 카테고리 이름, 태그 개수, 공개 설정을 보고한다.
- 강조를 몇 곳에 넣었는지와 검증 결과(`failed` 0건)를 보고한다. 증시 리포트 글이면 면책 문장 강조를 따로 적는다.
- 임시저장만 했으면 "발행 안 함" 을 분명히 쓴다.
- `.playwright-mcp/` 를 지웠는지 적는다.

## Learned warnings

- (2026-11-16) 강조(굵게·빨강·크기)를 넣지 않고 임시저장했다. 강조 규칙이 예약 실행 지시문에만 있고 스킬에는 없었다. "강조 넣기" 절과 `scripts/emphasis.js` 를 더하고, 저장 전 순서에 강조를 넣었다 (#133).
- (2026-11-16) 증시요약 글의 면책 문장 "이 글은 공개 자료를 정리한 것이며 매매 권유가 아닙니다." 는 반드시 빨강 굵게로 강조한다. 사용자 지시다 (#133).
- (2026-11-16) 글자 크기 선택지는 글자가 아니라 `data-value="fs<크기>"` 로 고른다. 글자로 고르면 30초 뒤 시간 초과로 끝난다 (#133).
- (2026-11-17) 다른 Claude 세션이 Playwright 프로필을 잡고 있어 글쓰기 화면을 열지 못했다. 강제로 닫지 않고 사용자에게 알렸다. 그 사이 글을 blog.doksam.com(당시 www.doksam.com)에 먼저 올려 확인받았고, 이 순서가 기본이 됐다 (#141).
- (2026-11-17) 네이버 블로그 검색 결과를 `m.blog.naver.com/api/search/post` 로 한 번 받은 뒤 robots.txt 가 `/api/` 를 막는 것을 확인했다. 그 뒤로는 검색 MCP(`naver_search`)를 쓴다 (#141).
- (2026-11-17) 같은 날 증시 글 12개와 비교하니 우리 글은 정확하지만 해석이 없었다. 질문 하나로 글을 묶고 해석과 반증 조건을 적는 형식으로 바꿨다 (#141).
- (2026-11-18) 프로필이 잡혀 "기다린다" 규칙대로 멈췄더니 사용자가 "하나 더 만들어서 하면 되잖아"라고 했다. 같은 날 다른 세션은 약 10분 기다렸다. 복사본 Chrome 절(8절)을 더하고 규칙을 바꿨다 (#155).
- (2026-11-18) 긴 문단 끝에 이어 붙이려고 마지막 문단을 누르고 `End` 를 눌렀더니 화면상 줄 끝에 붙어 문단 몇 개가 중간에서 잘려 섞였다. 마지막 문단의 오른쪽 아래 모서리를 마우스로 누른 뒤 `End` 를 눌러 고쳤다 (#155).
- (2026-11-18) 기술 글의 코드 블록을 흰 배경 그대로 두었더니 본문과 구분되지 않고 모바일에서 긴 줄이 잘려 보였다. 어두운 배경과 약 36칸 줄로 고쳤다(2절 "표와 코드 블록 넣기") (#155).
- (2026-11-23) 붙여넣기가 조용히 부분 실패했다: seg1(인용구+표+소제목 3절)이 절반만 들어가 표와 뒷부분이 없는 채로 대조를 통과한 것처럼 보였다. 대조는 문단 존재 유무만 보지 말고 **누락 탐지 프루브를 돌린다** — 원고의 각 소제목·표 첫 셀·고유 수치를 probe 로 `innerText.includes()` 해 `found:false` 가 하나라도 나오면 붙여넣기를 다시 한다. 이번 복구는 para 에 커서를 두고 `End` 뒤 누락 HTML 을 클립보드로 다시 붙여 채웠다 (#87 세션).
- (2026-11-23) 강조 스크립트가 문단 좌표 클릭이 안 먹었다. 원인은 **사진 라이브러리 사이드바(`aside.se-sidebar`)가 문단 위를 덮고 있는 것**이었다 — `elementFromPoint(x,y)` 가 "사진 라이브러리대표삭제" 를 돌려주면 클릭은 패널로 간다. 좌표 클릭이 먹지 않으면 elementFromPoint 로 덮개를 찾고 `button.se-sidebar-close-button`("팝업 닫기")으로 닫은 뒤 다시 돌린다 (#87 세션).
- (2026-11-23) iframe 안 요소 좌표는 page 좌표로 보정해 마우스로 누른다: `iframe#mainFrame` 의 `getBoundingClientRect()` 를 frameOrigin 으로 더하고, 프레임 안 버튼/색상표도 같은 방식으로 좌표를 구해 `page.mouse` 로 누른다. frameLocator.click 이 시간 초과로 끝나도 이 방식은 통한다 (#87 세션).
- (2026-11-23) 색 선택은 팔레트에서 **사용 색 Wells(첫 줄)의 #ff0010** 를 누른다. 열린 팔레트는 `button[data-color="#ff0010"]` 로 찾고, 폭 15px 인 것만 유효하다. 0 크기 숨은 항목을 누르면 조용히 무시된다 (#87 세션).
- (2026-12-01) "어제 마감 올려" 요청에 옛 게시처 www.doksam.com(지금은 dok3search, SPA 라 아무 주소나 200)을 확인하고 글이 없다고 판단해 원고·차트를 처음부터 다시 만들었다. 사용자: "이미 작성해놨는데 또 다시 만드는 이유가 뭐야". 원본은 blog-doksam 레포와 `out/<날짜>-*/draft.json` 에서 찾는다. 또 사진은 구간 글 **앞**에 넣는다 — 뒤에 넣으면 환율·기름값 카드가 출처 뒤로 가고 소제목이 다음 문단과 붙는다.
