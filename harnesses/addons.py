#!/usr/bin/env python3
"""Resolve opt-in add-ons and track the project files created by the installer."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

HARNESSES = ("claude", "codex", "agy", "pi", "opencode", "hermes")
COMPONENTS = {"skills", "agents", "commands", "hooks", "mcp", "plugin", "binary"}
ADDON_IDS = ("pae", "dok3orchestrator", "impeccable", "ecc", "superpowers", "ouroboros")
STATE_REL = ".agents/.scaffold-addons.json"
SKILL_ROOT = ".agents/skills/"
CLAUDE_SETTINGS = ".claude/settings.json"
CLAUDE_MARKETS = {"impeccable": "impeccable", "superpowers": "superpowers-dev", "ouroboros": "ouroboros"}
CLAUDE_FIELDS = ("extraKnownMarketplaces", "enabledPlugins")
MCP_CONFIGS = {"pi": (".pi/mcp.json", "mcpServers"), "opencode": (".opencode/opencode.json", "mcp")}
PORTABLE_PART = re.compile(r"[A-Za-z0-9_.-]+")
DIGEST = re.compile(r"[a-f0-9]{64}")
RESERVED = {"con", "prn", "aux", "nul", *(f"{kind}{n}" for kind in ("com", "lpt") for n in range(1, 10))}


def read_json(path):
    def unique_object(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"duplicate key {key!r} in {path.name}")
            result[key] = value
        return result

    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_object)


def parts(value):
    if not isinstance(value, str):
        raise ValueError("expected a relative path")
    segments = value.split("/")
    if any(
        not PORTABLE_PART.fullmatch(part)
        or part.lower() in (".", "..", ".git")
        or part.endswith(".")
        or part.split(".")[0].lower() in RESERVED
        for part in segments
    ):
        raise ValueError(f"invalid project path: {value}")
    return segments


def project_path(root, relative):
    path = root
    for part in parts(relative):
        path /= part
        if path.is_symlink():
            raise ValueError(f"symlink in managed path: {relative}")
    return path


def skill_path(path):
    segments = parts(path)
    if len(segments) < 4 or not path.startswith(SKILL_ROOT):
        raise ValueError(f"add-on skill files must be under {SKILL_ROOT}<name>/: {path}")
    return path


def require_keys(obj, required, optional=()):
    if not isinstance(obj, dict) or not set(required) <= obj.keys() <= set(required) | set(optional):
        raise ValueError(f"expected fields {', '.join(required)}")


def string_list(value, allowed=None):
    if not isinstance(value, list) or any(not isinstance(x, str) or not x for x in value):
        raise ValueError("expected a list of nonempty strings")
    if len(set(value)) != len(value) or (allowed is not None and not set(value) <= set(allowed)):
        raise ValueError("invalid or duplicate list entries")


def load_manifest(directory, addon):
    if addon not in ADDON_IDS:
        raise ValueError(f"unknown add-on: {addon}")
    path = directory / f"{addon}.json"
    if not path.is_file():
        raise ValueError(f"add-on {addon} is not available in this scaffold release")
    try:
        config = read_json(path)
        require_keys(config, ("schema_version", "id", "source", "license", "components",
                              "targets", "unsupported", "verify", "conflicts"))
        if type(config["schema_version"]) is not int or config["schema_version"] != 1 or config["id"] != addon:
            raise ValueError("invalid schema version or add-on ID")
        source = config["source"]
        require_keys(source, ("kind", "pin"), ("repo",))
        if source["kind"] not in ("bundled", "github", "local", "marketplace"):
            raise ValueError("invalid source kind")
        if not isinstance(source["pin"], str) or not source["pin"].strip():
            raise ValueError("source pin is required")
        if "repo" in source and (not isinstance(source["repo"], str)
                                 or not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", source["repo"])):
            raise ValueError("source repo must be owner/name")
        for field in ("license", "verify"):
            if not isinstance(config[field], str) or not config[field].strip():
                raise ValueError(f"{field} must be nonempty")
        string_list(config["components"], COMPONENTS)
        string_list(config["conflicts"])
        require_keys(config["unsupported"], (), COMPONENTS)
        for harnesses in config["unsupported"].values():
            string_list(harnesses, HARNESSES)
        require_keys(config["targets"], HARNESSES)
        for harness, route in config["targets"].items():
            validate_route(route)
            if route["via"] == "files" and source["kind"] != "bundled":
                raise ValueError("file routes require a bundled source")
            if route["via"] == "claude-plugin" and (
                harness != "claude" or addon not in CLAUDE_MARKETS or
                source["kind"] != "marketplace" or "repo" not in source or
                not PORTABLE_PART.fullmatch(source["pin"])
            ):
                raise ValueError("Claude plugins require a pinned GitHub marketplace and a Claude target")
            if route["via"] == "project-mcp" and (
                addon != "ouroboros" or harness not in MCP_CONFIGS
                or not re.fullmatch(r"v\d+\.\d+\.\d+", source["pin"])
            ):
                raise ValueError("project MCP requires a pinned Ouroboros release and a supported target")
    except (TypeError, ValueError) as error:
        raise ValueError(f"{path.name}: {error}") from error
    return config


def validate_route(route):
    require_keys(route, ("via", "scope"), ("message", "files", "check"))
    if route["via"] == "guide":
        if route["scope"] not in ("user", "on-demand", "project"):
            raise ValueError("invalid guide scope")
        if not isinstance(route.get("message"), str) or not route["message"].strip() or "files" in route:
            raise ValueError("guide must have a message and no file mappings")
        if "check" in route and route["check"] not in ("pae-marketplace", "dok3orchestrator"):
            raise ValueError("unknown local check")
    elif route["via"] == "files":
        if route["scope"] != "project" or "check" in route or "message" in route:
            raise ValueError("file routes must be project scoped")
        if not isinstance(route.get("files"), dict) or not route["files"]:
            raise ValueError("file route requires source/destination mappings")
        for dest, source in route["files"].items():
            skill_path(dest)
            parts(source)
    elif route["via"] == "claude-plugin":
        require_keys(route, ("via", "scope"))
        if route["scope"] != "project":
            raise ValueError("Claude plugin routes must be project scoped")
    elif route["via"] == "project-mcp":
        require_keys(route, ("via", "scope", "message"))
        if route["scope"] != "project" or not isinstance(route["message"], str) or not route["message"].strip():
            raise ValueError("project MCP routes require project scope and setup instructions")
    else:
        raise ValueError("invalid installation route")


def load_state(path):
    if not path.exists():
        return {"schema_version": 1, "enabled": [], "files": {}}
    state = read_json(path)
    require_keys(state, ("schema_version", "enabled", "files"), ("claude", "mcp"))
    if type(state["schema_version"]) is not int or state["schema_version"] != 1:
        raise ValueError("unsupported add-on receipt schema")
    string_list(state["enabled"], ADDON_IDS)
    if not isinstance(state["files"], dict):
        raise ValueError("invalid add-on file receipts")
    for relative, receipt in state["files"].items():
        skill_path(relative)
        require_keys(receipt, ("addon", "hashes"), ("mirror",))
        if receipt["addon"] not in state["enabled"]:
            raise ValueError(f"missing receipt owner: {relative}")
        string_list(receipt["hashes"])
        if not 1 <= len(receipt["hashes"]) <= 2 or not all(DIGEST.fullmatch(x) for x in receipt["hashes"]):
            raise ValueError(f"invalid file checksum: {relative}")
        if "mirror" in receipt and (
            not isinstance(receipt["mirror"], str) or not DIGEST.fullmatch(receipt["mirror"])
        ):
            raise ValueError(f"invalid Claude copy checksum: {relative}")
    require_keys(state.get("claude", {}), (), CLAUDE_MARKETS)
    for addon, entries in state.get("claude", {}).items():
        require_keys(entries, (), CLAUDE_FIELDS)
        if addon not in state["enabled"] or not entries:
            raise ValueError("invalid Claude plugin receipt")
        for field, versions in entries.items():
            if not isinstance(versions, list) or not 1 <= len(versions) <= 2:
                raise ValueError("invalid Claude setting versions")
            for value in versions:
                if field == "enabledPlugins":
                    if value is not True:
                        raise ValueError("invalid Claude plugin activation")
                else:
                    require_keys(value, ("source",))
                    require_keys(value["source"], ("source", "repo", "ref"))
    require_keys(state.get("mcp", {}), (), MCP_CONFIGS)
    for receipt in state.get("mcp", {}).values():
        require_keys(receipt, ("created", "values"))
        if ("ouroboros" not in state["enabled"] or type(receipt["created"]) is not bool
                or not isinstance(receipt["values"], list) or not 1 <= len(receipt["values"]) <= 2
                or not all(isinstance(value, dict) for value in receipt["values"])):
            raise ValueError("invalid project MCP receipt")
    return state


def atomic_write(path, data, mode=None, create=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".scaffold-", delete=False) as temp:
        scratch = Path(temp.name)
        try:
            temp.write(data)
            temp.flush()
            temp.close()
            if mode is not None:
                scratch.chmod(mode)
            if create:
                # An existing path must never be adopted or overwritten during a fresh copy.
                os.link(scratch, path)
            else:
                scratch.replace(path)
        finally:
            if scratch.exists():
                scratch.unlink()


def save_state(path, state):
    atomic_write(path, (json.dumps(state, indent=2, sort_keys=True) + "\n").encode())


def digest(data):
    return hashlib.sha256(data).hexdigest()


def file_hash(path):
    return digest(path.read_bytes()) if path.is_file() else None


def guide_status(check):
    if check == "pae-marketplace":
        config_dir = Path(os.environ.get("CLAUDE_CONFIG_DIR", Path.home() / ".claude"))
        registry = config_dir / "plugins" / "known_marketplaces.json"
        try:
            marketplaces = read_json(registry) if registry.is_file() else {}
            entry = marketplaces.get("pae-tools", {})
            local = entry.get("source", {}).get("source") in ("directory", "file")
        except (AttributeError, OSError, ValueError):
            return "local marketplace registration could not be read"
        return "local marketplace registered" if local else "local marketplace not registered"
    if check == "dok3orchestrator":
        return "dok3orchestrator found on PATH" if shutil.which("dok3orchestrator") else "dok3orchestrator not found on PATH"
    return ""


def plan(directory, selected, harness, dry_run, target, *, preview=True):
    desired = {}
    enabled = set()
    claude = {}
    mcp = {}
    selected_harnesses = HARNESSES if harness == "all" else (harness,)
    for addon in selected:
        manifest = load_manifest(directory, addon)
        pin = manifest["source"]["pin"]
        for name in selected_harnesses:
            route = manifest["targets"][name]
            if preview:
                print(f"Add-on {addon}@{pin} for {name}: {route['via']} ({route['scope']})")
            if route["via"] == "guide":
                if not preview:
                    continue
                print(f"  {route['message']}")
                status = guide_status(route.get("check"))
                if status:
                    print(f"  {status}")
                continue
            if route["via"] == "claude-plugin":
                claude[addon] = {
                    "extraKnownMarketplaces": {
                        "source": {"source": "github", "repo": manifest["source"]["repo"], "ref": pin},
                    },
                    "enabledPlugins": True,
                }
                if preview:
                    print(f"  {CLAUDE_SETTINGS}: {addon}@{CLAUDE_MARKETS[addon]}")
                    print(f"  {manifest['verify']}")
                continue
            if route["via"] == "project-mcp":
                mcp[name] = ouroboros_mcp(name, pin[1:])
                if preview:
                    print(f"  {MCP_CONFIGS[name][0]}: ouroboros")
                    print(f"  {route['message']}")
                continue
            enabled.add(addon)
            payload_root = directory / "payload" / addon / pin
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*", pin):
                raise ValueError(f"invalid bundled pin for {addon}")
            for relative, source in route["files"].items():
                if relative in desired:
                    if desired[relative][:2] != (addon, source):
                        raise ValueError(f"conflicting add-on output: {relative}")
                else:
                    dest = project_path(target, relative)
                    src = project_path(payload_root, source)
                    desired[relative] = (addon, source, dest, src.read_bytes())
                if dry_run:
                    print(f"  {relative}")
        active_conflicts = [x for x in manifest["conflicts"]
                            if x.split(".")[0] in selected or x.startswith("dok3-")]
        if preview and active_conflicts:
            print(f"  Overlapping skill triggers: {', '.join(active_conflicts)}")
    return desired, enabled, claude, mcp


def ouroboros_mcp(harness, version):
    command = [
        "uvx", "--isolated", "--python", ">=3.12", "--from", f"ouroboros-ai[mcp]=={version}",
        # OpenCode V2 is a client here. Ouroboros's OpenCode worker still uses the removed --pure flag.
        "ouroboros", "mcp", "serve", "--runtime", "pi", "--llm-backend", "pi",
    ]
    if harness == "pi":
        return {"command": command[0], "args": command[1:]}
    return {"type": "local", "command": command, "timeout": 300000}


def read_mcp_config(path, field):
    config = read_json(path) if path.exists() else {}
    if not isinstance(config, dict) or not isinstance(config.get(field, {}), dict):
        raise ValueError(f"{path.name}: expected an object for {field}")
    return config


def opencode_registration_exists(target):
    # OpenCode can read these files as well. Let the project own its existing registration.
    if any(project_path(target, relative).exists()
           for relative in ("opencode.jsonc", ".opencode/opencode.jsonc")):
        return True
    config = read_mcp_config(project_path(target, "opencode.json"), "mcp")
    return "ouroboros" in config.get("mcp", {})


def sync_mcp(target, state_path, state, desired, dry_run):
    owned = state.get("mcp", {}).copy()
    for harness in sorted(owned.keys() | desired.keys()):
        relative, field = MCP_CONFIGS[harness]
        path = project_path(target, relative)
        receipt = owned.get(harness)
        value = desired.get(harness)
        config = read_mcp_config(path, field)
        servers = config.get(field, {})
        current = servers.get("ouroboros")
        if "ouroboros" in servers and (not receipt or current not in receipt["values"]):
            print(f"  Keep {relative}: ouroboros (pre-existing or locally changed)")
            continue
        if value is not None and harness == "opencode" and opencode_registration_exists(target):
            print("  Use the existing OpenCode configuration for Ouroboros. See presets/addons/README.md.")
            value = None
        if value is None:
            if "ouroboros" not in servers:
                owned.pop(harness, None)
                continue
            print(f"  {'Would remove' if dry_run else 'Remove'} {relative}: ouroboros")
            if not dry_run:
                del servers["ouroboros"]
                if not servers:
                    del config[field]
                if not config and receipt["created"]:
                    path.unlink()
                else:
                    write_project_json(path, config)
                owned.pop(harness)
            continue
        if current == value:
            owned[harness] = dict(receipt, values=[value])
            continue
        print(f"  {'Would set' if dry_run else 'Set'} {relative}: ouroboros")
        if not dry_run:
            created = receipt["created"] if receipt else not path.exists()
            values = [value] if current is None else [current, value]
            owned[harness] = {"created": created, "values": values}
            state["mcp"] = owned
            state["enabled"] = sorted(set(state["enabled"]) | {"ouroboros"})
            save_state(state_path, state)
            config.setdefault(field, {})["ouroboros"] = value
            write_project_json(path, config)
            owned[harness]["values"] = [value]
    if not dry_run:
        if owned:
            state["mcp"] = owned
        else:
            state.pop("mcp", None)


def claude_key(addon, field):
    market = CLAUDE_MARKETS[addon]
    return market if field == "extraKnownMarketplaces" else f"{addon}@{market}"


def owns_claude_value(field, value, versions):
    return value is True and bool(versions) if field == "enabledPlugins" else value in versions


def read_claude(path):
    settings = read_json(path) if path.exists() else {}
    if not isinstance(settings, dict) or any(
        field in settings and not isinstance(settings[field], dict) for field in CLAUDE_FIELDS
    ):
        raise ValueError(f"{CLAUDE_SETTINGS}: expected objects for Claude plugin settings")
    return settings


def write_project_json(path, settings):
    mode = path.stat().st_mode & 0o777 if path.exists() else 0o644
    atomic_write(path, (json.dumps(settings, indent=2, ensure_ascii=False) + "\n").encode(), mode=mode)


def stage_claude(target, stage, owned):
    if not owned:
        return
    settings = read_claude(project_path(target, CLAUDE_SETTINGS))
    staged_path = project_path(stage, CLAUDE_SETTINGS)
    staged = read_claude(staged_path)
    for field in CLAUDE_FIELDS:
        for addon, fields in owned.items():
            if field not in fields:
                continue
            key = claude_key(addon, field)
            value = settings.get(field, {}).get(key)
            if owns_claude_value(field, value, fields[field]):
                staged.setdefault(field, {})[key] = value
    if staged_path.exists() or staged:
        write_project_json(staged_path, staged)


def sync_claude(target, state_path, state, desired, dry_run):
    owned = state.get("claude", {})
    if not owned and not desired:
        return
    path = project_path(target, CLAUDE_SETTINGS)
    settings = read_claude(path)
    final = {}
    pending = {addon: dict(fields) for addon, fields in owned.items()}
    changed = False
    for addon in sorted(owned.keys() | desired.keys()):
        entries = desired.get(addon, {})
        previous = owned.get(addon, {})
        market = CLAUDE_MARKETS[addon]
        if entries:
            existing = settings.get("extraKnownMarketplaces", {}).get(market)
            if market in settings.get("extraKnownMarketplaces", {}) and (
                existing != entries["extraKnownMarketplaces"]
                and existing not in previous.get("extraKnownMarketplaces", [])
            ):
                print(f"  Keep Claude marketplace {market} (pre-existing or locally changed)")
                entries = {}
        for field in CLAUDE_FIELDS if entries else reversed(CLAUDE_FIELDS):
            group = settings.get(field, {})
            key = claude_key(addon, field)
            current = group.get(key)
            versions = previous.get(field, [])
            if key in group and not owns_claude_value(field, current, versions):
                continue
            if not entries:
                if key not in group:
                    continue
                if field == "extraKnownMarketplaces" and any(
                    name.endswith(f"@{market}") for name in settings.get("enabledPlugins", {})
                ):
                    continue
                print(f"  {'Would remove' if dry_run else 'Remove'} {CLAUDE_SETTINGS}: {field}.{key}")
                del group[key]
                if not group:
                    del settings[field]
                changed = True
                continue
            value = entries[field]
            final.setdefault(addon, {})[field] = [value]
            if key in group and current == value:
                continue
            pending.setdefault(addon, {})[field] = [value] if key not in group else [current, value]
            print(f"  {'Would set' if dry_run else 'Set'} {CLAUDE_SETTINGS}: {field}.{key}")
            settings.setdefault(field, {})[key] = value
            changed = True
    if dry_run:
        return
    if changed:
        # Record accepted old and new values before replacement so an interrupted write is retryable.
        state["claude"] = pending
        state["enabled"] = sorted(set(state["enabled"]) | pending.keys())
        save_state(state_path, state)
        write_project_json(path, settings)
    if final:
        state["claude"] = final
    else:
        state.pop("claude", None)


def remove_file(target, relative, hashes, dry_run):
    try:
        dest = project_path(target, relative)
    except ValueError:
        print(f"  Keep {relative} (symlink in path)")
        return
    current = file_hash(dest)
    if current in hashes:
        print(f"  {'Would remove' if dry_run else 'Remove'} {relative}")
        if not dry_run:
            dest.unlink()
    elif dest.exists():
        print(f"  Keep {relative} (locally changed)")


def mirror_path(relative):
    return ".claude/skills/" + relative[len(SKILL_ROOT):]


def remove_owned(target, state, obsolete, dry_run):
    for relative in sorted(obsolete):
        receipt = state["files"][relative]
        if "mirror" in receipt and not (target / ".claude/skills").is_symlink():
            remove_file(target, mirror_path(relative), [receipt["mirror"]], dry_run)
        remove_file(target, relative, receipt["hashes"], dry_run)


def record_mirrors(target, state_path, state):
    for relative, receipt in state["files"].items():
        mirror = project_path(target, mirror_path(relative))
        current = file_hash(mirror)
        if current in receipt["hashes"]:
            receipt["mirror"] = current
    save_state(state_path, state)


def sync_files(target, state_path, state, desired, enabled, dry_run):
    files = state["files"]
    obsolete = files.keys() - desired.keys()
    remove_owned(target, state, obsolete, dry_run)
    if dry_run:
        return
    for relative in obsolete:
        del files[relative]
    if state.get("mcp"):
        enabled.add("ouroboros")
    state["enabled"] = sorted(enabled | {r["addon"] for r in files.values()} | state.get("claude", {}).keys())
    for relative, (addon, _, dest, data) in sorted(desired.items()):
        receipt = files.get(relative)
        current = file_hash(dest)
        new = digest(data)
        legacy_skills = target / ".claude" / "skills"
        legacy = target / mirror_path(relative)
        if not receipt and not legacy_skills.is_symlink() and (legacy.exists() or legacy.is_symlink()):
            print(f"  Keep {legacy.relative_to(target)} (pre-existing Claude skill)")
            continue
        if (receipt and receipt["addon"] != addon) or (
            dest.exists() and (not receipt or current not in receipt["hashes"])
        ):
            print(f"  Keep {relative} (pre-existing or locally changed)")
            continue
        updated = dict(receipt or {}, addon=addon, hashes=[new])
        if current == new:
            files[relative] = updated
            continue
        # Record both versions before replacing a file so a retry can identify either.
        tracked = [current, new] if current is not None else [new]
        files[relative] = dict(updated, hashes=tracked)
        save_state(state_path, state)
        try:
            atomic_write(dest, data, mode=0o644, create=current is None)
        except FileExistsError:
            if receipt:
                files[relative] = receipt
            else:
                del files[relative]
            save_state(state_path, state)
            raise ValueError(f"{relative} appeared while installing; left it in place") from None
        files[relative] = updated
        print(f"  {'Update' if current else 'Install'} {relative}")
    if state["enabled"] or files:
        save_state(state_path, state)
    elif state_path.exists():
        state_path.unlink()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("operation", choices=("validate", "sync", "uninstall", "record-mirrors", "stage-claude"))
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--target", required=True, type=Path)
    parser.add_argument("--harness", required=True, choices=(*HARNESSES, "all"))
    parser.add_argument("--addon", action="append", default=[], choices=ADDON_IDS)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--stage", type=Path)
    args = parser.parse_args()
    target = args.target.resolve()
    state_path = project_path(target, STATE_REL)
    state = load_state(state_path)
    if args.operation == "stage-claude":
        stage_claude(target, args.stage, state.get("claude", {}))
        return
    if args.operation == "record-mirrors":
        if state_path.is_file():
            record_mirrors(target, state_path, state)
        return
    if args.operation == "uninstall":
        sync_claude(target, state_path, state, {}, args.dry_run)
        sync_mcp(target, state_path, state, {}, args.dry_run)
        remove_owned(target, state, state["files"], args.dry_run)
        if not args.dry_run and state_path.exists():
            state_path.unlink()
        return
    recorded = {addon for addon in state["enabled"] if (args.source / f"{addon}.json").is_file()}
    selected = sorted(set(args.addon) | recorded)
    if args.operation == "validate":
        _, _, claude, mcp = plan(args.source, selected, args.harness, False, target, preview=False)
        if claude or state.get("claude"):
            read_claude(project_path(target, CLAUDE_SETTINGS))
        for harness in mcp.keys() | state.get("mcp", {}).keys():
            relative, field = MCP_CONFIGS[harness]
            read_mcp_config(project_path(target, relative), field)
            if harness == "opencode":
                opencode_registration_exists(target)
    else:
        desired, enabled, claude, mcp = plan(args.source, selected, args.harness, args.dry_run, target)
        sync_claude(target, state_path, state, claude, args.dry_run)
        sync_mcp(target, state_path, state, mcp, args.dry_run)
        sync_files(target, state_path, state, desired, enabled, args.dry_run)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(1)
