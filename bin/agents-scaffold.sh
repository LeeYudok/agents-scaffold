#!/usr/bin/env bash
# agents-scaffold — .claude/ 부트스트랩.
# P2 300줄 규칙 예외(#37): curl|bash 원커맨드 설치가 단일 파일을 요구해 분리하지 않는다.
set -euo pipefail

print_help() {
  cat <<'EOF'
Usage:
  bin/agents-scaffold.sh [<target-dir>] [--forge github|gitlab] [--stack nextjs,springboot] [--lang en|ko] [--name <project>] [--yes]
  bin/agents-scaffold.sh --update [<target-dir>] [--dry-run]
  bin/agents-scaffold.sh --uninstall [<target-dir>] [--yes]
  bin/agents-scaffold.sh --list-stacks | --version
  bin/agents-scaffold.sh --list-extensions [--purpose <purpose>] [--harness <harness>] [--lang en|ko]
  curl -fsSL https://raw.githubusercontent.com/leeyudok/agents-scaffold/main/bin/agents-scaffold.sh | bash -s -- [--stack nextjs] [--name <project>] [--yes]

  <target-dir>   Default "." (current directory). In-place (=repo itself) for the GitLab template path.
  --forge        Issue/PR forge. github (default) or gitlab. Interactive prompt if unset (default github).
  --stack        Comma-separated stack presets. Interactive prompt if unset.
  --lang         Output language overlay. ko (default) or en. Interactive prompt if unset.
                 en overlays presets/lang/en/ (base + forge + selected stacks) on top of the
                 English base, after base copy + forge merge + stack merge.
  --name         {{PROJECT_NAME}} substitution value. Default = target directory name.
  --with-personal-skills
                 Also install the opt-in skills/agents tied to the maintainer's environment
                 (presets/skills/personal: GitLab agents-mem, host sync, ui.doksam.com, FinGuard, ...).
                 Korean only. --update refreshes them when the target already has any of them.
  --harness      Target agent harness: claude (default), codex, agy, pi, opencode, hermes, or all.
                 Skills live once in .agents/skills
                 and Claude Code reads them via the symlink
                 .claude/skills -> ../.agents/skills, whatever the harness (a copy
                 checked by the pre-commit gate where symlinks are unavailable, or
                 with AGENTS_SCAFFOLD_NO_SYMLINK=1).
                 Single-harness installs other than claude drop Claude Code commands and workflows and
                 keep shared rules/hooks/memory, generated Claude Markdown and .claude/settings.json.
                 Adapters are generated from .agents/src/:
                   codex/all: .codex/agents/*.toml from .agents/src/agents,
                              .codex/hooks.json from .agents/src/hooks.json
                   agy/all:   .agents/agents/*.md from .agents/src/agents,
                              .agents/rules/*.md (trigger: glob) from .agents/src/rules,
                              .agents/hooks.json from .agents/src/hooks.json
                   opencode/all: .opencode/agents/*.md from .agents/src/agents
                 Hermes reads the project instructions and shared skills after project trust.
                 .agents/src/hooks.json is the runtime-neutral hook source; --update
                 regenerates the hooks key of .claude/settings.json from it and
                 migrates older installs whose hooks lived in .claude/settings.json.
                 Hook adapters need bun and run .claude/hooks/hook-adapter.ts.
                 all = claude layers + every adapter.
                 Every harness gets the pre-commit gate as a real .git/hooks/pre-commit.
  --with-yd-skills / --no-yd-skills
                 The general dok3-* expert skills (and their agents) are written in Korean.
                 They are installed with --lang ko and left out with --lang en; these flags
                 override that default.
  --with-pae / --with-dok3orchestrator / --with-ecc
                 Show installation or on-demand guidance for the selected add-on.
  --with-impeccable / --with-superpowers / --with-ouroboros
                 Register the project plugin in Claude Code. Ouroboros also registers project MCP
                 in Pi and OpenCode. Other combinations show the upstream setup.
  --yes          Skip interactive prompts (non-interactive mode).
  --force        With --update, replace differing files after saving unique .bak-* backups.
  --dry-run      Change nothing. Print the files an install (or --update) would add or overwrite.
  --update       Refresh an already-bootstrapped project. The choices made at install time
                 (forge, stacks, lang, harness, skill sets) are read from .claude/.scaffold.json
                 (inferred from the project when that file is missing) and replayed, so presets
                 and the language overlay are compared too. Identical files are skipped, missing
                 files are added, and a changed file is preserved with the new version saved as
                 <file>.new. Options given on the command line override the recorded choices.
  --uninstall    Remove what the scaffold installed. Files you changed are kept and listed;
                 project memory is never removed. Asks for confirmation unless --yes.
  --list-stacks  Print the available stack presets, one per line.
  --list-extensions
                 Show recommended extensions, upstream sources and documented paths.
                 Omit --harness (or use all) to show all targets. Default language: ko.
  --purpose      Filter --list-extensions: ui, workflow, requirements, migration, coordination.
  --version      Print the scaffold version.

Re-running a normal install over an existing project keeps your files where it can: an AGENTS.md
that differs from the generated one is saved as AGENTS.md.bak-<timestamp> first.

Remote install (no clone): if the local BASH_SOURCE-relative path is not a valid template
root (e.g. running via curl pipe), a $AGENTS_SCAFFOLD_REPO tarball is downloaded to a temp
directory and used as the template source.
  AGENTS_SCAFFOLD_REPO  Defaults to the official GitHub repo URL (override via env).
  AGENTS_SCAFFOLD_REF   Branch or tag (e.g. v1.0.0). Default "main".
  AGENTS_SCAFFOLD_SHA256  Optional. Expected SHA-256 of the downloaded tarball; the install
                        aborts when it does not match.

Offline / air-gapped: build a bundle with scripts/make-offline-bundle.sh on a connected machine,
extract it inside the closed network and run bin/agents-scaffold.sh from the extracted tree —
no download happens. Windows needs Git for Windows (Git Bash); from cmd/PowerShell use
bin\agents-scaffold.cmd. See docs/OFFLINE_INSTALL.en.md.

Flow: copy base (.claude/ + AGENTS.md) -> merge forge preset -> merge selected stack presets
      -> merge lang/en overlay (if --lang en) -> substitute {{PLACEHOLDER}} -> chmod +x
      -> in-place: self-clean bin/·presets/·scripts/·docs/superpowers/·docs/harness-matrix.json.
EOF
}

# 이슈 #10/#21: 원격 설치 기본 소스 레포
AGENTS_SCAFFOLD_REPO_OWNER_DEFAULT="leeyudok"
AGENTS_SCAFFOLD_REPO="${AGENTS_SCAFFOLD_REPO:-https://github.com/${AGENTS_SCAFFOLD_REPO_OWNER_DEFAULT}/agents-scaffold}"
AGENTS_SCAFFOLD_REF="${AGENTS_SCAFFOLD_REF:-main}"

SCAFFOLD_VERSION="1.0.0"   # 릴리스 태그 v<이 값> 과 같아야 한다(#106, release 워크플로가 검사)

TARGET="."
STACKS=""
STACKS_SET=0
FORGE=""
LANG_OPT=""
NAME=""
ASSUME_YES=0
UPDATE=0
UNINSTALL=0
DRY_RUN=0
FORCE=0
LIST_STACKS=0
LIST_EXTENSIONS=0
EXTENSION_PURPOSE=""
HARNESS="claude"
HARNESS_SET=0
WITH_PERSONAL=0
ADDONS=()
WITH_YD=""                 # ""=언어 기본값(ko 1, en 0), 1/0=명시(#105)
STAGE_MODE="${AGENTS_SCAFFOLD_STAGE:-0}"   # 1=--update·--dry-run·--uninstall 이 비교용으로 부르는 내부 설치
PERSONAL_PRESET="presets/skills/personal"   # #78: 옵트인 스킬·에이전트 묶음

# 값이 필요한 옵션에 값이 없으면 set -u 의 "unbound variable" 대신 무엇이 빠졌는지 말한다(#106)
need_value() {
  if [ "$2" -lt 2 ]; then
    echo "Error: $1 needs a value. See --help." >&2
    exit 1
  fi
}

NAME_SET=0
CREATED_TARGET=0
while [ $# -gt 0 ]; do
  case "$1" in
    --stack) need_value "$1" $#; STACKS="$2"; STACKS_SET=1; shift 2 ;;
    --forge) need_value "$1" $#; FORGE="$2"; shift 2 ;;
    --lang)  need_value "$1" $#; LANG_OPT="$2"; shift 2 ;;
    --name)  need_value "$1" $#; NAME="$2"; NAME_SET=1; shift 2 ;;
    --harness) need_value "$1" $#; HARNESS="$2"; HARNESS_SET=1; shift 2 ;;
    --yes)   ASSUME_YES=1; shift ;;
    --update) UPDATE=1; shift ;;
    --uninstall) UNINSTALL=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --force) FORCE=1; shift ;;
    --list-stacks) LIST_STACKS=1; shift ;;
    --list-extensions) LIST_EXTENSIONS=1; shift ;;
    --purpose) need_value "$1" $#; EXTENSION_PURPOSE="$2"; shift 2 ;;
    --with-personal-skills) WITH_PERSONAL=1; shift ;;
    --with-yd-skills) WITH_YD=1; shift ;;
    --no-yd-skills) WITH_YD=0; shift ;;
    --with-pae|--with-dok3orchestrator|--with-impeccable|--with-ecc|--with-superpowers|--with-ouroboros)
      ADDONS+=("${1#--with-}"); shift ;;
    --version) echo "agents-scaffold $SCAFFOLD_VERSION"; exit 0 ;;
    -h|--help) print_help; exit 0 ;;
    --*) echo "Unknown option: $1 (see --help)" >&2; exit 1 ;;
    *)   TARGET="$1"; shift ;;
  esac
done

if [ "$FORCE" -eq 1 ] && { [ "$UPDATE" -ne 1 ] || [ "$UNINSTALL" -eq 1 ]; }; then
  echo "Error: --force is only supported with --update (existing files are backed up first)." >&2
  exit 1
fi
if [ "${#ADDONS[@]}" -gt 0 ] && { [ "$UNINSTALL" -eq 1 ] || [ "$LIST_STACKS" -eq 1 ]; }; then
  echo "Error: --with-<add-on> is only supported for install or --update." >&2
  exit 1
fi

case "$HARNESS" in
  claude|codex|agy|pi|opencode|hermes|all) ;;
  *) echo "Unknown --harness '$HARNESS' (claude|codex|agy|pi|opencode|hermes|all)" >&2; exit 1 ;;
esac

if [ "$LIST_EXTENSIONS" -eq 1 ]; then
  if [ "$UPDATE" -eq 1 ] || [ "$UNINSTALL" -eq 1 ] || [ "$LIST_STACKS" -eq 1 ] || [ "${#ADDONS[@]}" -gt 0 ]; then
    echo "Error: --list-extensions must be used on its own." >&2
    exit 1
  fi
  [ "$HARNESS_SET" -eq 1 ] || HARNESS="all"
  case "$EXTENSION_PURPOSE" in
    ""|ui|workflow|requirements|migration|coordination) ;;
    *) echo "Unknown --purpose '$EXTENSION_PURPOSE' (ui|workflow|requirements|migration|coordination)" >&2; exit 1 ;;
  esac
  case "$LANG_OPT" in
    ""|ko|en) ;;
    *) echo "Unknown --lang '$LANG_OPT' (ko|en)" >&2; exit 1 ;;
  esac
elif [ -n "$EXTENSION_PURPOSE" ]; then
  echo "Error: --purpose requires --list-extensions." >&2
  exit 1
elif [ ! -d "$TARGET" ]; then
  if [ "$UPDATE" -eq 1 ] || [ "$UNINSTALL" -eq 1 ] || [ "$DRY_RUN" -eq 1 ] || [ "$LIST_STACKS" -eq 1 ]; then
    echo "Error: target directory does not exist: $TARGET" >&2
    exit 1
  fi
  echo "== target directory does not exist — creating $TARGET ==" >&2
  mkdir -p "$TARGET"
  CREATED_TARGET=1
fi
if [ "$LIST_EXTENSIONS" -eq 0 ]; then
  TARGET="$(cd "$TARGET" && pwd)"
  [ -z "$NAME" ] && NAME="$(basename "$TARGET")"
fi

# --- 이슈 #10: SRC 결정. 로컬 clone 이면 BASH_SOURCE 기준, curl 파이프 등으로
#     로컬 템플릿이 없으면 tarball 을 받아 임시 디렉터리를 SRC 로 쓴다.
REMOTE_TMPDIR=""
cleanup_remote_tmpdir() {
  # EXIT trap 의 마지막 명령 상태가 스크립트 exit code 를 오염시키지 않도록 if 문 사용
  # ([ -n ] && ... 형태면 로컬 설치(빈 REMOTE_TMPDIR)에서 항상 exit 1 이 됨)
  if [ -n "$REMOTE_TMPDIR" ]; then
    rm -rf "$REMOTE_TMPDIR"
  fi
}
trap cleanup_remote_tmpdir EXIT

fetch_remote_src() {
  REMOTE_TMPDIR="$(mktemp -d)"
  local tarball="$REMOTE_TMPDIR/agents-scaffold.tar.gz"
  # /archive/<ref>.tar.gz 는 브랜치와 태그를 모두 받는다(refs/heads/ 고정이면 태그가 404 — #106)
  local url="${AGENTS_SCAFFOLD_REPO}/archive/${AGENTS_SCAFFOLD_REF}.tar.gz"
  echo "== Local template not found — remote install: downloading $url ==" >&2
  if ! curl -fsSL "$url" -o "$tarball"; then
    echo "Error: template download failed ($url). Check AGENTS_SCAFFOLD_REPO/AGENTS_SCAFFOLD_REF." >&2
    exit 1
  fi
  if [ -n "${AGENTS_SCAFFOLD_SHA256:-}" ]; then
    local got=""
    if command -v sha256sum >/dev/null 2>&1; then
      got="$(sha256sum "$tarball" | cut -d' ' -f1)"
    elif command -v shasum >/dev/null 2>&1; then
      got="$(shasum -a 256 "$tarball" | cut -d' ' -f1)"
    fi
    if [ "$got" != "$AGENTS_SCAFFOLD_SHA256" ]; then
      echo "Error: checksum mismatch for $url (expected $AGENTS_SCAFFOLD_SHA256, got ${got:-no sha256 tool})." >&2
      exit 1
    fi
    echo "== checksum verified ==" >&2
  fi
  tar -xzf "$tarball" -C "$REMOTE_TMPDIR"
  local extracted
  extracted="$(find "$REMOTE_TMPDIR" -mindepth 1 -maxdepth 1 -type d | head -n1)"
  if [ -z "$extracted" ] || [ ! -d "$extracted/.claude" ]; then
    echo "Error: downloaded template structure is invalid" >&2
    exit 1
  fi
  SRC="$extracted"
}

SRC_LOCAL=""
if SRC_LOCAL="$(cd "$(dirname "${BASH_SOURCE[0]:-.}")/.." 2>/dev/null && pwd)"; then
  :
fi
if [ -n "$SRC_LOCAL" ] && [ -d "$SRC_LOCAL/.claude" ] && [ -d "$SRC_LOCAL/presets" ]; then
  SRC="$SRC_LOCAL"
else
  fetch_remote_src
fi

if [ "$LIST_EXTENSIONS" -eq 1 ]; then
  catalog="$SRC/presets/extensions.tsv"
  if [ ! -r "$catalog" ]; then
    echo "Error: extension catalog not found: $catalog. Use a template that supports --list-extensions." >&2
    exit 1
  fi
  awk -F '\t' -v harness="$HARNESS" -v purpose="$EXTENSION_PURPOSE" -v lang="${LANG_OPT:-ko}" '
    NR == 1 { next }
    harness != "all" && index("," $3 ",", "," harness ",") == 0 { next }
    purpose != "" && index("," $2 ",", "," purpose ",") == 0 { next }
    {
      printf "%s [%s] %s\n", $1, $4, (lang == "en" ? $8 : $7)
      printf "  %s: %s\n", (lang == "en" ? "Targets" : "대상"), $3
      printf "  %s\n", (lang == "en" ? $10 : $9)
      if ($6 != "-") printf "  %s\n", $6
      printf "  %s: %s\n\n", (lang == "en" ? "Scope" : "설치 범위"), $5
      found = 1
    }
    END {
      if (!found) print (lang == "en" ? "No matching extensions." : "조건에 맞는 확장이 없습니다.")
    }
  ' "$catalog"
  exit 0
fi

INPLACE=0
[ "$TARGET" = "$SRC" ] && INPLACE=1

# #81: 스택 목록은 presets/stacks/ 에서 만든다(하드코딩하면 새 프리셋이 안내에서 빠진다)
available_stacks() {
  find "$SRC/presets/stacks" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; 2>/dev/null | sort
}
if [ "$LIST_STACKS" -eq 1 ]; then
  available_stacks
  exit 0
fi

JAVA_VERSION="1.8"

# sed 치환문에 들어갈 값의 메타문자(\ & / 개행) 이스케이프 — 미처리 시 조용히 산출물 오염
sed_escape_replacement() {
  printf '%s' "$1" | sed -e 's/[&/\]/\\&/g' | awk 'NR>1{printf "\\n"} {printf "%s", $0}'
}
NAME_SED="$(sed_escape_replacement "$NAME")"

substitute_placeholders() {
  # 인자로 받은 파일들에 {{PLACEHOLDER}} 치환 적용
  local f
  for f in "$@"; do
    [ -f "$f" ] || continue
    # #78: dok3-* 스킬(doksam-skills 출신)은 자기 템플릿에 {{PROJECT_NAME}} 자리표시자를 쓴다 — 치환하면 스킬이 깨진다
    case "$f" in
      */skills/dok3-review/* | */skills/dok3-status/* | */skills/dok3-grill-me/* | */skills/dok3-security-precheck/*) ;;  # scaffold 그룹은 치환한다
      */skills/dok3-*/*) continue ;;
    esac
    # 바이너리는 건너뜀 — macOS sed 가 illegal byte sequence 로 전체를 죽인다 (#37/#39 일반화)
    LC_ALL=C grep -Iq . "$f" || continue
    # LC_ALL=C: 한국어 베이스(UTF-8 멀티바이트)를 C 로케일 sed 에서도 바이트 단위로 안전 처리
    LC_ALL=C sed -i.bak -e "s/{{PROJECT_NAME}}/$NAME_SED/g" -e "s/{{JAVA_VERSION}}/$JAVA_VERSION/g" "$f"
    rm -f "$f.bak"
  done
}

# #80: .claude/ 가운데 이 레포 전용 파일 — 설치·--update 로 배포하지 않는다.
#   .claude/memory/ 는 이 레포 자체의 메모리다. README.md 와 설치용 인덱스 MEMORY.template.md 만 배포한다.
#   레포 전용 파일을 .claude/ 에 새로 두면 여기에 등록한다.
is_repo_private() {
  case "$1" in
    .claude/memory/README.md | .claude/memory/MEMORY.template.md) return 1 ;;
    .claude/memory/*) return 0 ;;
  esac
  return 1
}

# #81: 스택 프리셋 디렉터리. presets/stacks/<s> 가 없고 옛 레이아웃 presets/<s> 가 있으면(포크가 만든 프리셋)
#   경고하고 그것을 쓴다. forge·lang·skills·stacks·agents-yaml·addons는 프리셋 그룹이다.
stack_dir() {
  local s="$1"
  if [ -d "$SRC/presets/stacks/$s" ]; then
    printf '%s' "$SRC/presets/stacks/$s"
    return 0
  fi
  case "$s" in forge | lang | skills | stacks | agents-yaml | addons) return 0 ;; esac
  if [ -d "$SRC/presets/$s/.claude" ]; then
    echo "Warning: presets/$s uses the pre-#81 layout — move it to presets/stacks/$s" >&2
    printf '%s' "$SRC/presets/$s"
  fi
}

# 배포 경로 — 설치용 인덱스는 타깃의 MEMORY.md 가 되고, 스킬과 예제 템플릿은 .claude/skills/ 로 매핑된다
payload_target_rel() {
  case "$1" in
    .claude/memory/MEMORY.template.md) printf '%s' ".claude/memory/MEMORY.md" ;;
    .claude/agents/README.md | .claude/rules/README.md) printf '%s' "$1" ;;
    .claude/agents/* | .claude/rules/*) printf '%s' ".agents/src/${1#.claude/}" ;;
    skills/*) printf '%s' ".claude/skills/${1#skills/}" ;;
    templates/example-skill/*) printf '%s' ".claude/skills/${1#templates/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# skills.yaml 의 그룹 하나에 속한 스킬 이름(줄 단위). 스킬은 skills/<이름>/ 로 평탄하다 (skills#272).
skill_group() {
  [ -f "$SRC/skills.yaml" ] || return 0
  awk -v g="$1" '
    { sub(/#.*/, ""); sub(/[ \t]+$/, "") }
    /^[^ ].*:$/ { cur = substr($0, 1, length($0) - 1); next }
    cur == g && /^[ ]+- / { sub(/^[ ]+- /, ""); print }
  ' "$SRC/skills.yaml"
}

