import unittest
from datetime import datetime, timezone
from daily_history import DailyHistory
class TestHistory(unittest.TestCase):
    def test_retention(self):
        h=DailyHistory(':memory:')
        def dt(d,h,m): return datetime(2026,11,d,h,m,tzinfo=timezone.utc)
        h.tick({'cpu':1},dt(28,22,0)); h.tick({'cpu':2},dt(28,22,29))
        self.assertEqual(len(h.read(dt(28,22,29))),1)
        h.tick({'cpu':3},dt(28,22,30)); self.assertEqual(len(h.read(dt(28,22,30))),2)
        self.assertEqual(h.read(dt(28,23,0)),[])
        h.close()
if __name__=='__main__': unittest.main()
