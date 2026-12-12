#!/usr/bin/env python3
"""report.py <export.json> <samples.csv> <out.md>

Turns the benchmark export of the dev app and the adb samples of sample.sh into a Hebrew Markdown report.
A figure that is missing (null in the export, empty in the CSV, no sample inside a run) is printed as NM, never as 0.
Standard library only."""
import csv
import json
import sys

NM = 'לא נמדד'
REF = 'ref-a'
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
    return {
        'missed': _div(c.get('missedEl'), m.get('realEl')),
        'missed_all': _div(c.get('missed'), m.get('real')),
        'false': _div(c.get('falseEl'), c.get('foundEl')),
        'pairs': _num(pairs),
        'slow': _div(fr.get('over32'), fr.get('n')),
        'mem': _num(run.get('rssMax')) or None,
    }


def evaluate(run, ref, dev, marks=None):
    """Each threshold: (shown text, ok) with ok True / False / None (not measured). Against the reference run."""
    r, b = rates(run, marks), rates(ref, marks)
    out = {}

    def pp(key, limit):
        if r[key] is None or b[key] is None:
            return NM, None
        d = (r[key] - b[key]) * 100
        return '%+.1f נק׳' % d, d <= limit + EPS
    out['missed'] = pp('missed', T_MISSED_PP)
    out['false'] = pp('false', T_FALSE_PP)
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


