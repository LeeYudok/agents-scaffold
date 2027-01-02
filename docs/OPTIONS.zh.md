# agents-scaffold — 全部选项

`bin/agents-scaffold.sh` 的全部选项。概览请见 [README](../README.zh.md)。

## 技术栈预设

| 预设 | 规则文件 | pre-commit 门禁 |
|--------|-----------|-----------------|
| `nextjs` | nextjs.md (paths: app/**, components/**) | `tsc --noEmit` |
| `springboot` | springboot.md (paths: src/main/java/**) | `gradle testClasses` / `mvn test-compile`（完整测试需 `SPRINGBOOT_GATE_TESTS=1`） |
| `javaweb` | javaweb.md (paths: src/main/java/**, **/*.jsp) | maven/gradle/ant compile（自动检测） |
| `bun` | bun.md (paths: **/*.ts) | `bunx tsc --noEmit` |
| `python` | python.md (paths: **/*.py) | `ruff check`；项目配置了 `mypy` 时才运行 |
| `go` | go.md (paths: **/*.go) | `go build ./...` + `vet` + `golangci-lint` |
| `rust` | rust.md (paths: src/**/*.rs, **/*.rs) | `cargo check` + `clippy` |
| `android` | android.md (paths: **/*.kt) | `./gradlew ktlintCheck detekt` |
| `flutter` | flutter.md (paths: **/*.dart, pubspec.yaml) | `dart format` + `flutter analyze` + `test` |
| `ruby-rails` | ruby-rails.md (paths: app/**/*.rb, config/**/*.rb, Gemfile) | `rubocop` + `rspec` |
| `dotnet` | dotnet.md (paths: **/*.cs, **/*.csproj, appsettings*.json) | `dotnet build` + `format --verify-no-changes` + `test` |
| `php-laravel` | php-laravel.md (paths: app/**/*.php, routes/**/*.php, composer.json) | `composer validate` + `pint --test` + `phpunit` |
| `ops` | ops.md (paths: Dockerfile, docker-compose*, quadlet/**, ansible/**) | — |

`--list-stacks` 会逐行打印这些名称。不在列表中的名称会报错（exit 1），打印可用的技术栈，并且不安装任何内容 — 以前只是警告。

## Forge 预设（`--forge`）

注入与你所用 forge 匹配的 issue/PR 工作流。在技术栈预设之前合并。

| 预设 | CLI | PR/MR | issue 关闭 |
|--------|-----|-------|-------------|
| `github`（默认） | `gh` | PR | 合并时通过 `Closes #N` **自动关闭** |
| `gitlab` | `glab` | MR | `Closes #N` 自动关闭有效 —— 合并后需确认，仍处于 open 时才手动关闭 |

注入的文件：`.claude/rules/forge.md`（始终加载），以及
`.claude/commands/fix-issue.md` 和 `sdlc-cycle.md` 的 forge 变体（覆盖基础版本）。
基础文件保持 forge 中立（"issue / PR·MR"）。

## 挑选需求打磨工具

实现之前打磨需求的手段有三种，**性质各不相同，按任务挑选**。内置的只有 `dok3-grill-me`，另外两个需单独安装。

| | `dok3-grill-me` | superpowers | Ouroboros |
|---|---|---|---|
| **范围** | 仅拷问 | 覆盖整个工作流 | 拷问 → 规格 → 执行 → 评估 循环 |
| **状态** | 止于对话之内 | 对话 + 文件产物 | 由 MCP 服务器持久管理 |
| **重量** | 轻 | 中 | 重 — 每个问题都会 fanout 子代理 |
| **安装** | **内置**（`.claude/skills/dok3-grill-me/`） | 插件 [obra/superpowers](https://github.com/obra/superpowers) | 市场 [Q00/ouroboros](https://github.com/Q00/ouroboros)（附带 MCP 服务器） |

**选择标准**

- 方向已定的功能，想找出规格中的漏洞 → **`dok3-grill-me`**。无需安装，一轮对话即可。
- 一张白纸需要发散再收敛，并留下文档产物 → **superpowers 的 `brainstorming`**。
- 需求模糊的大型工作，需要**先规格化，再以循环方式执行与评估** → **Ouroboros**。会话中断后状态仍在，但 token 成本三者中最高。

按重量逐级升级，且**只向上走** — 轻量方案够用的任务上动用 Ouroboros 只会推高成本。三者即便都已安装也不会自动触发，由使用者按任务选定。

## 可选扩展

使用 `--with-pae`、`--with-dok3orchestrator` 或 `--with-ecc` 查看本地安装或按需使用说明。所有扩展默认关闭。搭配 `--dry-run` 可预览各运行时的处理方式。[扩展清单](../presets/addons/README.md)

选择 `--with-impeccable`、`--with-superpowers` 或 `--with-ouroboros` 可在 Claude Code 的项目设置中注册指定版本的插件。信任项目后可在 `/plugin` 中查看。在 Pi 和 OpenCode 中，`--with-ouroboros` 也会注册项目级 MCP 服务。OpenCode 2.x 通过 Pi 运行 Ouroboros 任务并调用模型，Antigravity 则作为 Ouroboros 的工作代理。其他组合会显示官方安装说明。Ouroboros 的 MCP 服务需要 `uvx` 和 Python 3.12 或更高版本。

## Harness（`--harness`）

| 取值 | 目标 | 行为 |
|---|---|---|
| `claude`（默认） | Claude Code | 完整安装 — 含 settings.json 钩子绑定、子代理、斜杠命令、workflows |
| `codex` | Codex | 安装 `AGENTS.md`、skills 与共享 rules/hooks/memory，生成 `.codex/agents` TOML（#64）与 `.codex/hooks.json`（#65），并移除 Claude 专用层（commands、workflows） |
| `agy` | Antigravity | 在 `codex` 的共享布局之外，从 `.claude/` 生成 `.agents/rules`（`trigger: glob`，#63）、`.agents/agents`（#64）与 `.agents/hooks.json`（#65） |
| `pi` | Pi | 安装共用说明、技能和 Git pre-commit 钩子 |
| `opencode` | OpenCode | 安装共用说明、技能、Git pre-commit 钩子和 `.opencode/agents/` |
| `omp` | omp (oh-my-pi) | 安装共用说明、技能、Git pre-commit 钩子以及 `.omp/rules/` 和 `.omp/agents/` |
| `all` | 混合团队 | `claude` 的全部内容 + 所有适配器（agy 规则、Codex 与 agy 子代理和钩子）。skills 布局与 harness 无关（#61） |

**skills 只有一个源（#61）。** 无论使用哪个 harness，skills 只存放在 `.agents/skills/`（Codex、agy 的原生路径）一处，Claude Code 通过符号链接 `.claude/skills -> ../.agents/skills` 读取同一份文件（claude 2.1.318 实测 — 只有 `.agents/skills` 而没有链接时，Claude Code 找不到任何 skill）。两份副本不会再分叉，日后加入其他 harness 也无需重新安装。

- 无法创建符号链接的环境（如 Windows Git Bash 默认设置），或设置了 `AGENTS_SCAFFOLD_NO_SYMLINK=1` 时，`.claude/skills` 为副本。已暂存的副本与源不一致时，pre-commit 门禁会拦截提交（基于索引比较，`__pycache__` 等未跟踪文件不计入）。能否创建链接可能因环境而异（如网络隔离 PC 的策略）— 见 [OFFLINE_INSTALL.en.md](OFFLINE_INSTALL.en.md) 第 6 步。
- Git for Windows 在 `core.symlinks=false` 下检出时，链接会变成内含路径字符串的普通文件。此时 Claude Code 找不到 skills，门禁会给出警告 — 执行 `git config core.symlinks true` 后重新检出。
- 安装前已存在的真实目录 `.claude/skills` 会被移入 `.agents/skills` 并改为链接。若同一路径的内容与 `.agents/skills` 不同，则以 `.agents/skills` 为源，旧目录保留为 `.claude/skills.pre-ssot-<时间戳>/`。
- rules 与子代理不做链接：`.codex/rules` 是命令执行策略，agy 的 `.agents/rules` 不理解 Claude 的 `paths:` 条件加载，Claude 的 `.md` 与 Codex 的 `.toml` 子代理格式也不同。它们改为在安装与 `--update` 时按各 harness 的格式生成（#63、#64）。

六种 harness 都直接读取根目录的 `AGENTS.md`。OpenCode 也会发现 `.agents/skills/` 中的技能。详见 OpenCode 的[说明文件](https://opencode.ai/docs/instructions/)和[技能](https://opencode.ai/docs/skills/)文档。

**保障分为两级（#21）** — 不是"支持/不支持"的二分法。

| 级别 | 成立的内容 | 适用 harness |
|---|---|---|
| **baseline** | `AGENTS.md` 正文中的 P0/P1（含所选技术栈的 P0）+ **真正的 `.git/hooks/pre-commit` 门禁** + CI | **全部 harness，与 `--harness` 取值无关。** 无论 harness 读取什么，也无论是否由人在终端直接提交，门禁都会生效 |
| **full** | baseline + 该 harness 的原生层（子代理、skills、斜杠命令、按路径的条件加载、lifecycle 钩子） | 仅限适配器经过实测验证的 harness |

git 钩子**与 harness 无关，始终接入**（#21）。Claude Code 的 `PreToolUse` 钩子只在该会话通过 Bash 工具提交时触发，因此它属于早期反馈层而非强制线 — 决定性的强制线放在 harness 之外（`.git/hooks` + CI）。已存在的 pre-commit 钩子不会被覆盖，只会给出警告，并告诉你需要加进去的那一行。钩子会写到 git 实际执行的位置 — worktree、submodule（`.git` 是文件）以及 `.husky` 这类 `core.hooksPath` 目录都能处理 — 并且 `--update` 会接上缺失的钩子（#106）。见 [TROUBLESHOOTING.en.md](TROUBLESHOOTING.en.md#an-existing-pre-commit-hook-or-husky)（英文）。

所选技术栈的 P0 会**直接插入 `AGENTS.md` 正文**，不依赖 `.claude/rules/` 引用链接，因此在不加载 `.claude/` 的 harness 上同样可达。未选择的技术栈不会被插入（Codex 指令合计默认上限为 32KiB — 以避免 context flooding）。

### 实测验证（2026-11-04）

| Harness | 实测版本 | 级别 | baseline | full 层已确认 / 未确认的内容 |
|---|---|---|---|---|
| Claude Code | 2.1.318 | **full** | 成立 | `.claude/rules/*.md` 的 `paths:` 条件加载、子代理、skills、`settings.json` 钩子 — 均已对照[官方文档](https://code.claude.com/docs/en/memory.md)确认 |
| Codex | codex-cli 0.172.0 | **baseline** | 成立 | 已实测 `AGENTS.md`、内联技术栈 P0、`.agents/skills`、`.env` 门禁、`.codex/agents` 子代理（仅受信任项目）、`.codex/hooks.json` 钩子（需项目信任与钩子定义信任）以及按 cwd 加载的子目录 `AGENTS.md`。没有按文件路径的条件指令 |
| Antigravity | agy 1.5.0 | **baseline** | 成立 | 以 headless（`-p`）实测 `AGENTS.md`、内联技术栈 P0、`.agents/skills`、`.env` 门禁、`.agents/agents` 子代理与 `.agents/hooks.json` 钩子（无信任确认即执行）。**`.agents/rules` 中的 `trigger: glob` 规则在 1.5.0 上即使读取了匹配文件也不会加载**（1.4.2 及以前为 pass，`always_on` 正常，#90）。子目录 `AGENTS.md` 仅按 cwd 加载 |
| Pi | pi 1.8.0 | **baseline** | 成立 | 官方文档确认：无需信任即加载 `AGENTS.md`，发现 `.agents/skills`（需项目信任），`.env` 门禁生效。无 glob 规则、内置子代理或 JSON 钩子 |
| OpenCode | opencode 2.7.0 | **baseline** | 成立 | 官方文档与实测确认：发现 `AGENTS.md` 与 `.agents/skills`（2.4.5 无重复），生成 `.opencode/agents`，`.env` 门禁生效。无 glob 规则适配器或 JSON 钩子 |
| omp (oh-my-pi) | omp 19.9.1 | **baseline** | 成立 | 实测（2027-01-02）：`omp render-system` 已加载 `AGENTS.md`、`.agents/skills`、`.omp/rules` 和 `.omp/agents`，`.env` 门禁生效。无 JSON 钩子 |

Codex（codex-cli 0.172.0）与 agy（1.5.0）会在不调用任何工具的情况下自动加载各自模式产物中的 AGENTS.md 与内联技术栈 P0，并且只发现 `.agents/skills` 下的仓库 skills；两者都不会发现 `.claude/skills`。agy 1.2.7 的 headless 模式既不加载 `AGENTS.md` 也不加载 `GEMINI.md`，该问题已在 1.2.16 中解决。即使模型遗漏规则，git 钩子仍会以 exit 2 拦截已暂存的 `.env`。

支持状态的单一真实来源是 [`docs/harness-matrix.json`](harness-matrix.json)。本表会与该 manifest 对照，并由 CI 中的 `scripts/dev/check-harness-matrix.py` 检查 — 若某项判定缺少证据或版本不一致，**构建将失败**。若某个 `full` 等级超过 90 天未重新实测，每周运行的 `harness-matrix` 工作流会失败；拉取请求只在到期前 14 天起给出警告。重新实测请运行 `scripts/dev/spike-codex-contract.sh --dynamic` 与 `scripts/dev/spike-agy-contract.sh --dynamic`。

**agy 规则适配器（#63）。** 使用 `--harness agy|all` 时，会把 `.agents/src/rules/*.md` 生成为 `.agents/rules/*.md`。有 `paths:` 时变为 `trigger: glob` + `globs:`，没有时变为 `trigger: always_on`。模式按 agy 1.2.16 的实测转换：含斜杠的相对模式（`src/**`）改为 `**/src/**`，不含斜杠的模式（`Dockerfile`、`*.py`）按文件名匹配，保持不变。多个模式用逗号连接且不加空格（逗号后的空格会成为下一个模式的一部分，导致无法匹配）。`.agents/src/rules` 是源；`--update` 会重新生成（已有项目用 `--update --harness agy` 首次生成），并删除源已不存在的生成文件。没有生成标记的同名文件（用户自有）不会被改动。

**子代理适配器（#64）。** 把 `.agents/src/agents/*.md` 生成为 Codex（`--harness codex|all`）用的 `.codex/agents/<名称>.toml` 与 agy（`--harness agy|all`）用的 `.agents/agents/<名称>.md`。Codex 使用 `name`、`description`、`developer_instructions`（正文原样放入 TOML 字面量字符串 `'''`），正文含 `'''` 时给出警告并跳过。agy 只保留 `name` 与 `description` —— frontmatter 中若有 Claude 的 `tools`、`model`、`memory`，agy 1.2.16 会静默丢弃该代理（实测）。工具与模型继承各 harness 的默认值，正文中 Claude 专用的指示保持原样。`.claude/agents` 保存生成的兼容副本。Codex 只在受信任项目中加载 `.codex/` 层，生成文件本身不会使其生效。更新规则与规则适配器相同（`--update` 重新生成、删除源已不存在的生成文件、保留无标记的用户文件，已有项目用 `--update --harness codex|agy|all` 首次生成）。

**钩子适配器（#65 #201）。** 钩子写在运行时中立的源 `.agents/src/hooks.json`（脚本在 `.claude/hooks/*`），由 `.claude/hooks/hook-adapter.ts` 生成 Claude `.claude/settings.json` 的 `hooks`、Codex（`--harness codex|all`）用的 `.codex/hooks.json` 与 agy（`--harness agy|all`）用的 `.agents/hooks.json`。没有该源的旧安装由 `--update` 把 `settings.json` 的钩子迁移过去；此后 `settings.json` 的 `hooks` 与源不一致时，先备份再重写。运行时同一个适配器把 harness 的输入转换为 Claude 格式、调用原脚本，并把应答转换回去（2026-10-04 实测）：

- Codex 的输入与 Claude 几乎相同。shell 为 `Bash`，文件编辑为 `apply_patch`（从补丁文本按文件拆分，以 `Edit` 传入）。Codex 原样接受 Stop 的 `{"decision":"block"}` 并再运行一轮。需要项目信任与钩子定义信任（`/hooks` 审查）才会执行。
- agy 的输入为 camelCase（`conversationId`、`toolCall`）。`run_command` 转为 `Bash`，`write_to_file` 等转为 `Write`/`Edit`，Stop 的 `block` 转为 agy 的 `continue`。不传命令输出，因此测试结果通知无法判定成败。**无需信任确认即执行**（克隆即会运行仓库的 `.claude/hooks/*` —— `security-audit` 会扫描）。
- 不迁移：PreToolUse 提交门禁（由 `.git/hooks` 负责）与 prompt 类型钩子，以及带 matcher 的非工具事件（SessionStart `compact` 压缩提醒，#72）。
- 适配器需要 `bun`（没有时跳过生成，#237）。`.claude/settings.json` 是旧安装的迁移来源，codex/agy 模式也会保留。
- Stop 钩子（记忆提醒）在 headless（`-p`、`exec`）下也会多运行一轮。自动化中不需要时，从 `.agents/src/hooks.json` 删除后执行 `--update`。更新规则与其他适配器相同。

脚手架为两个 harness 生成子代理（#64）与钩子（#65），为 agy 生成路径条件规则（#63），并分别做了端到端实测。agy 在 1.4.2 及以前为 full，但 **1.5.0 上 glob 规则不再加载，因此降为 baseline**（#90）；生成器保持不变，待 agy 修复版通过重新实测后恢复 full。**Codex 仍为 baseline** —— 它没有按文件路径的条件指令，`.claude/rules` 的 `paths:` 规则无法传达（子目录 `AGENTS.md` 只按 cwd 加载）。与 Claude Code 相同，钩子是早期反馈而非强制线。agy 会在没有信任确认的情况下执行仓库中的 `.agents/hooks.json`，在外部仓库运行 agy 前请先检查该文件（`security-audit` 代理会扫描它）。

另有两项 Codex 约束影响设计：

- **指令合计默认上限 32KiB**（`project_doc_max_bytes`），因此只把所选技术栈的 P0 内联进 `AGENTS.md`（`--stack javaweb` 实测 6,869 B — 占上限的 21%）。
- **`.codex/` 层仅在项目受信任时加载。** 生成文件并不等于生效，因此决定性的强制线放在 `.git/hooks` + CI。

## 技能包（`--with-yd-skills`、`--no-yd-skills`、`--with-personal-skills`）

| 安装方式 | 技能 | 子代理 |
|---|---|---|
| `--lang ko`（默认） | 27 — 9 个工作流技能 + 18 个 `dok3-*` | 20 — 7 + 13 个 `dok3-*` |
| `--lang en` | 9 — 工作流技能 | 7 |
| 加上 `--with-personal-skills` | +13 | +4 |

9 个工作流技能是 `review`、`status`、`dok3-security-precheck`、`dok3-docs-sync`、`dok3-handoff`、
`dok3-memory-factcheck`、`dok3-skill-evolve`、`dok3-grill-me` 以及模板 `example-skill`。18 个 `dok3-*` 技能包括从
[LeeYudok/doksam-skills](https://github.com/LeeYudok/doksam-skills) 迁入的 13 个（DB、Go、React、TypeScript、构建、
界面设计、韩文写作等）、`dok3-cve-check`（依赖 CVE 检查）、`dok3-visual-brief`（图解文档）、`dok3-pentest-report-kr`（安全报告）、
`dok3-privacy-gate`（隐私检查）和 `dok3-system-architecture-diagram`（系统架构图）。附带的 13 个代理（`.claude/agents/dok3-*.md`）
也一并安装（#78）。

| 选项 | 效果 |
|---|---|
| `--with-yd-skills` | 安装 18 个 `dok3-*` 技能及其代理。`--lang ko` 的默认行为 |
| `--no-yd-skills` | 不安装。`--lang en` 的默认行为，因为 `dok3-*` 技能是用韩文写的，没有英文覆盖层（#105） |
| `--with-personal-skills` | 在技术栈预设之后再合并可选包 `presets/skills/personal/` |

可选包含 13 个技能（`dok3-hugo-tech-blog`、`dok3-agents-mem`、`dok3-claude-auth-sync`、`dok3-git-sync`、`dok3-git-ship`、
`dok3-doksam-ui`、`dok3-finguard`、`dok3-sdlc-orchestrator`、`dok3-orchestrator`、`dok3-script-editor`、`dok3-session-recording`、`dok3-naver-blog`、`dok3-thesis`）
和 4 个代理。它们以特定的 GitLab、主机、ui.doksam.com、FinGuard 和 Hugo 博客为前提，不适用于其他环境。

```bash
agents-scaffold/bin/agents-scaffold.sh /path/to/new-repo --lang en --stack go --with-yd-skills
agents-scaffold/bin/agents-scaffold.sh /path/to/new-repo --stack go --with-personal-skills
```

- 选择会记录在 `.claude/.scaffold.json`（`yd_skills`、`personal_skills`）中，`--update` 会保持同样的技能包。
  对于没有该文件的安装，目标中存在 `dok3-db` 时视为已安装 `dok3-*` 包，存在可选包中任一技能时视为已安装可选包。
- 对默认安装执行 `--update` 不会新增可选包。`--update --with-yd-skills` 会给已有安装补上 `dok3-*` 包；
  `--update --no-yd-skills` 只修改记录，已安装的技能不会被删除。
- 脱离脚手架单独安装技能（插件、`npx skills`、`install-skills.sh`）：见 [SKILLS.en.md](SKILLS.en.md)（英文）。

## 语言（`--lang`）

基础目录树（agents、rules、skills、commands、`AGENTS.md`、钩子/settings
消息）**默认为韩语**（#36 反转——韩语是事实来源，英语是翻译出的覆盖层）。
`--lang en` 会把英文翻译叠加在最上层，且最后应用——在基础复制、forge 预设、
技术栈预设之后——用 `presets/lang/en/base` +
`presets/lang/en/forge/<forge>` + `presets/lang/en/stacks/<stack>` 的内容
覆盖同名文件。

```bash
agents-scaffold/bin/agents-scaffold.sh /path/to/new-repo --lang en --forge github --stack bun
```

`--lang en` 还会略去仅有韩文版的 `dok3-*` 技能，除非传入 `--with-yd-skills`
（见[技能包](#技能包--with-yd-skills--no-yd-skills--with-personal-skills)）。

`.claude/hooks/pre-commit.sh` 永远不会被 `--lang` 覆盖（它是技术栈片段
拼接进去的文件——两种语言共用一份，代码不受语言影响）。语言会记录在
`.claude/.scaffold.json` 中，`--update` 会与该语言的安装结果比较 —
英文安装不会再被建议换成韩文文件。

## Usage 1 — 脚本

```bash
git clone https://github.com/leeyudok/agents-scaffold.git
# --forge 默认为 github；GitLab 仓库请用 --forge gitlab
agents-scaffold/bin/agents-scaffold.sh /path/to/new-repo --forge github --stack nextjs,bun --name my-app
```

省略 `--forge`/`--stack`/`--lang` 即进入交互模式——脚本会依次询问
（forge 默认为 github，语言默认为 ko）。目标目录不存在时会自动创建。

安装结束时会打印摘要（版本，规则文件、技能和子代理的数量，以及门禁）和后续步骤：填写 `AGENTS.md`
中的空白章节，确认门禁会拦截暂存的 `.env`，然后提交结果。

### 选项

| 选项 | 说明 |
|---|---|
| `<target-dir>` | 目标目录。默认 `.`。不存在时会创建（`--update`、`--uninstall`、`--dry-run` 除外） |
| `--forge <forge>` | `github`（默认）或 `gitlab` |
| `--lang <lang>` | `ko`（默认）或 `en` |
| `--stack <list>` | 逗号分隔的技术栈预设列表。省略时进入交互式提问。未知名称会报错 |
| `--name <name>` | `{{PROJECT_NAME}}` 的替换值。默认 = 目标目录名 |
| `--harness <harness>` | `claude`（默认）、`codex`、`agy`、`pi`、`opencode`、`omp` 或 `all` — 见 [Harness](#harness--harness) |
| `--with-yd-skills` / `--no-yd-skills` | 安装或略去 18 个韩文 `dok3-*` 技能。默认：`ko` 安装包含，`en` 安装不包含 |
| `--with-personal-skills` | 额外安装绑定维护者环境的 13 个技能和 4 个代理 |
| `--yes` | 跳过交互式提问（非交互模式） |
| `--dry-run` | 不做任何改动。打印安装、`--update` 或 `--uninstall` 将要做的事（见下文） |
| `--update` | 刷新已引导的项目（见下文） |
| `--force` | 与 `--update` 一起使用。先将原文件保存为唯一的 `.bak-*`，再替换；可用 `--dry-run` 预览 |
| `--uninstall` | 删除脚手架安装且你未改动的文件（见下文） |
| `--list-stacks` | 逐行打印可用的技术栈预设 |
| `--list-extensions` | 列出推荐扩展和安装路径。可用 `--harness` 和 `--purpose`（例如 `ui`）筛选。查看列表时不会安装。 |
| `--version` | 打印脚手架版本（`agents-scaffold 1.0.0`） |
| `-h`、`--help` | 打印用法 |

需要值的选项缺少值时，会以 `Error: --stack needs a value` 终止；未知选项会以 `Unknown option` 终止。

### 安装选择的记录 — `.claude/.scaffold.json`

每次安装和 `--update` 都会把所用的选择写入 `.claude/.scaffold.json`（#104）：

```json
{
  "scaffold_version": "1.0.0",
  "name": "my-app",
  "forge": "github",
  "stacks": "nextjs,bun",
  "lang": "en",
  "harness": "claude",
  "yd_skills": "0",
  "personal_skills": "0"
}
```

`--update`、`--uninstall` 和 `--dry-run` 读取它，以便原样重建当初安装的内容。请把它和 `.claude/` 的其他文件一起提交。
文件缺失时（1.0.0 之前的安装），会从项目中推断这些选择（forge 看 `rules/forge.md`，技术栈看 `rules/<stack>.md`，
语言看 `AGENTS.md` 的标题，harness 看现有目录），输出的第一行会显示 `(inferred)` 而不是 `(recorded)`，
并在 `--update` 结束时写入该文件。命令行上的选项优先于记录的值。

### 预览 — `--dry-run`

```bash
agents-scaffold/bin/agents-scaffold.sh /path/to/repo --lang en --stack python --dry-run
agents-scaffold/bin/agents-scaffold.sh --update /path/to/repo --dry-run
agents-scaffold/bin/agents-scaffold.sh --uninstall /path/to/repo --dry-run
```

目标中不会有任何改动。安装预览会打印将新增多少文件、多少文件已经相同，以及哪些已有文件内容不同。
`--update --dry-run` 列出将新增或以 `.new` 形式放置的文件，`--uninstall --dry-run` 列出将删除和保留的文件。
目标目录必须已经存在。

### 在已有项目上再次安装

普通安装可以安全地重复运行（#104）：

- 已存在的基础文件保持不变。来自 forge 预设、技术栈预设或英文覆盖层的文件会重新写入。
- `AGENTS.md` 会重新生成。如果你的文件与生成结果不同，会先保存为 `AGENTS.md.bak-<timestamp>` —
  需要的内容请从中合并回来。
- 已经在 `pre-commit.sh` 里的技术栈门禁不会被再次插入。

如果只想刷新而不重新生成 `AGENTS.md`，请使用 `--update`。

### 远程一键安装（无需 clone）

```bash
curl -fsSL https://raw.githubusercontent.com/leeyudok/agents-scaffold/main/bin/agents-scaffold.sh | bash -s -- --stack nextjs --yes
```

当脚本检测到自己并非从本地检出运行时（例如管道执行），会将
`AGENTS_SCAFFOLD_REPO` 的 tarball（默认：
`github.com/leeyudok/agents-scaffold`，可通过环境变量覆盖）下载到临时目录，
并将其作为模板来源。

| 变量 | 含义 |
|---|---|
| `AGENTS_SCAFFOLD_REPO` | 下载 tarball 的仓库 URL。默认为官方 GitHub 仓库 |
| `AGENTS_SCAFFOLD_REF` | 要下载的分支或标签。默认 `main`。标签自 1.0.0 起可用（#106） |
| `AGENTS_SCAFFOLD_SHA256` | 可选。下载的 tarball 应有的 SHA-256；不一致时中止安装 |
| `AGENTS_SCAFFOLD_NO_SYMLINK` | 设为 `1` 时，`.claude/skills` 为副本而非符号链接 |

固定版本并校验的写法如下（这是发布标签出现之后的用法 — 目前尚未发布任何标签；
见 [SECURITY.md](../SECURITY.md#installing-safely)）：

```bash
export AGENTS_SCAFFOLD_REF=v1.0.0
export AGENTS_SCAFFOLD_SHA256=<sha256 of that ref's source tarball>
curl -fsSL https://raw.githubusercontent.com/leeyudok/agents-scaffold/v1.0.0/bin/agents-scaffold.sh | bash -s -- --lang en --yes
```

### 更新 — `--update`

刷新已完成引导的项目。`--update` 读取记录的选择，在临时目录里构建出按这些选择今天会安装的结果，
再逐个文件与项目比较（#104）。由于比较对象是完整结果而不只是基础文件，forge 与技术栈预设、英文覆盖层
以及 `.claude/hooks/pre-commit.sh` 也都在比较范围内。

```bash
agents-scaffold/bin/agents-scaffold.sh --update /path/to/existing-repo
agents-scaffold/bin/agents-scaffold.sh --update /path/to/existing-repo --dry-run
```

| 项目中的文件 | `--update` 的处理 |
|---|---|
| 与新版本相同 | 跳过 |
| 不存在 | 新增 |
| 有差异 | 保持原样；新版本写为 `<file>.new` |
| `.claude/memory/MEMORY.md` | 归你所有 — 仅在缺失时新增，从不生成 `.new` |
| 生成的适配器（`.codex/`、`.agents/rules`、`.agents/agents`、`.agents/hooks.json`） | 由项目的 `.claude/` 重新生成 |

- 结束时打印新增 / 待更新（`.new`）/ 未变更文件的汇总。请用 `diff` 查看每个 `.new` 后手动应用 —
  见 [TROUBLESHOOTING.en.md](TROUBLESHOOTING.en.md#new-files-after---update)（英文）。
- `AGENTS.md` 与其他文件一样参与比较，所以在你填写内容之后，每次更新都会写出 `AGENTS.md.new`。
- 缺失的 git pre-commit 钩子会被接上，记录的选择也会重新写入。
- 命令行上的选项优先于记录：`--update --harness all` 会给已有项目补上 Codex 和 agy 适配器，
  `--update --stack nextjs,go` 会与另一组技术栈比较。
- 旧版本生成的 `.gemini/settings.json` 不会被改动（保留也无害）。
- 仅当 `.agents/skills` 不存在或内容相同时，才会把真实目录 `.claude/skills` 移入源 `.agents/skills` 并改为链接（#61）。
  两者都存在且内容不同时不做迁移，并提示手动合并。迁移后，基础 skills 会在 `.agents/skills` 一侧更新。

### 卸载 — `--uninstall`

```bash
agents-scaffold/bin/agents-scaffold.sh --uninstall /path/to/repo --dry-run
agents-scaffold/bin/agents-scaffold.sh --uninstall /path/to/repo --yes
```

按记录的选择重建当初安装的内容，并删除与之仍然相同的文件（#106）。你改过的文件会保留并列出。
`.claude/memory/` 以及脚手架没有创建的任何东西都不会被删除。git pre-commit 钩子只有在它是脚手架自己写的
单行钩子时才会被删除。不带 `--yes` 时会请求确认；没有可供询问的终端时拒绝执行。

## Usage 2 — GitLab 模板

若想在创建新项目时自动应用这套配置，
请参阅 **[docs/GITLAB_TEMPLATE.md](GITLAB_TEMPLATE.md)**。

> 注意：该工作流假定使用自托管 GitLab 实例。在 **GitLab CE** 上，
> 原生的自定义项目模板属于 Premium 功能、不可用——
> 请改用 **Import by URL + `bin/agents-scaffold.sh`** 或**仅用脚本**。
> 创建/导入后运行一次 `bin/agents-scaffold.sh .`，即可应用所选
> 技术栈、替换占位符，并自清理 `bin/`/`presets/`/`docs/superpowers/`。

## 占位符替换

| 令牌 | 值 |
|---|---|
| `{{PROJECT_NAME}}` | `--name` 的值，或目标目录名 |
| `{{JAVA_VERSION}}` | `1.8`（springboot 预设默认值） |

`.claude/skills/dok3-*/` 下的文件不做替换——`dok3-mobile-web-planner` 的模板把 `{{PROJECT_NAME}}` 用作其产出物的占位符（#78）。
