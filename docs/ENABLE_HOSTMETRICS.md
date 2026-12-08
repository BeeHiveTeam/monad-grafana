# Host metrics

The dashboard reads host metrics from Prometheus job `node-exporter`. The all-in-one
installation runs it in Compose. The split installation runs it on the node and
restricts access to the monitoring host. During migration, keep the existing node_exporter
job and its target labels to retain continuity in Prometheus.

| Resource | Sample PromQL |
| --- | --- |
| CPU utilization | `100 * (1 - avg by(instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])))` |
| Available RAM | `node_memory_MemAvailable_bytes` |
| Free swap | `node_memory_SwapFree_bytes` |
| Available root filesystem space | `node_filesystem_avail_bytes{mountpoint="/"}` |
| Physical disk reads | `rate(node_disk_read_bytes_total[5m])` |
| Physical disk writes | `rate(node_disk_written_bytes_total[5m])` |
| Raw Monad database | `monad_triedb_used_ratio` from the TrieDB textfile exporter |

1. Check that `up{job="node-exporter"}` equals 1 in Prometheus.
2. Run the queries above and confirm that their latest samples are fresh.
3. Open the System Resources and Disk sections in Grafana.

The compatibility command `sudo ./install.sh --enable-hostmetrics` checks that Prometheus
receives host load. It requires the monitoring stack to be running.
