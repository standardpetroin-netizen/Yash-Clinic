import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../core.dart';
import 'i18n.dart';

/// Yash Clinic design system.
///
/// One place for colour, type, spacing and the shapes the whole product uses, so
/// every screen (reception, doctor, pharmacy, billing, admin) reads as one
/// professional product instead of a set of forms.
class T {
  // ink + surfaces — CardioVanta palette: ivory-blue paper, deep navy ink
  static const ink = Color(0xFF0A204B);
  static const ink2 = Color(0xFF1C3358);
  static const muted = Color(0xFF5B7091);
  static const faint = Color(0xFF8CA0BC);
  static const line = Color(0xFFDCE8F7);
  static const line2 = Color(0xFFEDF4FC);
  static const page = Color(0xFFEEF6FF);
  static const surface = Colors.white;
  static const ivory = Color(0xFFFBFCFE);

  // brand — the royal blue of the reference, and the crimson that carries the heart
  static const brand = Color(0xFF0C4EA2);
  static const brandDark = Color(0xFF083A7A);
  static const brandSoft = Color(0xFFE3EEFB);
  static const brandSofter = Color(0xFFEEF6FF);
  static const heart = Color(0xFFE31C2D);
  static const heartDark = Color(0xFFB3121F);
  static const heartSoft = Color(0xFFFFE3E5);

  // semantics
  static const green = Color(0xFF0E9F6E);
  static const greenSoft = Color(0xFFE6F7F0);
  static const amber = Color(0xFFC77700);
  static const amberSoft = Color(0xFFFFF4E2);
  static const red = Color(0xFFE31C2D);
  static const redSoft = Color(0xFFFFE3E5);
  static const violet = Color(0xFF5B45D6);
  static const violetSoft = Color(0xFFEFEBFF);
  static const cyan = Color(0xFF0088A9);
  static const cyanSoft = Color(0xFFE2F5FA);

  static const grad = LinearGradient(colors: [Color(0xFF0C4EA2), Color(0xFF2E7BE6)], begin: Alignment.topLeft, end: Alignment.bottomRight);
  static const gradDeep = LinearGradient(colors: [Color(0xFF0A204B), Color(0xFF0C4EA2), Color(0xFF1E6BD6)], begin: Alignment.topLeft, end: Alignment.bottomRight);
  static const gradHeart = LinearGradient(colors: [Color(0xFFE31C2D), Color(0xFFFF5C6A)], begin: Alignment.topLeft, end: Alignment.bottomRight);
  static const gradMint = LinearGradient(colors: [Color(0xFF0E9F6E), Color(0xFF3FD1A0)], begin: Alignment.topLeft, end: Alignment.bottomRight);
  static const gradAmber = LinearGradient(colors: [Color(0xFFC77700), Color(0xFFF5B23C)], begin: Alignment.topLeft, end: Alignment.bottomRight);

  static const rSm = 12.0;
  static const r = 16.0;
  static const rLg = 22.0;
  static const rXl = 28.0;

  static List<BoxShadow> get soft => [BoxShadow(color: const Color(0xFF0A204B).withValues(alpha: .05), blurRadius: 24, offset: const Offset(0, 8))];
  static List<BoxShadow> get lift => [BoxShadow(color: const Color(0xFF0A204B).withValues(alpha: .10), blurRadius: 40, offset: const Offset(0, 18))];

  static BoxDecoration card({Color? color, double radius = rLg, bool border = true, List<BoxShadow>? shadow}) => BoxDecoration(
        color: color ?? surface,
        borderRadius: BorderRadius.circular(radius),
        border: border ? Border.all(color: line) : null,
        boxShadow: shadow ?? soft,
      );
}

/// Type scale. Sizes are deliberately few so screens stay consistent.
class Tx {
  static const display = TextStyle(fontSize: 30, height: 1.15, fontWeight: FontWeight.w800, color: T.ink, letterSpacing: -0.8);
  static const h1 = TextStyle(fontSize: 22, height: 1.2, fontWeight: FontWeight.w800, color: T.ink, letterSpacing: -0.4);
  static const h2 = TextStyle(fontSize: 17, height: 1.25, fontWeight: FontWeight.w800, color: T.ink, letterSpacing: -0.2);
  static const h3 = TextStyle(fontSize: 14.5, height: 1.3, fontWeight: FontWeight.w700, color: T.ink);
  static const body = TextStyle(fontSize: 13.5, height: 1.5, color: T.ink2);
  static const small = TextStyle(fontSize: 12.5, height: 1.45, color: T.muted);
  static const tiny = TextStyle(fontSize: 11.5, height: 1.4, color: T.muted);
  static const label = TextStyle(fontSize: 10.8, height: 1.3, fontWeight: FontWeight.w800, color: T.faint, letterSpacing: .9);
  static const num = TextStyle(fontSize: 26, height: 1.05, fontWeight: FontWeight.w800, color: T.ink, letterSpacing: -1);
  static const money = TextStyle(fontSize: 19, height: 1.1, fontWeight: FontWeight.w800, color: T.ink, letterSpacing: -0.5);
}

/// Centred, readable column for wide (web / tablet) screens.
class PageScroll extends StatelessWidget {
  final List<Widget> children;
  final double maxWidth;
  final EdgeInsets padding;
  const PageScroll({super.key, required this.children, this.maxWidth = 1280, this.padding = const EdgeInsets.fromLTRB(20, 18, 20, 32)});
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: padding,
        child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children))),
      );
}

/// Page title block with breadcrumb, subtitle and actions.
class PageHead extends StatelessWidget {
  final String title;
  final String? sub;
  final String? crumb;
  final List<Widget> actions;
  final Widget? leading;
  const PageHead({super.key, required this.title, this.sub, this.crumb, this.actions = const [], this.leading});
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width > 720;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (crumb != null) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(crumb!.toUpperCase(), style: Tx.label)),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          if (leading != null) ...[leading!, const SizedBox(width: 14)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: wide ? Tx.display : Tx.h1),
              if (sub != null) Padding(padding: const EdgeInsets.only(top: 5), child: Text(sub!, style: Tx.small)),
            ]),
          ),
          if (actions.isNotEmpty && wide) Wrap(spacing: 10, children: actions),
        ]),
        if (actions.isNotEmpty && !wide) Padding(padding: const EdgeInsets.only(top: 12), child: Wrap(spacing: 10, runSpacing: 8, children: actions)),
      ]),
    );
  }
}

