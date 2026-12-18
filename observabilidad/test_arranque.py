import unittest
from unittest import mock

import monitor


def ct(state):
    return [{'Names': ['/proxy'], 'State': state, 'Status': state, 'Image': 'x'}]


class ArranqueTest(unittest.TestCase):
    def run_checks(self, pasos):
        avisos, seen, down, state = [], {}, {}, {'docker_err': False}
        with mock.patch.object(monitor, 'notify', lambda title, *a, **k: avisos.append(title)):
            for uptime, estado in pasos:
                with mock.patch.object(monitor, 'uptime_secs', lambda u=uptime: u), \
                     mock.patch.object(monitor, 'docker_list', lambda e=estado: ct(e)):
                    seen = monitor.check_containers(seen, down, state)
        return avisos

    def test_reinicio_al_arrancar_no_avisa(self):
        self.assertEqual(self.run_checks([(40, 'running'), (70, 'exited'), (100, 'running'), (600, 'running')]), [])

    def test_si_no_vuelve_avisa_pasado_el_margen(self):
        avisos = self.run_checks([(40, 'running'), (70, 'exited'), (600, 'exited')])
        self.assertEqual(len(avisos), 1)
        self.assertIn('caído', avisos[0])

    def test_fuera_del_arranque_avisa_al_momento(self):
        self.assertEqual(len(self.run_checks([(900, 'running'), (930, 'exited')])), 1)


if __name__ == '__main__':
    unittest.main()
