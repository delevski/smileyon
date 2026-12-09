import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';

// ---- Design system "live album": photos first, dark ink and cream surfaces, sun-yellow accents, Fredoka for display, Heebo for body.
// Motion: press 110ms, component state 220ms, content entry 450ms (55ms stagger, max 8 steps), stage/tab 400ms, Ken Burns 9-14s.
// Every animation honours reduceMotion(): it jumps to its end state and loops never start.
const Color kSun = Color(0xFFFFD21F);
const Color kSun2 = Color(0xFFFFE77A);
const Color kSunDeep = Color(0xFFF2B600);
const Color kInk = Color(0xFF1B1915);
const Color kCream = Color(0xFFFFF8E6);
const Color kPaper = Color(0xFFFFFFFF);
const Color kMut = Color(0xFF655F53);
const Color kBad = Color(0xFFD8452B);
const Color kOk = Color(0xFF0E7C57);
const Curve kOut = Cubic(.22, 1, .36, 1);
const Curve kSpring = Cubic(.34, 1.56, .64, 1);

FontWeight _fw(int w) => FontWeight.values[((w / 100).round() - 1).clamp(0, 8)];

/// Body text (Heebo). A null [color] inherits from the surrounding DefaultTextStyle, so text follows the surface.
TextStyle tx(double size, {int w = 500, Color? color, double h = 1.3}) =>
    TextStyle(fontFamily: 'Heebo', fontSize: size, color: color, height: h, fontWeight: _fw(w), fontVariations: [FontVariation('wght', w.toDouble())]);

/// Display text (Fredoka): headings, big numerals, buttons.
TextStyle dx(double size, {int w = 600, Color? color, double h = 1.05}) =>
    TextStyle(fontFamily: 'Fredoka', fontFamilyFallback: const ['Heebo'], fontSize: size, color: color, height: h, fontWeight: _fw(w), letterSpacing: size >= 40 ? -size * 0.03 : 0, fontVariations: [FontVariation('wght', w.clamp(300, 700).toDouble())]);

ThemeData buildTheme() {
  const cs = ColorScheme(brightness: Brightness.light, primary: kInk, onPrimary: kSun, secondary: kSun, onSecondary: kInk, tertiary: kSunDeep, onTertiary: kInk, error: kBad, onError: kPaper, surface: kPaper, onSurface: kInk, onSurfaceVariant: kMut, outline: Color(0x331B1915), surfaceTint: Colors.transparent);
  final base = ThemeData(useMaterial3: true, colorScheme: cs);
  final pill = RoundedRectangleBorder(borderRadius: BorderRadius.circular(99));
  return base.copyWith(
    scaffoldBackgroundColor: kCream, splashFactory: NoSplash.splashFactory, highlightColor: Colors.transparent,
    textTheme: base.textTheme.apply(fontFamily: 'Heebo', bodyColor: kInk, displayColor: kInk),
    iconTheme: const IconThemeData(color: kInk),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: kCream, surfaceTintColor: Colors.transparent, showDragHandle: true, dragHandleColor: Color(0x401B1915), shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28)))),
    dialogTheme: DialogThemeData(backgroundColor: kCream, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
    inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: kPaper, labelStyle: tx(14, color: kMut), floatingLabelStyle: tx(13, w: 600, color: kInk),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none), focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: kInk, width: 1.5))),
    switchTheme: SwitchThemeData(thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? kInk : kPaper), trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? kSun : kMut.withValues(alpha: 0.45)), trackOutlineColor: WidgetStateProperty.all(Colors.transparent)),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: kSun, linearTrackColor: kInk.withValues(alpha: 0.12), circularTrackColor: Colors.transparent),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: kInk, shape: pill, textStyle: tx(14, w: 700))),
    segmentedButtonTheme: SegmentedButtonThemeData(style: ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? kSun : kPaper), foregroundColor: WidgetStateProperty.all(kInk), iconColor: WidgetStateProperty.all(kInk),
      side: WidgetStateProperty.all(BorderSide(color: kInk.withValues(alpha: 0.14))), textStyle: WidgetStateProperty.all(tx(14, w: 600)))),
  );
}