/// Plain white surface with an optional header row.
class Surface extends StatelessWidget {
  final Widget child;
  final String? title;
  final String? sub;
  final Widget? action;
  final EdgeInsets padding;
  final Color? color;
  final double radius;
  final bool border;
  final bool shadow;
  const Surface({super.key, required this.child, this.title, this.sub, this.action, this.padding = const EdgeInsets.all(18), this.color, this.radius = T.rLg, this.border = true, this.shadow = true});
  @override
  Widget build(BuildContext context) => Container(
        decoration: T.card(color: color, radius: radius, border: border, shadow: shadow ? T.soft : const []),
        child: Padding(
          padding: padding,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                // On a phone the action buttons take the width the title needs, and
                // a squeezed title prints one letter per line. Below 560px the action
                // drops under the title instead of fighting it for room.
                child: LayoutBuilder(builder: (ctx, box) {
                  final titleBlock = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title!, style: Tx.h2),
                    if (sub != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(sub!, style: Tx.tiny)),
                  ]);
                  if (action == null) return titleBlock;
                  if (box.maxWidth < 560) {
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      titleBlock,
                      const SizedBox(height: 10),
                      Wrap(spacing: 8, runSpacing: 8, children: [action!]),
                    ]);
                  }
                  return Row(children: [Expanded(child: titleBlock), Flexible(child: action!)]);
                }),
              ),
            child,
          ]),
        ),
      );
}

/// A row of KPI tiles that becomes a 2-up grid on a phone. Four tiles in one row
/// on a 390px screen leave each label about 70px, so "waiting for vitals" turned
/// into a tall, unreadable stack.
class StatRow extends StatelessWidget {
  final List<Widget> children;
  final double gap;
  const StatRow(this.children, {super.key, this.gap = 12});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (c, box) {
        if (box.maxWidth >= 560 || children.length < 3) {
          return Row(children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(width: gap),
              Expanded(child: children[i]),
            ],
          ]);
        }
        final w = (box.maxWidth - gap) / 2;
        return Wrap(spacing: gap, runSpacing: gap, children: [for (final w0 in children) SizedBox(width: w, child: w0)]);
      });
}

/// KPI tile: label, big value, optional delta, icon chip and a sparkline.
class StatTile extends StatelessWidget {
  final String label;
  final String value;
  final String? sub;
  final IconData icon;
  final Color color;
  final List<double> spark;
  final String? delta;
  final bool deltaGood;
  final VoidCallback? onTap;
  final bool dark;
  const StatTile({super.key, required this.label, required this.value, required this.icon, this.sub, this.color = T.brand, this.spark = const [], this.delta, this.deltaGood = true, this.onTap, this.dark = false});
  @override
  Widget build(BuildContext context) {
    final bg = dark ? Colors.white.withValues(alpha: .14) : color.withValues(alpha: .10);
    final fg = dark ? Colors.white : color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(T.rLg),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: T.card(color: dark ? null : T.surface, shadow: T.soft).copyWith(gradient: dark ? T.grad : null, border: dark ? null : Border.all(color: T.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(width: 34, height: 34, decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(11)), child: Icon(icon, size: 18, color: fg)),
            const SizedBox(width: 9),
            Expanded(child: Text(label.toUpperCase(), style: Tx.label.copyWith(color: dark ? Colors.white.withValues(alpha: .72) : T.faint), maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (delta != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: dark ? Colors.white.withValues(alpha: .16) : (deltaGood ? T.greenSoft : T.redSoft), borderRadius: BorderRadius.circular(20)),
                child: Text(delta!, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: dark ? Colors.white : (deltaGood ? T.green : T.red))),
              ),
          ]),
          const SizedBox(height: 12),
          Text(value, style: Tx.num.copyWith(color: dark ? Colors.white : T.ink, fontSize: 25)),
          if (sub != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(sub!, style: Tx.tiny.copyWith(color: dark ? Colors.white.withValues(alpha: .72) : T.muted))),
          if (spark.length > 1) ...[
            const SizedBox(height: 10),
            SizedBox(height: 30, child: Spark(data: spark, color: dark ? Colors.white : color)),
          ],
        ]),
      ),
    );
  }
}

/// Rounded status pill. Semantic by default, or pass a colour.
class Tag extends StatelessWidget {
  final String text;
  final Color? color;
  final IconData? icon;
  final bool dot;
  const Tag(this.text, {super.key, this.color, this.icon, this.dot = false});
  @override
  Widget build(BuildContext context) {
    final c = color ?? T.brand;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: c.withValues(alpha: .10), borderRadius: BorderRadius.circular(30), border: Border.all(color: c.withValues(alpha: .18))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (dot) ...[Container(width: 6, height: 6, decoration: BoxDecoration(color: c, shape: BoxShape.circle)), const SizedBox(width: 5)],
        if (icon != null) ...[Icon(icon, size: 12, color: c), const SizedBox(width: 4)],
        Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: c, letterSpacing: .1)),
      ]),
    );
  }
}

/// Initials avatar with a soft gradient ring.
class Avatar extends StatelessWidget {
  final String name;
  final double size;
  final bool ring;
  final Color? color;
  const Avatar(this.name, {super.key, this.size = 44, this.ring = true, this.color});
  @override
  Widget build(BuildContext context) {
    final initials = name.trim().isEmpty ? '?' : name.trim().split(RegExp(r'\s+')).take(2).map((w) => w[0].toUpperCase()).join();
    final c = color ?? T.brand;
    return Container(
      width: size, height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: [c.withValues(alpha: .95), c.withValues(alpha: .62)], begin: Alignment.topLeft, end: Alignment.bottomRight),
        border: ring ? Border.all(color: Colors.white, width: 2) : null,
        boxShadow: ring ? [BoxShadow(color: c.withValues(alpha: .28), blurRadius: 12, offset: const Offset(0, 4))] : null,
      ),
      alignment: Alignment.center,
      child: Text(initials, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * .36, letterSpacing: .5)),
    );
  }
}

/// Small label + value pair used in patient headers and summaries.
class KV extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final IconData? icon;
  const KV(this.label, this.value, {super.key, this.valueColor, this.icon});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label.toUpperCase(), style: Tx.label),
        const SizedBox(height: 3),
        Row(children: [
          if (icon != null) ...[Icon(icon, size: 13, color: T.muted), const SizedBox(width: 4)],
          Flexible(child: Text(value, style: Tx.h3.copyWith(color: valueColor ?? T.ink), maxLines: 2, overflow: TextOverflow.ellipsis)),
        ]),
      ]);
}