def verdict(ev):
    oks = [v[1] for v in ev.values()]
    if any(o is False for o in oks):
        return 'לא עובר'
    if any(o is None for o in oks):
        return 'לא הוכרע (חסר מדד)'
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
    runs = export.get('runs') or []
    by = {r.get('name'): r for r in runs}
    ref = by.get(REF)
    t0 = first_temp(samples)
    dev = {r['name']: device(r, samples, t0) for r in runs}
    L = ['# דוח מדידת מהירות סריקה', '',
         'מספרים מצטברים בלבד. ערך שלא נמדד מסומן `%s` ואינו אפס. זמן צפוי ל-%d תמונות הוא חישוב מהמדגם (אקסטרפולציה), לא מדידה.' % (NM, EXTRAP_PHOTOS), '',
         'תמונות במדגם: %s. הרצות: %d. טמפרטורת ההתחלה הראשונה בקובץ הדגימות (טמפרטורת הייחוס לחימום): %s.' % (fmt_int(export.get('photos')), len(runs), fmt(t0, 1, ' °C')), '']
    if ref is None:
        L += ['**הרצת הייחוס `%s` חסרה בייצוא, ולכן כל ההשוואות לייחוס מסומנות `%s`.**' % (REF, NM), '']
    spp = {r['name']: sec_per_photo(r) for r in runs}
    # 1. time
    L += ['## זמנים', '']
    rows = []
    for r in runs:
        s = spp[r['name']]
        t = r.get('timing') or {}
        quick = _div(t.get('quickN'), t.get('n'))
        rows.append([r['name'], fmt(s, 2), fmt_time(_div(r.get('wallMs'), 1000)), fmt_time(None if s is None else s * EXTRAP_PHOTOS),
                     fmt_pct(quick), fmt_int(r.get('errors'))])
    L += table(['הרצה', 'שניות לתמונה', 'זמן כולל (דק׳:שנ׳)', 'צפוי ל-%d תמונות (הערכה)' % EXTRAP_PHOTOS, 'הוכרעו במעבר המהיר', 'שגיאות'], rows) + ['']
    # 2. faces
    L += ['## פנים מול הייחוס', '']
    rows = []
    for r in runs:
        c = r.get('cmp') if isinstance(r.get('cmp'), dict) else {}
        g = lambda k: fmt_int(c.get(k))
        rt = rates(r, export.get('marks'))
        rows.append([r['name'], g('found'), g('lost'), g('added'), g('missed'), g('falseN'),
                     g('foundEl'), g('lostEl'), g('addedEl'), g('missedEl'), g('falseEl'), fmt_pct(rt['missed_all']), fmt_pct(rt['missed'])])
    L += table(['הרצה', 'נמצאו', 'אבדו', 'נוספו', 'הוחמצו', 'שגויות',
                'נמצאו (בנות זיהוי)', 'אבדו (בנות זיהוי)', 'נוספו (בנות זיהוי)', 'הוחמצו (בנות זיהוי)', 'שגויות (בנות זיהוי)', 'הוחמצו / כל הפנים האמיתיות', 'הוחמצו בנות זיהוי / כל הפנים האמיתיות בנות הזיהוי'], rows) + ['']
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
    for nm in ('ref-b', 'ref-c'):
        r = by.get(nm)
        if r is None:
            rows.append([nm, NM, NM, NM, NM, NM])
            continue
        s = spp[nm]
        rel = None if s is None or not base else (s - base) / base
        ev = evaluate(r, ref, dev[nm], export.get('marks')) if ref else {}
        rows.append([nm, fmt(s, 2), NM if rel is None else '%+.1f%%' % (rel * 100), ev.get('missed', (NM,))[0], ev.get('false', (NM,))[0], ev.get('pairs', (NM,))[0]])
    L += table(['הרצה', 'שניות לתמונה', 'הפרש זמן מול %s' % REF, 'הוחמצו (נק׳ מול הייחוס)', 'שגויות (נק׳ מול הייחוס)', 'זוגות שהשתנו'], rows)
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
            L += ['**%d פנים שנויות במחלוקת לא סומנו, ולכן נתוני ההחמצות והפנים השגויות הם חסם תחתון.**' % um, '']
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
        cell = lambda k: '%s %s' % (ev[k][0], {True: 'עובר', False: 'נכשל', None: ''}[ev[k][1]]) if ev[k][1] is not None else NM
        v = verdict(ev)
        if dev[r['name']]['hot']:
            v += ' (לחזור על ההרצה)'
        rows.append([r['name'], cell('missed'), cell('false'), cell('pairs'), cell('thermal'), cell('mem'), cell('slow'), v])
    L += table(['הרצה', 'הוחמצו: עד +%g נק׳' % T_MISSED_PP, 'שגויות: עד +%g נק׳' % T_FALSE_PP, 'זוגות שהשתנו: עד %g%%' % (T_PAIRS * 100),
                'מצב תרמי: עד קל (1)', 'זיכרון: עד ×%g' % T_MEM, 'פריימים איטיים: לא גרוע מהייחוס', 'מסקנה'], rows) + ['']
    L += ['## הערות והגדרות', '',
          '- שניות לתמונה = זמן הקיר של ההרצה / מספר התמונות, תמיד, גם בהרצות של 2 או 3 ניתוחים במקביל (זמני התמונות חופפים שם). זמן צפוי ל-%d תמונות = שניות לתמונה × %d, חישוב מהמדגם בלבד.' % (EXTRAP_PHOTOS, EXTRAP_PHOTOS),
          '- הוחמצו (נק׳) = (פנים בנות זיהוי באחת ההרצות שסומנו ידנית כפנים ולא נמצאו בהרצה הזו) / (כל הפנים האמיתיות בנות הזיהוי), פחות אותו יחס בייחוס, בנקודות אחוז. העמודה "הוחמצו / כל הפנים האמיתיות" היא מספר הפנים האמיתיות שההרצה הזו לא מצאה, מחולק בכל הפנים שנחשבות אמיתיות, ובלי הסינון לבנות זיהוי. כאמיתיות נספרות פנים שכל ההרצות מצאו (מניחים שהן אמיתיות) ועוד פנים שנויות במחלוקת שסומנו ידנית כפנים. לכן פנים שגויות שכל ההרצות מוצאות, ופנים שכל ההרצות מחמיצות, בלתי נראות.',
          '- שגויות (נק׳) = (פנים בנות זיהוי שההרצה מצאה וסומנו "לא פנים" / כל הפנים בנות הזיהוי שההרצה מצאה) פחות אותו יחס בייחוס. זה חסם תחתון, כי רק פנים שנויות במחלוקת נשאלו.',
          '- זוגות שהשתנו = חלק מזוגות הפנים (בנות זיהוי בשתי ההרצות, שנמצאו בשתיהן ויש להן וקטור בשתיהן; מספר הזוגות שנבדקו מוצג בטבלת האנשים) שתשובת "אותו אדם / אדם אחר" שלהם השתנתה מול הייחוס. סף: 2% מוחלט.',
          '- מצב תרמי = הגבוה ביותר בדגימות שבין תחילת ההרצה לסופה (0 ללא, 1 קל, 2 בינוני, 3 חמור, 4 קריטי, 5 חירום, 6 כיבוי). סף: לא מעל 1.',
          '- זיכרון: שיא שדווח באפליקציה, יחס לייחוס, סף ×%g. העמודה השנייה לקוחה מדגימות הטלפון (מהטלפון) כל 10 שניות ולכן עשויה לפספס שיא קצר; היא אינה נכנסת לסף.' % T_MEM,
          '- פריימים איטיים = פריימים מעל 32 מילישניות / כל הפריימים של ההרצה; הסף: לא גרוע מהייחוס.',
          '- סוללה: ירידת מונה המטען (mAh) בין הדגימה הראשונה לאחרונה בהרצה, רק אם הטלפון מדווח עליו; ירידת האחוזים גסה (מספר שלם).',
          '- הרצה שטמפרטורת ההתחלה שלה גבוהה מהטמפרטורה ההתחלתית של הדגימה הראשונה ביותר מ-%g מעלות מסומנת "לחזור על ההרצה".' % HOT_DEG,
          '- אנשים שמוצגים, זוגות שהשתנו ודמיון וקטורים הם `%s` כשהקובץ הפרטי או מודל הפנים חסרים להרצה.' % NM,
          '- מסקנה "לא הוכרע" = לפחות סף אחד לא נמדד ואף סף לא נכשל. הסף הוא הצעה פותחת, והבעלים מחליט.',
          '- הדוח מנתח את הייצוא כפי שהוא, בלי להוסיף מזהים של תמונות או אנשים.', '']
    return '\n'.join(L)


def main(argv):
    if len(argv) != 4:
        print('usage: report.py <export.json> <samples.csv> <out.md>', file=sys.stderr)
        return 2
    with open(argv[1]) as f:
        export = json.load(f)
    text = render(export, load_samples(argv[2]))
    with open(argv[3], 'w') as f:
        f.write(text)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