bool reduceMotion(BuildContext c) => MediaQuery.maybeOf(c)?.disableAnimations ?? false;

class _SurfaceScope extends InheritedWidget {
  final bool dark;
  const _SurfaceScope({required this.dark, required super.child});
  @override
  bool updateShouldNotify(_SurfaceScope old) => old.dark != dark;
}

/// Dark (ink, white text) or light (cream, ink text) surface. The background cross-fades when [dark] flips.
class Surface extends StatelessWidget {
  final bool dark; final Widget child;
  const Surface({super.key, required this.dark, required this.child});
  static bool darkOf(BuildContext c) => c.dependOnInheritedWidgetOfExactType<_SurfaceScope>()?.dark ?? false;
  @override
  Widget build(BuildContext context) => AnimatedContainer(duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 300), curve: kOut, color: dark ? kInk : kCream, child: SurfaceTone(dark: dark, child: child));
}

/// A surface's foreground only (text, icons, progress track), no background. Each page carries its own, so a page animating out keeps the colours it was built for while the shell's background cross-fades.
class SurfaceTone extends StatelessWidget {
  final bool dark; final Widget child;
  const SurfaceTone({super.key, required this.dark, required this.child});
  @override
  Widget build(BuildContext context) {
    final fg = dark ? kPaper : kInk;
    return _SurfaceScope(dark: dark, child: DefaultTextStyle.merge(style: tx(15, color: fg), child: IconTheme.merge(data: IconThemeData(color: fg),
        child: ProgressIndicatorTheme(data: ProgressIndicatorTheme.of(context).copyWith(linearTrackColor: dark ? kPaper.withValues(alpha: 0.18) : kInk.withValues(alpha: 0.12)), child: child))));
  }
}

/// Foreground colour of the surrounding surface.
Color fgOf(BuildContext c) => Surface.darkOf(c) ? kPaper : kInk;

/// Fade + small slide-up on first build. [i] staggers siblings (max 8 steps, 55ms each).
class Reveal extends StatefulWidget {
  final Widget child; final int i; final double dy;
  const Reveal({super.key, required this.child, this.i = 0, this.dy = 0.05});
  @override
  State<Reveal> createState() => _RevealState();
}

/// Stagger without timers: one controller of 450ms plus the delay, run from the first frame, with the motion in an [Interval] after the delay.
(AnimationController, Curve) _staggered(TickerProvider v, int i, int ms) { final d = 55 * i.clamp(0, 8); return (AnimationController(vsync: v, duration: Duration(milliseconds: ms + d)), Interval(d / (ms + d), 1, curve: kOut)); }

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final (AnimationController, Curve) s = _staggered(this, widget.i, 450); AnimationController get c => s.$1;
  bool started = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) { c.value = 1; started = true; return; }
    if (!started) { started = true; c.forward(); }
  }
  @override
  void dispose() { c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final a = CurvedAnimation(parent: c, curve: s.$2);
    return FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: Offset(0, widget.dy), end: Offset.zero).animate(a), child: widget.child));
  }
}

/// Text that slides up out of a clip, like a line being revealed. [i] staggers like [Reveal].
class Rise extends StatefulWidget {
  final String text; final TextStyle style; final int i; final TextAlign? align;
  const Rise(this.text, {super.key, required this.style, this.i = 0, this.align});
  @override
  State<Rise> createState() => _RiseState();
}

class _RiseState extends State<Rise> with SingleTickerProviderStateMixin {
  late final (AnimationController, Curve) s = _staggered(this, widget.i, 500); AnimationController get c => s.$1;
  bool started = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) { c.value = 1; started = true; return; }
    if (!started) { started = true; c.forward(); }
  }
  @override
  void dispose() { c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => ClipRect(child: SlideTransition(position: Tween(begin: const Offset(0, 1.05), end: Offset.zero).animate(CurvedAnimation(parent: c, curve: s.$2)), child: Text(widget.text, style: widget.style, textAlign: widget.align)));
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
        child: AnimatedScale(scale: down ? 0.97 : 1, duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 110), curve: kOut, child: widget.child),
      );
}