/// Empty state with a soft illustration circle.
class Blank extends StatelessWidget {
  final String title;
  final String? body;
  final IconData icon;
  final Widget? action;
  const Blank({super.key, required this.title, this.body, this.icon = Icons.inbox_rounded, this.action});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 68, height: 68,
            decoration: BoxDecoration(gradient: const LinearGradient(colors: [T.brandSoft, Color(0xFFF7FAFF)], begin: Alignment.topLeft, end: Alignment.bottomRight), shape: BoxShape.circle, border: Border.all(color: T.line)),
            child: Icon(icon, size: 30, color: T.brand.withValues(alpha: .8)),
          ),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center, style: Tx.h3),
          if (body != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(body!, textAlign: TextAlign.center, style: Tx.small)),
          if (action != null) Padding(padding: const EdgeInsets.only(top: 14), child: action!),
        ]),
      );
}

/// Thin area sparkline, no axes.
class Spark extends StatelessWidget {
  final List<double> data;
  final Color color;
  final bool fill;
  const Spark({super.key, required this.data, this.color = T.brand, this.fill = true});
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _SparkPainter(data, color, fill), size: Size.infinite);
}

class _SparkPainter extends CustomPainter {
  final List<double> data;
  final Color color;
  final bool fill;
  _SparkPainter(this.data, this.color, this.fill);
  @override
  void paint(Canvas canvas, Size size) {
    if (data.length < 2) return;
    final min = data.reduce(math.min), max = data.reduce(math.max);
    final span = (max - min).abs() < 0.001 ? 1.0 : (max - min);
    final dx = size.width / (data.length - 1);
    final pts = <Offset>[
      for (var i = 0; i < data.length; i++) Offset(i * dx, size.height - ((data[i] - min) / span) * (size.height - 6) - 3),
    ];
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final prev = pts[i - 1], cur = pts[i];
      final mid = (prev.dx + cur.dx) / 2;
      path.cubicTo(mid, prev.dy, mid, cur.dy, cur.dx, cur.dy);
    }
    if (fill) {
      final area = Path.from(path)
        ..lineTo(pts.last.dx, size.height)
        ..lineTo(pts.first.dx, size.height)
        ..close();
      canvas.drawPath(area, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: .26), color.withValues(alpha: .02)]).createShader(Offset.zero & size));
    }
    canvas.drawPath(path, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2.2..strokeCap = StrokeCap.round..strokeJoin = StrokeJoin.round);
    canvas.drawCircle(pts.last, 3.2, Paint()..color = color);
    canvas.drawCircle(pts.last, 6, Paint()..color = color.withValues(alpha: .18));
  }

  @override
  bool shouldRepaint(covariant _SparkPainter old) => old.data != data || old.color != color;
}

/// Donut with a centre value. Used for occupancy, stock health, device uptime.
/// A photographic band that carries the clinic's face into a screen.
///
/// The reference design fills its empty columns with the heart, not with white
/// space: this widget does the same job for the app, with a navy wash so text
/// always stays readable on top of the photo.
class PhotoBanner extends StatelessWidget {
  final String asset;
  final String title;
  final String sub;
  final String? chip;
  final String? action;
  final VoidCallback? onAction;
  final double height;
  final Color tint;
  const PhotoBanner({
    super.key,
    required this.asset,
    required this.title,
    required this.sub,
    this.chip,
    this.action,
    this.onAction,
    this.height = 172,
    this.tint = T.ink,
  });

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(T.rXl),
        child: SizedBox(
          height: height,
          child: Stack(fit: StackFit.expand, children: [
            Image.asset(asset, fit: BoxFit.cover, alignment: Alignment.centerRight, errorBuilder: (c, e, s) => const ColoredBox(color: T.brandSofter)),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [tint.withValues(alpha: .95), tint.withValues(alpha: .82), tint.withValues(alpha: .18)],
                  stops: const [0, .52, 1],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (chip != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(color: T.heart.withValues(alpha: .92), borderRadius: BorderRadius.circular(30)),
                      child: Text(chip!, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: .6)),
                    ),
                    const SizedBox(height: 10),
                  ],
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 430),
                    child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 23, height: 1.16, fontWeight: FontWeight.w900, letterSpacing: -.6)),
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 430),
                    child: Text(sub, style: TextStyle(color: Colors.white.withValues(alpha: .86), fontSize: 12.5, height: 1.5)),
                  ),
                  if (action != null) ...[
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: onAction,
                      style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: tint, minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 16)),
                      child: Text(action!, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                    ),
                  ],
                ],
              ),
            ),
          ]),
        ),
      );
}

class Donut extends StatelessWidget {
  final double value; // 0..1
  final String centre;
  final String label;
  final Color color;
  final double size;
  const Donut({super.key, required this.value, required this.centre, this.label = '', this.color = T.brand, this.size = 118});
  @override
  Widget build(BuildContext context) => SizedBox(
        width: size, height: size,
        child: Stack(alignment: Alignment.center, children: [
          CustomPaint(size: Size.square(size), painter: _DonutPainter(value.clamp(0, 1), color)),
          Column(mainAxisSize: MainAxisSize.min, children: [
            Text(centre, style: Tx.num.copyWith(fontSize: size * .2)),
            if (label.isNotEmpty) Text(label.toUpperCase(), style: Tx.label.copyWith(fontSize: 9.5)),
          ]),
        ]),
      );
}

class _DonutPainter extends CustomPainter {
  final double v;
  final Color color;
  _DonutPainter(this.v, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final stroke = size.width * .11;
    final arcRect = rect.deflate(stroke / 2 + 2);
    canvas.drawArc(arcRect, 0, math.pi * 2, false, Paint()..color = T.line2..style = PaintingStyle.stroke..strokeWidth = stroke);
    if (v > 0) {
      canvas.drawArc(arcRect, -math.pi / 2, math.pi * 2 * v, false, Paint()
        ..shader = SweepGradient(colors: [color.withValues(alpha: .55), color], startAngle: -math.pi / 2, endAngle: math.pi * 1.5).createShader(arcRect)
        ..style = PaintingStyle.stroke..strokeWidth = stroke..strokeCap = StrokeCap.round);
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) => old.v != v || old.color != color;
}

/// Horizontal progress bar with label and value.

/// A colourful multi-slice pie / donut with a legend. Used across payroll and
/// analytics so numbers read at a glance instead of as a bare list.
class PieSlice {
  final String label;
  final double value;
  final Color color;
  const PieSlice(this.label, this.value, this.color);
}

class Pie extends StatelessWidget {
  final List<PieSlice> slices;
  final double size;
  final String? centre;
  final String? sub;
  final String Function(double)? format;
  const Pie({super.key, required this.slices, this.size = 150, this.centre, this.sub, this.format});

