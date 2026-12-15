import copy
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import report as R  # noqa: E402

NM = R.NM
T0_MS = 1_000_000


def cmp_(**kw):
    c = dict(found=100, foundEl=80, lost=0, lostEl=0, added=0, addedEl=0, missed=10, missedEl=8, falseN=2, falseEl=1,
             markedF=50, markedFEl=40, markedN=10, unmarked=3, pairN=100, pairChange=0.0, simN=90, simMean=0.9, simP10=0.8,
             refEl=100, elLost=0, unkLost=0, unkElLost=0, unkFound=0, unkFoundEl=0)
    c.update(kw)
    return c


def run(name, start, wall=100_000, cmp=None, rss=500_000_000, over32=10, frames=1000, par=1, **kw):
    r = dict(name=name, phase=1, cfg={'par': par}, start=start, end=start + wall, wallMs=wall,
             timing=dict(n=200, quickN=100, base=1, quick=1, bigImg=1, bigDet=1, people=1),
             rssMax=rss, frames=dict(n=frames, worstMs=50.0, over32=over32), people=5, noVec=0, n=200, errors=0, faces=100, eligible=80,
             cmp=cmp if cmp is not None else cmp_())
    r.update(kw)
    return r


MARKS = dict(disputed=20, asked=15, marked=15, unmarked=0, orphanMarks=0, real=120, realEl=100, mf=10, mn=3, mu=2)


def export(runs, marks=None):
    return dict(v=1, photos=200, runs=runs, marks=dict(MARKS, **(marks or {})),
                dup=dict(all=dict(groups=5, skipped=8, savedMs=4000, savedBigMs=3000, differ=1, worse=0, peopleLose=1, peopleUnder3=0),
                         g3=dict(groups=2, skipped=3, savedMs=None, savedBigMs=None, differ=0, worse=0, peopleLose=None, peopleUnder3=None)))


def samples_csv(rows):
    p = tempfile.NamedTemporaryFile('w', suffix='.csv', delete=False)
    p.write('epoch_ms,level,charge_uah,batt_temp_c,thermal_status,pss_kb\n')
    for r in rows:
        p.write(','.join('' if x is None else str(x) for x in r) + '\n')
    p.close()
    self_path = p.name
    return self_path