# skills/<이름>/... 경로의 그룹(scaffold|common|personal). README 등 스킬 폴더 밖이면 빈 값.
skill_group_of() {
  local rest="${1#skills/}" name g
  case "$rest" in */*) name="${rest%%/*}" ;; *) return 0 ;; esac
  for g in scaffold common personal; do
    if skill_group "$g" | grep -qxF "$name"; then printf '%s' "$g"; return 0; fi
  done
}

# 소스 .claude/ + 스킬 README·예제·scaffold·common 그룹 파일 목록(상대경로, NUL 구분).
# git 소스면 tracked 만(#39), 아니면(tarball) 전부.
list_claude_files() {
  local d dirs=(.claude .agents/src skills/README.md templates/example-skill)
  while IFS= read -r d; do [ -n "$d" ] && dirs+=("skills/$d"); done < <(skill_group scaffold; skill_group common)
  if git -C "$SRC" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$SRC" ls-files -z -- "${dirs[@]}"
  else
    local have=()
    for d in "${dirs[@]}"; do
      [ -e "$SRC/$d" ] && have+=("$d")
    done
    [ "${#have[@]}" -gt 0 ] && (cd "$SRC" && find "${have[@]}" -type f ! -path '*/__pycache__/*' ! -name '*.pyc' -print0)
  fi
}

# 배포 대상만 — 레포 전용 파일을 뺀 목록
list_base_payload() {
  local f
  list_claude_files | while IFS= read -r -d '' f; do
    is_repo_private "$f" || printf '%s\0' "$f"
  done
}

# #58: 타겟 .gitattributes 에 훅 LF 고정 규칙을 멱등 추가한다.
#   Windows(core.autocrlf=true)에서 훅이 CRLF 로 체크아웃되면 Git Bash 가 $'\r' 로 죽는다.
ensure_hook_eol_attributes() {
  local ga="$TARGET/.gitattributes" probe eol="" last
  # 레포가 소유한 .gitattributes 만으로 실효값을 판정한다 — 전역 core.attributesFile·시스템·
  # .git/info/attributes 의 LF 는 다른 체크아웃에 따라가지 않는다. 빈 임시 레포에 파일만 복사해
  # check-attr 로 평가하므로 비-레포·worktree(.git 이 파일) 타겟도 같은 경로를 탄다.
  if [ -f "$ga" ] && command -v git >/dev/null 2>&1; then
    probe="$(mktemp -d)"
    if git init -q --template= "$probe" 2>/dev/null; then
      cp "$ga" "$probe/.gitattributes"
      eol="$(GIT_ATTR_NOSYSTEM=1 git -C "$probe" -c core.attributesFile=/dev/null \
        check-attr eol -- .claude/hooks/pre-commit.sh 2>/dev/null | sed 's/.*: eol: //')"
    fi
    rm -rf "$probe"
    if [ "$eol" = "lf" ]; then
      return 0
    fi
  elif [ -f "$ga" ]; then
    # git 없음: 마지막 활성 훅 규칙이 eol=lf 일 때만 건너뛴다(광역 패턴은 판정 불가 — 덧붙이는 쪽이 안전)
    last="$(grep -E '^[[:space:]]*\.claude/hooks/\*\.sh[[:space:]]' "$ga" | tail -n1 || true)"
    if printf '%s' "$last" | grep -qE '(^|[[:space:]])eol=lf([[:space:]]|$)'; then
      return 0
    fi
  fi
  if [ -s "$ga" ] && [ -n "$(tail -c1 "$ga")" ]; then
    printf '\n' >> "$ga"
  fi
  printf '%s\n' \
    '# agents-scaffold: keep hooks LF (CRLF breaks bash on Windows Git Bash)' \
    '.claude/hooks/*.sh text eol=lf' \
    '.claude/hooks/*.py text eol=lf' >> "$ga"
  echo "== .gitattributes: hook LF rule added ==" >&2
}

# --- 이슈 #61: 스킬 SSOT. 원본은 .agents/skills(Codex·agy 네이티브 경로)이고, Claude Code 는
#     .claude/skills -> ../.agents/skills 심볼릭 링크로 같은 원본을 읽는다(claude 2.1.289·2.1.299·2.1.318 실측 —
#     링크 없이 .agents/skills 만 두면 Claude Code 는 스킬을 찾지 못한다).
#     링크를 만들 수 없는 환경(Windows Git Bash 기본값 등)은 사본으로 대체하고, pre-commit 게이트가
#     두 사본의 일치를 검사한다. AGENTS_SCAFFOLD_NO_SYMLINK=1 이면 처음부터 사본을 쓴다.
#     링크 가능 여부는 환경에 따라 달라질 수 있다 — 망 분리 PC(외부망 일부 제한, 내부망 강한 통제)는
#     개발자 모드·core.symlinks 를 켤 수 있는지가 PC·시점마다 다르다(docs/OFFLINE_INSTALL.md 6단계).
#     아래 함수는 반드시 단독 문장으로 호출한다 — `f && x`·`if f` 문맥에서는 함수 안의 set -e 가
#     꺼져, 실패한 mv 뒤에 삭제가 이어질 수 있다. 그래서 결과도 반환값이 아니라 변수로 넘긴다.
SKILLS_LINK_TARGET="../.agents/skills"
CLAUDE_SKILLS_COPY_CREATED=0

# .claude/skills 가 이 스캐폴드가 만든 SSOT 링크인가
is_ssot_link() {
  [ -L "$TARGET/.claude/skills" ] && [ "$(readlink "$TARGET/.claude/skills")" = "$SKILLS_LINK_TARGET" ]
}

# 전제: .agents/skills 는 디렉터리이고 .claude/skills 는 없다. 어기면 아무것도 지우지 않고 중단한다.
link_claude_skills() {
  local cdir="$TARGET/.claude/skills" adir="$TARGET/.agents/skills"
  if [ ! -d "$adir" ]; then
    echo "Error: .agents/skills is not a directory — cannot link .claude/skills to it." >&2
    exit 1
  fi
  if [ -e "$cdir" ] || [ -L "$cdir" ]; then
    echo "Error: .claude/skills still exists — refusing to replace it." >&2
    exit 1
  fi
  mkdir -p "$TARGET/.claude"
  if [ "${AGENTS_SCAFFOLD_NO_SYMLINK:-0}" != "1" ] && ln -s "$SKILLS_LINK_TARGET" "$cdir" 2>/dev/null \
    && [ -L "$cdir" ]; then
    echo "== skills: .agents/skills (source) + .claude/skills -> $SKILLS_LINK_TARGET ==" >&2
    return 0
  fi
  # Git Bash 의 ln -s 는 설정에 따라 실패하거나 링크 대신 사본을 만든다. 위에서 .claude/skills 가
  # 없음을 확인했으니 지금 있는 것은 방금 ln 이 만든 사본뿐이다 — 지우고 원본에서 다시 뜬다.
  if [ -e "$cdir" ]; then
    rm -rf "$cdir"
  fi
  cp -R "$adir" "$cdir"
  CLAUDE_SKILLS_COPY_CREATED=1
  echo "Warning: symlink unavailable — .claude/skills is a copy of .agents/skills." >&2
  echo "  Edit .agents/skills only; the pre-commit gate blocks a commit whose staged copy drifts." >&2
}

# 설치용: 실디렉터리 .claude/skills 를 .agents/skills 로 옮기고 링크한다.
#   $1=1: 이번 실행 전부터 있던 .claude/skills(사용자 소유일 수 있음). .agents/skills 와 같은 경로의
#         내용이 다르면 잃지 않도록 통째로 .claude/skills.pre-ssot-<시각>/ 에 남긴다.
#   $1=0: 방금 복사한 베이스 스킬. .agents/skills 에 같은 경로가 있으면 그쪽(사용자 소유)이 원본이다.
skills_to_ssot() {
  local pre_existing="$1"
  local cdir="$TARGET/.claude/skills" adir="$TARGET/.agents/skills"
  local f rel conflict=0 backup
  if [ -L "$cdir" ]; then
    if ! is_ssot_link; then
      echo "Warning: .claude/skills links to $(readlink "$cdir"), not $SKILLS_LINK_TARGET — left untouched." >&2
    elif [ "${AGENTS_SCAFFOLD_NO_SYMLINK:-0}" = "1" ] && [ -d "$adir" ]; then
      # 링크를 쓸 수 없는 환경으로 옮기려는 재설치 — 링크만 지우고 사본으로 바꾼다
      rm -f "$cdir"
      link_claude_skills
    fi
    return 0
  fi
  if [ -e "$cdir" ] && [ ! -d "$cdir" ]; then
    echo "Warning: .claude/skills is a plain file (a symlink checked out with core.symlinks=false?) — left untouched." >&2
    return 0
  fi
  if [ -d "$cdir" ]; then
    mkdir -p "$adir"
    # 일반 파일과 심볼릭 링크를 모두 옮긴다(find -type f 는 링크를 빠뜨린다). 깊이가 같은 경로
    # (.claude/skills/x ↔ .agents/skills/x)로 옮기므로 상대 링크는 그대로 같은 곳을 가리킨다.
    while IFS= read -r f; do
      rel="${f#"$cdir/"}"
      if [ -e "$adir/$rel" ] || [ -L "$adir/$rel" ]; then
        if [ -L "$f" ] || [ -L "$adir/$rel" ]; then
          [ "$(readlink "$f")" = "$(readlink "$adir/$rel")" ] || conflict=1
        else
          cmp -s "$f" "$adir/$rel" || conflict=1
        fi
        continue
      fi
      mkdir -p "$adir/$(dirname "$rel")"
      if [ -L "$f" ]; then
        ln -s "$(readlink "$f")" "$adir/$rel"
      else
        cp -p "$f" "$adir/$rel"
      fi
    done < <(find "$cdir" ! -type d)
    if [ "$pre_existing" = "1" ] && [ "$conflict" = "1" ]; then
      backup="$cdir.pre-ssot-$(date +%Y%m%d%H%M%S)"
      mv "$cdir" "$backup"
      echo "Warning: .claude/skills differed from .agents/skills — .agents/skills kept as the source," >&2
      echo "  previous .claude/skills saved to ${backup#"$TARGET/"}/ for a manual merge." >&2
    else
      rm -rf "$cdir"
    fi
  fi
  if [ -d "$adir" ]; then
    link_claude_skills
  fi
}

# --update 용: 기존 프로젝트를 안전할 때만 SSOT 레이아웃으로 옮긴다. 결과는 SKILLS_SSOT 에 남긴다
#   (1 = 베이스 스킬을 .agents/skills 로 갱신, 0 = 손대지 않음).
skills_ssot_for_update() {
  local cdir="$TARGET/.claude/skills" adir="$TARGET/.agents/skills"
  SKILLS_SSOT=0
  if [ -L "$cdir" ]; then
    if is_ssot_link; then
      SKILLS_SSOT=1
      # 사본 모드 요청이면 링크만 지운다 — 갱신이 끝난 뒤 사후 단계가 원본에서 사본을 뜬다
      if [ "${AGENTS_SCAFFOLD_NO_SYMLINK:-0}" = "1" ]; then
        rm -f "$cdir"
      fi
    else
      echo "Note: .claude/skills links to $(readlink "$cdir"), not $SKILLS_LINK_TARGET — skills left as they are (#61)." >&2
    fi
    return 0
  fi
  # 부재, 또는 일반 파일(core.symlinks=false 로 체크아웃된 SSOT 링크) — 원본은 .agents/skills 다
  if [ ! -d "$cdir" ]; then
    SKILLS_SSOT=1
    return 0
  fi
  if [ ! -e "$adir" ] && [ ! -L "$adir" ]; then
    mkdir -p "$TARGET/.agents"
    mv "$cdir" "$adir"
    link_claude_skills
    echo "== skills migrated: .claude/skills -> .agents/skills (source) (#61) ==" >&2
    SKILLS_SSOT=1
    return 0
  fi
  if [ -d "$adir" ] && diff -rq "$cdir" "$adir" >/dev/null 2>&1; then
    rm -rf "$cdir"
    link_claude_skills
    SKILLS_SSOT=1
    return 0
  fi
  echo "Note: .claude/skills and .agents/skills both exist and differ — skills not migrated (#61)." >&2
  echo "  Merge them into .agents/skills, delete .claude/skills, then re-run --update." >&2
}

# --- 이슈 #63: agy 경로 조건부 룰 어댑터. 중립 원본의 paths 를 .agents/rules 의 trigger 로 바꾼다.
#     패턴 변환은 agy 1.2.16 실측을 따른다 — 슬래시가 든 상대 패턴(sub2/**)은 일치하지 않아
#     **/ 를 붙이고, 슬래시 없는 패턴(Dockerfile·*.py)은 파일 이름에 일치하므로 그대로 둔다.
#     여러 패턴은 공백 없이 쉼표로 잇는다(쉼표 뒤 공백은 패턴에 포함돼 일치하지 않는다).
# --- 하네스 어댑터 로드 (harnesses/{common,claude,codex,agy}) ---
# shellcheck source=../harnesses/common.sh
[ -f "$SRC/harnesses/common.sh" ] && . "$SRC/harnesses/common.sh"
for _ha in claude codex agy pi; do
  # shellcheck disable=SC1090
  [ -f "$SRC/harnesses/$_ha/adapter.sh" ] && . "$SRC/harnesses/$_ha/adapter.sh"
done
unset _ha

emit_agents() {
  case "$1" in
    codex) emit_codex_agents ;;
    agy) emit_markdown_agents agy "$TARGET/.agents/agents" ;;
    opencode) emit_markdown_agents opencode "$TARGET/.opencode/agents" ;;
    *) return 0 ;;
  esac
}