/// Pill button. Primary: sun yellow with ink text. [ghost]: outline in the surface's foreground colour. Disabled (no [onTap]): 40% opacity.
class BrandButton extends StatelessWidget {
  final String label; final IconData? icon; final VoidCallback? onTap; final bool ghost;
  const BrandButton(this.label, {super.key, this.icon, this.onTap, this.ghost = false});
  @override
  Widget build(BuildContext context) {
    final fg = ghost ? fgOf(context) : kInk; final d = reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 220);
    return Semantics(button: true, enabled: onTap != null, child: Pressable(onTap: onTap, child: AnimatedOpacity(opacity: onTap != null ? 1 : 0.4, duration: d, curve: kOut, child: AnimatedContainer(
      duration: d, curve: kOut, height: 54, padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(color: ghost ? Colors.transparent : kSun, borderRadius: BorderRadius.circular(99), border: ghost ? Border.all(color: fg.withValues(alpha: 0.32), width: 1.5) : null),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 19, color: fg), const SizedBox(width: 8)],
        Flexible(child: Text(label, maxLines: 1, style: dx(16, w: 600, color: fg), overflow: TextOverflow.ellipsis)),
      ])))));
  }
}

/// Selection chip. Selected: sun yellow with ink text. [glass]: frosted chip for use on top of a photo.
class Pill extends StatelessWidget {
  final String label; final bool selected; final VoidCallback onTap; final bool glass;
  const Pill(this.label, {super.key, required this.selected, required this.onTap, this.glass = false});
  @override
  Widget build(BuildContext context) {
    final dark = Surface.darkOf(context) || glass; final fg = selected ? kInk : (dark ? kPaper : kInk);
    final bg = selected ? kSun : (glass ? kPaper.withValues(alpha: 0.14) : (dark ? kPaper.withValues(alpha: 0.08) : kPaper));
    final line = selected ? kSun : (dark ? kPaper.withValues(alpha: 0.2) : kInk.withValues(alpha: 0.12));
    Widget chip = AnimatedContainer(duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 220), curve: kOut, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99), border: Border.all(color: line)),
        child: Text(label, style: tx(14, w: selected ? 700 : 600, color: fg)));
    if (glass) chip = ClipRRect(borderRadius: BorderRadius.circular(99), child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10), child: chip));
    return Pressable(onTap: onTap, child: chip);
  }
}

Color scoreColor(num s) => s >= 85 ? kOk : (s >= 70 ? kSunDeep : kBad);

/// Score as a yellow pill with an ink Fredoka number. Pops in with the spring curve.
class ScoreBadge extends StatelessWidget {
  final num score;
  const ScoreBadge(this.score, {super.key});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: reduceMotion(context) ? 1 : 0, end: 1), duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 420), curve: kSpring,
        builder: (_, v, ch) => Transform.scale(scale: v, child: ch),
        child: Container(padding: const EdgeInsets.fromLTRB(9, 5, 9, 4), decoration: BoxDecoration(color: kSun, borderRadius: BorderRadius.circular(99)), child: Text('${score.round()}', style: dx(14, w: 600, color: kInk, h: 1))));
}

class NavItem { final IconData icon; final String label; final int badge; const NavItem(this.icon, this.label, {this.badge = 0}); }

