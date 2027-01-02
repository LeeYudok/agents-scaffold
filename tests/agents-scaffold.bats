#!/usr/bin/env bats
# agents-scaffold.sh 회귀 테스트 (이슈 #12)
#
# 실행: bats tests/agents-scaffold.bats
# 로컬 설치: brew install bats-core (또는 https://github.com/bats-core/bats-core)
#
# 각 테스트는 REPO_ROOT/bin/agents-scaffold.sh 를 BATS_TEST_TMPDIR 안의
# 격리된 타겟에 대해 실행한다. 원본 레포는 절대 건드리지 않는다
# (in-place self-clean 테스트만 예외 — 반드시 레포를 임시 복사한 사본을 대상으로 함).
#
# ⚠️ 알려진 환경 이슈 (이슈 #12 조사 중 발견, bin/agents-scaffold.sh 는 수정하지 않음
#    — #10/#13 병렬 작업 범위): macOS 기본 시스템 bash(/bin/bash, 3.2, set -u 하에서
#    "IFS=',' read -a arr <<< \"\"" 로 만든 빈 배열 참조 시 "unbound variable" 로 죽는
#    구버전 버그 있음) 로 bin/agents-scaffold.sh 를 실행하면 --stack 을 지정하지 않은
#    호출(예: base copy 전용 실행)이 90번째 줄 `for s in "${STACK_ARR[@]}"` 에서
#    실패한다. bash>=4 (CI ubuntu 기본, 또는 `brew install bash` 후 PATH 우선순위 조정)
#    에서는 재현되지 않는다. 이 테스트 스위트는 CI/최신 bash 기준으로 통과하도록
#    작성했다 — 로컬에서 실행 전 `PATH="/opt/homebrew/bin:$PATH"` 로 brew bash 를
#    우선시킬 것. 근본 수정(예: `"${STACK_ARR[@]:-}"` 가드)은 별도 이슈로 보고.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/bin/agents-scaffold.sh"
}

# #104: 실제 설치 산출물과 실패하는 도구를 사용한다. 네트워크·개발 도구 설치는 필요 없다.
@test "reinstall backs up custom AGENTS verbatim and does not duplicate stack gates (#104)" {
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --stack python,bun --lang en --yes
  [ "$status" -eq 0 ]
  printf '\nCustom project instructions\n' >> "$BATS_TEST_TMPDIR/AGENTS.md"
  cp "$BATS_TEST_TMPDIR/AGENTS.md" "$BATS_TEST_TMPDIR/original-agents"
  cp "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" "$BATS_TEST_TMPDIR/original-hook"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Previous AGENTS.md saved"* ]]
  backup="$(find "$BATS_TEST_TMPDIR" -name 'AGENTS.md.bak-*' -type f)"
  [ -n "$backup" ]
  cmp "$backup" "$BATS_TEST_TMPDIR/original-agents"
  cmp "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" "$BATS_TEST_TMPDIR/original-hook"
  [ "$(grep -c '^# agents-scaffold: stack python begin$' "$BATS_TEST_TMPDIR/original-hook")" -eq 1 ]
}

@test "unchanged reinstall leaves no AGENTS backup and recognizes legacy unmarked stack gates (#104)" {
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --stack bun --yes
  [ "$status" -eq 0 ]
  hook="$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  sed '/^# agents-scaffold: stack /d' "$hook" > "$hook.legacy"
  mv "$hook.legacy" "$hook"
  cp "$hook" "$BATS_TEST_TMPDIR/original-hook"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --stack bun --yes
  [ "$status" -eq 0 ]
  cmp "$hook" "$BATS_TEST_TMPDIR/original-hook"
  [ -z "$(find "$BATS_TEST_TMPDIR" -name 'AGENTS.md.bak-*')" ]
}

@test "update retains saved forge stacks language harness and project name without new-file noise (#104)" {
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --forge gitlab --stack python,ops --lang en --harness codex --name 'saved name' --yes
  [ "$status" -eq 0 ]
  [ -f "$BATS_TEST_TMPDIR/.claude/.scaffold.json" ]
  cp "$BATS_TEST_TMPDIR/AGENTS.md" "$BATS_TEST_TMPDIR/original-agents"
  cp "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" "$BATS_TEST_TMPDIR/original-hook"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --update --yes
  [ "$status" -eq 0 ]
  [ -z "$(find "$BATS_TEST_TMPDIR" -name '*.new')" ]
  cmp "$BATS_TEST_TMPDIR/AGENTS.md" "$BATS_TEST_TMPDIR/original-agents"
  cmp "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" "$BATS_TEST_TMPDIR/original-hook"
  [ ! -d "$BATS_TEST_TMPDIR/.claude/commands" ]
  python3 - "$BATS_TEST_TMPDIR/.claude/.scaffold.json" <<'PY'
import json, sys
with open(sys.argv[1]) as source:
    state = json.load(source)
assert (state['forge'], state['stacks'], state['lang'], state['harness'], state['name'], state['personal_skills']) == ('gitlab', 'python,ops', 'en', 'codex', 'saved name', '0')
PY
}

@test "legacy update infers English GitLab multi-stack and all harness choices (#104)" {
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --forge gitlab --stack python,go --lang en --harness all --name legacy --yes
  [ "$status" -eq 0 ]
  rm "$BATS_TEST_TMPDIR/.claude/.scaffold.json"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --update --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"inferring forge=gitlab"*"lang=en harness=all"* ]]
  [ -z "$(find "$BATS_TEST_TMPDIR" -name '*.new')" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/.scaffold.json" ]
}

@test "update recreates missing selected rules and gate and offers explicit language changes (#104)" {
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --forge gitlab --stack python --lang en --yes
  [ "$status" -eq 0 ]
  rm "$BATS_TEST_TMPDIR/.claude/rules/python.md" "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --update --yes
  [ "$status" -eq 0 ]
  cmp "$BATS_TEST_TMPDIR/.claude/rules/python.md" "$REPO_ROOT/presets/lang/en/stacks/python/.agents/src/rules/python.md"
  grep -q 'Python lint + typecheck gate' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --update --lang ko --yes
  [ "$status" -eq 0 ]
  [ -f "$BATS_TEST_TMPDIR/AGENTS.md.new" ]
  grep -q '^## 응답 언어' "$BATS_TEST_TMPDIR/AGENTS.md.new"
  grep -q '^## Response language' "$BATS_TEST_TMPDIR/AGENTS.md"
}

@test "invalid saved choices abort update without touching project files (#104)" {
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]
  cp "$BATS_TEST_TMPDIR/AGENTS.md" "$BATS_TEST_TMPDIR/original-agents"
  printf '{broken json' > "$BATS_TEST_TMPDIR/.claude/.scaffold.json"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --update --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"Invalid scaffold state"* ]]
  cmp "$BATS_TEST_TMPDIR/AGENTS.md" "$BATS_TEST_TMPDIR/original-agents"
  [ -z "$(find "$BATS_TEST_TMPDIR" -name '*.new')" ]
}

python_gate_fixture() {
  mkdir -p "$BATS_TEST_TMPDIR/tools" "$BATS_TEST_TMPDIR/src"
  touch "$BATS_TEST_TMPDIR/src/main.py" "$BATS_TEST_TMPDIR/mypy.ini"
  printf '#!/usr/bin/env bash\nset -euo pipefail\n' > "$BATS_TEST_TMPDIR/gate.sh"
  cat "$REPO_ROOT/presets/stacks/python/.claude/hooks/pre-commit.partial.sh" >> "$BATS_TEST_TMPDIR/gate.sh"
  printf '#!/usr/bin/env bash\necho uv-must-not-run; exit 9\n' > "$BATS_TEST_TMPDIR/tools/uv"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$BATS_TEST_TMPDIR/tools/ruff"
  printf '#!/usr/bin/env bash\necho "mypy: incompatible assignment"; exit 1\n' > "$BATS_TEST_TMPDIR/tools/mypy"
  chmod +x "$BATS_TEST_TMPDIR/tools/"*
}

@test "Python gate blocks mypy errors and preserves diagnostics even when uv is installed (#104)" {
  python_gate_fixture
  run bash -c 'cd "$1" && PATH="$1/tools:$PATH" bash gate.sh' _ "$BATS_TEST_TMPDIR"
  [ "$status" -eq 2 ]
  [[ "$output" == *"mypy: incompatible assignment"* ]]
  [[ "$output" != *"uv-must-not-run"* ]]
}

@test "Python gate shows ruff errors and prefers installed project tools (#104)" {
  python_gate_fixture
  mkdir -p "$BATS_TEST_TMPDIR/.venv/bin"
  printf '#!/usr/bin/env bash\necho "ruff: F821 undefined name"; exit 1\n' > "$BATS_TEST_TMPDIR/.venv/bin/ruff"
  chmod +x "$BATS_TEST_TMPDIR/.venv/bin/ruff"
  run bash -c 'cd "$1" && PATH="$1/tools:$PATH" bash gate.sh' _ "$BATS_TEST_TMPDIR"
  [ "$status" -eq 2 ]
  [[ "$output" == *"ruff: F821 undefined name"* ]]
  [[ "$output" != *"mypy: incompatible assignment"* ]]
}

@test "Python gate checks root files and passes when both tools succeed (#104)" {
  python_gate_fixture
  mv "$BATS_TEST_TMPDIR/src/main.py" "$BATS_TEST_TMPDIR/main.py"
  printf '#!/usr/bin/env bash\necho mypy-ran; exit 0\n' > "$BATS_TEST_TMPDIR/tools/mypy"
  run bash -c 'cd "$1" && PATH="$1/tools:$PATH" bash gate.sh' _ "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"mypy-ran"* ]]
}

@test "Android gate ignores generated Kotlin in build directories but checks source (#104)" {
  mkdir -p "$BATS_TEST_TMPDIR/app/build/generated"
  touch "$BATS_TEST_TMPDIR/app/build/generated/Generated.kt"
  printf '#!/usr/bin/env bash\necho gradle-ran; exit 1\n' > "$BATS_TEST_TMPDIR/gradlew"
  chmod +x "$BATS_TEST_TMPDIR/gradlew"
  run bash -c 'cd "$1" && source "$2"' _ "$BATS_TEST_TMPDIR" "$REPO_ROOT/presets/stacks/android/.claude/hooks/pre-commit.partial.sh"
  [ "$status" -eq 0 ]
  [[ "$output" != *"gradle-ran"* ]]
  mkdir -p "$BATS_TEST_TMPDIR/app/src"
  touch "$BATS_TEST_TMPDIR/app/src/Main.kt"
  run bash -c 'cd "$1" && source "$2"' _ "$BATS_TEST_TMPDIR" "$REPO_ROOT/presets/stacks/android/.claude/hooks/pre-commit.partial.sh"
  [ "$status" -eq 2 ]
  [[ "$output" == *"gradle-ran"* ]]
}

# --- 1) 베이스 복사 ---

# 테스트 이름은 ASCII 로 유지한다 — bats-core 가 비-ASCII(한글) 테스트명에서
# 로케일/CI 환경에 따라 내부 이름 인코딩이 어긋나 "unknown test name" 으로
# 깨지는 사례가 있어(로컬 macOS ko_KR.UTF-8 환경에서 실측 재현) 회피한다.

@test "base copy creates .claude AGENTS.md and no CLAUDE.md/GEMINI.md/.gemini shims (#54, #60)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]
  [ -d "$BATS_TEST_TMPDIR/.claude" ]
  [ -f "$BATS_TEST_TMPDIR/AGENTS.md" ]
  # #54: CLAUDE.md 가 있으면 Claude Code 가 AGENTS.md 를 건너뛰므로 셤을 만들지 않는다
  [ ! -e "$BATS_TEST_TMPDIR/CLAUDE.md" ]
  [ ! -e "$BATS_TEST_TMPDIR/GEMINI.md" ]
  # #60: agy 가 AGENTS.md 를 네이티브로 읽으므로 Gemini CLI 용 context.fileName 셤도 두지 않는다
  [ ! -e "$BATS_TEST_TMPDIR/.gemini" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/skills/dok3-handoff/SKILL.md" ]
}

# --- 2) 스택 1개 머지 ---

@test "one stack (bun) merge: rules copied + partial inserted right after marker" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack bun --yes
  [ "$status" -eq 0 ]
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/bun.md" ]

  hook="$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  [ -f "$hook" ]

  marker_line="$(grep -n '# --- STACK CHECKS' "$hook" | head -1 | cut -d: -f1)"
  [ -n "$marker_line" ]
  next_line="$((marker_line + 2))"
  next_content="$(sed -n "${next_line}p" "$hook")"
  # bun partial 의 첫 줄(주석 헤더)이 마커 바로 다음 줄이어야 함
  first_partial_line="$(head -1 "$REPO_ROOT/presets/stacks/bun/.claude/hooks/pre-commit.partial.sh")"
  [ "$next_content" = "$first_partial_line" ]
}

# --- 3) 스택 2개 머지 (#6 회귀) ---

@test "two stacks (bun,python) merge: both gates exist before exit 0 (#6 regression)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack bun,python --yes
  [ "$status" -eq 0 ]

  hook="$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  [ -f "$hook" ]

  exit0_line="$(grep -n '^exit 0$' "$hook" | tail -1 | cut -d: -f1)"
  [ -n "$exit0_line" ]

  bun_line="$(grep -n 'bun (TypeScript) typecheck gate' "$hook" | head -1 | cut -d: -f1)"
  python_line="$(grep -n 'Python lint + typecheck gate' "$hook" | head -1 | cut -d: -f1)"

  [ -n "$bun_line" ]
  [ -n "$python_line" ]
  [ "$bun_line" -lt "$exit0_line" ]
  [ "$python_line" -lt "$exit0_line" ]

  # 두 partial 모두 exit 2 (차단) 만 쓰고 exit 0 으로 훅을 조기 종료하지 않는지 확인
  # (partial 자체는 exit 0 을 포함하지 않아야 함 — #6 재발 방지)
  ! grep -q '^exit 0$' "$REPO_ROOT/presets/stacks/bun/.claude/hooks/pre-commit.partial.sh" || false
  ! grep -q '^exit 0$' "$REPO_ROOT/presets/stacks/python/.claude/hooks/pre-commit.partial.sh" || false
}

# --- 4) 마커 없는 커스텀 base -> append fallback ---

@test "custom base without marker: partial appended at end (fallback)" {
  mkdir -p "$BATS_TEST_TMPDIR/.claude/hooks"
  cat > "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" <<'EOF'
#!/usr/bin/env bash
# 커스텀 base — STACK CHECKS 마커 없음
set -euo pipefail
echo "custom pre-commit"
exit 0
EOF

  # cp -R "$SRC/.claude" "$TARGET/.claude" 는 대상 .claude 가 이미 있으면
  # 그 안에 중첩(target/.claude/.claude/...)되므로, 스택 머지 단계가 참조하는
  # target/.claude/hooks/pre-commit.sh 는 위에서 만든 커스텀 파일 그대로 남는다.
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack bun --yes
  [ "$status" -eq 0 ]

  hook="$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  [ -f "$hook" ]
  # 마커가 여전히 없고, bun 게이트 헤더가 파일에 존재(append 됨)
  ! grep -qF '# --- STACK CHECKS' "$hook" || false
  grep -q 'bun (TypeScript) typecheck gate' "$hook"
  # append 이므로 커스텀 원본 내용도 그대로 유지
  grep -q 'custom pre-commit' "$hook"
}

# --- 5) {{PROJECT_NAME}} 치환 ---

@test "PROJECT_NAME placeholder substitution via --name, no .bak left" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --name my-cool-project --yes
  [ "$status" -eq 0 ]

  grep -q 'my-cool-project' "$BATS_TEST_TMPDIR/AGENTS.md"
  ! grep -q '{{PROJECT_NAME}}' "$BATS_TEST_TMPDIR/AGENTS.md" || false

  # .bak 파일이 하나도 남지 않아야 함
  bak_count="$(find "$BATS_TEST_TMPDIR" -name '*.bak' | wc -l | tr -d ' ')"
  [ "$bak_count" -eq 0 ]
}

