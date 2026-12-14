import 'dart:ui';

import 'package:flutter/material.dart';

import '../Misc/emojirich_text.dart';
import '../Widgets/glass_surface.dart';
import '../colors.dart';
import '../haptics.dart';

/// Opens [builder] as a centred, outlined card over a blurred backdrop, and
/// returns what the card pops with.
///
/// Replaces the old numbered-mode popup system, whose one global handler was
/// shared by every popup. Each popup is its own widget here, receives what it
/// shows as parameters, and closes through its own route, so a page that is
/// replaced underneath it can no longer be popped by mistake.
int _openPopups = 0;

/// True while any popup from [showAppPopup] is on screen, so a second one (the
/// session-renewal 2FA prompt, say) can wait instead of stacking on top.
bool get isAppPopupOpen => _openPopups > 0;

Future<T?> showAppPopup<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
}) async {
  AppHaptics.lightImpact();
  _openPopups++;
  try {
    return await _show<T>(context, builder, dismissible);
  } finally {
    _openPopups--;
  }
}

Future<T?> _show<T>(BuildContext context, WidgetBuilder builder, bool dismissible) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (ctx, _, __) => PopScope(
      canPop: dismissible,
      child: _PopupFrame(child: builder(ctx)),
    ),
    transitionBuilder: (ctx, anim, _, child) {
      final t = Curves.easeOutCubic.transform(anim.value);
      return Stack(children: [
        Positioned.fill(
          child: IgnorePointer(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 12 * t, sigmaY: 12 * t),
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.4 * t)),
            ),
          ),
        ),
        Opacity(
          opacity: t,
          child: Transform.scale(scale: 0.94 + 0.06 * t, child: child),
        ),
      ]);
    },
  );
}

class _PopupFrame extends StatelessWidget {
  final Widget child;
  const _PopupFrame({required this.child});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: Material(
                type: MaterialType.transparency,
                child: GlassSurface(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                  borderRadius: const BorderRadius.all(Radius.circular(AppRadius.large + 8)),
                  border: Border.all(
                    color: AppColors.getTheme().onPrimaryContainer.withValues(alpha: .8),
                    width: 1.5,
                  ),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The emoji-capable title and divider every popup starts with.
class PopupHeader extends StatelessWidget {
  final String title;
  const PopupHeader(this.title, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    return Column(
      children: [
        EmojiRichText(
          text: title,
          defaultStyle: TextStyle(color: theme.textColor, fontWeight: FontWeight.w600, fontSize: 21),
          emojiStyle: TextStyle(color: theme.textColor, fontSize: 19, fontFamily: 'Noto Color Emoji'),
        ),
        Container(
          color: theme.textColor.withValues(alpha: 0.16),
          margin: const EdgeInsets.only(top: 12, bottom: 18),
          height: 1.2,
        ),
      ],
    );
  }
}

/// The outlined accent button that closes or confirms a popup.
class PopupPrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const PopupPrimaryButton({super.key, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: OutlinedButton(
        onPressed: onPressed == null
            ? null
            : () {
                AppHaptics.lightImpact();
                onPressed!();
              },
        style: OutlinedButton.styleFrom(
          foregroundColor: theme.onPrimaryContainer,
          backgroundColor: theme.onPrimaryContainer.withValues(alpha: .12),
          side: BorderSide(color: theme.onPrimaryContainer, width: 1.5),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.large)),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      ),
    );
  }
}