  @override
  Widget build(BuildContext context) {
    final live = slices.where((s) => s.value > 0).toList();
    final total = live.fold<double>(0, (a, b) => a + b.value);
    final fmt = format ?? (v) => v.toStringAsFixed(0);
    return LayoutBuilder(builder: (c, box) {
      final stacked = box.maxWidth < 360;
      final chart = SizedBox(
        width: size, height: size,
        child: Stack(alignment: Alignment.center, children: [
          CustomPaint(size: Size.square(size), painter: _PiePainter(live, total)),
          Column(mainAxisSize: MainAxisSize.min, children: [
            Text(centre ?? fmt(total), style: Tx.num.copyWith(fontSize: size * .17)),
            if (sub != null) Text(sub!.toUpperCase(), style: Tx.label.copyWith(fontSize: 9)),
          ]),
        ]),
      );
      final legend = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final s in live)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 10, height: 10, decoration: BoxDecoration(color: s.color, borderRadius: BorderRadius.circular(3))),
              const SizedBox(width: 8),
              ConstrainedBox(constraints: BoxConstraints(maxWidth: stacked ? box.maxWidth - 60 : 190), child: Text(s.label, style: Tx.small, maxLines: 1, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 10),
              Text(fmt(s.value), style: Tx.tiny.copyWith(fontWeight: FontWeight.w800, color: T.ink)),
              const SizedBox(width: 6),
              Text('${total == 0 ? 0 : (s.value / total * 100).round()}%', style: Tx.tiny.copyWith(color: T.muted, fontWeight: FontWeight.w700)),
            ]),
          ),
        if (live.isEmpty) Text('No data yet', style: Tx.small.copyWith(color: T.muted)),
      ]);
      return stacked
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Center(child: chart), const SizedBox(height: 12), legend])
          : Row(children: [chart, const SizedBox(width: 18), Expanded(child: legend)]);
    });
  }
}

class _PiePainter extends CustomPainter {
  final List<PieSlice> slices;
  final double total;
  _PiePainter(this.slices, this.total);
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final stroke = size.width * .19;
    final inner = rect.deflate(stroke / 2);
    final paint = Paint()..style = PaintingStyle.stroke..strokeWidth = stroke;
    if (total <= 0) { canvas.drawArc(inner, 0, 6.28318, false, paint..color = T.line2); return; }
    var start = -1.5708;
    for (final s in slices) {
      final sweep = (s.value / total) * 6.28318;
      canvas.drawArc(inner, start + .012, sweep - .024 > 0 ? sweep - .024 : sweep, false, paint..color = s.color);
      start += sweep;
    }
  }
  @override
  bool shouldRepaint(covariant _PiePainter old) => old.total != total || old.slices.length != slices.length;
}

class Meter extends StatelessWidget {
  final String label;
  final String value;
  final double pct;
  final Color color;
  const Meter({super.key, required this.label, required this.value, required this.pct, this.color = T.brand});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label, style: Tx.small.copyWith(color: T.ink2, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis)),
          Text(value, style: Tx.tiny.copyWith(fontWeight: FontWeight.w800, color: T.ink)),
        ]),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(children: [
            Container(height: 7, color: T.line2),
            FractionallySizedBox(widthFactor: pct.clamp(0, 1), child: Container(height: 7, decoration: BoxDecoration(gradient: LinearGradient(colors: [color.withValues(alpha: .7), color]), borderRadius: BorderRadius.circular(8)))),
          ]),
        ),
      ]));
}

/// Vertical event timeline (patient history, audit trail, visit record).
class TimelineRow {
  final String title;
  final String? sub;
  final String? meta;
  final IconData icon;
  final Color color;
  final Widget? body;
  final VoidCallback? onTap;
  TimelineRow({required this.title, this.sub, this.meta, this.icon = Icons.circle, this.color = T.brand, this.body, this.onTap});
}

class Timeline extends StatelessWidget {
  final List<TimelineRow> rows;
  final bool dense;
  const Timeline({super.key, required this.rows, this.dense = false});
  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const Blank(title: 'No history yet', body: 'Visits, prescriptions and reports will appear here.', icon: Icons.timeline);
    return Column(children: [
      for (var i = 0; i < rows.length; i++)
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              width: 42,
              child: Column(children: [
                Container(
                  width: 30, height: 30,
                  decoration: BoxDecoration(color: rows[i].color.withValues(alpha: .12), shape: BoxShape.circle, border: Border.all(color: rows[i].color.withValues(alpha: .28))),
                  child: Icon(rows[i].icon, size: 15, color: rows[i].color),
                ),
                if (i != rows.length - 1) Expanded(child: Container(width: 2, color: T.line)),
              ]),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: dense ? 14 : 18),
                child: InkWell(
                  onTap: rows[i].onTap,
                  borderRadius: BorderRadius.circular(T.r),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(rows[i].title, style: Tx.h3)),
                      if (rows[i].meta != null) Text(rows[i].meta!, style: Tx.tiny),
                    ]),
                    if (rows[i].sub != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(rows[i].sub!, style: Tx.small)),
                    if (rows[i].body != null) Padding(padding: const EdgeInsets.only(top: 8), child: rows[i].body!),
                  ]),
                ),
              ),
            ),
          ]),
        ),
    ]);
  }
}