@test "--name with sed metacharacters (& / \\) substitutes literally (#32)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --name 'foo&bar/baz\qux' --yes
  [ "$status" -eq 0 ]

  grep -qF 'foo&bar/baz\qux' "$BATS_TEST_TMPDIR/AGENTS.md"
  ! grep -q '{{PROJECT_NAME}}' "$BATS_TEST_TMPDIR/AGENTS.md" || false
  # '&' 가 매치 원문({{PROJECT_NAME}})으로 재확장되지 않아야 함
  ! grep -qF 'foo{{PROJECT_NAME}}bar' "$BATS_TEST_TMPDIR/AGENTS.md" || false
}

# --- 6) 알 수 없는 스택 ---

@test "unknown stack is an error that lists the available stacks and installs nothing (#106)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack totally-unknown-stack --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown stack 'totally-unknown-stack'"* ]]
  [[ "$output" == *"Available:"*"nextjs"* ]]
  # 오타가 "설치 성공"으로 끝나면 게이트 없이 쓰게 된다 — 아무것도 깔지 않는다
  [ ! -e "$BATS_TEST_TMPDIR/.claude" ]
  [ ! -e "$BATS_TEST_TMPDIR/AGENTS.md" ]
}

# --- 7) --yes 비대화 모드 ---

@test "--yes non-interactive mode succeeds without stdin prompt" {
  run bash -c "\"$SCRIPT\" \"$BATS_TEST_TMPDIR\" --yes < /dev/null"
  [ "$status" -eq 0 ]
  [[ "$output" != *"stack>"* ]]
  [ -d "$BATS_TEST_TMPDIR/.claude" ]
}

# --- 8) in-place self-clean ---

@test "harness matrix manifest passes its own checker (#37)" {
  run python3 "$REPO_ROOT/scripts/dev/check-harness-matrix.py"
  [ "$status" -eq 0 ]
}

@test "harness matrix checker actually fails an expired full tier (#37)" {
  # 게이트가 실제로 막는지 확인한다 — 통과만 보면 무용지물인 검사기를 못 잡는다.
  run python3 "$REPO_ROOT/scripts/dev/check-harness-matrix.py" --today 2099-01-01
  [ "$status" -eq 1 ]
  [[ "$output" == *"tier=full"* ]]
}

@test "in-place self-clean removes bin presets docs/superpowers (run against repo copy)" {
  copy="$BATS_TEST_TMPDIR/repo-copy"
  cp -R "$REPO_ROOT" "$copy"

  # 원본 레포는 훼손되지 않아야 하므로 사본 경로로만 실행
  run "$copy/bin/agents-scaffold.sh" "$copy" --yes
  [ "$status" -eq 0 ]

  [ ! -d "$copy/bin" ]
  [ ! -d "$copy/presets" ]
  [ ! -d "$copy/docs/superpowers" ]
  [ ! -e "$copy/skills" ] && [ ! -e "$copy/harnesses" ] && [ ! -e "$copy/.claude-plugin" ]   # #82: 스킬 마켓플레이스는 이 레포 것
  [ ! -e "$copy/AGENTS.LEEYUDOK.md" ]   # #92: 메인테이너 개인 레이어는 사용자 프로젝트에 남기지 않는다
  [ -x "$copy/.claude/scripts/personal-layer.sh" ]   # #92: 레이어 스크립트는 산출물에 남는다
  # #61: in-place install also moves the template's skills to the .agents/skills source
  [ -L "$copy/.claude/skills" ]
  [ -f "$copy/.agents/skills/dok3-review/SKILL.md" ]
  # #80: the template repo's own memory is removed and the index becomes the install template
  [ "$(find "$copy/.claude/memory" -maxdepth 1 -name '[pfr]*_*.md' | wc -l | tr -d ' ')" -eq 0 ]
  [ ! -e "$copy/.claude/memory/MEMORY.template.md" ]
  cmp -s "$copy/.claude/memory/MEMORY.md" "$REPO_ROOT/.claude/memory/MEMORY.template.md"

  # 원본은 그대로 존재해야 함
  [ -d "$REPO_ROOT/bin" ]
  [ -d "$REPO_ROOT/presets" ]
  [ -d "$REPO_ROOT/harnesses" ]
  [ -d "$REPO_ROOT/docs/superpowers" ]
}

# --- 9) 실행권한 ---

@test "hooks/*.sh get executable permission" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack bun --yes
  [ "$status" -eq 0 ]

  for f in "$BATS_TEST_TMPDIR/.claude/hooks/"*.sh; do
    [ -x "$f" ]
  done
}

# --- 10) --lang en / ko / invalid (이슈 #22, #36 반전: 베이스=한국어, en=오버레이) ---
#
# fixture 사본으로 오버레이 동작 자체만 검증한다 (실콘텐츠와 독립).

@test "--lang en overlays presets/lang/en/base onto target (fixture)" {
  copy="$BATS_TEST_TMPDIR/repo-copy-lang-en"
  cp -R "$REPO_ROOT" "$copy"

  mkdir -p "$copy/presets/lang/en/base/.agents/src/rules"
  echo "ENGLISH DUMMY COMMON RULES" > "$copy/presets/lang/en/base/.agents/src/rules/common.md"

  target="$BATS_TEST_TMPDIR/lang-en-target"
  mkdir -p "$target"
  run "$copy/bin/agents-scaffold.sh" "$target" --lang en --yes
  [ "$status" -eq 0 ]

  [ -f "$target/.claude/rules/common.md" ]
  grep -q "ENGLISH DUMMY COMMON RULES" "$target/.claude/rules/common.md"
  [ -f "$target/.claude/skills/example-skill/SKILL.md" ]
  [ ! -e "$target/.claude/skills/search-first" ]
}

@test "--lang ko (default) does not apply lang-en overlay (fixture)" {
  copy="$BATS_TEST_TMPDIR/repo-copy-lang-default"
  cp -R "$REPO_ROOT" "$copy"

  mkdir -p "$copy/presets/lang/en/base/.agents/src/rules"
  echo "ENGLISH DUMMY COMMON RULES" > "$copy/presets/lang/en/base/.agents/src/rules/common.md"

  target="$BATS_TEST_TMPDIR/lang-default-target"
  mkdir -p "$target"
  run "$copy/bin/agents-scaffold.sh" "$target" --yes
  [ "$status" -eq 0 ]

  [ -f "$target/.claude/rules/common.md" ]
  ! grep -q "ENGLISH DUMMY COMMON RULES" "$target/.claude/rules/common.md" || false
}

@test "--lang fr is rejected with exit 1" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --lang fr --yes
  [ "$status" -eq 1 ]
}

# --- 11) ported assets (issue #24) ---

@test "base copy includes ported skills, workflows, scripts, commands, rules" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]

  [ -f "$BATS_TEST_TMPDIR/.claude/skills/dok3-memory-factcheck/SKILL.md" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/skills/dok3-security-precheck/SKILL.md" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/skills/dok3-docs-sync/SKILL.md" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/skills/example-skill/SKILL.md" ]
  [ ! -e "$BATS_TEST_TMPDIR/.claude/skills/search-first" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/workflows/README.md" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/workflows/rules-audit.js" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/scripts/knowledge_graph.py" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/commands/knowledge-graph.md" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/security.md" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/testing.md" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/data.md" ]
}

@test "PROJECT_NAME is substituted inside workflow js and script py" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --name graphproj --yes
  [ "$status" -eq 0 ]

  # dok3-* 스킬은 자기 템플릿 자리표시자로 {{PROJECT_NAME}} 을 쓰므로 치환 대상이 아니다(#78)
  [ -z "$(grep -rl --exclude-dir='dok3-*' '{{PROJECT_NAME}}' "$BATS_TEST_TMPDIR/.claude" "$BATS_TEST_TMPDIR/.agents" 2>/dev/null)" ]
  grep -q 'graphproj' "$BATS_TEST_TMPDIR/.claude/scripts/knowledge_graph.py"
  grep -q 'graphproj' "$BATS_TEST_TMPDIR/.claude/workflows/rules-audit.js"
}

@test "dok3-docs-sync skill ships in both languages (#29)" {
  t="$BATS_TEST_TMPDIR/dsko"
  mkdir -p "$t"
  run bash "$SCRIPT" "$t" --forge github --name ds-ko --yes
  [ "$status" -eq 0 ]
  grep -q '^name: dok3-docs-sync$' "$t/.claude/skills/dok3-docs-sync/SKILL.md"
  grep -q '다국어' "$t/.claude/skills/dok3-docs-sync/SKILL.md"

  t2="$BATS_TEST_TMPDIR/dsen"
  mkdir -p "$t2"
  run bash "$SCRIPT" "$t2" --forge github --lang en --name ds-en --yes
  [ "$status" -eq 0 ]
  grep -q '^name: dok3-docs-sync$' "$t2/.claude/skills/dok3-docs-sync/SKILL.md"
  grep -q 'parallel-language' "$t2/.claude/skills/dok3-docs-sync/SKILL.md"
}

@test "--lang en overlays ported files with real English content" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --lang en --yes
  [ "$status" -eq 0 ]

  # en overlay must differ from the Korean base file
  ! diff -q "$REPO_ROOT/.claude/skills/dok3-memory-factcheck/SKILL.md" \
      "$BATS_TEST_TMPDIR/.claude/skills/dok3-memory-factcheck/SKILL.md" >/dev/null || false
  ! diff -q "$REPO_ROOT/.claude/workflows/rules-audit.js" \
      "$BATS_TEST_TMPDIR/.claude/workflows/rules-audit.js" >/dev/null || false
  ! diff -q "$REPO_ROOT/.claude/skills/dok3-grill-me/SKILL.md" \
      "$BATS_TEST_TMPDIR/.claude/skills/dok3-grill-me/SKILL.md" >/dev/null || false
  # knowledge_graph.py is a code file — never overlaid (no en counterpart may exist)
  [ ! -f "$REPO_ROOT/presets/lang/en/base/.claude/scripts/knowledge_graph.py" ]
}

# --- 12) knowledge-graph link gate (issue #24) ---
# Forces every relative link in AGENTS.md / rules/README / SKILL.md files to
# resolve on a freshly bootstrapped target, in both languages.

@test "knowledge_graph.py --check exits 0 on a fresh en scaffold" {
  command -v python3 >/dev/null || skip "python3 not installed"
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --name scratch --lang en --yes
  [ "$status" -eq 0 ]

  run python3 "$BATS_TEST_TMPDIR/.claude/scripts/knowledge_graph.py" --check
  [ "$status" -eq 0 ]
}

@test "knowledge_graph.py --check exits 0 on a fresh ko (default) scaffold" {
  command -v python3 >/dev/null || skip "python3 not installed"
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --name scratch --yes
  [ "$status" -eq 0 ]

  run python3 "$BATS_TEST_TMPDIR/.claude/scripts/knowledge_graph.py" --check
  [ "$status" -eq 0 ]
}

# --- publish-github.sh (#26) ---
# The publish script must produce a fresh-history tree without internal-only
# files (.gitlab-ci.yml) and abort when internal references remain.

# Copies the current working tree (tracked state) into an isolated scratch repo
# committed as main, so the script under test never touches the real repo.
setup_publish_repo() {
  PUB_REPO="$BATS_TEST_TMPDIR/pubrepo"
  mkdir -p "$PUB_REPO"
  (cd "$REPO_ROOT" && tar -cf - --exclude='.git' --exclude='./.git' .) | tar -xf - -C "$PUB_REPO"
  git -C "$PUB_REPO" init -q -b main
  git -C "$PUB_REPO" -c user.name=test -c user.email=test@example.com add -A
  git -C "$PUB_REPO" -c user.name=test -c user.email=test@example.com commit -qm init
}

@test "publish-github.sh: publish tree drops internal-only files, guard passes" {
  [ -f "$REPO_ROOT/scripts/publish-github.sh" ] || skip "internal-only script, absent from the public tree"
  setup_publish_repo
  cd "$PUB_REPO"

  # 개발자 셸의 PUBLISH_* export 에 영향받지 않게 격리(#39)
  run env -u PUBLISH_NAME -u PUBLISH_EMAIL bash scripts/publish-github.sh
  [ "$status" -eq 0 ]

  # main keeps internal-only files; publish/github must not contain them (#39: 가드 스크립트 자신 포함)
  git cat-file -e main:.gitlab-ci.yml
  git cat-file -e main:scripts/publish-github.sh
  run git ls-tree -r --name-only publish/github
  [ "$status" -eq 0 ]
  [[ "$output" != *".gitlab-ci.yml"* ]]
  [[ "$output" != *"publish-github.sh"* ]]

  # fresh history: single parentless commit (%p 가 비어 있어야 함)
  run git log publish/github --format='%ae %p'
  [ "$status" -eq 0 ]
  [[ "$output" == *"@users.noreply.github.com"* ]]
  [[ "$output" != *" "?*[0-9a-f]* ]] || [ "$(git rev-list --count publish/github)" -eq 1 ]

  # author/committer name uses the public handle, not an internal one (#34)
  run git log publish/github --format='%an %cn'
  [ "$status" -eq 0 ]
  [ "$output" = "leeyudok leeyudok" ]
}

@test "publish-github.sh: guard aborts when an internal reference remains" {
  [ -f "$REPO_ROOT/scripts/publish-github.sh" ] || skip "internal-only script, absent from the public tree"
  setup_publish_repo
  cd "$PUB_REPO"

  # split so this test file itself never contains the literal internal string
  echo "internal host: dok""sam" > leak.txt
  git -c user.name=test -c user.email=test@example.com add leak.txt
  git -c user.name=test -c user.email=test@example.com commit -qm leak

  run bash scripts/publish-github.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"leak.txt"* ]]
}

@test "publish-github.sh: guard catches private/public IP ranges (#39)" {
  [ -f "$REPO_ROOT/scripts/publish-github.sh" ] || skip "internal-only script, absent from the public tree"
  setup_publish_repo
  cd "$PUB_REPO"

  # 이 테스트 파일 자체가 가드에 걸리지 않게 IP 를 조립식으로 생성
  printf 'db host: 10.%s\n' '1.2.3' > ipleak.txt
  git -c user.name=test -c user.email=test@example.com add ipleak.txt
  git -c user.name=test -c user.email=test@example.com commit -qm ipleak

  run bash scripts/publish-github.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"ipleak.txt"* ]]
}

# --- 14) forge preset merge (#33) ---

@test "--forge github merges GitHub forge.md rule" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --forge github --yes
  [ "$status" -eq 0 ]
  grep -q 'Forge 워크플로 — GitHub' "$BATS_TEST_TMPDIR/.claude/rules/forge.md"
}

@test "--forge gitlab merges GitLab forge.md rule and commands" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --forge gitlab --yes
  [ "$status" -eq 0 ]
  grep -q 'Forge 워크플로 — GitLab' "$BATS_TEST_TMPDIR/.claude/rules/forge.md"
  # forge-gitlab preset also overrides the sdlc-cycle/fix-issue commands
  diff -q "$REPO_ROOT/presets/forge/gitlab/.claude/commands/fix-issue.md" \
      "$BATS_TEST_TMPDIR/.claude/commands/fix-issue.md"
}

@test "--forge gitlab --lang en applies English forge overlay" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --forge gitlab --lang en --yes
  [ "$status" -eq 0 ]
  # en overlay must differ from the Korean forge preset file
  ! diff -q "$REPO_ROOT/presets/forge/gitlab/.agents/src/rules/forge.md" \
      "$BATS_TEST_TMPDIR/.claude/rules/forge.md" >/dev/null || false
}

@test "unknown --forge is rejected with exit 1" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --forge bitbucket --yes
  [ "$status" -eq 1 ]
}

# --- 15) --update mode (#33, mechanics from issue #13) ---

@test "--update re-adds deleted base file, stages .new for local edits, leaves an unchanged pre-commit.sh" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]

  # simulate drift: base file deleted + base file locally edited
  rm "$BATS_TEST_TMPDIR/.claude/rules/security.md" "$BATS_TEST_TMPDIR/.agents/src/rules/security.md"
  echo "local customization" >> "$BATS_TEST_TMPDIR/.agents/src/rules/data.md"

  run "$SCRIPT" "$BATS_TEST_TMPDIR" --update --yes
  [ "$status" -eq 0 ]

  # deleted file re-added
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/security.md" ]
  [[ "$output" == *"+ .agents/src/rules/security.md"* ]]

  # locally-edited file untouched, refreshed copy staged as .new
  grep -q 'local customization' "$BATS_TEST_TMPDIR/.claude/rules/data.md"
  [ -f "$BATS_TEST_TMPDIR/.agents/src/rules/data.md.new" ]
  ! grep -q 'local customization' "$BATS_TEST_TMPDIR/.agents/src/rules/data.md.new" || false

  # pre-commit.sh is compared against the same stack selection, so an untouched one is unchanged (#104)
  [ ! -f "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh.new" ]
}

