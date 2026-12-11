#!/usr/bin/env python3
# BAION STD conformance runner — Observer for ONE CLI against the pinned corpus.
# Spec: repo README "Conformance corpus"; companion to verify_all_lineages.sh.
#
# WHY this exists: verify_all_lineages.sh requires all seven CLIs at once, so
# it cannot exercise a single instrumented build (sanitizer CI builds only the
# C or C++ lineage). This runner holds one CLI to the same corpus contract:
# every accept vector must emit the pinned canonical bytes (--canonical) and
# hash them to the pinned SHA-256. Every reject vector must exit with a clean
# status in 1..125.
#
# ASan's default is abort_on_error=0, so a sanitizer hit calls _exit(1). That
# is the same status as an ordinary reject. UBSan and ASan both write a
# diagnostic to stderr before they stop. Those diagnostics, and any signal
# death (negative status, or 126+), fail the run instead of counting as a
# rejection. Accept-path failures already fail on a nonzero status; the same
# diagnostic check makes the log say why.
#
# Usage: run_corpus_cli.py <path-to-baion_canon_hash>
import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent

# Substrings the sanitizer runtimes print. None of the CLIs use these phrases
# for an ordinary rejection.
_SAN_NEEDLES = (
    "AddressSanitizer",
    "LeakSanitizer",
    "UndefinedBehaviorSanitizer",
    "runtime error:",
    "SUMMARY: AddressSanitizer",
    "SUMMARY: UndefinedBehaviorSanitizer",
)


def crash_reason(proc: subprocess.CompletedProcess) -> str | None:
    err = proc.stderr.decode("utf-8", errors="replace")
    for needle in _SAN_NEEDLES:
        if needle in err:
            tail = err.strip().splitlines()[-1][:400] if err.strip() else needle
            return f"sanitizer failure ({needle}), exit={proc.returncode}: {tail}"
    if proc.returncode < 0 or proc.returncode >= 126:
        return f"crash exit={proc.returncode}"
    return None


def run(cli: Path, payload: bytes, canonical: bool) -> subprocess.CompletedProcess | None:
    cmd = [str(cli)]
    if canonical:
        cmd.append("--canonical")
    try:
        return subprocess.run(cmd, input=payload, capture_output=True, timeout=30)
    except subprocess.TimeoutExpired:
        print(f"FAIL: {cli} timed out (canonical={canonical})", file=sys.stderr)
        return None


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <path-to-baion_canon_hash>", file=sys.stderr)
        return 2
    cli = Path(sys.argv[1])
    if not cli.exists():
        print(f"FAIL: CLI not found at {cli}", file=sys.stderr)
        return 1

    failures = 0

    for line in (HERE / "accept.jsonl").read_text().splitlines():
        case = json.loads(line)
        payload = case["input"].encode("utf-8")
        if "canonical" not in case or "sha256" not in case:
            print(f"ACCEPT {case.get('name', '?')}: FAIL (corpus row missing canonical or sha256)")
            failures += 1
            continue
        canon_proc = run(cli, payload, True)
        hash_proc = run(cli, payload, False)
        if canon_proc is None or hash_proc is None:
            failures += 1
            continue
        got_canon = canon_proc.stdout.decode("utf-8", errors="replace")
        got_hash = hash_proc.stdout.decode().strip()
        reason = crash_reason(canon_proc) or crash_reason(hash_proc)
        if reason or canon_proc.returncode != 0 or hash_proc.returncode != 0 \
                or got_canon != case["canonical"] or got_hash != case["sha256"]:
            print(
                f"ACCEPT {case['name']}: FAIL "
                f"(canon_exit={canon_proc.returncode}, hash_exit={hash_proc.returncode}, "
                f"got_hash={got_hash or '<empty>'}, want_hash={case['sha256']}, "
                f"canon_ok={got_canon == case['canonical']}, reason={reason})"
            )
            failures += 1
        else:
            print(f"ACCEPT {case['name']}: ok")

    for line in (HERE / "reject.jsonl").read_text().splitlines():
        case = json.loads(line)
        proc = run(cli, case["input"].encode("utf-8"), False)
        if proc is None:
            failures += 1
            continue
        reason = crash_reason(proc)
        if reason:
            print(f"REJECT {case['name']}: FAIL ({reason})")
            failures += 1
        elif proc.returncode == 0:
            print(f"REJECT {case['name']}: FAIL (accepted, exit=0)")
            failures += 1
        elif not 1 <= proc.returncode <= 125:
            print(f"REJECT {case['name']}: FAIL (exit={proc.returncode})")
            failures += 1
        else:
            print(f"REJECT {case['name']}: ok")

    if failures:
        print(f"FAIL: {failures} corpus case(s) failed for {cli}")
        return 1
    print(f"PASS: corpus green for {cli}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
