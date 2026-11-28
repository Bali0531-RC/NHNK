import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../API/neptun_extras_api.dart';
import '../Misc/copy_row.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../storage.dart';
import 'top_up_page.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  StudentProfile? _profile;
  CollectiveAccount? _collective;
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
      NeptunExtrasApi.getProfile(force: force),
      NeptunExtrasApi.getCollectiveAccount(force: force),
    ]);
    if (!mounted) return;
    setState(() {
      _profile = results[0] as StudentProfile?;
      _collective = results[1] as CollectiveAccount?;
      _loading = false;
    });
  }

  Uint8List? _decodeAvatar(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final clean = raw.contains(',') ? raw.split(',').last : raw;
      return base64Decode(clean.trim());
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppColors.getTheme();
    final username = DataCache.getUsername() ?? '';
    final profile = _profile;
    final avatarBytes = _decodeAvatar(profile?.avatarBase64);
    final displayName = (profile?.name.isNotEmpty ?? false) ? profile!.name : username;
    final initial = displayName.isNotEmpty ? displayName[0].toUpperCase() : '?';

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
          _t('Adatlap', 'Profile'),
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
        child: _loading && profile == null
            ? Center(child: CircularProgressIndicator(color: theme.secondary))
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: theme.textColor.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(AppRadius.large),
                      border: Border.all(color: theme.textColor.withValues(alpha: 0.08)),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 32,
                          backgroundColor: theme.secondary.withValues(alpha: 0.2),
                          backgroundImage: avatarBytes != null ? MemoryImage(avatarBytes) : null,
                          child: avatarBytes == null
                              ? Text(
                                  initial,
                                  style: TextStyle(
                                    color: theme.secondary,
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800,
                                  ),
                                )
                              : null,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayName,
                                style: TextStyle(
                                  color: theme.textColor,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 18,
                                ),
                              ),
                              if (username.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  username,
                                  style: TextStyle(
                                    color: theme.secondary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.medium),
                    onTap: () {
                      AppHaptics.lightImpact();
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const TopUpPage()),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: theme.secondary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(AppRadius.medium),
                        border: Border.all(color: theme.secondary.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.account_balance_wallet_rounded, color: theme.secondary, size: 22),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _t('Gyűjtőszámla / Utalási adatok', 'Collective account & Top up'),
                                  style: TextStyle(
                                    color: theme.textColor,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _collective != null
                                      ? NeptunExtrasApi.formatMoney(_collective!.balance, _collective!.currency)
                                      : _t('Részletek megnyitása', 'Open transfer details'),
                                  style: TextStyle(color: AppColors.mutedText(0.6), fontSize: 12.5),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: theme.secondary),
                        ],
                      ),
                    ),
                  ),
                  if ((profile?.bankAccount ?? '').isNotEmpty) ...[
                    const SizedBox(height: 14),
                    CopyRow(
                      label: _t('Alapértelmezett bankszámlaszám', 'Default bank account'),
                      value: profile!.bankAccount,
                      icon: Icons.account_balance_rounded,
                    ),
                  ],
                  if ((profile?.rows ?? []).isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Text(
                      _t('Személyes adatok', 'Personal details').toUpperCase(),
                      style: TextStyle(
                        color: theme.secondary,
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: theme.textColor.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(AppRadius.medium),
                        border: Border.all(color: theme.textColor.withValues(alpha: 0.08)),
                      ),
                      child: Column(
                        children: [
                          for (int i = 0; i < profile!.rows.length; i++) ...[
                            if (i > 0)
                              Divider(height: 16, color: theme.textColor.withValues(alpha: 0.06)),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 132,
                                  child: Text(
                                    profile.rows[i].label,
                                    style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 12.5),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    profile.rows[i].value,
                                    style: TextStyle(
                                      color: theme.textColor,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  if ((profile?.documents ?? []).isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Text(
                      _t('Személyes okmányok', 'Personal documents').toUpperCase(),
                      style: TextStyle(
                        color: theme.secondary,
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 10),
                    for (final doc in profile!.documents)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: theme.textColor.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(AppRadius.medium),
                          border: Border.all(color: theme.textColor.withValues(alpha: 0.08)),
                        ),
                        child: Column(
                          children: [
                            for (int i = 0; i < doc.length; i++) ...[
                              if (i > 0) const SizedBox(height: 6),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 132,
                                    child: Text(
                                      doc[i].label,
                                      style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 12.5),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      doc[i].value,
                                      style: TextStyle(
                                        color: theme.textColor,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                  if (profile == null) ...[
                    const SizedBox(height: 40),
                    Center(
                      child: Text(
                        _t(
                          'Az adatlap csak modern Neptun-szerverrel vagy offline gyorsítótárból érhető el.',
                          'Profile data is only available with a modern Neptun server or from offline cache.',
                        ),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.mutedText(0.55), fontSize: 13.5),
                      ),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}
