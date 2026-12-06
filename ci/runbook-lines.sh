#!/usr/bin/env bash
# Flags what breaks when a runbook's shell code block is pasted into a terminal: a line over the limit, and $name[
# outside single quotes (zsh reads a subscript: "bad math expression"; ${name}[ is fine). Heredoc bodies are skipped.
# Counts Unicode characters, not bytes: the locale is forced to C and UTF-8 continuation bytes are not counted, so
# macOS awk, mawk and gawk agree.

# Usage: ci/runbook-lines.sh FILE...    (LIMIT=<characters> overrides the default of 100)
# Prints file:line: <characters> > <limit> per line over the limit, and file:line: $name[ ... per subscript; exits 1
# when there is one. jq and PromQL inside single quotes may use $name[ freely: the quote state runs across a block.
set -euo pipefail

limit=${LIMIT:-100}
case "$limit" in
'' | *[!0-9]*)
  echo "runbook-lines: LIMIT must be a number, got '$limit'" >&2
  exit 2
  ;;
esac
[ $# -gt 0 ] || {
  echo "usage: ci/runbook-lines.sh FILE..." >&2
  exit 2
}

LC_ALL=C awk -v limit="$limit" '
FNR == 1 { fence = ""; code = 0; sq = 0; dq = 0; hd = "" }
{
  if (match($0, /^[ \t]*(```+|~~~+)/)) {
    n = RLENGTH
    m = substr($0, 1, n)
    sub(/^[ \t]*/, "", m)
    rest = substr($0, n + 1)
    if (fence == "") {
      fence = m
      info = rest
      gsub(/[ \t]/, "", info)
      code = (info == "sh" || info == "bash" || info == "zsh" || info == "shell")
      sq = 0
      dq = 0
      hd = ""
      next
    }
    if (substr(m, 1, 1) == substr(fence, 1, 1) && length(m) >= length(fence) && rest ~ /^[ \t]*$/) {
      fence = ""
      code = 0
      next
    }
  }
  if (code) {
    if (hd != "") {
      d = $0
      sub(/^\t+/, "", d)
      if (d == hd) hd = ""
    } else {
      subscript($0)
      heredoc($0)
    }
    s = $0
    cont = gsub(/[\200-\277]/, "", s)
    len = length($0) - cont
    if (len > limit) {
      print FILENAME ":" FNR ": " len " > " limit
      bad = 1
    }
  }
}
# A heredoc opened on this line (not a <<< here-string) runs to its delimiter line; the delimiter may be quoted.
function heredoc(line) {
  if (sq || dq || !match(line, /(^|[^<])<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z_0-9]*/)) return
  hd = substr(line, RSTART, RLENGTH)
  sub(/^[^<]*<<-?[ \t]*["\047]?/, "", hd)
}
# Walks one line with the quote state of the block; a # that starts a word outside quotes ends the line.
function subscript(line,    i, c, prev, name, j) {
  prev = " "
  for (i = 1; i <= length(line); i++) {
    c = substr(line, i, 1)
    if (sq) {
      if (c == "\047") sq = 0
    } else if (c == "\\") {
      i++
    } else if (c == "\047" && !dq) {
      sq = 1
    } else if (c == "\"") {
      dq = !dq
    } else if (c == "#" && !dq && (prev == " " || prev == "\t")) {
      return
    } else if (c == "$" && substr(line, i + 1, 1) ~ /[A-Za-z_]/) {
      j = i + 1
      while (substr(line, j, 1) ~ /[A-Za-z_0-9]/) j++
      if (substr(line, j, 1) == "[") {
        print FILENAME ":" FNR ": " substr(line, i, j - i + 1) " outside single quotes: write ${" substr(line, i + 1, j - i - 1) "}["
        bad = 1
      }
      i = j - 1
      c = "a"
    }
    prev = c
  }
}
END { exit bad }' "$@"