# --- #104: 설치 선택 기록. --update·--uninstall·--dry-run 이 같은 선택으로 기대 산출물을 다시 만든다.
STATE_REL=".claude/.scaffold.json"
ADDON_STATE_REL=".agents/.scaffold-addons.json"

run_addons() {
  local operation="$1" id
  local args=("$operation" --source "$SRC/presets/addons" --target "$TARGET" --harness "$HARNESS")
  if [ "${#ADDONS[@]}" -eq 0 ] && [ ! -e "$TARGET/$ADDON_STATE_REL" ] && [ ! -L "$TARGET/$ADDON_STATE_REL" ]; then
    return 0
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    echo "Error: python3 is required to manage add-ons." >&2
    return 1
  fi
  if [ "$DRY_RUN" -eq 1 ]; then args+=(--dry-run); fi
  if [ "$operation" = "stage-claude" ]; then args+=(--stage "$STAGE"); fi
  if [ "${#ADDONS[@]}" -gt 0 ]; then
    for id in "${ADDONS[@]}"; do args+=(--addon "$id"); done
  fi
  python3 "$SRC/harnesses/addons.py" "${args[@]}" >&2
}

json_escape() {
  if command -v python3 >/dev/null 2>&1; then
    printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read(), ensure_ascii=False)[1:-1], end="")'
  else
    printf '%s' "$1" | awk 'BEGIN { first=1 } {
      if (!first) printf "\\n"; first=0
      for(i=1;i<=length($0);i++) {
        c=substr($0,i,1)
        if(c=="\\") printf "\\\\"
        else if(c=="\"") printf "\\\""
        else if(c=="\t") printf "\\t"
        else if(c=="\r") printf "\\r"
        else printf "%s",c
      }
    }'
  fi
}

