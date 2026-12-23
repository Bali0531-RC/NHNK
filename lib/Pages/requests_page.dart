import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../API/neptun_extras_api.dart';
import '../Misc/neptun_item_list.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../storage.dart';

class RequestsPage extends StatefulWidget {
  const RequestsPage({super.key});

  @override
  State<RequestsPage> createState() => _RequestsPageState();
}

class _RequestsPageState extends State<RequestsPage> {
  List<NeptunListItem> _templates = const [];
  List<NeptunListItem> _submitted = const [];
  bool _loading = true;

  bool get _hu => AppStrings.getCurrentLangCode() == 'hu';
  String _t(String hu, String en) => _hu ? hu : en;

  @override
  void initState() {
    super.initState();
    _load(force: false);
  }

  Future<void> _load({required bool force}) async {
    if (!mounted) return;
    setState(() => _loading = true);
    final results = await Future.wait<List<NeptunListItem>>([
      NeptunExtrasApi.getRequestTemplates(force: force),
      NeptunExtrasApi.getSubmittedRequests(force: force),
    ]);
    if (!mounted) return;
    setState(() {
      _templates = results[0];
      _submitted = results[1];
      _loading = false;
    });
  }

  Future<void> _openInNeptun() async {
    final rawUrl = (DataCache.getInstituteUrl() ?? '').trim();
    if (rawUrl.isEmpty) return;
    final clean = rawUrl.replaceAll(RegExp(r'/MobileService\.svc$', caseSensitive: false), '');
    final uri = Uri.tryParse(clean);
    if (uri == null) return;
    AppHaptics.lightImpact();
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final isDemo = DataCache.getIsDemoAccount() ?? false;
    final hasUrl = (DataCache.getInstituteUrl() ?? '').isNotEmpty;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: theme.rootBackground,
        appBar: AppBar(
          backgroundColor: theme.rootBackground,
          elevation: 0,
          scrolledUnderElevation: 0,
          leading: IconButton(
            icon: Icon(Icons.arrow_back_rounded, color: theme.textColor),
            tooltip: _t('Vissza', 'Back'),
            onPressed: () {
              AppHaptics.lightImpact();
              Navigator.pop(context);
            },
          ),
          title: Text(
            _t('Kérvények', 'Requests'),
            style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 20),
          ),
          actions: [
            if (!isDemo && hasUrl)
              TextButton.icon(
                onPressed: _openInNeptun,
                icon: Icon(Icons.open_in_new_rounded, size: 17, color: theme.secondary),
                label: Text(
                  _t('Neptun', 'Neptun'),
                  style: TextStyle(color: theme.secondary, fontWeight: FontWeight.w700),
                ),
              ),
          ],
          bottom: TabBar(
            labelColor: theme.secondary,
            unselectedLabelColor: AppColors.mutedText(0.55),
            indicatorColor: theme.secondary,
            tabs: [
              _fitTab(_t('Elérhető (${_templates.length})', 'Templates (${_templates.length})')),
              _fitTab(_t('Leadott (${_submitted.length})', 'Submitted (${_submitted.length})')),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            NeptunItemList(
              items: _templates,
              loading: _loading,
              onRefresh: () => _load(force: true),
              emptyText: _t('Nincsenek elérhető kérvénysablonok.', 'No request templates available.'),
              emptyIcon: Icons.description_outlined,
            ),
            NeptunItemList(
              items: _submitted,
              loading: _loading,
              onRefresh: () => _load(force: true),
              emptyText: _t('Még nincs leadott kérvényed.', 'No submitted requests yet.'),
              emptyIcon: Icons.inbox_outlined,
            ),
          ],
        ),
      ),
    );
  }
}

/// Keeps the count visible with a large system font.
Widget _fitTab(String label) =>
    Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1)));