@test "--update migrates legacy definitions, preserves edits, and rebuilds adapter copies (#201)" {
  t="$BATS_TEST_TMPDIR"
  run "$SCRIPT" "$t" --harness all --stack python --yes
  [ "$status" -eq 0 ]
  rm -r "$t/.agents/src/agents" "$t/.agents/src/rules"
  rm "$t/.claude/.scaffold-definitions"
  printf '\nlocal rule\n' >> "$t/.claude/rules/python.md"
  printf '\nlocal agent\n' >> "$t/.claude/agents/code-reviewer.md"
  cp "$t/.claude/rules/python.md" "$t/legacy-rule"
  cp "$t/.claude/agents/code-reviewer.md" "$t/legacy-agent"
  sed -i.bak 's|.agents/src/agents|.claude/agents|' "$t/.codex/agents/code-reviewer.toml"
  printf '# local generated edit\n' >> "$t/.codex/agents/code-reviewer.toml"
  cp "$t/.codex/agents/code-reviewer.toml" "$t/legacy-toml"

  run "$SCRIPT" "$t" --update --dry-run
  [ "$status" -eq 0 ]
  [ ! -e "$t/.agents/src/rules" ]
  [ ! -e "$t/.agents/src/agents" ]

  run "$SCRIPT" "$t" --update
  [ "$status" -eq 0 ]
  cmp "$t/legacy-rule" "$t/.agents/src/rules/python.md"
  cmp "$t/legacy-agent" "$t/.agents/src/agents/code-reviewer.md"
  cmp "$t/legacy-agent" "$t/.claude/agents/code-reviewer.md"
  [ -e "$t/.agents/src/rules/python.md.new" ]
  [ -e "$t/.agents/src/agents/code-reviewer.md.new" ]
  grep -qx 'local rule' "$t/.agents/rules/python.md"
  grep -qx 'local agent' "$t/.codex/agents/code-reviewer.toml"
  cmp "$t/legacy-toml" "$t/.codex/agents/"code-reviewer.toml.bak-*
  run "$SCRIPT" "$t" --update
  [ "$status" -eq 0 ]
  cmp "$t/legacy-toml" "$t/.codex/agents/"code-reviewer.toml.bak-*
}

@test "--update leaves placeholder-free identical files unchanged (no .new spam)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --update --yes
  [ "$status" -eq 0 ]
  # no-op 업데이트는 .new 를 만들지 않아야 한다 — 플레이스홀더 든 파일 포함(#39).
  # #104: 설치 때의 선택을 재현해 비교하므로 forge 프리셋이 바꾼 commands/ 도 예외가 아니다.
  [ ! -f "$BATS_TEST_TMPDIR/.claude/rules/security.md.new" ]
  [ ! -f "$BATS_TEST_TMPDIR/AGENTS.md.new" ]
  stray="$(find "$BATS_TEST_TMPDIR" -name '*.new' | wc -l | tr -d ' ')"
  [ "$stray" -eq 0 ]
}

# --- 16) preset partial invariant (#33) ---
# PRESET_SPEC.md mandates: a pre-commit.partial.sh must never call `exit 0`
# (it is spliced mid-hook; exit 0 would skip every later stack's gate — issue #6).

@test "no duplicate scaffold entry point at repo root (#35)" {
  # PR #22 가 루트에 bin/agents-scaffold.sh 의 축약 재구현을 심었고, 그 스크립트는
  # .claude/settings.json 을 스텁으로 truncate 해 deny 규칙과 훅 바인딩을 파괴했다.
  # 진입점은 bin/ 하나뿐이어야 한다.
  [ ! -e "$REPO_ROOT/agents-scaffold.sh" ]
  [ ! -e "$REPO_ROOT/hooks/pre-commit.sh" ]
  [ -x "$REPO_ROOT/bin/agents-scaffold.sh" ]
}

@test "scaffold never truncates an existing .claude/settings.json (#35)" {
  t="$BATS_TEST_TMPDIR/keepsettings"
  mkdir -p "$t/.claude"
  printf '%s\n' '{"permissions":{"deny":["MYRULE"]},"hooks":{}}' > "$t/.claude/settings.json"
  run bash "$SCRIPT" "$t" --forge github --name keep --yes
  [ "$status" -eq 0 ]
  grep -q 'MYRULE' "$t/.claude/settings.json"
}

@test "no pre-commit.partial.sh in any preset contains exit 0" {
  local found=0 p
  while IFS= read -r p; do
    if grep -vE '^[[:space:]]*#' "$p" | grep -nE '(^|[^[:alnum:]_])exit[[:space:]]+0([^0-9]|$)'; then
      echo "exit 0 found in: $p"
      found=1
    fi
  done < <(find "$REPO_ROOT/presets" -name 'pre-commit.partial.sh')
  [ "$found" -eq 0 ]
}

# --- 17) 바이너리 내성 (#37) ---
# 유닛테스트 실행 등이 .claude 트리에 __pycache__(.pyc)를 남겨도 스캐폴드가
# 죽지 않아야 한다 (macOS sed illegal byte sequence 회귀).

@test "scaffold survives .pyc binary inside base .claude tree" {
  copy="$BATS_TEST_TMPDIR/repo-copy-pyc"
  cp -R "$REPO_ROOT" "$copy"
  mkdir -p "$copy/.claude/scripts/__pycache__"
  printf '\x00\x01\x02\xff\xfe' > "$copy/.claude/scripts/__pycache__/x.cpython-313.pyc"

  target="$BATS_TEST_TMPDIR/pyc-target"
  mkdir -p "$target"
  run "$copy/bin/agents-scaffold.sh" "$target" --yes
  [ "$status" -eq 0 ]
  grep -q 'pyc-target' "$target/AGENTS.md"
  # untracked 바이너리는 아예 복사되지 않아야 한다(#39 git ls-files 기반 복사)
  [ ! -e "$target/.claude/scripts/__pycache__" ]
}

# --- 18) javaweb 프리셋 (#38) ---

@test "javaweb stack merges rules and splices partial after marker" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack javaweb --yes
  [ "$status" -eq 0 ]
  grep -q 'Java + JSP' "$BATS_TEST_TMPDIR/.claude/rules/javaweb.md"
  ! grep -q '{{JAVA_VERSION}}' "$BATS_TEST_TMPDIR/.claude/rules/javaweb.md" || false
  grep -q 'javaweb' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  # 파셜이 마커 뒤, 베이스 exit 0 앞에 삽입됐는지
  marker_line="$(grep -n 'STACK CHECKS' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" | head -1 | cut -d: -f1)"
  javaweb_line="$(grep -n 'javaweb: maven compile' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" | head -1 | cut -d: -f1)"
  [ "$javaweb_line" -gt "$marker_line" ]
}

@test "javaweb JSP gate blocks newly added scriptlets, allows EL/JSTL (#40)" {
  target="$BATS_TEST_TMPDIR/jspgate"
  mkdir -p "$target"
  run "$SCRIPT" "$target" --stack javaweb --yes
  [ "$status" -eq 0 ]

  cd "$target"
  git init -q -b main
  git config user.name t; git config user.email t@e.c

  # EL/JSTL + 지시자/주석만 있는 JSP → 통과
  mkdir -p src/main/webapp
  cat > src/main/webapp/ok.jsp <<'JSP'
<%@ page pageEncoding="UTF-8" %>
<%-- comment --%>
<c:out value="${user.name}"/>
JSP
  git add src/main/webapp/ok.jsp
  run bash .claude/hooks/pre-commit.sh
  [ "$status" -eq 0 ]

  # 신규 스크립틀릿 추가 → exit 2 차단
  cat > src/main/webapp/bad.jsp <<'JSP'
<% String id = request.getParameter("id"); %>
JSP
  git add src/main/webapp/bad.jsp
  run bash .claude/hooks/pre-commit.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"scriptlet"* ]]
}

# --- 9) harness (#16) ---

@test "harness codex installs native skills, drops Claude-only layers, wires git hook (#50)" {
  t="$BATS_TEST_TMPDIR/codex"
  mkdir -p "$t"
  git -C "$t" init -q
  mkdir -p "$t/.agents/skills/dok3-status"
  echo 'user-owned codex skill' > "$t/.agents/skills/dok3-status/SKILL.md"
  run bash "$SCRIPT" "$t" --forge github --stack go --harness codex --name codex-app --yes
  [ "$status" -eq 0 ]
  # kept: shared layers + Codex-native repository skills
  [ -f "$t/AGENTS.md" ]
  [ -f "$t/.claude/rules/go.md" ]
  [ -f "$t/.agents/skills/dok3-review/SKILL.md" ]
  grep -q 'user-owned codex skill' "$t/.agents/skills/dok3-status/SKILL.md"
  [ -f "$t/.claude/hooks/pre-commit.sh" ]
  # dropped: Claude Code-only layers
  # #65: settings.json is the hook adapter source — kept
  [ -f "$t/.claude/settings.json" ]
  # #64: Claude Markdown is generated for compatibility — kept, and generated as Codex TOML
  [ -f "$t/.claude/agents/code-reviewer.md" ]
  [ -f "$t/.codex/agents/code-reviewer.toml" ]
  [ ! -d "$t/.claude/commands" ]
  # #61: .claude/skills is a symlink to the single source .agents/skills — the user-owned skill wins
  [ -L "$t/.claude/skills" ]
  grep -q 'user-owned codex skill' "$t/.claude/skills/dok3-status/SKILL.md"
  [ ! -d "$t/.claude/workflows" ]
  [ ! -e "$t/CLAUDE.md" ]
  [ ! -e "$t/GEMINI.md" ]
  [ ! -e "$t/.gemini" ]
  # git hook wired and executable, chains the gate
  [ -x "$t/.git/hooks/pre-commit" ]
  grep -q 'pre-commit.sh' "$t/.git/hooks/pre-commit"
  # the wired gate actually blocks a staged .env
  cd "$t"
  echo 'X=1' > .env
  git add -f .env
  run bash .git/hooks/pre-commit
  [ "$status" -eq 2 ]
}

@test "harness agy matches the codex layout: AGENTS.md + .agents/skills, no Claude-only layers (#60)" {
  t="$BATS_TEST_TMPDIR/agymode"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --stack python --harness agy --name agy-app --yes
  [ "$status" -eq 0 ]
  [ -f "$t/AGENTS.md" ]
  [ -f "$t/.agents/skills/dok3-review/SKILL.md" ]
  [ -f "$t/.claude/rules/python.md" ]
  # #65: settings.json is the hook adapter source — kept
  [ -f "$t/.claude/settings.json" ]
  # #64: Claude Markdown is generated for compatibility — kept, and generated for agy
  [ -f "$t/.claude/agents/code-reviewer.md" ]
  [ -f "$t/.agents/agents/code-reviewer.md" ]
  [ ! -d "$t/.claude/commands" ]
  [ ! -d "$t/.claude/workflows" ]
  [ ! -e "$t/.gemini" ]
  [ ! -e "$t/GEMINI.md" ]
  [ -x "$t/.git/hooks/pre-commit" ]
}

@test "skills live once in .agents/skills; .claude/skills is a symlink to it (#61)" {
  t="$BATS_TEST_TMPDIR/ssot"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --name ssot-app --yes
  [ "$status" -eq 0 ]
  [ -L "$t/.claude/skills" ]
  [ "$(readlink "$t/.claude/skills")" = "../.agents/skills" ]
  [ -d "$t/.agents/skills" ]
  [ ! -L "$t/.agents/skills" ]
  [ -f "$t/.agents/skills/dok3-handoff/SKILL.md" ]
  [ -f "$t/.claude/skills/dok3-handoff/SKILL.md" ]
  # placeholders are substituted in the source (bats ignores a bare `! cmd`, so assert on status)
  run grep -rl --exclude-dir='dok3-*' '{{PROJECT_NAME}}' "$t/.agents/skills"
  [ "$status" -eq 1 ]
  # the gate accepts the symlink layout
  cd "$t"
  run bash .git/hooks/pre-commit
  [ "$status" -eq 0 ]
  # re-running the installer keeps the link, makes no backup, and substitutes a base skill
  # it re-adds through the link (find does not follow the link on its own)
  rm "$t/.agents/skills/dok3-review/SKILL.md"
  run bash "$SCRIPT" "$t" --forge github --name ssot-app --yes
  [ "$status" -eq 0 ]
  [ -L "$t/.claude/skills" ]
  [ -z "$(ls -d "$t"/.claude/skills.pre-ssot-* 2>/dev/null)" ]
  [ -f "$t/.agents/skills/dok3-review/SKILL.md" ]
  run grep -l '{{PROJECT_NAME}}' "$t/.agents/skills/dok3-review/SKILL.md"
  [ "$status" -eq 1 ]
}

@test "AGENTS_SCAFFOLD_NO_SYMLINK=1 falls back to a copy; gate blocks a drifted copy (#61)" {
  t="$BATS_TEST_TMPDIR/copymode"
  mkdir -p "$t"
  git -C "$t" init -q
  run env AGENTS_SCAFFOLD_NO_SYMLINK=1 bash "$SCRIPT" "$t" --forge github --name copy-app --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"symlink unavailable"* ]]
  [ -d "$t/.claude/skills" ]
  [ ! -L "$t/.claude/skills" ]
  diff -rq "$t/.agents/skills" "$t/.claude/skills"
  cd "$t"
  git add .agents/skills .claude/skills
  run bash .git/hooks/pre-commit
  [ "$status" -eq 0 ]
  # untracked caches in the copy do not block — the gate compares the index, not the working tree
  mkdir -p .claude/skills/dok3-review/__pycache__
  echo 'x' > .claude/skills/dok3-review/__pycache__/m.pyc
  run bash .git/hooks/pre-commit
  [ "$status" -eq 0 ]
  # a staged drift in the copy blocks
  echo 'drift' >> .claude/skills/dok3-handoff/SKILL.md
  git add .claude/skills/dok3-handoff/SKILL.md
  run bash .git/hooks/pre-commit
  [ "$status" -eq 2 ]
  [[ "$output" == *"differs from its source .agents/skills"* ]]
}

@test "pre-existing .claude/skills: unique skills migrate, a conflicting copy is backed up (#61)" {
  t="$BATS_TEST_TMPDIR/premig"
  mkdir -p "$t/.claude/skills/my-skill" "$t/.claude/skills/dok3-status" "$t/.agents/skills/dok3-status"
  git -C "$t" init -q
  echo 'mine' > "$t/.claude/skills/my-skill/SKILL.md"
  echo 'claude status' > "$t/.claude/skills/dok3-status/SKILL.md"
  echo 'agents status' > "$t/.agents/skills/dok3-status/SKILL.md"
  run bash "$SCRIPT" "$t" --forge github --name premig-app --yes
  [ "$status" -eq 0 ]
  [ -L "$t/.claude/skills" ]
  grep -q 'mine' "$t/.agents/skills/my-skill/SKILL.md"
  grep -q 'agents status' "$t/.agents/skills/dok3-status/SKILL.md"
  backup="$(ls -d "$t"/.claude/skills.pre-ssot-*)"
  grep -q 'claude status' "$backup/dok3-status/SKILL.md"
}

@test "--update migrates a pre-#61 real .claude/skills to .agents/skills + symlink (#61)" {
  t="$BATS_TEST_TMPDIR/updmig"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --name updmig-app --yes
  [ "$status" -eq 0 ]
  # rebuild the old layout: real .claude/skills, no .agents/
  rm "$t/.claude/skills"
  cp -R "$t/.agents/skills" "$t/.claude/skills"
  rm -r "$t/.agents"
  echo 'local skill edit' >> "$t/.claude/skills/dok3-handoff/SKILL.md"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"skills migrated"* ]]
  [ -L "$t/.claude/skills" ]
  grep -q 'local skill edit' "$t/.agents/skills/dok3-handoff/SKILL.md"
  [ -f "$t/.agents/skills/dok3-handoff/SKILL.md.new" ]
  [[ "$output" == *".agents/skills/dok3-handoff/SKILL.md -> .agents/skills/dok3-handoff/SKILL.md.new"* ]]
}

