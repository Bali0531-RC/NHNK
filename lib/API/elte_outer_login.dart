import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'diag_log.dart';
import 'elte_http_client_stub.dart'
    if (dart.library.io) 'elte_http_client_io.dart';
import 'totp.dart';

enum ElteAuthStatus { ok, twoFactorRequired, failed, networkError }

class ElteHtmlForm {
  final String action;
  final Map<String, String> hiddenFields;
  final String? codeFieldName;

  const ElteHtmlForm({
    required this.action,
    required this.hiddenFields,
    this.codeFieldName,
  });
}

class EltePendingSession {
  final ElteCookieJar cookies;
  final ElteHtmlForm twoFactorForm;
  final Uri twoFactorPageUri;
  final String fallbackBaseUrl;
  final String username;

  const EltePendingSession({
    required this.cookies,
    required this.twoFactorForm,
    required this.twoFactorPageUri,
    required this.fallbackBaseUrl,
    required this.username,
  });
}

class ElteAuthOutcome {
  final ElteAuthStatus status;
  final String? accessToken;
  final String? resolvedBaseUrl;
  final http.Response? outerLoginResponse;
  final String? message;
  final EltePendingSession? pendingSession;

  /// Step trail of the attempt (`G host/path 200 > P host/path 302->host/path …`).
  /// Only methods, hosts, paths (never query strings), status codes and exception
  /// types: safe to show to the user and to paste into a bug report.
  final String? diagnostics;

  /// The portal showed the login form again after the credentials were posted:
  /// it refused them. Automatic logins stop on this.
  final bool credentialsRefused;

  /// The code made from the stored key was answered with a refusal.
  final bool autoCodeRefused;

  const ElteAuthOutcome({
    this.autoCodeRefused = false,
    this.credentialsRefused = false,
    required this.status,
    this.accessToken,
    this.resolvedBaseUrl,
    this.outerLoginResponse,
    this.message,
    this.pendingSession,
    this.diagnostics,
  });

  ElteAuthOutcome withDiagnostics(String? text) => ElteAuthOutcome(
        autoCodeRefused: autoCodeRefused,
        status: status,
        accessToken: accessToken,
        resolvedBaseUrl: resolvedBaseUrl,
        outerLoginResponse: outerLoginResponse,
        message: message,
        pendingSession: pendingSession,
        diagnostics: text,
        credentialsRefused: credentialsRefused,
      );
}

/// Minimal in-memory cookie jar that safely handles comma-joined `set-cookie`
/// headers containing HTTP `expires=Thu, 01 Jan 1970 00:00:00 GMT` dates.
class ElteCookieJar {
  static const Set<String> _cookieAttributes = {
    'expires',
    'path',
    'domain',
    'samesite',
    'max-age',
    'secure',
    'httponly',
    'priority',
  };

  final Map<String, String> _cookies = <String, String>{};

  ElteCookieJar([Map<String, String>? initial]) {
    if (initial != null) _cookies.addAll(initial);
  }

  Map<String, String> get cookies => Map<String, String>.unmodifiable(_cookies);

  ElteCookieJar clone() => ElteCookieJar(_cookies);

  void addFromSetCookieHeader(String? header) {
    if (header == null || header.trim().isEmpty) return;

    // Split multiple Set-Cookie entries joined with ',' by package:http without
    // breaking inside "expires=Thu, 01 Jan 1970 ... GMT".
    final rawCookies = header.split(RegExp(r',(?=\s*[^;=,\s]+=)'));
    for (final raw in rawCookies) {
      final parts = raw.split(';');
      if (parts.isEmpty) continue;

      final nameValue = parts.first.trim();
      final eq = nameValue.indexOf('=');
      if (eq <= 0) continue;

      final name = nameValue.substring(0, eq).trim();
      if (_cookieAttributes.contains(name.toLowerCase())) continue;
      final value = nameValue.substring(eq + 1).trim();

      var deleted = value.isEmpty;
      for (final attr in parts.skip(1)) {
        final trimmed = attr.trim().toLowerCase();
        if (trimmed.startsWith('expires=') && trimmed.contains('1970')) {
          deleted = true;
          break;
        }
        if (trimmed.startsWith('max-age=')) {
          final age = int.tryParse(trimmed.substring('max-age='.length).trim());
          if (age != null && age <= 0) {
            deleted = true;
            break;
          }
        }
      }

      if (deleted) {
        _cookies.remove(name);
      } else {
        _cookies[name] = value;
      }
    }
  }

  String toHeader() =>
      _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// HTML parsers for ELTE's ASP.NET Core MVC portal ("Pótlap" / Q-tér).
class ElteHtmlParser {
  static final RegExp _formPattern = RegExp(
    r'<form\b([^>]*)>([\s\S]*?)</form>',
    caseSensitive: false,
  );
  static final RegExp _inputPattern = RegExp(
    r'<input\b([^>]*)/?>',
    caseSensitive: false,
  );
  static final RegExp _anchorPattern = RegExp(
    r'<a\b([^>]*)>([\s\S]*?)</a>',
    caseSensitive: false,
  );
  static final RegExp _attrPattern = RegExp(
    r'''([a-zA-Z_:][\w:.-]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?''',
  );

