import 'dart:math' as math;
import 'package:flutter/material.dart';

// ---- Design system. One palette, one type scale, one motion language.
// Motion: short (150-450ms), ease-out, translate+fade only, one playful loop on the hero. Everything is skipped when the OS asks for reduced motion.
const Color kCream = Color(0xFFFFF7F1);
const Color kInk = Color(0xFF231F3B);
const Color kMuted = Color(0xFF7A748F);
const Color kPink = Color(0xFFFF4F8B);
const Color kCoral = Color(0xFFFF8A5B);
const Color kSun = Color(0xFFFFC93C);
const Color kMint = Color(0xFF2FCB8E);
const Color kLilac = Color(0xFFEDE7FF);
const LinearGradient kBrand = LinearGradient(colors: [kPink, kCoral], begin: Alignment.topRight, end: Alignment.bottomLeft);
const Curve kOut = Curves.easeOutCubic;

TextStyle tx(double size, {int w = 500, Color color = kInk, double h = 1.3}) =>
    TextStyle(fontFamily: 'Heebo', fontSize: size, color: color, height: h, fontWeight: _fw(w), fontVariations: [FontVariation('wght', w.toDouble())]);

FontWeight _fw(int w) => FontWeight.values[((w / 100).round() - 1).clamp(0, 8)];

ThemeData buildTheme() {
  final cs = ColorScheme.fromSeed(seedColor: kPink, primary: kPink, secondary: kSun, surface: Colors.white, brightness: Brightness.light);
  return ThemeData(
    useMaterial3: true, colorScheme: cs, fontFamily: 'Heebo', scaffoldBackgroundColor: kCream,
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: Colors.white, showDragHandle: true, shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28)))),
    dialogTheme: DialogThemeData(backgroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
    inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: kLilac.withOpacity(0.5), border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none)),
    switchTheme: SwitchThemeData(thumbColor: WidgetStateProperty.all(Colors.white), trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? kPink : const Color(0xFFD9D4E6)), trackOutlineColor: WidgetStateProperty.all(Colors.transparent)),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: kPink, linearTrackColor: kLilac),
  );
}

bool reduceMotion(BuildContext c) => MediaQuery.maybeOf(c)?.disableAnimations ?? false;

/// Fade + small slide-up on first build. [i] staggers siblings (max 8 steps, 55ms each).
class Reveal extends StatefulWidget {
  final Widget child; final int i; final double dy;
  const Reveal({super.key, required this.child, this.i = 0, this.dy = 0.05});
  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  @override
  void initState() { super.initState(); Future.delayed(Duration(milliseconds: 55 * widget.i.clamp(0, 8)), () { if (mounted) c.forward(); }); }
  @override
  void didChangeDependencies() { super.didChangeDependencies(); if (reduceMotion(context)) c.value = 1; }
  @override
  void dispose() { c.dispose(); return super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final a = CurvedAnimation(parent: c, curve: kOut);
    return FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: Offset(0, widget.dy), end: Offset.zero).animate(a), child: widget.child));
  }
}

/// Scales to 0.97 while pressed. No ripples, no bounce.
class Pressable extends StatefulWidget {
  final Widget child; final VoidCallback? onTap;
  const Pressable({super.key, required this.child, this.onTap});
  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool down = false;
  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null ? null : (_) => setState(() => down = true),
        onTapCancel: () => setState(() => down = false),
        onTapUp: (_) => setState(() => down = false),
        onTap: widget.onTap,
        child: AnimatedScale(scale: down ? 0.97 : 1, duration: const Duration(milliseconds: 110), curve: kOut, child: widget.child),
      );
}

