---
name: dok3-git-ship
description: 'git·jj(Jujutsu, colocated) 레포에 작업을 커밋·푸시·MR/PR·머지·정리하는 절차 — 이슈 등록, batch/<agent>-<날짜>-<8자리 hex> 브랜치·북마크, jj split/rebase/workspace/op undo, "[<model>] <type>: <desc> (#N)" 커밋, Closes MR, merge commit(squash 금지), CI 추적, 머지 후 git worktree·jj workspace 정리와 main 유지, commit-msg hook, 공개 GitHub 유출 검사(public-leak-guard). "커밋", "커밋 쪼개", "푸시", "MR", "PR", "머지", "올려", "이슈 등록", "ship", "워크트리 정리", "메인으로 유지", "jj로 올려/머지/정리" 등 git·jj·GitLab·GitHub 에 변경을 남기거나 정리할 때마다 사용. 여러 서버·호스트 간 저장소 동기화는 dok3-git-sync 가 맡는다.'
metadata:
  internal: true
---

# dok3-git-ship — 에이전트 작업을 GitLab 에 올리기

규칙 원본은 `~/.claude/ref-git-agents.md` (세 에이전트 공통, agents-mem 의 공통본을 각 호스트에 동기화). 이 스킬은 그 규칙을 따르는 **절차와 도구**다. 규칙과 이 문서가 다르면 원본이 우선한다. 원본 파일이 없는 환경(새 머신, 외부 설치)에서는 이 문서의 절차가 곧 규칙이다.

스크립트 위치: 이 스킬 폴더의 `scripts/` (Claude `~/.claude/skills/dok3-git-ship`, Codex `~/.agents/skills/dok3-git-ship`, Antigravity `~/.gemini/config/skills/dok3-git-ship` — 모두 doksam-skills `install.sh` 가 건 같은 원본의 심링크).

## 0. 내 값 정하기

| | Claude Code | Codex | Antigravity |
|---|---|---|---|
| `AGENT` | `claude` | `codex` | `agy` |
| 커밋 `-c` | `user.name=claude-ai user.email=claude-ai@<도메인>` | `codex-ai` / `codex-ai@<도메인>` | `agy-ai` / `agy-ai@<도메인>` |
| 모델 태그 | 지금 도는 모델 이름, 예 `[Claude Opus 5.5]` | 예 `[GPT-6 Sol]` | 예 `[Gemini 3.8 Flash]` |

모델 태그는 추측하지 말고 자기 시스템 정보에 적힌 실제 모델명을 쓴다.

```bash
SK=~/.claude/skills/dok3-git-ship/scripts      # 에이전트별 경로로
GL="$SK/glab-as.sh claude"                  # 토큰을 출력하지 않고 자기 계정으로 glab 실행
REPO=<gitlab-host>/<ns>/<repo>          # -R 에는 호스트까지 붙인다. 명령은 그 레포 폴더 안에서
$GL api user | grep '"username"'            # claude-ai 인지 확인
```

`glab-as.sh` 는 Python 3.11 미만(tomllib 없음)에서도 요청한 계정 섹션의 토큰만 읽는다. 호출한 셸의 PATH 에 따라 시스템 Python 3.9 가 잡혀도 동작한다.

## 1. 시작 전 점검

```bash
git status -sb; git branch --show-current
$GL api "projects/<ns>%2F<repo>/merge_requests?state=opened&author_username=claude-ai"   # 내 열린 MR 있으면 그것부터 머지
$GL api "projects/<ns>%2F<repo>" | python3 -c 'import json,sys;p=json.load(sys.stdin);print(p["squash_option"],p["merge_method"])'
$SK/install-hook.sh --check || $SK/install-hook.sh   # 없으면 설치 → scripts/commit-msg.sh 를 첫 커밋에 포함
```

- `squash_option` 이 `always` 면 squash 금지 규칙과 충돌하니 사용자에게 알린다. `merge_method` 가 `ff` 면 merge commit 이 안 생기니 역시 알린다.
- 레포 AGENTS.md 에 "squash 머지" 같은 옛 문구가 있으면 원본 규칙이 우선이고, 이번 배치에서 같이 고친다.
- hook 은 본문의 `Co-Authored-By: Claude` 와 `Generated with Claude Code` 줄을 사람 커밋이어도 거부한다. `Merge` 로 시작하는 제목은 형식 검사에서 뺀다.
- jj 레포(`.jj/`)는 `jj commit` 이 git hook 을 안 돌린다. 커밋 제목을 직접 맞추고 push 전 `git log` 로 확인한다.

