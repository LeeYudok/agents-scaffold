# agents-scaffold — 폐쇄망·Windows 설치

인터넷이 막힌 환경(폐쇄망)에서 설치하는 절차. 개요는 [README](../README.ko.md) 참조.
원격 설치(`curl | bash`)는 GitHub 에서 템플릿을 받아오므로 폐쇄망에서는 동작하지 않는다 —
대신 인터넷 PC 에서 **번들**을 만들어 반입한다. 번들을 풀어 그 안의 스크립트를 실행하면
다운로드는 일어나지 않는다.

## 전제 — Windows 는 Git Bash 필수

부트스트랩 스크립트와 `.claude/hooks/*.sh` 는 전부 bash 다. Windows 에서는
**Git for Windows(Git Bash)** 가 있어야 한다. WSL 의 `bash.exe` 는 파일시스템 경로 체계가
달라 쓰지 않는다. Claude Code 도 Windows 에서 Git Bash 로 훅·셸을 실행한다.

| 필요한 것 | 용도 | 반입할 설치 파일 |
|---|---|---|
| Git for Windows | bash·git·sed·awk·tar·sha256sum 일체 | [git-scm.com/downloads/win](https://git-scm.com/downloads/win) — 64-bit Standalone Installer |
| bun | 훅 어댑터(`hook-adapter.ts`)·보조 훅·설치 선택 기록·애드온 관리 | [github.com/oven-sh/bun/releases](https://github.com/oven-sh/bun/releases) — `bun-windows-x64.zip` |
| Python 3 (선택) | `.claude/scripts/knowledge_graph.py` 만 | [python.org/downloads/windows](https://www.python.org/downloads/windows/) — Windows installer (64-bit) |
| agents-scaffold 번들 | 템플릿 본체 | 아래 1단계에서 생성 |

스택별 도구(`go`, `cargo`, `ruff` 등)는 pre-commit 게이트가 **있을 때만** 쓴다 — 없으면
해당 검사를 건너뛴다. 사내 미러에서 따로 반입한다.

Git for Windows 설치는 [LeeYudok/dotfiles](https://github.com/LeeYudok/dotfiles) 의 `windows/install-git.cmd` 로 자동화할 수 있다 — 그 레포를 함께 반입해
설치 파일을 `windows\offline\` 에 두고 실행하면 관리자 권한 없이 무인 설치하고 Git Bash 용 `~/.bashrc` 까지
맞춘다(서명 검사·SHA-256 출력 포함, 자세한 동작은 그 레포 README 의 "Windows 폐쇄망"). 이 번들에는 들어 있지 않다.

## 1. 번들 만들기 (인터넷 PC)

```bash
git clone https://github.com/leeyudok/agents-scaffold.git
cd agents-scaffold
scripts/make-offline-bundle.sh            # 특정 태그면 --ref v1.2.0
```

`dist/` 에 세 파일이 생긴다: `agents-scaffold-offline-<버전>.zip`, 같은 이름의 `.tar.gz`,
`SHA256SUMS`. 번들은 **커밋된 내용만** 담는다(`git archive`). Windows 에서 만들어도
`.gitattributes` 가 적용돼 `*.sh` 는 LF 로 담긴다.

## 2. 반입 후 무결성 확인

```bash
# Git Bash
cd <반입 폴더> && sha256sum -c SHA256SUMS
```

```bat
rem cmd — 출력 해시를 SHA256SUMS 의 값과 비교
certutil -hashfile agents-scaffold-offline-<버전>.zip SHA256
```

## 3. 압축 해제

탐색기 "압축 풀기" 또는 `tar -xf agents-scaffold-offline-<버전>.zip`(Windows 10 이상 내장
`tar` 가 zip 도 푼다). `agents-scaffold/` 폴더 하나가 생긴다.

## 4. 설치

**Git Bash**:

```bash
bash agents-scaffold/bin/agents-scaffold.sh /c/work/myproj --stack springboot --yes
```

**cmd / PowerShell** — 런처가 Git Bash 를 찾아 대신 실행한다:

```bat
agents-scaffold\bin\agents-scaffold.cmd C:/work/myproj --stack springboot --yes
```

- 런처는 `AGENTS_SCAFFOLD_BASH` → `CLAUDE_CODE_GIT_BASH_PATH` → `%ProgramFiles%\Git` →
  `%LOCALAPPDATA%\Programs\Git` → `where git` 순으로 `Git\bin\bash.exe` 를 찾는다. 설치 위치가
  다르면 `set AGENTS_SCAFFOLD_BASH=D:\tools\Git\bin\bash.exe`.
- 대상 경로는 슬래시(`C:/work/myproj`)로 적는 편이 안전하다.
- 옵션은 온라인 설치와 같다 → [OPTIONS.md](OPTIONS.md).
- `bin/agents-scaffold.sh` 만 따로 복사해 실행하면 안 된다 — 옆에 `.claude/`·`presets/` 가
  없으면 원격 설치로 폴백해 다운로드를 시도하고 실패한다. 반드시 풀어 둔 트리 안에서 실행.

설치하면 대상 레포의 `.gitattributes` 에 훅 LF 고정 규칙(`.claude/hooks/*.sh text eol=lf`)이
추가된다. 팀원이 `core.autocrlf=true` 로 체크아웃해도 훅이 CRLF 로 깨지지 않게 하기 위함이다.

## 5. Windows 의 `bun`

훅 어댑터·보조 훅과 설치 스크립트의 기록·애드온 처리는 `bun` 으로 돈다(#237, #239, #240).

1. `bun-windows-x64.zip` 을 풀어 `bun.exe` 를 PATH 에 있는 폴더(예: `%USERPROFILE%\.bun\bin`)에 둔다
2. Git Bash 에서 확인: `bun --version`

`.cmd` 런처는 이 확인을 대신 해 주고, 실패하면 경고만 띄우고 설치는 계속한다. bun 이 없으면 훅 어댑터를
만들지 않고, `observe-lite` 는 기록을 건너뛰며, 애드온(`--addon`)은 설치하지 못한다.

`knowledge_graph.py` 를 쓰려면 `python3` 도 필요하다. python.org 설치본은 `python3` 를 만들지 않고, PATH 의
`...\WindowsApps\python3.exe` 는 Microsoft Store 스텁이라 폐쇄망에서 실패한다. **앱 실행 별칭**에서
`python3.exe` 를 끄고 설치 폴더의 `python.exe` 를 `python3.exe` 로 복사한다.

## 6. 스킬 링크 — 환경에 따라 달라진다 (#61)

설치 스크립트는 `.claude/skills` 를 원본 `.agents/skills` 를 가리키는 심볼릭 링크로 만든다. Windows 에서
링크가 되는지는 **PC 정책에 달려 있고, 망 환경과 시점에 따라 달라질 수 있다.** 외부망 PC 는 일부 제한,
내부망 PC 는 통제가 강해, 링크에 필요한 개발자 모드(또는 관리자 권한)·`core.symlinks` 설정을 켤 수 있는지가
PC 마다 다르다. 그래서 링크를 만들 수 없으면 설치 스크립트가 자동으로 사본을 두고, pre-commit 게이트가
스테이징된 사본과 원본의 일치를 검사한다.

- 링크 가능 PC: 개발자 모드를 켜고 `git config --global core.symlinks true`, Git Bash 에서
  `export MSYS=winsymlinks:nativestrict` 후 설치·clone 한다.
- 링크 불가 PC: 사본으로 운영한다. 스킬은 `.agents/skills` 에서만 고치고 같은 파일을 `.claude/skills` 의
  같은 경로에 복사한 뒤, 두 경로를 파일 단위로 스테이징한다
  (`git add -- .agents/skills/<경로> .claude/skills/<경로>` — 디렉터리째 `git add` 는 다른 작업까지 흡수한다).
- 링크 가능 PC 와 불가 PC 가 같은 레포를 쓰면 처음부터 `AGENTS_SCAFFOLD_NO_SYMLINK=1` 로 설치해 사본
  모드로 통일한다. 링크로 커밋된 레포를 링크 불가 PC 에서 clone 하면 `.claude/skills` 가 경로 문자열이 든
  일반 파일이 되어 Claude Code 가 스킬을 찾지 못한다(게이트가 경고).

## 7. 업데이트

새 번들을 같은 방식으로 반입·해제한 뒤 `--update` 로 실행한다.

```bash
bash agents-scaffold/bin/agents-scaffold.sh --update /c/work/myproj
```

## 문제 해결

| 증상 | 원인 → 조치 |
|---|---|
| `$'\r': command not found` | 훅이 CRLF 로 체크아웃됨 → `.gitattributes` 규칙 확인 후 `git add --renormalize .claude/hooks && rm .claude/hooks/*.sh && git checkout -- .claude/hooks` |
| `Error: template download failed` | 스크립트를 번들 트리 밖에서 실행 → 4단계 주의사항 참조 |
| `Git Bash not found` | Git for Windows 미설치 또는 비표준 경로 → `AGENTS_SCAFFOLD_BASH` 지정 |
| 훅이 조용히 아무것도 안 함 | Git Bash 에서 `bun` 을 못 찾음 → 5단계 |
| 게이트 경고 `.claude/skills is a plain file` | 링크로 커밋된 레포를 링크 불가 PC 에서 clone → 6단계(사본 모드로 통일) |
| 게이트 차단 `staged .claude/skills (copy) differs` | 사본만 고쳤거나 한쪽만 스테이징·삭제 → 메시지에 나열된 파일을 6단계대로 맞춘 뒤 파일 단위로 스테이징 |
| Claude Code 가 Git Bash 를 못 찾음 | 비표준 경로면 환경변수 `CLAUDE_CODE_GIT_BASH_PATH` 에 `bash.exe` 전체 경로 지정 |

Claude Code 자체의 폐쇄망 설치는 이 문서 범위 밖이다.
