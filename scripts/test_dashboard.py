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