@test "--update leaves differing .claude/skills and .agents/skills alone (#61)" {
  t="$BATS_TEST_TMPDIR/upddiff"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --name upddiff-app --yes
  [ "$status" -eq 0 ]
  rm "$t/.claude/skills"
  cp -R "$t/.agents/skills" "$t/.claude/skills"
  echo 'only in the claude copy' >> "$t/.claude/skills/dok3-handoff/SKILL.md"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"not migrated"* ]]
  [ -d "$t/.claude/skills" ]
  [ ! -L "$t/.claude/skills" ]
  grep -q 'only in the claude copy' "$t/.claude/skills/dok3-handoff/SKILL.md"
  # nothing migrated: the source is untouched and the refresh lands next to the Claude copy
  run grep -q 'only in the claude copy' "$t/.agents/skills/dok3-handoff/SKILL.md"
  [ "$status" -eq 1 ]
  [ -f "$t/.claude/skills/dok3-handoff/SKILL.md.new" ]
  [ ! -e "$t/.agents/skills/dok3-handoff/SKILL.md.new" ]
}

@test "--update aborts without deleting skills when .agents cannot be created (#61)" {
  t="$BATS_TEST_TMPDIR/updabort"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --name updabort-app --yes
  [ "$status" -eq 0 ]
  rm "$t/.claude/skills"
  cp -R "$t/.agents/skills" "$t/.claude/skills"
  mkdir -p "$t/.claude/skills/mine"
  echo 'mine' > "$t/.claude/skills/mine/SKILL.md"
  rm -r "$t/.agents"
  echo 'not a directory' > "$t/.agents"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -ne 0 ]
  [ -d "$t/.claude/skills" ]
  grep -q 'mine' "$t/.claude/skills/mine/SKILL.md"
}

@test "symlinked skill entries survive the move into .agents/skills (#61)" {
  t="$BATS_TEST_TMPDIR/linkedentry"
  mkdir -p "$t/shared/linked-skill" "$t/.claude/skills"
  git -C "$t" init -q
  echo 'shared skill' > "$t/shared/linked-skill/SKILL.md"
  ln -s ../../shared/linked-skill "$t/.claude/skills/linked-skill"
  run bash "$SCRIPT" "$t" --forge github --name linked-app --yes
  [ "$status" -eq 0 ]
  [ -L "$t/.agents/skills/linked-skill" ]
  grep -q 'shared skill' "$t/.claude/skills/linked-skill/SKILL.md"
}

@test "re-install over the symlink layout keeps a user-edited skill (#61)" {
  t="$BATS_TEST_TMPDIR/reinstall"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --lang en --name reinstall-app --yes
  [ "$status" -eq 0 ]
  [ -L "$t/.claude/skills" ]
  echo 'user edit' >> "$t/.agents/skills/dok3-review/SKILL.md"
  # the lang-en overlay ships dok3-review/SKILL.md; it must not overwrite the shared source
  run bash "$SCRIPT" "$t" --forge github --lang en --name reinstall-app --yes
  [ "$status" -eq 0 ]
  grep -q 'user edit' "$t/.agents/skills/dok3-review/SKILL.md"
}

@test "--update leaves a .claude/skills symlink to elsewhere alone (#61)" {
  t="$BATS_TEST_TMPDIR/foreignlink"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --name foreign-app --yes
  [ "$status" -eq 0 ]
  mv "$t/.agents/skills" "$t/my-skills"
  rm -r "$t/.agents"
  rm "$t/.claude/skills"
  ln -s ../my-skills "$t/.claude/skills"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"links to ../my-skills"* ]]
  [ "$(readlink "$t/.claude/skills")" = "../my-skills" ]
  [ ! -e "$t/.agents/skills" ]
}

@test "copy-layout gate lists the differing files and never suggests directory-wide staging (#61)" {
  t="$BATS_TEST_TMPDIR/gatemsg"
  mkdir -p "$t"
  git -C "$t" init -q
  run env AGENTS_SCAFFOLD_NO_SYMLINK=1 bash "$SCRIPT" "$t" --forge github --name gatemsg-app --yes
  [ "$status" -eq 0 ]
  cd "$t"
  git add -- .agents/skills .claude/skills
  echo 'drift' >> .claude/skills/dok3-handoff/SKILL.md
  git add -- .claude/skills/dok3-handoff/SKILL.md
  run bash .git/hooks/pre-commit
  [ "$status" -eq 2 ]
  [[ "$output" == *"  dok3-handoff/SKILL.md"* ]]
  [[ "$output" != *"git add .agents/skills .claude/skills"* ]]
}

@test "copy-layout gate blocks a staged deletion of either side, allows switching to the symlink (#61)" {
  t="$BATS_TEST_TMPDIR/gatedel"
  mkdir -p "$t"
  git -C "$t" init -q
  run env AGENTS_SCAFFOLD_NO_SYMLINK=1 bash "$SCRIPT" "$t" --forge github --name gatedel-app --yes
  [ "$status" -eq 0 ]
  cd "$t"
  git add -- .agents/skills .claude/skills
  git -c user.name=t -c user.email=t@t commit -q --no-verify -m init
  # deleting the copy alone
  git rm -r -q -- .claude/skills
  run bash .git/hooks/pre-commit
  [ "$status" -eq 2 ]
  git reset -q --hard
  # deleting the source alone
  git rm -r -q -- .agents/skills
  run bash .git/hooks/pre-commit
  [ "$status" -eq 2 ]
  git reset -q --hard
  # replacing the copy with the symlink is the link layout, not drift
  git rm -r -q --cached -- .claude/skills
  rm -r .claude/skills
  ln -s ../.agents/skills .claude/skills
  git add -- .claude/skills
  run bash .git/hooks/pre-commit
  [ "$status" -eq 0 ]
}

@test "copy-layout gate ignores repos that never had .agents/skills (#61)" {
  t="$BATS_TEST_TMPDIR/gatenoagents"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --name noagents-app --yes
  [ "$status" -eq 0 ]
  cd "$t"
  # a Claude-only layout: real .claude/skills, no .agents/
  rm .claude/skills
  cp -R .agents/skills .claude/skills
  rm -r .agents
  git add -- .claude/skills
  run bash .git/hooks/pre-commit
  [ "$status" -eq 0 ]
}

@test "AGENTS_SCAFFOLD_NO_SYMLINK=1 turns an existing symlink into a copy on reinstall and --update (#61)" {
  t="$BATS_TEST_TMPDIR/tocopy"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --name tocopy-app --yes
  [ "$status" -eq 0 ]
  [ -L "$t/.claude/skills" ]
  run env AGENTS_SCAFFOLD_NO_SYMLINK=1 bash "$SCRIPT" "$t" --forge github --name tocopy-app --yes
  [ "$status" -eq 0 ]
  [ -d "$t/.claude/skills" ]
  [ ! -L "$t/.claude/skills" ]
  diff -rq "$t/.agents/skills" "$t/.claude/skills"

  t2="$BATS_TEST_TMPDIR/tocopy-update"
  mkdir -p "$t2"
  git -C "$t2" init -q
  run bash "$SCRIPT" "$t2" --forge github --name tocopy2-app --yes
  [ "$status" -eq 0 ]
  run env AGENTS_SCAFFOLD_NO_SYMLINK=1 bash "$SCRIPT" "$t2" --update --yes
  [ "$status" -eq 0 ]
  [ -d "$t2/.claude/skills" ]
  [ ! -L "$t2/.claude/skills" ]
  diff -rq "$t2/.agents/skills" "$t2/.claude/skills"
}

@test "gate warns when .claude/skills is a plain file from a core.symlinks=false checkout (#61)" {
  t="$BATS_TEST_TMPDIR/plainfile"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --name plain-app --yes
  [ "$status" -eq 0 ]
  rm "$t/.claude/skills"
  printf '../.agents/skills' > "$t/.claude/skills"
  cd "$t"
  run bash .git/hooks/pre-commit
  [ "$status" -eq 0 ]
  [[ "$output" == *"plain file"* ]]
}

@test "harness agy generates .agents/rules from .agents/src/rules with converted globs (#63)" {
  t="$BATS_TEST_TMPDIR/agyrules"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --stack python,ops --harness agy --name agyrules-app --yes
  [ "$status" -eq 0 ]
  # paths: -> trigger: glob, relative patterns with a slash get **/, joined by "," without spaces
  grep -qx 'trigger: glob' "$t/.agents/rules/python.md"
  grep -qx 'globs: "\*\*/\*.py,\*\*/app/\*\*/\*.py,\*\*/src/\*\*/\*.py"' "$t/.agents/rules/python.md"
  grep -q '^globs: "Dockerfile,Containerfile,\*.dockerfile,' "$t/.agents/rules/ops.md"
  grep -q ',\*\*/quadlet/\*\*,' "$t/.agents/rules/ops.md"
  # no paths: -> always_on; README.md is documentation, not a rule
  grep -qx 'trigger: always_on' "$t/.agents/rules/common.md"
  [ ! -e "$t/.agents/rules/README.md" ]
  # the body is the source body after the generated marker line
  diff <(awk 'NR==1&&$0=="---"{f=1;next} f&&$0=="---"{f=0;next} !f' "$t/.claude/rules/security.md") \
       <(awk 'NR==1&&$0=="---"{f=1;next} f&&$0=="---"{f=0;next} !f' "$t/.agents/rules/security.md" | tail -n +3)
  grep -q 'Generated by agents-scaffold from .agents/src/rules/security.md' "$t/.agents/rules/security.md"
}

@test "agy rules are generated for agy and all only (#63)" {
  for h in claude codex all; do
    t="$BATS_TEST_TMPDIR/rules-$h"
    mkdir -p "$t"
    git -C "$t" init -q
    run bash "$SCRIPT" "$t" --forge github --harness "$h" --name "rules-$h" --yes
    [ "$status" -eq 0 ]
    if [ "$h" = "all" ]; then
      [ -f "$t/.agents/rules/common.md" ]
    else
      [ ! -e "$t/.agents/rules" ]
    fi
  done
}

@test "agy rule generation keeps user-owned files and follows --update (#63)" {
  t="$BATS_TEST_TMPDIR/agyrules-upd"
  mkdir -p "$t/.agents/rules"
  git -C "$t" init -q
  echo 'my own agy rule' > "$t/.agents/rules/data.md"
  run bash "$SCRIPT" "$t" --forge github --harness agy --name upd-app --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *".agents/rules/data.md was not generated by agents-scaffold"* ]]
  grep -qx 'my own agy rule' "$t/.agents/rules/data.md"
  # --update regenerates from the current .agents/src/rules and drops orphans
  printf -- '---\npaths: ["svc/**", "*.sql"]\n---\n# Svc rule\nbody line\n' > "$t/.agents/src/rules/svc.md"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  grep -qx 'globs: "\*\*/svc/\*\*,\*.sql"' "$t/.agents/rules/svc.md"
  grep -qx 'body line' "$t/.agents/rules/svc.md"
  grep -qx 'my own agy rule' "$t/.agents/rules/data.md"
  # a CRLF source (Windows autocrlf checkout) still yields a glob rule, not always_on
  printf -- '---\r\npaths:\r\n  - "crlf/**"\r\n---\r\nCRLF body\r\n' > "$t/.agents/src/rules/crlf.md"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  grep -qx 'globs: "\*\*/crlf/\*\*"' "$t/.agents/rules/crlf.md"
  grep -qx 'CRLF body' "$t/.agents/rules/crlf.md"
  # a generated rule whose source is gone is removed on the next --update
  rm "$t/.agents/src/rules/svc.md"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  [ ! -e "$t/.agents/rules/svc.md" ]
  [ -f "$t/.agents/rules/common.md" ]
}

@test "agy rule globs follow YAML quoting and comments; --update --harness agy migrates (#63)" {
  t="$BATS_TEST_TMPDIR/agyrules-yaml"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --name yaml-app --yes
  [ "$status" -eq 0 ]
  [ ! -e "$t/.agents/rules" ]
  printf -- "---\npaths:\n  - 'src/**' # application sources\n  - lib/** # unquoted\n  - \"a#b/**\"\n\n  # comment line\n  - \"**/*.py\"\n---\nbody\n" > "$t/.agents/src/rules/yc.md"
  printf -- "---\npaths: [\"x/**\", 'y/*.md', z/** ] # trailing\n---\nbody\n" > "$t/.agents/src/rules/yi.md"
  # an existing Claude-only project moves to agy through --update --harness agy (no marker yet)
  run bash "$SCRIPT" "$t" --update --harness agy --yes
  [ "$status" -eq 0 ]
  [ -f "$t/.agents/rules/common.md" ]
  grep -qx 'globs: "\*\*/src/\*\*,\*\*/lib/\*\*,\*\*/a#b/\*\*,\*\*/\*.py"' "$t/.agents/rules/yc.md"
  grep -qx 'globs: "\*\*/x/\*\*,\*\*/y/\*.md,\*\*/z/\*\*"' "$t/.agents/rules/yi.md"
}

@test "subagent adapters: codex TOML and agy markdown from .agents/src/agents (#64)" {
  t="$BATS_TEST_TMPDIR/agents-all"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --harness all --name agents-app --yes
  [ "$status" -eq 0 ]
  # codex: name/description/developer_instructions, body as a TOML literal string
  grep -qx 'name = "code-reviewer"' "$t/.codex/agents/code-reviewer.toml"
  grep -qx "developer_instructions = '''" "$t/.codex/agents/code-reviewer.toml"
  grep -q 'Generated by agents-scaffold from .agents/src/agents/code-reviewer.md' "$t/.codex/agents/code-reviewer.toml"
  # agy: only name and description — Claude tools/model/memory make agy drop the agent
  grep -qx "name: 'code-reviewer'" "$t/.agents/agents/code-reviewer.md"
  run grep -E '^(tools|model|memory):' "$t/.agents/agents/code-reviewer.md"
  [ "$status" -eq 1 ]
  [ ! -e "$t/.agents/agents/README.md" ]
  [ ! -e "$t/.codex/agents/README.toml" ]
  # parsers agree with the source when available (python3 >= 3.11 has tomllib)
  if python3 -c 'import tomllib' 2>/dev/null; then
    run python3 - "$t" <<'PY'
import glob, os, sys, tomllib
t = sys.argv[1]
for f in glob.glob(t + "/.codex/agents/*.toml"):
    with open(f, "rb") as fh:
        d = tomllib.load(fh)
    with open(t + "/.claude/agents/" + os.path.basename(f)[:-5] + ".md", encoding="utf-8") as fh:
        src = fh.read().split("---\n", 2)[2]
    assert set(d) == {"name", "description", "developer_instructions"}, f
    assert d["developer_instructions"].rstrip("\n") == src.rstrip("\n"), f
PY
    [ "$status" -eq 0 ]
  fi
}

@test "subagent adapters follow the harness: claude none, codex toml, agy md (#64)" {
  for h in claude codex agy; do
    t="$BATS_TEST_TMPDIR/agents-$h"
    mkdir -p "$t"
    git -C "$t" init -q
    run bash "$SCRIPT" "$t" --forge github --harness "$h" --name "agents-$h" --yes
    [ "$status" -eq 0 ]
    case "$h" in
      claude) [ ! -e "$t/.codex/agents" ]; [ ! -e "$t/.agents/agents" ] ;;
      codex)  [ -f "$t/.codex/agents/security-audit.toml" ]; [ ! -e "$t/.agents/agents" ] ;;
      agy)    [ -f "$t/.agents/agents/security-audit.md" ]; [ ! -e "$t/.codex/agents" ] ;;
    esac
  done
}

