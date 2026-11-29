# agents-scaffold — 内部结构

生成的 `.claude/` 目录树与设计模式。概览请见 [README](../README.zh.md)。

## 内含什么

```
.claude/
  agents/
    security-audit.md   12 项 P0/P1 安全 grep 扫描
    db-migration.md      DDL 安全检查 + 回滚 SQL 生成
    sdlc-developer.md    最小范围实现 agent（SDLC 角色分离）
    sdlc-tester.md        AC/TC 测试编写 agent
    sdlc-verifier.md      流水线执行 + 报告 agent
    agent-evolve.md       自我改进元 agent —— 根据运行反馈打磨 agents/*.md
    dok3-*.md               dok3-* 技能的 13 个 agent（#78）—— 原始文件，Codex/agy 版本由此生成
  commands/              （在 Claude Code 上属遗留 — 斜杠命令已并入 skills）
    sonar.md             SonarQube 分析（CE 任务轮询、sqp_/squ_ 令牌处理）
    sdlc-cycle.md         5 阶段 SDLC 自动化
    knowledge-graph.md    重新生成 .claude 知识图谱 + 断链检查
  hooks/
    pre-commit.sh         pre-commit 门禁骨架（技术栈片段的接入点）
    post-edit-format.sh   PostToolUse(Edit|Write) → 自动格式化
    post-test-notify.sh   PostToolUse(Bash, *test*) → 终端通知
    stop-memory-remind.sh Stop 钩子 → 每会话一次的记忆提醒
    compact-remind.sh     SessionStart(compact) 钩子 → 压缩后立即提醒整理重入信息
    cc-check.py            PostToolUse(Bash, git commit) → CC > 15 时告警
  memory/
    MEMORY.md              auto-memory 索引（SSOT）
    README.md               记忆类型/使用规则
  rules/
    common.md               P0/P1/P2 优先级分级 + 通用工作流（始终加载）
    security.md              密钥/认证 P0 + 锁定/管理员初始化规则（按路径作用域）
    testing.md               每功能一测试、mock 优先的单元测试、用户视角断言
    data.md                  数据脚本规则 —— 禁止批量暂存、显式指定编码
    README.md                按路径作用域加载 + 规则编写原则
  skills/
    dok3-skill-evolve/            自我改进元 skill（"Learned warnings" 模式）
    status/                   多技术栈状态检查
    review/                   code-reviewer + security-audit 封装
    dok3-memory-factcheck/         记忆事实核查 —— 对照代码/DB/issue 验证并修正过期内容
    dok3-security-precheck/        审计前安全排查 → 拆分 issue → 并行修复
    dok3-docs-sync/                文档现行化 — 逐条主张核对 + 多语言配对文件同步
    dok3-handoff/                  会话交接 — 有追踪器时写入 Issue 正文，否则写 HANDOFF.md
    yd-*/                     15 个通用技能 —— 从 doksam-skills 迁入的 13 个 + dok3-cve-check（#79）+ dok3-visual-brief（#153）（DB、Go、React、TS、构建、界面设计、写作、CVE 检查；仅韩文）
  workflows/             （Claude Code 会将其列为 /<name> 命令 —— 仅在显式调用时执行）
    rules-audit.js           存储式 Workflow 示例 —— 扫描/验证/修复，合并由人工把关
  scripts/               （不会自动加载 — 需显式调用）
    knowledge_graph.py       .claude 生态图谱 + --check 断链门禁
    personal-layer.sh        为三个 harness 开启/关闭个人附加指令 AGENTS.<NAME>.md (#92)
  settings.json               钩子接线 + 默认 deny 规则
  .scaffold.json              安装时的选择（forge、技术栈、语言、harness、技能包）— 供 --update / --uninstall / --dry-run 读取（#104）
AGENTS.md                 项目大脑 —— 规则 SSOT（P0/P1/P2 + 工作流）
AGENTS.yaml               机器可读的配套文件 —— 由 presets/agents-yaml/ 模板生成，已存在则保留 (#199)
scripts/check-agents-yaml.sh  AGENTS.yaml 校验器 —— 原样复制 dok3-agents-yaml 技能中的脚本 (#199)
presets/                  预设片段（复制覆盖模型，#81 起按类型分组）
  stacks/<stack>/         各技术栈片段（规则 + pre-commit.partial.sh + AGENTS.partial.md）—— nextjs、bun、ops 等
  forge/github/           GitHub forge —— gh、PR、`Closes #N` 自动关闭
  forge/gitlab/           GitLab forge —— glab、MR、`Closes #N` 自动关闭（合并后需确认）
  agents-yaml/            可安装的 AGENTS.yaml 模板（韩文 AGENTS.yaml、英文 AGENTS.en.yaml，键相同）(#199)
  lang/en/                英文覆盖层（base/、forge/<forge>/、stacks/<stack>/）—— 见下文 `--lang`
  skills/personal/        可选包：12 个技能 + 4 个 agent，仅在 `--with-personal-skills` 时合并（#78）
bin/                      agents-scaffold.sh 引导脚本
plugins/                  技能插件 yd-skills、yd-skills-personal（#82）—— skills/ 是由源头生成的副本（build-plugins.py）
.claude-plugin/           marketplace.json —— Claude Code 与 Codex 共用的插件市场（#82）
scripts/                  面向用户 —— install-skills.sh（全局安装技能）、make-offline-bundle.sh（离线安装包）
  dev/                    仅维护者/CI —— run-skill-tests.sh、check-harness-matrix.py、spike-*-contract.sh、build-plugins.py
                          （scripts/ 不会被安装，in-place 安装后自清理）
tests/                    引导脚本的 bats 回归测试套件
```

## 关键模式

- **P0/P1/P2 优先级分级**：定义于 `common.md` + `AGENTS.md`。P0 = 安全/密钥/数据破坏，无一例外。
- **SDLC 角色分离**：developer/tester/verifier 三个 agent + `/sdlc-cycle` 自动化命令。
- **skill-evolve / agent-evolve**：从错误中提炼 "Learned warnings" 并追加的自我改进模式。`dok3-skill-evolve` 作用于 `.claude/skills/*.md`，`agent-evolve` 作用于 `.claude/agents/*.md`。
- **Memory SSOT**：`.claude/memory/`（不使用系统默认路径）。类型前缀：`project_`/`feedback_`/`reference_`/`user_`。
- **按路径作用域加载的规则**：frontmatter `paths:` 使规则仅在处理匹配文件时自动加载。
- **多 agent 隔离**：并行 subagent 可能同时触碰同一文件时，使用 `isolation: "worktree"`。
- **安装顺序**：基础复制 → forge 预设 → 技术栈预设 → （`--with-personal-skills`）`presets/skills/personal` → `--lang en` 覆盖层 → `{{PROJECT_NAME}}` 替换（跳过 `*/skills/dok3-*/*`，保留 planner 模板的占位符）→ 移至 `.agents/skills` 并链接 `.claude/skills` → 生成 Codex/agy agent。
- **记录选择，按重建结果比较**：安装会把所做的选择写入 `.claude/.scaffold.json`。`--update`、`--uninstall` 和 `--dry-run` 会按这些选择在临时目录里重新安装一遍，再逐个文件与项目比较 — 不只是基础文件，预设、英文覆盖层和 `pre-commit.sh` 也包括在内（#104）。没有该文件时，从项目中推断这些选择。
- **技能测试**：每个技能带有 `tests/test_*.py` 和 `tests/claims.json`。`scripts/dev/run-skill-tests.sh` 逐技能运行；`tests/test_skill_contracts.py` 检查 claims 格式、引用路径和触发词重叠。
