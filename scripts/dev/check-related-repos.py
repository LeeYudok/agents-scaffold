#!/usr/bin/env python3
"""문서 링크가 docs/related-repos.json 의 관련 레포 정의와 맞는지 검사한다 (#195).

관련 레포(dotfiles·skills 등)의 주소는 docs/related-repos.json 한 곳에 둔다. 문서는 그 주소를
링크로 건다. 이 검사기는 두 가지를 잡는다.

  1. 옛 주소      previous_urls(원본을 옮기기 전 주소)를 가리키는 링크가 남아 있다. 원본을 옮기면
                  url 을 새 주소로 바꾸고 옛 주소를 previous_urls 에 넣는다.
  2. 제거된 경로  상대 링크가 retired_paths(예: 레포에서 빼낸 dotfiles/)를 가리킨다.
  3. AGENTS.yaml  x-related_repos 의 name·url 쌍이 이 정의와 같다(있을 때만, #197).

대상: git 이 추적하는 *.md, docs/*.html, docs/llms.txt. 과거 기록인 .claude/memory/ 는 본문 문구만
이라 검사하지 않는다.

사용: python3 scripts/dev/check-related-repos.py [--root <레포 루트>]
종료 코드: 0 = 일치, 1 = 불일치(파일:줄 과 기대값을 출력)
"""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

LINK = re.compile(r"\]\(([^)\s]+)\)|href=\"([^\"]+)\"")


def tracked_files(root: Path) -> list:
    try:
        out = subprocess.run(
            ["git", "-C", str(root), "ls-files"], capture_output=True, text=True, check=True
        ).stdout.split("\n")
    except (subprocess.CalledProcessError, FileNotFoundError):
        out = [str(p.relative_to(root)) for p in root.rglob("*") if p.is_file()]
    keep = []
    for rel in out:
        if not rel:
            continue
        if rel.endswith(".md") or rel == "docs/llms.txt" or (rel.startswith("docs/") and rel.endswith(".html")):
            keep.append(rel)
    return sorted(keep)


def check(root: Path) -> list:
    registry = json.loads((root / "docs" / "related-repos.json").read_text(encoding="utf-8"))
    repos = {r["name"]: r for r in registry["repos"]}
    errors = []
    yml = root / "AGENTS.yaml"
    if yml.is_file():
        pairs = dict(re.findall(r"\{name: *([\w.-]+), *url: *'([^']+)'", yml.read_text(encoding="utf-8")))
        for name, repo in repos.items():
            if pairs.get(name) != repo["url"]:
                errors.append(f"AGENTS.yaml: x-related_repos {name} = {pairs.get(name)} → {repo['url']}")
        for name in pairs.keys() - repos.keys():
            errors.append(f"AGENTS.yaml: x-related_repos {name} 는 docs/related-repos.json 에 없다")
    for rel in tracked_files(root):
        path = root / rel
        if not path.is_file():
            continue
        if rel.startswith(".claude/memory/"):
            continue
        for no, line in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
            for repo in repos.values():
                for old in repo.get("previous_urls", []):
                    if re.search(re.escape(old.rstrip("/")) + r"(?![\w.-])", line):
                        errors.append(f"{rel}:{no}: {old} → 옛 주소, {repo['url']} 로 링크")
            for m in LINK.finditer(line):
                target = m.group(1) or m.group(2)
                if "://" in target or target.startswith(("#", "mailto:")):
                    continue
                resolved = (path.parent / target.split("#")[0]).resolve()
                try:
                    inside = resolved.relative_to(root.resolve()).as_posix()
                except ValueError:
                    continue
                for repo in repos.values():
                    for retired in repo.get("retired_paths", []):
                        if inside == retired.rstrip("/") or inside.startswith(retired):
                            errors.append(f"{rel}:{no}: {target} → 제거된 경로, {repo['url']} 로 링크")
    return errors


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--root", default=Path(__file__).resolve().parents[2], type=Path)
    args = ap.parse_args()
    errors = check(args.root)
    for e in errors:
        print(e)
    if errors:
        print(f"관련 레포 링크 불일치 {len(errors)}건 (정의: docs/related-repos.json)", file=sys.stderr)
        return 1
    print("관련 레포 링크 일치")
    return 0


if __name__ == "__main__":
    sys.exit(main())
