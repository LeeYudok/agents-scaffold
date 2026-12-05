#!/usr/bin/env python3
"""지원 매트릭스 manifest 검사 (#37, a-1).

CI 게이트다. 문서를 자동으로 고치지 않는다 — 어긋나면 실패시키고 사람이 PR 로 반영한다.

검사 항목
  1. 스키마 — 필수 키, verdict 어휘, 날짜 형식
  2. 만료   — tier=full 인데 last_measured 가 policy.full_max_age_days 를 넘으면 실패
  3. 정합성 — tier 가 실제 capability 판정과 모순되면 실패
              (full 인데 fail/unverified 가 있으면 안 된다)
  4. 문서 대조 — README 가 주장하는 CLI 버전이 manifest 와 일치하는가

사용:  python3 scripts/dev/check-harness-matrix.py [--today YYYY-MM-DD] [--no-expiry] [--warn-days N]

  --no-expiry    만료(2)를 실패가 아니라 경고로 내린다. PR 검사용 — 날짜가 지났다는 이유로
                 무관한 PR 이 막히지 않게 한다. 만료 실패는 주간 워크플로(harness-matrix.yml)가 낸다.
  --warn-days N  tier=full 의 만료까지 N일 이하로 남으면 경고한다(실패 아님).

경고는 GitHub Actions 에서 `::warning::` 주석으로, 그 밖에서는 stderr 의 `WARN:` 줄로 나온다.
"""
import json
import os
import pathlib
import re
import sys
from datetime import date, datetime

ROOT = pathlib.Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "docs" / "harness-matrix.json"
VERDICTS = {"pass", "partial", "fail", "unverified", "inconclusive", "n/a"}
TIERS = {"full", "baseline", "experimental", "unsupported"}
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def fail(msgs):
    for m in msgs:
        print(f"FAIL: {m}", file=sys.stderr)
    return 1


def warn(msgs):
    for m in msgs:
        if os.environ.get("GITHUB_ACTIONS") == "true":
            print(f"::warning title=harness-matrix::{m}")
        else:
            print(f"WARN: {m}", file=sys.stderr)


def check_native_budget(h, today, max_age, errors, warnings):
    """코드스 전용 네이티브 예산 검사 (이슈 #86).

    이슈가 "선택적 진단"이라 스키마 오류는 실패, 오래된 측정은 경고만 낸다.
    (tier=baseline 공통 만료와 독립 — 진단이 오래됐다고 CI 를 막지 않는다.)
    capability 는 모든 하네스 공통이라 여기 전용 필드로 둔다.
    """
    hid = h.get("id", "<no id>")
    nbc = h.get("native_budget_check")
    if nbc is None:
        return
    for key in ("target", "budget_bytes", "last_measured", "measurement"):
        if key not in nbc:
            errors.append(f"{hid}.native_budget_check: 필수 키 누락 '{key}'")
    if not DATE_RE.match(nbc.get("last_measured", "")):
        errors.append(f"{hid}.native_budget_check: last_measured 형식 오류 '{nbc.get('last_measured')}'")
        return
    if not isinstance(nbc.get("measurement"), dict):
        errors.append(f"{hid}.native_budget_check: measurement 가 객체가 아니다")
        return
    mv = nbc["measurement"].get("verdict")
    if mv not in {"full", "partial", "unverified", "inconclusive"}:
        errors.append(f"{hid}.native_budget_check: 알 수 없는 verdict '{mv}'")
    if not nbc["measurement"].get("note"):
        errors.append(f"{hid}.native_budget_check: measurement.note 가 비어 있다 — 근거 없는 판정 금지")
    nbc_date = datetime.strptime(nbc["last_measured"], "%Y-%m-%d").date()
    nbc_age = (today - nbc_date).days
    if nbc_age > max_age:
        warnings.append(
            f"{hid}.native_budget_check: 마지막 실측이 {nbc_age}일 전이다 "
            f"(한도 {max_age}일). 재측정하고 갱신할 것"
        )