write_state() {
  [ -d "$TARGET/.claude" ] || return 0
  cat > "$TARGET/$STATE_REL" <<STATE
{
  "scaffold_version": "$SCAFFOLD_VERSION",
  "name": "$(json_escape "$NAME")",
  "forge": "$FORGE",
  "stacks": "$(printf '%s' "$STACKS" | tr -d '[:space:]')",
  "lang": "$LANG_OPT",
  "harness": "$HARNESS",
  "yd_skills": "$WITH_YD",
  "personal_skills": "$WITH_PERSONAL"
}
STATE
}

# 한 줄에 키 하나인 위 형식만 읽는다(python 없이 동작해야 한다)
state_get() {
  [ -f "$TARGET/$STATE_REL" ] || return 0
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$TARGET/$STATE_REL" "$1" <<'STATE_PY'
import json, re, sys
try:
    with open(sys.argv[1], encoding="utf-8") as source:
        data = json.load(source)
    if not isinstance(data, dict):
        raise ValueError("state must be an object")
    if "schema_version" in data and data["schema_version"] != 1:
        raise ValueError("unsupported schema_version")
    for key, choices in (("forge", ("github", "gitlab")), ("lang", ("ko", "en")), ("harness", ("claude", "codex", "agy", "pi", "opencode", "hermes", "all"))):
        if data.get(key) not in choices:
            raise ValueError(f"invalid {key}")
    stacks = data.get("stacks", "")
    if isinstance(stacks, str):
        stacks = [s for s in stacks.split(",") if s]
    if not isinstance(stacks, list) or not all(isinstance(s, str) and re.fullmatch(r"[A-Za-z0-9_-]+", s) for s in stacks):
        raise ValueError("invalid stacks")
    name = data.get("name", "")
    if not isinstance(name, str) or "\0" in name:
        raise ValueError("invalid name")
    values = dict(data, stacks=",".join(stacks))
    values.setdefault("yd_skills", "1")
    values.setdefault("personal_skills", "1" if data.get("with_personal_skills", False) else "0")
    for key in ("yd_skills", "personal_skills"):
        if str(values[key]) not in ("0", "1"):
            raise ValueError(f"invalid {key}")
    print(values.get(sys.argv[2], ""), end="")
except (OSError, ValueError, TypeError) as error:
    sys.exit(f"Invalid scaffold state: {error}")
STATE_PY
  else
    # New installations keep the flat one-key-per-line format readable without Python.
    # The older #104 array schema was written only when Python was available.
    if grep -q '"schema_version"' "$TARGET/$STATE_REL"; then
      echo "Error: python3 is required to migrate the older scaffold state." >&2
      return 1
    fi
  sed -n 's/^ *"'"$1"'": *"\(.*\)",\{0,1\} *$/\1/p' "$TARGET/$STATE_REL" | head -n1 \
    | sed -e 's/\\"/"/g' -e 's/\\\\/\\/g'
  fi
}

target_has_skill() {
  [ -e "$TARGET/.agents/skills/$1" ] || [ -e "$TARGET/.claude/skills/$1" ]
}

# 기록이 없는 예전 설치 — 산출물에서 선택을 추론한다
infer_state() {
  local s found=""
  FORGE="github"
  local rules="$TARGET/.agents/src/rules"
  [ -d "$rules" ] || rules="$TARGET/.claude/rules"
  if grep -q 'forge-gitlab' "$rules/forge.md" 2>/dev/null; then FORGE="gitlab"; fi
  while IFS= read -r s; do
    [ -d "$SRC/presets/stacks/$s" ] || continue
    found="${found:+$found,}$s"
  done < <(awk '/^\*\*[A-Za-z0-9_-]+\*\*$/ { a[++n]=substr($0,3,length($0)-4) } END { for(i=n;i>0;i--) print a[i] }' "$TARGET/AGENTS.md" 2>/dev/null)
  for s in $(available_stacks); do
    case ",$found," in *",$s,"*) continue ;; esac
    if [ -f "$rules/$s.md" ]; then found="${found:+$found,}$s"; fi
  done
  STACKS="$found"
  if [ "$NAME_SET" -eq 0 ]; then
    local recorded_name
    recorded_name="$(sed -n 's/^# AGENTS.md — //p' "$TARGET/AGENTS.md" 2>/dev/null | head -n1)"
    [ -z "$recorded_name" ] || NAME="$recorded_name"
  fi
  LANG_OPT="ko"
  if [ -f "$TARGET/AGENTS.md" ] && ! grep -q '^## 응답 언어' "$TARGET/AGENTS.md" \
    && grep -q '^## Response language' "$TARGET/AGENTS.md"; then
    LANG_OPT="en"
  fi
  if [ -d "$TARGET/.claude/commands" ]; then
    HARNESS="claude"
    if [ -d "$TARGET/.codex/agents" ] && [ -d "$TARGET/.agents/agents" ]; then HARNESS="all"; fi
  elif [ -d "$TARGET/.agents/rules" ] || [ -d "$TARGET/.agents/agents" ]; then
    HARNESS="agy"
  elif [ -d "$TARGET/.opencode/agents" ]; then
    HARNESS="opencode"
  else
    HARNESS="codex"
  fi
  WITH_YD=0
  if target_has_skill dok3-db; then WITH_YD=1; fi
}

# --update·--uninstall 공통: 기록(없으면 추론)을 읽고, 명령줄로 준 값이 있으면 그것이 이긴다
resolve_recorded_options() {
  local cli_forge="$FORGE" cli_lang="$LANG_OPT" cli_stacks="$STACKS" cli_harness="$HARNESS" cli_yd="$WITH_YD" d
  if [ -f "$TARGET/$STATE_REL" ]; then
    FORGE="$(state_get forge)"; STACKS="$(state_get stacks)"; LANG_OPT="$(state_get lang)"
    HARNESS="$(state_get harness)"; WITH_YD="$(state_get yd_skills)"
    if [ "$(state_get personal_skills)" = "1" ]; then WITH_PERSONAL=1; fi
    if [ "$NAME_SET" -eq 0 ] && [ -n "$(state_get name)" ]; then NAME="$(state_get name)"; fi
    STATE_SOURCE="recorded"
  else
    infer_state
    STATE_SOURCE="inferred"
    echo "No scaffold state found; inferring forge=$FORGE stacks=[$STACKS] lang=$LANG_OPT harness=$HARNESS." >&2
  fi
  [ -n "$cli_forge" ] && FORGE="$cli_forge"
  [ -n "$cli_lang" ] && LANG_OPT="$cli_lang"
  [ "$STACKS_SET" -eq 1 ] && STACKS="$cli_stacks"
  [ "$HARNESS_SET" -eq 1 ] && HARNESS="$cli_harness"
  [ -n "$cli_yd" ] && WITH_YD="$cli_yd"
  [ -n "$FORGE" ] || FORGE="github"
  [ -n "$LANG_OPT" ] || LANG_OPT="ko"
  [ -n "$HARNESS" ] || HARNESS="claude"
  if [ -z "$WITH_YD" ]; then
    if [ "$LANG_OPT" = "en" ]; then WITH_YD=0; else WITH_YD=1; fi
  fi
  # #78: 옵트인 묶음은 타깃에 그 스킬이 하나라도 있으면 함께 본다
  if [ "$WITH_PERSONAL" -eq 0 ]; then
    while IFS= read -r d; do
      [ -n "$d" ] || continue
      if target_has_skill "$d"; then WITH_PERSONAL=1; break; fi
    done < <(skill_group personal)
  fi
  NAME_SED="$(sed_escape_replacement "$NAME")"
}

# 같은 선택으로 임시 디렉터리에 새로 설치한다 — 비교의 기준(기대 산출물). $2=그 설치의 하네스.
STAGE_ROOT=""
cleanup_stage() {
  if [ -n "$STAGE_ROOT" ]; then rm -rf "$STAGE_ROOT"; fi
  cleanup_remote_tmpdir
}
build_stage() {
  local harness="$1" args
  STAGE_ROOT="$(mktemp -d)"
  trap cleanup_stage EXIT
  STAGE="$STAGE_ROOT/t"
  mkdir -p "$STAGE"
  args=("$STAGE" --forge "$FORGE" --lang "$LANG_OPT" --name "$NAME" --harness "$harness" --yes)
  if [ -n "$STACKS" ]; then args+=(--stack "$STACKS"); fi
  if [ "$WITH_PERSONAL" -eq 1 ]; then args+=(--with-personal-skills); fi
  if [ "$WITH_YD" = "1" ]; then args+=(--with-yd-skills); else args+=(--no-yd-skills); fi
  if ! AGENTS_SCAFFOLD_STAGE=1 bash "$SRC/bin/agents-scaffold.sh" "${args[@]}" > "$STAGE_ROOT/log" 2>&1; then
    cat "$STAGE_ROOT/log" >&2
    echo "Error: could not build the reference install for comparison." >&2
    exit 1
  fi
  run_addons stage-claude
}

