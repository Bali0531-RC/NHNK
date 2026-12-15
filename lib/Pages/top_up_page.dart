import 'package:flutter/material.dart';

import '../API/neptun_extras_api.dart';
import '../Misc/copy_row.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../storage.dart';

class TopUpPage extends StatefulWidget {
  const TopUpPage({super.key});

  @override
  State<TopUpPage> createState() => _TopUpPageState();
}

class _TopUpPageState extends State<TopUpPage> {
  CollectiveAccount? _collective;
  StudentProfile? _profile;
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
    final results = await Future.wait<dynamic>([
      NeptunExtrasApi.getCollectiveAccount(force: force),
      NeptunExtrasApi.getProfile(force: force),
    ]);
    if (!mounted) return;
    setState(() {
      _collective = results[0] as CollectiveAccount?;
      _profile = results[1] as StudentProfile?;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    // Only the university's collection account. The profile's bankAccount is the
    // student's own (where scholarships are paid), and showing it as the
    // beneficiary would have them transfer money to themselves.
    final bankAccount = _collective?.bankAccount ?? '';
    final neptunCode = (_profile?.code.isNotEmpty ?? false)
        ? _profile!.code
        : (DataCache.getUsername() ?? '');

    return Scaffold(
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
          _t('Utalási adatok', 'Top up & Transfer'),
          style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold, fontSize: 20),
        ),
      ),
      body: RefreshIndicator(
        color: theme.secondary,
        backgroundColor: theme.rootBackground,
        onRefresh: () async {
          AppHaptics.lightImpact();
          await _load(force: true);
        },
        child: _loading && _collective == null && _profile == null
            ? Center(child: CircularProgressIndicator(color: theme.secondary))
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: theme.secondary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(AppRadius.large),
                      border: Border.all(color: theme.secondary.withValues(alpha: 0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.account_balance_wallet_rounded, color: theme.secondary, size: 22),
                            const SizedBox(width: 10),
                            Text(
                              _t('Gyűjtőszámla egyenlege', 'Collective account balance'),
                              style: TextStyle(
                                color: AppColors.mutedText(0.65),
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _collective != null
                                ? NeptunExtrasApi.formatMoney(_collective!.balance, _collective!.currency)
                                : _t('Nem érhető el', 'Unavailable'),
                            style: TextStyle(
                              color: theme.textColor,
                              fontSize: 30,
                              fontWeight: FontWeight.w900,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    _t('Átutalási adatok', 'Bank transfer details'),
                    style: TextStyle(
                      color: theme.secondary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (bankAccount.isNotEmpty) ...[
                    CopyRow(
                      label: _t('Kedvezményezett bankszámlaszáma', 'Beneficiary bank account'),
                      value: bankAccount,
                      icon: Icons.account_balance_rounded,
                    ),
                    const SizedBox(height: 12),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: theme.textColor.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(AppRadius.medium),
                      ),
                      child: Text(
                        _t(
                          'Az intézmény nem adott meg gyűjtőszámla-számot az API-n keresztül.',
                          'Your institution did not provide a collective bank account number via the API.',
                        ),
                        style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 13),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (neptunCode.isNotEmpty) ...[
                    CopyRow(
                      label: _t('Közlemény (Neptun-kód)', 'Payment reference (Neptun code)'),
                      value: neptunCode,
                      icon: Icons.badge_rounded,
                    ),
                    const SizedBox(height: 16),
                  ],
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: theme.textColor.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(AppRadius.medium),
                      border: Border.all(color: theme.textColor.withValues(alpha: 0.08)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline_rounded, color: theme.secondary, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _t(
                              'Átutaláskor a közlemény rovatba mindig írd be a Neptun-kódodat, hogy az összeg automatikusan jóváíródjon a gyűjtőszámládon.',
                              'Always include your Neptun code in the transfer comment/reference so the payment is credited to your collective account.',
                            ),
                            style: TextStyle(
                              color: AppColors.mutedText(0.7),
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