class BrandButton extends StatelessWidget {
  final String label; final IconData? icon; final VoidCallback? onTap; final bool ghost;
  const BrandButton(this.label, {super.key, this.icon, this.onTap, this.ghost = false});
  @override
  Widget build(BuildContext context) {
    final on = onTap != null;
    return Pressable(onTap: onTap, child: AnimatedContainer(
      duration: const Duration(milliseconds: 200), curve: kOut, height: 54, padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        gradient: ghost ? null : (on ? kBrand : null), color: ghost ? Colors.white : (on ? null : const Color(0xFFE4DFEE)), borderRadius: BorderRadius.circular(18),
        border: ghost ? Border.all(color: const Color(0xFFE4DFEE), width: 1.5) : null,
        boxShadow: on && !ghost ? [BoxShadow(color: kPink.withOpacity(0.32), blurRadius: 18, offset: const Offset(0, 8))] : null),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 18, color: ghost ? kInk : Colors.white), const SizedBox(width: 8)],
        Flexible(child: Text(label, style: tx(15, w: 700, color: ghost ? kInk : (on ? Colors.white : kMuted)), overflow: TextOverflow.ellipsis)),
      ])));
  }
}

class SoftCard extends StatelessWidget {
  final Widget child; final EdgeInsetsGeometry padding; final Color color; final double radius;
  const SoftCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.color = Colors.white, this.radius = 24});
  @override
  Widget build(BuildContext context) => Container(padding: padding, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius), boxShadow: [BoxShadow(color: kInk.withOpacity(0.07), blurRadius: 26, offset: const Offset(0, 10))]), child: child);
}

/// Soft drifting color blobs behind everything.
class Blobs extends StatefulWidget { const Blobs({super.key}); @override State<Blobs> createState() => _BlobsState(); }

class _BlobsState extends State<Blobs> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(seconds: 18))..repeat();
  @override
  void dispose() { c.dispose(); return super.dispose(); }
  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context)) c.stop();
    return IgnorePointer(child: AnimatedBuilder(animation: c, builder: (_, __) => CustomPaint(size: Size.infinite, painter: _BlobPainter(c.value))));
  }
}

class _BlobPainter extends CustomPainter {
  final double t; _BlobPainter(this.t);
  @override
  void paint(Canvas canvas, Size s) {
    void blob(Color col, double fx, double fy, double r, double ph) {
      final a = 2 * math.pi * (t + ph);
      final o = Offset(s.width * fx + math.cos(a) * 18, s.height * fy + math.sin(a) * 18);
      canvas.drawCircle(o, r, Paint()..shader = RadialGradient(colors: [col.withOpacity(0.30), col.withOpacity(0)]).createShader(Rect.fromCircle(center: o, radius: r)));
    }
    blob(kPink, 0.95, 0.04, s.width * 0.7, 0);
    blob(kSun, 0.05, 0.38, s.width * 0.55, 0.33);
    blob(const Color(0xFFB9A5FF), 0.9, 0.85, s.width * 0.65, 0.66);
  }
  @override
  bool shouldRepaint(covariant _BlobPainter old) => old.t != t;
}

class RingPainter extends CustomPainter {
  final double v; final double stroke; final Color track;
  RingPainter(this.v, {this.stroke = 12, this.track = kLilac});
  @override
  void paint(Canvas c, Size s) {
    final r = Rect.fromLTWH(stroke / 2, stroke / 2, s.width - stroke, s.height - stroke);
    c.drawArc(r, 0, 2 * math.pi, false, Paint()..style = PaintingStyle.stroke..strokeWidth = stroke..color = track);
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = stroke..strokeCap = StrokeCap.round
      ..shader = const SweepGradient(colors: [kPink, kCoral, kSun, kPink], transform: GradientRotation(-math.pi / 2)).createShader(r);
    c.drawArc(r, -math.pi / 2, 2 * math.pi * v.clamp(0.0, 1.0), false, p);
  }
  @override
  bool shouldRepaint(covariant RingPainter old) => old.v != v;
}

class ProgressRing extends StatelessWidget {
  final double value; final double size; final Widget child;
  const ProgressRing({super.key, required this.value, required this.size, required this.child});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: value), duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 500), curve: kOut,
        builder: (_, v, __) => SizedBox(width: size, height: size, child: CustomPaint(painter: RingPainter(v), child: Center(child: child))));
}

Color scoreColor(num s) => s >= 85 ? kMint : (s >= 70 ? kSun : kCoral);

class ScoreBadge extends StatelessWidget {
  final num score; final double size;
  const ScoreBadge(this.score, {super.key, this.size = 44});
  @override
  Widget build(BuildContext context) => Container(
        width: size, height: size, alignment: Alignment.center,
        decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: scoreColor(score), width: 3.5), boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.18), blurRadius: 8, offset: const Offset(0, 3))]),
        child: Text('${score.round()}', style: tx(size * 0.38, w: 800)));
}