/// Line chart for vitals with an optional healthy band.
class VitalsChart extends StatelessWidget {
  final List<FlSpot> spots;
  final Color color;
  final double? bandLow;
  final double? bandHigh;
  final String? unit;
  final double height;
  const VitalsChart({super.key, required this.spots, this.color = T.brand, this.bandLow, this.bandHigh, this.unit, this.height = 170});
  @override
  Widget build(BuildContext context) {
    if (spots.length < 2) {
      return SizedBox(height: height, child: const Blank(title: 'Not enough readings', body: 'Two or more readings draw the trend.', icon: Icons.show_chart));
    }
    final ys = spots.map((s) => s.y);
    final lo = math.min(ys.reduce(math.min), bandLow ?? ys.reduce(math.min)) - 6;
    final hi = math.max(ys.reduce(math.max), bandHigh ?? ys.reduce(math.max)) + 6;
    return SizedBox(
      height: height,
      child: LineChart(LineChartData(
        minY: lo, maxY: hi,
        minX: spots.first.x, maxX: spots.last.x,
        gridData: FlGridData(show: true, drawVerticalLine: false, horizontalInterval: (hi - lo) / 3, getDrawingHorizontalLine: (_) => FlLine(color: T.line2, strokeWidth: 1)),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(), rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 34, getTitlesWidget: (v, _) => Text(v.toStringAsFixed(0), style: const TextStyle(fontSize: 9.5, color: T.faint)))),
          bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 20, interval: math.max(1, (spots.length / 4).ceilToDouble()), getTitlesWidget: (v, _) => Text(v.toInt().toString(), style: const TextStyle(fontSize: 9.5, color: T.faint)))),
        ),
        lineTouchData: LineTouchData(enabled: true, touchTooltipData: LineTouchTooltipData(getTooltipColor: (_) => T.ink, getTooltipItems: (items) => [for (final it in items) LineTooltipItem('${it.y.toStringAsFixed(0)}${unit ?? ''}', const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11))])),
        rangeAnnotations: (bandLow != null && bandHigh != null)
            ? RangeAnnotations(horizontalRangeAnnotations: [HorizontalRangeAnnotation(y1: bandLow!, y2: bandHigh!, color: T.green.withValues(alpha: .08))])
            : const RangeAnnotations(),
        lineBarsData: [
          LineChartBarData(
            spots: spots, isCurved: true, curveSmoothness: .25, color: color, barWidth: 2.6,
            dotData: FlDotData(show: spots.length < 12, getDotPainter: (s, p, b, i) => FlDotCirclePainter(radius: 2.6, color: Colors.white, strokeWidth: 2, strokeColor: color)),
            belowBarData: BarAreaData(show: true, gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: .18), color.withValues(alpha: .0)])),
          ),
        ],
      )),
    );
  }
}

/// Compact bar chart used for weekly collection.
class BarsMini extends StatelessWidget {
  final List<double> values;
  final List<String> labels;
  final Color color;
  final double height;
  const BarsMini({super.key, required this.values, required this.labels, this.color = T.brand, this.height = 160});
  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) return SizedBox(height: height, child: const Blank(title: 'No collection yet', icon: Icons.bar_chart));
    final maxV = math.max(values.reduce(math.max), 1);
    return SizedBox(
      height: height,
      child: BarChart(BarChartData(
        maxY: maxV * 1.25,
        gridData: FlGridData(show: true, drawVerticalLine: false, horizontalInterval: maxV / 2, getDrawingHorizontalLine: (_) => FlLine(color: T.line2, strokeWidth: 1)),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(), rightTitles: const AxisTitles(), leftTitles: const AxisTitles(),
          bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, getTitlesWidget: (v, _) => Padding(padding: const EdgeInsets.only(top: 6), child: Text(labels.length > v.toInt() ? labels[v.toInt()] : '', style: const TextStyle(fontSize: 10, color: T.faint, fontWeight: FontWeight.w600))))),
        ),
        barTouchData: BarTouchData(enabled: true, touchTooltipData: BarTouchTooltipData(getTooltipColor: (_) => T.ink, getTooltipItem: (g, i, rod, _) => BarTooltipItem(inr(rod.toY), const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11)))),
        barGroups: [
          for (var i = 0; i < values.length; i++)
            BarChartGroupData(x: i, barRods: [
              BarChartRodData(
                toY: values[i], width: 16, borderRadius: BorderRadius.circular(6),
                gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [color.withValues(alpha: .55), color]),
              ),
            ]),
        ],
      )),
    );
  }
}

/// Soft horizontal section label.
class SectionHead extends StatelessWidget {
  final String text;
  final String? sub;
  final Widget? action;
  const SectionHead(this.text, {super.key, this.sub, this.action});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 10),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text, style: Tx.h2),
            if (sub != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(sub!, style: Tx.tiny)),
          ])),
          if (action != null) action!,
        ]),
      );
}

/// Segmented control (tabs that look like a pill switch).
class SegTabs extends StatefulWidget {
  final List<String> items;
  final int index;
  final ValueChanged<int> onChanged;
  final bool scroll;
  const SegTabs({super.key, required this.items, required this.index, required this.onChanged, this.scroll = true});
  @override
  State<SegTabs> createState() => _SegTabsState();
}

/// A pill strip that says out loud that it continues: edge arrows when there is
/// more to the left or right, a soft fade over the cut chip, and the active chip
/// scrolled into view whenever it changes. Fifteen sections no longer hide.
class _SegTabsState extends State<SegTabs> {
  final ScrollController _c = ScrollController();
  List<GlobalKey> _keys = const [];
  bool _left = false, _right = false;

  @override
  void initState() {
    super.initState();
    _keys = List.generate(widget.items.length, (_) => GlobalKey());
    _c.addListener(_sync);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sync();
      _reveal(animate: false);
    });
  }

  @override
  void didUpdateWidget(covariant SegTabs old) {
    super.didUpdateWidget(old);
    if (_keys.length != widget.items.length) _keys = List.generate(widget.items.length, (_) => GlobalKey());
    if (old.index != widget.index) WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  @override
  void dispose() {
    _c.removeListener(_sync);
    _c.dispose();
    super.dispose();
  }

  void _sync() {
    if (!mounted || !_c.hasClients) return;
    final l = _c.offset > 2;
    final r = _c.offset < _c.position.maxScrollExtent - 2;
    if (l != _left || r != _right) setState(() { _left = l; _right = r; });
  }

  void _reveal({bool animate = true}) {
    if (widget.index < 0 || widget.index >= _keys.length) return;
    final ctx = _keys[widget.index].currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(ctx, alignment: .5, duration: animate ? const Duration(milliseconds: 260) : Duration.zero, curve: Curves.easeOutCubic);
  }

  void _nudge(double d) {
    if (!_c.hasClients) return;
    final to = (_c.offset + d).clamp(0.0, _c.position.maxScrollExtent);
    _c.animateTo(to, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final row = Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < widget.items.length; i++)
        Padding(
          key: _keys.length > i ? _keys[i] : null,
          padding: const EdgeInsets.only(right: 6),
          child: GestureDetector(
            onTap: () => widget.onChanged(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: i == widget.index ? T.brand : Colors.transparent,
                borderRadius: BorderRadius.circular(30),
                border: Border.all(color: i == widget.index ? T.brand : T.line),
                boxShadow: i == widget.index ? [BoxShadow(color: T.brand.withValues(alpha: .25), blurRadius: 12, offset: const Offset(0, 4))] : null,
              ),
              child: Text(widget.items[i], style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: i == widget.index ? Colors.white : T.ink2)),
            ),
          ),
        ),
    ]);
    if (!widget.scroll) return row;

    const fade = 34.0;
    // ScrollMetricsNotification fires as soon as the row is measured, so the
    // arrows appear on the very first paint instead of waiting for a scroll.
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
        return false;
      },
      child: LayoutBuilder(builder: (c, box) {
      final wide = box.maxWidth > 520;
      return Stack(children: [
        ScrollConfiguration(
          behavior: ScrollConfiguration.of(c).copyWith(scrollbars: false),
          child: SingleChildScrollView(
            controller: _c,
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.only(left: _left ? fade - 8 : 0, right: _right ? fade - 8 : 0),
            child: row,
          ),
        ),
        if (_left)
          Positioned(left: 0, top: 0, bottom: 0, child: _edge(c, left: true, wide: wide)),
        if (_right)
          Positioned(right: 0, top: 0, bottom: 0, child: _edge(c, left: false, wide: wide)),
      ]);
      }),
    );
  }

  /// Fade plus a tappable chevron, so it reads as "there is more this way".
  Widget _edge(BuildContext c, {required bool left, required bool wide}) => Container(
        width: wide ? 62 : 46,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: left ? Alignment.centerLeft : Alignment.centerRight,
            end: left ? Alignment.centerRight : Alignment.centerLeft,
            colors: [T.page, T.page.withValues(alpha: 0)],
          ),
        ),
        alignment: left ? Alignment.centerLeft : Alignment.centerRight,
        // A real button, so a tap, a keyboard and a screen reader all work.
        child: IconButton(
          onPressed: () => _nudge(left ? -180 : 180),
          iconSize: 20,
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          tooltip: I18n.t(left ? 'Scroll sections left' : 'Scroll sections right'),
          style: IconButton.styleFrom(
            backgroundColor: Colors.white,
            side: BorderSide(color: T.line),
            minimumSize: const Size(34, 34),
            maximumSize: const Size(34, 34),
            shape: const CircleBorder(),
            shadowColor: const Color(0x22000000),
            elevation: 1,
          ),
          icon: Icon(left ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: T.brand),
        ),
      );
}