def main(argv):
    today = date.today()
    if "--today" in argv:
        today = datetime.strptime(argv[argv.index("--today") + 1], "%Y-%m-%d").date()
    no_expiry = "--no-expiry" in argv
    warn_days = None
    if "--warn-days" in argv:
        warn_days = int(argv[argv.index("--warn-days") + 1])

    data = json.loads(MANIFEST.read_text(encoding="utf-8"))
    errors = []
    warnings = []
    max_age = data["policy"]["full_max_age_days"]
    known_caps = set(data["capabilities"])

    for h in data["harnesses"]:
        hid = h.get("id", "<no id>")
        for key in ("id", "name", "cli_version", "last_measured", "tier", "capabilities"):
            if key not in h:
                errors.append(f"{hid}: 필수 키 누락 '{key}'")
        if h.get("tier") not in TIERS:
            errors.append(f"{hid}: 알 수 없는 tier '{h.get('tier')}'")
        if not DATE_RE.match(h.get("last_measured", "")):
            errors.append(f"{hid}: last_measured 형식 오류 '{h.get('last_measured')}'")
            continue

        measured = datetime.strptime(h["last_measured"], "%Y-%m-%d").date()
        age = (today - measured).days
        # 측정일은 KST 로 적고 CI 러너는 UTC 다. 시간대 차이로 하루 앞선 날짜는 허용한다 (#219).
        if age < -1:
            errors.append(f"{hid}: last_measured 가 미래다 ({h['last_measured']})")

        caps = h["capabilities"]
        missing = known_caps - set(caps)
        if missing:
            errors.append(f"{hid}: capability 항목 누락 {sorted(missing)}")
        for name, c in caps.items():
            if name not in known_caps:
                errors.append(f"{hid}: 정의되지 않은 capability '{name}'")
            if c.get("verdict") not in VERDICTS:
                errors.append(f"{hid}.{name}: 알 수 없는 verdict '{c.get('verdict')}'")
            if not c.get("evidence"):
                errors.append(f"{hid}.{name}: evidence 가 비어 있다 — 근거 없는 판정 금지")

        # 코드스 전용 네이티브 예산 검사 (이슈 #86)
        check_native_budget(h, today, max_age, errors, warnings)

        if h.get("tier") == "full":
            if age > max_age:
                (warnings if no_expiry else errors).append(
                    f"{hid}: tier=full 인데 마지막 실측이 {age}일 전이다 "
                    f"(한도 {max_age}일). 재측정하고 last_measured 를 갱신하거나 tier 를 강등할 것"
                )
            elif warn_days is not None and max_age - age <= warn_days:
                warnings.append(
                    f"{hid}: tier=full 실측이 {max_age - age}일 뒤 만료된다 "
                    f"(마지막 실측 {h['last_measured']}, 한도 {max_age}일). 만료 전에 재측정할 것"
                )
            bad = [n for n, c in caps.items()
                   if c.get("verdict") in {"fail", "unverified", "inconclusive"}]
            if bad:
                errors.append(f"{hid}: tier=full 인데 미확정/실패 capability 가 있다 {sorted(bad)}")

    # 문서 대조 — README 가 주장하는 버전이 manifest 와 같아야 한다
    for h in data["harnesses"]:
        ver = h["cli_version"].split()[-1]
        hits = [p.name for p in ROOT.glob("README*.md")
                if ver in p.read_text(encoding="utf-8")]
        docs = [p.name for p in (ROOT / "docs").glob("OPTIONS*.md")
                if ver in p.read_text(encoding="utf-8")]
        if not hits and not docs:
            errors.append(
                f"{h['id']}: manifest 의 cli_version '{ver}' 이 README/docs 어디에도 없다 "
                f"— 문서가 낡았거나 manifest 가 낡았다"
            )

    warn(warnings)
    if errors:
        return fail(errors)
    print(f"OK: {len(data['harnesses'])} harnesses, 기준일 {today}"
          + (f", 경고 {len(warnings)}건" if warnings else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
