#!/usr/bin/env bash
# PostToolUse hook — 세션 관찰 로그 (instinct-lite).
# 툴 호출을 .claude/memory/observations/<session>.jsonl 에 압축 기록한다.
# Stop 훅(stop-memory-remind.sh)이 이 로그를 근거로 습관(instinct) 추출을 유도한다.
# ECC continuous-learning-v2 의 경량판 — 백그라운드 관찰자 없음. 기록 단계는 bun(observe-lite.ts).
set -uo pipefail

input="$(cat)"
[ -z "$input" ] && exit 0

root="${CLAUDE_PROJECT_DIR:-.}"
dir="$root/.claude/memory/observations"
mkdir -p "$dir" 2>/dev/null || exit 0

# 7일 지난 로그 정리 (하루 1회)
marker="$dir/.last-prune"
if [ ! -f "$marker" ] || [ -n "$(find "$marker" -mtime +1 2>/dev/null)" ]; then
  find "$dir" -name "*.jsonl" -mtime +7 -delete 2>/dev/null || true
  touch "$marker" 2>/dev/null || true
fi

# 요약·마스킹·기록은 observe-lite.ts 가 한다(#239). bun 이 없으면 기록을 건너뛴다(best-effort).
command -v bun >/dev/null 2>&1 || exit 0
printf '%s' "$input" | bun "$(dirname "${BASH_SOURCE[0]}")/observe-lite.ts" "$dir" 2>/dev/null || true

exit 0