@test "subagent adapters keep user files, quote values, skip triple quotes for codex, follow --update (#64)" {
  t="$BATS_TEST_TMPDIR/agents-upd"
  mkdir -p "$t/.codex/agents"
  git -C "$t" init -q
  echo 'name = "mine"' > "$t/.codex/agents/db-migration.toml"
  run bash "$SCRIPT" "$t" --forge github --name agupd-app --yes
  [ "$status" -eq 0 ]
  [ ! -e "$t/.agents/agents" ]
  # a quoted description, a body with ''' and an orphan-to-be
  cat > "$t/.agents/src/agents/quoted.md" <<'MD'
---
name: 'quo-ted'
description: "it's a \"test\""
---
body
MD
  cat > "$t/.agents/src/agents/tq.md" <<'MD'
---
name: tq
description: has triple quotes
---
say '''hi'''
MD
  cat > "$t/.agents/src/agents/stale.md" <<'MD'
---
name: stale
description: will become unemittable
---
body
MD
  cat > "$t/.agents/src/agents/gone.md" <<'MD'
---
name: gone
description: will be removed
---
body
MD
  # an existing Claude-only project moves to Codex and agy through --update --harness all
  run bash "$SCRIPT" "$t" --update --harness all --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *".codex/agents/db-migration.toml was not generated by agents-scaffold"* ]]
  grep -qx 'name = "mine"' "$t/.codex/agents/db-migration.toml"
  [ -f "$t/.agents/agents/db-migration.md" ]
  grep -qxF "description: 'it''s a \"test\"'" "$t/.agents/agents/quoted.md"
  grep -qxF "description = \"it's a \\\"test\\\"\"" "$t/.codex/agents/quoted.toml"
  [[ "$output" == *"tq.md contains '''"* ]]
  [ ! -e "$t/.codex/agents/tq.toml" ]
  [ -f "$t/.agents/agents/tq.md" ]
  # a source that can no longer be emitted drops its stale generated file
  printf '%s\n' "say '''now'''" >> "$t/.agents/src/agents/stale.md"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  [ ! -e "$t/.codex/agents/stale.toml" ]
  [ -f "$t/.agents/agents/stale.md" ]
  grep -v '^description:' "$t/.agents/src/agents/stale.md" > "$t/stale.tmp" && mv "$t/stale.tmp" "$t/.agents/src/agents/stale.md"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  [ ! -e "$t/.agents/agents/stale.md" ]
  # a generated adapter whose source is gone is removed on the next --update
  rm "$t/.agents/src/agents/gone.md"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  [ ! -e "$t/.codex/agents/gone.toml" ]
  [ ! -e "$t/.agents/agents/gone.md" ]
  [ -f "$t/.codex/agents/code-reviewer.toml" ]
}

@test "hook adapters: .codex/hooks.json and .agents/hooks.json from .agents/src/hooks.json (#65 #201)" {
  t="$BATS_TEST_TMPDIR/hooks-all"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --harness all --name hooks-app --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"codex hooks generated at .codex/hooks.json from .agents/src/hooks.json"* ]]
  python3 - "$t" <<'PY'
import json, sys
t = sys.argv[1]
codex = json.load(open(t + "/.codex/hooks.json"))["hooks"]
agy = json.load(open(t + "/.agents/hooks.json"))["agents-scaffold"]
# 어댑터 경유는 PostToolUse·Stop 뿐 — PreToolUse 커밋 게이트는 .git/hooks 가, prompt 훅은 대응물이 없다.
assert sorted(codex) == ["PostToolUse", "Stop"], sorted(codex)
assert sorted(agy) == ["PostToolUse", "Stop"], sorted(agy)
assert "apply_patch" in [g["matcher"] for g in codex["PostToolUse"]]
assert any("write_to_file" in g["matcher"] for g in agy["PostToolUse"])
def commands(groups):
    return [h["command"] for g in groups for h in (g["hooks"] if "hooks" in g else [g])]
cmds = commands(codex["PostToolUse"]) + commands(agy["Stop"])
assert cmds and all(c.startswith("bun ") and "hook-adapter.ts" in c for c in cmds), cmds
assert any("stop-memory-remind.sh" in g["command"] for g in agy["Stop"])
PY
}

@test "hook adapters follow the harness and ship .agents/src/hooks.json as the source (#65 #201)" {
  for h in claude codex agy; do
    t="$BATS_TEST_TMPDIR/hooks-$h"
    mkdir -p "$t"
    git -C "$t" init -q
    run bash "$SCRIPT" "$t" --forge github --harness "$h" --name "hooks-$h" --yes
    [ "$status" -eq 0 ]
    [ -f "$t/.claude/settings.json" ]
    [ -f "$t/.claude/hooks/hook-adapter.ts" ]
    [ -f "$t/.agents/src/hooks.json" ]
    bun "$t/.claude/hooks/hook-adapter.ts" sync-claude "$t/.agents/src/hooks.json" "$t/.claude/settings.json" --check
    case "$h" in
      claude) [ ! -e "$t/.codex/hooks.json" ]; [ ! -e "$t/.agents/hooks.json" ] ;;
      codex)  [ -f "$t/.codex/hooks.json" ]; [ ! -e "$t/.agents/hooks.json" ] ;;
      agy)    [ -f "$t/.agents/hooks.json" ]; [ ! -e "$t/.codex/hooks.json" ] ;;
    esac
  done
}

@test "--update regenerates hooks.json made by the old python adapter (#237)" {
  t="$BATS_TEST_TMPDIR/hooks-py"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --harness codex --name hookspy-app --yes
  [ "$status" -eq 0 ]
  # 옛 설치가 만든 생성물처럼 바꾼다: python3 ".../hook-adapter.py" run ...
  sed -e 's/hook-adapter\.ts/hook-adapter.py/g' -e 's/"bun /"python3 /g' "$t/.codex/hooks.json" > "$t/.codex/hooks.json.old"
  mv "$t/.codex/hooks.json.old" "$t/.codex/hooks.json"
  grep -q 'hook-adapter.py' "$t/.codex/hooks.json"
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  run grep -q 'hook-adapter.py' "$t/.codex/hooks.json"
  [ "$status" -ne 0 ]
  grep -q '"bun .*hook-adapter.ts' "$t/.codex/hooks.json"
}

@test "hook adapters keep a user-owned hooks.json and follow --update --harness (#65)" {
  t="$BATS_TEST_TMPDIR/hooks-upd"
  mkdir -p "$t/.agents"
  git -C "$t" init -q
  echo '{"mine":{}}' > "$t/.agents/hooks.json"
  run bash "$SCRIPT" "$t" --forge github --name hooksupd-app --yes
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" "$t" --update --harness all --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *".agents/hooks.json was not generated by agents-scaffold"* ]]
  grep -qx '{"mine":{}}' "$t/.agents/hooks.json"
  [ -f "$t/.codex/hooks.json" ]
  # #201: a hook added to the neutral source reaches Codex and Claude on the next --update
  python3 - "$t/.agents/src/hooks.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["hooks"].append({"event": "stop", "command": "echo extra-stop-hook"})
json.dump(d, open(p, "w"), ensure_ascii=False, indent=2)
PY
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  grep -q 'extra-stop-hook' "$t/.codex/hooks.json"
  grep -q 'extra-stop-hook' "$t/.claude/settings.json"
  [[ "$output" == *".claude/settings.json hooks regenerated from .agents/src/hooks.json"* ]]
  compgen -G "$t/.claude/settings.json.bak-*" >/dev/null
}

@test "--update migrates hooks of an older install from .claude/settings.json (#201)" {
  t="$BATS_TEST_TMPDIR/hooks-migrate"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --harness codex --name hooksmig-app --yes
  [ "$status" -eq 0 ]
  # an install made before #201: no neutral source, and the user added a hook to settings.json
  rm "$t/.agents/src/hooks.json"
  python3 - "$t/.claude/settings.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["hooks"]["Stop"].append({"hooks": [{"type": "command", "command": "echo legacy-stop-hook"}]})
json.dump(d, open(p, "w"), ensure_ascii=False, indent=2)
PY
  run bash "$SCRIPT" "$t" --update --dry-run --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Would migrate .claude/settings.json hooks to .agents/src/hooks.json"* ]]
  [ ! -e "$t/.agents/src/hooks.json" ]
  run bash "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"hooks migrated"* ]]
  grep -q 'legacy-stop-hook' "$t/.agents/src/hooks.json"
  grep -q 'legacy-stop-hook' "$t/.codex/hooks.json"
  grep -q 'legacy-stop-hook' "$t/.claude/settings.json"
  # the migrated source differs from the shipped one, so the shipped one waits as .new
  [ -f "$t/.agents/src/hooks.json.new" ]
}

@test "harness all keeps everything and wires git hook; default claude also wires it (#21)" {
  t="$BATS_TEST_TMPDIR/allmode"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --harness all --name all-app --yes
  [ "$status" -eq 0 ]
  [ -f "$t/.claude/settings.json" ]
  [ -f "$t/.claude/skills/dok3-review/SKILL.md" ]
  [ -f "$t/.agents/skills/dok3-review/SKILL.md" ]
  [ ! -e "$t/.gemini" ]
  [ -x "$t/.git/hooks/pre-commit" ]

  # #21: git hook 은 하네스와 무관하게 항상 배선된다. Claude Code 의 PreToolUse 훅은
  # 그 세션이 Bash 툴로 커밋할 때만 발동하므로, 사람이 터미널에서 직접 커밋하거나
  # 다른 하네스가 커밋하면 게이트를 타지 않았다 (이전 동작: claude 모드에서 미배선).
  t2="$BATS_TEST_TMPDIR/claudemode"
  mkdir -p "$t2"
  git -C "$t2" init -q
  run bash "$SCRIPT" "$t2" --forge github --name claude-app --yes
  [ "$status" -eq 0 ]
  [ -x "$t2/.git/hooks/pre-commit" ]

  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --harness nope --yes
  [ "$status" -eq 1 ]
}

@test "default harness (claude) gate blocks a staged .env through the real git hook (#21)" {
  t="$BATS_TEST_TMPDIR/claudegate"
  mkdir -p "$t"
  git -C "$t" init -q
  run bash "$SCRIPT" "$t" --forge github --name claude-gate --yes
  [ "$status" -eq 0 ]
  cd "$t"
  echo 'X=1' > .env
  git add -f .env
  run bash .git/hooks/pre-commit
  [ "$status" -eq 2 ]
}

@test "stack P0 is inlined into AGENTS.md body, not left as a rules reference (#21)" {
  t="$BATS_TEST_TMPDIR/p0inline"
  mkdir -p "$t"
  run bash "$SCRIPT" "$t" --forge github --stack python,springboot --name p0-app --yes
  [ "$status" -eq 0 ]
  # 선택한 두 스택의 P0 가 본문에 삽입된다
  grep -q '^\*\*python\*\*$' "$t/AGENTS.md"
  grep -q '^\*\*springboot\*\*$' "$t/AGENTS.md"
  grep -q 'mypy' "$t/AGENTS.md"
  # 선택하지 않은 스택은 삽입되지 않는다 (context flooding 방지)
  ! grep -q '^\*\*rust\*\*$' "$t/AGENTS.md" || false
  # 참조 위임 문구는 사라졌다
  ! grep -q '.claude/rules/<stack>.md` 의 `## P0` 섹션 참조' "$t/AGENTS.md" || false
}

@test "AGENTS.md owns the single memory-index @import (#54, supersedes #21)" {
  t="$BATS_TEST_TMPDIR/noimport"
  mkdir -p "$t"
  run bash "$SCRIPT" "$t" --forge github --name noimport-app --yes
  [ "$status" -eq 0 ]
  run grep -c '^@' "$t/AGENTS.md"
  [ "$output" = "1" ]
  grep -q '^@.claude/memory/MEMORY.md$' "$t/AGENTS.md"
  [ -f "$t/.claude/memory/MEMORY.md" ]
}

@test "installs ship none of the scaffold's own memory files (#80)" {
  for opts in "" "--lang en" "--with-personal-skills --harness all"; do
    t="$BATS_TEST_TMPDIR/mem-$RANDOM"
    mkdir -p "$t"
    # shellcheck disable=SC2086
    run "$SCRIPT" "$t" --yes $opts
    [ "$status" -eq 0 ]
    [ "$(find "$t/.claude/memory" -maxdepth 1 -name '[pfr]*_*.md' | wc -l | tr -d ' ')" -eq 0 ]
    [ ! -e "$t/.claude/memory/MEMORY.template.md" ]
    [ -f "$t/.claude/memory/MEMORY.md" ]
    [ -f "$t/.claude/memory/README.md" ]
    ! grep -q 'project_dotfiles-ssot' "$t/.claude/memory/MEMORY.md"
  done
}

@test "--update adds no scaffold memory, leaves MEMORY.md alone, reports leaked copies (#80)" {
  t="$BATS_TEST_TMPDIR/memupd"
  mkdir -p "$t"
  run "$SCRIPT" "$t" --yes
  [ "$status" -eq 0 ]
  echo "- [mine](project_mine.md) — user entry" >> "$t/.claude/memory/MEMORY.md"
  # 레포 자체 메모리는 더 이상 git 에 없다(#207). 로컬에 있을 때만 옛 설치의 유출 사본 보고를 확인한다
  leak="$REPO_ROOT/.claude/memory/project_dotfiles-ssot.md"
  if git -C "$REPO_ROOT" ls-files --error-unmatch "$leak" >/dev/null 2>&1; then
    cp "$leak" "$t/.claude/memory/"
  fi
  run "$SCRIPT" "$t" --update --yes
  [ "$status" -eq 0 ]
  if [ -f "$t/.claude/memory/project_dotfiles-ssot.md" ]; then
    [[ "$output" == *"! .claude/memory/project_dotfiles-ssot.md"* ]]
  fi
  [[ "$output" != *"+ .claude/memory/"* ]]
  [ ! -e "$t/.claude/memory/MEMORY.md.new" ]
  grep -q 'project_mine' "$t/.claude/memory/MEMORY.md"
  [ "$(find "$t/.claude/memory" -maxdepth 1 -name 'feedback_*.md' | wc -l | tr -d ' ')" -eq 0 ]
}

@test "stack presets live under presets/stacks; a pre-#81 presets/<stack> still installs with a warning (#81)" {
  # 모든 스택은 presets/stacks/ 아래에 있고, 그룹 디렉터리 밖에 남은 스택이 없다
  for d in "$REPO_ROOT"/presets/*/; do
    case "$(basename "$d")" in forge|lang|skills|stacks|agents-yaml|addons) ;; *) echo "stray preset dir: $d"; return 1 ;; esac
  done
  copy="$BATS_TEST_TMPDIR/repo-copy-oldlayout"
  cp -R "$REPO_ROOT" "$copy"
  mv "$copy/presets/stacks/go" "$copy/presets/go"
  t="$BATS_TEST_TMPDIR/oldlayout-target"
  mkdir -p "$t"
  run "$copy/bin/agents-scaffold.sh" "$t" --stack go --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"pre-#81 layout"* ]]
  [ -f "$t/.claude/rules/go.md" ]
  # a group directory is not a stack
  mkdir -p "$BATS_TEST_TMPDIR/grp"
  for group in forge addons; do
    run "$SCRIPT" "$BATS_TEST_TMPDIR/grp" --stack "$group" --yes
    [ "$status" -ne 0 ]
    [[ "$output" == *"unknown stack '$group'"* ]]
  done
}

@test "every stack preset has a P0 section and an AGENTS.partial.md (#21)" {
  for d in "$REPO_ROOT"/presets/stacks/*/; do
    name="$(basename "$d")"
    [ -f "$d/AGENTS.partial.md" ] || { echo "missing AGENTS.partial.md: $name"; return 1; }
    rf="$(find "$d/.agents/src/rules" -name '*.md' -type f | head -1)"
    grep -q '^## P0' "$rf" || { echo "missing ## P0: $rf"; return 1; }
    en="$REPO_ROOT/presets/lang/en/stacks/$name"
    [ -f "$en/AGENTS.partial.md" ] || { echo "missing en AGENTS.partial.md: $name"; return 1; }
    erf="$(find "$en/.agents/src/rules" -name '*.md' -type f | head -1)"
    grep -q '^## P0' "$erf" || { echo "missing en ## P0: $erf"; return 1; }
  done
}

# --- 19) ruby-rails 프리셋 (#9) ---

