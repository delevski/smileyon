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

    def test_hold_wanted(self):
        for t, t0, want in (('31.3', '30.2', 'yes'), ('31.2', '30.2', 'no'), ('30.0', '30.2', 'no'), ('', '30.0', 'no'), ('31', '', 'no')):
            out = subprocess.run(['bash', '-c', '. "%s/parse.sh"; hold_wanted "%s" "%s"' % (HERE, t, t0)], capture_output=True, text=True).stdout.strip()
            self.assertEqual(out, want, (t, t0))

    def test_csv_line(self):
        def line(*a):
            return subprocess.run(['bash', '-c', '. "%s/parse.sh"; csv_line %s' % (HERE, ' '.join('"%s"' % x for x in a))], capture_output=True, text=True).stdout
        self.assertEqual(line('1700', '87', '3012345', '31.2', '1', '412345'), '1700,87,3012345,31.2,1,412345\n')
        self.assertEqual(line('1700', '', '', '', '', ''), '1700,,,,,\n')
        self.assertEqual(line('1700'), '1700,,,,,\n')

    def test_reading_failed(self):
        for v, want in (('', 0), ('87', 1)):
            rc = subprocess.run(['bash', '-c', '. "%s/parse.sh"; reading_failed "%s"' % (HERE, v)]).returncode
            self.assertEqual(rc, want)

    def test_sample_refuses_existing_file_without_append(self):
        import tempfile
        d = tempfile.mkdtemp()
        f = os.path.join(d, 'x.csv')
        open(f, 'w').close()
        r = subprocess.run(['bash', os.path.join(HERE, 'sample.sh'), f], capture_output=True, text=True, timeout=20)
        self.assertEqual(r.returncode, 2)
        self.assertIn('--append', r.stderr)
        r = subprocess.run(['bash', os.path.join(HERE, 'sample.sh')], capture_output=True, text=True, timeout=20)
        self.assertEqual(r.returncode, 2)

    def test_release_once(self):
        self.assertEqual(run('release_once ""', ''), 'yes')
        self.assertEqual(run('release_once done', ''), 'no')

    def test_plug_event_only_on_change(self):
        for a, b, want in (('', '', ''), ('', 'yes', 'plugged'), ('yes', 'yes', ''), ('yes', '', 'unplugged')):
            self.assertEqual(run('plug_event "%s" "%s"' % (a, b), ''), want, (a, b))

    def test_bounded_cuts_a_hanging_command(self):
        import time
        t = time.time()
        rc = subprocess.run(['bash', '-c', '. "%s/parse.sh"; bounded 1 sleep 10' % HERE]).returncode
        self.assertNotEqual(rc, 0)
        self.assertLess(time.time() - t, 5)
        self.assertEqual(subprocess.run(['bash', '-c', '. "%s/parse.sh"; bounded 2 true' % HERE]).returncode, 0)

    def test_hold_step_caps_a_continuous_wait_at_15_minutes(self):
        def step(t, t0, st, since, now):
            return run('hold_step "%s" "%s" "%s" "%s" "%s"' % (t, t0, st, since, now), '')
        self.assertEqual(step('30.5', '30.0', 'off', '', '100'), 'off 100')
        self.assertEqual(step('31.5', '30.0', 'off', '', '100'), 'on 100')
        self.assertEqual(step('31.5', '30.0', 'on', '100', '999'), 'on 100')     # 14:59 of waiting
        self.assertEqual(step('31.5', '30.0', 'on', '100', '1000'), 'capped 100')  # 15:00: released
        self.assertEqual(step('31.5', '30.0', 'capped', '100', '5000'), 'capped 100')  # still hot: stays released
        self.assertEqual(step('31.0', '30.0', 'capped', '100', '5010'), 'off 5010')  # dropped below the limit once
        self.assertEqual(step('31.5', '30.0', 'off', '5010', '5020'), 'on 5020')    # a new wait, a new 15 minutes
        self.assertEqual(step('31.0', '30.0', 'on', '100', '200'), 'off 200')
        self.assertEqual(step('', '30.0', 'on', '100', '200'), 'off 200')          # unknown temperature: no hold
        self.assertEqual(step('', '30.0', 'capped', '100', '200'), 'capped 100')   # unknown is not a drop

    def test_hold_on_only_in_state_on(self):
        for st, want in (('on', 'yes'), ('off', 'no'), ('capped', 'no')):
            self.assertEqual(run('hold_on "%s"' % st, ''), want)

    def test_status_line(self):
        out = run('status_line 12:34:56 31.2 30.1 on', '')
        for part in ('12:34:56', '31.2', '30.1', 'T0', 'פעילה'):
            self.assertIn(part, out)
        self.assertIn('בוטלה', run('status_line 12:34:56 31.2 30.1 capped', ''))
        self.assertIn('כבויה', run('status_line 12:34:56 30.2 30.1 off', ''))
        self.assertIn('לא נמדד', run('status_line 12:34:56 "" "" off', ''))
        self.assertEqual(len(out.splitlines()), 1)

    def test_every_adb_call_in_sample_sh_is_bounded(self):
        with open(os.path.join(HERE, 'sample.sh')) as f:
            lines = [l for l in f if not l.lstrip().startswith('#') and 'adb ' in l and 'RM_CMD=' not in l and 'echo' not in l]
        self.assertTrue(lines)
        for l in lines:
            self.assertRegex(l, r'bounded "?\$?\{?ADB_T', l)

    def test_sample_sh_with_a_hanging_adb_still_samples_and_prints_status(self):
        import tempfile
        import time
        d = tempfile.mkdtemp()
        fake = os.path.join(d, 'adb')
        with open(fake, 'w') as f:
            f.write('#!/bin/bash\ncase "$*" in\n  *"dumpsys battery"*) printf "%s" "$BAT" ;;\n  *thermalservice*) exec sleep 30 ;;\n'
                    '  *meminfo*) echo "TOTAL PSS: 1000" ;;\n  *) exit 1 ;;\nesac\n')
        os.chmod(fake, 0o755)
        out = os.path.join(d, 's.csv')
        env = dict(os.environ, PATH=d + ':' + os.environ['PATH'], BAT=BATTERY, SAMPLE_INTERVAL='0', ADB_TIMEOUT='1')
        p = subprocess.Popen(['bash', os.path.join(HERE, 'sample.sh'), out], env=env, stderr=subprocess.PIPE, stdout=subprocess.DEVNULL, text=True)
        time.sleep(4.5)
        p.terminate()
        err = p.communicate(timeout=15)[1]
        with open(out) as f:
            data = [l for l in f.read().splitlines()[1:] if l]
        self.assertGreaterEqual(len(data), 2, err)  # the hanging thermal call was cut, sampling went on
        self.assertTrue(all(l.split(',')[4] == '' for l in data))
        self.assertIn('T0 31.2', err)
        self.assertGreaterEqual(err.count('T0 '), 2)


if __name__ == '__main__':
    unittest.main()