# 기대 산출물의 파일 목록(상대경로, NUL 구분). $@ = 볼 루트.
#   .claude/skills 는 링크면 find 가 내려가지 않고, 사본 모드면 .agents/skills 와 같은 내용이라 뺀다.
stage_files() {
  local root
  for root in "$@"; do
    [ -e "$STAGE/$root" ] || continue
    (cd "$STAGE" && find "$root" -type f ! -path '.claude/skills/*' ! -path '*/__pycache__/*' -print0)
  done
}

# git 훅 배선 (#21). worktree·submodule(.git 이 파일)·core.hooksPath 도 git 이 실제로 실행하는 위치에 쓴다(#106).
#   Claude Code 의 PreToolUse 훅(settings.json)은 그 세션이 Bash 툴로 커밋할 때만 발동하므로,
#   사람이 터미널에서 직접 커밋하거나 다른 하네스가 커밋하면 게이트를 타지 않는다.
#   결정적 강제선은 하네스 밖(.git/hooks + CI)에 두고, 하네스 훅은 조기 피드백 계층으로 남긴다.
GIT_HOOK_LINE='exec "$(git rev-parse --show-toplevel)/.claude/hooks/pre-commit.sh"'
git_hooks_dir() {
  local top hooks
  top="$(git -C "$TARGET" rev-parse --show-toplevel 2>/dev/null)" || return 1
  # 상위 레포의 하위 폴더에 설치한 경우는 그 레포의 훅을 건드리지 않는다
  [ "$(cd "$top" && pwd -P)" = "$(cd "$TARGET" && pwd -P)" ] || return 1
  hooks="$(git -C "$TARGET" rev-parse --git-path hooks 2>/dev/null)" || return 1
  case "$hooks" in /*) ;; *) hooks="$TARGET/$hooks" ;; esac
  printf '%s' "$hooks"
}
wire_git_hook() {
  local hooks githook
  if ! hooks="$(git_hooks_dir)"; then
    echo "Note: target is not the root of a git repo yet — after 'git init', wire the gate with:" >&2
    echo "  printf '%s\n' '#!/usr/bin/env bash' 'exec \"\$(git rev-parse --show-toplevel)/.claude/hooks/pre-commit.sh\"' > .git/hooks/pre-commit && chmod +x .git/hooks/pre-commit" >&2
    return 0
  fi
  githook="$hooks/pre-commit"
  if [ -e "$githook" ]; then
    if grep -qF '.claude/hooks/pre-commit.sh' "$githook"; then return 0; fi
    echo "Warning: ${githook#"$TARGET/"} already exists — not overwriting. Add this line to it to run the gate:" >&2
    echo "  \"\$(git rev-parse --show-toplevel)/.claude/hooks/pre-commit.sh\" || exit \$?" >&2
    return 0
  fi
  mkdir -p "$hooks"
  printf '%s\n' '#!/usr/bin/env bash' "$GIT_HOOK_LINE" > "$githook"
  chmod +x "$githook"
  echo "== git pre-commit hook wired to .claude/hooks/pre-commit.sh ==" >&2
}

# --- 이슈 #13: --update 모드. 이미 부트스트랩된 프로젝트를 최신화한다.
#   #104: 설치 때의 선택(forge·스택·언어·스킬 묶음)으로 기대 산출물을 만들어 그것과 비교한다.
#   베이스와만 비교하던 때는 프리셋이 바꾼 파일을 되돌리는 .new 가 나오고, 영어 설치에 한국어 파일을 제안했다.
run_update() {
  resolve_recorded_options
  run_addons validate
  echo "== agents-scaffold --update: target=$TARGET name=$NAME forge=$FORGE stacks=[${STACKS:-none}] lang=$LANG_OPT harness=$HARNESS ($STATE_SOURCE) ==" >&2

  local added=() updated=() unchanged=()

  # #80: 예전 설치가 실수로 배포한 이 레포 메모리 — 지금 원본과 바이트가 같은 것만 보고한다(자동 삭제 안 함)
  local leaked=() f
  while IFS= read -r -d '' f; do
    is_repo_private "$f" || continue
    if [ -f "$TARGET/$f" ] && cmp -s "$SRC/$f" "$TARGET/$f"; then leaked+=("$f"); fi
  done < <(list_claude_files)

  # #61: 스킬 원본은 .agents/skills. 이전이 끝났으면 베이스 스킬도 원본 쪽으로 갱신한다.
  #   단독 문장으로 호출한다 — `&&` 문맥이면 함수 안 set -e 가 꺼진다.
  if [ "$DRY_RUN" -eq 1 ]; then
    SKILLS_SSOT=1
    if [ -d "$TARGET/.claude/skills" ] && [ ! -L "$TARGET/.claude/skills" ] && [ -e "$TARGET/.agents/skills" ]; then
      SKILLS_SSOT=0
    fi
  else
    skills_ssot_for_update
  fi
  local ssot="$SKILLS_SSOT"

  # 산출물은 타깃의 중립 원본에서 다시 생성하므로 원본만 비교한다.
  # commands/·workflows/ 를 지운 codex·agy 설치에는 그것을 되살리지 않는다.
  local stage_harness="claude"
  if [ ! -d "$TARGET/.claude/commands" ] && [ "$HARNESS" != "claude" ] && [ "$HARNESS" != "all" ]; then
    stage_harness="codex"
  fi
  build_stage "$stage_harness"

  # #201: 훅 원본이 .claude/settings.json 이던 옛 설치는 비교 전에 .agents/src/hooks.json 으로 옮긴다.
  #   옮긴 원본은 사용자가 더한 훅을 담으므로, 기준과 다르면 아래 비교가 .new 로 남긴다.
  if [ "$DRY_RUN" -eq 1 ]; then
    if [ ! -e "$TARGET/.agents/src/hooks.json" ] && [ -f "$TARGET/.claude/settings.json" ]; then
      echo "Would migrate .claude/settings.json hooks to .agents/src/hooks.json (#201)" >&2
    fi
  else
    migrate_hooks_source
    migrate_definition_sources
  fi

  local rel tgt legacy
  while IFS= read -r -d '' rel; do
    f="$STAGE/$rel"
    case "$rel" in
      "$STATE_REL") continue ;;
      .claude/agents/README.md | .claude/rules/README.md) ;;
      .claude/agents/* | .claude/rules/* | .claude/.scaffold-definitions) continue ;;
      .claude/memory/MEMORY.md | AGENTS.yaml)
        # #80: 메모리 인덱스는 사용자 소유 — 없을 때만 템플릿을 넣고, 있으면 .new 도 만들지 않는다
        # #199: AGENTS.yaml 도 프로젝트가 채우는 파일이라 같은 규칙
        if [ -f "$TARGET/$rel" ]; then continue; fi ;;
      .agents/skills/*)
        if [ "$ssot" -eq 0 ]; then rel=".claude/skills/${rel#.agents/skills/}"; fi ;;
    esac
    tgt="$TARGET/$rel"
    if [ "$DRY_RUN" -eq 1 ]; then
      case "$rel" in
        .agents/src/agents/* | .agents/src/rules/*)
          legacy="$TARGET/.claude/${rel#.agents/src/}"
          if [ ! -d "${tgt%/*}" ] && [ -f "$legacy" ]; then tgt="$legacy"; fi ;;
      esac
    fi
    if [ ! -f "$tgt" ]; then
      if [ "$DRY_RUN" -eq 0 ]; then
        mkdir -p "$(dirname "$tgt")"
        cp -p "$f" "$tgt"
      fi
      added+=("$rel")
    elif cmp -s "$f" "$tgt"; then
      unchanged+=("$rel")
    else
      if [ "$DRY_RUN" -eq 0 ]; then
        if [ "$FORCE" -eq 1 ]; then
          local backup
          backup="$(mktemp "$tgt.bak-$(date +%Y%m%d-%H%M%S)-XXXXXX")"
          cp -p "$tgt" "$backup"
          cp -p "$f" "$tgt"
          echo "Replaced $rel; previous file saved to $backup" >&2
        else
          cp -p "$f" "$tgt.new"
        fi
      fi
      updated+=("$rel")
    fi
  done < <(stage_files .claude .agents/skills .agents/src AGENTS.md AGENTS.yaml scripts/check-agents-yaml.sh)

  if [ "$DRY_RUN" -eq 1 ]; then
    run_addons sync
    echo "== --update --dry-run: nothing was changed ==" >&2
    echo "Would add: ${#added[@]}" >&2
    if [ "${#added[@]}" -gt 0 ]; then for rel in "${added[@]}"; do echo "  + $rel" >&2; done; fi
    if [ "$FORCE" -eq 1 ]; then
      echo "Would replace after backup: ${#updated[@]}" >&2
    else
      echo "Would stage as .new (your file differs): ${#updated[@]}" >&2
    fi
    if [ "${#updated[@]}" -gt 0 ]; then for rel in "${updated[@]}"; do echo "  * $rel" >&2; done; fi
    echo "Unchanged: ${#unchanged[@]}" >&2
    return 0
  fi

  run_addons sync
  # 원본을 갱신했으니 Claude 쪽 경로를 맞춘다 — 부재면 링크, 사본 모드면 사본을 다시 뜬다.
  if [ "$ssot" -eq 1 ] && [ -d "$TARGET/.agents/skills" ]; then
    if [ ! -e "$TARGET/.claude/skills" ] && [ ! -L "$TARGET/.claude/skills" ]; then
      link_claude_skills
    elif [ -d "$TARGET/.claude/skills" ] && [ ! -L "$TARGET/.claude/skills" ]; then
      rm -rf "$TARGET/.claude/skills"
      link_claude_skills
    fi
  fi
  if [ "$CLAUDE_SKILLS_COPY_CREATED" -eq 1 ]; then run_addons record-mirrors; fi

  harness_apply_claude
  # 기존에 이 어댑터를 쓴 프로젝트도 중립 원본에서 다시 생성한다.
  if [ "$HARNESS" = "agy" ] || [ "$HARNESS" = "all" ] \
    || grep -lqE "$DEFINITION_MARK/rules/" "$TARGET/.agents/rules/"*.md 2>/dev/null; then
    emit_agy_rules
  fi
  # #64: 서브에이전트 어댑터도 같은 규칙 — --harness 로 요청했거나 생성한 적 있으면 다시 생성한다
  if [ "$HARNESS" = "agy" ] || [ "$HARNESS" = "all" ] \
    || grep -lqE "$DEFINITION_MARK/agents/" "$TARGET/.agents/agents/"*.md 2>/dev/null; then
    emit_agents agy
  fi
  if [ "$HARNESS" = "codex" ] || [ "$HARNESS" = "all" ] \
    || grep -lqE "$DEFINITION_MARK/agents/" "$TARGET/.codex/agents/"*.toml 2>/dev/null; then
    emit_agents codex
  fi
  if [ "$HARNESS" = "opencode" ] || [ "$HARNESS" = "all" ] \
    || grep -lqE "$DEFINITION_MARK/agents/" "$TARGET/.opencode/agents/"*.md 2>/dev/null; then
    emit_agents opencode
  fi
  # #201: Claude 훅도 중립 원본에서 생성한다(settings.json 의 hooks 키만, 바뀌면 백업 후)
  sync_claude_hooks
  # #65: 훅 어댑터도 같은 규칙(생성 표시 = 어댑터 경로 문자열)
  if [ "$HARNESS" = "agy" ] || [ "$HARNESS" = "all" ] \
    || grep -qE "hook-adapter\.(py|ts)" "$TARGET/.agents/hooks.json" 2>/dev/null; then
    emit_hooks agy
  fi
  if [ "$HARNESS" = "codex" ] || [ "$HARNESS" = "all" ] \
    || grep -qE "hook-adapter\.(py|ts)" "$TARGET/.codex/hooks.json" 2>/dev/null; then
    emit_hooks codex
  fi

  chmod +x "$TARGET/.claude/hooks/"*.sh 2>/dev/null || true
  ensure_hook_eol_attributes
  wire_git_hook
  write_state

  echo "== --update summary ==" >&2
  echo "Added: ${#added[@]}" >&2
  if [ "${#added[@]}" -gt 0 ]; then
    for rel in "${added[@]}"; do echo "  + $rel" >&2; done
  fi
  if [ "$FORCE" -eq 1 ]; then
    echo "Updated with backups: ${#updated[@]}" >&2
  else
    echo "Pending update (.new created, apply manually after diff): ${#updated[@]}" >&2
  fi
  if [ "${#updated[@]}" -gt 0 ]; then
    for rel in "${updated[@]}"; do echo "  * $rel -> $rel.new" >&2; done
  fi
  echo "Unchanged: ${#unchanged[@]}" >&2
  if [ "${#leaked[@]}" -gt 0 ]; then
    echo "Scaffold's own memory shipped by an older install (byte-identical to agents-scaffold's copy; review and delete, #80): ${#leaked[@]}" >&2
    for rel in "${leaked[@]}"; do echo "  ! $rel" >&2; done
  fi
  echo "== Done. Review .new files with diff and apply manually. ==" >&2
}

# --- #106: --uninstall. 스캐폴드가 넣은 파일 가운데 손대지 않은 것만 지운다.
run_uninstall() {
  resolve_recorded_options
  if [ ! -d "$TARGET/.claude" ] && [ ! -f "$TARGET/AGENTS.md" ] && [ ! -e "$TARGET/$ADDON_STATE_REL" ]; then
    echo "Nothing to uninstall in $TARGET." >&2
    return 0
  fi
  echo "== agents-scaffold --uninstall: target=$TARGET forge=$FORGE stacks=[${STACKS:-none}] lang=$LANG_OPT harness=$HARNESS ($STATE_SOURCE) ==" >&2
  build_stage "$HARNESS"

  local remove=() keep=() rel
  while IFS= read -r -d '' rel; do
    case "$rel" in "$STATE_REL" | .claude/memory/*) continue ;; esac
    [ -f "$TARGET/$rel" ] || continue
    if cmp -s "$STAGE/$rel" "$TARGET/$rel"; then remove+=("$rel"); else keep+=("$rel"); fi
  done < <(stage_files .claude .agents .codex .opencode/agents AGENTS.md AGENTS.yaml scripts/check-agents-yaml.sh)

  echo "Will remove ${#remove[@]} unmodified scaffold file(s); will keep ${#keep[@]} file(s) you changed." >&2
  if [ "$DRY_RUN" -eq 1 ]; then
    run_addons uninstall
    if [ "${#remove[@]}" -gt 0 ]; then for rel in "${remove[@]}"; do echo "  - $rel" >&2; done; fi
    if [ "${#keep[@]}" -gt 0 ]; then for rel in "${keep[@]}"; do echo "  = $rel (kept)" >&2; done; fi
    echo "== --uninstall --dry-run: nothing was changed ==" >&2
    return 0
  fi
  if [ "$ASSUME_YES" -eq 0 ]; then
    if [ ! -t 0 ]; then
      echo "Error: --uninstall needs confirmation. Re-run with --yes (or --dry-run to preview)." >&2
      exit 1
    fi
    printf "Proceed? [y/N] " >&2
    local answer=""
    read -r answer || answer=""
    case "$answer" in y|Y|yes|YES) ;; *) echo "Aborted." >&2; exit 1 ;; esac
  fi

  run_addons uninstall
  if [ "${#remove[@]}" -gt 0 ]; then
    for rel in "${remove[@]}"; do rm -f "$TARGET/$rel"; done
  fi
  rm -f "$TARGET/$STATE_REL"
  if is_ssot_link; then rm -f "$TARGET/.claude/skills"; fi
  local hooks d
  if hooks="$(git_hooks_dir)" && [ -f "$hooks/pre-commit" ] \
    && [ "$(grep -vc '^#!' "$hooks/pre-commit")" = "1" ] && grep -qF "$GIT_HOOK_LINE" "$hooks/pre-commit"; then
    rm -f "$hooks/pre-commit"
    echo "== removed the git pre-commit hook ==" >&2
  fi
  for d in .claude .agents .codex .opencode/agents; do
    if [ -d "$TARGET/$d" ]; then find "$TARGET/$d" -depth -type d -empty -exec rmdir {} \; 2>/dev/null || true; fi
  done
  rmdir "$TARGET/scripts" 2>/dev/null || true

  echo "== --uninstall summary ==" >&2
  echo "Removed: ${#remove[@]}" >&2
  echo "Kept (you changed them — delete by hand if unwanted): ${#keep[@]}" >&2
  if [ "${#keep[@]}" -gt 0 ]; then for rel in "${keep[@]}"; do echo "  = $rel" >&2; done; fi
  echo "Project memory (.claude/memory/) and files the scaffold did not create were left alone." >&2
}

if [ "$UNINSTALL" -eq 1 ]; then
  run_uninstall
  exit 0
fi
if [ "$UPDATE" -eq 1 ]; then
  run_update
  exit 0
fi

if [ "$STAGE_MODE" != "1" ] && [ -f "$TARGET/$STATE_REL" ]; then
  resolve_recorded_options
fi
if ! run_addons validate; then
  if [ "$CREATED_TARGET" -eq 1 ]; then rmdir "$TARGET" 2>/dev/null || true; fi
  exit 1
fi

# forge 미지정 + 대화형이면 묻는다 (기본 github)
if [ -z "$FORGE" ] && [ "$ASSUME_YES" -eq 0 ] && [ -t 0 ]; then
  echo "Select issue/PR forge [github|gitlab] (blank=github):" >&2
  printf "forge> " >&2
  read -r FORGE || FORGE=""
fi
[ -z "$FORGE" ] && FORGE="github"
FORGE="$(echo "$FORGE" | tr -d '[:space:]')"
case "$FORGE" in
  github|gitlab) : ;;
  *) echo "Unknown forge '$FORGE' (only github|gitlab supported)" >&2; exit 1 ;;
esac

# lang 미지정 + 대화형이면 묻는다 (기본 ko), --yes 면 기본 ko
if [ -z "$LANG_OPT" ] && [ "$ASSUME_YES" -eq 0 ] && [ -t 0 ]; then
  echo "Select output language [ko|en] (blank=ko):" >&2
  printf "lang> " >&2
  read -r LANG_OPT || LANG_OPT=""
fi
[ -z "$LANG_OPT" ] && LANG_OPT="ko"
LANG_OPT="$(echo "$LANG_OPT" | tr -d '[:space:]')"
case "$LANG_OPT" in
  en|ko) : ;;
  *) echo "Unknown lang '$LANG_OPT' (only en|ko supported)" >&2; exit 1 ;;
esac

# 스택 미지정 + 대화형이면 묻는다
AVAILABLE_STACKS="$(available_stacks | paste -sd, - | sed 's/,/, /g')"
if [ -z "$STACKS" ] && [ "$ASSUME_YES" -eq 0 ] && [ -t 0 ]; then
  echo "Select stack presets (comma-separated, blank=common only): $AVAILABLE_STACKS" >&2
  printf "stack> " >&2
  read -r STACKS || STACKS=""
fi

# 모르는 스택은 경고로 넘기지 않는다 — 오타가 "설치 성공"으로 끝나면 게이트 없이 쓰게 된다(#106)
STACKS="$(printf '%s' "$STACKS" | tr -d '[:space:]')"
IFS=',' read -r -a STACK_ARR <<< "$STACKS"
for s in "${STACK_ARR[@]:-}"; do
  [ -z "$s" ] && continue
  if [ -z "$(stack_dir "$s")" ]; then
    echo "Error: unknown stack '$s'. Available: $AVAILABLE_STACKS" >&2
    if [ "$CREATED_TARGET" -eq 1 ]; then rmdir "$TARGET" 2>/dev/null || true; fi
    exit 1
  fi
done

# #105: dok3-* 전문 스킬은 한국어로 쓰여 있다 — 영어 설치에는 명시할 때만 넣는다
if [ -z "$WITH_YD" ]; then
  if [ "$LANG_OPT" = "en" ]; then WITH_YD=0; else WITH_YD=1; fi
fi
is_yd_payload() {
  # 영어판이 있는 워크플로 스킬(handoff·docs-sync·memory-factcheck·skill-evolve·review·status·grill-me·security-precheck)은 빼지 않는다
  case "$1" in .claude/skills/dok3-handoff/* | .claude/skills/dok3-docs-sync/* | .claude/skills/dok3-memory-factcheck/* | .claude/skills/dok3-skill-evolve/* \
    | .claude/skills/dok3-review/* | .claude/skills/dok3-status/* | .claude/skills/dok3-grill-me/* | .claude/skills/dok3-security-precheck/*) return 1 ;; esac
  case "$1" in .claude/skills/dok3-*/* | .agents/src/agents/dok3-*.md) return 0 ;; esac
  return 1
}