@test "ruby-rails stack merges rules and splices partial after marker" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack ruby-rails --yes
  [ "$status" -eq 0 ]
  grep -q 'Ruby on Rails' "$BATS_TEST_TMPDIR/.claude/rules/ruby-rails.md"
  grep -q '^## P0' "$BATS_TEST_TMPDIR/.claude/rules/ruby-rails.md"
  marker_line="$(grep -n 'STACK CHECKS' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" | head -1 | cut -d: -f1)"
  gate_line="$(grep -n 'ruby-rails: master.key' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" | head -1 | cut -d: -f1)"
  [ "$gate_line" -gt "$marker_line" ]
  # 스택 P0 가 AGENTS.md 본문에 인라인됐는지 (#21)
  grep -q 'ruby-rails' "$BATS_TEST_TMPDIR/AGENTS.md"
}

@test "ruby-rails gate blocks a staged master.key, passes without one (#9)" {
  target="$BATS_TEST_TMPDIR/railsgate"
  mkdir -p "$target"
  run "$SCRIPT" "$target" --stack ruby-rails --yes
  [ "$status" -eq 0 ]

  cd "$target"
  git init -q -b main
  git config user.name t; git config user.email t@e.c
  # Gemfile 이 있어야 게이트가 켜진다. rubocop/rspec 은 미설치 → 통과해야 함.
  printf "source 'https://rubygems.org'\n" > Gemfile
  mkdir -p app/models config
  printf "class User < ApplicationRecord\nend\n" > app/models/user.rb
  git add Gemfile app/models/user.rb
  run bash .claude/hooks/pre-commit.sh
  [ "$status" -eq 0 ]

  printf 'deadbeef\n' > config/master.key
  git add -f config/master.key
  run bash .claude/hooks/pre-commit.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"master.key"* ]]
}

@test "ruby-rails combined with another stack: both gates run (#6 regression class)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack ruby-rails,bun --yes
  [ "$status" -eq 0 ]
  grep -q 'ruby-rails: master.key' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  grep -q 'tsc' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/ruby-rails.md" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/bun.md" ]
}

# --- 20) dotnet 프리셋 (#7) ---

@test "dotnet stack merges rules and splices partial after marker" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack dotnet --yes
  [ "$status" -eq 0 ]
  grep -q '.NET' "$BATS_TEST_TMPDIR/.claude/rules/dotnet.md"
  grep -q '^## P0' "$BATS_TEST_TMPDIR/.claude/rules/dotnet.md"
  marker_line="$(grep -n 'STACK CHECKS' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" | head -1 | cut -d: -f1)"
  gate_line="$(grep -n 'dotnet: secrets' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" | head -1 | cut -d: -f1)"
  [ "$gate_line" -gt "$marker_line" ]
  # 스택 P0 가 AGENTS.md 본문에 인라인됐는지 (#21)
  grep -q 'dotnet' "$BATS_TEST_TMPDIR/AGENTS.md"
}

@test "dotnet gate blocks a staged secrets.json (#7)" {
  target="$BATS_TEST_TMPDIR/dotnetgate"
  mkdir -p "$target"
  run "$SCRIPT" "$target" --stack dotnet --yes
  [ "$status" -eq 0 ]

  cd "$target"
  git init -q -b main
  git config user.name t; git config user.email t@e.c
  # csproj 가 추적돼야 게이트가 켜진다.
  printf '<Project Sdk="Microsoft.NET.Sdk"></Project>\n' > App.csproj
  git add App.csproj
  printf '{"ConnectionStrings":{"Default":"x"}}\n' > secrets.json
  git add -f secrets.json
  run bash .claude/hooks/pre-commit.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"secrets.json"* ]]
}

@test "dotnet gate is a no-op without a project file (#7)" {
  target="$BATS_TEST_TMPDIR/dotnetnoop"
  mkdir -p "$target"
  run "$SCRIPT" "$target" --stack dotnet --yes
  [ "$status" -eq 0 ]

  cd "$target"
  git init -q -b main
  git config user.name t; git config user.email t@e.c
  printf 'hello\n' > README.md
  git add README.md
  run bash .claude/hooks/pre-commit.sh
  [ "$status" -eq 0 ]
}

@test "dotnet combined with another stack: both gates run (#6 regression class)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack dotnet,bun --yes
  [ "$status" -eq 0 ]
  grep -q 'dotnet: secrets' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  grep -q 'tsc' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/dotnet.md" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/bun.md" ]
}

# --- 21) php-laravel 프리셋 (#8) ---

@test "php-laravel stack merges rules and splices partial after marker" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack php-laravel --yes
  [ "$status" -eq 0 ]
  grep -q 'Laravel' "$BATS_TEST_TMPDIR/.claude/rules/php-laravel.md"
  grep -q '^## P0' "$BATS_TEST_TMPDIR/.claude/rules/php-laravel.md"
  marker_line="$(grep -n 'STACK CHECKS' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" | head -1 | cut -d: -f1)"
  gate_line="$(grep -n 'php-laravel: secrets' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh" | head -1 | cut -d: -f1)"
  [ "$gate_line" -gt "$marker_line" ]
  # 스택 P0 가 AGENTS.md 본문에 인라인됐는지 (#21)
  grep -q 'php-laravel' "$BATS_TEST_TMPDIR/AGENTS.md"
}

@test "php-laravel gate blocks a staged auth.json and Passport key (#8)" {
  target="$BATS_TEST_TMPDIR/laravelgate"
  mkdir -p "$target"
  run "$SCRIPT" "$target" --stack php-laravel --yes
  [ "$status" -eq 0 ]

  cd "$target"
  git init -q -b main
  git config user.name t; git config user.email t@e.c
  # composer.json 이 있어야 게이트가 켜진다. 키 검사는 툴 확인보다 앞이라 러너의 php·composer 와 무관하다.
  printf '{"name":"t/app"}\n' > composer.json
  git add composer.json
  printf '{"http-basic":{}}\n' > auth.json
  git add -f auth.json
  run bash .claude/hooks/pre-commit.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"auth.json"* ]]

  git reset -q auth.json
  mkdir -p storage
  printf 'key\n' > storage/oauth-private.key
  git add -f storage/oauth-private.key
  run bash .claude/hooks/pre-commit.sh
  [ "$status" -eq 2 ]
}

@test "php-laravel gate is a no-op without composer.json (#8)" {
  target="$BATS_TEST_TMPDIR/laravelnoop"
  mkdir -p "$target"
  run "$SCRIPT" "$target" --stack php-laravel --yes
  [ "$status" -eq 0 ]

  cd "$target"
  git init -q -b main
  git config user.name t; git config user.email t@e.c
  printf 'hello\n' > README.md
  git add README.md
  run bash .claude/hooks/pre-commit.sh
  [ "$status" -eq 0 ]
}

@test "php-laravel combined with another stack: both gates run (#6 regression class)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack php-laravel,bun --yes
  [ "$status" -eq 0 ]
  grep -q 'php-laravel: secrets' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  grep -q 'tsc' "$BATS_TEST_TMPDIR/.claude/hooks/pre-commit.sh"
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/php-laravel.md" ]
  [ -f "$BATS_TEST_TMPDIR/.claude/rules/bun.md" ]
}

# --- 오프라인 번들 · Windows 줄끝 (#58) ---

@test "offline bundle installs from extracted tree without network (#58)" {
  command -v git >/dev/null || skip "git required"
  # CI 체크아웃은 HEAD 커밋이 있으므로 git archive 가능. 번들은 커밋 내용 기준이다.
  run "$REPO_ROOT/scripts/make-offline-bundle.sh" --out "$BATS_TEST_TMPDIR/dist"
  [ "$status" -eq 0 ]
  (cd "$BATS_TEST_TMPDIR/dist" && sha256sum -c SHA256SUMS >/dev/null 2>&1 || shasum -a 256 -c SHA256SUMS >/dev/null)
  ls "$BATS_TEST_TMPDIR"/dist/agents-scaffold-offline-*.zip >/dev/null

  mkdir -p "$BATS_TEST_TMPDIR/x" "$BATS_TEST_TMPDIR/target"
  tar -xzf "$BATS_TEST_TMPDIR"/dist/agents-scaffold-offline-*.tar.gz -C "$BATS_TEST_TMPDIR/x"
  bundle="$BATS_TEST_TMPDIR/x/agents-scaffold"
  [ -f "$bundle/bin/agents-scaffold.cmd" ]

  # 원격 소스를 도달 불가 주소로 바꿔도 성공해야 한다 = 다운로드 경로를 타지 않음
  AGENTS_SCAFFOLD_REPO="http://127.0.0.1:9/unreachable" \
    run bash "$bundle/bin/agents-scaffold.sh" "$BATS_TEST_TMPDIR/target" --yes
  [ "$status" -eq 0 ]
  [[ "$output" != *"remote install"* ]]
  [ -f "$BATS_TEST_TMPDIR/target/AGENTS.md" ]
  [ -f "$BATS_TEST_TMPDIR/target/.claude/hooks/pre-commit.sh" ]
}

@test "install adds hook LF rule to .gitattributes idempotently (#58)" {
  printf '*.png binary' > "$BATS_TEST_TMPDIR/.gitattributes"   # 개행 없이 끝나는 기존 파일
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]
  grep -qx '\*.png binary' "$BATS_TEST_TMPDIR/.gitattributes"
  grep -qx '.claude/hooks/\*.sh text eol=lf' "$BATS_TEST_TMPDIR/.gitattributes"

  run "$SCRIPT" --update "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$(grep -c '.claude/hooks/\*.sh' "$BATS_TEST_TMPDIR/.gitattributes")" -eq 1 ]
}

@test "windows launcher is CRLF and ASCII-only (#58)" {
  f="$REPO_ROOT/bin/agents-scaffold.cmd"
  [ -f "$f" ]
  # cmd.exe 는 LF 전용 배치에서 파싱이 어긋날 수 있고, 비ASCII 는 코드페이지에 따라 깨진다
  [ "$(grep -c $'\r$' "$f")" -eq "$(wc -l < "$f")" ]
  ! LC_ALL=C grep -q $'[\x80-\xff]' "$f" || false
}

@test "existing crlf or commented hook rule still gets LF override (#58)" {
  printf '# .claude/hooks/*.sh text eol=lf\n.claude/hooks/*.sh text eol=crlf\n' > "$BATS_TEST_TMPDIR/.gitattributes"
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]
  [ "$(tail -n2 "$BATS_TEST_TMPDIR/.gitattributes" | head -n1)" = '.claude/hooks/*.sh text eol=lf' ]

  # git 레포에서는 실효값으로 판정: 광역 crlf 규칙이 뒤에 와도 LF 가 다시 붙는다
  t2="$BATS_TEST_TMPDIR/repo"; mkdir -p "$t2"; git -C "$t2" init -q
  printf '.claude/hooks/*.sh text eol=lf\n*.sh text eol=crlf\n' > "$t2/.gitattributes"
  run "$SCRIPT" "$t2" --yes
  [ "$status" -eq 0 ]
  [ "$(git -C "$t2" check-attr eol -- .claude/hooks/pre-commit.sh)" = '.claude/hooks/pre-commit.sh: eol: lf' ]
}

@test "LF rule judged from repo .gitattributes only, not local git config (#58)" {
  # .git/info/attributes 의 LF 는 다른 체크아웃에 없다 → 레포 .gitattributes 에 규칙이 추가돼야 한다
  t="$BATS_TEST_TMPDIR/repo"; mkdir -p "$t"; git -C "$t" init -q
  mkdir -p "$t/.git/info"; printf '.claude/hooks/*.sh text eol=lf\n' > "$t/.git/info/attributes"
  run "$SCRIPT" "$t" --yes
  [ "$status" -eq 0 ]
  grep -qx '.claude/hooks/\*.sh text eol=lf' "$t/.gitattributes"

  # 비-레포(worktree 처럼 .git 디렉터리 없음)에서도 뒤따르는 광역 crlf 를 실효값으로 잡는다
  u="$BATS_TEST_TMPDIR/plain"; mkdir -p "$u"
  printf '.claude/hooks/*.sh text eol=lf\n*.sh text eol=crlf\n' > "$u/.gitattributes"
  run "$SCRIPT" "$u" --yes
  [ "$status" -eq 0 ]
  [ "$(tail -n2 "$u/.gitattributes" | head -n1)" = '.claude/hooks/*.sh text eol=lf' ]
}

@test "AGENTS.md pins response language: ko base Korean, en overlay user's language (#70)" {
  ko="$BATS_TEST_TMPDIR/ko"; en="$BATS_TEST_TMPDIR/en"; mkdir -p "$ko" "$en"
  run "$SCRIPT" "$ko" --yes
  [ "$status" -eq 0 ]
  grep -qx '## 응답 언어' "$ko/AGENTS.md"
  grep -q '항상 한국어' "$ko/AGENTS.md"

  run "$SCRIPT" "$en" --lang en --yes
  [ "$status" -eq 0 ]
  grep -qx '## Response language' "$en/AGENTS.md"
  grep -q 'in the language the user writes in' "$en/AGENTS.md"
  ! grep -q '항상 한국어' "$en/AGENTS.md" || false
}

@test "compaction reminder is a SessionStart(compact) command hook, gate fails closed (#72)" {
  for lang in ko en; do
    t="$BATS_TEST_TMPDIR/$lang"; mkdir -p "$t"
    run "$SCRIPT" "$t" --lang "$lang" --yes
    [ "$status" -eq 0 ]
    # PreCompact 는 prompt 타입 훅을 지원하지 않는다 — 실행되지 않는 훅을 다시 내보내지 않는다
    run python3 - "$t/.claude/settings.json" <<'PY'
import json, sys
h = json.load(open(sys.argv[1]))["hooks"]
assert "PreCompact" not in h, "PreCompact hook still emitted"
ss = [g for g in h["SessionStart"] if g.get("matcher") == "compact"]
assert ss and ss[0]["hooks"][0]["type"] == "command", ss
assert ss[0]["hooks"][0]["command"].endswith("/.claude/hooks/compact-remind.sh")
gate = [x for g in h["PreToolUse"] for x in g["hooks"] if x["command"].endswith("pre-commit.sh")]
assert gate and gate[0].get("onFailure") == "block", gate
PY
    [ "$status" -eq 0 ]
    [ -x "$t/.claude/hooks/compact-remind.sh" ]
    run bash "$t/.claude/hooks/compact-remind.sh" </dev/null
    [ "$status" -eq 0 ]
    [[ "$output" == *".claude/memory/"* ]]
  done
}

# --- doksam-skills 편입 (#78) ---

DEFAULT_YD="dok3-agents-yaml dok3-blueprint dok3-db dok3-pg dok3-oracle dok3-sqlite dok3-go dok3-react dok3-typescript dok3-frontend-build dok3-mobile-web-planner dok3-nextjs dok3-writer-kr dok3-visual-brief"
PERSONAL_YD="dok3-hugo-tech-blog dok3-agents-mem dok3-claude-auth-sync dok3-git-sync dok3-git-ship dok3-doksam-ui dok3-finguard dok3-sdlc-orchestrator dok3-script-editor dok3-session-recording dok3-naver-blog"

@test "default install ships general dok3-* skills and agents, not personal ones (#78)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]
  for s in $DEFAULT_YD; do
    [ -f "$BATS_TEST_TMPDIR/.agents/skills/$s/SKILL.md" ] || { echo "missing $s"; return 1; }
  done
  for s in $PERSONAL_YD; do
    [ ! -e "$BATS_TEST_TMPDIR/.agents/skills/$s" ] || { echo "personal leaked: $s"; return 1; }
  done
  [ -f "$BATS_TEST_TMPDIR/.claude/agents/dok3-pg.md" ]
  [ ! -e "$BATS_TEST_TMPDIR/.claude/agents/dok3-finguard.md" ]
  # 스킬 테스트가 남긴 바이트코드가 섞이지 않는다
  [ -z "$(find "$BATS_TEST_TMPDIR/.agents/skills" -name __pycache__ -o -name '*.pyc')" ]
}

@test "dok3-* skill templates keep their own {{PROJECT_NAME}} placeholder (#78)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --name demo --yes
  [ "$status" -eq 0 ]
  grep -q '{{PROJECT_NAME}}' "$BATS_TEST_TMPDIR/.agents/skills/dok3-mobile-web-planner/SKILL.md"
  ! grep -rq '{{PROJECT_NAME}}' "$BATS_TEST_TMPDIR/AGENTS.md" || false
}