## 1-1. 공개 GitHub 유출 검사 (무조건)

공개(PUBLIC) GitHub 저장소로 나가는 내용에는 회사·사내 프로젝트명, 사내 저장소 경로, 내부망 IP, 개인 로컬 경로, 개인 이메일을 쓰지 않는다. 이슈·PR 본문, 코멘트, 커밋 메시지, 코드·문서 모두 해당한다. 예외는 없다.

- 금지어 패턴은 저장소 밖 `~/.config/dok3/public-leak-patterns.txt` 에 정규식으로 한 줄씩 둔다(권한 600). 이 저장소나 다른 공개 저장소에 패턴을 넣지 않는다.
- `scripts/public-leak-guard.py` 가 검사한다. 대상이 PUBLIC 일 때만 보고, 추가된 줄과 커밋 메시지만 본다. 유출을 지우는 커밋은 통과한다. 공개 여부를 알 수 없으면 공개로 본다.
- Claude Code: `~/.claude/settings.json` 의 PreToolUse(`Bash|mcp__gitlab__.*`)에 훅으로 건다. `gh pr/issue` 작성, `gh api` 쓰기, `git commit`(staged diff), `git push`(올라갈 커밋)를 deny 한다.

```json
{"matcher": "Bash|mcp__gitlab__.*",
 "hooks": [{"type": "command", "command": "python3 ~/.claude/skills/dok3-git-ship/scripts/public-leak-guard.py", "timeout": 30}]}
```

- Codex·Antigravity·사람: git pre-push hook 으로 막는다. GitHub 저장소에서 작업을 시작할 때 설치를 확인한다.

```bash
$SK/install-leak-guard.sh --check || $SK/install-leak-guard.sh      # 현재 저장소
$SK/install-leak-guard.sh --all ~/workspace/github.com              # GitHub 클론 전부
```

- 훅이 없는 경로(웹 UI, 다른 도구)로 공개 저장소에 쓸 때는 본문을 `python3 $SK/public-leak-guard.py` 와 같은 패턴으로 직접 검사한다.
- 막히면 표현을 일반화한다(예: "외부 코드 영향도 분석기", "기존 전용 검색 엔진", 환경변수). `--no-verify` 로 우회하지 않는다.
- 이미 올라갔다면 본문 수정 → 수정 이력(edited) 리비전 삭제 → 필요하면 히스토리 재작성 순서로 지운다. 히스토리 재작성·force push 는 사용자 확인 후에만 한다.

## 2. 이슈

작업 단위마다 이슈. 본문은 파일로 쓰고 "누가 판정하나"를 넣는다.

```bash
$GL issue create -R $REPO --title "..." --description "$(cat body.md)" --yes
```

## 3. 배치 브랜치 · 커밋 · push

```bash
git switch main && git pull -q
git switch -c "batch/claude-$(date +%Y%m%d)-$(openssl rand -hex 4)"   # 배치마다 새 8자리 hex
BR=$(git branch --show-current)                    # 셸 상태가 안 이어지면 쓸 때마다 이렇게 다시 읽는다
git add <명시 파일만>                               # -A 금지, .env 금지
if git diff --cached | grep -iE 'glpat-|ghp_|password[[:space:]]*[:=]|secret[[:space:]]*[:=]|token[[:space:]]*[:=]'; then
  echo "시크릿 의심 — 커밋하지 않고 멈춘다(값을 확인하고 스테이징에서 뺀다)"
else
  git -c user.name=claude-ai -c user.email=claude-ai@<도메인> commit -m "[Claude Opus 5.5] docs: ... (#N)" \
    && git push -u origin HEAD                     # 수시로 push, MR 은 아직
fi
```

- 브랜치는 `batch/<agent>-<YYYYMMDD>-<8자리 hex>` 다. hex 는 배치를 시작할 때 `openssl rand -hex 4` 로 한 번 만들고 MR·정리까지 같은 이름을 쓴다.
  날짜 뒤 `-2`·`-3` 순번은 쓰지 않는다. 같은 에이전트의 세션 둘이 같은 순번을 골라 겹친다(아래 Learned warnings).
