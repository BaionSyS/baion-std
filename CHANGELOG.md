# Changelog

## Unreleased

### Fixed

- C accepts in-domain decimal tokens longer than the 63-byte number buffer in pinned cJSON 1.7.18. Spellings of 1 that are 63, 64, and 65 bytes long canonicalize to `1` in all seven lineages. Corpus rows `long_decimal_one_63`, `long_decimal_one_64`, and `long_decimal_one_65` pin those canonical bytes and their SHA-256.
- D `unittest` blocks run. CI, `build_all.sh`, and the README invoke `dub test`, and `d/dub.json` compiles the unittest configuration with `-unittest`. A binary built without that flag exits nonzero.
- `verify_all_lineages.sh` checks canonical JSON bytes and SHA-256 across all seven CLIs (`--canonical` plus hash mode). `conformance/gen_corpus.py` leaves `accept.jsonl` and `reject.jsonl` untouched when a candidate disagrees. `conformance/run_corpus_cli.py` treats sanitizer diagnostics and signal deaths as failures, not as clean rejects. The Go conformance test reads the repository-root `conformance_reference.json`.

### Documentation

- README states the C++20 requirement, the offline C/C++ fetch overrides (cJSON, nlohmann/json, GoogleTest), and that Go and D fetch no third-party packages. It states that `0` and `-0` are two tokens for one value, and that an accepted fraction (`conformance/accept.jsonl` line 25) can canonicalize to an integer greater than 2^53. Trusted-input scope, the C locale assumption, and the UTF-16 member-order rule are stated in the README.

## v0.2.2 — 2026-09-30

Corrective release. v0.2.1 remains published and tagged — this release
supersedes it rather than replacing it.

### Fixed

- **Object member names are now sorted by UTF-16 code units, as RFC 8785
  §3.2.3 requires** (all seven lineages). The fix was made 2026-07-19 and is
  released now. v0.2.1 sorted member names by byte / code-point order, which
  disagrees with UTF-16 order only for objects that mix member names above
  U+FFFF (written as a surrogate pair, high unit 0xD800..0xDBFF) with member
  names in U+E000..U+FFFF. For all other objects the two orders agree, so
  hashes differ from v0.2.1 **only** for objects mixing such names. Example:
  `{"":1,"𐀀":2}` now puts the astral name first.

### Added

- Conformance vector `utf16_key_order_astral_before_bmp` pinned in the
  corpus (accept list), so every lineage is locked to UTF-16 order at the
  astral / private-use boundary.
- Crash-aware fuzzer in CI: the principal verify workflow now runs the
  seven-way agreement fuzzer, and `verify_all_lineages.sh` no longer scores a
  crash (signal exit, 126, 127) as a clean rejection; only a controlled
  nonzero exit (1..125) counts as a refusal.

### Documentation

- Offline-build documentation: the C and C++ network fetch is stated
  honestly, and the offline flags are documented.

## v0.2.1 — 2026-07-15

Corrective release. v0.2.0 remains published and tagged — this release
supersedes it rather than replacing it (found → preserved → corrected →
tested → superseded).

### Fixed

- **C lineage undefined behavior on admitted input** (`c/src/canonical_json.c`,
  `write_number`): the integer fast-path evaluated `(double)(long long)d`
  *before* its `fabs(d) < 1e15` range guard. For integer-valued fraction
  tokens ≥ 2⁶³ inside the supported domain (e.g. `100000000000000000000.0`,
  |v| < 10²¹), the double→`long long` conversion is undefined behavior
  (C11 §6.3.1.4p1), caught by UBSan
  (`runtime error: 1e+20 is outside the range of representable values of
  type 'long long int'`). On tested x86-64 builds the conversion saturated
  and the code fell through to the correct big-integer branch, so all seven
  lineages agreed on the affected inputs — no known wrong hash was ever
  produced — but undefined behavior is not a cross-platform contract. The
  guard now runs before any conversion (`fabs(d) < 1e15 && trunc(d) == d`),
  the same order the C++ lineage already used.

### Added

- Regression vector `huge_integer_valued_float`
  (`{"x":100000000000000000000.0}`) pinned in the conformance corpus;
  all seven lineages agree (25 accept + 31 reject vectors green).
- Sanitizer CI gate for the two memory-unsafe lineages (C, C++):
  ASan + UBSan + float-cast-overflow with `-fno-sanitize-recover=all`,
  running each lineage's tests and the full corpus through the
  instrumented CLI (`conformance/run_corpus_cli.py`).

### Hardened

- C string buffer: allocation failures now latch an OOM flag and
  `baion_canonicalize_json` returns NULL (defined failure — never a
  partial canonical string, never a write through a failed allocation);
  `realloc` no longer assigned directly to the live pointer; capacity
  growth guarded against `size_t` overflow; the object-key sort array
  allocation is checked.
- Supply chain: workflow declares least-privilege
  `permissions: contents: read`; every job has a timeout; cJSON is
  fetched by commit SHA (`acc76239…`, the commit behind v1.7.18) instead
  of a movable tag; CI toolchains pinned to exact versions (Rust 1.94.0,
  DMD 2.112.0, GHC 9.6.7, cabal 3.16.1.0, pinned opam package versions);
  `rust/Cargo.lock` and `haskell/cabal.project.freeze` now committed.

### Known remaining limits (documented, not yet enforced)

- No enforced caps on input size, nesting depth, or member counts.
  Resource limits change which documents are *rejected*, so they are a
  cross-lineage contract change — all seven lineages must adopt identical
  limits in the same release. Planned for a future minor version; until
  then, treat the CLIs as trusted-input tools.
- The C number writer assumes the process stays in the default `C`
  locale (documented in-source).

## v0.2.0 — 2026-07-15

Cross-lineage hardening release: uniform rejection contract (invalid
UTF-8, raw controls, malformed escapes/tokens, duplicate keys, U+0000,
BOM, number domain), corpus-as-data conformance, seeded fuzz agreement
layer, ES-262 shortest-digits fix. Breaking: previously-accepted lax
inputs are now uniformly rejected. See the GitHub release notes.

## v0.1.3 — 2026-07-15

Uniform rejection of duplicate object keys across all seven lineages.

## v0.1.2 — 2026-07-15

Canonicalization contract round: uniform U+0000 rejection, Go number
normalization, `build_all.sh`, verifier reject-vectors (external review
round 2).

## v0.1.1 — 2026-07-15

Initial public release: seven-lineage canonical JSON + SHA-256,
byte-identity verified.
