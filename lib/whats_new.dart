/// "What's new" content model and the rules for when it is shown.
///
/// Deliberately free of Flutter and network code so it can be unit tested and so
/// the JSON format stays easy for another client to reuse. The files themselves
/// live in `whats-new/` in the repository, see `whats-new/README.md`.
library;

import 'dart:convert';

/// Where the content is served from. The path is pinned so a compromised or
/// mistyped URL inside a JSON file cannot make the app fetch from elsewhere.
const String whatsNewRepoOwner = 'Bali0531-RC';
const String whatsNewRepoName = 'NHNK';
const String whatsNewBranch = 'main';
const String whatsNewHost = 'raw.githubusercontent.com';
const String whatsNewBasePath = '/$whatsNewRepoOwner/$whatsNewRepoName/$whatsNewBranch/whats-new/';

Uri whatsNewIndexUri() => Uri.https(whatsNewHost, '${whatsNewBasePath}index.json');

Uri whatsNewEntryUri(String version) => Uri.https(whatsNewHost, '$whatsNewBasePath$version.json');

/// Media may only come from this repository's `whats-new/` folder.
bool isTrustedWhatsNewUrl(String? url) {
  if (url == null) return false;
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  return uri.scheme == 'https' &&
      uri.host == whatsNewHost &&
      uri.userInfo.isEmpty &&
      !uri.hasPort &&
      uri.path.startsWith(whatsNewBasePath) &&
      !uri.path.contains('..');
}

/// Versions are used to build a URL, so only plain dotted numbers are accepted.
bool isValidVersion(String? v) => v != null && RegExp(r'^\d{1,4}(\.\d{1,4}){1,3}$').hasMatch(v);

/// The release an app version belongs to: "2.1.2-dev+51" and "2.1.2+51" are both
/// "2.1.2", so a pre-release build shows the notes of the release it leads up to.
String releaseVersionOf(String appVersion) => appVersion.trim().split(RegExp(r'[-+]')).first;

/// The versions from the index that someone running [appVersion] may see in the
/// history: nothing newer than their own release. Notes can then be listed in the
/// index before a release ships without showing up for people on older versions.
/// An unreadable app version leaves the list unfiltered.
List<String> versionsVisibleTo(List<String> versions, String appVersion) {
  final current = releaseVersionOf(appVersion);
  if (!isValidVersion(current)) return versions;
  return [for (final v in versions) if (compareVersions(v, current) <= 0) v];
}

/// -1, 0 or 1 like [Comparable.compareTo]. Missing parts count as 0.
int compareVersions(String a, String b) {
  final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < n; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x < y ? -1 : 1;
  }
  return 0;
}

/// Text in several languages. Falls back to English, then to whatever exists,
/// so a missing translation never leaves a blank slide.
class LocalizedText {
  final Map<String, String> _values;
  const LocalizedText(this._values);

  static LocalizedText? parse(Object? raw) {
    if (raw is String) return raw.trim().isEmpty ? null : LocalizedText({'en': raw.trim()});
    if (raw is! Map) return null;
    final out = <String, String>{};
    raw.forEach((k, v) {
      if (k is String && v is String && v.trim().isNotEmpty) out[k.toLowerCase()] = v.trim();
    });
    return out.isEmpty ? null : LocalizedText(out);
  }

  String resolve(String langCode) {
    final code = langCode.toLowerCase();
    final short = code.split(RegExp(r'[-_]')).first;
    return _values[code] ?? _values[short] ?? _values['en'] ?? _values.values.first;
  }

  Map<String, String> toJson() => Map.of(_values);
}

enum WhatsNewMediaType { image, gif }

class WhatsNewMedia {
  final WhatsNewMediaType type;
  final String url;

  /// width / height, used to reserve space so the layout does not jump when the
  /// picture arrives.
  final double aspect;

  const WhatsNewMedia({required this.type, required this.url, required this.aspect});

  static WhatsNewMedia? parse(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url'];
    if (url is! String || !isTrustedWhatsNewUrl(url)) return null;
    final type = raw['type'] == 'gif' || url.toLowerCase().endsWith('.gif')
        ? WhatsNewMediaType.gif
        : WhatsNewMediaType.image;
    final a = raw['aspect'];
    final aspect = a is num && a >= 0.3 && a <= 3.0 ? a.toDouble() : 16 / 9;
    return WhatsNewMedia(type: type, url: url, aspect: aspect);
  }