/// One section of the role's shell: a label, an icon and the screen it opens.
class NavItem {
  final String label;
  final IconData icon;
  final Widget page;
  NavItem(this.label, this.icon, this.page);
}

/// The phone's bottom bar. A role with ten sections used to squeeze ten labels
/// into one row, so "Dashboard" wrapped into "Dashbo ard" and neighbours
/// overlapped. Now the bar holds at most five even slots: the four most used
/// sections plus a More tile that opens every remaining section as a tappable
/// grid. Nothing is crowded, and no section is out of reach.
class MobileNav extends StatelessWidget {
  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onSelected;
  const MobileNav({super.key, required this.items, required this.index, required this.onSelected});

  static const int maxSlots = 5;

  @override
  Widget build(BuildContext context) {
    final overflow = items.length > maxSlots;
    final shown = overflow ? maxSlots - 1 : items.length;
    final inMore = overflow && index >= shown;
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: T.line)),
        boxShadow: [BoxShadow(color: Color(0x140A204B), blurRadius: 14, offset: Offset(0, -3))],
      ),
      padding: EdgeInsets.only(bottom: bottomPad > 0 ? bottomPad : 6, top: 6),
      child: Row(
        children: [
          for (var k = 0; k < shown; k++)
            Expanded(child: _cell(items[k].icon, items[k].label, k == index, () => onSelected(k))),
          if (overflow)
            Expanded(
              child: _cell(
                inMore ? items[index].icon : Icons.grid_view_rounded,
                inMore ? items[index].label : I18n.t('More'),
                inMore,
                () => _openAll(context),
                badge: inMore ? null : items.length - shown,
              ),
            ),
        ],
      ),
    );
  }

  Widget _cell(IconData icon, String label, bool active, VoidCallback onTap, {int? badge}) => Semantics(
        button: true,
        selected: active,
        label: label,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Stack(clipBehavior: Clip.none, children: [
                Container(
                  height: 26, width: 40,
                  decoration: BoxDecoration(
                    color: active ? T.brandSofter : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, size: 19, color: active ? T.brand : T.faint),
                ),
                if (badge != null)
                  Positioned(
                    right: -2, top: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      decoration: BoxDecoration(color: T.brand, borderRadius: BorderRadius.circular(8)),
                      child: Text('+$badge', style: const TextStyle(fontSize: 8.5, height: 1.2, fontWeight: FontWeight.w900, color: Colors.white)),
                    ),
                  ),
              ]),
              const SizedBox(height: 3),
              // One line, never wrapped: the label shrinks instead of colliding.
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.0,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1.1,
                    letterSpacing: -.1,
                    fontWeight: active ? FontWeight.w900 : FontWeight.w600,
                    color: active ? T.brand : T.muted,
                  ),
                ),
              ),
            ]),
          ),
        ),
      );

  void _openAll(BuildContext c) {
    showModalBottomSheet<void>(
      context: c,
      backgroundColor: Colors.white,
      showDragHandle: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .62,
        minChildSize: .35,
        maxChildSize: .92,
        builder: (ctx2, ctrl) => ListView(
          controller: ctrl,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Text(I18n.t('All sections'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: T.ink, letterSpacing: -.2)),
            const SizedBox(height: 2),
            Text('${Api.role.toUpperCase()} · ${items.length} ${I18n.t('sections')}', style: Tx.tiny),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (var k = 0; k < items.length; k++)
                SizedBox(
                  width: (MediaQuery.sizeOf(ctx2).width - 42) / 2,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () { onSelected(k); Navigator.pop(ctx2); },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: k == index ? T.brand : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: k == index ? T.brand : T.line),
                      ),
                      child: Row(children: [
                        Icon(items[k].icon, size: 18, color: k == index ? Colors.white : T.brand),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(items[k].label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, height: 1.2, fontWeight: FontWeight.w800, color: k == index ? Colors.white : T.ink)),
                        ),
                      ]),
                    ),
                  ),
                ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Tinted banner for warnings, alerts and hints.
class Banner2 extends StatelessWidget {
  final String text;
  final String? title;
  final IconData icon;
  final Color color;
  final Widget? action;
  const Banner2({super.key, required this.text, this.title, this.icon = Icons.info_outline_rounded, this.color = T.brand, this.action});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: color.withValues(alpha: .07), borderRadius: BorderRadius.circular(T.r), border: Border.all(color: color.withValues(alpha: .20))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 30, height: 30, decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(9)), child: Icon(icon, size: 17, color: color)),
          const SizedBox(width: 11),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (title != null) Text(title!, style: Tx.h3.copyWith(color: color)),
            Text(text, style: Tx.small.copyWith(color: T.ink2)),
          ])),
          if (action != null) action!,
        ]),
      );
}

