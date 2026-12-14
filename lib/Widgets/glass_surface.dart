import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../colors.dart';

/// Experimental "Liquid Glass" style. Off by default; when off every widget in this
/// file renders exactly the plain surface it replaces, with no BackdropFilter in the tree.
class LiquidGlass {
  /// Set from the saved preference at startup and by the settings switch.
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);

  /// Whether glass should be drawn under [context]. Registers a dependency, so widgets
  /// calling this rebuild when the switch is flipped. High-contrast mode always gets
  /// the solid surfaces: translucency is exactly what that setting asks to avoid.
  static bool of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LiquidGlassScope>();
    final on = scope?.notifier?.value ?? enabled.value;
    if (!on) return false;
    return !(MediaQuery.maybeHighContrastOf(context) ?? false);
  }
}

/// Puts [LiquidGlass.enabled] into the tree so that [LiquidGlass.of] callers rebuild.
class LiquidGlassScope extends InheritedNotifier<ValueNotifier<bool>> {
  LiquidGlassScope({super.key, ValueNotifier<bool>? notifier, required super.child})
      : super(notifier: notifier ?? LiquidGlass.enabled);
}

/// A surface that is a plain coloured box normally, and frosted glass when the
/// experimental style is on: a clipped blur of what is behind it, a translucent tint
/// of the theme surface, a light rim with a specular highlight along the top edge and
/// a soft shadow.
///
/// Only meant for a handful of chrome surfaces (bars, drawer, sheets, popups), never
/// for list items: every blur is an extra offscreen pass.
class GlassSurface extends StatelessWidget {
  final Widget child;

  /// Colour of the plain surface, and the base of the glass tint. Defaults to the
  /// theme background.
  final Color? color;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry? padding;
  final double? width;

  /// Overrides used only when glass is on, e.g. to make a docked bar float.
  final BorderRadius? glassBorderRadius;
  final EdgeInsetsGeometry? glassMargin;

  /// Blur strength. A moderate value: enough to read as frosted, cheap enough to run.
  final double sigma;

  /// False where whatever is behind is already blurred, to skip a second pass.
  final bool blur;

  /// Forces the style on or off regardless of the setting (tests, previews).
  final bool? enabled;

  /// Outline for the plain surface; glass draws its own rim instead.
  final BoxBorder? border;

  const GlassSurface({
    super.key,
    required this.child,
    this.color,
    this.borderRadius = BorderRadius.zero,
    this.margin,
    this.padding,
    this.width,
    this.glassBorderRadius,
    this.glassMargin,
    this.sigma = 16,
    this.blur = true,
    this.enabled,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final base = color ?? theme.rootBackground;
    final on = enabled ?? LiquidGlass.of(context);
    if (!on) {
      return Container(
        width: width,
        margin: margin,
        padding: padding,
        decoration: BoxDecoration(color: base, borderRadius: borderRadius, border: border),
        child: child,
      );
    }

    final dark = theme.basedOnDark;
    final radius = glassBorderRadius ?? borderRadius;
    // Opaque enough that text on the bar keeps its contrast over busy content.
    final tint = base.withValues(alpha: dark ? 0.62 : 0.55);
    final rim = Colors.white.withValues(alpha: dark ? 0.16 : 0.55);
    final highlight = Colors.white.withValues(alpha: dark ? 0.10 : 0.35);

    Widget glass = DecoratedBox(
      decoration: BoxDecoration(
        color: tint,
        borderRadius: radius,
        border: Border.all(color: rim, width: 0.8),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.35, 1.0],
          colors: [highlight, highlight.withValues(alpha: 0), Colors.transparent],
        ),
      ),
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
    if (blur) {
      glass = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: glass,
      );
    }
    return Container(
      width: width,
      margin: glassMargin ?? margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.30 : 0.12),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      // The clip bounds the blur to the surface; without it BackdropFilter would
      // filter everything up to the next clip.
      child: ClipRRect(borderRadius: radius, child: glass),
    );
  }
}