  static Map<String, String> _parseAttrs(String raw) {
    final attrs = <String, String>{};
    for (final m in _attrPattern.allMatches(raw)) {
      final key = (m.group(1) ?? '').toLowerCase();
      if (key.isEmpty) continue;
      final val = m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
      attrs[key] = _unescapeHtml(val);
    }
    return attrs;
  }

  static List<_ParsedForm> _parseForms(String html) {
    final out = <_ParsedForm>[];
    for (final m in _formPattern.allMatches(html)) {
      final formAttrs = _parseAttrs(m.group(1) ?? '');
      final body = m.group(2) ?? '';
      final hidden = <String, String>{};
      final inputs = <Map<String, String>>[];
      for (final inp in _inputPattern.allMatches(body)) {
        final attrs = _parseAttrs(inp.group(1) ?? '');
        inputs.add(attrs);
        final type = (attrs['type'] ?? '').toLowerCase();
        final name = attrs['name'] ?? '';
        if (type == 'hidden' && name.isNotEmpty) {
          hidden[name] = attrs['value'] ?? '';
        }
      }
      out.add(_ParsedForm(
        action: formAttrs['action'] ?? '',
        hiddenFields: hidden,
        inputs: inputs,
      ));
    }
    return out;
  }

  static ElteHtmlForm? findLoginForm(String html) {
    for (final form in _parseForms(html)) {
      final actionLower = form.action.toLowerCase();
      if (actionLower.contains('setlanguage') ||
          actionLower.contains('settheme')) {
        continue;
      }
      var hasLogin = false;
      var hasPassword = false;
      for (final inp in form.inputs) {
        final name = (inp['name'] ?? '').toLowerCase();
        if (name == 'loginname') hasLogin = true;
        if (name == 'password') hasPassword = true;
      }
      if (hasLogin && hasPassword) {
        return ElteHtmlForm(
          action: form.action,
          hiddenFields: form.hiddenFields,
        );
      }
    }
    return null;
  }

  static ElteHtmlForm? findTwoFactorForm(String html) {
    for (final form in _parseForms(html)) {
      final actionLower = form.action.toLowerCase();
      if (actionLower.contains('setlanguage') ||
          actionLower.contains('settheme') ||
          actionLower.contains('logout')) {
        continue;
      }
      final visibleInputs = <String>[];
      for (final inp in form.inputs) {
        final name = inp['name'] ?? '';
        if (name.isEmpty) continue;
        final type = (inp['type'] ?? 'text').toLowerCase();
        if (type == 'text' ||
            type == 'number' ||
            type == 'tel' ||
            type == 'password') {
          visibleInputs.add(name);
        }
      }
      if (visibleInputs.isEmpty) continue;

      String? picked;
      final preferred = RegExp(
        r'totp|code|token|otp|pin',
        caseSensitive: false,
      );
      for (final name in visibleInputs) {
        if (preferred.hasMatch(name)) {
          picked = name;
          break;
        }
      }
      if (picked == null && visibleInputs.length == 1) {
        picked = visibleInputs.first;
      }
      if (picked != null) {
        return ElteHtmlForm(
          action: form.action,
          hiddenFields: form.hiddenFields,
          codeFieldName: picked,
        );
      }
    }
    return null;
  }

  /// The "Hallgatói web" hand-over form. In a real ELTE session
  /// `/ToNeptunWeb/ToNeptunHWeb` is entered with a **POST** of
  /// `NeptunWebType=HWeb`, `NeptunWebIndex=` (empty) and the antiforgery
  /// token; only that POST answers with the 302 to `hallgatoN…?GUID=…`.
  /// A plain GET of the same URL returns a page carrying this form.
  static ElteHtmlForm? findStudentWebForm(String html) {
    for (final form in _parseForms(html)) {
      final actionLower = form.action.toLowerCase();
      if (actionLower.contains('setlanguage') ||
          actionLower.contains('settheme') ||
          actionLower.contains('logout')) {
        continue;
      }
      final hasType = form.hiddenFields.keys
          .any((k) => k.toLowerCase() == 'neptunwebtype');
      if (hasType || actionLower.contains('toneptunhweb')) {
        return ElteHtmlForm(
          action: form.action,
          hiddenFields: form.hiddenFields,
        );
      }
    }
    return null;
  }

