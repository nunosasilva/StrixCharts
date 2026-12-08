#!/bin/bash
# Live mode against a stand-in Binance (Windows, Git Bash, Edge, or Linux, bash, Chromium/Chrome):
#   tests/standin/suite.sh <BTCUSDT-aggTrades-2026-11-22.zip> [test ...]
# The zip is Binance's archive of 2026-11-22 (data.binance.vision); its trades are replayed 12 hours earlier.
# Tests (all by default):
#   units     an archived day stored with 2 price decimals next to live trades with 1 (the m09 bug: prices / 10)
#   midnight  a minute without connection, midnight, a new archive arriving while live
#   replay    replay of today: fill, play until it catches up with the present, Go live
#   limits    request weight at the real limit: filling 90%, the rest 95%, other programs, "too many requests", failures
#   fetch     replay of today while fetching: Cancel (from live), Binance failing halfway (from history)
#   safety    a chart call made to fail while live: the page says what failed and starts live over by itself
# Needs Python with the app's requirements plus numpy (PY=... to choose it).
HERE="$(cd "$(dirname "$0")" && pwd)"; ZIP="$1"; shift; cd "$HERE"
TESTS="${*:-units midnight replay limits fetch safety}"
if command -v cygpath >/dev/null 2>&1; then TEMP_DIR="$(cygpath -m "${TEMP:-/tmp}")"; else TEMP_DIR="${TMPDIR:-/tmp}"; fi
export APP_DIR="${APP_DIR:-$TEMP_DIR/orderflow-standin-app}"
export STANDIN_SHIFT=1  # the browser's date follows the stand-in's day (see cdp.mjs)
# Whatever a previous run left behind: the two ports and the throwaway browsers (their profile folder is
# "*orderflow-standin*", so the name is enough to find them on any system).
stop() {
  if command -v powershell >/dev/null 2>&1; then
    powershell -NoProfile -Command "\$ids = netstat -ano | Select-String ':(8780|8790) .*LISTEN' | ForEach-Object { (\$_ -split '\s+')[-1] }; foreach (\$p in \$ids) { Stop-Process -Id \$p -Force -ErrorAction SilentlyContinue }; Get-CimInstance Win32_Process -Filter \"Name='msedge.exe'\" | Where-Object { \$_.CommandLine -like '*orderflow-standin*' } | ForEach-Object { Stop-Process -Id \$_.ProcessId -Force -ErrorAction SilentlyContinue }" >/dev/null 2>&1
  else
    have_killer=0
    for port in 8780 8790; do
      if command -v fuser >/dev/null 2>&1; then
        have_killer=1; fuser -k "$port/tcp" >/dev/null 2>&1
      elif command -v lsof >/dev/null 2>&1; then
        have_killer=1
        pids="$(lsof -t -iTCP:"$port" -sTCP:LISTEN 2>/dev/null)"
        [ -n "$pids" ] && kill $pids 2>/dev/null
      fi
    done
    # pkill finds the headless browsers (their profile is "*orderflow-standin*"), not the stand-in or the app
    pkill -f 'orderflow-standin' >/dev/null 2>&1
    if [ "$have_killer" = 0 ]; then
      echo "  (no fuser and no lsof here: if test 8780 or 8790 is still taken, stop what holds it by hand)" >&2
    fi
  fi
  sleep 2
}
# up <limit> <stand-in args...>
up() { stop; local limit=$1; shift; (MOCK_LIMIT=$limit ./run.sh "$@" > /dev/null 2>&1 &); sleep 3; for i in $(seq 90); do sleep 1; curl -s localhost:8780/api/health >/dev/null && return; done; }
for t in $TESTS; do
  case $t in
    units)    echo "=== units";    up 120000 zip "$ZIP" -12 2026-11-22T00:20:00; node units.mjs ;;
    midnight) echo "=== outage, midnight, new archive"; up 120000 zip "$ZIP" -12 2026-11-21T23:53:00; node midnight.mjs ;;
    replay)   echo "=== replay of today"; up 120000 zip "$ZIP" -12 2026-11-22T01:00:00; node replay_today.mjs http://localhost:8780 00:50 50 http://127.0.0.1:8790 ;;
    limits)   echo "=== request limit"; up 2400 zip "$ZIP" -12 2026-11-22T11:00:00; node limits.mjs ;;
    fetch)    echo "=== fetching for a replay: Cancel, failure"; up 2400 zip "$ZIP" -12 2026-11-22T06:00:00; node fetch_cases.mjs ;;
    safety)   echo "=== something fails while live"; up 120000 zip "$ZIP" -12 2026-11-22T01:00:00; node inject.mjs ;;
  esac
done
stop
