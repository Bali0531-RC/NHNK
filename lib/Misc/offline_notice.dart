import 'package:flutter/material.dart';
import '../colors.dart';
import '../haptics.dart';
import '../language.dart';
import '../neptun_outage_watch.dart';
import '../storage.dart' as storage;

/// Compiled in rather than read from a language pack, for the same reason as the demo
/// banner: packs are downloaded at runtime and must not be able to rewrite a warning.
String _offlineText(String hu, String en) =>
    AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

String _ageLabel(DateTime? updated) {
  if (updated == null) {
    return _offlineText('mentett adatok', 'saved data');
  }
  final diff = DateTime.now().difference(updated);
  if (diff.inMinutes < 2) {
    return _offlineText('az imént frissítve', 'updated just now');
  }
  if (diff.inHours < 1) {
    return _offlineText('${diff.inMinutes} perce frissítve', 'updated ${diff.inMinutes} min ago');
  }
  if (diff.inDays < 1) {
    return _offlineText('${diff.inHours} órája frissítve', 'updated ${diff.inHours}h ago');
  }
  return _offlineText('${diff.inDays} napja frissítve', 'updated ${diff.inDays}d ago');
}

/// Shown while there is no connection or during a Neptun server outage, so
/// stale figures are never mistaken for live ones and users can opt into a
/// recovery alert.
class OfflineBanner extends StatelessWidget {
  final DateTime? lastUpdated;
  const OfflineBanner({super.key, this.lastUpdated});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        NeptunOutageWatch.outageNotifier,
        NeptunOutageWatch.watchingNotifier,
      ]),
      builder: (context, _) {
        final hasNetwork = storage.DataCache.getHasNetwork();
        final isOutage = NeptunOutageWatch.isServerOutage;
        final isWatching = NeptunOutageWatch.isWatching;
        if (hasNetwork && !isOutage && !isWatching) {
          return const SizedBox.shrink();
        }

        final canOfferWatch = !(storage.DataCache.getIsDemoAccount() ?? false) &&
            !(storage.DataCache.getHasICSFile() ?? false);
        final theme = AppColors.getTheme();
        final headline = !hasNetwork
            ? _offlineText('NINCS INTERNET', 'OFFLINE')
            : _offlineText('NEPTUN NEM ELÉRHETŐ', 'NEPTUN UNREACHABLE');

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          color: theme.errorRed.withValues(alpha: 0.14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                hasNetwork ? Icons.dns_outlined : Icons.cloud_off_rounded,
                size: 16,
                color: theme.textColor.withValues(alpha: 0.8),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '$headline — ${_ageLabel(lastUpdated)}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: theme.textColor.withValues(alpha: 0.85),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
              if (canOfferWatch) ...[
                const SizedBox(width: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  onTap: () async {
                    AppHaptics.lightImpact();
                    if (isWatching) {
                      await NeptunOutageWatch.stopWatch();
                    } else {
                      await NeptunOutageWatch.startWatch();
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: isWatching
                          ? theme.secondary.withValues(alpha: 0.22)
                          : theme.textColor.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      border: Border.all(
                        color: isWatching
                            ? theme.secondary.withValues(alpha: 0.65)
                            : theme.textColor.withValues(alpha: 0.2),
                      ),
                    ),
                    child: Text(
                      isWatching
                          ? _offlineText('Figyelés aktív ✓', 'Watching ✓')
                          : _offlineText('Értesíts, ha visszatér', 'Notify when back'),
                      style: TextStyle(
                        color: theme.textColor.withValues(alpha: 0.92),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
