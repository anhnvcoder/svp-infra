#!/usr/bin/env bash
# Self-test of tunnel.sh against fake aws, terraform, curl and nc in a temporary tree: a dead tunnel (no HTTP answer, or
# a session that ended) is replaced, a live one is left alone, Ctrl-C stops the script and its session, and nothing but
# the processes of its own sessions is ever stopped. A port held by another process, or a command of another port,
# stops it before any session. Needs python3 (its pty module gives the script the terminal Ctrl-C comes from).

# Usage: aws/scripts/tests/tunnel-test.sh
#
# The checks run sh -c '...' with their values as arguments ($1, $2, ...): expanded by that shell, not this one.
# shellcheck disable=SC2016
set -euo pipefail

src=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=aws/scripts/tests/testlib.sh
. "$src/tests/testlib.sh"
command -v python3 >/dev/null || {
  echo "FAIL  python3 not found" >&2
  exit 1
}
state=$work/state
mkdir -p "$state"
export FAKE_STATE=$state SVP_AWS_STG_ACCOUNT_ID=111111111111 SVP_AWS_PRD_ACCOUNT_ID=222222222222
# A poll of a fifth of a second: the test runs in seconds, the script's loop is the same.
export SVP_TUNNEL_POLL=0.2 SVP_TUNNEL_STOP_LIMIT=2

# aws: the account of the profile, and a session that runs until stopped with a child of its own (the Session Manager
# plugin). Each session writes its pid and its child's, and logs "overlap" when a process of an earlier one still runs;
# with $FAKE_STATE/end-once it ends by itself at once, once.
cat >"$bin/aws" <<'FAKE'
#!/usr/bin/env bash
echo "aws $*" >>"$FAKE_LOG"
case "$1 $2" in
  "sts get-caller-identity")
    a=$(awk -v p="$AWS_PROFILE" '$1 == p { print $2 }' <<<"$FAKE_ACCOUNTS")
    printf '{"Account": "%s", "Arn": "arn:aws:sts::%s:assumed-role/Fake/t"}\n' "$a" "$a"
    ;;
  "ssm start-session")
    if [ -e "$FAKE_STATE/end-once" ]; then
      rm -f "$FAKE_STATE/end-once"
      exit 255
    fi
    for p in $(cat "$FAKE_STATE/sessions" "$FAKE_STATE/plugins" 2>/dev/null); do
      s=$(ps -o stat= -p "$p" 2>/dev/null) || continue
      case $s in Z*) ;; *) echo "overlap $p" >>"$FAKE_LOG" ;; esac
    done
    echo $$ >>"$FAKE_STATE/sessions"
    sleep 300 &
    echo $! >>"$FAKE_STATE/plugins"
    wait
    ;;
  *) exit 96 ;;
esac
FAKE
# terraform: output api_tunnel_command of the env, its local port $FAKE_PORT (6444 for stg, 6443 for prd). It also
# starts a process of the script's tree that is not a session: tunnel.sh must leave it running.
cat >"$bin/terraform" <<'FAKE'
#!/usr/bin/env bash
echo "terraform $*" >>"$FAKE_LOG"
# The test's terminal sends Ctrl-C and the hangup at exit to the script's whole group, this process included, and bash
# 5.2 does not keep SIGINT ignored in a background subshell: it ignores both, so only tunnel.sh can stop it. It also
# closes fd 3, lib.sh's copy of the terminal: on Linux the test's terminal stays open while any process holds it.
(trap '' INT HUP && exec sleep 299) </dev/null >/dev/null 2>&1 3>&- &
echo $! >"$FAKE_STATE/bystander"
case $AWS_PROFILE in anhnv-stg) p=${FAKE_PORT:-6444} ;; *) p=${FAKE_PORT:-6443} ;; esac
params="{\"host\":[\"ABC.gr7.ap-southeast-1.eks.amazonaws.com\"],\"portNumber\":[\"443\"],\"localPortNumber\":[\"$p\"]}"
printf '%s' "AWS_PROFILE=$AWS_PROFILE aws ssm start-session --region ap-southeast-1 --target i-0fake" \
  " --document-name AWS-StartPortForwardingSessionToRemoteHost --parameters '$params'"
