# toolbox

agents-scaffold 메인테이너 환경 전용 스킬 묶음이다(`--with-personal-skills` 와 같은 목록). 특정 서버·계정·사내 도구·Hugo 블로그를
전제하는 내용이 있어 범용 묶음과 나눴다. 스킬 본문은 한국어다.

<!-- skills:start — scripts/dev/build-plugins.ts 가 skills.yaml 에서 생성한다 -->
스킬 13개(skills.yaml 그룹 `personal`):

- `dok3-orchestrator`
- `dok3-hugo-tech-blog`
- `dok3-agents-mem`
- `dok3-claude-auth-sync`
- `dok3-doksam-ui`
- `dok3-finguard`
- `dok3-git-ship`
- `dok3-git-sync`
- `dok3-naver-blog`
- `dok3-script-editor`
- `dok3-sdlc-orchestrator`
- `dok3-session-recording`
- `dok3-thesis`
<!-- skills:end -->

```bash
claude plugin install toolbox@agents-scaffold
codex plugin add toolbox@agents-scaffold
```

[Antigravity·OpenCode·Pi 설치](../../docs/SKILLS.md#antigravityopencodepi에서-플러그인-설치)

`skills/` 는 원본 `LeeYudok/skills` 의 `skills/<이름>/`(그룹 `personal`) 에서 `scripts/dev/build-plugins.ts` 가 생성한 사본이다.
여기를 직접 고치지 말고 원본을 고친 뒤 다시 생성한다(CI 가 드리프트를 막는다).