  Map<String, Object> toJson() => {
        'type': type == WhatsNewMediaType.gif ? 'gif' : 'image',
        'url': url,
        'aspect': aspect,
      };
}

class WhatsNewSlide {
  final LocalizedText title;
  final LocalizedText? body;
  final WhatsNewMedia? media;

  /// Name from [whatsNewIcons] in the UI, shown when a slide has no media.
  final String? icon;

  const WhatsNewSlide({required this.title, this.body, this.media, this.icon});

  static WhatsNewSlide? parse(Object? raw) {
    if (raw is! Map) return null;
    final title = LocalizedText.parse(raw['title']);
    if (title == null) return null;
    final icon = raw['icon'];
    return WhatsNewSlide(
      title: title,
      body: LocalizedText.parse(raw['body']),
      media: WhatsNewMedia.parse(raw['media']),
      icon: icon is String ? icon : null,
    );
  }

  Map<String, Object> toJson() => {
        'title': title.toJson(),
        if (body != null) 'body': body!.toJson(),
        if (media != null) 'media': media!.toJson(),
        if (icon != null) 'icon': icon!,
      };
}

class WhatsNewEntry {
  final String version;
  final String? date;
  final LocalizedText? headline;
  final List<WhatsNewSlide> slides;

  const WhatsNewEntry({required this.version, this.date, this.headline, required this.slides});

  /// Returns null for anything unusable. Bad slides are dropped rather than
  /// failing the whole entry, so one typo does not hide a release's notes.
  static WhatsNewEntry? parse(String source, {String? expectedVersion}) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final version = decoded['version'];
    if (!isValidVersion(version is String ? version : null)) return null;
    if (expectedVersion != null && version != expectedVersion) return null;
    final rawSlides = decoded['slides'];
    if (rawSlides is! List) return null;
    final slides = <WhatsNewSlide>[
      for (final s in rawSlides.take(12))
        if (WhatsNewSlide.parse(s) case final slide?) slide,
    ];
    if (slides.isEmpty) return null;
    final date = decoded['date'];
    return WhatsNewEntry(
      version: version as String,
      date: date is String && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ? date : null,
      headline: LocalizedText.parse(decoded['headline']),
      slides: slides,
    );
  }

  String toSource() => jsonEncode({
        'version': version,
        if (date != null) 'date': date,
        if (headline != null) 'headline': headline!.toJson(),
        'slides': [for (final s in slides) s.toJson()],
      });
}

/// Newest first. Invalid versions are dropped and duplicates removed.
List<String> parseWhatsNewIndex(String source) {
  final Object? decoded;
  try {
    decoded = jsonDecode(source);
  } catch (_) {
    return const [];
  }
  final raw = decoded is Map ? decoded['versions'] : null;
  if (raw is! List) return const [];
  final versions = <String>{
    for (final v in raw)
      if (v is String && isValidVersion(v)) v,
  }.toList();
  versions.sort((a, b) => compareVersions(b, a));
  return versions;
}

enum WhatsNewDecision {
  /// Nothing to do: already seen, or this is a downgrade.
  skip,

  /// First ever run. Record the version without showing anything, the user is
  /// still in onboarding and has nothing "new" to catch up on.
  recordSilently,

  /// Updated since the last run: show the notes for [current].
  show,
}

/// [lastSeen] is the version stored the last time the popup was handled, or null
/// when the app has never recorded one.
///
/// [hadPriorData] distinguishes a fresh install from an update of a build that
/// predates this feature, which also has no stored version.
WhatsNewDecision decideWhatsNew({
  required String current,
  required String? lastSeen,
  required bool hadPriorData,
}) {
  if (!isValidVersion(current)) return WhatsNewDecision.skip;
  if (lastSeen == null) {
    return hadPriorData ? WhatsNewDecision.show : WhatsNewDecision.recordSilently;
  }
  return compareVersions(current, lastSeen) > 0 ? WhatsNewDecision.show : WhatsNewDecision.skip;
}
