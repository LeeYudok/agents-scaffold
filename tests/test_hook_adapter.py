#!/usr/bin/env python3
"""hook-adapter.py 유닛테스트 (#65) — stdlib unittest 전용.

입력 예시는 2026-10-04 실측 페이로드(codex-cli 0.160.0, agy 1.2.16)에서 가져왔다.

실행: python3 -m unittest discover -s tests -p 'test_*.py'
"""
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True

REPO_ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
ADAPTER = os.path.join(REPO_ROOT, ".claude", "hooks", "hook-adapter.py")

spec = importlib.util.spec_from_file_location("hook_adapter_under_test", ADAPTER)
ha = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ha)

SETTINGS = {
    "hooks": {
        "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "gate.sh"}]}],
        "PostToolUse": [
            {"matcher": "Edit|Write", "hooks": [{"type": "command", "command": "fmt.sh", "timeout": 15}]},
            {"matcher": "Bash", "hooks": [{"type": "command", "command": "notify.sh"}]},
        ],
        "PreCompact": [{"hooks": [{"type": "prompt", "prompt": "save state"}]}],
        "SessionStart": [{"matcher": "compact", "hooks": [{"type": "command", "command": "compact.sh"}]}],
        "Stop": [{"hooks": [{"type": "command", "command": "stop.sh"}]}],
    }
}


def emit(harness):
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(SETTINGS, f)
        path = f.name
    try:
        out = subprocess.run([sys.executable, ADAPTER, "emit", harness, path],
                             capture_output=True, text=True, check=True)
        return json.loads(out.stdout)
    finally:
        os.unlink(path)


class Emit(unittest.TestCase):
    def test_non_tool_event_with_matcher_is_not_carried_over(self):
        # SessionStart "compact" 가 matcher 없이 옮겨지면 Codex 의 모든 세션 시작에 붙는다 (#72)
        for harness, key in (("codex", "hooks"), ("agy", "agents-scaffold")):
            self.assertNotIn("SessionStart", emit(harness)[key])
            self.assertNotIn("compact.sh", json.dumps(emit(harness)))

    def test_codex_maps_tools_and_skips_gate_and_prompt_hooks(self):
        hooks = emit("codex")["hooks"]
        self.assertEqual(sorted(hooks), ["PostToolUse", "Stop"])
        matchers = [g["matcher"] for g in hooks["PostToolUse"]]
        self.assertEqual(matchers, ["apply_patch", "Bash"])
        self.assertNotIn("matcher", hooks["Stop"][0])
        cmd = hooks["PostToolUse"][0]["hooks"][0]["command"]
        self.assertIn("hook-adapter.py\" run codex PostToolUse 'Edit|Write' 'fmt.sh'", cmd)
        self.assertEqual(hooks["PostToolUse"][0]["hooks"][0]["timeout"], 20)

    def test_agy_uses_named_definition_and_handler_arrays(self):
        doc = emit("agy")
        self.assertEqual(list(doc), ["agents-scaffold"])
        hooks = doc["agents-scaffold"]
        self.assertEqual(sorted(hooks), ["PostToolUse", "Stop"])
        self.assertIn("write_to_file", hooks["PostToolUse"][0]["matcher"])
        self.assertEqual(hooks["PostToolUse"][1]["matcher"], "run_command")
        # Stop 은 matcher 없는 핸들러 배열
        self.assertEqual(hooks["Stop"][0]["type"], "command")
        self.assertIn("|| echo ..)", hooks["Stop"][0]["command"])


