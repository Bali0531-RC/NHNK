import 'dart:io';
import 'package:flutter/material.dart';
import '../Misc/whats_new_service.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../whats_new.dart';

String _t(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return ((la > lb ? la : lb) + 0.05) / ((la > lb ? lb : la) + 0.05);
}

/// The palette's own `onPrimary` when it reads well on [bg], otherwise black or
/// white, whichever is clearer. Some palettes pair an accent with a label colour
/// that falls short of legible on a filled button.
Color readableOn(Color bg, Color preferred) {
  if (_contrast(preferred, bg) >= 4.5) return preferred;
  return _contrast(Colors.black, bg) >= _contrast(Colors.white, bg) ? Colors.black : Colors.white;
}

/// Icons a content file may ask for by name. Anything unknown gets the sparkle.
const Map<String, IconData> whatsNewIcons = {
  'sparkle': Icons.auto_awesome_rounded,
  'calendar': Icons.calendar_month_rounded,
  'grades': Icons.school_rounded,
  'bell': Icons.notifications_active_rounded,
  'share': Icons.ios_share_rounded,
  'lock': Icons.lock_rounded,
  'mail': Icons.mail_rounded,
  'palette': Icons.palette_rounded,
  'speed': Icons.bolt_rounded,
  'fix': Icons.build_rounded,
  'widget': Icons.widgets_rounded,
  'money': Icons.payments_rounded,
};

class WhatsNewPage extends StatefulWidget {
  final WhatsNewEntry entry;

  /// True when opened from the About page, where "skip" reads as "close".
  final bool replay;

  const WhatsNewPage({super.key, required this.entry, required this.replay});

  static Future<void> open(BuildContext context, WhatsNewEntry entry, {required bool replay}) {
    return Navigator.of(context).push(PageRouteBuilder<void>(
      fullscreenDialog: true,
      transitionDuration: const Duration(milliseconds: 380),
      reverseTransitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (_, __, ___) => WhatsNewPage(entry: entry, replay: replay),
      transitionsBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(curved),
            child: child,
          ),
        );
      },
    ));
  }

  @override
  State<WhatsNewPage> createState() => _WhatsNewPageState();
}

class _WhatsNewPageState extends State<WhatsNewPage> {
  final PageController _controller = PageController();
  double _page = 0;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final p = _controller.page;
      if (p != null && mounted) setState(() => _page = p);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _isLast => _index >= widget.entry.slides.length - 1;

  void _next() {
    AppHaptics.lightImpact();
    if (_isLast) {
      Navigator.of(context).maybePop();
      return;
    }
    final reduce = MediaQuery.of(context).disableAnimations;
    if (reduce) {
      _controller.jumpToPage(_index + 1);
    } else {
      _controller.nextPage(duration: const Duration(milliseconds: 360), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final lang = AppStrings.getCurrentLangCode();
    final entry = widget.entry;
    final headline = entry.headline?.resolve(lang);

    return Scaffold(
      backgroundColor: theme.rootBackground,
      body: Stack(
        children: [
          // Soft glow behind the content, tinted by the accent so every theme looks intentional.
          Positioned(
            top: -140,
            left: -60,
            right: -60,
            child: IgnorePointer(
              child: Container(
                height: 380,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [theme.primary.withValues(alpha: 0.28), theme.primary.withValues(alpha: 0)],
                    radius: 0.75,
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: theme.primary.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.auto_awesome_rounded, size: 14, color: theme.textColor),
                            const SizedBox(width: 6),
                            Text(
                              'v${entry.version}',
                              style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () {
                          AppHaptics.lightImpact();
                          Navigator.of(context).maybePop();
                        },
                        child: Text(
                          widget.replay ? _t('Bezár', 'Close') : _t('Kihagyom', 'Skip'),
                          style: TextStyle(color: AppColors.mutedText(0.75), fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _t('Mi újdonság?', "What's new"),
                          style: TextStyle(color: theme.textColor, fontSize: 30, fontWeight: FontWeight.w800, height: 1.1),
                        ),
                      ),
                      if (headline != null) ...[
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            headline,
                            style: TextStyle(color: AppColors.mutedText(0.7), fontSize: 15, height: 1.35),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    itemCount: entry.slides.length,
                    onPageChanged: (i) {
                      if (i != _index) AppHaptics.lightImpact();
                      setState(() => _index = i);
                    },
                    itemBuilder: (context, i) => _SlideView(
                      slide: entry.slides[i],
                      lang: lang,
                      // How far this page is from the centre, -1..1, for the parallax.
                      offset: (i - _page).clamp(-1.0, 1.0),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            for (var i = 0; i < entry.slides.length; i++)
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 260),
                                curve: Curves.easeOutCubic,
                                margin: const EdgeInsets.only(right: 6),
                                height: 8,
                                width: i == _index ? 26 : 8,
                                decoration: BoxDecoration(
                                  color: i == _index ? theme.primary : theme.textColor.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(AppRadius.pill),
                                ),
                              ),
                          ],
                        ),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: theme.primary,
                          foregroundColor: readableOn(theme.primary, theme.onPrimary),
                          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.pill)),
                        ),
                        onPressed: _next,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: Text(
                            _isLast ? _t('Értem', 'Got it') : _t('Tovább', 'Next'),
                            key: ValueKey(_isLast),
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SlideView extends StatelessWidget {
  final WhatsNewSlide slide;
  final String lang;
  final double offset;

  const _SlideView({required this.slide, required this.lang, required this.offset});

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final body = slide.body?.resolve(lang);
    final reduce = MediaQuery.of(context).disableAnimations;
    final shift = reduce ? 0.0 : offset * 44;
    final fade = reduce ? 1.0 : (1 - offset.abs() * 0.7).clamp(0.0, 1.0);

    return LayoutBuilder(builder: (context, box) {
      return SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight - 34),
          child: Opacity(
            opacity: fade,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Transform.translate(
                  offset: Offset(shift, 0),
                  child: slide.media != null
                      ? _MediaCard(media: slide.media!, fallbackIcon: slide.icon)
                      : _IconHero(icon: slide.icon),
                ),
                const SizedBox(height: 22),
                Transform.translate(
                  offset: Offset(shift * 0.5, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        slide.title.resolve(lang),
                        style: TextStyle(color: theme.textColor, fontSize: 22, fontWeight: FontWeight.w800, height: 1.2),
                      ),
                      if (body != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          body,
                          style: TextStyle(color: AppColors.mutedText(0.8), fontSize: 15.5, height: 1.5),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _IconHero extends StatelessWidget {
  final String? icon;
  const _IconHero({required this.icon});

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.large),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [theme.primary.withValues(alpha: 0.35), theme.secondary.withValues(alpha: 0.18)],
          ),
          border: Border.all(color: theme.textColor.withValues(alpha: 0.08)),
        ),
        child: Center(
          child: Icon(whatsNewIcons[icon] ?? Icons.auto_awesome_rounded, size: 76, color: theme.textColor.withValues(alpha: 0.85)),
        ),
      ),
    );
  }
}

class _MediaCard extends StatefulWidget {
  final WhatsNewMedia media;
  final String? fallbackIcon;
  const _MediaCard({required this.media, required this.fallbackIcon});

  @override
  State<_MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<_MediaCard> {
  late final Future<File?> _file = WhatsNewService.mediaFile(widget.media.url);

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    return FutureBuilder<File?>(
      future: _file,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.done && snap.data == null) {
          // Offline or blocked: the slide still reads fine without its picture.
          return _IconHero(icon: widget.fallbackIcon);
        }
        return AspectRatio(
          aspectRatio: widget.media.aspect,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.large),
              color: theme.textColor.withValues(alpha: 0.06),
              border: Border.all(color: theme.textColor.withValues(alpha: 0.08)),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 24, offset: const Offset(0, 10))],
            ),
            clipBehavior: Clip.antiAlias,
            child: snap.data == null
                ? Center(
                    child: SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(strokeWidth: 2.5, color: theme.primary),
                    ),
                  )
                : Image.file(
                    snap.data!,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    frameBuilder: (context, child, frame, sync) => AnimatedOpacity(
                      opacity: sync || frame != null ? 1 : 0,
                      duration: const Duration(milliseconds: 300),
                      child: child,
                    ),
                    errorBuilder: (_, __, ___) => _IconHero(icon: widget.fallbackIcon),
                  ),
          ),
        );
      },
    );
  }
}

