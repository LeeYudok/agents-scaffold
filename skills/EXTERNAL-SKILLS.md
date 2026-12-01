# 외부 스킬 레포 목록

이 리포에 들어 있지 않은 외부 스킬의 후보 목록이다. **미리 설치하지 않는다.** 필요한 작업이 생기면 그때 아래 절차로 설치하고, 끝나면 걷는다.

## 절차

1. 아래 표에서 레포를 고른다. 없으면 `find-skills` 로 찾아 후보·설치 수·출처를 먼저 보여 준다.
2. `SKILL.md` 와 `scripts/`·`hooks/` 를 읽고 요약해 사용자 승인을 받는다.
3. 작업할 프로젝트에서 `npx skills add <레포> -y` 로 설치한다. 결과물은 `.agents/skills/` 에 들어가고 Claude Code 용 `.claude/skills/` 심링크가 생긴다.
4. 결과물(`.agents/skills/`·`.claude/skills/`·`skills-lock.json`)은 **커밋하지 않는다.** `.git/info/exclude` 에 넣는다.
5. 끝나면 `npx skills remove --all -y` 로 지운다.

외부 스킬은 이 리포에 복사·포팅하지 않는다. 필요하면 아래 레포의 SKILL.md 를 읽어 그 세션에서 따른다.

## 목록

| 레포 | 라이선스 | 내용 | 메모 |
|---|---|---|---|
| [`obra/superpowers`](https://github.com/obra/superpowers) | MIT | 브레인스토밍 → 계획 → 실행, TDD, 체계적 디버깅, 서브에이전트 위임, 코드리뷰, 완료 전 검증, 브랜치 마무리, worktree (스킬 15개) | 플러그인판은 SessionStart 훅으로 `using-superpowers` 를 매 세션 주입하므로 스킬만 설치한다. `using-git-worktrees`·`finishing-a-development-branch` 는 레포 규칙(worktree 는 병렬 충돌 때만, merge commit)이 우선한다 |
| [`pbakaus/impeccable`](https://github.com/pbakaus/impeccable) | Apache-2.0 | 프론트엔드 UI 디자인·리디자인·critique·audit·polish, AI 생성 UI 티 잡기 | **예외: 맥 전역 설치 중**(`~/.agents/skills/impeccable`, 2026-11-30 4.12.0). 갱신은 `npx skills update impeccable -g -y`. 실행 파일(engine)을 GitHub Releases 에서 따로 받는다 |
| [`tt-a1i/archify`](https://github.com/tt-a1i/archify) | Apache-2.0 | 구성도·흐름도·시퀀스·ERD 를 HTML 로 그리고 한 페이지 설명서로 만든다 | **예외: 맥 전역 설치 중**(`~/.agents/skills/archify`). 쓰기 전 `~/.claude/ref-archify.md` 를 읽는다 |
| [`emilkowalski/skills`](https://github.com/emilkowalski/skills) | MIT | `break-ui` — 긴 이름·빈 값·큰 수 같은 최악 데이터로 UI 를 깨 보고 고칠 점을 보고한다 | **예외: 맥 전역 설치 중**(`~/.agents/skills/break-ui`) |
| [`vercel-labs/skills`](https://github.com/vercel-labs/skills) | MIT | `find-skills` — 스킬 검색·설치 CLI(`npx skills`) | **예외: 맥 전역 설치 중**. 위 절차 1번에서 쓴다 |
| [`Q00/ouroboros`](https://github.com/Q00/ouroboros) | MIT | 인터뷰로 요구사항을 다지는 에이전트 워크플로 | Claude Code 플러그인으로 설치돼 있다. 가벼운 대안은 `dok3-grill-me` |
| [`morluto/rea`](https://github.com/morluto/rea) | MIT | `reverse-engineer-anything` — 바이너리·앱·웹 번들 리버스 엔지니어링(REA MCP) | **예외: 맥 전역 설치 중**. REA MCP 서버가 필요하다 |
| [`affaan-m/ECC`](https://github.com/affaan-m/ECC) | MIT | 스킬 314·에이전트 71·커맨드 98 | 설치하지 않는다. 내부 미러 클론의 `skills/<이름>/SKILL.md` 를 읽어 그 세션에서만 따른다. 예: 코드를 짜기 전에 기존 솔루션부터 찾을 때는 `skills/search-first/SKILL.md`(옛 이 리포의 search-first 를 지우고 이걸로 대신한다) |
