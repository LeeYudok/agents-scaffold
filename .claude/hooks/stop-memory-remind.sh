#!/usr/bin/env bash
# Stop hook — 세션당 1회, 비자명한 학습을 .claude/memory/ 에 저장했는지 리마인드.
# 본체는 stop-memory-remind.ts(bun, #239). bun 이 없으면 세션 구분 없이 1회만 짧게 알린다.
set -uo pipefail

if command -v bun >/dev/null 2>&1; then
  exec bun "$(dirname "${BASH_SOURCE[0]}")/stop-memory-remind.ts"
fi

cat >/dev/null
f="/tmp/claude_memsync_nosession"
[ -f "$f" ] && exit 0
touch "$f"
printf '{"decision":"block","reason":"세션 종료 전: 새로 알게 된 학습을 .claude/memory/ 에 저장했는지 확인. 없으면 그냥 종료."}\n'
