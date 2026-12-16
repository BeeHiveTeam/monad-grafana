#!/usr/bin/env bash
# Export only aggregate counts. No peer identifiers or log messages leave the host.
set -euo pipefail
out=${1:-/var/lib/node_exporter/textfile}
end=$(( $(date +%s) / 60 * 60 ))
tmp=$(mktemp "$out/.monad-udp.XXXXXXXX")
trap 'rm -f "$tmp"' EXIT
# journalctl includes the upper bound. Read the last complete UTC minute.
count=$(journalctl --quiet --no-pager -u monad-bft.service -o cat \
  --since="@$((end-60))" --until="@$((end-1)).999999" |
  awk '/"message"[[:space:]]*:[[:space:]]*"authenticated UDP address unknown"/ {n++} END {print n+0}')
cat >"$tmp" <<EOF
# HELP monad_udp_unknown_last_minute BFT authenticated UDP address unknown warnings in the last complete minute.
# TYPE monad_udp_unknown_last_minute gauge
monad_udp_unknown_last_minute $count
# HELP monad_udp_window_end_seconds End of the last completed journal sample.
# TYPE monad_udp_window_end_seconds gauge
monad_udp_window_end_seconds $end
EOF
chmod 0644 "$tmp"
mv -f "$tmp" "$out/monad_udp.prom"
