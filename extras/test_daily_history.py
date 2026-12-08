import unittest
from datetime import datetime, timezone
from unittest import mock
from daily_history import DailyHistory


def dt(d, h, m):
    return datetime(2026, 11, d, h, m, tzinfo=timezone.utc)


class TestHistory(unittest.TestCase):
    def test_retention(self):
        h=DailyHistory(':memory:')
        h.tick({'cpu':1},dt(28,22,0)); h.tick({'cpu':2},dt(28,22,29))
        self.assertEqual(len(h.read(dt(28,22,29))),1)
        h.tick({'cpu':3},dt(28,22,30)); self.assertEqual(len(h.read(dt(28,22,30))),2)
        self.assertEqual(h.read(dt(28,23,0)),[])
        h.close()

    def test_restart_keeps_today_and_first_sample_of_slot(self):
        h = DailyHistory(':memory:')
        h.tick({'cpu': 1}, dt(28, 10, 0))
        h.day = h.slot = h.cache = None  # como tras reiniciar el proceso
        h.tick({'cpu': 9}, dt(28, 10, 5))
        self.assertEqual([m for _, m in h.read(dt(28, 10, 5))], [{'cpu': 1}])

    def test_no_write_until_a_new_slot(self):
        h = DailyHistory(':memory:')
        h.tick({'cpu': 1}, dt(28, 10, 0))
        h.read(dt(28, 10, 0))
        real = h.db
        h.db = mock.MagicMock(wraps=real)
        for minute in range(1, 30):
            h.tick({'cpu': minute}, dt(28, 10, minute))
            h.read(dt(28, 10, minute))
        h.db.execute.assert_not_called()
        h.tick({'cpu': 2}, dt(28, 10, 30))
        self.assertTrue(h.db.execute.called)
        h.db = real
        self.assertEqual(len(h.read(dt(28, 10, 30))), 2)


if __name__=='__main__': unittest.main()
