# 외부 스킬 레포 목록

이 리포에 들어 있지 않은 외부 스킬의 후보 목록이다. **미리 설치하지 않는다.** 필요한 작업이 생기면 그때 아래 절차로 설치하고, 끝나면 걷는다.

## 절차

1. 아래 표에서 레포를 고른다. 없으면 `find-skills` 로 찾아 후보·설치 수·출처를 먼저 보여 준다.
2. `SKILL.md` 와 `scripts/`·`hooks/` 를 읽고 요약해 사용자 승인을 받는다.
3. 작업할 프로젝트에서 `npx skills add <레포> -y` 로 설치한다. 결과물은 `.agents/skills/` 에 들어가고 Claude Code 용 `.claude/skills/` 심링크가 생긴다.
4. 결과물(`.agents/skills/`·`.claude/skills/`·`skills-lock.json`)은 **커밋하지 않는다.** `.git/info/exclude` 에 넣는다.
5. 끝나면 `npx skills remove --all -y` 로 지운다.

자주 쓰게 된 스킬은 외부 설치 대신 이 리포로 포팅하고 `THIRD-PARTY-NOTICES.md` 에 출처를 적는다(`search-first` 선례).

## 목록

| 레포 | 라이선스 | 내용 | 메모 |
|---|---|---|---|
| [`obra/superpowers`](https://github.com/obra/superpowers) | MIT | 브레인스토밍 → 계획 → 실행, TDD, 체계적 디버깅, 서브에이전트 위임, 코드리뷰, 완료 전 검증, 브랜치 마무리, worktree (스킬 15개) | 플러그인판은 SessionStart 훅으로 `using-superpowers` 를 매 세션 주입하므로 스킬만 설치한다. `using-git-worktrees`·`finishing-a-development-branch` 는 레포 규칙(worktree 는 병렬 충돌 때만, merge commit)이 우선한다 |
| [`obra/superpowers-lab`](https://github.com/obra/superpowers-lab) | 미확인 | superpowers 실험 스킬 | 미검토 |
| [`skainguyen1412/antigravity-superpowers`](https://github.com/skainguyen1412/antigravity-superpowers) | 미확인 | superpowers 의 Antigravity 이식판 | 미검토 |
| [`pbakaus/impeccable`](https://github.com/pbakaus/impeccable) | Apache-2.0 | 프론트엔드 UI 디자인·리디자인·critique·audit·polish, AI 생성 UI 티 잡기 | **예외: 맥 전역 설치 중**(`~/.agents/skills/impeccable`, 2026-11-30 4.12.0). 갱신은 `npx skills update impeccable -g -y`. 실행 파일(engine)을 GitHub Releases 에서 따로 받는다 |
| [`affaan-m/ECC`](https://github.com/affaan-m/ECC) | MIT | 스킬 314·에이전트 71·커맨드 98 | 설치하지 않는다. 내부 미러 클론의 `skills/<이름>/SKILL.md` 를 읽어 그 세션에서만 따른다 |