class Normalize(unittest.TestCase):
    def test_codex_apply_patch_splits_files(self):
        payload = {"session_id": "s1", "cwd": "/w", "tool_name": "apply_patch",
                   "tool_input": {"command": "*** Begin Patch\n*** Add File: /w/a.py\n+x\n"
                                             "*** Update File: b/c.ts\n*** Move to: b/d.ts\n*** End Patch"}}
        calls = ha.normalize("codex", "PostToolUse", payload, "/w")
        self.assertEqual([c["tool_input"]["file_path"] for c in calls], ["/w/a.py", "/w/b/c.ts", "/w/b/d.ts"])
        # a new file is a Write (Write-only hooks must see it), updates and moves are Edits
        self.assertEqual([c["tool_name"] for c in calls], ["Write", "Edit", "Edit"])
        self.assertTrue(all(c["session_id"] == "s1" for c in calls))

    def test_codex_bash_passes_through(self):
        payload = {"session_id": "s1", "tool_name": "Bash", "tool_input": {"command": "pytest"}, "tool_response": "1 passed"}
        self.assertEqual(ha.normalize("codex", "PostToolUse", payload, "/w"), [payload])

    def test_agy_tools_become_claude_tools(self):
        def call(name, **args):
            return {"conversationId": "c1", "workspacePaths": ["/w"], "toolCall": {"name": name, "args": args}}
        write = ha.normalize("agy", "PostToolUse", call("write_to_file", TargetFile="/w/x.py"), "/w")[0]
        self.assertEqual((write["tool_name"], write["tool_input"]["file_path"], write["session_id"]), ("Write", "/w/x.py", "c1"))
        edit = ha.normalize("agy", "PostToolUse", call("replace_file_content", TargetFile="y.py"), "/w")[0]
        self.assertEqual((edit["tool_name"], edit["tool_input"]["file_path"]), ("Edit", "/w/y.py"))
        bash = ha.normalize("agy", "PostToolUse", call("run_command", CommandLine="go test ./..."), "/w")[0]
        self.assertEqual((bash["tool_name"], bash["tool_input"]["command"]), ("Bash", "go test ./..."))
        stop = ha.normalize("agy", "Stop", {"conversationId": "c1"}, "/w")[0]
        self.assertEqual((stop["session_id"], stop["stop_hook_active"]), ("c1", False))


class StopReply(unittest.TestCase):
    def test_block_is_translated_per_harness(self):
        out = json.dumps({"decision": "block", "reason": "save memory"})
        self.assertEqual(ha.stop_reply("codex", out, "", 0), {"decision": "block", "reason": "save memory"})
        self.assertEqual(ha.stop_reply("agy", out, "", 0), {"decision": "continue", "reason": "save memory"})

    def test_exit_2_with_stderr_and_no_request(self):
        self.assertEqual(ha.stop_reply("agy", "", "why\n", 2), {"decision": "continue", "reason": "why"})
        self.assertIsNone(ha.stop_reply("codex", "", "", 0))