- 머지하며 지운 브랜치 이름을 다시 push 하지 않는다. 다음 배치는 새 hex 로 시작한다.
- 이슈별로 커밋을 나눈다(merge commit 으로 합쳐도 이슈 단위 `git revert` 가 되게).
- hook 이 막으면 메시지를 고친다. `--no-verify` 로 우회하지 않는다(오타 수준만 `YD_TRIVIAL=1`).

## 3-1. jj(Jujutsu) colocated 활용

`.jj/` 가 있거나 `jj` 가 설치된 환경에서는 git 단독보다 **colocated 모드(`jj git init --colocate`)** 를 함께 쓰면 안전하고 빠르다. 특히 ① 여러 에이전트가 같은 저장소를 병렬로 건드릴 때 ② 작업 도중 변경을 이슈별 커밋으로 사후 분리할 때(`jj split`) ③ 스택형 커밋·충돌 정리가 잦을 때 유리하다.

```bash
# 1) 작업 중 변경을 이슈·주제별 커밋으로 사후 분리 (git add -p / stash 불필요)
jj --no-pager split -m "[Claude Opus 5.5] feat: ... (#N)" <명시 파일들>

# 2) 멀티 에이전트 병렬 작업 시 디렉터리 분리 (같은 @ 워킹카피 섞임 방지, 통합 op log 공유)
jj workspace add ../<repo>-<agent>

# 3) 배치 북마크 생성·푸시 (이후 MR·merge commit·CI 추적은 §4~§5 와 동일)
BR="batch/claude-$(date +%Y%m%d)-$(openssl rand -hex 4)"
jj --no-pager rebase -r <rev> -d main
jj --no-pager bookmark create "$BR" -r <rev>
jj --no-pager git push --bookmark "$BR"

# 4) 잘못 쪼개거나 리베이스·북마크 이동을 망쳤을 때 작업 단위 전체 롤백
jj --no-pager op log -n 10
jj --no-pager op undo
```

- 충돌은 커밋 객체 안에 그대로 저장되므로(`first-class conflict`), 여러 브랜치를 합쳐 보고 충돌 커밋만 따로 정리할 수 있다.
- **필수 주의 3가지**:
  1. **git hook 미실행**: `jj commit`·`jj split`·`jj git push` 는 `.git/hooks/commit-msg` 와 `pre-push`(`public-leak-guard`·프라이버시 훅 포함)를 자동 실행하지 않는다. 커밋 제목 규칙(`[모델] type: desc (#N)`)을 직접 맞추고, 공개 저장소 유출 검사·시크릿 검사와 `git log` 확인을 푸시 전에 반드시 수행한다.
  2. **작성자 설정 확인**: `jj` 에 `user.name`/`user.email` 이 비어 있으면 `(no email set)` 으로 커밋된다. `jj config set --user` 또는 `--config user.name=<agent>-ai --config user.email=<agent>-ai@<도메인>` 으로 맞춘다.
  3. **Detached `HEAD`**: colocated 모드에서 `git status` 는 `HEAD (no branch)` 로 보이므로 `$(git branch --show-current)` 대신 북마크 이름(`BR=...`)을 변수로 넘긴다.

## 4. MR · 머지

```bash
$GL mr create -R $REPO --source-branch "$(git branch --show-current)" --target-branch main \
  --title "[Claude Opus 5.5] <요약>" --description "$(cat mr.md)" --remove-source-branch --yes
# mr.md 에 반드시: Closes #a #b ...   (Refs 만 쓰지 않는다)
$GL mr merge <iid> -R $REPO --remove-source-branch --yes        # --squash 붙이지 않는다
```

- push 직후 `mr merge` 가 `405 Method Not Allowed` 면 GitLab 이 아직 mergeability 를 계산 중이다(`detailed_merge_status: checking`). `mergeable` 이 될 때까지 몇 초 기다렸다가 다시 머지한다.
- 이슈를 닫으면 안 되는 부분 작업이면, 그 부분만 다루는 이슈를 새로 만들어 `Closes` 한다.
- 다른 에이전트가 먼저 머지해 충돌나면 `git merge origin/main` 으로 풀고 push (rebase·force push 금지).
- glab 은 **그 레포 폴더 안에서** 실행하고 출력을 `| tail` 로 자르지 않는다. `mr create` 는 현재 폴더의 remote 를 source 로 잡아서, 다른 폴더에서 돌리면 `422 Source project is not a fork` 가 나는데 `tail` 이 그걸 가린다. 실패하면 `--recover` 로 재시도.

