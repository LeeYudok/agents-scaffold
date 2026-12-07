# toolbox

agents-scaffold 메인테이너 환경 전용 스킬 묶음이다(`--with-personal-skills` 와 같은 13개). dok3-hugo-tech-blog·git-sync·
git-ship·claude-auth-sync·finguard·doksam-ui·script-editor·sdlc-orchestrator·session-recording·agents-mem·naver-blog·dok3-orchestrator·dok3-thesis
를 담고, 특정 서버·계정·사내 도구·Hugo 블로그를 전제하는 내용이 있어 범용 묶음과 나눴다. 스킬 본문은 한국어다.

```bash
claude plugin install toolbox@agents-scaffold
codex plugin add toolbox@agents-scaffold
```

[Antigravity·OpenCode·Pi 설치](../../docs/SKILLS.md#antigravityopencodepi에서-플러그인-설치)

`skills/` 는 원본 `LeeYudok/skills` 의 `skills/<이름>/`(그룹 `personal`) 에서 `scripts/dev/build-plugins.py` 가 생성한 사본이다.
여기를 직접 고치지 말고 원본을 고친 뒤 다시 생성한다(CI 가 드리프트를 막는다).
