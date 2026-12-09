import json
import os
import tempfile
import unittest

from seguridad import SecurityState


class SecurityTest(unittest.TestCase):
    def test_reads_caps_and_alerts_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            trivy, drive = os.path.join(tmp, 't.json'), os.path.join(tmp, 'd.json')
            state = SecurityState(trivy, drive)
            self.assertEqual(state.snapshot(), {'trivy': None, 'drive': None})
            json.dump({'scanned': 1, 'images': [{'image': 'a', 'critical': 1, 'high': 2, 'top': []}]}, open(trivy, 'w'))
            json.dump({'updated': 1, 'quarantined': 0, 'last': []}, open(drive, 'w'))
            snap = state.snapshot()
            self.assertEqual(snap['trivy']['critical'], 1)
            self.assertEqual(state.alerts(snap), [])  # primera lectura: sin aviso
            json.dump({'scanned': 2, 'images': [{'image': 'a', 'critical': 2, 'high': 0, 'top': []}]}, open(trivy, 'w'))
            json.dump({'updated': 2, 'quarantined': 1, 'last': [{'name': 'x.pdf', 'reason': 'JavaScript', 'time': 2}]}, open(drive, 'w'))
            os.utime(trivy, ns=(10**18, 10**18)); os.utime(drive, ns=(10**18, 10**18))
            alerts = state.alerts(state.snapshot())
            self.assertEqual([title for title, _ in alerts], ['Trivy: vulnerabilidades críticas', 'Drive-PDF: archivo en cuarentena'])
            self.assertEqual(state.alerts(state.snapshot()), [])
            open(trivy, 'w').write('x' * (300 * 1024))
            self.assertIsNone(state.snapshot()['trivy'])


if __name__ == '__main__':
    unittest.main()