# --dry-run: 같은 선택으로 임시 설치를 만들어 타깃과 비교만 한다(#106)
if [ "$DRY_RUN" -eq 1 ]; then
  build_stage "$HARNESS"
  run_addons sync
  dry_add=0; dry_same=0; dry_over=()
  while IFS= read -r -d '' rel; do
    [ "$rel" = "$STATE_REL" ] && continue
    if [ ! -e "$TARGET/$rel" ]; then
      dry_add=$((dry_add + 1))
    elif cmp -s "$STAGE/$rel" "$TARGET/$rel"; then
      dry_same=$((dry_same + 1))
    else
      dry_over+=("$rel")
    fi
  done < <(stage_files .claude .agents .codex .opencode/agents AGENTS.md AGENTS.yaml scripts/check-agents-yaml.sh)
  echo "== --dry-run: target=$TARGET forge=$FORGE stacks=[${STACKS:-none}] lang=$LANG_OPT harness=$HARNESS — nothing was changed ==" >&2
  echo "Would add: $dry_add file(s)" >&2
  echo "Already identical: $dry_same file(s)" >&2
  echo "Exists and differs: ${#dry_over[@]} file(s) (base files are kept; AGENTS.md and preset files are replaced, AGENTS.md is backed up first)" >&2
  if [ "${#dry_over[@]}" -gt 0 ]; then for rel in "${dry_over[@]}"; do echo "  * $rel" >&2; done; fi
  exit 0
