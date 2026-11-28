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
  for file in triedb-textfile-exporter.sh monad-triedb-exporter.service monad-triedb-exporter.timer; do
    [[ -s "$work/deployed-$file" ]]
  done
  [[ ! -e $(cat "$work/staged-path") ]]
)

# A clean split installation must persist settings before the first Compose invocation.
for hook in check_os check_disk check_ram check_docker check_existing_stack check_ports \
            verify print_access check_chrony check_hostmetrics; do
  eval "$hook() { :; }"
done
prompt_node_host() { NODE_HOST=remote.example; }
wait_for_node_side() { MONAD_NETWORK_DETECTED=mainnet; }
clone_or_update() {
  mkdir -p "$PREFIX/prometheus"
  cp "$repo/prometheus/prometheus.yml" "$PREFIX/prometheus/"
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
grep -q 'remote.example:8889' "$prom"
! grep -q 'network: testnet' "$prom" || exit 1

# An older split install can lack DEPLOY_ROLE. Simulate the template reset and a new shell.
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
