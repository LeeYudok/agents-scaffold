# 선택 설치 매니페스트

애드온은 모두 기본값이 꺼져 있다. 설치 또는 `--update`에 `--with-<id>`를 주면 해당 애드온만 선택한다. `--dry-run`을 함께 쓰면 하네스별 설치 경로와 파일을 출력한다.

매니페스트는 `presets/addons/<id>.json`에 하나씩 둔다. 설치기는 Python 표준 라이브러리로 JSON을 읽는다. 애드온을 선택하지 않은 기본 설치에는 이 처리 단계가 없다.

| 필드 | 의미 |
| --- | --- |
| `schema_version`, `id` | 형식 버전 `1`과 파일명에 맞는 애드온 ID |
| `source` | 출처 유형 `kind`, 고정 버전이나 로컬 상태를 나타내는 `pin`, 공개 저장소가 있으면 `repo` |
| `license`, `components` | 라이선스와 구성요소. 확인하지 못한 라이선스는 `unconfirmed` |
| `targets` | `claude`, `codex`, `agy`, `pi`, `opencode`, `hermes`별 설치 방식 |
| `unsupported` | 구성요소별로 지원하지 않는 하네스 목록 |
| `verify`, `conflicts` | 사용자 확인 절차와 겹치는 스킬 트리거 |

하네스별 `via: "guide"`는 `scope`와 `message`를 지정한다. PAE는 사용자 범위의 로컬 마켓플레이스를 안내한다. dok3orchestrator는 로컬 실행 파일을 확인하고 등록 방법을 안내한다. ECC는 필요한 원본을 읽을 수 있는 경로를 안내한다. 이 세 방식은 프로젝트에 애드온 파일이나 설치 기록을 만들지 않는다.

`via: "files"`는 `scope: "project"`와 목적지→원본 파일을 담은 `files` 객체가 필요하다. `source.kind`는 `bundled`로 두고 원본을 `payload/<id>/<pin>/`에 둔다. 목적지는 `.agents/skills/<name>/` 아래 일반 파일이다. 세 하네스 이상에서 같은 파일을 요청해도 설치기는 동일한 파일을 한 번만 기록한다.

Impeccable, Superpowers, Ouroboros는 Claude Code에서 `via: "claude-plugin"`과 `scope: "project"`를 사용한다. `source.pin`은 원본 마켓플레이스의 태그나 커밋이다. 설치기는 `.claude/settings.json`의 `extraKnownMarketplaces`와 `enabledPlugins`에 항목을 추가한다. 프로젝트를 신뢰한 뒤 Claude Code가 원본 플러그인을 받는다. Impeccable의 디자인 훅과 Superpowers의 시작 훅은 각 플러그인이 제공한다. Ouroboros의 MCP 실행에는 `uvx`와 Python 3.12 이상이 필요하다.

Ouroboros를 Pi 또는 OpenCode에서 선택하면 `via: "project-mcp"`로 프로젝트 MCP를 등록한다. Pi는 `.pi/mcp.json`, OpenCode는 `.opencode/opencode.json`을 사용한다. 등록된 서버는 `uvx`로 매니페스트 버전을 받아 실행한다. `--harness all`에서는 Claude Code 플러그인과 두 프로젝트 MCP를 함께 등록한다. `--dry-run`은 변경할 파일과 겹치는 스킬 트리거를 표시한다.

## Pi·OpenCode·agy