/// Insets a page body should keep clear because glass bars float over it. Zero when
/// the style is off, so call sites can apply it unconditionally.
class GlassInsets extends InheritedWidget {
  final EdgeInsets insets;
  const GlassInsets({super.key, required this.insets, required super.child});

  static EdgeInsets of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassInsets>()?.insets ?? EdgeInsets.zero;

  @override
  bool updateShouldNotify(GlassInsets oldWidget) => insets != oldWidget.insets;
}

/// Header / body / footer layout of the home tabs.
///
/// Off: exactly the old Column (header widgets, the body expanded, footer widgets).
/// On: the body fills the page and scrolls under a glass header and a floating glass
/// footer; their measured heights reach the body as [GlassInsets] (and through the
/// [body] builder) so nothing ends up hidden behind them.
class GlassPageLayout extends StatefulWidget {
  final List<Widget> header;
  final Widget Function(BuildContext context, EdgeInsets insets) body;
  final Widget footer;

  /// Hairline shown between body and footer only in the plain layout.
  final Widget? footerDivider;

  const GlassPageLayout({
    super.key,
    required this.header,
    required this.body,
    required this.footer,
    this.footerDivider,
  });

  @override
  State<GlassPageLayout> createState() => _GlassPageLayoutState();
}

class _GlassPageLayoutState extends State<GlassPageLayout> {
  double _headerHeight = 0;
  double _footerHeight = 0;

  @override
  Widget build(BuildContext context) {
    if (!LiquidGlass.of(context)) {
      return Column(
        children: [
          ...widget.header,
          Expanded(child: widget.body(context, EdgeInsets.zero)),
          if (widget.footerDivider != null) widget.footerDivider!,
          widget.footer,
        ],
      );
    }
    final insets = EdgeInsets.only(top: _headerHeight, bottom: _footerHeight);
    return Stack(
      children: [
        Positioned.fill(
          child: GlassInsets(
            insets: insets,
            child: Builder(builder: (ctx) => widget.body(ctx, insets)),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _SizeReporter(
            onSize: (s) => _update(header: s.height),
            child: GlassSurface(
              enabled: true,
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(AppRadius.large)),
              child: Column(mainAxisSize: MainAxisSize.min, children: widget.header),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _SizeReporter(
            onSize: (s) => _update(footer: s.height),
            child: widget.footer,
          ),
        ),
      ],
    );
  }

  void _update({double? header, double? footer}) {
    final h = header ?? _headerHeight;
    final f = footer ?? _footerHeight;
    if (h == _headerHeight && f == _footerHeight) return;
    if (!mounted) return;
    setState(() {
      _headerHeight = h;
      _footerHeight = f;
    });
  }
}

/// Reports its child's size after layout, only when it changed.
class _SizeReporter extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onSize;
  const _SizeReporter({required this.onSize, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSizeReporter(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderSizeReporter renderObject) {
    renderObject.onSize = onSize;
  }
}

class _RenderSizeReporter extends RenderProxyBox {
  ValueChanged<Size> onSize;
  Size? _last;
  _RenderSizeReporter(this.onSize);

  @override
  void performLayout() {
    super.performLayout();
    if (size == _last) return;
    _last = size;
    final reported = size;
    WidgetsBinding.instance.addPostFrameCallback((_) => onSize(reported));
  }
}

/// [showModalBottomSheet] that turns into a glass sheet when the style is on, and is
/// the plain call (same colour, same shape) when it is off.
Future<T?> showGlassAwareBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  BorderRadius borderRadius = const BorderRadius.vertical(top: Radius.circular(AppRadius.large)),
  bool isScrollControlled = false,
}) {
  final base = backgroundColor ?? AppColors.getTheme().rootBackground;
  final glass = LiquidGlass.of(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    backgroundColor: glass ? Colors.transparent : base,
    elevation: glass ? 0 : null,
    shape: RoundedRectangleBorder(borderRadius: borderRadius),
    builder: glass
        ? (ctx) => GlassSurface(enabled: true, color: base, borderRadius: borderRadius, child: builder(ctx))
        : builder,
  );
}