  static String? findStudentWebHref(String html) {
    String? fallbackHref;
    for (final m in _anchorPattern.allMatches(html)) {
      final attrs = _parseAttrs(m.group(1) ?? '');
      final href = (attrs['href'] ?? '').trim();
      if (href.isEmpty || href == '#' || href.startsWith('javascript:')) {
        continue;
      }
      final hrefLower = href.toLowerCase();
      // Never pick links that leave ELTE Neptun hosts (e.g. the Atlassian
      // documentation link in the help menu).
      final parsedHref = Uri.tryParse(href);
      if (parsedHref != null &&
          parsedHref.hasAuthority &&
          !ElteOuterLogin.isElteUrl(href)) {
        continue;
      }
      if (hrefLower.endsWith('.pdf') ||
          hrefLower.contains('/oktig/') ||
          RegExp(r'(?:^|[/=_-])oweb(?:$|[/?#._-])').hasMatch(hrefLower) ||
          hrefLower.contains('oktatoi')) {
        continue;
      }

      final text = _stripTags(m.group(2) ?? '').trim();
      if (RegExp(
        r'^(hallgat[oó]i\s+web|student\s+web)$',
        caseSensitive: false,
      ).hasMatch(text)) {
        return href;
      }
      if (fallbackHref == null &&
          (hrefLower.contains('outerlogin') ||
              hrefLower.contains('hweb') ||
              hrefLower.contains('hallgato'))) {
        fallbackHref = href;
      }
    }
    return fallbackHref;
  }

  static ({String baseUrl, String guid})? extractOuterLoginTarget(Uri uri) {
    final host = uri.host.toLowerCase();
    if (!host.endsWith('.neptun.elte.hu')) return null;
    final guid =
        uri.queryParameters['guid'] ?? uri.queryParameters['GUID'] ?? '';
    if (guid.trim().isEmpty) return null;
    // This becomes the address the access token is sent to.
    final scheme = uri.scheme.isNotEmpty ? uri.scheme : 'https';
    if (scheme != 'https') return null;
    return (baseUrl: '$scheme://$host', guid: guid.trim());
  }

  static ({String baseUrl, String guid})? extractOuterLoginTargetFromHtml(
    String html,
    Uri currentUri,
  ) {
    final patterns = <RegExp>[
      RegExp(
        r'''<meta[^>]+http-equiv\s*=\s*["']?refresh["']?[^>]+content\s*=\s*["'][^"']*?url\s*=\s*([^"'\s>]+)''',
        caseSensitive: false,
      ),
      RegExp(
        r'''window\.location(?:\.href|\.replace)?\s*(?:=|\()\s*["']([^"']+)["']''',
        caseSensitive: false,
      ),
    ];
    for (final re in patterns) {
      for (final m in re.allMatches(html)) {
        final raw = _unescapeHtml((m.group(1) ?? '').trim());
        final resolved = Uri.tryParse(raw);
        if (resolved == null) continue;
        final hit = extractOuterLoginTarget(currentUri.resolveUri(resolved));
        if (hit != null) return hit;
      }
    }
    for (final m in _anchorPattern.allMatches(html)) {
      final attrs = _parseAttrs(m.group(1) ?? '');
      final raw = (attrs['href'] ?? '').trim();
      final parsed = Uri.tryParse(raw);
      if (parsed == null) continue;
      final hit = extractOuterLoginTarget(currentUri.resolveUri(parsed));
      if (hit != null) return hit;
    }
    return null;
  }

  static String? extractValidationError(String html) {
    final blocks = <RegExp>[
      RegExp(
        r'''<div[^>]*class\s*=\s*["'][^"']*(?:validation-summary-errors|alert-danger)[^"']*["'][^>]*>([\s\S]*?)</div>''',
        caseSensitive: false,
      ),
      RegExp(
        r'''<span[^>]*class\s*=\s*["'][^"']*field-validation-error[^"']*["'][^>]*>([\s\S]*?)</span>''',
        caseSensitive: false,
      ),
    ];
    final seen = <String>{};
    final out = <String>[];
    for (final re in blocks) {
      for (final m in re.allMatches(html)) {
        final cleaned = _stripTags(m.group(1) ?? '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (cleaned.isNotEmpty && seen.add(cleaned)) {
          out.add(cleaned);
        }
      }
    }
    return out.isEmpty ? null : out.join(' ');
  }

  static String _stripTags(String html) {
    return _unescapeHtml(
      html
          .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<[^>]+>'), ' '),
    ).replaceAll(RegExp(r'\s+'), ' ');
  }

  static String _unescapeHtml(String text) {
    var out = text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'");
    out = out.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '');
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
    out = out.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '', radix: 16);
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
    return out;
  }
}

class _ParsedForm {
  final String action;
  final Map<String, String> hiddenFields;
  final List<Map<String, String>> inputs;

  const _ParsedForm({
    required this.action,
    required this.hiddenFields,
    required this.inputs,
  });
}

class _RedirectHopResult {
  final http.Response response;
  final Uri finalUri;
  final ({String baseUrl, String guid})? outerLoginTarget;

  const _RedirectHopResult({
    required this.response,
    required this.finalUri,
    required this.outerLoginTarget,
  });
}