| 도구 | Pi 1.8 | OpenCode 2.4 | agy 1.5 |
| --- | --- | --- | --- |
| Impeccable | 원본의 `.pi/skills/impeccable`을 프로젝트에 복사하고 신뢰 설정 | 원본의 `.opencode/skills/impeccable`과 `.opencode/commands/impeccable.md`를 프로젝트에 복사 | 원본의 `.agent/skills/impeccable`을 작업공간에 복사 |
| Superpowers | `pi install git:github.com/obra/superpowers@v7.0.2 -l --approve` | 프로젝트 설정의 `plugins` 배열에 `superpowers@git+https://github.com/obra/superpowers.git#v7.0.2` 추가 | 원본 v7.0.2의 `.antigravity-plugin`, `assets`, `skills`를 작업공간 `.agents/plugins/superpowers/`에 복사 |
| Ouroboros | `--with-ouroboros`로 등록 후 프로젝트를 신뢰하고 `pi mcp list` | `--with-ouroboros`로 등록 후 OpenCode 세션의 MCP 목록에서 확인 | Ouroboros 실행기의 `antigravity` 워커로 사용 |

Impeccable의 수동 복사는 스킬과 OpenCode 명령을 제공한다. Superpowers는 원본 패키지가 제공하는 구성요소를 사용한다. Pi의 Ouroboros MCP 도구는 프로젝트 신뢰 후 바로 조회할 수 있고, `/ooo` 단축 명령은 원본 Pi 브리지가 제공한다. [Impeccable 배포](https://github.com/pbakaus/impeccable/blob/d4dcd9d717d126dd95eb2b16fa8cde0b78296b16/README.md) · [Superpowers 배포](https://github.com/obra/superpowers/tree/v7.0.2) · [Ouroboros Pi 안내](https://github.com/Q00/ouroboros/blob/v0.51.13/docs/getting-started.md) · [agy 워커 안내](https://github.com/Q00/ouroboros/blob/v0.51.13/docs/runtime-guides/antigravity.md)

OpenCode 2.x에서는 Ouroboros 서브프로세스 모드를 사용한다. Ouroboros 0.51.13 브리지는 개별 TypeScript 파일과 V1 `server` 진입점을 등록하고, OpenCode 2.x는 디렉터리와 V2 `setup` 또는 `effect` 진입점을 요구한다. 이 프로젝트 등록은 MCP 도구를 제공하며, 작업은 OpenCode 서브프로세스에서 실행된다. 기존에 Ouroboros 브리지 모드를 설정했다면 사용자 범위에서 `ouroboros setup --runtime opencode --opencode-mode subprocess --non-interactive`로 전환한 뒤 OpenCode를 재시작한다. [Ouroboros OpenCode 모드](https://github.com/Q00/ouroboros/blob/v0.51.13/docs/runtime-guides/opencode.md) · [OpenCode 2.x 플러그인 설치](https://github.com/obra/superpowers/blob/v7.0.2/.opencode/INSTALL.md)

기존 OpenCode JSONC나 루트 `opencode.json`에 Ouroboros 등록이 있으면 해당 파일에서 설정을 관리한다. 프로젝트 MCP를 수동으로 등록할 때 OpenCode의 `mcp.ouroboros`에 다음 항목을 넣는다.

```json
{
  "type": "local",
  "command": ["uvx", "--isolated", "--python", ">=3.12", "--from", "ouroboros-ai[mcp]==0.51.13", "ouroboros", "mcp", "serve", "--runtime", "opencode", "--llm-backend", "opencode"],
  "timeout": 300000
}
```

설치기는 그 실행에서 만든 파일의 체크섬을 `.agents/.scaffold-addons.json`에 기록한다. 기존 파일은 내용이 같아도 프로젝트 소유로 유지한다. `--update`는 기록된 애드온을 새 매니페스트의 고정 버전과 대조하고, 수정하지 않은 파일만 교체한다. `--uninstall`은 기록과 체크섬이 일치하는 파일만 제거한다. Claude용 스킬 사본을 만든 환경에서는 그 사본에도 같은 규칙을 적용한다.

Claude Code 플러그인과 프로젝트 MCP도 설치기가 추가한 설정 항목만 기록한다. 갱신과 제거는 기록과 일치하는 항목에 적용한다. 프로젝트가 이미 등록한 마켓플레이스·플러그인·MCP와 사용자가 수정한 설정은 보존한다.
