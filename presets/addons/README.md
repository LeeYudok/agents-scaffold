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

다른 하네스를 선택하면 원본 설치 절차를 출력한다. `--harness all`에서는 Claude Code 프로젝트 등록과 각 하네스의 안내를 함께 적용한다. `--dry-run`은 설치할 플러그인과 겹치는 스킬 트리거를 표시한다.

설치기는 그 실행에서 만든 파일의 체크섬을 `.agents/.scaffold-addons.json`에 기록한다. 기존 파일은 내용이 같아도 프로젝트 소유로 유지한다. `--update`는 기록된 애드온을 새 매니페스트의 고정 버전과 대조하고, 수정하지 않은 파일만 교체한다. `--uninstall`은 기록과 체크섬이 일치하는 파일만 제거한다. Claude용 스킬 사본을 만든 환경에서는 그 사본에도 같은 규칙을 적용한다.

Claude Code 플러그인도 설치기가 추가한 설정 항목만 기록한다. 갱신과 제거는 기록과 일치하는 항목에 적용한다. 프로젝트가 이미 등록한 마켓플레이스·플러그인, 사용자가 수정한 설정은 보존한다.
