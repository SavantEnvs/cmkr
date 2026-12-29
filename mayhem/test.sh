#!/usr/bin/env bash
#
# mayhem/test.sh — RUNS cmkr's tests (binary built by mayhem/build.sh in build-tests/):
#  1. upstream's ctest suite (build-tests/tests), minus the tests that need the network;
#  2. upstream CI's "was cmkr run" check: `cmkr gen` on the repo root must leave no diff;
#  3. golden diffs (extra, below).
# Each mayhem/golden/<case>/ holds a cmake.toml (+ sources) and the exact CMakeLists.txt that
# `cmkr gen` must produce from it. A neutered cmkr writes nothing, so every case fails.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SRC:=/mayhem}"
cd "$SRC"

emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

CMKR="$SRC/build-tests/cmkr"
[ -x "$CMKR" ] || { echo "missing $CMKR — mayhem/build.sh must build it" >&2; exit 2; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
passed=0 ; failed=0 ; skipped=0

# 1) Upstream ctest suite. Excluded because they need the network (the image runs offline):
#   fetch-content: cmake.toml uses [fetch-content] and FetchContent downloads from GitHub;
#   vcpkg:         cmkr build bootstraps vcpkg by cloning/downloading it;
#   protobuf:      needs vcpkg to install protobuf.
# msvc-runtime and relative-paths are Windows-only and not registered on Linux.
EXCLUDE='^(fetch-content|vcpkg|protobuf)$'
[ -f "$SRC/build-tests/tests/CTestTestfile.cmake" ] || { echo "missing build-tests/tests ctest tree" >&2; exit 2; }
ctest_out="$work/ctest.out"
(cd "$SRC/build-tests/tests" && ctest -E "$EXCLUDE" --output-on-failure) > "$ctest_out" 2>&1
cat "$ctest_out"
p=$(grep -cE '^ *[0-9]+/[0-9]+ Test +#[0-9]+: .* Passed' "$ctest_out" || true)
f=$(grep -cE '^ *[0-9]+/[0-9]+ Test +#[0-9]+: .*\*\*\*' "$ctest_out" || true)
[ "$p" -gt 0 ] || f=$((f + 1))   # no ctest test passed at all: fail loudly
passed=$((passed + p)); failed=$((failed + f)); skipped=$((skipped + 3))

# 2) Upstream CI: regenerating cmkr's own CMakeLists.txt files must not change the tree.
if "$CMKR" gen >/dev/null 2>&1 && git diff --exit-code -- . ':(exclude)cmake/cmkr.cmake'; then
  passed=$((passed + 1)); echo "PASS cmkr-gen-no-diff"
else
  failed=$((failed + 1)); echo "FAIL cmkr-gen-no-diff"
fi

for dir in "$SRC"/mayhem/golden/*/; do
  name="$(basename "$dir")"
  cp -r "$dir" "$work/$name"
  rm -f "$work/$name/CMakeLists.txt" "$work/$name/expected.CMakeLists.txt.orig"
  if (cd "$work/$name" && "$CMKR" gen >/dev/null 2>&1) \
     && [ -s "$work/$name/CMakeLists.txt" ] \
     && diff -u "$dir/CMakeLists.txt" "$work/$name/CMakeLists.txt"; then
    passed=$((passed + 1)); echo "PASS $name"
  else
    failed=$((failed + 1)); echo "FAIL $name"
  fi
done

# Invalid config must be rejected with a non-zero exit and no CMakeLists.txt.
bad="$work/bad"; mkdir "$bad"; printf '[project]\nname = "x"\nlanguages = ["NOPE"]\n' > "$bad/cmake.toml"
if (cd "$bad" && "$CMKR" gen >/dev/null 2>&1); then rc=0; else rc=$?; fi
if [ "$rc" -ne 0 ] && [ ! -e "$bad/CMakeLists.txt" ]; then passed=$((passed + 1)); echo "PASS reject-unknown-language"
else failed=$((failed + 1)); echo "FAIL reject-unknown-language"; fi

emit_ctrf cmake-ctest "$passed" "$failed" "$skipped"