fi

echo "== agents-scaffold $SCAFFOLD_VERSION: target=$TARGET name=$NAME forge=$FORGE stacks=[${STACKS:-none}] lang=$LANG_OPT harness=$HARNESS inplace=$INPLACE ==" >&2

if [ "$INPLACE" -eq 0 ]; then migrate_definition_sources; fi

# #104: 이미 있는 AGENTS.md 는 설치가 덮어쓴다 — 끝에서 달라졌으면 백업으로 남긴다
PRE_AGENTS_MD=""
if [ "$INPLACE" -eq 0 ] && [ -f "$TARGET/AGENTS.md" ]; then
  PRE_AGENTS_MD="$(mktemp "$TARGET/AGENTS.md.bak-$(date +%Y%m%d-%H%M%S)-XXXXXX")"
  cp -p "$TARGET/AGENTS.md" "$PRE_AGENTS_MD"
fi

# #61: 이번 실행 전부터 있던 실디렉터리 .claude/skills 인지 기록 — 4.5 에서 사용자 소유 여부 판단에 쓴다
PRE_CLAUDE_SKILLS=0
if [ -d "$TARGET/.claude/skills" ] && [ ! -L "$TARGET/.claude/skills" ]; then
  PRE_CLAUDE_SKILLS=1
fi
# 원본이 지워진 SSOT 링크(.agents 삭제 후 재설치)면 원본 디렉터리를 다시 만들어 베이스 스킬을 받는다
if is_ssot_link && [ ! -e "$TARGET/.claude/skills" ]; then
  mkdir -p "$TARGET/.agents/skills"
fi

# 1) 베이스 복사 (in-place 면 이미 있으므로 스킵)
# git 소스면 tracked 파일만 복사(#39) — cp -R 은 untracked 로컬 산출물
# (memory/observations 세션로그, __pycache__, 에이전트 메모리)까지 실어 나른다.
# tarball 원격 설치는 git 메타가 없으므로 find 목록을 쓴다. 이 레포 전용 파일(#80)은 어느 쪽이든 뺀다.
if [ "$INPLACE" -eq 0 ]; then
  list_base_payload | while IFS= read -r -d '' bf; do
    tr="$(payload_target_rel "$bf")"
    if [ "$WITH_YD" != "1" ] && is_yd_payload "$tr"; then continue; fi
    # 기존 파일은 보존 — 커스텀 base 를 가진 프로젝트 위에 덮어쓰지 않는다(갱신은 --update 소관)
    [ -e "$TARGET/$tr" ] && continue
    mkdir -p "$TARGET/$(dirname "$tr")"
    cp "$SRC/$bf" "$TARGET/$tr"
  done
  # AGENTS.md = SSOT. CLAUDE.md/GEMINI.md 포인터는 두지 않는다 (#54) — Claude Code v2.1.277+·Codex·agy 가
  # 모두 AGENTS.md 를 네이티브로 읽는다 (#60). CLAUDE.md 가 있으면 Claude Code 가 AGENTS.md 를 건너뛴다.
  cp "$SRC/AGENTS.md" "$TARGET/"
