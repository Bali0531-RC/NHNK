import 'package:flutter/material.dart';

import '../API/neptun_extras_api.dart';
import '../Misc/neptun_item_list.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';

class QuestionnairesPage extends StatefulWidget {
  const QuestionnairesPage({super.key});

  @override
  State<QuestionnairesPage> createState() => _QuestionnairesPageState();
}

class _QuestionnairesPageState extends State<QuestionnairesPage> {
  List<NeptunListItem> _open = const [];
  List<NeptunListItem> _finished = const [];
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
      NeptunExtrasApi.getQuestionnaires(finished: false, force: force),
      NeptunExtrasApi.getQuestionnaires(finished: true, force: force),
    ]);
    if (!mounted) return;
    setState(() {
      _open = results[0];
      _finished = results[1];
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();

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
            _t('Kérdőívek', 'Questionnaires'),
            style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 20),
          ),
          bottom: TabBar(
            labelColor: theme.secondary,
            unselectedLabelColor: AppColors.mutedText(0.55),
            indicatorColor: theme.secondary,
            tabs: [
              _fitTab(_t('Kitöltendő (${_open.length})', 'To fill (${_open.length})')),
              _fitTab(_t('Kitöltött (${_finished.length})', 'Filled (${_finished.length})')),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            NeptunItemList(
              items: _open,
              loading: _loading,
              onRefresh: () => _load(force: true),
              emptyText: _t('Nincsenek kitöltendő kérdőívek.', 'No questionnaires to fill.'),
              emptyIcon: Icons.quiz_outlined,
            ),
            NeptunItemList(
              items: _finished,
              loading: _loading,
              onRefresh: () => _load(force: true),
              emptyText: _t('Még nincs kitöltött kérdőív.', 'No filled questionnaires yet.'),
              emptyIcon: Icons.task_alt_rounded,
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
