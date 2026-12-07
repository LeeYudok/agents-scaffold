"""Contracts for opt-in manifests and installer ownership receipts."""
from contextlib import redirect_stdout
from copy import deepcopy
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("addons", ROOT / "harnesses" / "addons.py")
addons = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(addons)


class AddonContracts(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.target = self.root / "project"
        self.target.mkdir()
        self.manifests = self.root / "manifests"
        self.manifests.mkdir()
        self.receipt = self.target / addons.STATE_REL
        self.rel = ".agents/skills/fixture/SKILL.md"
        self.route = {"via": "files", "scope": "project", "files": {self.rel: "SKILL.md"}}
        self.config = {
            "schema_version": 1,
            "id": "impeccable",
            "source": {"kind": "bundled", "pin": "1.0"},
            "license": "MIT",
            "components": ["skills"],
            "targets": dict.fromkeys(addons.HARNESSES, self.route),
            "unsupported": {"hooks": list(addons.HARNESSES)},
            "verify": "Fixture skill is visible.",
            "conflicts": ["dok3-grill-me"],
        }

    def write_manifest(self, config=None):
        conf = self.config if config is None else config
        (self.manifests / "impeccable.json").write_text(json.dumps(conf), encoding="utf-8")

    def write_payload(self, pin, value):
        source = self.manifests / "payload" / "impeccable" / pin / "SKILL.md"
        source.parent.mkdir(parents=True, exist_ok=True)
        source.write_bytes(value)

    def sync(self, dry=False):
        state = addons.load_state(self.receipt)
        with redirect_stdout(io.StringIO()) as output:
            plan, enabled, claude, _ = addons.plan(self.manifests, ["impeccable"], "all", dry, self.target)
            addons.sync_claude(self.target, self.receipt, state, claude, dry)
            addons.sync_files(self.target, self.receipt, state, plan, enabled, dry)
        return output.getvalue()

    def test_manifests_cover_each_harness_and_explicit_modes(self):
        directory = ROOT / "presets" / "addons"
        self.assertEqual({p.stem for p in directory.glob("*.json")}, set(addons.ADDON_IDS))
        for manifest in sorted(directory.glob("*.json")):
            with self.subTest(name=manifest.stem):
                item = addons.load_manifest(directory, manifest.stem)
                self.assertEqual(set(item["targets"]), set(addons.HARNESSES))

    def test_claude_settings_update_and_remove_owned_keys(self):
        self.config["source"] = {"kind": "marketplace", "repo": "pbakaus/impeccable", "pin": "v1"}
        guide = {"via": "guide", "scope": "on-demand", "message": "Follow the upstream setup."}
        self.config["targets"] = dict.fromkeys(addons.HARNESSES, guide)
        self.config["targets"]["claude"] = {"via": "claude-plugin", "scope": "project"}
        self.write_manifest()

        settings = self.target / addons.CLAUDE_SETTINGS
        settings.parent.mkdir()
        original = {"permissions": {"deny": ["Read(.env)"]}, "enabledPlugins": {"other@local": True}}
        settings.write_text(json.dumps(original))
        self.assertIn("Would set", self.sync(dry=True))
        self.assertEqual(addons.read_json(settings), original)
        self.assertFalse(self.receipt.exists())

        self.sync()
        market = "impeccable"
        plugin = "impeccable@impeccable"
        registered = addons.read_json(settings)
        self.assertTrue(registered["enabledPlugins"][plugin])
        self.assertEqual(registered["extraKnownMarketplaces"][market]["source"]["ref"], "v1")
        self.assertEqual(registered["permissions"], original["permissions"])

        self.config["source"]["pin"] = "v2"
        self.write_manifest()
        self.sync()
        registered = addons.read_json(settings)
        self.assertEqual(registered["extraKnownMarketplaces"][market]["source"]["ref"], "v2")
        registered["enabledPlugins"][plugin] = False
        settings.write_text(json.dumps(registered))
        self.sync()
        self.assertIs(addons.read_json(settings)["enabledPlugins"][plugin], False)
        state = addons.load_state(self.receipt)
        addons.sync_claude(self.target, self.receipt, state, {}, False)
        self.assertEqual(addons.read_json(settings), registered)

    def test_claude_keeps_existing_marketplace_and_does_not_enable_its_plugin(self):
        desired = {"extraKnownMarketplaces": {"source": {"source": "github", "repo": "pbakaus/impeccable",
                                                        "ref": "v2"}}, "enabledPlugins": True}
        settings = self.target / addons.CLAUDE_SETTINGS
        settings.parent.mkdir()
        existing = {"extraKnownMarketplaces": {
            "impeccable": {"source": {"source": "github", "repo": "pbakaus/impeccable", "ref": "v1"}}
        }}
        settings.write_text(json.dumps(existing))
        state = addons.load_state(self.receipt)
        addons.sync_claude(self.target, self.receipt, state, {"impeccable": desired}, False)
        self.assertEqual(addons.read_json(settings), existing)
        self.assertFalse(self.receipt.exists())

    def test_project_mcp_pin_preview_update_and_uninstall(self):
        path = self.target / ".opencode/opencode.json"
        path.parent.mkdir()
        original = {"model": "project/model", "mcp": {"team": {"enabled": False}}}
        path.write_text(json.dumps(original))
        first = {"opencode": addons.ouroboros_mcp("opencode", "0.51.13"),
                 "pi": addons.ouroboros_mcp("pi", "0.51.13")}
        state = addons.load_state(self.receipt)
        addons.sync_mcp(self.target, self.receipt, state, first, True)
        self.assertFalse(self.receipt.exists())
        self.assertEqual(addons.read_json(path), original)

        addons.sync_mcp(self.target, self.receipt, state, first, False)
        self.assertEqual(addons.read_json(path)["mcp"]["ouroboros"], first["opencode"])
        self.assertEqual(first["opencode"]["command"][-4:], ["--runtime", "pi", "--llm-backend", "pi"])
        pi = self.target / ".pi/mcp.json"
        self.assertIn("ouroboros-ai[mcp]==0.51.13", addons.read_json(pi)["mcpServers"]["ouroboros"]["args"])
        second = {h: addons.ouroboros_mcp(h, "0.52.0") for h in first}
        addons.sync_mcp(self.target, self.receipt, state, second, False)
        self.assertEqual(addons.read_json(path)["mcp"]["ouroboros"], second["opencode"])

        modified = addons.read_json(path)
        modified["mcp"]["ouroboros"] = {"enabled": False}
        path.write_text(json.dumps(modified))
        addons.sync_mcp(self.target, self.receipt, state, {}, False)
        self.assertFalse(pi.exists())
        self.assertEqual(addons.read_json(path), modified)

    def test_project_mcp_does_not_override_existing_opencode_entry(self):
        root_config = self.target / "opencode.json"
        root_config.write_text('{"mcp":{"ouroboros":{"enabled":false}}}')
        addons.sync_mcp(self.target, self.receipt, addons.load_state(self.receipt),
                        {"opencode": addons.ouroboros_mcp("opencode", "0.51.13")}, False)
        self.assertFalse((self.target / ".opencode/opencode.json").exists())
        self.assertFalse(self.receipt.exists())

    def test_rejects_unknown_harness_and_missing_scope(self):
        invalid = deepcopy(self.config)
        invalid["targets"]["unknown"] = self.route
        self.write_manifest(invalid)
        with self.assertRaisesRegex(ValueError, "expected fields"):
            addons.load_manifest(self.manifests, "impeccable")
        invalid = deepcopy(self.config)
        del invalid["targets"]["claude"]["scope"]
        self.write_manifest(invalid)
        with self.assertRaisesRegex(ValueError, "expected fields"):
            addons.load_manifest(self.manifests, "impeccable")

    def test_rejects_paths_outside_skill_directory_and_duplicate_keys(self):
        for invalid in (".mcp.json", ".agents/skills/../escape.md",
                        ".agents/skills/tool/.git/config", ".agents/skills/tool/NUL.txt"):
            with self.subTest(path=invalid):
                self.route["files"] = {invalid: "SKILL.md"}
                self.write_manifest()
                with self.assertRaises(ValueError):
                    addons.load_manifest(self.manifests, "impeccable")
        replace = '{"schema_version": 1, "schema_version": 2}'
        (self.manifests / "impeccable.json").write_text(replace, encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "duplicate key"):
            addons.load_manifest(self.manifests, "impeccable")

    def test_dry_run_reports_paths_and_conflicts_without_writing(self):
        self.write_manifest()
        self.write_payload("1.0", b"first")
        output = self.sync(dry=True)
        self.assertIn(self.rel, output)
        self.assertIn("Overlapping skill triggers: dok3-grill-me", output)
        self.assertEqual(list(self.target.iterdir()), [])

    def test_updates_owned_files_and_keeps_local_changes(self):
        self.write_manifest()
        self.write_payload("1.0", b"first")
        self.sync()
        dest = self.target / self.rel
        self.assertEqual(dest.read_bytes(), b"first")
        self.config["source"]["pin"] = "2.0"
        self.write_manifest()
        self.write_payload("2.0", b"second")
        self.sync()
        self.assertEqual(dest.read_bytes(), b"second")
        dest.write_bytes(b"local")
        self.config["source"]["pin"] = "3.0"
        self.write_manifest()
        self.write_payload("3.0", b"third")
        self.assertIn("locally changed", self.sync())
        self.assertEqual(dest.read_bytes(), b"local")
        state = addons.load_state(self.receipt)
        with redirect_stdout(io.StringIO()) as output:
            addons.remove_owned(self.target, state, state["files"], False)
        self.assertIn("locally changed", output.getvalue())
        self.assertEqual(dest.read_bytes(), b"local")

    def test_matching_existing_file_is_never_claimed(self):
        self.write_manifest()
        self.write_payload("1.0", b"same")
        dest = self.target / self.rel
        dest.parent.mkdir(parents=True)
        dest.write_bytes(b"same")
        self.sync()
        self.assertEqual(addons.load_state(self.receipt)["files"], {})
        self.assertEqual(dest.read_bytes(), b"same")

    def test_recovers_receipt_with_pending_checksum(self):
        self.write_manifest()
        self.write_payload("1.0", b"first")
        self.sync()
        state = addons.load_state(self.receipt)
        state["files"][self.rel]["hashes"].append(addons.digest(b"second"))
        addons.save_state(self.receipt, state)
        self.config["source"]["pin"] = "2.0"
        self.write_manifest()
        self.write_payload("2.0", b"second")
        self.sync()
        self.assertEqual((self.target / self.rel).read_bytes(), b"second")
        self.assertEqual(addons.load_state(self.receipt)["files"][self.rel]["hashes"],
                         [addons.digest(b"second")])

    def test_symlinked_destination_is_rejected_before_install(self):
        self.write_manifest()
        self.write_payload("1.0", b"first")
        outside = self.root / "outside"
        outside.mkdir()
        try:
            (self.target / ".agents").symlink_to(outside, target_is_directory=True)
        except OSError as error:
            self.skipTest(str(error))
        with self.assertRaisesRegex(ValueError, "symlink in managed path"):
            self.sync()
        self.assertEqual(list(outside.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