@test "--with-personal-skills adds the opt-in set; --update refreshes it (#78)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --with-personal-skills --harness all --yes
  [ "$status" -eq 0 ]
  for s in $PERSONAL_YD; do
    [ -f "$BATS_TEST_TMPDIR/.agents/skills/$s/SKILL.md" ] || { echo "missing $s"; return 1; }
  done
  [ -f "$BATS_TEST_TMPDIR/.claude/agents/dok3-finguard.md" ]
  [ -f "$BATS_TEST_TMPDIR/.codex/agents/dok3-finguard.toml" ]
  [ -f "$BATS_TEST_TMPDIR/.agents/agents/dok3-finguard.md" ]

  rm "$BATS_TEST_TMPDIR/.agents/skills/dok3-git-sync/SKILL.md"
  run "$SCRIPT" --update "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ -f "$BATS_TEST_TMPDIR/.agents/skills/dok3-git-sync/SKILL.md" ]
}

@test "--update does not add the personal set to a default install (#78)" {
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]
  run "$SCRIPT" --update "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/.agents/skills/dok3-finguard" ]
}

# --- personal layer AGENTS.<NAME>.md (#92) ---

personal_repo() {
  local d="$1"
  mkdir -p "$d" && git -C "$d" init -q
  printf '# base\n\nBASE-1111\n' > "$d/AGENTS.md"
  printf '# mine\n\nMINE-2222\n' > "$d/AGENTS.TEST.md"
}

@test "personal-layer on wires all three harnesses and keeps them out of git (#92)" {
  d="$BATS_TEST_TMPDIR/layer"; personal_repo "$d"; cd "$d"
  run bash "$REPO_ROOT/.claude/scripts/personal-layer.sh" on test
  [ "$status" -eq 0 ]
  # Claude: AGENTS.md 와 개인 파일을 둘 다 import (CLAUDE.local.md 가 있으면 AGENTS.md 가 빠진다)
  [ "$(sed -n 1p CLAUDE.local.md)" = "@AGENTS.md" ]
  [ "$(sed -n 2p CLAUDE.local.md)" = "@AGENTS.TEST.md" ]
  # Codex: override 사본에 기본·개인 내용이 모두 있다
  grep -q BASE-1111 AGENTS.override.md && grep -q MINE-2222 AGENTS.override.md
  # agy: always_on 룰
  [ "$(sed -n 2p .agents/rules/personal-test.md)" = "trigger: always_on" ]
  grep -q MINE-2222 .agents/rules/personal-test.md
  # 생성물은 개인 범위(.git/info/exclude)라 untracked 로도 안 보인다
  [ -z "$(git status --porcelain -- CLAUDE.local.md AGENTS.override.md .agents)" ]
  run bash "$REPO_ROOT/.claude/scripts/personal-layer.sh" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"AGENTS.TEST.md"* ]]
}

@test "personal-layer status flags a stale copy and off cleans up only its own files (#92)" {
  d="$BATS_TEST_TMPDIR/layer2"; personal_repo "$d"; cd "$d"
  bash "$REPO_ROOT/.claude/scripts/personal-layer.sh" on TEST
  printf 'BASE-3333\n' >> AGENTS.md
  run bash "$REPO_ROOT/.claude/scripts/personal-layer.sh" status
  [ "$status" -eq 3 ]
  [[ "$output" == *"AGENTS.override.md"* ]]
  run bash "$REPO_ROOT/.claude/scripts/personal-layer.sh" off
  [ "$status" -eq 0 ]
  [ ! -e CLAUDE.local.md ] && [ ! -e AGENTS.override.md ] && [ ! -e .agents ]
  ! grep -q 'personal-layer' "$(git rev-parse --git-path info/exclude)" || false
  [ -f AGENTS.md ] && [ -f AGENTS.TEST.md ]
}

@test "personal-layer refuses to overwrite a user-owned CLAUDE.local.md (#92)" {
  d="$BATS_TEST_TMPDIR/layer3"; personal_repo "$d"; cd "$d"
  printf 'my own notes\n' > CLAUDE.local.md
  run bash "$REPO_ROOT/.claude/scripts/personal-layer.sh" on TEST
  [ "$status" -eq 1 ]
  [ "$(cat CLAUDE.local.md)" = "my own notes" ]
  [ ! -e AGENTS.override.md ]
}

@test "personal-layer on fails without the personal file (#92)" {
  d="$BATS_TEST_TMPDIR/layer4"; personal_repo "$d"; cd "$d"
  run bash "$REPO_ROOT/.claude/scripts/personal-layer.sh" on NOBODY
  [ "$status" -eq 1 ]
  [[ "$output" == *"AGENTS.NOBODY.md"* ]]
  [ ! -e CLAUDE.local.md ]
}

# --- #104: 재설치 안전·설치 선택 기록 ---

@test "re-install backs up a changed AGENTS.md and does not splice the stack gate twice (#104)" {
  t="$BATS_TEST_TMPDIR/re"
  mkdir -p "$t"
  run "$SCRIPT" "$t" --stack nextjs --yes
  [ "$status" -eq 0 ]
  hook_len="$(wc -l < "$t/.claude/hooks/pre-commit.sh")"
  echo "MY NOTES" >> "$t/AGENTS.md"
  run "$SCRIPT" "$t" --stack nextjs --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"AGENTS.md.bak-"* ]]
  grep -q "MY NOTES" "$t"/AGENTS.md.bak-*
  [ "$(wc -l < "$t/.claude/hooks/pre-commit.sh")" -eq "$hook_len" ]
  first="$(grep -m1 . "$REPO_ROOT/presets/stacks/nextjs/.claude/hooks/pre-commit.partial.sh")"
  [ "$(grep -cxF "$first" "$t/.claude/hooks/pre-commit.sh")" -eq 1 ]
  # an untouched AGENTS.md needs no backup
  rm "$t"/AGENTS.md.bak-*
  run "$SCRIPT" "$t" --stack nextjs --yes
  [ -z "$(find "$t" -maxdepth 1 -name 'AGENTS.md.bak-*')" ]
}

@test "--update replays the recorded forge, stacks and language: no .new on a fresh install (#104)" {
  t="$BATS_TEST_TMPDIR/replay"
  mkdir -p "$t"
  run "$SCRIPT" "$t" --forge gitlab --stack go,python --lang en --name replay-app --yes
  [ "$status" -eq 0 ]
  grep -q '"forge": "gitlab"' "$t/.claude/.scaffold.json"
  grep -q '"stacks": "go,python"' "$t/.claude/.scaffold.json"
  grep -q '"lang": "en"' "$t/.claude/.scaffold.json"
  run "$SCRIPT" "$t" --update
  [ "$status" -eq 0 ]
  [[ "$output" == *"(recorded)"* ]]
  [[ "$output" == *"Added: 0"* ]]
  [ "$(find "$t" -name '*.new' | wc -l | tr -d ' ')" -eq 0 ]
  # the English overlay is what gets compared: a local edit yields an English .new
  echo "local" >> "$t/.agents/src/rules/common.md"
  run "$SCRIPT" "$t" --update
  [ -f "$t/.agents/src/rules/common.md.new" ]
  grep -q "Priority tiers" "$t/.agents/src/rules/common.md.new"
  # a stack gate edit is staged too, instead of pre-commit.sh being skipped wholesale
  echo "# mine" >> "$t/.claude/hooks/pre-commit.sh"
  run "$SCRIPT" "$t" --update
  [ -f "$t/.claude/hooks/pre-commit.sh.new" ]
}

@test "--update infers the choices of an install that predates .scaffold.json (#104)" {
  t="$BATS_TEST_TMPDIR/legacy"
  mkdir -p "$t"
  run "$SCRIPT" "$t" --forge gitlab --stack rust --yes
  [ "$status" -eq 0 ]
  rm "$t/.claude/.scaffold.json"
  run "$SCRIPT" "$t" --update
  [ "$status" -eq 0 ]
  [[ "$output" == *"forge=gitlab stacks=[rust] lang=ko"*"(inferred)"* ]]
  [ "$(find "$t" -name '*.new' | wc -l | tr -d ' ')" -eq 0 ]
  grep -q '"stacks": "rust"' "$t/.claude/.scaffold.json"
}

# --- #105: 영어 설치 ---

@test "--lang en leaves the Korean-only dok3-* skills out unless --with-yd-skills (#105)" {
  t="$BATS_TEST_TMPDIR/en"
  mkdir -p "$t"
  run "$SCRIPT" "$t" --lang en --harness all --yes
  [ "$status" -eq 0 ]
  [ -z "$(find "$t/.agents/skills" -maxdepth 1 -name 'dok3-*' ! -name 'dok3-handoff' ! -name 'dok3-docs-sync' ! -name 'dok3-memory-factcheck' ! -name 'dok3-skill-evolve' ! -name 'dok3-review' ! -name 'dok3-status' ! -name 'dok3-grill-me' ! -name 'dok3-security-precheck')" ]
  [ -z "$(find "$t/.claude/agents" "$t/.codex/agents" "$t/.agents/agents" -name 'dok3-*')" ]
  [ -f "$t/.agents/skills/dok3-review/SKILL.md" ]
  [[ "$output" == *"Next steps:"* ]]
  run "$SCRIPT" "$t" --update
  [[ "$output" == *"Added: 0"* ]]
  t2="$BATS_TEST_TMPDIR/en-yd"
  mkdir -p "$t2"
  run "$SCRIPT" "$t2" --lang en --with-yd-skills --yes
  [ -f "$t2/.agents/skills/dok3-pg/SKILL.md" ]
  # Korean installs keep them by default
  t3="$BATS_TEST_TMPDIR/ko-noyd"
  mkdir -p "$t3"
  run "$SCRIPT" "$t3" --no-yd-skills --yes
  [ -z "$(find "$t3/.agents/skills" -maxdepth 1 -name 'dok3-*' ! -name 'dok3-handoff' ! -name 'dok3-docs-sync' ! -name 'dok3-memory-factcheck' ! -name 'dok3-skill-evolve' ! -name 'dok3-review' ! -name 'dok3-status' ! -name 'dok3-grill-me' ! -name 'dok3-security-precheck')" ]
}

# --- #106: CLI 기본기 ---

@test "--version, --list-stacks and a missing option value (#106)" {
  run "$SCRIPT" --version
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^agents-scaffold\ [0-9]+\.[0-9]+\.[0-9]+$ ]]
  run "$SCRIPT" --list-stacks
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" -eq "$(find "$REPO_ROOT/presets/stacks" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" ]
  run "$SCRIPT" "$BATS_TEST_TMPDIR" --stack
  [ "$status" -eq 1 ]
  [[ "$output" == *"--stack needs a value"* ]]
  [[ "$output" != *"unbound variable"* ]]
}

@test "--dry-run changes nothing; a missing target directory is created by a real install (#106)" {
  t="$BATS_TEST_TMPDIR/dry"
  mkdir -p "$t"
  run "$SCRIPT" "$t" --stack go --dry-run --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Would add:"* ]]
  [ -z "$(ls -A "$t")" ]
  run "$SCRIPT" "$BATS_TEST_TMPDIR/not/yet/there" --yes
  [ "$status" -eq 0 ]
  [ -f "$BATS_TEST_TMPDIR/not/yet/there/AGENTS.md" ]
  run "$SCRIPT" "$BATS_TEST_TMPDIR/not/yet/there" --update --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing was changed"* ]]
}

@test "--uninstall removes untouched scaffold files, keeps edited ones and memory (#106)" {
  t="$BATS_TEST_TMPDIR/un"
  mkdir -p "$t"
  git -C "$t" init -q
  run "$SCRIPT" "$t" --stack go --harness all --yes
  [ "$status" -eq 0 ]
  [ -x "$t/.git/hooks/pre-commit" ]
  echo "mine" >> "$t/.claude/rules/common.md"
  echo "- [x](project_x.md)" >> "$t/.claude/memory/MEMORY.md"
  echo "keep" > "$t/.claude/rules/my-own.md"
  # needs confirmation without --yes
  run "$SCRIPT" "$t" --uninstall </dev/null
  [ "$status" -eq 1 ]
  [ -f "$t/.claude/settings.json" ]
  run "$SCRIPT" "$t" --uninstall --yes
  [ "$status" -eq 0 ]
  [ ! -e "$t/.claude/settings.json" ]
  [ ! -e "$t/.agents/skills" ]
  [ ! -e "$t/.claude/skills" ] && [ ! -L "$t/.claude/skills" ]
  [ ! -e "$t/.git/hooks/pre-commit" ]
  [ ! -e "$t/.claude/.scaffold.json" ]
  grep -q "mine" "$t/.claude/rules/common.md"
  [ -f "$t/.claude/rules/my-own.md" ]
  grep -q "project_x" "$t/.claude/memory/MEMORY.md"
  [[ "$output" == *"= .claude/rules/common.md"* ]]
}

@test "the git hook is wired in a worktree and respects core.hooksPath; --update wires a missing one (#106)" {
  main="$BATS_TEST_TMPDIR/wt-main"
  mkdir -p "$main"
  git -C "$main" init -q
  git -C "$main" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
  git -C "$main" worktree add -q "$BATS_TEST_TMPDIR/wt" -b feature
  run "$SCRIPT" "$BATS_TEST_TMPDIR/wt" --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"git pre-commit hook wired"* ]]
  hooks="$(git -C "$BATS_TEST_TMPDIR/wt" rev-parse --git-path hooks)"
  [ -x "$hooks/pre-commit" ]

  hp="$BATS_TEST_TMPDIR/hp"
  mkdir -p "$hp/.myhooks"
  git -C "$hp" init -q
  git -C "$hp" config core.hooksPath .myhooks
  run "$SCRIPT" "$hp" --yes
  [ -x "$hp/.myhooks/pre-commit" ]
  [ ! -e "$hp/.git/hooks/pre-commit" ]

  late="$BATS_TEST_TMPDIR/late"
  mkdir -p "$late"
  run "$SCRIPT" "$late" --yes
  git -C "$late" init -q
  run "$SCRIPT" "$late" --update
  [ -x "$late/.git/hooks/pre-commit" ]
}

@test "update migrates the original schema-1 choices without changing project files (#104, #106)" {
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --forge gitlab --stack python --lang en --harness all --with-yd-skills --name legacy-schema --yes
  [ "$status" -eq 0 ]
  printf '%s' '{"schema_version": 1, "forge": "gitlab", "stacks": ["python"], "lang": "en", "harness": "all", "name": "legacy-schema", "with_personal_skills": false}' \
    > "$BATS_TEST_TMPDIR/.claude/.scaffold.json"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --update --yes
  [ "$status" -eq 0 ]
  [ -z "$(find "$BATS_TEST_TMPDIR" -name '*.new')" ]
  grep -q '"scaffold_version"' "$BATS_TEST_TMPDIR/.claude/.scaffold.json"
}

@test "force update preserves original bytes in backups and dry-run changes nothing (#106)" {
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]
  printf '\ncustom project rule\n' >> "$BATS_TEST_TMPDIR/.agents/src/rules/data.md"
  cp "$BATS_TEST_TMPDIR/.agents/src/rules/data.md" "$BATS_TEST_TMPDIR/original-data"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --update --force --dry-run --yes
  [ "$status" -eq 0 ]
  cmp "$BATS_TEST_TMPDIR/.agents/src/rules/data.md" "$BATS_TEST_TMPDIR/original-data"
  [ -z "$(find "$BATS_TEST_TMPDIR" -name '*.bak-*')" ]
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --update --force --yes
  [ "$status" -eq 0 ]
  backup="$(find "$BATS_TEST_TMPDIR/.agents/src/rules" -name 'data.md.bak-*')"
  [ -n "$backup" ]
  cmp "$backup" "$BATS_TEST_TMPDIR/original-data"
  ! grep -q 'custom project rule' "$BATS_TEST_TMPDIR/.claude/rules/data.md" || false
  [ ! -e "$BATS_TEST_TMPDIR/.agents/src/rules/data.md.new" ]
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --force --yes
  [ "$status" -eq 1 ]
}

# --- #199: AGENTS.yaml + scripts/check-agents-yaml.sh ---

