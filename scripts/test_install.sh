#!/usr/bin/env bash
# Run the install and upgrade orchestration against a temporary checkout. Host actions are stubs.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export PREFIX="$work/installed" NON_INTERACTIVE=1
unset NETWORK PUBLIC_RPC_URL
source "$repo/install.sh"
LOG_FILE="$work/install.log"

# Exercise backups with a local origin and independent index / worktree changes.
(
  export GIT_AUTHOR_NAME=fixture GIT_COMMITTER_NAME=fixture
  export GIT_AUTHOR_EMAIL=fixture@example.invalid GIT_COMMITTER_EMAIL=fixture@example.invalid
  git init -q -b main "$work/origin"
  echo initial >"$work/origin/config"
  git -C "$work/origin" add config
  git -C "$work/origin" commit -qm baseline
  PREFIX="$work/tracked"
  git clone -q "$work/origin" "$PREFIX"
  echo staged >"$PREFIX/config"
  git -C "$PREFIX" add config
  echo unstaged >"$PREFIX/config"
  clone_or_update
  [[ $(cat "$PREFIX/config") == initial ]]
  backup=$(git -C "$PREFIX" for-each-ref --format='%(objectname)' refs/monad-grafana-backups/)
  git -C "$PREFIX" stash apply --index "$backup" >/dev/null
  [[ $(git -C "$PREFIX" show :config) == staged && $(cat "$PREFIX/config") == unstaged ]]
)

# Streamed split-node installers have no assets alongside the script or under PREFIX.
(
  cp "$repo/install.sh" "$work/standalone.sh"
  source "$work/standalone.sh"
  PREFIX="$work/never-installed" ROLE=node LOG_FILE="$work/node.log"
  monad-mpt() { :; }
  systemctl() { :; }
  install() {
    [[ -s "$3" ]]
    cp "$3" "$work/deployed-$(basename "$3")"
  }
  mkdir() {
    [[ "$*" == "-p /var/lib/node_exporter/textfile" ]] || command mkdir "$@"
  }
  git() {
    [[ "$1" == clone ]] || exit 9
    local dest="${!#}"
    cp -R "$repo" "$dest"
    echo "$dest" >"$work/staged-path"
  }
  install_triedb_exporter
  for file in udp-journal-exporter.sh monad-udp-exporter.service monad-udp-exporter.timer triedb-textfile-exporter.sh monad-triedb-exporter.service monad-triedb-exporter.timer; do
    [[ -s "$work/deployed-$file" ]]
  done
  [[ ! -e $(cat "$work/staged-path") ]]
)

# A clean split installation must persist settings before the first Compose invocation.
for hook in check_os check_disk check_ram check_docker check_existing_stack check_ports \
            verify print_access check_chrony; do
  eval "$hook() { :; }"
done
prompt_node_host() { NODE_HOST=remote.example; }
wait_for_node_side() { MONAD_NETWORK_DETECTED=mainnet; }
clone_or_update() {
  mkdir -p "$PREFIX/prometheus"
  cp "$repo/prometheus/"{prometheus,alerts}.yml "$PREFIX/prometheus/"
}
start_stack() {
  grep -Fxq 'DEPLOY_ROLE=split-monitor' "$PREFIX/.env"
  grep -Fxq 'NODE_HOST=remote.example' "$PREFIX/.env"
  grep -Fxq 'NODE_EXPORTER_REPLICAS=0' "$PREFIX/.env"
  grep -Fxq 'PUBLIC_RPC_URL=https://rpc.monad.xyz' "$PREFIX/.env"
  grep -Fxq 'LOCAL_RPC_URL=http://remote.example:8080' "$PREFIX/.env"
}
do_install_monitor_side
prom="$PREFIX/prometheus/prometheus.yml"
grep -q 'remote.example:9143' "$prom"
grep -q 'remote.example:9144' "$prom"
! grep -q 'network: testnet' "$prom" || exit 1

