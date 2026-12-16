/// Thousands separated by a comma: 5200 -> '5,200'.
String _grp(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// 'נותחו 1,768 מתוך 5,200 תמונות'.
String countLine(int done, int total) => 'נותחו ${_grp(done)} מתוך ${_grp(total)} תמונות';

/// Whole percent 0..100; 0 when total is 0.
int pct(int done, int total) => total <= 0 ? 0 : (done * 100 ~/ total).clamp(0, 100);

/// Time left from the wall times (ms) of the last photos (the last 30 at most are averaged). '' when fewer than 20 photos were analysed in this run, when nothing is left, or when the mean is not positive. Under a minute, about a minute, then minutes up to 120, then hours.
String etaLine(List<int> lastMs, int left, int doneThisRun) {
  if (doneThisRun < 20 || left <= 0 || lastMs.isEmpty) return '';
  final t = lastMs.length > 30 ? lastMs.sublist(lastMs.length - 30) : lastMs;
  final mean = t.fold<int>(0, (a, b) => a + b) / t.length;
  if (mean <= 0) return '';
  final s = mean * left / 1000;
  if (s < 60) return 'נשארה פחות מדקה';
  if (s < 90) return 'נשארה בערך דקה';
  if (s < 7200) return 'נשארו בערך ${(s / 60).round()} דקות';
  return 'נשארו בערך ${((s / 60).round() / 60).round()} שעות';
}