def steady(t_from, t_to, level0=80, charge0=3_000_000, temp=30.0, thermal=0, pss=400_000):
    rows, k = [], 0
    for ts in range(t_from, t_to + 1, 10_000):
        rows.append([ts, level0 - k // 6, None if charge0 is None else charge0 - k * 1000, temp, thermal, pss])
        k += 1
    return rows


class ReportTest(unittest.TestCase):
    def render(self, runs, rows):
        path = samples_csv(rows)
        self.addCleanup(os.unlink, path)
        return R.render(export(runs), R.load_samples(path))

    # --- thresholds (spec): 2 points, 1 point, 2%, thermal above light, memory 1.5x, slow frames
    def evaluate(self, r_cmp=None, rss=500_000_000, over32=10, thermal=0, ref_cmp=None):
        ref = run('ref-a', T0_MS, cmp=ref_cmp)
        r = run('s1536', T0_MS + 200_000, cmp=r_cmp, rss=rss, over32=over32)
        rows = steady(T0_MS, T0_MS + 400_000, thermal=0)
        rows = [x if not (r['start'] <= x[0] <= r['end']) else x[:4] + [thermal, x[5]] for x in rows]
        s = R.load_samples(samples_csv(rows))
        dev = R.device(r, s, R.first_temp(s))
        return R.evaluate(r, ref, dev, MARKS)

    def test_missed_threshold_two_points(self):
        # lost for recognition / real faces eligible in ref-a (0 for ref-a by definition): 3/100 fails, 2/100 exactly passes
        self.assertIs(self.evaluate(cmp_(elLost=3))['missed'][1], False)
        self.assertIs(self.evaluate(cmp_(elLost=2))['missed'][1], True)
        self.assertIs(self.evaluate(cmp_(elLost=0))['missed'][1], True)
        # missedEl no longer decides: a run that finds faces but not as eligible fails although it missed nothing
        self.assertIs(self.evaluate(cmp_(missedEl=0, elLost=5))['missed'][1], False)

    def test_missed_denominator_is_ref_el_of_the_run(self):
        # 2 of 80 = 2.5% fails; the same 2 of 100 passes
        self.assertIs(self.evaluate(cmp_(elLost=2, refEl=80))['missed'][1], False)
        self.assertIs(self.evaluate(cmp_(elLost=2, refEl=100), ref_cmp=cmp_(elLost=0, refEl=80))['missed'][1], True)

    def test_missed_unmeasured_without_ref_el(self):
        ref = run('ref-a', T0_MS)
        r = run('s1536', T0_MS, cmp=cmp_(refEl=0))
        dev = R.device(r, [], None)
        self.assertEqual(R.evaluate(r, ref, dev, MARKS)['missed'], (NM, None))
        r2 = run('s1536', T0_MS, cmp=cmp_(refEl=None))
        self.assertEqual(R.evaluate(r2, ref, dev, MARKS)['missed'], (NM, None))

    def test_missed_best_and_worst_case(self):
        # best: unanswered faces count as found (1%); worst: (elLost + unkElLost) / refEl
        ev = self.evaluate(cmp_(elLost=1, unkElLost=1))
        self.assertIs(ev['missed'][1], True)
        ev = self.evaluate(cmp_(elLost=1, unkElLost=2))
        self.assertEqual(ev['missed'][1], R.MORE)
        self.assertIn('לא הוכרע (נדרש סימון נוסף)', ev['missed'][0])
        self.assertIn('1.0%', ev['missed'][0])
        self.assertIn('3.0%', ev['missed'][0])
        self.assertEqual(R.verdict(ev), 'לא הוכרע (נדרש סימון נוסף)')
        ev = self.evaluate(cmp_(elLost=3, unkElLost=2))
        self.assertIs(ev['missed'][1], False)
        self.assertEqual(R.verdict(ev), 'לא עובר')

    def test_false_best_and_worst_case(self):
        ref = cmp_(falseEl=1, foundEl=100)
        self.assertIs(self.evaluate(cmp_(falseEl=1, foundEl=100, unkFoundEl=1), ref_cmp=ref)['false'][1], True)
        ev = self.evaluate(cmp_(falseEl=1, foundEl=100, unkFoundEl=2), ref_cmp=ref)
        self.assertEqual(ev['false'][1], R.MORE)
        self.assertIs(self.evaluate(cmp_(falseEl=3, foundEl=100, unkFoundEl=0), ref_cmp=ref)['false'][1], False)

    def test_more_errors_than_reference_is_undecided_with_a_warning(self):
        runs = [run('ref-a', T0_MS, errors=1), run('s1024', T0_MS + 200_000, errors=4, wall=50_000), run('s1280', T0_MS + 300_000, errors=1)]
        text = self.render(runs, steady(T0_MS, T0_MS + 400_000))
        thr = [l for l in text.splitlines() if l.startswith('| s1024 |')][-1]
        self.assertIn('לא הוכרע (שגיאות בהרצה)', thr)
        self.assertIn('`s1024`', text)
        self.assertIn('4 שגיאות', text)
        self.assertNotIn('`s1280` היו', text)
        self.assertNotIn('שגיאות בהרצה', [l for l in text.splitlines() if l.startswith('| s1280 |')][-1])

    def test_lost_and_unanswered_columns_in_faces_table(self):
        text = self.render([run('ref-a', T0_MS), run('s1024', T0_MS + 200_000, cmp=cmp_(elLost=4, refEl=80, unkElLost=3, unkFoundEl=2))], steady(T0_MS, T0_MS + 400_000))
        line = [l for l in text.splitlines() if l.startswith('| s1024 |')][1]
        self.assertIn('| 80 | 4 | 5.0% | 3 | 2 |', line)

    def test_footnotes_explain_best_and_worst(self):
        text = self.render([run('ref-a', T0_MS)], steady(T0_MS, T0_MS + 100_000))
        self.assertIn('במקרה הטוב', text)
        self.assertIn('במקרה הגרוע', text)

    def test_speed_ratios_and_large_image_time(self):
        runs = [run('ref-a', T0_MS, wall=200_000), run('s1024', T0_MS + 200_000, wall=100_000), run('ref-b', T0_MS + 400_000, wall=250_000)]
        runs[1]['timing'] = dict(n=200, quickN=0, base=1, quick=1, bigImg=40_000, bigDet=1, people=1)
        text = self.render(runs, steady(T0_MS, T0_MS + 700_000))
        line = [l for l in text.splitlines() if l.startswith('| s1024 |')][0]
        self.assertIn('×0.50', line)
        self.assertIn('×0.40', line)
        self.assertIn('| 200 |', line)  # 40,000 ms / 200 photos
        self.assertIn('ref-b', [l for l in text.splitlines() if 'שניות לתמונה' in l][0])
        self.assertIn('מטמון', text)
        self.assertIn('סדר ההרצות', text)
        # without ref-b there is no column for it
        text = self.render(runs[:2], steady(T0_MS, T0_MS + 700_000))
        self.assertNotIn('מול ref-b', [l for l in text.splitlines() if 'שניות לתמונה' in l][0])

    def test_several_sample_files_each_with_its_own_t0(self):
        rows1 = steady(T0_MS, T0_MS + 300_000, temp=30.0)
        rows2 = steady(T0_MS + 1_000_000, T0_MS + 1_400_000, temp=35.0)
        rows2 = [x[:3] + [35.5] + x[4:] if x[0] >= T0_MS + 1_090_000 else x for x in rows2]
        p1, p2 = samples_csv(rows1), samples_csv(rows2)
        self.addCleanup(os.unlink, p1)
        self.addCleanup(os.unlink, p2)
        sets = [R.load_samples(p1), R.load_samples(p2)]
        runs = [run('ref-a', T0_MS), run('mf04-B', T0_MS + 1_100_000), run('fast-B', T0_MS + 600_000)]
        text = R.render(export(runs), sets)
        rows = [l for l in text.splitlines() if 'MB' in l and l.startswith('| mf04-B |')]
        self.assertIn('35.5 °C', rows[0])
        self.assertNotIn('לחזור על ההרצה', rows[0])  # 0.5 above its own file's T0, not 5.5 above the first file's
        gap = [l for l in text.splitlines() if 'MB' in l and l.startswith('| fast-B |')][0]
        self.assertNotIn('°C', gap)  # starts in no file's span: no samples
        self.assertIn('35.0 °C', text)
        self.assertIn('30.0 °C', text)

    def test_missed_all_shown_next_to_eligible_rate(self):
        text = self.render([run('ref-a', T0_MS), run('s1536', T0_MS + 200_000, cmp=cmp_(missed=12, missedEl=10))], steady(T0_MS, T0_MS + 400_000))
        line = [l for l in text.splitlines() if l.startswith('| s1536 |') and '10.0%' in l][0]
        self.assertIn('10.0%', line)  # 12/120
        self.assertIn('| 10.0% | 10.0% |', line)  # 10/100

    def test_false_threshold_one_point(self):
        # share of eligible found faces: ref 1/80 = 1.25%; run 3/80 = 3.75% -> +2.5 fails; 2/80 = 2.5% -> +1.25 fails
        self.assertIs(self.evaluate(cmp_(falseEl=2))['false'][1], False)
        # +1.0 exactly: foundEl 100, ref 1, run 2
        ev = self.evaluate(cmp_(falseEl=2, foundEl=100), ref_cmp=cmp_(falseEl=1, foundEl=100))
        self.assertIs(ev['false'][1], True)

    def test_pairs_threshold_two_percent(self):
        self.assertIs(self.evaluate(cmp_(pairChange=0.021))['pairs'][1], False)
        self.assertIs(self.evaluate(cmp_(pairChange=0.02))['pairs'][1], True)
        self.assertEqual(self.evaluate(cmp_(pairN=0, pairChange=0.0))['pairs'], (NM, None))
        self.assertEqual(self.evaluate(cmp_(pairN=50, pairChange=None))['pairs'], (NM, None))

    def test_thermal_above_light_fails(self):
        self.assertIs(self.evaluate(thermal=2)['thermal'][1], False)
        self.assertIs(self.evaluate(thermal=1)['thermal'][1], True)

    def test_memory_one_and_a_half(self):
        self.assertIs(self.evaluate(rss=750_000_001)['mem'][1], False)
        self.assertIs(self.evaluate(rss=750_000_000)['mem'][1], True)

    def test_slow_frames_not_worse_than_reference(self):
        self.assertIs(self.evaluate(over32=11)['slow'][1], False)
        self.assertIs(self.evaluate(over32=10)['slow'][1], True)
        self.assertIs(self.evaluate(over32=3)['slow'][1], True)

    def test_unmeasured_threshold_is_not_zero_and_not_pass(self):
        ev = self.evaluate(cmp_(pairN=0, pairChange=None))
        self.assertEqual(ev['pairs'], (NM, None))
        self.assertEqual(R.verdict(ev).startswith('לא הוכרע'), True)

    def test_verdict(self):
        ev = self.evaluate()
        self.assertEqual(R.verdict(ev), 'עובר')
        self.assertEqual(R.verdict(self.evaluate(rss=900_000_000)), 'לא עובר')

    # --- samples
    def test_missing_charge_counter_prints_not_measured(self):
        rows = steady(T0_MS, T0_MS + 400_000, charge0=None)
        text = self.render([run('ref-a', T0_MS), run('s1536', T0_MS + 200_000)], rows)
        line = [l for l in text.splitlines() if l.startswith('| s1536 |') and 'mAh' not in l and 'MB' in l][0]
        self.assertIn(NM, line)
        self.assertNotIn('0.0 mAh', line)
        self.assertIn('נק׳ אחוז', line)  # the level still shows

    def test_charge_counter_present(self):
        d = R.device(run('ref-a', T0_MS), R.load_samples(samples_csv(steady(T0_MS, T0_MS + 100_000))), 30.0)
        self.assertAlmostEqual(d['charge_used_mah'], 10.0)

    def test_no_thermal_status_is_not_measured(self):
        rows = [x[:4] + [None, x[5]] for x in steady(T0_MS, T0_MS + 400_000)]
        s = R.load_samples(samples_csv(rows))
        d = R.device(run('ref-a', T0_MS), s, 30.0)
        self.assertIsNone(d['thermal_max'])
        self.assertEqual(R.evaluate(run('s', T0_MS), run('ref-a', T0_MS), d)['thermal'], (NM, None))

    def test_hot_start_marked_for_repeat(self):
        rows = steady(T0_MS, T0_MS + 190_000, temp=30.0) + steady(T0_MS + 200_000, T0_MS + 400_000, temp=31.5)
        text = self.render([run('ref-a', T0_MS), run('s1536', T0_MS + 200_000)], rows)
        hot = [l for l in text.splitlines() if l.startswith('| s1536 |') and 'לחזור על ההרצה' in l]
        self.assertTrue(hot)
        cool = [l for l in text.splitlines() if l.startswith('| ref-a |') and 'לחזור על ההרצה' in l]
        self.assertFalse(cool)

    def test_exactly_one_degree_is_not_hot(self):
        rows = steady(T0_MS, T0_MS + 190_000, temp=30.0) + steady(T0_MS + 200_000, T0_MS + 400_000, temp=31.0)
        s = R.load_samples(samples_csv(rows))
        self.assertFalse(R.device(run('s1536', T0_MS + 200_000), s, R.first_temp(s))['hot'])

    # --- times
    def test_983_photos_time_is_seconds_per_photo_times_983(self):
        r = run('ref-a', T0_MS, wall=280_000)  # 1.4 s per photo
        self.assertAlmostEqual(R.sec_per_photo(r), 1.4)
        text = self.render([r], steady(T0_MS, T0_MS + 300_000))
        # 1.4 x 983 = 1376.2 s -> 22:56, labelled as an extrapolation
        self.assertIn('22:56', text)
        self.assertIn('הערכה', text)

    def test_parallel_run_uses_wall_time_not_per_photo_times(self):
        r = run('p2-2048', T0_MS, wall=100_000, par=2)
        r['ms'] = [900] * 200  # overlapping per-photo times must be ignored
        self.assertAlmostEqual(R.sec_per_photo(r), 0.5)

    def test_null_figures_print_not_measured(self):
        r = run('s1536', T0_MS + 200_000, cmp=cmp_(simMean=None, simP10=None, simN=0))
        r['rssMax'] = None
        r['frames'] = dict(n=0, worstMs=0, over32=0)
        text = self.render([run('ref-a', T0_MS), r], steady(T0_MS, T0_MS + 400_000))
        line = [l for l in text.splitlines() if l.startswith('| s1536 |') and 'MB' in l][0]
        self.assertTrue(line.split('|')[2].strip() == NM)  # memory
        self.assertIn(NM, [c.strip() for c in line.split('|')])
        self.assertNotIn('| 0 MB', line)

    def test_missing_reference_does_not_crash(self):
        text = self.render([run('s1536', T0_MS)], steady(T0_MS, T0_MS + 100_000))
        self.assertIn(NM, text)

    def test_report_has_sections_and_dup(self):
        text = self.render([run('ref-a', T0_MS), run('ref-b', T0_MS + 200_000)], steady(T0_MS, T0_MS + 400_000))
        for s in ('## זמנים', '## רעש מדידה', '## סימולציית דילוג', '## סף פתיחה', '## הערות והגדרות'):
            self.assertIn(s, text)
        self.assertIn(NM, text)  # g3 dup savedMs null

    def test_null_people_pairs_similarity_print_not_measured(self):
        r = run('s1536', T0_MS + 200_000, cmp=cmp_(pairN=0, pairChange=None, simN=0, simMean=None, simP10=None), people=None)
        r['frames'] = dict(n=1000, worstMs=None, over32=None)
        text = self.render([run('ref-a', T0_MS), r], steady(T0_MS, T0_MS + 400_000))
        line = [l for l in text.splitlines() if l.startswith('| s1536 |') and 'לא נמדד' in l]
        self.assertTrue(line)
        row = [l for l in text.splitlines() if l.startswith('| s1536 |')][2]
        self.assertEqual([c.strip() for c in row.split('|')[2:9]], [NM, '0', NM, '0', NM, NM, '0'])  # pairs, pairN (a count), people, noVec, sims, simN
        thr = [l for l in text.splitlines() if l.startswith('| s1536 |')][-1]
        self.assertIn('לא הוכרע (חסר מדד)', thr)

    def test_pairs_denominator_shown(self):
        text = self.render([run('ref-a', T0_MS), run('s1536', T0_MS + 200_000, cmp=cmp_(pairN=77, pairChange=0.01))], steady(T0_MS, T0_MS + 400_000))
        self.assertIn('| 1.0% | 77 |', text)

    def test_novec_warning_only_when_above_zero(self):
        rows = steady(T0_MS, T0_MS + 400_000)
        text = self.render([run('ref-a', T0_MS), run('s1536', T0_MS + 200_000, noVec=3)], rows)
        self.assertIn('בהרצה `s1536` יש 3 תמונות', text)
        self.assertNotIn('בהרצה `ref-a` יש', text)

    def test_marking_section_and_lower_bound_warning(self):
        runs = [run('ref-a', T0_MS)]
        path = samples_csv(steady(T0_MS, T0_MS + 100_000))
        self.addCleanup(os.unlink, path)
        text = R.render(export(runs, dict(unmarked=4, orphanMarks=2, asked=14)), R.load_samples(path))
        self.assertIn('## סימון', text)
        self.assertIn('4 פנים שנויות במחלוקת לא סומנו', text)
        self.assertIn('במקרה הגרוע', text)
        self.assertIn('| 20 | 14 | 15 | 4 | 2 |', text)
        text = R.render(export(runs), R.load_samples(path))
        self.assertNotIn('לא סומנו, ולכן', text)

    def test_footnote_assumed_real(self):
        text = self.render([run('ref-a', T0_MS)], steady(T0_MS, T0_MS + 100_000))
        self.assertIn('בלתי נראות', text)

    def test_battery_rise_is_not_shown_as_use(self):
        rise_charge = [[T0_MS + i * 10_000, 80, 3_000_000 + i * 1000, 30.0, 0, 400_000] for i in range(11)]
        rise_level = [[T0_MS + i * 10_000, 70 + i, None, 30.0, 0, 400_000] for i in range(11)]
        for rows, col in ((rise_charge, 'mAh'), (rise_level, 'אחוז')):
            text = self.render([run('ref-a', T0_MS, wall=100_000)], rows)
            line = [l for l in text.splitlines() if l.startswith('| ref-a |') and 'MB' in l][0]
            self.assertNotIn('-', line.replace('ref-a', ''), col)
            self.assertIn(NM, line)
            self.assertIn('הסוללה עלתה במהלך ההרצה (ייתכן שהטלפון היה בטעינה): `ref-a`', text)
        d = R.device(run('ref-a', T0_MS), R.load_samples(samples_csv(rise_charge)), 30.0)
        self.assertIsNone(d['charge_used_mah'])
        self.assertTrue(d['battery_rose'])
        ok = self.render([run('ref-a', T0_MS)], steady(T0_MS, T0_MS + 100_000))
        self.assertNotIn('הסוללה עלתה', ok)

    def test_battery_rise_blanks_both_battery_columns(self):
        # charge falls (normal use) but the level rises: both columns must be not-measured
        rows = [[T0_MS + i * 10_000, 70 + i, 3_000_000 - i * 1000, 30.0, 0, 400_000] for i in range(11)]
        text = self.render([run('ref-a', T0_MS, wall=100_000)], rows)
        line = [l for l in text.splitlines() if l.startswith('| ref-a |') and 'MB' in l][0]
        cells = [c.strip() for c in line.split('|')]
        self.assertEqual(cells[4:6], [NM, NM])
        self.assertIn('סוללה שנצרכה (mAh)', text)
        self.assertIn('סוללה שנצרכה (אחוזים)', text)
        for bad in ('כבל הניפוי', 'שהעורך'):
            self.assertNotIn(bad, text)

    def test_report_is_hebrew_except_run_names_numbers_units(self):
        import re
        runs = [run('ref-a', T0_MS), run('s1536', T0_MS + 200_000, noVec=2, cmp=cmp_(missedEl=12)), run('p2-2048', T0_MS + 400_000, par=2),
                run('ref-b', T0_MS + 600_000)]
        rows = steady(T0_MS, T0_MS + 800_000)
        rows = [x[:4] + [2, x[5]] if x[0] > T0_MS + 450_000 else x for x in rows]
        text = self.render(runs, rows)
        text += R.render(export([run('ref-a', T0_MS)], dict(unmarked=3)), [])  # no samples at all
        text += R.render(export([run('s1536', T0_MS)]), [])  # no reference
        text += R.render(export([run('ref-a', T0_MS), run('ref-b', T0_MS)]), [])
        names = {r['name'] for r in runs} | {'ref-a', 'ref-b', 'ref-c', 'ref-d'}
        for n in sorted(names, key=len, reverse=True):
            text = text.replace(n, '')
        text = text.replace('ref-a', '')
        units = {'mAh', 'MB', 'ms', 'C', 'px'}
        bad = sorted({w for w in re.findall(r'[A-Za-z]+', text) if w not in units})
        self.assertEqual(bad, [])

    def test_noise_table_lists_ref_d_after_ref_c(self):
        text = self.render([run('ref-a', T0_MS), run('ref-b', T0_MS + 200_000), run('ref-d', T0_MS + 400_000)], steady(T0_MS, T0_MS + 600_000))
        sec = text.split('## רעש מדידה')[1].split('\n## ')[0]
        rows = [l.split('|')[1].strip() for l in sec.splitlines() if l.startswith('|') and l.split('|')[1].strip().startswith('ref-')]
        self.assertEqual(rows, ['ref-b', 'ref-c', 'ref-d'])

    def test_main_writes_file(self):
        import json
        d = tempfile.mkdtemp()
        e, c, o = os.path.join(d, 'e.json'), samples_csv(steady(T0_MS, T0_MS + 400_000)), os.path.join(d, 'o.md')
        with open(e, 'w') as f:
            json.dump(export([run('ref-a', T0_MS), run('s1536', T0_MS + 200_000)]), f)
        self.assertEqual(R.main(['report.py', e, o, c]), 0)
        with open(o, encoding='utf-8') as f:
            self.assertIn('דוח מדידת מהירות', f.read())
        c2 = samples_csv(steady(T0_MS + 1_000_000, T0_MS + 1_100_000))
        self.assertEqual(R.main(['report.py', e, o, c, c2]), 0)
        self.assertEqual(R.main(['report.py', e, o]), 2)

    def _files(self):
        import json
        d = tempfile.mkdtemp()
        e, c, o = os.path.join(d, 'e.json'), os.path.join(d, 'phase1.csv'), os.path.join(d, 'report.md')
        with open(e, 'w') as f:
            json.dump(export([run('ref-a', T0_MS)]), f)
        with open(samples_csv(steady(T0_MS, T0_MS + 100_000))) as src, open(c, 'w') as f:
            f.write(src.read())
        with open(o, 'w') as f:
            f.write('# an earlier report\n')
        return d, e, c, o

    def _refused(self, argv, *keep):
        import io
        import contextlib
        before = {p: open(p, 'rb').read() for p in keep}
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            rc = R.main(argv)
        self.assertNotEqual(rc, 0, argv)
        for p, b in before.items():
            self.assertEqual(open(p, 'rb').read(), b, p)
        return err.getvalue()

    def test_old_argument_order_is_refused_and_the_csv_is_untouched(self):
        d, e, c, o = self._files()
        msg = self._refused(['report.py', e, c, o], c, o)
        self.assertIn('usage', msg)

    def test_wrong_suffixes_are_refused(self):
        d, e, c, o = self._files()
        self._refused(['report.py', e, os.path.join(d, 'out.txt'), c], c)
        self.assertFalse(os.path.exists(os.path.join(d, 'out.txt')))
        txt = os.path.join(d, 'samples.txt')
        with open(txt, 'w') as f:
            f.write(open(c).read())
        self._refused(['report.py', e, os.path.join(d, 'new.md'), c, txt], c, txt)
        self.assertFalse(os.path.exists(os.path.join(d, 'new.md')))
        self._refused(['report.py', c, os.path.join(d, 'new.md'), c], c)

    def test_output_equal_to_an_input_is_refused(self):
        d, e, c, o = self._files()
        md_csv = os.path.join(d, 'x.md')
        with open(md_csv, 'w') as f:
            f.write(open(c).read())
        self._refused(['report.py', e, o, c, o], c, o)  # .md given as samples too: suffix and equality
        same = os.path.join(d, 'sub', '..', 'report.md')
        self._refused(['report.py', e, same, os.path.join(d, 'sub', '..', 'phase1.csv'), c], c, o)

    def test_samples_file_without_data_rows_is_an_error_naming_it(self):
        d, e, c, o = self._files()
        empty = os.path.join(d, 'phase2.csv')
        with open(empty, 'w') as f:
            f.write('epoch_ms,level,charge_uah,batt_temp_c,thermal_status,pss_kb\n')
        msg = self._refused(['report.py', e, o, c, empty], c, o, empty)
        self.assertIn('phase2.csv', msg)

    def test_unreadable_export_does_not_touch_the_output(self):
        d, e, c, o = self._files()
        with open(e, 'w') as f:
            f.write('{not json')
        self._refused(['report.py', e, o, c], c, o)


if __name__ == '__main__':
    unittest.main()