/// Row used inside lists: leading icon/avatar, two lines, trailing.
class RowTile extends StatelessWidget {
  final Widget leading;
  final String title;
  final String? sub;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? tint;
  const RowTile({super.key, required this.leading, required this.title, this.sub, this.trailing, this.onTap, this.tint});
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(T.r),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(color: tint ?? Colors.transparent, borderRadius: BorderRadius.circular(T.r)),
          child: Row(children: [
            leading,
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: Tx.h3, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (sub != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(sub!, style: Tx.tiny, maxLines: 2, overflow: TextOverflow.ellipsis)),
            ])),
            if (trailing != null) ...[const SizedBox(width: 10), trailing!],
          ]),
        ),
      );
}

/// Square icon chip used in lists and headers.
class IconChip extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final bool solid;
  const IconChip(this.icon, {super.key, this.color = T.brand, this.size = 40, this.solid = false});
  @override
  Widget build(BuildContext context) => Container(
        width: size, height: size,
        decoration: BoxDecoration(
          color: solid ? color : color.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(size * .3),
          border: solid ? null : Border.all(color: color.withValues(alpha: .18)),
        ),
        child: Icon(icon, size: size * .48, color: solid ? Colors.white : color),
      );
}

/// Modal shell: rounded sheet on mobile, centred dialog card on wide screens.
Future<R?> showSheet<R>(BuildContext context, Widget child, {bool wide = false}) => showModalBottomSheet<R>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: Align(
          alignment: wide ? Alignment.center : Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 760 : 620, maxHeight: MediaQuery.sizeOf(c).height * .92),
            child: Container(
              decoration: const BoxDecoration(color: T.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(26), bottom: Radius.circular(26))),
              child: child,
            ),
          ),
        ),
      ),
    );

/// Standard sheet header with a grab handle, title and close button.
class SheetHead extends StatelessWidget {
  final String title;
  final String? sub;
  final Widget? action;
  const SheetHead({super.key, required this.title, this.sub, this.action});
  @override
  Widget build(BuildContext context) => Column(children: [
        const SizedBox(height: 10),
        Container(width: 44, height: 4, decoration: BoxDecoration(color: T.line, borderRadius: BorderRadius.circular(4))),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: Tx.h1),
              if (sub != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(sub!, style: Tx.small)),
            ])),
            if (action != null) action!,
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
          ]),
        ),
        const Divider(height: 1, color: T.line),
      ]);
}

/// Label above a form field, with an optional hint.
class Field extends StatelessWidget {
  final String label;
  final Widget child;
  final String? hint;
  const Field({super.key, required this.label, required this.child, this.hint});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(bottom: 6, left: 2), child: Text(label.toUpperCase(), style: Tx.label)),
          child,
          if (hint != null) Padding(padding: const EdgeInsets.only(top: 4, left: 2), child: Text(hint!, style: Tx.tiny)),
        ]),
      );
}

// ============================================================ v2 product components
// The reference-driven layer: soft white cards, small grey labels, big dark numbers,
// tinted icon tiles, trend cards and the calendar/slot picker used for booking.

/// Section header with an optional "View details" link, as in the reference screens.
class SecBar extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onAction;
  final EdgeInsets padding;
  const SecBar(this.title, {super.key, this.action, this.onAction, this.padding = const EdgeInsets.fromLTRB(0, 18, 0, 10)});
  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Row(children: [
          Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: T.ink, letterSpacing: -.3))),
          if (action != null)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onAction,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(children: [
                  Text(action!, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: T.brand)),
                  const SizedBox(width: 3),
                  const Icon(Icons.arrow_forward_rounded, size: 14, color: T.brand),
                ]),
              ),
            ),
        ]),
      );
}

/// KPI card: label, big value, tinted icon, thin status bar and a caption.
class KpiCard extends StatelessWidget {
  final String label;
  final String value;
  final String? caption;
  final IconData icon;
  final Color tint;
  final double progress;
  final Color? progressColor;
  final VoidCallback? onTap;
  const KpiCard({super.key, required this.label, required this.value, required this.icon, this.caption, this.tint = T.brand, this.progress = .6, this.progressColor, this.onTap});
  @override
  Widget build(BuildContext context) {
    final p = progress.clamp(0.0, 1.0);
    return InkWell(
      borderRadius: BorderRadius.circular(T.rLg),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: T.card(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: T.muted, letterSpacing: .1))),
            Container(
              width: 34, height: 34,
              decoration: BoxDecoration(color: tint.withValues(alpha: .12), borderRadius: BorderRadius.circular(11)),
              child: Icon(icon, size: 18, color: tint),
            ),
          ]),
          const SizedBox(height: 10),
          Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: T.ink, letterSpacing: -.8)),
          if (caption != null) ...[
            const SizedBox(height: 3),
            Text(caption!, style: const TextStyle(fontSize: 10.5, color: T.faint, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: p, minHeight: 5,
              backgroundColor: T.line2,
              valueColor: AlwaysStoppedAnimation(progressColor ?? tint),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Line trend card with a soft gradient fill, like the "Appointments trends" panel.
class TrendCard extends StatelessWidget {
  final String title;
  final String? sub;
  final List<double> values;
  final List<String> labels;
  final Color color;
  final String Function(double)? format;
  final double height;
  const TrendCard({super.key, required this.title, required this.values, required this.labels, this.sub, this.color = T.brand, this.format, this.height = 150});
  @override
  Widget build(BuildContext context) {
    final fmt = format ?? (v) => v.toStringAsFixed(0);
    if (values.length < 2) {
      return Surface(title: title, sub: sub, child: SizedBox(height: height, child: const Blank(title: 'Not enough data yet', icon: Icons.show_chart_rounded)));
    }
    final maxV = values.reduce(math.max);
    final minV = values.reduce(math.min);
    final spots = [for (var i = 0; i < values.length; i++) FlSpot(i.toDouble(), values[i])];
    return Surface(
      title: title, sub: sub,
      child: Column(children: [
        SizedBox(
          height: height,
          child: LineChart(LineChartData(
            minY: math.max(0, minV - (maxV - minV) * .35),
            maxY: maxV + (maxV - minV == 0 ? 1 : (maxV - minV) * .25),
            gridData: FlGridData(show: true, drawVerticalLine: false, getDrawingHorizontalLine: (_) => FlLine(color: T.line2, strokeWidth: 1)),
            borderData: FlBorderData(show: false),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(), rightTitles: const AxisTitles(),
              leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 38, getTitlesWidget: (v, _) => Text(fmt(v), style: const TextStyle(fontSize: 9, color: T.faint)))),
              bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 22, interval: math.max(1, (values.length / 5).ceilToDouble()), getTitlesWidget: (v, _) {
                final i = v.toInt();
                return Text(i >= 0 && i < labels.length ? labels[i] : '', style: const TextStyle(fontSize: 9, color: T.faint));
              })),
            ),
            lineTouchData: LineTouchData(touchTooltipData: LineTouchTooltipData(getTooltipColor: (_) => T.ink, getTooltipItems: (items) => [for (final it in items) LineTooltipItem(fmt(it.y), const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11))])),
            lineBarsData: [
              LineChartBarData(
                spots: spots, isCurved: true, curveSmoothness: .3, color: color, barWidth: 3,
                dotData: const FlDotData(show: false),
                belowBarData: BarAreaData(show: true, gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: .22), color.withValues(alpha: 0)])),
              ),
            ],
          )),
        ),
      ]),
    );
  }
}

