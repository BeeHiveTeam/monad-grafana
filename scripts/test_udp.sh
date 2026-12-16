#!/usr/bin/env bash
set -euo pipefail
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
export PATH="$d:$PATH"
cat > "$d/journalctl" <<'MOCK'
#!/usr/bin/env bash
case "$CASE" in
  mixed) printf '%s\n' '{"message":"authenticated UDP address unknown","peer":"example"}' '{"message": "authenticated UDP address unknown","target":"example"}' '{"message":"unrelated"}' ;;
  empty) exit 0 ;;
  failed) exit 1 ;;
esac
MOCK
chmod +x "$d/journalctl"
sample() { bash "$(dirname "$0")/udp-journal-exporter.sh" "$d"; }
CASE=mixed sample
grep -qx 'monad_udp_unknown_last_minute 2' "$d/monad_udp.prom"
! grep -q example "$d/monad_udp.prom"
if CASE=failed sample; then exit 1; fi
grep -qx 'monad_udp_unknown_last_minute 2' "$d/monad_udp.prom"
CASE=empty sample
grep -qx 'monad_udp_unknown_last_minute 0' "$d/monad_udp.prom"
