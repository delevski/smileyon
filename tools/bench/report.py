#!/usr/bin/env python3
"""report.py <export.json> <out.md> <samples.csv> [<samples2.csv> ...]

Turns the benchmark export of the dev app and the adb samples of sample.sh (one file per sampling session, normally one per phase) into a
Hebrew Markdown report. T0 is taken per file; a run is joined to the file whose time span contains its start.
A figure that is missing (null in the export, empty in the CSV, no sample inside a run) is printed as NM, never as 0.
Standard library only."""
import csv
import json
import os
import sys

NM = 'לא נמדד'
REF = 'ref-a'
REF_B = 'ref-b'
MORE = 'more'  # a threshold whose best and worst case differ: more marking is needed
MORE_TEXT = 'לא הוכרע (נדרש סימון נוסף)'
ERR_TEXT = 'לא הוכרע (שגיאות בהרצה)'
EXTRAP_PHOTOS = 983
THERMAL_NAMES = {0: 'ללא', 1: 'קל', 2: 'בינוני', 3: 'חמור', 4: 'קריטי', 5: 'חירום', 6: 'כיבוי'}
# opening thresholds of the spec
T_MISSED_PP, T_FALSE_PP, T_PAIRS, T_THERMAL, T_MEM, HOT_DEG = 2.0, 1.0, 0.02, 1, 1.5, 1.0
NEAR_MS = 30000  # a sample this close before a run's start counts as its start reading
EPS = 1e-9


def _num(x):
    return x if isinstance(x, (int, float)) and not isinstance(x, bool) else None


def _div(a, b):
    a, b = _num(a), _num(b)
    return None if a is None or b is None or b == 0 else a / b


def load_samples(path):
    """Rows of sample.sh as dicts with float-or-None fields; a header or damaged line is skipped."""
    rows = []
    with open(path, newline='') as f:
        for r in csv.reader(f):
            if len(r) < 6:
                continue
            try:
                ts = int(r[0])
            except ValueError:
                continue

            def g(i, conv=float):
                try:
                    return conv(r[i]) if r[i].strip() != '' else None
                except ValueError:
                    return None
            rows.append({'ts': ts, 'level': g(1), 'charge': g(2), 'temp': g(3), 'thermal': g(4, int), 'pss': g(5)})
    rows.sort(key=lambda s: s['ts'])
    return rows


def sample_sets(samples):
    """A list of sample files (each a list of rows), also when one file's rows were given."""
    if samples and isinstance(samples[0], dict):
        return [samples]
    return [s for s in (samples or []) if s]


def pick(run, sets):
    """The rows of the file whose time span (first to last sample) contains the run's start, and that file's T0; ([], None) when none does."""
    st = _num(run.get('start'))
    if st is not None:
        for s in sets:
            if s[0]['ts'] <= st <= s[-1]['ts']:
                return s, first_temp(s)
    return [], None


def first_temp(samples):
    """T0: the first temperature reading of the whole file."""
    for s in samples:
        if s['temp'] is not None:
            return s['temp']
    return None


