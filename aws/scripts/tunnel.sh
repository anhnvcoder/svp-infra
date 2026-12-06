#!/usr/bin/env bash
# Keeps the SSM tunnel to the private endpoint of the Kubernetes API open for a whole session, in a terminal of its own.
# A session can close while its local port keeps listening, so every $SVP_TUNNEL_POLL seconds (30) the script asks the
# API itself; with no HTTP answer it stops its own session and opens a new one. Ctrl-C stops it and its session.
# Design notes: docs/reference/operations.md.

# Usage: aws/scripts/tunnel.sh [--print] stg|prd
set -euo pipefail

# shellcheck source=aws/scripts/lib.sh
. "$(dirname "$0")/lib.sh"
printing && shift
[ $# -eq 1 ] || fail "usage: $(basename "$0") [--print] $(env_names session)"
env_arg "$1"
[ -n "$tunnel_port" ] || fail "$env_name has no tunnel port in env_table of lib.sh: its API endpoint is not private"
interval=${SVP_TUNNEL_POLL:-30}
# How long a stopped session may take to exit before its process group is killed.
stop_limit=${SVP_TUNNEL_STOP_LIMIT:-10}

step "tunnel.sh $env_name: the account of profile $profile"
check_account

step "tunnel.sh $env_name: output api_tunnel_command of aws/envs/$env_name"
tunnel_cmd=$(tf_ "$env_root" output -raw api_tunnel_command) ||
  fail "terraform output api_tunnel_command of aws/envs/$env_name (is root env applied, and tf.sh $env_name env init done?)"
if printing; then
  tunnel_cmd="AWS_PROFILE=$profile aws ssm start-session --region $region <the rest of api_tunnel_command>"
else
  # The probe and the session must use the same port: env_table's, never another environment's.
  case $tunnel_cmd in
    "AWS_PROFILE=$profile aws ssm start-session "*"\"localPortNumber\":[\"$tunnel_port\"]"*) ;;
    *) fail "api_tunnel_command of aws/envs/$env_name is not a session of profile $profile on local port $tunnel_port" ;;
  esac
fi

utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# The session runs in a process group of its own (set -m), so stop_session reaches the Session Manager plugin the AWS
# CLI starts, and nothing else: Ctrl-C at the terminal goes to this script, whose trap stops the group.
pid=
start_session() {
  if nc -z -w 3 127.0.0.1 "$tunnel_port" >/dev/null 2>&1; then
    fail "127.0.0.1:$tunnel_port is held by another process (lsof -nP -iTCP:$tunnel_port -sTCP:LISTEN names it): stop it yourself, then run this again"
  fi
  set -m
  bash -c "$tunnel_cmd" </dev/null &
  pid=$!
  set +m
  printf '%s  session started (pid %s), tunnel to the API of %s on 127.0.0.1:%s\n' "$(utc)" "$pid" "$cluster" "$tunnel_port"
}

stop_session() {
  [ -n "$pid" ] || return 0
  local waited=0
  kill -TERM -- "-$pid" 2>/dev/null || true
  while kill -0 -- "-$pid" 2>/dev/null && [ "$waited" -lt "$stop_limit" ]; do
    sleep 1
    waited=$((waited + 1))
  done
  kill -KILL -- "-$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=
}

if printing; then
  show bash -c "$tunnel_cmd"
  printf '  (every %s s, until Ctrl-C: the check below; no HTTP answer stops the session and starts a new one)\n' \
    "$interval" >&3
  tunnel_alive
  exit 0
fi

trap 'stop_session; printf "%s  stopped\n" "$(utc)"; exit 130' INT TERM HUP
start_session
while :; do
  sleep "$interval"
  if ! kill -0 "$pid" 2>/dev/null; then
    printf '%s  session %s ended by itself; opening a new one\n' "$(utc)" "$pid"
  elif tunnel_alive; then
    continue
  else
    printf '%s  no HTTP answer from the API through 127.0.0.1:%s; stopping session %s, opening a new one\n' \
      "$(utc)" "$tunnel_port" "$pid"
  fi
  stop_session
  start_session
done
