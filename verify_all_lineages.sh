#!/usr/bin/env bash
# BAION STD — Cross-Lineage Byte-Identity Verifier (corpus-driven)
# Feeds every conformance-corpus input to every lineage's baion_canon_hash CLI.
# Accept cases must emit the corpus-pinned canonical JSON bytes (--canonical)
# in all seven lineages, and those bytes must hash to the corpus-pinned
# SHA-256: both the CLI's own digest and a local sha256 of the bytes.
# Reject cases must exit nonzero in all seven. A missing CLI is a FAILURE,
# not a skip: partial participation would let the strongest claim in this
# repo pass vacuously.
#
# Hash mode (no flag) prints lowercase SHA-256 hex and a newline. Canonical
# mode writes the canonical JSON bytes with no added newline.
#
# Vectors live in conformance/accept.jsonl + conformance/reject.jsonl (one
# JSON object per line; inputs are JSON-escaped strings so escape-sensitive
# bytes — NUL, BOM, lone surrogates — survive text editing losslessly).
# Regenerate/extend via conformance/gen_corpus.py, which refuses to rewrite
# either corpus file when any candidate disagrees. This script never invents
# an expected hash: pins come only from the corpus.
set -u
set -o pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
LINEAGES=(c cpp rust go d haskell ocaml)
EXPECTED=${#LINEAGES[@]}
ACCEPT="$HERE/conformance/accept.jsonl"
REJECT="$HERE/conformance/reject.jsonl"

fail=0
missing=0
for L in "${LINEAGES[@]}"; do
  if [ ! -x "$HERE/$L/bin/baion_canon_hash" ]; then
    echo "MISSING $L (no CLI at $L/bin/baion_canon_hash — build it first; see README)"
    missing=1
  fi
done
for f in "$ACCEPT" "$REJECT"; do
  if [ ! -f "$f" ]; then
    echo "MISSING corpus file $f (run conformance/gen_corpus.py)"
    missing=1
  fi
done
if [ "$missing" -ne 0 ]; then
  echo "FAIL: all $EXPECTED lineages and both corpus files are required"
  exit 1
fi

work=$(mktemp -d) || { echo "FAIL: mktemp"; exit 1; }
trap 'rm -rf "$work"' EXIT

# Decode each corpus row to TSV. Accept rows are
# name<TAB>base64(input)<TAB>sha256<TAB>base64(canonical UTF-8).
# Reject rows omit the canonical column. The exit status of this parser is
# the status of the function: a bad row must fail the verifier even when
# earlier rows were already printed.
corpus_rows() {
  python3 - "$1" "$2" <<'PY'
import base64, json, sys
path, kind = sys.argv[1], sys.argv[2]
try:
    lines = open(path, encoding="utf-8").read().splitlines()
except OSError as exc:
    print(f"corpus read error: {exc}", file=sys.stderr)
    sys.exit(1)
for lineno, line in enumerate(lines, 1):
    if not line.strip():
        continue
    try:
        row = json.loads(line)
        name = row["name"]
        raw = row["input"].encode("utf-8")
        pin = row.get("sha256", "")
        if not isinstance(name, str) or any(c in name for c in "\t\n\r"):
            raise ValueError("bad name")
        if kind == "accept":
            if not isinstance(pin, str) or len(pin) != 64:
                raise ValueError("sha256 must be 64 hex chars")
            canon = row["canonical"].encode("utf-8")
        else:
            canon = b""
    except (KeyError, TypeError, ValueError, json.JSONDecodeError) as exc:
        print(f"{path}:{lineno}: {exc}", file=sys.stderr)
        sys.exit(1)
    fields = [name, base64.b64encode(raw).decode("ascii"), pin]
    if kind == "accept":
        fields.append(base64.b64encode(canon).decode("ascii"))
    print("\t".join(fields))
PY
}

if ! corpus_rows "$ACCEPT" accept > "$work/accept.tsv"; then
  echo "FAIL: could not parse $ACCEPT"
  exit 1
fi
if ! corpus_rows "$REJECT" reject > "$work/reject.tsv"; then
  echo "FAIL: could not parse $REJECT"
  exit 1
fi

file_sha256() {
  local sum
  sum=$(sha256sum "$1") || return 1
  printf '%s' "${sum%% *}"
}

# Accept pass: pinned canonical bytes and pinned hash, across all seven.
n_accept=0
while IFS=$'\t' read -r name b64 pin canon_b64; do
  [ -n "${name:-}" ] || continue
  n_accept=$((n_accept + 1))
  echo "accept: $name"
  if ! printf '%s' "$b64" | base64 -d > "$work/in"; then
    echo "  FAIL could not decode input"
    fail=1
    continue
  fi
  if ! printf '%s' "$canon_b64" | base64 -d > "$work/pin_canon"; then
    echo "  FAIL could not decode pinned canonical bytes"
    fail=1
    continue
  fi
  pin_sum=$(file_sha256 "$work/pin_canon") || { echo "  FAIL sha256 of pinned canonical bytes"; fail=1; continue; }
  if [ "$pin_sum" != "$pin" ]; then
    echo "  FAIL corpus sha256 does not match pinned canonical bytes ($pin_sum != $pin)"
    fail=1
  fi
  for L in "${LINEAGES[@]}"; do
    if ! "$HERE/$L/bin/baion_canon_hash" --canonical < "$work/in" > "$work/canon"; then
      echo "  ERROR $L --canonical exited nonzero"
      fail=1
      continue
    fi
    if cmp -s "$work/canon" "$work/pin_canon"; then
      printf '  BYTES %-8s match\n' "$L"
    else
      printf '  DIFF  %-8s canonical bytes differ from pin\n' "$L"
      fail=1
    fi
    if ! h="$("$HERE/$L/bin/baion_canon_hash" < "$work/in")"; then
      echo "  ERROR $L hash mode exited nonzero"
      fail=1
      continue
    fi
    sum=$(file_sha256 "$work/canon") || { echo "  FAIL sha256 of $L canonical bytes"; fail=1; continue; }
    if [ "${#h}" -eq 64 ] && [ "$h" = "$pin" ] && [ "$sum" = "$pin" ]; then
      printf '  MATCH %-8s %s\n' "$L" "$h"
    else
      printf '  DIFF  %-8s cli %s bytes %s pinned %s\n' "$L" "$h" "$sum" "$pin"
      fail=1
    fi
  done
done < "$work/accept.tsv"

# Fixture file pass — canonical bytes and hash, seven ways.
# The first successful canonical buffer is the reference; every lineage
# must match it, and each CLI hash must be the SHA-256 of those bytes.
ref_hash=""
: > "$work/fix_ref"
echo "fixture: conformance_reference.json"
for L in "${LINEAGES[@]}"; do
  if ! "$HERE/$L/bin/baion_canon_hash" --canonical < "$HERE/conformance_reference.json" > "$work/fix_canon"; then
    echo "  ERROR $L on fixture canonical bytes"
    fail=1
    continue
  fi
  if [ ! -s "$work/fix_ref" ]; then
    cp "$work/fix_canon" "$work/fix_ref"
  fi
  if cmp -s "$work/fix_canon" "$work/fix_ref"; then
    printf '  BYTES %-8s match\n' "$L"
  else
    printf '  DIFF  %-8s fixture canonical bytes\n' "$L"
    fail=1
  fi
  if ! h="$("$HERE/$L/bin/baion_canon_hash" < "$HERE/conformance_reference.json")"; then
    echo "  ERROR $L on fixture hash"
    fail=1
    continue
  fi
  sum=$(file_sha256 "$work/fix_canon") || { echo "  FAIL fixture sha256 $L"; fail=1; continue; }
  [ -z "$ref_hash" ] && ref_hash="$h"
  if [ "${#h}" -eq 64 ] && [ "$h" = "$ref_hash" ] && [ "$sum" = "$h" ]; then
    printf '  MATCH %-8s %s\n' "$L" "$h"
  else
    printf '  DIFF  %-8s cli %s bytes %s ref %s\n' "$L" "$h" "$sum" "$ref_hash"
    fail=1
  fi
done

# Reject pass: every lineage must DELIBERATELY refuse these. A clean rejection is
# a controlled nonzero exit (1..125). A crash is NOT a rejection: a segfault
# (SIGSEGV → 139), abort (SIGABRT → 134), any signal death (≥128), or an
# exec/permission failure (126/127) means the canonicalizer died on malformed
# input instead of refusing it — a memory-safety/robustness defect that must
# fail the gate, not pass as "REJECT ok". (Prior behavior scored any nonzero
# exit as a pass, so a crashing lineage looked correct.)
n_reject=0
while IFS=$'\t' read -r name b64 _; do
  [ -n "${name:-}" ] || continue
  n_reject=$((n_reject + 1))
  echo "reject: $name"
  for L in "${LINEAGES[@]}"; do
    printf '%s' "$b64" | base64 -d | "$HERE/$L/bin/baion_canon_hash" >/dev/null 2>&1
    rc=$?
    if [ "$rc" -eq 0 ]; then
      printf '  BAD   %-8s accepted input it must reject\n' "$L"
      fail=1
    elif [ "$rc" -ge 126 ]; then
      printf '  CRASH %-8s exited %d (signal/exec failure, not a clean reject)\n' "$L" "$rc"
      fail=1
    else
      printf '  REJECT %-7s ok (exit %d)\n' "$L" "$rc"
    fi
  done
done < "$work/reject.tsv"

if [ "$n_accept" -eq 0 ] || [ "$n_reject" -eq 0 ]; then
  echo "FAIL: corpus is empty (accept=$n_accept reject=$n_reject) — refusing a vacuous pass"
  fail=1
fi

if [ "$fail" -eq 0 ]; then
  echo "PASS: $EXPECTED/$EXPECTED lineages agree on canonical bytes and SHA-256 for $n_accept accept + $n_reject reject vectors"
else
  echo "FAIL: byte-identity failure"
fi
exit $fail
