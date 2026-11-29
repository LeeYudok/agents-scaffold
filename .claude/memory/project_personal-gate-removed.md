---
name: personal-gate 제거 및 #86 결정
description: 2026-11-29 #188(PR #189)로 personal-gate 훅 제거(on/off/status 유지), #86 외부 진단 도구 제안 미채택
type: project
---

# personal-gate 제거 (#188 / PR #189, 2026-11-29)

- 세션 시작·매 프롬프트·툴 호출마다 사용자 확인을 강제하던 `personal-gate.sh`/`personal-gate.py` 훅과 `hook-adapter.py --gate-only`, `personal-layer.sh use` 를 제거했다.
- 개인 레이어 자체(`.claude/scripts/personal-layer.sh on <NAME> | off | status`, `AGENTS.<NAME>.md` → `CLAUDE.local.md`·`AGENTS.override.md`·`.agents/rules/personal-<name>.md`)는 유지한다.

# 이슈 #86 결정 (2026-11-29)

- 외부 `agent-relay-check` 도구/Actions 연동 제안(#86)은 외부 의존성 배제, `codex debug prompt-input`·`personal-layer.sh` 32 KiB 자체 검증, Codex 0.163.0/0.164.0 버전 고정 한계로 `not planned` 클로즈했다.
