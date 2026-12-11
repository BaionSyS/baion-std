# BAION STD: Cross-Lineage Canonical JSON + SHA-256

[![verify](https://github.com/BaionSyS/baion-std/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/BaionSyS/baion-std/actions/workflows/verify.yml)

Seven independent implementations of the same canonicalization contract (C, C++, Rust, Go, D, Haskell, and OCaml) produce **byte-identical canonical JSON and identical SHA-256 digests** for the supported JSON domain. Shared conformance vectors and cross-lineage tests enforce that identity. Not "semantically equivalent." Identical bytes, identical hashes, every lineage.

```
./build_all.sh          # builds + tests all seven lineages, places every CLI
./verify_all_lineages.sh
```

**Prerequisites** (one toolchain per lineage): a C compiler and `make`; CMake >= 3.20 and a C++20 compiler; Rust (`cargo`); Go >= 1.22; D (`dmd` and `dub`); GHC >= 9.6 and `cabal` (aeson >= 2.2 is fetched by cabal); OCaml >= 5.x and `dune` with `yojson`, `digestif`, and `alcotest` (via opam); `python3` for the conformance tooling. A successful run ends with a 7/7 PASS table from `build_all.sh` and `PASS: 7/7 lineages agree ...` from the verifier, exit 0.

**Network and offline builds.** A first build is not fully offline.

- **C** fetches cJSON (pinned to commit `acc7623...`, the commit behind tag v1.7.18) with CMake `FetchContent`. Offline: `cmake -S c -B c/build -DFETCHCONTENT_SOURCE_DIR_CJSON=/path/to/cJSON`.
- **C++** uses an installed `nlohmann_json` >= 3.11 when one is present, and otherwise fetches v3.11.3 the same way. The test build uses an installed GoogleTest >= 1.14 when one is present, and otherwise fetches v1.14.0. Offline: install those packages, or pass `-DFETCHCONTENT_SOURCE_DIR_NLOHMANN_JSON=/path/to/json` and `-DFETCHCONTENT_SOURCE_DIR_GOOGLETEST=/path/to/googletest`.
- **Rust, Haskell, and OCaml** download crates, Hackage packages, and opam packages on a cold build. They need network or a warm package cache.
- **Go and D** have no external dependencies. The Go module uses only the standard library. The D package uses only the compiler runtime and Phobos, and the build passes `--skip-registry=all` so dub does not consult a package registry.

Later builds reuse populated caches.

`build_all.sh` builds each lineage with its native toolchain, runs its test suite (the D suite is `dub test`, which compiles and runs every `unittest` block), and places the CLI at `<lineage>/bin/baion_canon_hash`. That is the layout the verifier requires.

`verify_all_lineages.sh` feeds every vector in the conformance corpus (`conformance/accept.jsonl` and `conformance/reject.jsonl`) to every CLI. For each accept vector, all seven CLIs must emit the **same canonical JSON bytes** (`baion_canon_hash --canonical`) and the **same SHA-256** of those bytes, both matching the corpus pins. Reject vectors must be **uniformly refused** (see below). `conformance/differential_probe.py` sweeps generated danger-zone cases (number bands, escape forms, document framing) and fails on any accept/reject or hash disagreement. `conformance/fuzz_agreement.py` is a seeded randomized fuzzer (structured boundary-biased documents, byte mutations, raw garbage) that asserts the same seven-way agreement on every generated input. All seven lineages must be present. A missing binary fails the run, and one byte of disagreement anywhere fails the run.

**CI** (`.github/workflows/verify.yml`) runs on pull requests, on pushes to `main`, and on manual dispatch. A push to any other branch does not run it until a pull request is opened. The workflow builds and tests each lineage, including D's `unittest` blocks. A sanitizer job rebuilds C and C++ with ASan and UBSan (`-fno-sanitize-recover=all`) and runs the full corpus through `conformance/run_corpus_cli.py`. A sanitizer diagnostic or a signal death fails that job. It is not counted as an ordinary reject. The verify job then runs `verify_all_lineages.sh` (canonical bytes and SHA-256), `conformance/differential_probe.py`, and `conformance/fuzz_agreement.py` with seed `20260715`.

Release history: [CHANGELOG.md](CHANGELOG.md).

## Why this exists

BAION Systems builds multi-language systems where independently implemented components must agree on content-addressed storage keys. Each implementation canonicalizes a JSON document and hashes it. When independently implemented components compute the same digest for the same logical record, the digest can serve as a stable cross-language content identifier. Any mismatch becomes an immediate, testable conformance failure. That guarantee is only as good as the discipline that seven compilers, seven standard libraries, and seven JSON ecosystems emit the *same bytes*. This repository is that discipline, with tests.

The interesting engineering is in the edge cases: key ordering, number formatting (integer vs. float boundaries), UTF-8 escaping decisions, empty-container serialization. Each lineage's test suite pins these against a shared conformance fixture (`conformance_reference.json`), and the verifier proves the lineages against each other.

## Supported JSON domain

Cross-lineage byte-identity is enforced and tested for:

- objects (member names must be **unique**; see below), arrays, strings (full UTF-8, including multi-byte and escaped control characters **except U+0000**), booleans, null
- integers in the closed interval [-2^53, +2^53] (that is, |n| <= 9007199254740992). Every integer in this interval is exactly representable in IEEE-754 binary64. This bound is one wider than JavaScript's `MAX_SAFE_INTEGER` (2^53 - 1). +/-2^53 is admitted because it is exact in binary64, and the neighbor 2^53 + 1 (the first integer that is not exact) is rejected, so distinct values in the interval do not collapse when parsed. `0` and `-0` are still two accepted integer tokens for one value. Both canonicalize to `0`.
- floats in the **plain-decimal domain**: zero, or magnitude in [10^-6, 10^21), written without exponent notation. The canonical form is ECMAScript `ToString` (shortest round-trip digits, plain decimal) per RFC 8785 section 3.2.2.3. In every lineage, `1.0` becomes `1`, `-0.0` becomes `0`, and `0.1` stays `0.1`. An accepted fraction can still canonicalize to an integer greater than 2^53. `conformance/accept.jsonl` line 25 (`65219416364867774.9377591`) becomes `65219416364867780`, not the exact integer ending in 776. Shortest round-trip digits and the real value differ above 2^53. The integer-token rule above does not apply to that output, because the value entered as a fraction.

**Uniformly rejected:** these input classes are refused with a nonzero exit by all seven CLIs, and the verifier asserts the rejection is uniform:

- *Strings containing U+0000* (as the escape `\u0000` or a raw NUL byte). One lineage cannot represent embedded NUL losslessly, and accepting it anywhere would allow silent canonicalization collisions. A literal backslash followed by the text `u0000` (JSON `\\u0000`) is not a NUL and canonicalizes normally.
- *Objects with duplicate member names*, at any nesting depth. RFC 8259 leaves duplicate-name behavior undefined, and the seven JSON ecosystems genuinely diverge (keep-first, keep-last, keep-both), so object member names must be unique. Duplicates are detected on the *decoded* name: `{"a":1,"\u0061":2}` is rejected because `\u0061` decodes to `a`.
- *Numbers outside the plain-decimal domain*: exponent notation (`1e2` is rejected even though the value is in range; spell it `100`), integers beyond +/-2^53, and fractions below 10^-6 or at/above 10^21. Seven number formatters genuinely disagree in exponent territory. The supported domain is exactly where byte-identity is provable, and inside it the output is normalized rather than excluded.
- *Unpaired surrogate escapes* (a `\ud800`-`\udbff` escape not immediately followed by a low half, or a lone `\udc00`-`\udfff`): not Unicode scalar values, and ecosystems differ on replacement behavior. A literal backslash followed by surrogate text (`\\ud800`) is ordinary content.
- *Anything other than exactly one JSON document*: a leading UTF-8 BOM, trailing non-whitespace, concatenated documents, trailing commas, or empty input.
- *Invalid UTF-8*: stray continuation bytes, truncated sequences, overlong encodings, encoded surrogates, and code points above U+10FFFF. One ecosystem silently replaces invalid bytes with U+FFFD before hashing. Accepting invalid UTF-8 anywhere would allow silent canonicalization collisions.
- *Raw control characters* (U+0000-U+001F) inside string literals. RFC 8259 requires them escaped (`\t`, `\u001f`). Between tokens, only the four JSON whitespace bytes (tab, LF, CR, space) are accepted.
- *Malformed escapes and tokens*: an escape other than the eight RFC 8259 escapes or `\u` + exactly 4 hex digits; number tokens with leading zeros (`0635`), a bare trailing dot (`0.`), or attached junk (`2-`); literals not spelled exactly `null`/`true`/`false`.
- *JSON extensions* some parsers tolerate: comments (`//`, `/* */`), unquoted member names, and `NaN`/`Infinity`/`-Infinity` literals.

**Known exclusions:** none beyond the rejection classes above. The conformance corpus (`conformance/accept.jsonl`, pinned canonical bytes and hashes; `conformance/reject.jsonl`, uniform rejections; regenerated by `conformance/gen_corpus.py`, which refuses to rewrite either file when the seven CLIs disagree) is the authoritative definition of the supported domain. If your data stays in the supported domain, the byte-identity guarantee holds.

## Limitations

- **Trusted input.** The CLIs do not cap input size, nesting depth, or member count. A cap would change which documents are rejected, so all seven lineages would have to adopt the same limits in one release. Until then, treat the CLIs as trusted-input tools.
- **C locale.** The C number writer formats with `snprintf` and parses with `strtod`, both of which follow the process locale. The spellings above assume the default C locale. A locale that uses a comma as the decimal mark breaks the positional form. The C writer does not call `setlocale`.
- **UTF-16 member order.** Object member names sort by UTF-16 code units, as RFC 8785 section 3.2.3 requires. That order matches Unicode code-point order except when one name contains a character above U+FFFF (a surrogate pair) and another name is in U+E000..U+FFFF. `{"":1,"𐀀":2}` sorts the astral name first, because U+10000's high surrogate 0xD800 is less than U+E000.

## Layout

`./build_all.sh` is the supported way to build everything. Per-lineage equivalents (each must end with the CLI at `<lineage>/bin/baion_canon_hash`):

| Dir | Lineage | Build + test + place CLI |
|-----|---------|--------------------------|
| `c/` | C | `make -C c build && make -C c test` |
| `cpp/` | C++ | `cmake -S cpp -B cpp/build && cmake --build cpp/build && ctest --test-dir cpp/build` |
| `rust/` | Rust | `cd rust && cargo build --release && cargo test --release && mkdir -p bin && cp target/release/baion_canon_hash bin/` |
| `go/` | Go | `cd go && go build -o bin/baion_canon_hash ./cmd/baion_canon_hash && go test ./...` |
| `d/` | D | `cd d && dub build --config=cli --skip-registry=all && dub test --config=unittest --skip-registry=all` |
| `haskell/` | Haskell | `cd haskell && cabal build all && cabal test all && mkdir -p bin && cp "$(cabal list-bin baion-canon-hash)" bin/baion_canon_hash` |
| `ocaml/` | OCaml | `cd ocaml && make build test` |

Each lineage's `bin/baion_canon_hash` CLI reads UTF-8 JSON on stdin. With no flag it prints the lowercase SHA-256 hex of the canonical bytes. With `--canonical` it prints the canonical JSON bytes and no extra newline. Inputs outside the supported domain exit nonzero.

## Provenance

This is a public excerpt of BAION's internal STD libraries (developed since March 2026). This repository is limited to canonical JSON serialization and SHA-256 hashing. BAION's unreleased coordination and transport implementations are not included.

## License

MIT. See [LICENSE](LICENSE).
