#!/usr/bin/env bash
# Online integration test: starts the matchmaking server, then pairs of
# headless game instances play real matches against each other over
#   1. the lobby with UDP hole punching,
#   2. the lobby with the server relay (--force-relay),
#   3. direct IP.
# Each instance must report "NETTEST PASS" (frames ran, checksums matched).
set -u
GODOT=${GODOT:-godot}
OUT=${1:-net-test-logs}
mkdir -p "$OUT"
fail=0

python3 server/matchmaker.py --host 127.0.0.1 --port 24680 --udp-port 24681 -v > "$OUT/server.log" 2>&1 &
server_pid=$!
trap 'kill $server_pid 2>/dev/null' EXIT
sleep 1

run_pair() {
  local name=$1 a_args=$2 b_args=$3
  echo "=== $name"
  timeout 150 $GODOT --headless --path . -- $a_args > "$OUT/$name-a.log" 2>&1 &
  local a=$!
  sleep 0.5
  timeout 150 $GODOT --headless --path . -- $b_args > "$OUT/$name-b.log" 2>&1 &
  local b=$!
  wait $a; local ca=$?
  wait $b; local cb=$?
  for side in a b; do
    echo "--- $name-$side"
    grep -E "net-test|SCRIPT ERROR|ERROR" "$OUT/$name-$side.log" | head -40
  done
  if [ $ca -ne 0 ] || [ $cb -ne 0 ] \
     || ! grep -q "NETTEST PASS" "$OUT/$name-a.log" || ! grep -q "NETTEST PASS" "$OUT/$name-b.log" \
     || grep -Eq "SCRIPT ERROR|Parse Error|Invalid call|Invalid access" "$OUT/$name-a.log" "$OUT/$name-b.log"; then
    echo "::error::net test '$name' failed (exit codes $ca / $cb)"
    fail=1
  fi
}

code_dir=$(mktemp -d)
run_pair punch \
  "--net-test=lobby-create,127.0.0.1:24680,$code_dir/punch,punch" \
  "--net-test=lobby-join,127.0.0.1:24680,$code_dir/punch,punch"
run_pair relay \
  "--force-relay --net-test=lobby-create,127.0.0.1:24680,$code_dir/relay,relay" \
  "--force-relay --net-test=lobby-join,127.0.0.1:24680,$code_dir/relay,relay"
run_pair direct \
  "--net-test=direct-host,24690" \
  "--net-test=direct-join,127.0.0.1:24690"

echo "--- server log (tail)"
tail -30 "$OUT/server.log"
exit $fail