class Run(unittest.TestCase):
    def test_runs_claude_command_with_claude_payload_in_project_root(self):
        with tempfile.TemporaryDirectory() as root:
            dump = os.path.join(root, "dump.json")
            cmd = f'cat > "{dump}"; echo "$CLAUDE_PROJECT_DIR|$(pwd)" > "{dump}.env"'
            payload = {"conversationId": "c9", "workspacePaths": [root],
                       "toolCall": {"name": "write_to_file", "args": {"TargetFile": os.path.join(root, "f.py")}}}
            subprocess.run([sys.executable, ADAPTER, "run", "agy", "PostToolUse", "Edit|Write", cmd],
                           input=json.dumps(payload), text=True, check=True, cwd=os.path.join("/"))
            with open(dump) as f:
                seen = json.load(f)
            self.assertEqual((seen["tool_name"], seen["session_id"]), ("Write", "c9"))
            with open(dump + ".env") as f:
                project_dir, cwd = f.read().strip().split("|")
            self.assertEqual(project_dir, root)
            self.assertEqual(os.path.realpath(cwd), os.path.realpath(root))

    def test_codex_project_dir_follows_session_cwd_not_command_workdir(self):
        # codex 0.166.0: 툴 훅 입력의 cwd 는 명령 workdir(다른 레포일 수 있음), 훅 프로세스 cwd 는 세션 cwd (#90)
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as other:
            for d in (root, other):
                subprocess.run(["git", "init", "-q", d], check=True)
            dump = os.path.join(root, "dir.txt")
            payload = {"session_id": "s1", "cwd": other, "tool_name": "Bash",
                       "tool_input": {"command": "ls"}, "tool_response": ""}
            subprocess.run([sys.executable, ADAPTER, "run", "codex", "PostToolUse", "Bash",
                            f'echo "$CLAUDE_PROJECT_DIR" > "{dump}"'],
                           input=json.dumps(payload), text=True, check=True, cwd=root)
            with open(dump) as f:
                self.assertEqual(os.path.realpath(f.read().strip()), os.path.realpath(root))

    def test_codex_falls_back_to_payload_cwd_outside_a_repo(self):
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as outside:
            subprocess.run(["git", "init", "-q", root], check=True)
            dump = os.path.join(root, "dir.txt")
            payload = {"session_id": "s1", "cwd": root, "tool_name": "Bash",
                       "tool_input": {"command": "ls"}, "tool_response": ""}
            subprocess.run([sys.executable, ADAPTER, "run", "codex", "PostToolUse", "Bash",
                            f'echo "$CLAUDE_PROJECT_DIR" > "{dump}"'],
                           input=json.dumps(payload), text=True, check=True, cwd=outside)
            with open(dump) as f:
                self.assertEqual(os.path.realpath(f.read().strip()), os.path.realpath(root))

    def test_matcher_filters_on_claude_tool_name(self):
        with tempfile.TemporaryDirectory() as root:
            dump = os.path.join(root, "dump.json")
            payload = {"conversationId": "c9", "workspacePaths": [root],
                       "toolCall": {"name": "run_command", "args": {"CommandLine": "ls"}}}
            subprocess.run([sys.executable, ADAPTER, "run", "agy", "PostToolUse", "Edit|Write", f'cat > "{dump}"'],
                           input=json.dumps(payload), text=True, check=True)
            self.assertFalse(os.path.exists(dump))

    def test_codex_forwards_stdout_and_exit_code_for_other_events(self):
        cmd = """echo '{"decision":"block","reason":"no"}'; exit 2"""
        out = subprocess.run([sys.executable, ADAPTER, "run", "codex", "UserPromptSubmit", "", cmd],
                             input=json.dumps({"session_id": "s", "cwd": "/"}), capture_output=True, text=True)
        self.assertEqual(out.returncode, 2)
        self.assertEqual(json.loads(out.stdout), {"decision": "block", "reason": "no"})

    def test_agy_test_run_without_output_is_not_reported_as_passed(self):
        hook = os.path.join(REPO_ROOT, ".claude", "hooks", "post-test-notify.sh")
        payload = {"conversationId": "c", "workspacePaths": ["/"],
                   "toolCall": {"name": "run_command", "args": {"CommandLine": "pytest -q"}}}
        out = subprocess.run([sys.executable, ADAPTER, "run", "agy", "PostToolUse", "Bash", f'bash "{hook}"'],
                             input=json.dumps(payload), capture_output=True, text=True)
        self.assertEqual(out.returncode, 0)
        self.assertNotIn("passed", out.stderr)

    def test_stop_block_becomes_agy_continue(self):
        with tempfile.TemporaryDirectory() as root:
            cmd = """echo '{"decision":"block","reason":"remember"}'"""
            out = subprocess.run([sys.executable, ADAPTER, "run", "agy", "Stop", "", cmd],
                                 input=json.dumps({"conversationId": "c1", "workspacePaths": [root]}),
                                 capture_output=True, text=True, check=True)
            self.assertEqual(json.loads(out.stdout), {"decision": "continue", "reason": "remember"})


NEUTRAL_SOURCE = os.path.join(REPO_ROOT, ".agents", "src", "hooks.json")
CLAUDE_SETTINGS = [
    os.path.join(REPO_ROOT, ".claude", "settings.json"),
    os.path.join(REPO_ROOT, "presets", "lang", "en", "base", ".claude", "settings.json"),
]


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def run_adapter(*args):
    return subprocess.run([sys.executable, ADAPTER, *args], capture_output=True, text=True)


