#!/usr/bin/env bash
# Claude Code 는 중립 Markdown 과 같은 형식을 읽는다. 경로만 맞춘다.
# shellcheck disable=SC2154

harness_apply_claude() {
  local kind src dst rel inventory="$TARGET/.claude/.scaffold-definitions" next
  mkdir -p "$TARGET/.claude"
  next="$(mktemp "$inventory.tmp-XXXXXX")"
  for kind in agents rules; do
    for src in "$TARGET/.agents/src/$kind/"*.md; do
      [ -f "$src" ] && [ "${src##*/}" != "README.md" ] || continue
      rel="$kind/${src##*/}"
      dst="$TARGET/.claude/$rel"
      mkdir -p "${dst%/*}"
      install_definition "$src" "$dst"
      printf '%s\n' "$rel" >> "$next"
    done
  done
  if [ -f "$inventory" ]; then
    while IFS= read -r rel; do
      case "$rel" in agents/*/*.md | rules/*/*.md) continue ;; agents/*.md | rules/*.md) ;; *) continue ;; esac
      dst="$TARGET/.claude/$rel"
      [ -f "$dst" ] && [ ! -f "$TARGET/.agents/src/$rel" ] || continue
      backup_definition "$dst"
      rm -f "$dst"
    done < "$inventory"
  fi
  mv -f "$next" "$inventory"
}
