#!/usr/bin/env bash
# Supply deterministic host and Prometheus responses, and exercise the public JSON command.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export PATH="$work:$PATH"
cat >"$work/docker" <<'STUB'
#!/bin/sh
[ "$MOCK_DOCKER" = empty ] || printf '%s Up\n' prometheus grafana monad-rpc-exporter
STUB
cat >"$work/curl" <<'STUB'
#!/bin/sh
for url do :; done
case "$url" in
  */targets) echo '{"data":{"activeTargets":[{"labels":{"job":"fixture"},"health":"up"}]}}';;
  */rules) if [ "$MOCK_DOCKER" = empty ]; then echo '{"status":"success","data":{"groups":[]}}'; else echo '{"status":"success","data":{"groups":[{"rules":[{"name":"MonadNativeMetricsDown","health":"ok"}]}]}}'; fi ;;
  */alertmanagers) echo '{"data":{"activeAlertmanagers":[{}]}}';;
  *sync_gap_blocks) printf '{"data":{"result":%s}}\n' "$MOCK_GAP";;
  *query*) echo '{"data":{"result":[{"value":[0,"2"]}]}}';;
esac
STUB
cat >"$work/systemctl" <<'STUB'
#!/bin/sh
[ "$3" = systemd-timesyncd ]
STUB
chmod 700 "$work/docker" "$work/curl" "$work/systemctl"
export MOCK_DOCKER=running MOCK_GAP='[{"value":[0,"-1"]}]'
bash "$here/healthcheck.sh" --json >"$work/result"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["overall"] == d["checks"]["sync.gap"]["status"] == "ok"' "$work/result"
export MOCK_DOCKER=empty MOCK_GAP='[]'
if bash "$here/healthcheck.sh" --json >"$work/result"; then exit 1; fi
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["overall"] == d["checks"]["alert.rules"]["status"] == d["checks"]["container.grafana"]["status"] == d["checks"]["sync.gap"]["status"] == "fail"' "$work/result"

if bash "$here/healthcheck.sh" --quiet >"$work/quiet-out" 2>"$work/quiet-err"; then exit 1; fi
[[ ! -s "$work/quiet-out" ]]
grep -q 'container.grafana' "$work/quiet-err"

# Missing TrieDB must yield probe_ok=0. A publication failure must reach the timer.
mkdir "$work/metrics"
OUT_DIR="$work/metrics" TRIEDB_DEV="$work/missing-device" bash "$here/triedb-textfile-exporter.sh"
grep -Fxq 'monad_triedb_probe_ok 0' "$work/metrics/monad_triedb.prom"
mkdir -p "$work/conflict/monad_triedb.prom"
if OUT_DIR="$work/conflict" TRIEDB_DEV="$work/missing-device" bash "$here/triedb-textfile-exporter.sh" 2>/dev/null; then exit 1; fi