/// Tinted icon tile used in the speciality grid.
/// How many speciality tiles fit across a given width. Three on a phone, so a
/// whole word like "Paediatrics" fits on one line; up to six on a desktop.
int specialityColumns(double width) => (width / 108).floor().clamp(3, 6);

class SpecialityTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? count;
  final Color tint;
  final VoidCallback? onTap;
  const SpecialityTile({super.key, required this.icon, required this.label, this.count, this.tint = T.brand, this.onTap});
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
          decoration: BoxDecoration(color: tint.withValues(alpha: .08), borderRadius: BorderRadius.circular(18), border: Border.all(color: tint.withValues(alpha: .14))),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Container(
              width: 42, height: 42,
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(13), boxShadow: [BoxShadow(color: tint.withValues(alpha: .16), blurRadius: 10, offset: const Offset(0, 4))]),
              child: Icon(icon, size: 21, color: tint),
            ),
            const SizedBox(height: 9),
            // One line, never "Cardiolo / gy": the label shrinks to fit its tile
            // instead of wrapping, so the grid stays tidy at every width and in
            // every language.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label, textAlign: TextAlign.center, maxLines: 1, softWrap: false, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: T.ink, height: 1.15)),
            ),
            if (count != null) ...[
              const SizedBox(height: 2),
              Text(count!, style: const TextStyle(fontSize: 9.5, color: T.muted, fontWeight: FontWeight.w600)),
            ],
          ]),
        ),
      );
}

/// Doctor card with photo-style avatar, speciality, rating and a book action.
class DoctorCard extends StatelessWidget {
  final Map doctor;
  final VoidCallback? onTap;
  final bool compact;
  const DoctorCard({super.key, required this.doctor, this.onTap, this.compact = false});
  @override
  Widget build(BuildContext context) {
    final name = (doctor['name'] ?? 'Doctor').toString();
    final spec = (doctor['specialty'] ?? doctor['speciality'] ?? 'General physician').toString();
    final exp = doctor['experience_years'] ?? doctor['experience'];
    final fee = doctor['fee'];
    final rating = (doctor['rating'] ?? 4.8);
    final online = doctor['online'] == true || doctor['available'] == true;
    return InkWell(
      borderRadius: BorderRadius.circular(T.rLg),
      onTap: onTap,
      child: Container(
        width: compact ? 210 : null,
        padding: const EdgeInsets.all(13),
        decoration: T.card(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Stack(children: [
              Container(
                width: 54, height: 54,
                decoration: BoxDecoration(gradient: T.grad, borderRadius: BorderRadius.circular(16)),
                alignment: Alignment.center,
                child: Text(_initials(name), style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900)),
              ),
              if (online) Positioned(right: 0, bottom: 0, child: Container(width: 13, height: 13, decoration: BoxDecoration(color: T.green, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2.2)))),
            ]),
            const SizedBox(width: 11),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: T.ink, letterSpacing: -.2)),
              const SizedBox(height: 2),
              Text(spec, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: T.muted, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                  decoration: BoxDecoration(color: T.amberSoft, borderRadius: BorderRadius.circular(7)),
                  child: Row(children: [
                    const Icon(Icons.star_rounded, size: 12, color: T.amber),
                    const SizedBox(width: 2),
                    Text(rating.toString(), style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: T.amber)),
                  ]),
                ),
                if (exp != null) ...[
                  const SizedBox(width: 6),
                  Text('${exp}y exp', style: const TextStyle(fontSize: 10, color: T.faint, fontWeight: FontWeight.w600)),
                ],
              ]),
            ])),
          ]),
          const SizedBox(height: 11),
          Row(children: [
            Expanded(child: Text(fee == null ? 'OPD' : '₹$fee', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: T.ink))),
            InkWell(
              borderRadius: BorderRadius.circular(11),
              onTap: onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: T.brand, borderRadius: BorderRadius.circular(11)),
                child: const Text('Book', style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

String _initials(String n) {
  final parts = n.replaceAll(RegExp(r'[^A-Za-z ]'), '').trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (parts.isEmpty) return 'D';
  if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
  return (parts.first.substring(0, 1) + parts.last.substring(0, 1)).toUpperCase();
}

/// Day strip + time slots, the "Create schedule" block from the reference.
class DayStrip extends StatelessWidget {
  final DateTime selected;
  final ValueChanged<DateTime> onPick;
  final int days;
  const DayStrip({super.key, required this.selected, required this.onPick, this.days = 7});
  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    return SizedBox(
      height: 74,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: days,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (c, i) {
          final d = DateTime(today.year, today.month, today.day).add(Duration(days: i));
          final on = d.year == selected.year && d.month == selected.month && d.day == selected.day;
          return InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => onPick(d),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 54,
              decoration: BoxDecoration(
                color: on ? T.brand : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: on ? T.brand : T.line),
                boxShadow: on ? [BoxShadow(color: T.brand.withValues(alpha: .28), blurRadius: 14, offset: const Offset(0, 6))] : null,
              ),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(_dow[d.weekday % 7], style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: on ? Colors.white70 : T.muted)),
                const SizedBox(height: 4),
                Text('${d.day}', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: on ? Colors.white : T.ink)),
              ]),
            ),
          );
        },
      ),
    );
  }
}

const _dow = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/// Rounded choice chip with an optional selected state.
class PickChip extends StatelessWidget {
  final String label;
  final bool on;
  final VoidCallback? onTap;
  final IconData? icon;
  const PickChip(this.label, {super.key, this.on = false, this.onTap, this.icon});
  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            color: on ? T.brand : Colors.white,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: on ? T.brand : T.line),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 14, color: on ? Colors.white : T.muted), const SizedBox(width: 6)],
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: on ? Colors.white : T.ink2)),
          ]),
        ),
      );
}