/// Past release notes, reached from the About page.
class WhatsNewHistoryPage extends StatefulWidget {
  const WhatsNewHistoryPage({super.key});

  @override
  State<WhatsNewHistoryPage> createState() => _WhatsNewHistoryPageState();
}

class _WhatsNewHistoryPageState extends State<WhatsNewHistoryPage> {
  late Future<List<String>> _versions = WhatsNewService.loadIndex();
  String? _opening;

  Future<void> _open(String version) async {
    if (_opening != null) return;
    AppHaptics.lightImpact();
    setState(() => _opening = version);
    final loaded = await WhatsNewService.loadEntry(version);
    if (!mounted) return;
    setState(() => _opening = null);
    final entry = loaded.entry;
    if (entry == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(loaded.status == FetchStatus.failed
            ? _t('Nincs kapcsolat, próbáld újra később.', 'No connection, try again later.')
            : _t('Ehhez a verzióhoz nincs leírás.', 'There are no notes for this version.')),
      ));
      return;
    }
    WhatsNewService.prefetch(entry);
    await WhatsNewPage.open(context, entry, replay: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    return Scaffold(
      backgroundColor: theme.rootBackground,
      appBar: AppBar(
        backgroundColor: theme.rootBackground,
        elevation: 0,
        iconTheme: IconThemeData(color: theme.textColor),
        title: Text(_t('Mi újdonság?', "What's new"), style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700)),
      ),
      body: FutureBuilder<List<String>>(
        future: _versions,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return Center(child: CircularProgressIndicator(color: theme.primary));
          }
          final versions = snap.data ?? const <String>[];
          if (versions.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_off_rounded, size: 44, color: AppColors.mutedText(0.5)),
                    const SizedBox(height: 14),
                    Text(
                      _t('Most nem érhetők el a kiadási jegyzetek.', 'Release notes are not available right now.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.mutedText(0.7), fontSize: 15),
                    ),
                    const SizedBox(height: 14),
                    TextButton(
                      onPressed: () => setState(() => _versions = WhatsNewService.loadIndex()),
                      child: Text(_t('Újra', 'Retry')),
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            itemCount: versions.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final v = versions[i];
              return Material(
                color: theme.textColor.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(AppRadius.medium),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.medium),
                  onTap: () => _open(v),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                    child: Row(
                      children: [
                        Icon(Icons.auto_awesome_rounded, size: 20, color: theme.primary),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text('v$v', style: TextStyle(color: theme.textColor, fontWeight: FontWeight.w700, fontSize: 16)),
                        ),
                        if (_opening == v)
                          SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: theme.primary))
                        else
                          Icon(Icons.chevron_right_rounded, color: AppColors.mutedText(0.5)),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