else
  # #80: 템플릿 레포 자리에서 설치 — 이 레포 메모리를 지우고 인덱스를 설치용 템플릿으로 바꾼다
  while IFS= read -r -d '' bf; do
    tr="$(payload_target_rel "$bf")"
    if is_repo_private "$bf"; then rm -f "$TARGET/$bf"; continue; fi
    case "$bf" in
      skills/*)
        if [ "$(skill_group_of "$bf")" = "common" ]; then
          if [ "$WITH_YD" = "1" ] && [ ! -e "$TARGET/$tr" ]; then
            mkdir -p "$TARGET/$(dirname "$tr")"; cp "$SRC/$bf" "$TARGET/$tr"
          fi
        else
          [ -e "$TARGET/$tr" ] || { mkdir -p "$TARGET/$(dirname "$tr")"; cp "$SRC/$bf" "$TARGET/$tr"; }
        fi
        ;;
      *)
        if [ "$WITH_YD" != "1" ] && is_yd_payload "$tr"; then
          rm -f "$TARGET/$bf"
        elif [ "$bf" != "$tr" ] && [[ "$tr" == .agents/src/agents/* || "$tr" == .agents/src/rules/* ]]; then
          mkdir -p "$TARGET/${tr%/*}"
          cp -p "$TARGET/$bf" "$TARGET/$tr"
        fi
        ;;
    esac
  done < <(list_claude_files)
  if [ "$WITH_YD" != "1" ]; then
    find "$TARGET/.claude/skills" -depth -type d -empty -exec rmdir {} \; 2>/dev/null || true
  fi
  if [ -f "$TARGET/.claude/memory/MEMORY.template.md" ]; then
    mv -f "$TARGET/.claude/memory/MEMORY.template.md" "$TARGET/.claude/memory/MEMORY.md"
  fi
fi

# 프리셋의 공통 자료와 중립 정의를 타깃에 덮어쓴다.
# pre-commit.partial.sh 만 특수: 베이스 pre-commit.sh 의 STACK CHECKS 마커 뒤에 삽입.
# skip_partial=1 이면 pre-commit.partial.sh 를 통째로 무시한다(lang 오버레이 등
# 파셜을 두지 않기로 약속된 디렉터리에서, 실수로 들어와도 방어).
merge_preset() {
  local pdir="$1"
  local skip_partial="${2:-0}"
  local roots=() root
  for root in "$pdir/.claude" "$pdir/.agents/src"; do
    [ ! -d "$root" ] || roots+=("$root")
  done
  [ "${#roots[@]}" -gt 0 ] || return 0
  while IFS= read -r f; do
    local rel="${f#"$pdir"/}"
    if [ "$(basename "$f")" = "pre-commit.partial.sh" ]; then
      if [ "$skip_partial" -eq 1 ]; then
        continue
      fi
      # 훅 partial 은 베이스 pre-commit.sh 의 STACK CHECKS 마커 "바로 뒤"에 삽입한다.
      # (끝에 append 하면 base 의 `exit 0` 뒤로 떨어져 죽은 코드가 됨)
      local hook="$TARGET/.claude/hooks/pre-commit.sh"
      local marker='# --- STACK CHECKS'
      # #104: 재설치면 이미 들어 있다 — 다시 넣으면 같은 게이트가 커밋마다 두 번 돈다
      local first_line
      first_line="$(grep -m1 . "$f" || true)"
      if [ -n "$first_line" ] && grep -qxF "$first_line" "$hook"; then
        continue
      fi
      if grep -qF "$marker" "$hook"; then
        local tmp
        tmp="$(mktemp)"
        local stack_name="${pdir##*/}"
        awk -v partial="$f" -v stack="$stack_name" '
          { print }
          /# --- STACK CHECKS/ && !ins {
            print "# agents-scaffold: stack " stack " begin"
            while ((getline line < partial) > 0) print line
            print "# agents-scaffold: stack " stack " end"
            close(partial); ins = 1
          }
        ' "$hook" > "$tmp" && mv "$tmp" "$hook"
      else
        # 마커가 없으면(커스텀 base) 안전하게 끝에 붙인다.
        cat "$f" >> "$hook"
      fi
    else
      # #61: 재설치로 .claude/skills 가 이미 링크면 그 너머는 Codex·agy 와 공유하는 원본이다 —
      #      이미 있는 스킬은 덮어쓰지 않는다(이전에는 .agents/skills 사본이 이렇게 보호됐다).
      if [ -L "$TARGET/.claude/skills" ] && [ -e "$TARGET/$rel" ]; then
        case "$rel" in
          .claude/skills/*) continue ;;
        esac
      fi
      rel="$(payload_target_rel "$rel")"
      mkdir -p "$TARGET/$(dirname "$rel")"
      cp "$f" "$TARGET/$rel"
    fi
  done < <(find "${roots[@]}" -type f ! -path '*/__pycache__/*' ! -name '*.pyc')
}

# 2a) forge 프리셋 머지 (스택보다 먼저 — forge 워크플로 규약을 베이스에 얹는다)
fdir="$SRC/presets/forge/$FORGE"
if [ -d "$fdir" ]; then
  merge_preset "$fdir"
else
  echo "Warning: forge preset '$fdir' not found — using base as-is" >&2
fi

# 2b) 스택 프리셋 머지
# bash 3.2(macOS 기본)의 set -u 는 0-원소 배열의 "${arr[@]}" 를 unbound 로 취급(4.4+ 에서 수정됨).
# STACKS 가 빈 문자열이면 STACK_ARR 이 0-원소가 되어 크래시하므로 ":-" 로 가드한다.
for s in "${STACK_ARR[@]:-}"; do
  [ -z "$s" ] && continue
  merge_preset "$(stack_dir "$s")"
done

# 2b-2) #78: 옵트인 스킬 묶음. skills.yaml 의 personal 그룹을 .claude/skills 로 복사하고 agents 는 preset 에서 머지한다.
if [ "$WITH_PERSONAL" -eq 1 ]; then
  while IFS= read -r pname; do
    [ -n "$pname" ] && [ -d "$SRC/skills/$pname" ] || continue
    while IFS= read -r f; do
      rel=".claude/skills/${f#"$SRC/skills/"}"
      if [ -L "$TARGET/.claude/skills" ] && [ -e "$TARGET/$rel" ]; then
        continue
      fi
      mkdir -p "$TARGET/$(dirname "$rel")"
      cp "$f" "$TARGET/$rel"
    done < <(find "$SRC/skills/$pname" -type f ! -path '*/__pycache__/*' ! -name '*.pyc')
  done < <(skill_group personal)
  merge_preset "$SRC/$PERSONAL_PRESET"
  echo "== personal skills merged ($PERSONAL_PRESET) ==" >&2
fi

# 2c) 이슈 #22: 한국어 오버레이 머지. base/forge/stack 머지가 모두 끝난 뒤,
#     LANG_OPT=en 이면 presets/lang/en/ 아래 대응 디렉터리로 덮어쓴다 (#36 반전:
#     베이스 = 한국어 원본, 영어가 오버레이). lang/en/base 는 .claude/ 뿐 아니라
#     루트 파일(AGENTS.md 등)도 base/ 바로 아래
#     두므로 merge_preset (=.claude/ 전용) 이 못 다루는 루트 파일은 별도 복사한다.
if [ "$LANG_OPT" = "en" ]; then
  lang_dir="$SRC/presets/lang/en"
  if [ -d "$lang_dir" ]; then
    lang_base="$lang_dir/base"
    if [ -d "$lang_base" ]; then
      merge_preset "$lang_base" 1
      for rf in "$lang_base"/*.md; do
        [ -f "$rf" ] || continue
        cp "$rf" "$TARGET/$(basename "$rf")"
      done
    else
      echo "Warning: presets/lang/en/base not found — skipping English base overlay" >&2
    fi

    lang_forge="$lang_dir/forge/$FORGE"
    if [ -d "$lang_forge" ]; then
      merge_preset "$lang_forge" 1
    else
      echo "Warning: presets/lang/en/forge/$FORGE not found — skipping English forge overlay" >&2
    fi

    for s in "${STACK_ARR[@]:-}"; do
      [ -z "$s" ] && continue
      lang_stack="$lang_dir/stacks/$s"
      if [ -d "$lang_stack" ]; then
        merge_preset "$lang_stack" 1
      else
        echo "Warning: presets/lang/en/stacks/$s not found — skipping English stack overlay" >&2
      fi
    done
  else
    echo "Warning: presets/lang/en not found — skipping English overlay entirely" >&2
  fi
fi

# 2d) 스택별 P0 를 AGENTS.md 본문에 인라인 (#21)
#   AGENTS.md 는 모든 하네스가 읽는 유일한 상시 로드 면이다. 스택 P0 를
#   `.claude/rules/<stack>.md` 참조로만 두면 .claude/ 를 로드하지 않는 하네스에서
#   해당 P0 가 도달 불가가 된다 → 선택한 스택의 P0 만 본문에 삽입한다.
#   전 스택을 인라인하지 않는 이유: Codex 의 instruction 합산 기본 한도는 32KiB
#   (project_doc_max_bytes) 이고 상시 로드 면을 무제한 키우면 context flooding 이 된다.
#   lang 오버레이가 AGENTS.md 를 통째로 덮어쓰므로 반드시 그 뒤에 실행한다.
agents_md="$TARGET/AGENTS.md"
p0_marker='<!-- STACK P0 -->'
if [ -f "$agents_md" ] && grep -qF "$p0_marker" "$agents_md"; then
  for s in "${STACK_ARR[@]:-}"; do
    [ -z "$s" ] && continue
    partial="$(stack_dir "$s")/AGENTS.partial.md"
    if [ "$LANG_OPT" = "en" ] && [ -f "$SRC/presets/lang/en/stacks/$s/AGENTS.partial.md" ]; then
      partial="$SRC/presets/lang/en/stacks/$s/AGENTS.partial.md"
    fi
    [ -f "$partial" ] || { echo "Warning: $partial not found — stack P0 not inlined for '$s'" >&2; continue; }
    tmp="$(mktemp)"
    awk -v partial="$partial" -v marker="$p0_marker" '
      { print }
      index($0, marker) && !ins {
        while ((getline line < partial) > 0) print line
        close(partial); ins = 1
      }
    ' "$agents_md" > "$tmp" && mv "$tmp" "$agents_md"
  done
fi

# 3) 플레이스홀더 치환
#   재설치로 .claude/skills 가 이미 링크면 베이스 스킬이 링크 너머(.agents/skills)에 써진다 —
#   find 는 링크를 따라가지 않으므로 원본 경로도 대상에 넣는다 (#61).
#   처음 설치라면 .agents/skills 에는 사용자 소유 스킬만 있으므로 링크일 때만 넣는다.
subst_roots=("$TARGET/.claude" "$TARGET/AGENTS.md")
for source_dir in "$TARGET/.agents/src/agents" "$TARGET/.agents/src/rules"; do
  [ ! -d "$source_dir" ] || subst_roots+=("$source_dir")
done
if is_ssot_link && [ -d "$TARGET/.agents/skills" ]; then
  subst_roots+=("$TARGET/.agents/skills")
fi
find "${subst_roots[@]}" -type f 2>/dev/null | while IFS= read -r f; do
  substitute_placeholders "$f"
done

# 4) 실행권한
chmod +x "$TARGET/.claude/hooks/"*.sh 2>/dev/null || true
ensure_hook_eol_attributes

# 4.5) 하네스 조정 (#16)
#   전 하네스 공통: 스킬 원본은 .agents/skills(Codex·agy 네이티브), Claude Code 는
#     .claude/skills -> ../.agents/skills 링크로 같은 원본을 읽는다 (#61). 레이아웃이 하네스와
#     무관하게 같으므로 나중에 다른 하네스를 붙여도 재설치가 필요 없다.
#   codex/agy: Claude Code 전용 계층을 제거하되 공통 자료와 git gate 는 유지한다.
#   전 하네스 공통: pre-commit 게이트를 진짜 git hook 으로 배선 (#21).
run_addons sync
skills_to_ssot "$PRE_CLAUDE_SKILLS"
if [ "$CLAUDE_SKILLS_COPY_CREATED" -eq 1 ]; then run_addons record-mirrors; fi
harness_apply_claude
case "$HARNESS" in
  agy)
    type harness_apply_agy >/dev/null 2>&1 && harness_apply_agy
    ;;
  codex)
    type harness_apply_codex >/dev/null 2>&1 && harness_apply_codex
    ;;
  pi)
    type harness_apply_pi >/dev/null 2>&1 && harness_apply_pi
    ;;
  opencode)
    emit_agents opencode
    ;;
  all)
    type harness_apply_agy >/dev/null 2>&1 && harness_apply_agy
    type harness_apply_codex >/dev/null 2>&1 && harness_apply_codex
    type harness_apply_pi >/dev/null 2>&1 && harness_apply_pi
    emit_agents opencode
    ;;
esac
# .claude/settings.json 은 옛 설치의 훅 마이그레이션과 Claude 호환에 사용한다.
if [ "$HARNESS" != "claude" ] && [ "$HARNESS" != "all" ]; then
  echo "== harness=$HARNESS: removing Claude Code-only layers ==" >&2
  rm -rf "$TARGET/.claude/commands" "$TARGET/.claude/workflows"
fi
# git hook 은 하네스와 무관하게 항상 배선한다 (#21) — 비교용 내부 설치는 git 레포가 아니라 건너뛴다.
if [ "$STAGE_MODE" != "1" ]; then
  wire_git_hook
fi

# 4.9) #199: AGENTS.yaml(기계 판독용 짝) + 검증기 scripts/check-agents-yaml.sh.
#   이미 있는 AGENTS.yaml 은 프로젝트 소유라 덮어쓰지 않는다. in-place 면 이 레포 자신의 AGENTS.yaml(#197)을 템플릿으로 바꾼다.
#   검증기는 dok3-agents-yaml 스킬 사본을 그대로 쓴다(수정 금지) — 이미 있으면 보존, 갱신은 --update 소관.
#   in-place 는 self-clean 이 scripts/·skills/ 를 지우므로 검증기를 임시로 빼 두었다가 그 뒤에 넣는다.
VALIDATOR_STASH=""
install_agents_yaml() {
  local tpl="$SRC/presets/agents-yaml/AGENTS.yaml"
  if [ "$LANG_OPT" = "en" ]; then tpl="$SRC/presets/agents-yaml/AGENTS.en.yaml"; fi
  local validator="$SRC/skills/dok3-agents-yaml/scripts/check-agents-yaml.sh"
  if [ -f "$tpl" ] && { [ "$INPLACE" -eq 1 ] || [ ! -e "$TARGET/AGENTS.yaml" ]; }; then
    LC_ALL=C sed -e "s/{{PROJECT_NAME}}/$NAME_SED/g" -e "s/{{TODAY}}/$(date +%Y-%m-%d)/g" "$tpl" > "$TARGET/AGENTS.yaml"
  fi
  [ -f "$validator" ] || return 0
  if [ "$INPLACE" -eq 1 ]; then
    VALIDATOR_STASH="$(mktemp)"
    cp "$validator" "$VALIDATOR_STASH"
  elif [ ! -e "$TARGET/scripts/check-agents-yaml.sh" ]; then
    mkdir -p "$TARGET/scripts"
    cp "$validator" "$TARGET/scripts/check-agents-yaml.sh"
    chmod +x "$TARGET/scripts/check-agents-yaml.sh"
  fi
}
install_agents_yaml

# 5) in-place self-clean (템플릿 흔적 제거)
if [ "$INPLACE" -eq 1 ]; then
  echo "== self-clean: removing bin/ presets/ scripts/ skills/ harnesses/ .claude-plugin/ docs/superpowers/ docs/harness-matrix.json AGENTS.LEEYUDOK.md ==" >&2
  # skills/·harnesses/·.claude-plugin/ 은 이 레포의 스킬·어댑터 원천·마켓플레이스(#82) — 사용자 프로젝트에 남기지 않는다
  rm -rf "${TARGET:?}/bin" "${TARGET:?}/presets" "${TARGET:?}/scripts" "${TARGET:?}/skills" "${TARGET:?}/harnesses" \
    "${TARGET:?}/docs/superpowers" "${TARGET:?}/.claude-plugin"
  # scripts/ 와 harness-matrix.json 은 이 저장소의 유지보수 자산이지 사용자 산출물이 아니다 (#37)
  rm -f "$TARGET/docs/harness-matrix.json"
  # AGENTS.LEEYUDOK.md 는 메인테이너 개인 레이어(#92) — 사용자 프로젝트에 남기지 않는다.
  # 사용자 자신의 AGENTS.<NAME>.md 는 템플릿에 없으므로 건드리지 않는다.
  rm -f "$TARGET/AGENTS.LEEYUDOK.md"
  # #199: 지운 scripts/ 자리에 설치용 검증기만 되돌린다
  if [ -n "$VALIDATOR_STASH" ]; then
    mkdir -p "$TARGET/scripts"
    mv -f "$VALIDATOR_STASH" "$TARGET/scripts/check-agents-yaml.sh"
    chmod 755 "$TARGET/scripts/check-agents-yaml.sh"
  fi
fi


write_state

# #104: 설치 전의 AGENTS.md 가 지금 것과 다르면 백업으로 남긴다(같으면 버린다)
if [ -n "$PRE_AGENTS_MD" ]; then
  if ! cmp -s "$PRE_AGENTS_MD" "$TARGET/AGENTS.md"; then
    echo "Previous AGENTS.md saved to $PRE_AGENTS_MD — restore your project instructions from this backup." >&2
  else
    rm -f "$PRE_AGENTS_MD"
  fi
fi

if [ "$STAGE_MODE" = "1" ]; then
  exit 0
fi

# 설치 요약과 다음 단계 (#105, #106)
n_skills=0
if [ -d "$TARGET/.agents/skills" ]; then
  n_skills="$(find "$TARGET/.agents/skills" -mindepth 2 -maxdepth 2 -name SKILL.md | wc -l | tr -d ' ')"
fi
n_rules="$(find "$TARGET/.claude/rules" -maxdepth 1 -name '*.md' ! -name README.md 2>/dev/null | wc -l | tr -d ' ')"
n_agents="$(find "$TARGET/.claude/agents" -maxdepth 1 -name '*.md' ! -name README.md 2>/dev/null | wc -l | tr -d ' ')"
cat >&2 <<DONE
== Done: agents-scaffold $SCAFFOLD_VERSION installed in $TARGET ==
   AGENTS.md, $n_rules rule file(s), $n_skills skill(s), $n_agents subagent(s), pre-commit gate (.claude/hooks/pre-commit.sh)
Next steps:
  1. Fill in the empty sections of AGENTS.md (project overview, stack, commands).
  2. Check the gate: echo X=1 > .env && git add -f .env && git commit -m test   -> must print "Blocked"
     (then: git rm --cached -q .env && rm .env)
  3. Commit the result: git add AGENTS.md AGENTS.yaml scripts/check-agents-yaml.sh .claude .agents .gitattributes && git commit -m "chore: add agents-scaffold"
Later: --update refreshes it, --uninstall removes it, --dry-run previews either.
DONE