/// Floating pill navigation. Over a [dark] surface it is frosted glass; over a light one it turns solid ink, because glass over cream reads as muddy grey-brown.
/// Item [primary] is drawn as the yellow button; the selected item turns sun yellow.
class GlassNav extends StatelessWidget {
  final int index; final List<NavItem> items; final ValueChanged<int> onTap; final int primary; final bool dark;
  const GlassNav({super.key, required this.index, required this.items, required this.onTap, this.primary = 2, this.dark = true});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        child: ClipRRect(borderRadius: BorderRadius.circular(99), child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18), child: AnimatedContainer(
          key: const ValueKey('nav-bg'), duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 300), curve: kOut, height: 62, padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: dark ? Color.alphaBlend(kPaper.withValues(alpha: 0.14), kInk.withValues(alpha: 0.78)) : kInk, borderRadius: BorderRadius.circular(99), border: Border.all(color: kPaper.withValues(alpha: dark ? 0.2 : 0))),
          child: Row(children: [for (int i = 0; i < items.length; i++) i == primary ? _primary(context, i) : Expanded(child: _cell(context, i))])))));

  Widget _badge(NavItem it, Widget icon) => Badge(isLabelVisible: it.badge > 0, label: Text('${it.badge}', style: dx(11, w: 600, color: kInk)), backgroundColor: kSun, textColor: kInk, child: icon);

  Widget _cell(BuildContext c, int i) {
    final sel = i == index; final it = items[i]; final col = sel ? kSun : kPaper.withValues(alpha: 0.7); final d = reduceMotion(c) ? Duration.zero : const Duration(milliseconds: 220);
    return Semantics(button: true, selected: sel, label: it.label, excludeSemantics: true, child: Pressable(onTap: () => onTap(i), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      _badge(it, TweenAnimationBuilder<Color?>(tween: ColorTween(end: col), duration: d, curve: kOut, builder: (_, v, __) => Icon(it.icon, size: 22, color: v))),
      const SizedBox(height: 3),
      AnimatedDefaultTextStyle(duration: d, curve: kOut, style: tx(11.5, w: sel ? 700 : 600, color: col, h: 1), child: Text(it.label, maxLines: 1, overflow: TextOverflow.clip)),
    ])));
  }

  Widget _primary(BuildContext c, int i) {
    final sel = i == index; final it = items[i];
    return Semantics(button: true, selected: sel, label: it.label, excludeSemantics: true, child: Pressable(onTap: () => onTap(i), child: AnimatedContainer(
      duration: reduceMotion(c) ? Duration.zero : const Duration(milliseconds: 220), curve: kOut, height: 50, padding: const EdgeInsets.symmetric(horizontal: 18), margin: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(color: kSun, borderRadius: BorderRadius.circular(99), boxShadow: [BoxShadow(color: kSun.withValues(alpha: sel ? 0.28 : 0), spreadRadius: sel ? 5 : 0)]),
      child: Row(mainAxisSize: MainAxisSize.min, children: [_badge(it, Icon(it.icon, size: 20, color: kInk)), const SizedBox(width: 7), Text(it.label, style: dx(15, w: 600, color: kInk, h: 1))]))));
  }
}

/// Story-style progress: bars before [active] are full, [active] is filled to [value], later bars are empty.
class StoryBars extends StatelessWidget {
  final int count; final int active; final double value;
  const StoryBars({super.key, required this.count, required this.active, required this.value});
  @override
  Widget build(BuildContext context) {
    final track = Surface.darkOf(context) ? kPaper.withValues(alpha: 0.35) : kInk.withValues(alpha: 0.15);
    return Row(children: [
      for (int i = 0; i < count; i++) ...[
        if (i > 0) const SizedBox(width: 4),
        Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(9), child: Container(height: 3, color: track, alignment: AlignmentDirectional.centerStart,
            child: FractionallySizedBox(widthFactor: i < active ? 1.0 : (i == active ? value.clamp(0.0, 1.0) : 0.0), heightFactor: 1, child: const ColoredBox(color: kSun))))),
      ],
    ]);
  }
}

