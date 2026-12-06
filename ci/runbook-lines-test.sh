#!/usr/bin/env bash
# Self-test of ci/runbook-lines.sh (line length and $name[) on the sample files of ci/testdata/runbook-lines/. The
# samples are .txt so that the Markdown checks leave their odd fences alone. Runs on the Mac (bash 3.2) and on Linux;
# reaches no account or network.

# Usage: ci/runbook-lines-test.sh
set -euo pipefail

src=$(cd "$(dirname "$0")" && pwd)
script=$src/runbook-lines.sh
data=$src/testdata/runbook-lines
failures=0

pass() { printf 'ok    %s\n' "$1"; }
bad() {
  printf 'FAIL  %s\n' "$1" >&2
  failures=$((failures + 1))
}

# check NAME EXPECTED_RC EXPECTED_OUTPUT LIMIT FILE...: the exit code and the whole output of the script.
check() {
  local name=$1 want_rc=$2 want_out=$3 limit=$4
  shift 4
  local out rc=0
  out=$(cd "$data" && LIMIT=$limit bash "$script" "$@" 2>&1) || rc=$?
  if [ "$rc" = "$want_rc" ] && [ "$out" = "$want_out" ]; then
    pass "$name"
  else
    bad "$name (exit $rc, wanted $want_rc; output: $out)"
  fi
}

check "a line of exactly the limit passes" 0 "" 100 at-limit.txt
check "a line one character over is flagged" 1 "over-limit.txt:7: 101 > 100" 100 over-limit.txt
check "accented text counts characters, not bytes" 1 "accents.txt:8: 101 > 100" 100 accents.txt
check "json, text, bare fences and prose are skipped" 0 "" 100 ignored.txt
check "tilde fence, nested fences, a fence closed by its own kind" 1 "fences.txt:4: 101 > 100
fences.txt:7: 102 > 100
fences.txt:17: 103 > 100
fences.txt:19: 122 > 100" 100 fences.txt
check "\$name[ is flagged outside single quotes only" 1 "subscripts.txt:4: \$k[ outside single quotes: write \${k}[
subscripts.txt:5: \$k[ outside single quotes: write \${k}[
subscripts.txt:12: \$z[ outside single quotes: write \${z}[
subscripts.txt:12: \$y[ outside single quotes: write \${y}[" 100 subscripts.txt
check "a heredoc body is text: its quotes and \$name[ are skipped, the lines after it are read" 1 "heredoc.txt:7: \$b[ outside single quotes: write \${b}[
heredoc.txt:11: \$c[ outside single quotes: write \${c}[
heredoc.txt:13: \$d[ outside single quotes: write \${d}[" 100 heredoc.txt
check "LIMIT overrides the default" 1 "at-limit.txt:4: 100 > 99" 99 at-limit.txt
check "every file is reported, the first red does not hide the next" 1 "over-limit.txt:7: 101 > 100
accents.txt:8: 101 > 100" 100 at-limit.txt over-limit.txt accents.txt

# The fence state restarts at each file: an unclosed block must not turn the next file's prose into code.
unclosed=$(mktemp)
trap 'rm -f "$unclosed"' EXIT
printf '```sh\necho x\n' >"$unclosed"
if out=$(bash "$script" "$unclosed" "$data/ignored.txt" 2>&1); then
  pass "an unclosed block ends with its file"
else
  bad "an unclosed block ends with its file ($out)"
fi

rc=0
bash "$script" >/dev/null 2>&1 || rc=$?
if [ "$rc" = 2 ]; then pass "no file is a usage error"; else bad "no file is a usage error (exit $rc)"; fi
rc=0
LIMIT=abc bash "$script" "$data/at-limit.txt" >/dev/null 2>&1 || rc=$?
if [ "$rc" = 2 ]; then
  pass "a LIMIT that is not a number is refused"
else
  bad "a LIMIT that is not a number is refused (exit $rc)"
fi

[ "$failures" = 0 ] || {
  echo "$failures check(s) failed" >&2
  exit 1
}
echo "all checks passed"