# An older split install can lack DEPLOY_ROLE. Simulate the template reset and a new shell.
# Older split checkouts used a single collector. Upgrade must recover the remote host.
sed -i 's/remote.example:9143/remote.example:8889/; /remote.example:9144/d' "$prom"
mkdir "$PREFIX/.git"
sed -i '/^DEPLOY_ROLE=/d; /^NODE_HOST=/d; /^NODE_EXPORTER_REPLICAS=/d' "$PREFIX/.env"
MONAD_NETWORK_DETECTED=""
NODE_HOST=""
PUBLIC_RPC_URL="https://testnet-rpc.monad.xyz"
docker() { [[ "$1" == compose ]]; }
setup_ufw() { echo "unexpected monitoring-host firewall change" >&2; exit 9; }
install_triedb_exporter() { echo "unexpected monitoring-host TrieDB install" >&2; exit 9; }
do_upgrade
start_stack
! grep -q 'network: testnet' "$prom" || exit 1
! grep -q 'host.docker.internal:9100' "$prom" || exit 1
grep -q 'remote.example:9100' "$prom"

# Refreshing an existing RPC endpoint must preserve characters allowed in URL query strings.
endpoint='https://example.invalid/rpc?node=1&tag=2'
env_upsert PUBLIC_RPC_URL "$endpoint"
grep -Fxq "PUBLIC_RPC_URL=$endpoint" "$PREFIX/.env"

# An operator can omit a deliberately absent RPC process without masking a missing BFT target.
clone_or_update
MONITOR_RPC_METRICS=0 NETWORK=mainnet
VALIDATOR_SECP=$(printf '02%064x' 1)
configure_prometheus_remote
! grep -q 'job_name: monad-rpc$' "$prom" || exit 1
grep -q 'remote.example:9143' "$prom"
grep -Fq "secp_key: '$VALIDATOR_SECP'" "$prom"
! grep -Fq 'or absent(up{job="monad-rpc"})' "$PREFIX/prometheus/alerts.yml" || exit 1
grep -Fq 'or absent(up{job="monad-bft"})' "$PREFIX/prometheus/alerts.yml"

# A successful HTTP response with a missing job or zero targets must fail verification.
(
  source "$repo/install.sh"
  MONITOR_RPC_METRICS=1
  sleep() { :; }
  systemctl() { return 1; }
  curl() {
    case "${!#}" in
      */targets) printf '%s' "$payload" ;;
      */rules)
        if [[ -e "$work/first-evaluation" ]]; then
          mv "$work/first-evaluation" "$work/evaluated"
          echo '{"status":"success","data":{"groups":[{"rules":[{"name":"MonadNativeMetricsDown","health":"unknown"}]}]}}'
        else
          echo "${rules:-invalid}"
        fi ;;
      */alertmanagers) echo '{"data":{"activeAlertmanagers":[{}]}}' ;;
    esac
  }
  payload='{"status":"success","data":{"activeTargets":[]}}'
  if verify; then exit 1; fi
  payload=$(python3 -c 'import json; print(json.dumps({"status":"success","data":{"activeTargets":[{"labels":{"job":j},"health":"up"} for j in ("prometheus","monad-bft","node-exporter","monad-rpc-exporter")]}}))')
  if verify; then exit 1; fi
  MONITOR_RPC_METRICS=0
  for rules in invalid '{"status":"success","data":{"groups":[{"rules":[{"name":"Unrelated","health":"ok"}]}]}}' '{"status":"success","data":{"groups":[]}}' '{"status":"success","data":{"groups":[{"rules":[{"name":"MonadNativeMetricsDown","health":"err"}]}]}}'; do
    if verify; then exit 1; fi
  done
  rules='{"status":"success","data":{"groups":[{"rules":[{"name":"MonadNativeMetricsDown","health":"ok"}]}]}}'
  touch "$work/first-evaluation"
  verify
  test -e "$work/evaluated"
)
