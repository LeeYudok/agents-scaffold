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
        for route in config["targets"].values():
            validate_route(route)
            if route["via"] == "files" and source["kind"] != "bundled":
                raise ValueError("file routes require a bundled source")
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
    else:
        raise ValueError("invalid installation route")


def load_state(path):
    if not path.exists():
        return {"schema_version": 1, "enabled": [], "files": {}}
    state = read_json(path)
    require_keys(state, ("schema_version", "enabled", "files"))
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
    return desired, enabled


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
    state["enabled"] = sorted(enabled | {r["addon"] for r in files.values()})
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
    parser.add_argument("operation", choices=("validate", "sync", "uninstall", "record-mirrors"))
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--target", required=True, type=Path)
    parser.add_argument("--harness", required=True, choices=(*HARNESSES, "all"))
    parser.add_argument("--addon", action="append", default=[], choices=ADDON_IDS)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    target = args.target.resolve()
    state_path = project_path(target, STATE_REL)
    state = load_state(state_path)
    if args.operation == "record-mirrors":
        if state_path.is_file():
            record_mirrors(target, state_path, state)
        return
    if args.operation == "uninstall":
        remove_owned(target, state, state["files"], args.dry_run)
        if not args.dry_run and state_path.exists():
            state_path.unlink()
        return
    recorded = {addon for addon in state["enabled"] if (args.source / f"{addon}.json").is_file()}
    selected = sorted(set(args.addon) | recorded)
    if args.operation == "validate":
        plan(args.source, selected, args.harness, False, target, preview=False)
    else:
        desired, enabled = plan(args.source, selected, args.harness, args.dry_run, target)
        sync_files(target, state_path, state, desired, enabled, args.dry_run)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(1)