def device(run, samples, t0):
    """What the samples say about one run (between its start and end); None for what they do not say."""
    st, en = _num(run.get('start')), _num(run.get('end'))
    d = {'temp_start': None, 'temp_end': None, 'thermal_max': None, 'pss_max': None, 'level_used': None, 'charge_used_mah': None, 'hot': False, 'battery_rose': False}
    if st is None or en is None:
        return d
    win = [s for s in samples if st <= s['ts'] <= en]
    before = [s for s in samples if st - NEAR_MS <= s['ts'] <= st and s['temp'] is not None]
    cand = before[-1:] or [s for s in win if s['temp'] is not None][:1]
    if cand:
        d['temp_start'] = cand[0]['temp']
    ends = [s for s in win if s['temp'] is not None]
    if ends:
        d['temp_end'] = ends[-1]['temp']
    th = [s['thermal'] for s in win if s['thermal'] is not None]
    if th:
        d['thermal_max'] = max(th)
    ps = [s['pss'] for s in win if s['pss'] is not None]
    if ps:
        d['pss_max'] = max(ps)
    lv = [s['level'] for s in win if s['level'] is not None]
    if len(lv) >= 2:
        d['level_used'] = lv[0] - lv[-1]
        if d['level_used'] < 0:
            d['battery_rose'] = True
    ch = [s['charge'] for s in win if s['charge'] is not None]
    if len(ch) >= 2:
        d['charge_used_mah'] = (ch[0] - ch[-1]) / 1000.0
        if d['charge_used_mah'] < 0:
            d['battery_rose'] = True
    if d['battery_rose']:
        d['level_used'] = None
        d['charge_used_mah'] = None
    if d['temp_start'] is not None and t0 is not None and d['temp_start'] > t0 + HOT_DEG + EPS:
        d['hot'] = True
    return d


def rates(run, marks=None):
    """The percentages the thresholds use (definitions in the footnotes); None when the export lacks the denominator."""
    c = run.get('cmp')
    fr = run.get('frames') or {}
    if not isinstance(c, dict):
        c = {}
    m = marks if isinstance(marks, dict) else {}
    pairs = c.get('pairChange') if (_num(c.get('pairN')) or 0) > 0 else None

    def plus(a, b):
        a, b = _num(a), _num(b)
        return None if a is None or b is None else a + b
    return {
        'lost': _div(c.get('elLost'), c.get('refEl')),
        'lost_worst': _div(plus(c.get('elLost'), c.get('unkElLost')), c.get('refEl')),
        'missed_el': _div(c.get('missedEl'), m.get('realEl')),
        'missed_all': _div(c.get('missed'), m.get('real')),
        'false': _div(c.get('falseEl'), c.get('foundEl')),
        'false_worst': _div(plus(c.get('falseEl'), c.get('unkFoundEl')), c.get('foundEl')),
        'pairs': _num(pairs),
        'slow': _div(fr.get('over32'), fr.get('n')),
        'mem': _num(run.get('rssMax')) or None,
    }


def evaluate(run, ref, dev, marks=None):
    """Each threshold: (shown text, ok) with ok True / False / None (not measured). Against the reference run."""
    r, b = rates(run, marks), rates(ref, marks)
    out = {}

    def two(best, worst, limit, fmt_one):
        """Best case (unanswered faces count as real and found) and worst case; both pass, both fail, or undecided."""
        if best is None or worst is None:
            return NM, None
        ok_b, ok_w = best <= limit + EPS, worst <= limit + EPS
        ok = True if ok_b and ok_w else (False if not ok_b and not ok_w else MORE)
        if abs(best - worst) < EPS:
            return fmt_one(best), ok
        txt = 'במקרה הטוב %s, במקרה הגרוע %s' % (fmt_one(best), fmt_one(worst))
        return (txt + ' ' + MORE_TEXT) if ok == MORE else txt, ok
    # missed: share of the real faces eligible in ref-a that the run lost for recognition; 0 for ref-a by definition, so the limit is absolute
    lb, lw = r['lost'], r['lost_worst']
    out['missed'] = two(None if lb is None else lb * 100, None if lw is None else lw * 100, T_MISSED_PP, lambda x: '%.1f%%' % x)
    fb, fw, gb, gw = r['false'], r['false_worst'], b['false'], b['false_worst']
    out['false'] = two(None if fb is None or gb is None else (fb - gb) * 100, None if fw is None or gw is None else (fw - gw) * 100, T_FALSE_PP, lambda x: '%+.1f נק׳' % x)
    out['pairs'] = (NM, None) if r['pairs'] is None else ('%.1f%%' % (r['pairs'] * 100), r['pairs'] <= T_PAIRS + EPS)
    tm = dev['thermal_max']
    out['thermal'] = (NM, None) if tm is None else ('%d (%s)' % (tm, THERMAL_NAMES.get(tm, '?')), tm <= T_THERMAL)
    ratio = _div(r['mem'], b['mem'])
    out['mem'] = (NM, None) if ratio is None else ('×%.2f' % ratio, ratio <= T_MEM + EPS)
    if r['slow'] is None or b['slow'] is None:
        out['slow'] = (NM, None)
    else:
        out['slow'] = ('%.1f%% מול %.1f%%' % (r['slow'] * 100, b['slow'] * 100), r['slow'] <= b['slow'] + EPS)
    return out