/// Pure-HTTP login & session renewal flow for ELTE's external SSO portal
/// (`neptun.elte.hu/Account/Login` → `hallgatoN.neptun.elte.hu/api/Account/OuterLogin`).
class ElteOuterLogin {
  static const String portalLoginUrl = 'https://neptun.elte.hu/Account/Login';
  static const Duration _timeout = Duration(seconds: 20);
  static const int _maxRedirectHops = 10;

  /// Strictly true only for ELTE Neptun hosts (`neptun.elte.hu` or subdomains).
  static bool isElteUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return host == 'neptun.elte.hu' || host.endsWith('.neptun.elte.hu');
  }

  static final List<String> _trail = <String>[];

  static void _note(String step) {
    if (_trail.length < 40) _trail.add(step);
    DiagLog.log('step', step);
  }

  static void _log(String message) => DiagLog.log('elte', message);

  /// Structure of a page, never its content: forms (action path, input names/types,
  /// hidden field names with value *lengths*), named buttons, validation text.
  static String _htmlSummary(String html) {
    final title = RegExp(r'<title>([\s\S]*?)</title>', caseSensitive: false)
        .firstMatch(html)
        ?.group(1)
        ?.trim();
    final forms = ElteHtmlParser._parseForms(html).map((f) {
      final inputs =
          f.inputs.map((i) => '${i['name'] ?? '?'}:${i['type'] ?? 'text'}').join(',');
      final hidden = f.hiddenFields.entries
          .map((e) => '${e.key}(len=${e.value.length})')
          .join(',');
      return '{action=${f.action.split('?').first} inputs=[$inputs] hidden=[$hidden]}';
    }).join(' ');
    final buttons = RegExp(r'<button[^>]*\bname\s*=\s*"([^"]+)"', caseSensitive: false)
        .allMatches(html)
        .map((m) => m.group(1))
        .join(',');
    final anchors = RegExp(r'<a\b', caseSensitive: false).allMatches(html).length;
    final err = ElteHtmlParser.extractValidationError(html);
    return 'title="${title ?? ''}" len=${html.length} anchors=$anchors '
        'forms=[$forms] buttons=[$buttons] validation="${err ?? ''}"';
  }

  static String _shape(dynamic o, [int depth = 0]) {
    if (depth > 3) return '…';
    if (o is Map) {
      return '{${o.entries.map((e) => '${e.key}:${_shape(e.value, depth + 1)}').join(',')}}';
    }
    if (o is List) {
      return o.isEmpty ? '[]' : '[${_shape(o.first, depth + 1)}x${o.length}]';
    }
    if (o is String) return 'str(${o.length})';
    if (o is bool) return '$o';
    if (o is num) return 'num';
    return o == null ? 'null' : o.runtimeType.toString();
  }

  static String _diag() => _trail.join(' > ');

  static String _lastRequest = '';

  /// Exception type plus the reason (e.g. the TLS error text such as
  /// `CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate`), and the
  /// request that was in flight. Query strings are stripped by the sanitizer.
  static String _excLabel(Object e) {
    final type = e.runtimeType.toString();
    final at = _lastRequest.isEmpty ? '' : ' @ $_lastRequest';
    if (e is StateError) return 'StateError(${e.message})$at';
    var detail = e.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (detail.length > 200) detail = detail.substring(0, 200);
    detail = DiagLog.sanitize(detail);
    return (detail.startsWith(type) ? detail : '$type: $detail') + at;
  }

  static Future<ElteAuthOutcome> startLogin({
    required String baseUrl,
    required String username,
    required String password,
    String? totpSecret,
    http.Client? client,
    DateTime? now,
  }) async {
    _trail.clear();
    if (DiagLog.enabled) {
      DiagLog.addSecret(username);
      DiagLog.addSecret(password);
      DiagLog.addSecret(totpSecret);
      _log('===== startLogin base=${Uri.tryParse(baseUrl)?.host} '
          'passwordLen=${password.length} totpSecretStored=${totpSecret != null && totpSecret.isNotEmpty}');
    }
    final outcome = await _startLoginImpl(
      baseUrl: baseUrl,
      username: username,
      password: password,
      totpSecret: totpSecret,
      client: client,
      now: now,
    );
    _log('startLogin result=${outcome.status.name} message="${outcome.message ?? ''}"');
    return outcome.withDiagnostics(_diag());
  }

  static Future<ElteAuthOutcome> _startLoginImpl({
    required String baseUrl,
    required String username,
    required String password,
    String? totpSecret,
    http.Client? client,
    DateTime? now,
  }) async {
    final ownClient = client == null;
    final httpClient = client ?? createElteHttpClient();
    final cookies = ElteCookieJar();

    try {
      final getLogin = await _sendFollowRedirects(
        client: httpClient,
        method: 'GET',
        uri: Uri.parse(portalLoginUrl),
        cookies: cookies,
      );
      if (getLogin.outerLoginTarget != null) {
        return await _exchangeOuterLogin(
          targetBaseUrl: getLogin.outerLoginTarget!.baseUrl,
          guid: getLogin.outerLoginTarget!.guid,
          client: httpClient,
        );
      }
      if (getLogin.response.statusCode >= 500) {
        return const ElteAuthOutcome(status: ElteAuthStatus.networkError);
      }

      final loginHtml = getLogin.response.body;
      final loginForm = ElteHtmlParser.findLoginForm(loginHtml);
      _log('login form ${loginForm == null ? 'NOT found' : 'found action=${loginForm.action}'}');
      if (loginForm == null) {
        final existing2fa = ElteHtmlParser.findTwoFactorForm(loginHtml);
        if (existing2fa != null) {
          return await _handleTwoFactorStep(
            cookies: cookies,
            twoFactorForm: existing2fa,
            twoFactorPageUri: getLogin.finalUri,
            fallbackBaseUrl: baseUrl,
            username: username,
            totpSecret: totpSecret,
            client: httpClient,
            now: now,
          );
        }
        return await _followStudentWebAndExchange(
          html: loginHtml,
          currentUri: getLogin.finalUri,
          cookies: cookies,
          client: httpClient,
        );
      }

      final postUri = _resolveAction(getLogin.finalUri, loginForm.action);
      // The password only ever goes to ELTE, encrypted.
      if (postUri.scheme != 'https' || !isElteUrl(postUri.toString())) {
        return const ElteAuthOutcome(status: ElteAuthStatus.failed);
      }
      final postFields = <String, String>{
        ...loginForm.hiddenFields,
        'LoginName': username,
        'Password': password,
      };
      final postLogin = await _sendFollowRedirects(
        client: httpClient,
        method: 'POST',
        uri: postUri,
        cookies: cookies,
        formFields: postFields,
      );

      if (postLogin.outerLoginTarget != null) {
        return await _exchangeOuterLogin(
          targetBaseUrl: postLogin.outerLoginTarget!.baseUrl,
          guid: postLogin.outerLoginTarget!.guid,
          client: httpClient,
        );
      }

      final afterHtml = postLogin.response.body;
      final htmlTarget = ElteHtmlParser.extractOuterLoginTargetFromHtml(
        afterHtml,
        postLogin.finalUri,
      );
      if (htmlTarget != null) {
        return await _exchangeOuterLogin(
          targetBaseUrl: htmlTarget.baseUrl,
          guid: htmlTarget.guid,
          client: httpClient,
        );
      }

      if (ElteHtmlParser.findLoginForm(afterHtml) != null) {
        _note('login form shown again');
        return ElteAuthOutcome(
          status: ElteAuthStatus.failed,
          credentialsRefused: true,
          message: ElteHtmlParser.extractValidationError(afterHtml),
        );
      }

      final twoFactorForm = ElteHtmlParser.findTwoFactorForm(afterHtml);
      _log('2FA form ${twoFactorForm == null ? 'NOT found' : 'found action=${twoFactorForm.action} codeField=${twoFactorForm.codeFieldName}'} '
          'finalPath=${postLogin.finalUri.path}');
      if (twoFactorForm != null) {
        return await _handleTwoFactorStep(
          cookies: cookies,
          twoFactorForm: twoFactorForm,
          twoFactorPageUri: postLogin.finalUri,
          fallbackBaseUrl: baseUrl,
          username: username,
          totpSecret: totpSecret,
          client: httpClient,
          now: now,
        );
      }

      return await _followStudentWebAndExchange(
        html: afterHtml,
        currentUri: postLogin.finalUri,
        cookies: cookies,
        client: httpClient,
      );
    } catch (e) {
      _note('EXC ${_excLabel(e)}');
      return const ElteAuthOutcome(status: ElteAuthStatus.networkError);
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  static Future<ElteAuthOutcome> _handleTwoFactorStep({
    required ElteCookieJar cookies,
    required ElteHtmlForm twoFactorForm,
    required Uri twoFactorPageUri,
    required String fallbackBaseUrl,
    required String username,
    required String? totpSecret,
    required http.Client client,
    DateTime? now,
  }) async {
    var pending = EltePendingSession(
      cookies: cookies.clone(),
      twoFactorForm: twoFactorForm,
      twoFactorPageUri: twoFactorPageUri,
      fallbackBaseUrl: fallbackBaseUrl,
      username: username,
    );

    var autoCodeRefused = false;
    if (totpSecret != null && totpSecret.isNotEmpty) {
      final code = Totp.generate(totpSecret, at: now);
      if (code != null) {
        final auto = await _completeTwoFactorImpl(
          pending: pending,
          code: code,
          client: client,
        );
        if (auto.status == ElteAuthStatus.ok) return auto;
        // Only a form that comes back saying why has refused the code.
        autoCodeRefused = auto.status == ElteAuthStatus.failed &&
            auto.pendingSession != null &&
            (auto.message ?? '').trim().isNotEmpty;
        if (auto.pendingSession != null) {
          pending = auto.pendingSession!;
        }
      }
    }

    return ElteAuthOutcome(
      status: ElteAuthStatus.twoFactorRequired,
      pendingSession: pending,
      autoCodeRefused: autoCodeRefused,
    );
  }

  static Future<ElteAuthOutcome> completeTwoFactor({
    required EltePendingSession pending,
    required String code,
    http.Client? client,
  }) async {
    _trail.clear();
    DiagLog.addSecret(code);
    _log('===== completeTwoFactor codeLen=${code.length} '
        'field=${pending.twoFactorForm.codeFieldName} '
        'hidden=[${pending.twoFactorForm.hiddenFields.keys.join(',')}]');
    final outcome = await _completeTwoFactorImpl(
      pending: pending,
      code: code,
      client: client,
    );
    _log('completeTwoFactor result=${outcome.status.name} message="${outcome.message ?? ''}"');
    return outcome.withDiagnostics(_diag());
  }

  static Future<ElteAuthOutcome> _completeTwoFactorImpl({
    required EltePendingSession pending,
    required String code,
    http.Client? client,
  }) async {
    final fieldName = pending.twoFactorForm.codeFieldName;
    if (fieldName == null || fieldName.isEmpty) {
      return const ElteAuthOutcome(status: ElteAuthStatus.failed);
    }

    final ownClient = client == null;
    final httpClient = client ?? createElteHttpClient();
    final cookies = pending.cookies.clone();

    try {
      final postUri = _resolveAction(
        pending.twoFactorPageUri,
        pending.twoFactorForm.action,
      );
      if (postUri.scheme != 'https' || !isElteUrl(postUri.toString())) {
        return const ElteAuthOutcome(status: ElteAuthStatus.failed);
      }
      final formFields = <String, String>{
        ...pending.twoFactorForm.hiddenFields,
        fieldName: code.trim(),
      };

      final hop = await _sendFollowRedirects(
        client: httpClient,
        method: 'POST',
        uri: postUri,
        cookies: cookies,
        formFields: formFields,
      );

      if (hop.outerLoginTarget != null) {
        return await _exchangeOuterLogin(
          targetBaseUrl: hop.outerLoginTarget!.baseUrl,
          guid: hop.outerLoginTarget!.guid,
          client: httpClient,
        );
      }

      final html = hop.response.body;
      final htmlTarget =
          ElteHtmlParser.extractOuterLoginTargetFromHtml(html, hop.finalUri);
      if (htmlTarget != null) {
        return await _exchangeOuterLogin(
          targetBaseUrl: htmlTarget.baseUrl,
          guid: htmlTarget.guid,
          client: httpClient,
        );
      }

      final refreshed2fa = ElteHtmlParser.findTwoFactorForm(html);
      if (refreshed2fa != null) {
        return ElteAuthOutcome(
          status: ElteAuthStatus.failed,
          message: ElteHtmlParser.extractValidationError(html),
          pendingSession: EltePendingSession(
            cookies: cookies.clone(),
            twoFactorForm: refreshed2fa,
            twoFactorPageUri: hop.finalUri,
            fallbackBaseUrl: pending.fallbackBaseUrl,
            username: pending.username,
          ),
        );
      }

      if (ElteHtmlParser.findLoginForm(html) != null) {
        return ElteAuthOutcome(
          status: ElteAuthStatus.failed,
          message: ElteHtmlParser.extractValidationError(html),
        );
      }

      return await _followStudentWebAndExchange(
        html: html,
        currentUri: hop.finalUri,
        cookies: cookies,
        client: httpClient,
      );
    } catch (e) {
      _note('EXC ${_excLabel(e)}');
      return const ElteAuthOutcome(status: ElteAuthStatus.networkError);
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  static Future<ElteAuthOutcome> _followStudentWebAndExchange({
    required String html,
    required Uri currentUri,
    required ElteCookieJar cookies,
    required http.Client client,
  }) async {
    final direct =
        ElteHtmlParser.extractOuterLoginTargetFromHtml(html, currentUri);
    if (direct != null) {
      return await _exchangeOuterLogin(
        targetBaseUrl: direct.baseUrl,
        guid: direct.guid,
        client: client,
      );
    }

    final directForm = ElteHtmlParser.findStudentWebForm(html);
    _log('student-web: formOnPage=${directForm != null} '
        'hrefOnPage=${ElteHtmlParser.findStudentWebHref(html)?.split('?').first}');
    if (directForm != null) {
      return await _postStudentWebForm(
        form: directForm,
        pageUri: currentUri,
        cookies: cookies,
        client: client,
      );
    }

    final href = ElteHtmlParser.findStudentWebHref(html);
    if (href == null || href.isEmpty) {
      _note('no student-web link or form on page');
      return ElteAuthOutcome(
        status: ElteAuthStatus.failed,
        message: ElteHtmlParser.extractValidationError(html),
      );
    }

    final targetUri = currentUri.resolve(href);
    if (!ElteOuterLogin.isElteUrl(targetUri.toString())) {
      return const ElteAuthOutcome(status: ElteAuthStatus.failed);
    }
    final immediate = ElteHtmlParser.extractOuterLoginTarget(targetUri);
    if (immediate != null) {
      return await _exchangeOuterLogin(
        targetBaseUrl: immediate.baseUrl,
        guid: immediate.guid,
        client: client,
      );
    }

    final hop = await _sendFollowRedirects(
      client: client,
      method: 'GET',
      uri: targetUri,
      cookies: cookies,
    );
    if (hop.outerLoginTarget != null) {
      return await _exchangeOuterLogin(
        targetBaseUrl: hop.outerLoginTarget!.baseUrl,
        guid: hop.outerLoginTarget!.guid,
        client: client,
      );
    }

    final fromBody = ElteHtmlParser.extractOuterLoginTargetFromHtml(
      hop.response.body,
      hop.finalUri,
    );
    if (fromBody != null) {
      return await _exchangeOuterLogin(
        targetBaseUrl: fromBody.baseUrl,
        guid: fromBody.guid,
        client: client,
      );
    }

    // A GET of ToNeptunHWeb returns the hand-over form; the guid redirect
    // only comes from POSTing it.
    final form = ElteHtmlParser.findStudentWebForm(hop.response.body);
    _log('after student-web GET: formFound=${form != null}');
    if (form != null) {
      return await _postStudentWebForm(
        form: form,
        pageUri: hop.finalUri,
        cookies: cookies,
        client: client,
      );
    }

    _note('no guid and no hand-over form after student-web link');
    return ElteAuthOutcome(
      status: ElteAuthStatus.failed,
      message: ElteHtmlParser.extractValidationError(hop.response.body),
    );
  }

  static Future<ElteAuthOutcome> _postStudentWebForm({
    required ElteHtmlForm form,
    required Uri pageUri,
    required ElteCookieJar cookies,
    required http.Client client,
  }) async {
    final postUri = _resolveAction(pageUri, form.action);
    if (postUri.scheme != 'https' || !isElteUrl(postUri.toString())) {
      return const ElteAuthOutcome(status: ElteAuthStatus.failed);
    }
    // Same fields a real browser sends (HAR): type HWeb, empty index, token.
    final fields = <String, String>{
      'NeptunWebType': 'HWeb',
      'NeptunWebIndex': '',
      ...form.hiddenFields,
    };
    _log('hand-over POST to ${postUri.host}${postUri.path} fields=[${fields.keys.join(',')}]');
    final hop = await _sendFollowRedirects(
      client: client,
      method: 'POST',
      uri: postUri,
      cookies: cookies,
      formFields: fields,
    );
    if (hop.outerLoginTarget != null) {
      return await _exchangeOuterLogin(
        targetBaseUrl: hop.outerLoginTarget!.baseUrl,
        guid: hop.outerLoginTarget!.guid,
        client: client,
      );
    }
    final fromBody = ElteHtmlParser.extractOuterLoginTargetFromHtml(
      hop.response.body,
      hop.finalUri,
    );
    if (fromBody != null) {
      return await _exchangeOuterLogin(
        targetBaseUrl: fromBody.baseUrl,
        guid: fromBody.guid,
        client: client,
      );
    }
    _note('no guid after hand-over POST');
    return ElteAuthOutcome(
      status: ElteAuthStatus.failed,
      message: ElteHtmlParser.extractValidationError(hop.response.body),
    );
  }

  static Future<ElteAuthOutcome> _exchangeOuterLogin({
    required String targetBaseUrl,
    required String guid,
    required http.Client client,
  }) async {
    final uri = Uri.parse('$targetBaseUrl/api/Account/OuterLogin');
    DiagLog.addSecret(guid);
    _lastRequest = 'POST ${uri.host}${uri.path}';
    _log('OuterLogin POST ${uri.host}${uri.path} guidLen=${guid.length} lcid=1038');
    final resp = await client
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'guid': guid, 'lcid': 1038}),
        )
        .timeout(_timeout);

    dynamic decoded;
    try {
      decoded = jsonDecode(resp.body);
      _log('OuterLogin response ${resp.statusCode} shape=${_shape(decoded)}');
    } catch (_) {
      _log('OuterLogin response ${resp.statusCode} NOT JSON len=${resp.body.length}');
      return ElteAuthOutcome(
        status: resp.statusCode >= 500
            ? ElteAuthStatus.networkError
            : ElteAuthStatus.failed,
      );
    }

    String? token;
    if (decoded is Map) {
      final data = decoded['data'];
      if (data is Map && data['accessToken'] is String) {
        token = data['accessToken'] as String;
      } else if (decoded['accessToken'] is String) {
        token = decoded['accessToken'] as String;
      }
    }

    DiagLog.addSecret(token);
    _note('OuterLogin ${resp.statusCode} token=${token != null && token.isNotEmpty}');
    if (resp.statusCode == 200 && token != null && token.isNotEmpty) {
      return ElteAuthOutcome(
        status: ElteAuthStatus.ok,
        accessToken: token,
        resolvedBaseUrl: targetBaseUrl,
        outerLoginResponse: resp,
      );
    }

    return ElteAuthOutcome(
      status: ElteAuthStatus.failed,
      message: _extractEnvelopeMessage(decoded),
    );
  }

  static String? _extractEnvelopeMessage(dynamic decoded) {
    if (decoded is! Map) return null;
    final notifications = decoded['notification'];
    if (notifications is List) {
      for (final item in notifications) {
        if (item is String && item.trim().isNotEmpty) return item.trim();
        if (item is Map) {
          for (final k in const ['message', 'Message', 'text', 'Text']) {
            final v = item[k];
            if (v is String && v.trim().isNotEmpty) return v.trim();
          }
        }
      }
    }
    for (final k in const ['message', 'Message', 'errorMessage']) {
      final v = decoded[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    return null;
  }

  static Uri _resolveAction(Uri currentUri, String action) {
    final trimmed = action.trim();
    if (trimmed.isEmpty) return currentUri;
    return currentUri.resolve(trimmed);
  }

  static Future<_RedirectHopResult> _sendFollowRedirects({
    required http.Client client,
    required String method,
    required Uri uri,
    required ElteCookieJar cookies,
    Map<String, String>? formFields,
  }) async {
    var currentMethod = method;
    var currentUri = uri;
    var currentFields = formFields;

    for (var hop = 0; hop < _maxRedirectHops; hop++) {
      _lastRequest = '$currentMethod ${currentUri.host}${currentUri.path}';
      _log('-> $currentMethod ${currentUri.host}${currentUri.path} '
          'fields=[${currentMethod == 'POST' ? (currentFields?.keys.join(',') ?? '') : ''}]');
      final req = http.Request(currentMethod, currentUri)
        ..followRedirects = false
        ..headers['Accept'] =
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8'
        ..headers['User-Agent'] = 'NHNK/2.1';

      // Session cookies must never leave ELTE Neptun hosts.
      final cookieHeader = ElteOuterLogin.isElteUrl(currentUri.toString())
          ? cookies.toHeader()
          : '';
      if (cookieHeader.isNotEmpty) {
        req.headers['Cookie'] = cookieHeader;
      }
      if (currentFields != null && currentMethod == 'POST') {
        req.bodyFields = currentFields;
      }

      final streamed = await client.send(req).timeout(_timeout);
      final resp = await http.Response.fromStream(streamed);
      if (ElteOuterLogin.isElteUrl(currentUri.toString())) {
        cookies.addFromSetCookieHeader(resp.headers['set-cookie']);
      }

      _log('<- ${resp.statusCode} ct=${resp.headers['content-type']} '
          'len=${resp.bodyBytes.length} jar=[${cookies.cookies.keys.join(',')}] '
          'location=${resp.headers['location'] ?? ''}');
      if ((resp.headers['content-type'] ?? '').contains('html') &&
          resp.statusCode < 300) {
        _log('page ${_htmlSummary(resp.body)}');
      }
      final step = '${currentMethod == 'POST' ? 'P' : 'G'} '
          '${currentUri.host}${currentUri.path} ${resp.statusCode}';
      final isRedirect = resp.statusCode == 301 ||
          resp.statusCode == 302 ||
          resp.statusCode == 303 ||
          resp.statusCode == 307 ||
          resp.statusCode == 308;

      if (!isRedirect) {
        _note(step);
        return _RedirectHopResult(
          response: resp,
          finalUri: currentUri,
          outerLoginTarget: null,
        );
      }

      final location = resp.headers['location'];
      if (location == null || location.trim().isEmpty) {
        _note('$step (no Location)');
        return _RedirectHopResult(
          response: resp,
          finalUri: currentUri,
          outerLoginTarget: null,
        );
      }

      final nextUri = currentUri.resolve(location.trim());
      _note('$step->${nextUri.host}${nextUri.path}');
      if (nextUri.scheme != 'https' ||
          !ElteOuterLogin.isElteUrl(nextUri.toString())) {
        throw StateError('Refusing redirect to ${nextUri.scheme}://${nextUri.host}');
      }
      final target = ElteHtmlParser.extractOuterLoginTarget(nextUri);
      if (target != null) {
        return _RedirectHopResult(
          response: resp,
          finalUri: nextUri,
          outerLoginTarget: target,
        );
      }

      final preserveMethod =
          resp.statusCode == 307 || resp.statusCode == 308;
      if (!preserveMethod) {
        currentMethod = 'GET';
        currentFields = null;
      }
      currentUri = nextUri;
    }

    throw StateError('Too many redirects during ELTE portal login');
  }
}
