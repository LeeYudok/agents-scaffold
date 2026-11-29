# agents-scaffold — 内部構造

生成される `.claude/` ツリーと設計パターン。概要は [README](../README.ja.md) を参照。

## 中身

```
.claude/
  agents/
    security-audit.md   12項目の P0/P1 セキュリティ grep スキャン
    db-migration.md      DDL 安全性チェック + ロールバック SQL 生成
    sdlc-developer.md    最小スコープ実装エージェント(SDLC 役割分離)
    sdlc-tester.md        AC/TC テスト作成エージェント
    sdlc-verifier.md      パイプライン実行 + レポートエージェント
    agent-evolve.md       自己改善メタエージェント — 実行フィードバックから agents/*.md を洗練
    dok3-*.md               dok3-* スキルのエージェント 13 個(#78)— 原本の実ファイル、Codex・agy 用はここから生成
  commands/              （Claude Code ではレガシー — スラッシュコマンドは skills に統合）
    sonar.md             SonarQube 分析(CE タスクポーリング、sqp_/squ_ トークン処理)
    sdlc-cycle.md         5段階 SDLC 自動化
    knowledge-graph.md    .claude ナレッジグラフ再生成 + リンク切れチェック
  hooks/
    pre-commit.sh         pre-commit ゲートのスケルトン(スタックパーシャルの挿入点)
    post-edit-format.sh   PostToolUse(Edit|Write) → 自動フォーマット
    post-test-notify.sh   PostToolUse(Bash, *test*) → ターミナル通知
    stop-memory-remind.sh Stop フック → セッションごとに1回のメモリリマインダー
    compact-remind.sh     SessionStart(compact) フック → 圧縮直後の再開情報整理リマインダー
    cc-check.py            PostToolUse(Bash, git commit) → CC > 15 なら警告
  memory/
    MEMORY.md              auto-memory インデックス(SSOT)
    README.md               メモリのタイプ/利用ルール
  rules/
    common.md               P0/P1/P2 優先度階層 + 共通ワークフロー(常時ロード)
    security.md              シークレット/認証 P0 + ロックアウト/管理者シーディング規則(paths スコープ)
    testing.md               機能ごとにテスト、mock 優先ユニット、ユーザー視点アサーション
    data.md                  データスクリプト規則 — 一括ステージング禁止、エンコーディング明示
    README.md                paths スコープロード + ルール作成原則
  skills/
    dok3-skill-evolve/            自己改善メタスキル(「Learned warnings」パターン)
    status/                   マルチスタック状態チェック
    review/                   code-reviewer + security-audit ラッパー
    dok3-memory-factcheck/         メモリのファクトチェック — 主張をコード/DB/イシューと照合し、古いものを修正
    dok3-security-precheck/        監査前セキュリティスイープ → イシュー化 → 並列修正
    dok3-docs-sync/                ドキュメント現行化 — 主張ごとの事実照合 + 多言語ペアの同時更新
    dok3-handoff/                  セッション引き継ぎ — トラッカーがあれば Issue 本文、なければ HANDOFF.md
    yd-*/                     汎用スキル 15 個 — doksam-skills から移した 13 個 + dok3-cve-check(#79)+ dok3-visual-brief(#153)(DB・Go・React・TS・ビルド・画面設計・ライティング・CVE 点検、韓国語のみ)
  workflows/             （Claude Code は /<name> コマンドとして一覧に出す — 実行は明示的な呼び出しのみ）
    rules-audit.js           保存型 Workflow の例 — scan/verify/repair、マージは人間ゲート
  scripts/               （自動ロードされない — 明示的に呼び出す）
    knowledge_graph.py       .claude エコシステムグラフ + --check リンク切れゲート
    personal-layer.sh        個人の追加指示 AGENTS.<NAME>.md を 3 ハーネスでオン・オフ (#92)
  settings.json               フック配線 + デフォルト deny ルール
  .scaffold.json              インストール時の選択(forge・スタック・言語・ハーネス・スキルセット)— --update / --uninstall / --dry-run が読む (#104)
AGENTS.md                 プロジェクトの頭脳 — ルール SSOT(P0/P1/P2 + ワークフロー)
AGENTS.yaml               機械可読の対 — presets/agents-yaml/ テンプレートから生成、既存なら保持 (#199)
scripts/check-agents-yaml.sh  AGENTS.yaml 検証器 — dok3-agents-yaml スキルのコピーをそのまま設置 (#199)
presets/                  プリセット断片(コピー上書きモデル、#81 で種類別にまとめた)
  stacks/<stack>/         スタック別断片(rules + pre-commit.partial.sh + AGENTS.partial.md)— nextjs・bun・ops など
  forge/github/           GitHub forge — gh、PR、`Closes #N` 自動クローズ
  forge/gitlab/           GitLab forge — glab、MR、`Closes #N` 自動クローズ(マージ後に確認)
  agents-yaml/            インストール用 AGENTS.yaml テンプレート(韓国語 AGENTS.yaml・英語 AGENTS.en.yaml、キー同一) (#199)
  lang/en/                英語オーバーレイ(base/・forge/<forge>/・stacks/<stack>/)— 後述の `--lang` を参照
  skills/personal/        オプトインバンドル: スキル 12 個 + エージェント 4 個、`--with-personal-skills` 時のみマージ(#78)
bin/                      agents-scaffold.sh ブートストラップスクリプト
plugins/                  スキルプラグイン yd-skills・yd-skills-personal(#82)— skills/ は原本から生成したコピー(build-plugins.py)
.claude-plugin/           marketplace.json — Claude Code・Codex 共通のマーケットプレイス(#82)
scripts/                  ユーザー向け — install-skills.sh(スキルのグローバルインストール)・make-offline-bundle.sh(閉域網バンドル)
  dev/                    メンテナー・CI 専用 — run-skill-tests.sh・check-harness-matrix.py・spike-*-contract.sh・build-plugins.py
                          (scripts/ はインストール対象外で、in-place インストール後に self-clean)
tests/                    ブートストラップスクリプト用 bats リグレッションスイート
```

## 主要パターン

- **P0/P1/P2 優先度階層**: `common.md` + `AGENTS.md` で定義。P0 = セキュリティ/シークレット/データ破壊、例外なし。
- **SDLC 役割分離**: developer/tester/verifier エージェント + `/sdlc-cycle` 自動化コマンド。
- **skill-evolve / agent-evolve**: ミスから「Learned warnings」を追記する自己改善パターン。`dok3-skill-evolve` は `.claude/skills/*.md`、`agent-evolve` は `.claude/agents/*.md` が対象。
- **メモリ SSOT**: `.claude/memory/`(システムデフォルトパスは使用しない)。タイプ接頭辞: `project_`/`feedback_`/`reference_`/`user_`。
- **paths スコープのルール**: frontmatter の `paths:` により、マッチするファイルの作業中のみルールを自動ロード。
- **マルチエージェント分離**: 並列サブエージェントが同一ファイルを同時に触る可能性がある場合は `isolation: "worktree"` を使用。
- **インストール順序**: ベースコピー → forge プリセット → スタックプリセット → (`--with-personal-skills`)`presets/skills/personal` → `--lang en` オーバーレイ → `{{PROJECT_NAME}}` 置換(`*/skills/dok3-*/*` は除外 — planner テンプレートのプレースホルダーを保持)→ `.agents/skills` へ移動・`.claude/skills` をリンク → Codex・agy エージェント生成。
- **選択の記録と再現比較**: インストールは選択を `.claude/.scaffold.json` に書き込みます。`--update`・`--uninstall`・`--dry-run` はその選択で一時ディレクトリに再インストールし、プロジェクトをその結果とファイル単位で比較します。ベースだけでなく、プリセット、英語オーバーレイ、`pre-commit.sh` も対象です(#104)。ファイルがなければ、プロジェクトから選択を推測します。
- **スキルテスト**: 各スキルに `tests/test_*.py` と `tests/claims.json` を置く。`scripts/dev/run-skill-tests.sh` がスキル別に実行し、`tests/test_skill_contracts.py` が claims 形式・参照パス・トリガー重複を検査する。
