# review

GitHub PR의 변경·연결 이슈를 검토하고, Actions에서 실패한 잡과 로그를 분석한다. 결과는 대화에 리뷰 초안으로 반환한다.

## 설치

```bash
claude plugin marketplace add LeeYudok/agents-scaffold
claude plugin install review@agents-scaffold

codex plugin marketplace add LeeYudok/agents-scaffold
codex plugin add review@agents-scaffold
```

Antigravity·OpenCode·Pi는 [도구별 설치 안내](../../docs/SKILLS.md#antigravityopencodepi에서-플러그인-설치)를 따른다. Antigravity는 플러그인을 켤 때 입력한 토큰을 사용한다. OpenCode와 Pi는 세션을 시작할 때 `GITHUB_MCP_TOKEN`을 읽는다.

| 도구 | 리뷰와 CI 분석 실행 |
|---|---|
| Antigravity | `/pr-review`, `/ci-triage` |
| OpenCode | `/agents-scaffold-pr-review`, `/agents-scaffold-ci-triage` |
| Pi | `/skill:pr-review`, `/skill:ci-triage` |

대상 저장소의 **Pull requests, Issues, Actions 읽기 권한**이 있는 GitHub 개인 액세스 토큰을 `GITHUB_MCP_TOKEN` 환경 변수로 설정한 셸에서 하네스를 실행한다. 토큰은 사용자의 환경에 둔다.

- Claude Code에서 `/review:pr-review <PR URL>`로 변경 내용과 검사 결과를 검토한다.
- `/review:ci-triage <PR 또는 Actions 실행 URL>`로 실패 원인과 로그 근거를 확인한다.
- Codex에서는 두 스킬을 이름으로 호출할 수 있다.

GitHub 공식 MCP의 읽기 전용 주소에 연결하며 PR·이슈·Actions 도구만 요청한다. [GitHub MCP 원격 서버 설정](https://github.com/github/github-mcp-server/blob/main/docs/remote-server.md)

[Privacy](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement)