def more_errors(run, ref):
    """The run had more photo errors than the reference: failed photos return at once, so its time is too short to compare."""
    a, b = _num(run.get('errors')), _num((ref or {}).get('errors'))
    return a is not None and b is not None and a > b


def verdict(ev, errors=False):
    if errors:
        return ERR_TEXT
    oks = [v[1] for v in ev.values()]
    if any(o is False for o in oks):
        return 'לא עובר'
    if any(o is None for o in oks):
        return 'לא הוכרע (חסר מדד)'
    if any(o == MORE for o in oks):
        return MORE_TEXT
    return 'עובר'


def fmt(x, nd=1, unit=''):
    x = _num(x)
    return NM if x is None else ('%.*f%s' % (nd, x, unit))


def fmt_pct(x, nd=1):
    x = _num(x)
    return NM if x is None else '%.*f%%' % (nd, x * 100)


def fmt_int(x):
    x = _num(x)
    return NM if x is None else str(int(x))


def fmt_time(sec):
    sec = _num(sec)
    if sec is None:
        return NM
    sec = int(round(sec))
    return '%d:%02d' % (sec // 60, sec % 60)


def sec_per_photo(run):
    """Wall time of the whole run / photos. Always so, also with 2 or 3 analyses at once (per-photo times overlap then)."""
    w, n = _num(run.get('wallMs')), _num(run.get('n'))
    return None if w is None or not n else w / 1000.0 / n


def table(head, rows):
    out = ['| ' + ' | '.join(head) + ' |', '|' + '|'.join(['---'] * len(head)) + '|']
    out += ['| ' + ' | '.join(str(c) for c in r) + ' |' for r in rows]
    return out


def render(export, samples):
    """samples: the rows of one sample file, or a list of such files (one per sampling session)."""
    runs = export.get('runs') or []
    by = {r.get('name'): r for r in runs}
    ref = by.get(REF)
    sets = sample_sets(samples)
    dev = {}
    for r in runs:
        rows, t0 = pick(r, sets)
        dev[r['name']] = device(r, rows, t0)
    t0s = ', '.join(fmt(first_temp(s), 1, ' °C') for s in sets) or NM
    L = ['# דוח מדידת מהירות סריקה', '',
         'מספרים מצטברים בלבד. ערך שלא נמדד מסומן `%s` ואינו אפס. זמן צפוי ל-%d תמונות הוא חישוב מהמדגם (אקסטרפולציה), לא מדידה.' % (NM, EXTRAP_PHOTOS), '',
         'תמונות במדגם: %s. הרצות: %d. קובצי דגימות: %d. טמפרטורת ההתחלה של כל קובץ (טמפרטורת הייחוס לחימום של ההרצות שהתחילו בזמן שלו): %s.' % (fmt_int(export.get('photos')), len(runs), len(sets), t0s), '']
    if ref is None:
        L += ['**הרצת הייחוס `%s` חסרה בייצוא, ולכן כל ההשוואות לייחוס מסומנות `%s`.**' % (REF, NM), '']
    spp = {r['name']: sec_per_photo(r) for r in runs}
    # 1. time
    L += ['## זמנים', '']
    rows = []
    bases = [nm for nm in (REF, REF_B) if nm in by]

    def ratio(a, b):
        x = _div(a, b)
        return NM if x is None else '×%.2f' % x
    for r in runs:
        s = spp[r['name']]
        t = r.get('timing') or {}
        quick = _div(t.get('quickN'), t.get('n'))
        rows.append([r['name'], fmt(s, 2)] + [ratio(s, spp[nm]) for nm in bases] +
                    [fmt_time(_div(r.get('wallMs'), 1000)), fmt_time(None if s is None else s * EXTRAP_PHOTOS), fmt(_div(t.get('bigImg'), t.get('n')), 0), fmt_pct(quick), fmt_int(r.get('errors'))])
    L += table(['הרצה', 'שניות לתמונה'] + ['מול %s' % nm for nm in bases] + ['זמן כולל (דק׳:שנ׳)', 'צפוי ל-%d תמונות (הערכה)' % EXTRAP_PHOTOS,
                'תמונה גדולה (ms לתמונה, ממוצע)', 'הוכרעו במעבר המהיר', 'שגיאות'], rows) + ['']
    for r in runs:
        if r['name'] != REF and more_errors(r, ref):
            L += ['**אזהרה: בהרצה `%s` היו %d שגיאות בתמונות, יותר מבייחוס (%d). תמונה שנכשלה חוזרת מיד, ולכן הזמן של ההרצה קצר מדי ואין לקרוא אותה כמהירה יותר. המסקנה שלה: %s.**'
                  % (r['name'], _num(r.get('errors')), _num(ref.get('errors')), ERR_TEXT), '']
    # 2. faces
    L += ['## פנים מול הייחוס', '']
    rows = []
    for r in runs:
        c = r.get('cmp') if isinstance(r.get('cmp'), dict) else {}
        g = lambda k: fmt_int(c.get(k))
        rt = rates(r, export.get('marks'))
        rows.append([r['name'], g('found'), g('lost'), g('added'), g('missed'), g('falseN'),
                     g('foundEl'), g('lostEl'), g('addedEl'), g('missedEl'), g('falseEl'), fmt_pct(rt['missed_all']), fmt_pct(rt['missed_el']),
                     g('refEl'), g('elLost'), fmt_pct(rt['lost']), g('unkElLost'), g('unkFoundEl')])
    L += table(['הרצה', 'נמצאו', 'אבדו', 'נוספו', 'הוחמצו', 'שגויות',
                'נמצאו (בנות זיהוי)', 'אבדו (בנות זיהוי)', 'נוספו (בנות זיהוי)', 'הוחמצו (בנות זיהוי)', 'שגויות (בנות זיהוי)', 'הוחמצו / כל הפנים האמיתיות', 'הוחמצו בנות זיהוי / כל הפנים האמיתיות בנות הזיהוי',
                'פנים אמיתיות בנות זיהוי ב-%s' % REF, 'מהן אבדו לזיהוי', 'אבדו לזיהוי (סף)', 'בלי תשובה: אבדו לזיהוי', 'בלי תשובה: נוספו בנות זיהוי'], rows) + ['']
    # 3. people
    L += ['## אנשים', '']
    rows = []
    for r in runs:
        c = r.get('cmp') if isinstance(r.get('cmp'), dict) else {}
        pr = rates(r)['pairs']
        rows.append([r['name'], fmt_pct(pr), fmt_int(c.get('pairN')) if c else NM, fmt_int(r.get('people')), fmt_int(r.get('noVec')),
                     fmt(c.get('simMean'), 3), fmt(c.get('simP10'), 3), fmt_int(c.get('simN')) if c else NM])
    L += table(['הרצה', 'זוגות שהשתנו', 'זוגות שנבדקו', 'אנשים שמוצגים', 'תמונות עם פנים בנות זיהוי בלי וקטורים', 'דמיון וקטורים (ממוצע)', 'דמיון וקטורים (עשירון תחתון)', 'פנים שהושוו'], rows) + ['']
    for r in runs:
        nv = _num(r.get('noVec'))
        if nv is not None and nv > 0:
            L += ['**אזהרה: בהרצה `%s` יש %d תמונות עם פנים בנות זיהוי בלי וקטורים, ולכן נתוני האנשים שלה (אנשים שמוצגים, זוגות, דמיון) חלקיים.**' % (r['name'], nv), '']
    # 4. device
    L += ['## מכשיר', '']
    rows = []
    for r in runs:
        d = dev[r['name']]
        fr = r.get('frames') or {}
        mem = _num(r.get('rssMax'))
        slow = rates(r)['slow']
        flag = 'לחזור על ההרצה' if d['hot'] else ''
        rows.append([r['name'], fmt(None if mem is None else mem / 1048576.0, 0, ' MB'), fmt(None if d['pss_max'] is None else d['pss_max'] / 1024.0, 0, ' MB'),
                     fmt(d['charge_used_mah'], 1, ' mAh'), fmt(d['level_used'], 0, ' נק׳ אחוז'),
                     fmt(d['temp_start'], 1, ' °C'), fmt(d['temp_end'], 1, ' °C'),
                     NM if d['thermal_max'] is None else '%d (%s)' % (d['thermal_max'], THERMAL_NAMES.get(d['thermal_max'], '?')),
                     fmt_pct(slow), flag])
    L += table(['הרצה', 'זיכרון שיא (דיווח האפליקציה)', 'זיכרון שיא (דגימות מהטלפון)', 'סוללה שנצרכה (mAh)', 'סוללה שנצרכה (אחוזים)', 'טמפ׳ בהתחלה', 'טמפ׳ בסוף', 'מצב תרמי גבוה ביותר', 'פריימים איטיים', 'הערה'], rows) + ['']
    # 5. noise
    for r in runs:
        if dev[r['name']]['battery_rose']:
            L += ['הסוללה עלתה במהלך ההרצה (ייתכן שהטלפון היה בטעינה): `%s`.' % r['name'], '']
    L += ['## רעש מדידה (ייחוס מול חזרות)', '']
    base = spp.get(REF)
    rows = []
    for nm in ('ref-b', 'ref-c', 'ref-d'):
        r = by.get(nm)
        if r is None:
            rows.append([nm, NM, NM, NM, NM, NM])
            continue
        s = spp[nm]
        rel = None if s is None or not base else (s - base) / base
        ev = evaluate(r, ref, dev[nm], export.get('marks')) if ref else {}
        rows.append([nm, fmt(s, 2), NM if rel is None else '%+.1f%%' % (rel * 100), ev.get('missed', (NM,))[0], ev.get('false', (NM,))[0], ev.get('pairs', (NM,))[0]])
    L += table(['הרצה', 'שניות לתמונה', 'הפרש זמן מול %s' % REF, 'אבדו לזיהוי', 'שגויות (נק׳ מול הייחוס)', 'זוגות שהשתנו'], rows)
    L += ['', 'שינויים קטנים מהרעש הזה אינם הבדל אמיתי בין ההגדרות.', '']
    # 6. dup
    L += ['## סימולציית דילוג על כפולות (מחושבת על הייחוס, לא הורצה)', '']
    dup = export.get('dup')
    if not isinstance(dup, dict):
        L += ['%s (אין הרצת ייחוס).' % NM, '']
    else:
        rows = []
        for key, label in (('all', 'קבוצות של 2 ומעלה'), ('g3', 'קבוצות של 3 ומעלה')):
            x = dup.get(key) or {}
            ms = _num(x.get('savedMs'))
            big = _num(x.get('savedBigMs'))
            rows.append([label, fmt_int(x.get('groups')), fmt_int(x.get('skipped')), fmt(None if ms is None else ms / 1000.0, 1, ' שנ׳'),
                         fmt(None if big is None else big / 1000.0, 1, ' שנ׳'), fmt_int(x.get('differ')), fmt_int(x.get('worse')),
                         fmt_int(x.get('peopleLose')), fmt_int(x.get('peopleUnder3'))])
        L += table(['כלל', 'קבוצות', 'תמונות שדולגו', 'זמן שנחסך', 'מזה תמונה גדולה וזיהוי', 'קבוצות שהבחירה בהן שונה', 'מהן עיניים/חיוך גרועים', 'אנשים שמאבדים פנים', 'אנשים שיורדים מתחת ל-3'], rows) + ['']
    L += ['## סימון', '']
    mk = export.get('marks')
    if isinstance(mk, dict):
        L += table(['פנים שנויות במחלוקת', 'תשובות שניתנו', 'סומנו', 'לא סומנו', 'סימונים יתומים', 'פנים (תשובה)', 'לא פנים (תשובה)', 'לא בטוח (תשובה)', 'פנים אמיתיות', 'פנים אמיתיות בנות זיהוי'],
                   [[fmt_int(mk.get(k)) for k in ('disputed', 'asked', 'marked', 'unmarked', 'orphanMarks', 'mf', 'mn', 'mu', 'real', 'realEl')]]) + ['']
        um = _num(mk.get('unmarked'))
        if um is not None and um > 0:
            L += ['**%d פנים שנויות במחלוקת לא סומנו. לכן ספי ההחמצות והפנים השגויות מחושבים פעמיים, במקרה הטוב ובמקרה הגרוע (ההסבר בהערות למטה).**' % um, '']
        elif um is None:
            L += ['מספר הפנים שלא סומנו: %s.' % NM, '']
    else:
        L += ['סימוני הבעלים: %s.' % NM, '']
    # 7. thresholds
    L += ['## סף פתיחה מול הייחוס `%s`' % REF, '']
    rows = []
    for r in runs:
        if r['name'] == REF:
            rows.append([r['name'], 'ייחוס', '', '', '', '', '', ''])
            continue
        if ref is None:
            rows.append([r['name']] + [NM] * 6 + ['לא הוכרע (חסר מדד)'])
            continue
        ev = evaluate(r, ref, dev[r['name']], export.get('marks'))
        cell = lambda k: NM if ev[k][1] is None else (ev[k][0] if ev[k][1] == MORE else '%s %s' % (ev[k][0], 'עובר' if ev[k][1] else 'נכשל'))
        v = verdict(ev, more_errors(r, ref))
        if dev[r['name']]['hot']:
            v += ' (לחזור על ההרצה)'
        rows.append([r['name'], cell('missed'), cell('false'), cell('pairs'), cell('thermal'), cell('mem'), cell('slow'), v])
    L += table(['הרצה', 'אבדו לזיהוי: עד %g%%' % T_MISSED_PP, 'שגויות: עד +%g נק׳' % T_FALSE_PP, 'זוגות שהשתנו: עד %g%%' % (T_PAIRS * 100),
                'מצב תרמי: עד קל (1)', 'זיכרון: עד ×%g' % T_MEM, 'פריימים איטיים: לא גרוע מהייחוס', 'מסקנה'], rows) + ['']
    L += ['## הערות והגדרות', '',
          '- שניות לתמונה = זמן הקיר של ההרצה / מספר התמונות, תמיד, גם בהרצות של 2 או 3 ניתוחים במקביל (זמני התמונות חופפים שם). זמן צפוי ל-%d תמונות = שניות לתמונה × %d, חישוב מהמדגם בלבד.' % (EXTRAP_PHOTOS, EXTRAP_PHOTOS),
          '- אבדו לזיהוי (הסף) = מתוך הפנים האמיתיות שהן בנות זיהוי בהרצת הייחוס %s: כמה מהן ההרצה הזו לא מצאה, או מצאה אבל לא כבנות זיהוי (למשל כי בתמונה קטנה יותר הפנים קטנות מדי לזיהוי). המכנה נספר לכל הרצה בנפרד, בלי התמונות שבהן להרצה הייתה שגיאה. בייחוס עצמו זה 0, ולכן הסף הוא עד %g%% במוחלט. העמודה "הוחמצו בנות זיהוי / כל הפנים האמיתיות בנות הזיהוי" מוצגת לידו כמו קודם ואינה נכנסת לסף.' % (REF, T_MISSED_PP),
          '- פנים שנויות במחלוקת שלא קיבלו תשובה (לא נשאלו בגלל המגבלה של 300 תשובות, או שהתשובה הייתה "לא בטוח") לא ידועות. לכן כל סף כזה מחושב פעמיים. במקרה הטוב הן נחשבות כאילו ההרצה מצאה אותן כמו שצריך: הן לא נספרות כאבודות וגם לא כשגויות. במקרה הגרוע כל פנים כאלה שהייחוס מצא וההרצה לא מצאה (כבנות זיהוי) נוספות לאבודות, וכל פנים כאלה שההרצה מצאה כבנות זיהוי והייחוס לא מצא נוספות לשגויות. אם הסף עובר בשני המקרים: עובר. אם נכשל בשניהם: לא עובר. אם התוצאה שונה בין המקרים: %s, וצריך לסמן עוד פנים.' % MORE_TEXT,
          '- הוחמצו בנות זיהוי = (פנים בנות זיהוי באחת ההרצות שסומנו ידנית כפנים ולא נמצאו בהרצה הזו) / (כל הפנים האמיתיות בנות הזיהוי). העמודה "הוחמצו / כל הפנים האמיתיות" היא מספר הפנים האמיתיות שההרצה הזו לא מצאה, מחולק בכל הפנים שנחשבות אמיתיות, ובלי הסינון לבנות זיהוי. כאמיתיות נספרות פנים שכל ההרצות מצאו (מניחים שהן אמיתיות) ועוד פנים שנויות במחלוקת שסומנו ידנית כפנים. לכן פנים שגויות שכל ההרצות מוצאות, ופנים שכל ההרצות מחמיצות, בלתי נראות.',
          '- שגויות (נק׳) = (פנים בנות זיהוי שההרצה מצאה וסומנו "לא פנים" / כל הפנים בנות הזיהוי שההרצה מצאה) פחות אותו יחס בייחוס; במקרה הגרוע נוספות למונה הפנים שבלי תשובה שההרצה מצאה כבנות זיהוי והייחוס לא מצא. גם המקרה הגרוע אינו כולל פנים שגויות שכל ההרצות מוצאות, כי רק פנים שנויות במחלוקת נשאלו.',
          '- הרצה שהיו בה יותר שגיאות בתמונות מאשר בייחוס מקבלת את המסקנה %s: תמונה שנכשלה חוזרת מיד, ולכן הזמן שלה קצר מדי להשוואה.' % ERR_TEXT,
          '- מול %s ומול %s = שניות לתמונה של ההרצה חלקי שניות לתמונה של אותה הרצת ייחוס (מתחת ל-1 = מהירה יותר). עמודת %s מוצגת רק כשההרצה קיימת בייצוא.' % (REF, REF_B, REF_B),
          '- תמונה גדולה = הזמן הכולל שההרצה חיכתה לתמונה הגדולה לזיהוי, חלקי מספר התמונות שנותחו (גם תמונות שהמעבר המהיר הכריע, שלא ביקשו תמונה גדולה). ההרצה הראשונה שמבקשת גודל מסוים עשויה לשלם על פענוח שהרצות מאוחרות יותר מקבלות ממטמון של הגלריה, ולכן ההשוואה בעמודה הזו תלויה בסדר ההרצות.',
          '- זיכרון השיא תלוי גם הוא בסדר ההרצות (מה שנשאר בזיכרון מהרצה קודמת), ולכן הבדלים קטנים בו אינם הבדל בין ההגדרות.',
          '- זוגות שהשתנו = חלק מזוגות הפנים (בנות זיהוי בשתי ההרצות, שנמצאו בשתיהן ויש להן וקטור בשתיהן; מספר הזוגות שנבדקו מוצג בטבלת האנשים) שתשובת "אותו אדם / אדם אחר" שלהם השתנתה מול הייחוס. סף: 2% מוחלט.',
          '- מצב תרמי = הגבוה ביותר בדגימות שבין תחילת ההרצה לסופה (0 ללא, 1 קל, 2 בינוני, 3 חמור, 4 קריטי, 5 חירום, 6 כיבוי). סף: לא מעל 1.',
          '- זיכרון: שיא שדווח באפליקציה, יחס לייחוס, סף ×%g. העמודה השנייה לקוחה מדגימות הטלפון (מהטלפון) כל 10 שניות ולכן עשויה לפספס שיא קצר; היא אינה נכנסת לסף.' % T_MEM,
          '- פריימים איטיים = פריימים מעל 32 מילישניות / כל הפריימים של ההרצה; הסף: לא גרוע מהייחוס.',
          '- סוללה: ירידת מונה המטען (mAh) בין הדגימה הראשונה לאחרונה בהרצה, רק אם הטלפון מדווח עליו; ירידת האחוזים גסה (מספר שלם).',
          '- כל קובץ דגימות (מפגש דגימה אחד, בדרך כלל שלב אחד) מקבל טמפרטורת ייחוס משלו: הטמפרטורה הראשונה בקובץ. הרצה משויכת לקובץ שטווח הזמן שלו כולל את תחילת ההרצה; הרצה שלא התחילה בטווח של אף קובץ מקבלת `%s` בכל נתוני המכשיר.' % NM,
          '- הרצה שטמפרטורת ההתחלה שלה גבוהה מטמפרטורת הייחוס של הקובץ שלה ביותר מ-%g מעלות מסומנת "לחזור על ההרצה".' % HOT_DEG,
          '- אנשים שמוצגים, זוגות שהשתנו ודמיון וקטורים הם `%s` כשהקובץ הפרטי או מודל הפנים חסרים להרצה.' % NM,
          '- מסקנה "לא הוכרע (חסר מדד)" = לפחות סף אחד לא נמדד ואף סף לא נכשל; "%s" = כל הספים נמדדו, אף אחד לא נכשל, ולפחות אחד תלוי בפנים שבלי תשובה. הסף הוא הצעה פותחת, והבעלים מחליט.' % MORE_TEXT,
          '- הדוח מנתח את הייצוא כפי שהוא, בלי להוסיף מזהים של תמונות או אנשים.', '']
    return '\n'.join(L)


USAGE = 'usage: report.py <export.json> <out.md> <samples.csv> [<samples2.csv> ...]'


def main(argv):
    """Every input is checked and read before the output is opened, so a wrong argument order can never overwrite a samples file."""
    def refuse(why):
        print('%s\n%s' % (why, USAGE), file=sys.stderr)
        return 2
    if len(argv) < 4:
        return refuse('missing arguments')
    exp, out, csvs = argv[1], argv[2], argv[3:]
    if not exp.endswith('.json'):
        return refuse('the export must end in .json: %s' % exp)
    if not out.endswith('.md'):
        return refuse('the output must end in .md: %s' % out)
    bad = [p for p in csvs if not p.endswith('.csv')]
    if bad:
        return refuse('every samples file must end in .csv: %s' % ', '.join(bad))
    real = os.path.realpath
    if real(out) in {real(p) for p in [exp] + csvs}:
        return refuse('the output must not be one of the inputs: %s' % out)
    try:
        with open(exp) as f:
            export = json.load(f)
    except (OSError, ValueError) as e:
        return refuse('cannot read the export %s: %s' % (exp, e))
    sets = []
    for p in csvs:
        try:
            rows = load_samples(p)
        except OSError as e:
            return refuse('cannot read the samples file %s: %s' % (p, e))
        if not rows:
            return refuse('the samples file has no data rows: %s' % p)
        sets.append(rows)
    text = render(export, sets)
    with open(out, 'w', encoding='utf-8') as f:
        f.write(text)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
