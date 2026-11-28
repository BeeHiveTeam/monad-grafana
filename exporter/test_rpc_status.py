import io
import unittest
from unittest.mock import Mock, patch

import exporter


class RpcStatusTests(unittest.TestCase):
    def poll(self, heights, chains):
        with patch.object(exporter, 'fetch_block_number', side_effect=heights), \
                patch.object(exporter, 'fetch_chain_id', side_effect=chains), \
                patch.object(exporter, 'fetch_block_ts', return_value=123):
            exporter.update_blocks_once()

    def test_one_or_both_endpoints_missing_invalidates_prior_match(self):
        for heights in [(OSError(), 20), (10, OSError()), (OSError(), OSError())]:
            with self.subTest(heights=heights), patch.dict(exporter.state):
                self.poll([9, 11], [143, 143])
                self.assertEqual(exporter.state['chain_match'], 1)
                self.poll(heights, [])
                self.assertEqual(exporter.state['chain_match'], -1)
                self.poll([14, 16], [143, 143])
                self.assertEqual(exporter.state['chain_match'], 1)
                self.assertEqual(exporter.state['public'] - exporter.state['local'], 2)

    def test_unread_identity_and_mismatched_network(self):
        with patch.dict(exporter.state):
            self.poll([3, 4], [143, OSError()])
            self.assertEqual(exporter.state['chain_match'], -1)
            self.poll([3, 4], [143, 10143])
            self.assertEqual(exporter.state['chain_match'], 0)

    def test_rendered_gap_includes_genesis_and_drops_after_failed_rpc(self):
        handler = Mock(path="/metrics", wfile=io.BytesIO())
        with patch.dict(exporter.state), patch.object(exporter, "_consensus_health_lines", return_value=""):
            self.poll([0, 5], [143, 143])
            exporter.H.do_GET(handler)
            self.assertIn(b"\nmonad_sync_gap_blocks 5\n", handler.wfile.getvalue())
            handler.wfile = io.BytesIO()
            self.poll([1, OSError()], [])
            exporter.H.do_GET(handler)
            self.assertNotIn(b"\nmonad_sync_gap_blocks ", handler.wfile.getvalue())
            self.assertIn(b"\nmonad_rpc_public_up 0\n", handler.wfile.getvalue())