## 5. 머지 후 (워크트리·브랜치 정리, main 유지)

```bash
$GL api "projects/<ns>%2F<repo>/merge_requests/<iid>" | python3 -c 'import json,sys;m=json.load(sys.stdin);print(m["state"],m["merge_commit_sha"],m["squash"])'
python3 $SK/ci_wait.py --agent claude <ns>/<repo> <merge_commit_sha>   # run_in_background 로. 배포 잡까지 끝나야 완료
$GL api "projects/<ns>%2F<repo>/issues/<N>" | grep '"state"'   # opened 면 note + close
```

### git worktree 정리 · main 유지

```bash
BR=$(git branch --show-current)
git worktree list                                   # 연결된 워크트리 확인
# 머지된 보조 워크트리($WT)가 있으면 메인 워크트리로 이동한 뒤 제거
MAIN_WT=$(git worktree list --porcelain | awk '/^worktree /{print $2; exit}')
cd "$MAIN_WT"
# 깨끗한지 먼저 확인 (--force 는 미커밋 변경 유실 위험이 있어 확인 없이 쓰지 않는다)
[ -z "$(git -C "$WT" status --short)" ] && git worktree remove "$WT"
git worktree prune                                  # 이미 지워진 워크트리 메타데이터 정리
git switch main && git pull -q --ff-only && git fetch --prune
[ -n "$BR" ] && [ "$BR" != "main" ] && git branch -d "$BR"
git status -sb && git worktree list && git log -1 --format='%h %an %s'   # 작성자·태그 확인
```

- GitHub PR 은 `gh pr merge <num> --merge --delete-branch` 로 머지하면 원격·로컬 브랜치 삭제와 `main` 전환까지 한 번에 처리된다. 단, 보조 worktree 가 해당 브랜치를 물고 있으면 브랜치 삭제가 실패하므로 위처럼 `git worktree remove` 를 먼저 한다.

### jj (colocated) workspace 정리 · main 유지

```bash
jj --no-pager workspace list                        # 보조 워크스페이스 확인
# 머지된 보조 워크스페이스(<name>, 경로 <WT>) 정리: 미커밋 변경이 없는지 먼저 확인
jj --no-pager workspace forget <name>
rm -rf "<WT>"                                       # forget 은 등록만 해제하므로 폴더는 직접 제거
jj --no-pager git fetch
jj --no-pager bookmark delete "$BR"                 # 원격·로컬에 남아 있을 때만 (main 은 절대 삭제 금지)
jj --no-pager new main                              # 작업 사본을 main 위에 새 빈 변경으로 유지
jj --no-pager status && jj --no-pager workspace list
```

- colocated 모드에서 `git worktree` 를 섞어 썼다면 `git worktree list`·`git worktree prune` 도 함께 확인한다.
- `ci_wait.py` 종료 코드는 0 성공(또는 파이프라인 없음), 1 실패·취소, 2 시간 초과, 3 도구 오류(glab 실패·토큰 없음)다. 3 을 CI 실패로 읽지 말고 토큰·네트워크부터 확인한다.

`m["squash"]` 가 true 면 규칙 위반이다. 사용자에게 보고한다(되돌리려면 force push 가 필요하므로 임의로 고치지 않는다).

## 메모리 미러처럼 코드 없는 운영 갱신

main 직접 커밋이 허용되는 예외지만 제목 규칙은 지킨다: `[Claude Opus 5.5] chore: sync memory mirror (#N)`.

## Learned warnings

- (2026-12-05) 공개 GitHub 저장소의 이슈·PR 본문과 커밋에 사내 프로젝트명·내부망 IP·로컬 경로가 그대로 올라갔다. 본문 수정, 히스토리 재작성, force push 까지 해야 했다. 공개 저장소로 나가는 쓰기는 public-leak-guard 를 거친다 (#312).

- (2026-10-05) 같은 에이전트(claude)의 세션 두 개가 같은 날 각자 `batch/claude-20261005-8` 을 골랐다. 한쪽이 llmgw#57 을 머지하며 브랜치를 지웠다. 직후 다른 쪽이 같은 이름으로 같은 기능을 push 했다. 작업이 중복되고 MR(!46)이 충돌로 남았다. 날짜 뒤 순번 대신 배치마다 `openssl rand -hex 4` 8자리를 붙인다 (#205).
