import os
import subprocess
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))

BATTERY = """Current Battery Service state:
  AC powered: false
  USB powered: false
  Wireless powered: false
  Max charging current: 0
  status: 3
  health: 2
  present: true
  level: 87
  scale: 100
  voltage: 4012
  temperature: 312
  technology: Li-ion
  Charge counter: 3012345
"""
NO_CHARGE = "\n".join(l for l in BATTERY.splitlines() if 'Charge counter' not in l) + "\n"
PLUGGED = BATTERY.replace('USB powered: false', 'USB powered: true')
THERMAL = "IsStatusOverride: false\nThermalEventListeners:\nThermal Status: 1\nCached temperatures:\n"
THERMAL_NONE = "IsStatusOverride: false\nCached temperatures:\n\tTemperature{mValue=31.0, mType=3}\n"
MEM_NEW = "Applications Memory Usage (in Kilobytes):\n App Summary\n           TOTAL PSS:   412345            TOTAL RSS:   650000      TOTAL SWAP PSS:        0\n"
MEM_OLD = "** MEMINFO in pid 1 [x] **\n                   Pss  Private\n  Native Heap    100   100\n        TOTAL   398765   300000    1000\n"
MEM_NONE = "No process found for: app.smileyon.smileyon_app.dev\n"


def run(fn, text):
    out = subprocess.run(['bash', '-c', '. "%s/parse.sh"; %s' % (HERE, fn)], input=text, capture_output=True, text=True, check=True)
    return out.stdout.strip()


class ParseTest(unittest.TestCase):
    def test_battery(self):
        self.assertEqual(run('parse_level', BATTERY), '87')
        self.assertEqual(run('parse_charge', BATTERY), '3012345')
        self.assertEqual(run('parse_temp', BATTERY), '31.2')
        self.assertEqual(run('parse_plugged', BATTERY), '')
        self.assertEqual(run('parse_has_battery', BATTERY), 'yes')

    def test_missing_charge_counter_is_empty(self):
        self.assertEqual(run('parse_charge', NO_CHARGE), '')
        self.assertEqual(run('parse_level', NO_CHARGE), '87')

    def test_plugged(self):
        self.assertEqual(run('parse_plugged', PLUGGED), 'yes')

    def test_crlf(self):
        self.assertEqual(run('parse_level', BATTERY.replace('\n', '\r\n')), '87')

    def test_thermal(self):
        self.assertEqual(run('parse_thermal', THERMAL), '1')
        self.assertEqual(run('parse_thermal', "Thermal Status: 0\n"), '0')

    def test_thermal_absent_is_empty(self):
        self.assertEqual(run('parse_thermal', THERMAL_NONE), '')
        self.assertEqual(run('parse_thermal', ''), '')

    def test_pss(self):
        self.assertEqual(run('parse_pss', MEM_NEW), '412345')
        self.assertEqual(run('parse_pss', MEM_OLD), '398765')
        self.assertEqual(run('parse_pss', MEM_NONE), '')

    def test_empty_input_gives_nothing(self):
        for fn in ('parse_level', 'parse_charge', 'parse_temp', 'parse_plugged', 'parse_has_battery', 'parse_pss'):
            self.assertEqual(run(fn, ''), '')

    def test_temp_above(self):
        for t, t0, want in (('31.3', '30.2', 0), ('31.2', '30.2', 1), ('', '30.0', 1), ('31', '', 1)):
            rc = subprocess.run(['bash', '-c', '. "%s/parse.sh"; temp_above "%s" "%s"' % (HERE, t, t0)]).returncode
            self.assertEqual(rc, want, (t, t0))


if __name__ == '__main__':
    unittest.main()
