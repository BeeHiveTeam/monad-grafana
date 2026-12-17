"""Check the provisioned dashboard without accessing Grafana."""
import json
from pathlib import Path

dashboard = Path(__file__).resolve().parents[1] / 'grafana/dashboards/monad-overview.json'
panels = json.loads(dashboard.read_text())['panels']
by_id = {panel['id']: panel for panel in panels}
assert len(by_id) == len(panels)
cells = set()
for panel in panels:
    rect = panel['gridPos']
    assert 0 <= rect['x'] < rect['x'] + rect['w'] <= 24
    for x in range(rect['x'], rect['x'] + rect['w']):
        for y in range(rect['y'], rect['y'] + rect['h']):
            assert (x, y) not in cells, panel['title']
            cells.add((x, y))
    for target in panel.get('targets', []):
        expr = target['expr']
        assert 'secondary_client_num_current_groups' not in expr
        if panel['id'] in {14, 15, 16, 17, 21, 22, 23, 72, 81}:
            assert target['instant'] and not target['range']
        if panel['id'] in {24, 25, 57, 58, 61, 62, 63, 64, 67, 68}:
            assert expr.startswith('max without (service_version)')
assert 'secondary_publisher_current_group_size' in by_id[17]['targets'][0]['expr']
assert by_id[90]['targets'][0]['expr'] == by_id[92]['targets'][0]['expr']

# Keep rates per instance across version changes and avoid reporting idle periods as zero loss.
assert by_id[93]['type'] == 'row'
for panel_id in range(94, 100):
    panel = by_id[panel_id]
    assert panel['type'] == 'timeseries'
    assert panel['targets']
    for target in panel['targets']:
        assert target['datasource']['uid'] == '${datasource}'
        assert 'sum without (service_version) (rate(monad_' in target['expr']
        if panel_id in (94, 97):
            assert panel['fieldConfig']['defaults']['unit'] == 'percentunit'
            assert ' > 0)' in target['expr']
assert 'messages_dropped_from_buffer' in by_id[97]['targets'][0]['expr']
assert 'messages_sent_from_buffer' in by_id[97]['targets'][0]['expr']