FAKE
chmod +x "$bin/aws" "$bin/terraform"
# curl: the HTTP code of the next line of $FAKE_STATE/curl (000 is no answer, curl exits 28), 401 once it is empty.
fake_cmd curl '
code=$(head -n 1 "$FAKE_STATE/curl" 2>/dev/null || true)
sed -i.bak 1d "$FAKE_STATE/curl" 2>/dev/null || true
printf "%s" "${code:-401}"
[ "${code:-401}" != 000 ] || exit 28'
# nc: whether something already listens on the port before a session; FAKE_HELD=1, another process holds it.
fake_cmd nc '[ -n "${FAKE_HELD:-}" ]'

# alive PID: the process runs (a zombie is not running).
alive() {
  local s
  s=$(ps -o stat= -p "$1" 2>/dev/null) || return 1
  [ -n "$s" ] && case $s in Z*) false ;; *) true ;; esac
}
# none_alive FILE: no pid of FILE runs, within 3 s.
none_alive() {
  local p left
  for _ in $(seq 30); do
    left=
    while read -r p; do alive "$p" && left=1; done <"$1"
    [ -n "$left" ] || return 0
    sleep 0.1
  done
  return 1
}
count() { grep -c -- "$1" "$log" || true; }

# run ENV OUT CONDITION: tunnel.sh ENV on a terminal (python3's pty); once CONDITION (sh code) holds, or after 15 s,
# Ctrl-C. The output, without carriage returns, in OUT.
run() {
  local env=$1 out=$2 cond=$3
  rm -f "$state"/sessions "$state"/plugins "$state"/bystander
  : >"$log"
  {
    for _ in $(seq 150); do sh -c "$cond" && break; sleep 0.1; done
    printf '\003'
  } | python3 -c 'import pty, sys; sys.exit(pty.spawn(sys.argv[1:]) >> 8)' bash "$src/tunnel.sh" "$env" |
    tr -d '\r' >"$out"
  return "${PIPESTATUS[1]}"
}
stop_bystander() { [ ! -f "$state/bystander" ] || kill "$(cat "$state/bystander")" 2>/dev/null || true; }
out=$work/out
probe="curl -sk --max-time 5 -o /dev/null -w %{http_code} https://127.0.0.1:6444/livez"

# A live tunnel: three answers (401 and 403 are answers), one session, then Ctrl-C.
printf '%s\n' 401 403 401 >"$state/curl"
run stg "$out" '[ "$(grep -c "^curl " "$FAKE_LOG")" -ge 3 ]' || true
expect "live: one session, never opened again" test "$(count '^aws ssm start-session')" = 1
expect "live: the probe is the one of the definition, on 6444 of stg, with -k and --max-time" \
  sh -c '[ "$(grep "^curl " "$1" | sort -u)" = "$2" ]' _ "$log" "$probe"
expect "live: Ctrl-C stops the session and its child" sh -c 'cat "$1/sessions" "$1/plugins" >"$1/all" && [ -s "$1/all" ]' _ "$state"
expect "live: none of the session's processes runs after Ctrl-C" none_alive "$state/all"
expect "live: a process of the script's tree that is not a session still runs" alive "$(cat "$state/bystander")"
expect "live: the script says it stopped" grep -q 'stopped$' "$out"
stop_bystander