/// Slow camera move over a photo: scale 1.02 to 1.18 with a 3% drift, back and forth. Stops when not [active].
/// Under reduced motion it never starts and holds the first frame (scale 1.02, no drift).
class KenBurns extends StatefulWidget {
  final Widget child; final Duration period; final bool active;
  const KenBurns({super.key, required this.child, this.period = const Duration(seconds: 11), this.active = true});
  @override
  State<KenBurns> createState() => _KenBurnsState();
}

class _KenBurnsState extends State<KenBurns> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: widget.period);
  void _sync() { final run = widget.active && !reduceMotion(context); if (run && !c.isAnimating) { c.repeat(reverse: true); } else if (!run && c.isAnimating) { c.stop(); } }
  @override
  void didChangeDependencies() { super.didChangeDependencies(); _sync(); }
  @override
  void didUpdateWidget(KenBurns old) { super.didUpdateWidget(old); if (old.period != widget.period) c.duration = widget.period; _sync(); }
  @override
  void dispose() { c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final a = CurvedAnimation(parent: c, curve: Curves.easeInOut);
    return ClipRect(child: AnimatedBuilder(animation: a, child: widget.child, builder: (_, ch) => Transform.scale(scale: 1.02 + 0.16 * a.value, child: FractionalTranslation(translation: Offset(0.03 * a.value, -0.015 * a.value), child: ch))));
  }
}

/// Bottom-up ink gradient for text on photos: transparent down to [from] (fraction of the height from the top), then darkening to 94% ink at the bottom.
class Scrim extends StatelessWidget {
  final double from;
  const Scrim({super.key, this.from = 0.4});
  @override
  Widget build(BuildContext context) => IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [kInk.withValues(alpha: 0), kInk.withValues(alpha: 0.94)], stops: [from.clamp(0.0, 0.99), 1])), child: const SizedBox.expand()));
}

/// Number that runs up to [value].
class CountUp extends StatelessWidget {
  final int value; final TextStyle style;
  const CountUp(this.value, {super.key, required this.style});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: value.toDouble()), duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 700), curve: kOut,
        builder: (_, v, __) => Text('${v.round()}', style: style));
}

/// "smiley" + "ON" in a pill, always left to right. Ink pill with yellow text; on a dark surface the pill turns yellow with ink text so it stays visible.
class Wordmark extends StatelessWidget {
  final double size;
  const Wordmark({super.key, this.size = 20});
  @override
  Widget build(BuildContext context) {
    final dark = Surface.darkOf(context);
    return Semantics(label: 'SmileyON', excludeSemantics: true, child: Directionality(textDirection: TextDirection.ltr, child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
      Text('smiley', style: dx(size, w: 600, h: 1)),
      SizedBox(width: size * 0.15),
      Container(padding: EdgeInsets.fromLTRB(size * 0.38, size * 0.16, size * 0.38, size * 0.14), decoration: BoxDecoration(color: dark ? kSun : kInk, borderRadius: BorderRadius.circular(99)),
          child: Text('ON', style: dx(size * 0.68, w: 600, color: dark ? kInk : kSun, h: 1))),
    ])));
  }
}

/// Empty-state art: a line icon inside a circle outline. No emoji.
class EmptyArt extends StatelessWidget {
  final IconData icon;
  const EmptyArt(this.icon, {super.key});
  @override
  Widget build(BuildContext context) {
    final fg = fgOf(context);
    return Container(width: 104, height: 104, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: fg.withValues(alpha: 0.22), width: 1.5)),
        child: Container(width: 72, height: 72, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: kSun, width: 1.5)), child: Icon(icon, size: 32, weight: 300, color: fg.withValues(alpha: 0.8))));
  }
}

/// Flat rounded container: white on cream, 8% white on ink. No shadow.
class Panel extends StatelessWidget {
  final Widget child; final EdgeInsetsGeometry padding;
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16)});
  @override
  Widget build(BuildContext context) => Container(padding: padding, decoration: BoxDecoration(color: Surface.darkOf(context) ? kPaper.withValues(alpha: 0.08) : kPaper, borderRadius: BorderRadius.circular(22)), child: child);
}