class NavItem { final IconData icon; final String label; final int badge; const NavItem(this.icon, this.label, {this.badge = 0}); }

/// Floating pill navigation. The selected item expands to show its label.
class FloatingNav extends StatelessWidget {
  final int index; final List<NavItem> items; final ValueChanged<int> onTap;
  const FloatingNav({super.key, required this.index, required this.items, required this.onTap});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Container(height: 66, padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(26), boxShadow: [BoxShadow(color: kInk.withOpacity(0.14), blurRadius: 30, offset: const Offset(0, 10))]),
          child: Row(children: [for (int i = 0; i < items.length; i++) Expanded(flex: i == index ? 21 : 10, child: _navCell(i))])));

  Widget _navCell(int i) {
    final sel = i == index; final it = items[i];
    return Pressable(onTap: () => onTap(i), child: AnimatedContainer(
      duration: const Duration(milliseconds: 260), curve: kOut, margin: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(gradient: sel ? kBrand : null, borderRadius: BorderRadius.circular(20)),
      child: Center(child: Row(mainAxisSize: MainAxisSize.min, children: [
        Badge(isLabelVisible: it.badge > 0, label: Text('${it.badge}'), backgroundColor: sel ? Colors.white : kPink, textColor: sel ? kPink : Colors.white, child: Icon(it.icon, size: 22, color: sel ? Colors.white : kMuted)),
        if (sel) ...[const SizedBox(width: 6), Flexible(child: Text(it.label, style: tx(13, w: 700, color: Colors.white), overflow: TextOverflow.clip, maxLines: 1))],
      ]))));
  }
}

class CountUp extends StatelessWidget {
  final int value; final TextStyle style;
  const CountUp(this.value, {super.key, required this.style});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: value.toDouble()), duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 700), curve: kOut,
        builder: (_, v, __) => Text('${v.round()}', style: style));
}

class GradientText extends StatelessWidget {
  final String text; final TextStyle style;
  const GradientText(this.text, {super.key, required this.style});
  @override
  Widget build(BuildContext context) => ShaderMask(shaderCallback: (r) => kBrand.createShader(r), child: Text(text, style: style.copyWith(color: Colors.white)));
}

/// Gentle vertical float, used once on the login hero.
class Floaty extends StatefulWidget {
  final Widget child; final double phase; final double amp;
  const Floaty({super.key, required this.child, this.phase = 0, this.amp = 7});
  @override
  State<Floaty> createState() => _FloatyState();
}

class _FloatyState extends State<Floaty> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(seconds: 5))..repeat();
  @override
  void dispose() { c.dispose(); return super.dispose(); }
  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context)) { c.stop(); return widget.child; }
    return AnimatedBuilder(animation: c, builder: (_, ch) => Transform.translate(offset: Offset(0, math.sin(2 * math.pi * (c.value + widget.phase)) * widget.amp), child: ch), child: widget.child);
  }
}

/// Pulsing emoji for the progress ring.
class Pulse extends StatefulWidget { final Widget child; const Pulse({super.key, required this.child}); @override State<Pulse> createState() => _PulseState(); }

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);
  @override
  void dispose() { c.dispose(); return super.dispose(); }
  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context)) { c.stop(); return widget.child; }
    return ScaleTransition(scale: Tween(begin: 1.0, end: 1.08).animate(CurvedAnimation(parent: c, curve: Curves.easeInOut)), child: widget.child);
  }
}

class Pill extends StatelessWidget {
  final String label; final bool selected; final VoidCallback onTap;
  const Pill(this.label, {super.key, required this.selected, required this.onTap});
  @override
  Widget build(BuildContext context) => Pressable(onTap: onTap, child: AnimatedContainer(
        duration: const Duration(milliseconds: 200), curve: kOut, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(color: selected ? kInk : Colors.white, borderRadius: BorderRadius.circular(40), border: Border.all(color: selected ? kInk : const Color(0xFFE4DFEE))),
        child: Text(label, style: tx(14, w: 600, color: selected ? Colors.white : kInk))));
}