@test "fresh install ships AGENTS.yaml with the project name and the verbatim validator (#199)" {
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --name yaml-demo --yes
  [ "$status" -eq 0 ]
  grep -q "^  name: 'yaml-demo'$" "$BATS_TEST_TMPDIR/AGENTS.yaml"
  ! grep -q '{{' "$BATS_TEST_TMPDIR/AGENTS.yaml" || false
  grep -q 'https://github.com/LeeYudok/skills' "$BATS_TEST_TMPDIR/AGENTS.yaml"
  [ -x "$BATS_TEST_TMPDIR/scripts/check-agents-yaml.sh" ]
  cmp -s "$BATS_TEST_TMPDIR/scripts/check-agents-yaml.sh" \
    "$REPO_ROOT/skills/dok3-agents-yaml/scripts/check-agents-yaml.sh"
  grep -q 'AGENTS.yaml' "$BATS_TEST_TMPDIR/AGENTS.md"
  if ! python3 -c 'import yaml' 2>/dev/null; then skip "PyYAML not installed"; fi
  run "$BATS_TEST_TMPDIR/scripts/check-agents-yaml.sh"
  [ "$status" -eq 0 ]
}

@test "en install ships the English AGENTS.yaml and it passes the validator (#199)" {
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --lang en --yes
  [ "$status" -eq 0 ]
  grep -q 'Agent instructions' "$BATS_TEST_TMPDIR/AGENTS.yaml"
  grep -q 'AGENTS.yaml' "$BATS_TEST_TMPDIR/AGENTS.md"
  if ! python3 -c 'import yaml' 2>/dev/null; then skip "PyYAML not installed"; fi
  run "$BATS_TEST_TMPDIR/scripts/check-agents-yaml.sh"
  [ "$status" -eq 0 ]
}

@test "existing AGENTS.yaml is kept by install and --update; missing validator is re-added (#199)" {
  printf 'schema_version: %s\n# mine\n' "'1.0'" > "$BATS_TEST_TMPDIR/AGENTS.yaml"
  cp "$BATS_TEST_TMPDIR/AGENTS.yaml" "$BATS_TEST_TMPDIR/expected.yaml"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --yes
  [ "$status" -eq 0 ]
  cmp -s "$BATS_TEST_TMPDIR/AGENTS.yaml" "$BATS_TEST_TMPDIR/expected.yaml"
  rm "$BATS_TEST_TMPDIR/scripts/check-agents-yaml.sh"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --update --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"+ scripts/check-agents-yaml.sh"* ]]
  [ -x "$BATS_TEST_TMPDIR/scripts/check-agents-yaml.sh" ]
  cmp -s "$BATS_TEST_TMPDIR/AGENTS.yaml" "$BATS_TEST_TMPDIR/expected.yaml"
  [ ! -e "$BATS_TEST_TMPDIR/AGENTS.yaml.new" ]
}

@test "in-place install replaces the scaffold's own AGENTS.yaml with the template (#199)" {
  copy="$BATS_TEST_TMPDIR/repo-copy"
  cp -R "$REPO_ROOT" "$copy"
  run "$copy/bin/agents-scaffold.sh" "$copy" --name inplace-demo --yes
  [ "$status" -eq 0 ]
  grep -q "^  name: 'inplace-demo'$" "$copy/AGENTS.yaml"
  ! grep -q 'x-related_repos' "$copy/AGENTS.yaml" || false
  [ -x "$copy/scripts/check-agents-yaml.sh" ]
  [ "$(find "$copy/scripts" -type f | wc -l | tr -d ' ')" -eq 1 ]
  if ! python3 -c 'import yaml' 2>/dev/null; then skip "PyYAML not installed"; fi
  run "$copy/scripts/check-agents-yaml.sh"
  [ "$status" -eq 0 ]
}

@test "--harness pi installs AGENTS.md, .agents/skills, pre-commit hook and drops Claude-only layers" {
  git -C "$BATS_TEST_TMPDIR" init -q
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR" --lang en --harness pi --yes
  [ "$status" -eq 0 ]
  [ -f "$BATS_TEST_TMPDIR/AGENTS.md" ]
  [ -d "$BATS_TEST_TMPDIR/.agents/skills" ]
  [ -x "$BATS_TEST_TMPDIR/.git/hooks/pre-commit" ]
  grep -q '"harness": "pi"' "$BATS_TEST_TMPDIR/.claude/.scaffold.json"
  [ ! -d "$BATS_TEST_TMPDIR/.claude/commands" ]
  [ ! -d "$BATS_TEST_TMPDIR/.claude/workflows" ]
}

@test "--harness opencode installs shared project files and keeps its selection on update" {
  local target="$BATS_TEST_TMPDIR"
  git -C "$target" init -q
  run bash "$SCRIPT" "$target" --lang en --harness opencode --yes
  [ "$status" -eq 0 ]
  [ -f "$target/AGENTS.md" ]
  [ -f "$target/.agents/skills/dok3-grill-me/SKILL.md" ]
  grep -qx 'mode: subagent' "$target/.opencode/agents/code-reviewer.md"
  [ ! -e "$target/.opencode/skills" ]
  [ -x "$target/.git/hooks/pre-commit" ]
  [ ! -d "$target/.claude/commands" ]
  [ ! -d "$target/.claude/workflows" ]

  rm "$target/.opencode/agents/code-reviewer.md"
  run bash "$SCRIPT" "$target" --update --yes
  [ "$status" -eq 0 ]
  grep -q '"harness": "opencode"' "$target/.claude/.scaffold.json"
  grep -qx 'mode: subagent' "$target/.opencode/agents/code-reviewer.md"
  [ ! -d "$target/.claude/commands" ]

  run bash "$SCRIPT" "$target" --uninstall --yes
  [ "$status" -eq 0 ]
  [ ! -e "$target/.opencode/agents/code-reviewer.md" ]
  [ ! -e "$target/.opencode" ]
}

@test "--harness omp installs shared skills, .omp rules/agents and retains the selection on update" {
  local target="$BATS_TEST_TMPDIR"
  git -C "$target" init -q
  run bash "$SCRIPT" "$target" --lang en --harness omp --yes
  [ "$status" -eq 0 ]
  [ -f "$target/AGENTS.md" ]
  [ -f "$target/.agents/skills/dok3-grill-me/SKILL.md" ]
  [ -x "$target/.git/hooks/pre-commit" ]
  grep -qx 'alwaysApply: true' "$target/.omp/rules/common.md"
  grep -qx 'globs:' "$target/.omp/rules/security.md"
  [ -f "$target/.omp/agents/code-reviewer.md" ]
  [ ! -e "$target/.claude/commands" ]
  rm "$target/.omp/agents/code-reviewer.md"
  run bash "$SCRIPT" "$target" --update --yes
  [ "$status" -eq 0 ]
  grep -q '"harness": "omp"' "$target/.claude/.scaffold.json"
  [ -f "$target/.omp/agents/code-reviewer.md" ]
  [ ! -e "$target/.claude/commands" ]
  run bash "$SCRIPT" "$target" --uninstall --yes
  [ "$status" -eq 0 ]
  [ ! -e "$target/.omp/agents/code-reviewer.md" ]
  [ ! -e "$target/.omp/rules/common.md" ]
}

@test "--list-extensions recommends six extensions without bootstrapping a project" {
  local target="$BATS_TEST_TMPDIR/not-created"
  run bash "$SCRIPT" "$target" --list-extensions
  [ "$status" -eq 0 ]
  [ ! -e "$target" ]
  for extension in impeccable ecc superpowers ouroboros pae dok3orchestrator; do
    [[ "$output" == *"$extension ["* ]]
  done
  [[ "$output" == *"https://github.com/LeeYudok/dok3orchestrator"* ]]

  run bash "$SCRIPT" "$target" --list-extensions --purpose requirements --harness pi --lang en
  [ "$status" -eq 0 ]
  [[ "$output" == *"superpowers ["* && "$output" == *"ouroboros ["* ]]
  [[ "$output" != *"impeccable ["* && "$output" != *"pae ["* ]]
  [[ "$output" == *"Targets:"* && "$output" == *"Scope:"* ]]
  [ ! -e "$target" ]
}

@test "--list-extensions handles incompatible targets and rejects invalid filters" {
  run bash "$SCRIPT" --list-extensions --purpose migration --harness agy --lang en
  [ "$status" -eq 0 ]
  [ "$output" = "No matching extensions." ]

  run bash "$SCRIPT" --list-extensions --purpose nonexistent
  [ "$status" -eq 1 ]
  [[ "$output" == *"Unknown --purpose"* ]]

  run bash "$SCRIPT" "$BATS_TEST_TMPDIR/not-created" --purpose ui
  [ "$status" -eq 1 ]
  [ ! -e "$BATS_TEST_TMPDIR/not-created" ]
}

@test "optional guidance is off by default and writes no add-on receipts (#220)" {
  command -v python3 >/dev/null || skip "python3 not installed"
  local target="$BATS_TEST_TMPDIR/project"
  mkdir -p "$target" "$BATS_TEST_TMPDIR/claude/plugins"
  cat > "$BATS_TEST_TMPDIR/claude/plugins/known_marketplaces.json" <<'JSON'
{"pae-tools":{"source":{"source":"directory","path":"local-marketplace"}}}
JSON
  run bash "$SCRIPT" "$target" --lang en --yes
  [ "$status" -eq 0 ]
  [[ "$output" != *"Add-on "* ]]
  [ ! -e "$target/.agents/.scaffold-addons.json" ]

  local addon
  for addon in pae ecc dok3orchestrator; do
    [ -f "$REPO_ROOT/presets/addons/$addon.json" ] || continue
    run env CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/claude" bash "$SCRIPT" "$target" --update --dry-run "--with-$addon"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Add-on $addon@"*"for claude: guide"* ]]
    case "$addon" in pae) [[ "$output" == *"local marketplace registered"* ]] ;; esac
    [ ! -e "$target/.agents/.scaffold-addons.json" ]
    run env CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/claude" bash "$SCRIPT" "$target" --update "--with-$addon"
    [ "$status" -eq 0 ]
  done
  [ ! -e "$target/.agents/.scaffold-addons.json" ]
  [ ! -e "$target/.mcp.json" ]
  [ ! -e "$target/.agents/skills/ecc" ]
  [ ! -e "$target/.agents/skills/eval-driven-pae" ]

  run bash "$SCRIPT" "$target" --update --dry-run --with-impeccable --with-superpowers --with-ouroboros
  [ "$status" -eq 0 ]
  [[ "$output" == *"Would set .claude/settings.json: enabledPlugins.impeccable@impeccable"* ]]
  [[ "$output" == *"Overlapping skill triggers:"*"dok3-grill-me"* ]]
  [ ! -e "$target/.agents/.scaffold-addons.json" ]

  run bash "$SCRIPT" "$target" --update --with-impeccable --with-superpowers --with-ouroboros
  [ "$status" -eq 0 ]
  grep -q '"superpowers@superpowers-dev": true' "$target/.claude/settings.json"
  grep -q '"ouroboros@ouroboros": true' "$target/.claude/settings.json"
  run bash "$SCRIPT" "$target" --update
  [ "$status" -eq 0 ]
  [ ! -e "$target/.claude/settings.json.new" ]
  run bash "$SCRIPT" "$target" --uninstall --yes
  [ "$status" -eq 0 ]
  [ ! -e "$target/.agents/.scaffold-addons.json" ]
  [ ! -e "$target/.claude/settings.json" ]

  local native="$BATS_TEST_TMPDIR/native"
  mkdir -p "$native"
  run bash "$SCRIPT" "$native" --harness all --dry-run --with-ouroboros --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Would set .pi/mcp.json: ouroboros"* ]]
  [[ "$output" == *"Would set .opencode/opencode.json: ouroboros"* ]]
  [ ! -e "$native/.pi/mcp.json" ]
  [ ! -e "$native/.opencode/opencode.json" ]
  run bash "$SCRIPT" "$native" --harness all --with-ouroboros --yes
  [ "$status" -eq 0 ]
  grep -Fq 'ouroboros-ai[mcp]==0.51.13' "$native/.pi/mcp.json"
  grep -Fq 'ouroboros-ai[mcp]==0.51.13' "$native/.opencode/opencode.json"
  run bash "$SCRIPT" "$native" --update
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" "$native" --uninstall --yes
  [ "$status" -eq 0 ]
  [ ! -e "$native/.pi/mcp.json" ]
  [ ! -e "$native/.opencode/opencode.json" ]
}

@test "bundled add-on preview, pin update and uninstall respect ownership (#220)" {
  command -v python3 >/dev/null || skip "python3 not installed"
  local copy="$BATS_TEST_TMPDIR/source" target="$BATS_TEST_TMPDIR/project"
  mkdir -p "$copy" "$target"
  git -C "$REPO_ROOT" archive HEAD | tar -xf - -C "$copy"
  cp "$SCRIPT" "$copy/bin/agents-scaffold.sh"
  cp "$REPO_ROOT/harnesses/addons.ts" "$copy/harnesses/addons.ts"
  mkdir -p "$copy/presets/addons/payload/impeccable/1.0" "$copy/presets/addons/payload/impeccable/2.0"
  python3 - "$copy/presets/addons/impeccable.json" <<'PY_ADDON'
import json
import sys
from pathlib import Path

harnesses = ("claude", "codex", "agy", "pi", "opencode", "omp")
route = {"via": "files", "scope": "project", "files": {
    ".agents/skills/addon-probe/SKILL.md": "SKILL.md",
    ".agents/skills/addon-probe/notes.md": "notes.md",
}}
manifest = {
    "schema_version": 1, "id": "impeccable", "source": {"kind": "bundled", "pin": "1.0"},
    "license": "MIT", "components": ["skills"], "targets": dict.fromkeys(harnesses, route),
    "unsupported": {}, "verify": "Check addon-probe.", "conflicts": ["dok3-grill-me"],
}
Path(sys.argv[1]).write_text(json.dumps(manifest), encoding="utf-8")
PY_ADDON
  local pin_dir
  for pin_dir in "$copy/presets/addons/payload/impeccable/"*; do
    printf 'fixture %s\n' "${pin_dir##*/}" > "$pin_dir/SKILL.md"
    printf 'identical user file\n' > "$pin_dir/notes.md"
  done

  run bash "$copy/bin/agents-scaffold.sh" "$target" --harness all --lang en --dry-run --with-impeccable
  [ "$status" -eq 0 ]
  [[ "$output" == *"Add-on impeccable@1.0 for omp: files (project)"* ]]
  [[ "$output" == *".agents/skills/addon-probe/SKILL.md"* ]]
  [ -z "$(ls -A "$target")" ]

  mkdir -p "$target/.agents/skills/addon-probe"
  printf 'identical user file\n' > "$target/.agents/skills/addon-probe/notes.md"
  run env AGENTS_SCAFFOLD_NO_SYMLINK=1 bash "$copy/bin/agents-scaffold.sh" "$target" --harness all --lang en --yes --with-impeccable
  [ "$status" -eq 0 ]
  grep -qx 'fixture 1.0' "$target/.agents/skills/addon-probe/SKILL.md"
  grep -qx 'fixture 1.0' "$target/.claude/skills/addon-probe/SKILL.md"
  [ -f "$target/.agents/.scaffold-addons.json" ]

  sed -i.bak 's/"pin": "1.0"/"pin": "2.0"/' "$copy/presets/addons/impeccable.json"
  run env AGENTS_SCAFFOLD_NO_SYMLINK=1 bash "$copy/bin/agents-scaffold.sh" "$target" --update --yes
  [ "$status" -eq 0 ]
  grep -qx 'fixture 2.0' "$target/.agents/skills/addon-probe/SKILL.md"
  grep -qx 'fixture 2.0' "$target/.claude/skills/addon-probe/SKILL.md"

  run bash "$copy/bin/agents-scaffold.sh" "$target" --uninstall --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"Would remove .agents/skills/addon-probe/SKILL.md"* ]]
  [ -f "$target/.agents/skills/addon-probe/SKILL.md" ]

  run bash "$copy/bin/agents-scaffold.sh" "$target" --uninstall --yes
  [ "$status" -eq 0 ]
  [ ! -e "$target/.agents/skills/addon-probe/SKILL.md" ]
  [ ! -e "$target/.claude/skills/addon-probe/SKILL.md" ]
  [ ! -e "$target/.agents/.scaffold-addons.json" ]
  grep -qx 'identical user file' "$target/.agents/skills/addon-probe/notes.md"
}