class Neutral(unittest.TestCase):
    """#201: 런타임 중립 원본 .agents/src/hooks.json 과 생성기."""

    def test_shipped_settings_match_the_neutral_source(self):
        # 원본과 생성물이 어긋나면 안 된다 — settings.json 의 hooks 는 원본에서 다시 만들 수 있어야 한다
        want = ha.neutral_to_claude(load(NEUTRAL_SOURCE))
        for path in CLAUDE_SETTINGS:
            with self.subTest(path=os.path.relpath(path, REPO_ROOT)):
                self.assertEqual(load(path)["hooks"], want)
                self.assertEqual(run_adapter("sync-claude", NEUTRAL_SOURCE, path, "--check").returncode, 0)

    def test_import_round_trips_the_shipped_settings(self):
        self.assertEqual(ha.claude_to_neutral(load(CLAUDE_SETTINGS[0])["hooks"]), load(NEUTRAL_SOURCE))

    def test_codex_and_agy_output_is_the_same_from_either_source(self):
        for harness in ("codex", "agy"):
            with self.subTest(harness=harness):
                a = run_adapter("emit", harness, NEUTRAL_SOURCE)
                b = run_adapter("emit", harness, CLAUDE_SETTINGS[0])
                self.assertEqual(a.returncode, 0, a.stderr)
                self.assertEqual(a.stdout, b.stdout)

    def test_entry_fields_map_to_claude(self):
        doc = {"version": 1, "hooks": [
            {"event": "pre_tool", "tools": ["shell"], "when": "git commit*", "run": "g.sh",
             "timeout": 120, "on_failure": "block"},
            {"event": "post_tool", "matcher": "mcp__.*", "command": "/abs/x.sh", "claude": {"async": True}},
            {"event": "session_start", "matcher": "compact", "run": "c.sh"},
            {"event": "PreCompact", "claude": {"type": "prompt", "prompt": "save"}, "harnesses": ["claude"]},
            {"event": "stop", "run": "s.sh", "harnesses": ["codex"]},
        ]}
        out = ha.neutral_to_claude(doc)
        self.assertEqual(out["PreToolUse"], [{"matcher": "Bash", "hooks": [{
            "type": "command", "command": "${CLAUDE_PROJECT_DIR}/g.sh", "if": "Bash(git commit*)",
            "timeout": 120, "onFailure": "block"}]}])
        self.assertEqual(out["PostToolUse"][0]["hooks"][0], {"type": "command", "command": "/abs/x.sh", "async": True})
        self.assertEqual(out["SessionStart"][0]["matcher"], "compact")
        self.assertEqual(out["PreCompact"], [{"hooks": [{"type": "prompt", "prompt": "save"}]}])
        self.assertNotIn("Stop", out)  # harnesses 필터
        self.assertIn("Stop", ha.neutral_to_claude(doc, "codex"))
        # 역변환하면 같은 Claude 값이 나온다
        self.assertEqual(ha.neutral_to_claude(ha.claude_to_neutral(out)), out)

    def test_invalid_entries_are_rejected(self):
        bad = [
            {"version": 2, "hooks": []},
            {"version": 1, "hooks": [{"run": "x.sh"}]},
            {"version": 1, "hooks": [{"event": "stop"}]},
            {"version": 1, "hooks": [{"event": "stop", "run": "a", "command": "b"}]},
            {"version": 1, "hooks": [{"event": "post_tool", "tools": ["nope"], "run": "a"}]},
            {"version": 1, "hooks": [{"event": "post_tool", "tools": ["edit", "write"], "when": "*", "run": "a"}]},
        ]
        for doc in bad:
            with self.subTest(doc=doc):
                with self.assertRaises(ha.NeutralError):
                    ha.neutral_to_claude(doc)

    def test_sync_claude_rewrites_only_the_hooks_key(self):
        with tempfile.TemporaryDirectory() as d:
            settings = os.path.join(d, "settings.json")
            with open(settings, "w", encoding="utf-8") as f:
                json.dump({"permissions": {"deny": ["X"]}, "hooks": {}}, f)
            self.assertEqual(run_adapter("sync-claude", NEUTRAL_SOURCE, settings, "--check").returncode, 1)
            self.assertEqual(run_adapter("sync-claude", NEUTRAL_SOURCE, settings).returncode, 0)
            got = load(settings)
            self.assertEqual(got["permissions"], {"deny": ["X"]})
            self.assertEqual(got["hooks"], ha.neutral_to_claude(load(NEUTRAL_SOURCE)))

    def test_bad_source_exits_2(self):
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump({"version": 1, "hooks": [{"event": "stop"}]}, f)
        try:
            done = run_adapter("emit", "codex", f.name)
            self.assertEqual(done.returncode, 2)
            self.assertIn("run or command", done.stderr)
        finally:
            os.unlink(f.name)


if __name__ == "__main__":
    unittest.main()