# A dead tunnel: the port listens but the request hangs (000) once; the session is stopped and a new one opened.
printf '%s\n' 401 000 >"$state/curl"
run stg "$out" '[ "$(grep -c "^aws ssm start-session" "$FAKE_LOG")" -ge 2 ] && [ "$(grep -c "^curl " "$FAKE_LOG")" -ge 3 ]' || true
expect "dead: a second session after the failed check, no third" test "$(count '^aws ssm start-session')" = 2
expect "dead: one line with UTC time names the failed check and the session stopped" \
  sh -c 'grep -qE "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z  no HTTP answer from the API through 127.0.0.1:6444; stopping session [0-9]+, opening a new one$" "$1"' _ "$out"
expect "dead: no process of the first session ran when the second started" sh -c '! grep -q "^overlap " "$1"' _ "$log"
expect "dead: after Ctrl-C no process of either session runs" sh -c 'cat "$1/sessions" "$1/plugins" >"$1/all"' _ "$state"
expect "dead: none alive" none_alive "$state/all"
expect "dead: the bystander still runs" alive "$(cat "$state/bystander")"
stop_bystander

# A session that ends by itself is opened again without a check.
: >"$state/curl"
: >"$state/end-once"
run stg "$out" '[ "$(grep -c "^aws ssm start-session" "$FAKE_LOG")" -ge 2 ]' || true
expect "ended: a line says the session ended by itself, and a new one opens" \
  sh -c 'grep -qE "Z  session [0-9]+ ended by itself; opening a new one$" "$1" && [ "$(grep -c "^aws ssm start-session" "$2")" = 2 ]' \
  _ "$out" "$log"
stop_bystander

# prd: its own port, 6443.
run prd "$out" '[ "$(grep -c "^curl " "$FAKE_LOG")" -ge 1 ]' || true
expect "prd: the probe goes to 6443, never 6444" \
  sh -c 'grep -q "^curl .*https://127.0.0.1:6443/livez$" "$1" && ! grep -q 6444 "$1"' _ "$log"
expect "prd: the session runs with profile anhnv-prd" grep -q '^aws ssm start-session .*"localPortNumber":\["6443"\]' "$log"
stop_bystander

# A port held by another process: say so and stop, no session, nothing stopped.
: >"$log"
expect "held: tunnel.sh stg exits 1 and names the port and lsof" \
  sh -c '! FAKE_HELD=1 bash "$1/tunnel.sh" stg </dev/null >"$2" 2>&1 && grep -q "127.0.0.1:6444 is held by another process (lsof -nP -iTCP:6444 -sTCP:LISTEN" "$2"' \
  _ "$src" "$out"
expect "held: no session started" test "$(count '^aws ssm start-session')" = 0
expect "held: the bystander still runs" alive "$(cat "$state/bystander")"
stop_bystander

# A command of another port (stg's output read for prd): no session.
: >"$log"
expect "port: tunnel.sh prd refuses a command on 6444" \
  sh -c '! FAKE_PORT=6444 bash "$1/tunnel.sh" prd </dev/null >"$2" 2>&1 && grep -q "not a session of profile anhnv-prd on local port 6443" "$2"' \
  _ "$src" "$out"
expect "port: no session, no check" sh -c '! grep -qE "^(aws ssm|curl|nc) " "$1"' _ "$log"
stop_bystander

# --print: the commands, none run.
: >"$log"
expect "--print stg exits 0" sh -c 'bash "$1/tunnel.sh" --print stg >"$2" 2>&1' _ "$src" "$out"
expect "--print stg runs nothing" test ! -s "$log"
expect "--print stg shows the output it reads and the check" \
  sh -c 'grep -q "^+ AWS_PROFILE=anhnv-stg terraform -chdir=.*/aws/envs/stg output -raw api_tunnel_command$" "$1" &&
    grep -qF "+ curl -sk --max-time 5 -o /dev/null -w '"'"'%{http_code}'"'"' https://127.0.0.1:6444/livez" "$1"' _ "$out"
expect "mgmt has no tunnel" sh -c '! bash "$1/tunnel.sh" mgmt </dev/null >"$2" 2>&1 && grep -q "usage: tunnel.sh" "$2"' _ "$src" "$out"

finish
