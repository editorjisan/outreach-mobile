import 'package:flutter/cupertino.dart';

/// Brand colours (Editor Jisan): orange, deep dark, emerald.
class Brand {
  static const orange = Color(0xFFFD6339);
  static const emerald = Color(0xFF10B981);
  static const red = Color(0xFFFF3B30);
  static const dark = Color(0xFF0B0D11);
  static const dark2 = Color(0xFF111318);
  static const card2 = Color(0xFF1A1D24);
}

bool isDark(BuildContext c) => CupertinoTheme.brightnessOf(c) == Brightness.dark;
Color cardColor(BuildContext c) => isDark(c) ? Brand.dark2 : CupertinoColors.white;
Color subText(BuildContext c) => CupertinoColors.secondaryLabel.resolveFrom(c);
Color hair(BuildContext c) => CupertinoColors.separator.resolveFrom(c);

class Dot extends StatelessWidget {
  final Color color;
  final double size;
  final bool glow;
  const Dot(this.color, {super.key, this.size = 9, this.glow = true});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle, boxShadow: glow ? [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 6, spreadRadius: 1)] : null),
      );
}

class CardBox extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets margin;
  final VoidCallback? onTap;
  const CardBox({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 12), this.onTap});
  @override
  Widget build(BuildContext context) {
    final box = Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: cardColor(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: hair(context).withValues(alpha: 0.4), width: 0.5),
        boxShadow: isDark(context) ? null : [BoxShadow(color: const Color(0x0F000000), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      child: child,
    );
    return onTap == null ? box : GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: box);
  }
}

class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
        child: Row(children: [
          Expanded(child: Text(text.toUpperCase(), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: 0.6, color: subText(context)))),
          if (trailing != null) trailing!,
        ]),
      );
}

class Pill extends StatelessWidget {
  final String text;
  final Color color;
  const Pill(this.text, {super.key, this.color = Brand.emerald});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
        child: Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
      );
}

class Avatar extends StatelessWidget {
  final String seed;
  final String label;
  final double size;
  const Avatar(this.seed, this.label, {super.key, this.size = 38});
  @override
  Widget build(BuildContext context) {
    var h = 0;
    for (final c in seed.codeUnits) {
      h = (h * 31 + c) % 360;
    }
    final color = HSLColor.fromAHSL(1, h.toDouble(), 0.52, 0.46).toColor();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Text(label.isEmpty ? '?' : label.trim()[0].toUpperCase(), style: TextStyle(color: CupertinoColors.white, fontWeight: FontWeight.w600, fontSize: size * 0.42)),
    );
  }
}

class Meter extends StatelessWidget {
  final String label;
  final int value, max;
  const Meter(this.label, this.value, this.max, {super.key});
  @override
  Widget build(BuildContext context) {
    final pct = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    final full = value >= max;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        SizedBox(width: 86, child: Text(label, style: TextStyle(color: subText(context), fontSize: 13.5))),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: Stack(children: [
              Container(height: 7, color: hair(context).withValues(alpha: 0.35)),
              FractionallySizedBox(widthFactor: pct, child: Container(height: 7, color: full ? Brand.orange : Brand.emerald)),
            ]),
          ),
        ),
        SizedBox(width: 56, child: Text('$value/$max', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5))),
      ]),
    );
  }
}

String stripHtml(String html) => html
    .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
    .replaceAll(RegExp(r'<div class="oa-sig">[\s\S]*$', caseSensitive: false), '')
    .replaceAll(RegExp(r'<br\s*/?>|</div>|</p>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

Future<void> showMessage(BuildContext context, String title, [String? message]) => showCupertinoDialog(
      context: context,
      builder: (c) => CupertinoAlertDialog(
        title: Text(title),
        content: message == null ? null : Padding(padding: const EdgeInsets.only(top: 6), child: Text(message)),
        actions: [CupertinoDialogAction(isDefaultAction: true, onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );

Future<bool> confirm(BuildContext context, String title, String message, {String ok = 'OK', bool destructive = false}) async {
  final r = await showCupertinoDialog<bool>(
    context: context,
    builder: (c) => CupertinoAlertDialog(
      title: Text(title),
      content: Padding(padding: const EdgeInsets.only(top: 6), child: Text(message)),
      actions: [
        CupertinoDialogAction(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        CupertinoDialogAction(isDestructiveAction: destructive, isDefaultAction: !destructive, onPressed: () => Navigator.pop(c, true), child: Text(ok)),
      ],
    ),
  );
  return r == true;
}

void toast(BuildContext context, String text, {bool error = false}) {
  final overlay = Overlay.of(context);
  late OverlayEntry e;
  e = OverlayEntry(
    builder: (c) => Positioned(
      left: 24,
      right: 24,
      bottom: 110,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            decoration: BoxDecoration(color: error ? Brand.red : const Color(0xEE1D1D1F), borderRadius: BorderRadius.circular(99)),
            child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: CupertinoColors.white, fontSize: 14, decoration: TextDecoration.none, fontWeight: FontWeight.w500)),
          ),
        ),
      ),
    ),
  );
  overlay.insert(e);
  Future.delayed(Duration(milliseconds: error ? 4200 : 2600), e.remove);
}
