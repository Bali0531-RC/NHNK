import 'package:flutter/material.dart';

import '../API/neptun_extras_api.dart';
import '../Misc/neptun_item_list.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';

class DocumentsPage extends StatefulWidget {
  const DocumentsPage({super.key});

  @override
  State<DocumentsPage> createState() => _DocumentsPageState();
}

class _DocumentsPageState extends State<DocumentsPage> {
  List<NeptunListItem> _official = const [];
  List<NeptunListItem> _uploaded = const [];
  List<NeptunListItem> _tr = const [];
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
      NeptunExtrasApi.getDocuments(DocumentKind.official, force: force),
      NeptunExtrasApi.getDocuments(DocumentKind.uploaded, force: force),
      NeptunExtrasApi.getDocuments(DocumentKind.tr, force: force),
    ]);
    if (!mounted) return;
    setState(() {
      _official = results[0];
      _uploaded = results[1];
      _tr = results[2];
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();

    return DefaultTabController(
      length: 3,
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
            _t('Dokumentumok', 'Documents'),
            style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 20),
          ),
          bottom: TabBar(
            labelColor: theme.secondary,
            unselectedLabelColor: AppColors.mutedText(0.55),
            indicatorColor: theme.secondary,
            tabs: [
              _fitTab(_t('Hivatalos (${_official.length})', 'Official (${_official.length})')),
              _fitTab(_t('Feltöltött (${_uploaded.length})', 'Uploaded (${_uploaded.length})')),
              _fitTab('TR (${_tr.length})'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            NeptunItemList(
              items: _official,
              loading: _loading,
              onRefresh: () => _load(force: true),
              emptyText: _t('Nincsenek hivatalos dokumentumok.', 'No official documents.'),
              emptyIcon: Icons.folder_open_rounded,
            ),
            NeptunItemList(
              items: _uploaded,
              loading: _loading,
              onRefresh: () => _load(force: true),
              emptyText: _t('Nincsenek feltöltött dokumentumok.', 'No uploaded documents.'),
              emptyIcon: Icons.upload_file_rounded,
            ),
            NeptunItemList(
              items: _tr,
              loading: _loading,
              onRefresh: () => _load(force: true),
              emptyText: _t('Nincsenek TR dokumentumok.', 'No TR documents.'),
              emptyIcon: Icons.article_outlined,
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
