import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nhnk/API/diag_log.dart';
import 'package:nhnk/API/elte_http_client_io.dart' show createElteHttpClient;
import 'package:nhnk/API/elte_outer_login.dart';
import 'package:nhnk/API/totp.dart';

/// Real ELTE pages contain characters outside Latin-1 (e.g. "ő" in "kötelező").
/// `http.Response(String, …)` encodes as Latin-1 without a charset header and would
/// throw inside the mock, which `startLogin` reports as a network error.
http.Response _utf8Html(String html, {int status = 200, Map<String, String>? headers}) {
  return http.Response(
    html,
    status,
    headers: {'content-type': 'text/html; charset=utf-8', ...?headers},
  );
}

const String _loginPageHtml = '''
<html><body>
  <form method="post" id="selectLanguageForm" action="/Home/SetLanguage">
    <input type="hidden" name="culture" value="en" />
    <input name="__RequestVerificationToken" type="hidden" value="LANG_CSRF" />
  </form>
  <form method="post" id="selectThemeForm" action="/Home/SetTheme">
    <input type="hidden" name="theme" value="dark" />
    <input name="__RequestVerificationToken" type="hidden" value="THEME_CSRF" />
  </form>
  <form action="/Account/Login" method="post">
    <input id="LoginName" name="LoginName" type="text" value="" />
    <input id="Password" name="Password" type="password" />
    <input type="hidden" id="ReturnUrl" name="ReturnUrl" value="" />
    <input name="__RequestVerificationToken" type="hidden" value="LOGIN_CSRF_1" />
  </form>
</body></html>
''';

const String _loginErrorHtml = '''
<html><body>
  <form action="/Account/Login" method="post">
    <div class="validation-summary-errors"><ul><li>Hib&#225;s felhaszn&#225;l&#243;n&#233;v vagy jelsz&#243;!</li></ul></div>
    <input id="LoginName" name="LoginName" type="text" value="" />
    <input id="Password" name="Password" type="password" />
    <input name="__RequestVerificationToken" type="hidden" value="LOGIN_CSRF_2" />
  </form>
</body></html>
''';

String _twoFactorHtml({required String csrf, String? error}) => '''
<html><body>
  ${error == null ? '' : '<div class="validation-summary-errors"><ul><li>$error</li></ul></div>'}
  <form action="/Account/VerifyTotp" method="post">
    <input type="text" id="TotpCode" name="TotpCode" />
    <input type="hidden" name="RememberDevice" value="false" />
    <input name="__RequestVerificationToken" type="hidden" value="$csrf" />
  </form>
  <form action="/Account/SendEmailCode" method="post">
    <input type="hidden" name="sendEmail" value="1" />
    <input name="__RequestVerificationToken" type="hidden" value="EMAIL_CSRF" />
    <button type="submit">E-mail</button>
  </form>
</body></html>
''';

const String _portalHomeHtml = '''
<html><body>
  <a href="/oktig/hweb">Segítség</a>
  <a href="/Redirect/HallgatoWeb">Hallgatói web</a>
</body></html>
''';

void main() {
  test('ElteOuterLogin.isElteUrl matches only ELTE Neptun domains', () {
    expect(ElteOuterLogin.isElteUrl('https://hallgato1.neptun.elte.hu'), isTrue);
    expect(ElteOuterLogin.isElteUrl('https://hallgato5.neptun.elte.hu'), isTrue);
    expect(ElteOuterLogin.isElteUrl('https://neptun.elte.hu/Account'), isTrue);
    expect(ElteOuterLogin.isElteUrl('https://neptun.bme.hu/hallgatoi'), isFalse);
    expect(ElteOuterLogin.isElteUrl('https://neptun-web4.tr.pte.hu/hallgato'), isFalse);
    expect(ElteOuterLogin.isElteUrl('https://neptun-ws01.uni-pannon.hu/hallgato'), isFalse);
  });

  test('ElteCookieJar parses comma-joined Set-Cookie headers with 1970 deletions', () {
    final jar = ElteCookieJar();
    jar.addFromSetCookieHeader(
      '.Potlap.Antiforgery=ANTI_1; path=/; samesite=strict; httponly, '
      '.AspNetCore.Mvc.CookieTempDataProvider=; expires=Thu, 01 Jan 1970 00:00:00 GMT; path=/; samesite=lax; httponly, '
      '.Potlap.Session=SESS_1; path=/; samesite=lax; httponly',
    );
    expect(jar.cookies['.Potlap.Antiforgery'], 'ANTI_1');
    expect(jar.cookies['.Potlap.Session'], 'SESS_1');
    expect(jar.cookies.containsKey('.AspNetCore.Mvc.CookieTempDataProvider'), isFalse);
    expect(jar.toHeader(), contains('.Potlap.Antiforgery=ANTI_1'));
    expect(jar.toHeader(), contains('.Potlap.Session=SESS_1'));
  });

  test('ElteHtmlParser identifies login form, 2FA form, Student Web link, and validation errors', () {
    final login = ElteHtmlParser.findLoginForm(_loginPageHtml);
    expect(login, isNotNull);
    expect(login!.action, '/Account/Login');
    expect(login.hiddenFields['__RequestVerificationToken'], 'LOGIN_CSRF_1');

    final twoFactor = ElteHtmlParser.findTwoFactorForm(_twoFactorHtml(csrf: '2FA_CSRF'));
    expect(twoFactor, isNotNull);
    expect(twoFactor!.action, '/Account/VerifyTotp');
    expect(twoFactor.codeFieldName, 'TotpCode');
    expect(twoFactor.hiddenFields['__RequestVerificationToken'], '2FA_CSRF');

    expect(ElteHtmlParser.findStudentWebHref(_portalHomeHtml), '/Redirect/HallgatoWeb');
    expect(
      ElteHtmlParser.extractValidationError(_loginErrorHtml),
      'Hibás felhasználónév vagy jelszó!',
    );
  });

  test('Interactive 2FA flow exchanges Hallgatói web SSO guid on hallgato3 via OuterLogin', () async {
    final mock = MockClient((req) async {
      if (req.method == 'GET' && req.url.toString() == 'https://neptun.elte.hu/Account/Login') {
        return http.Response(
          _loginPageHtml,
          200,
          headers: {
            'set-cookie': '.Potlap.Antiforgery=A1; path=/, .Potlap.Session=S1; path=/',
          },
        );
      }
      if (req.method == 'POST' && req.url.toString() == 'https://neptun.elte.hu/Account/Login') {
        expect(req.bodyFields['LoginName'], 'ABC123');
        expect(req.bodyFields['Password'], 'secretpw');
        expect(req.bodyFields['__RequestVerificationToken'], 'LOGIN_CSRF_1');
        expect(req.headers['Cookie'], contains('.Potlap.Session=S1'));
        return http.Response(
          '',
          302,
          headers: {
            'location': '/Account/VerifyTotp',
            'set-cookie': '.Potlap.Session=S2; path=/',
          },
        );
      }
      if (req.method == 'GET' && req.url.toString() == 'https://neptun.elte.hu/Account/VerifyTotp') {
        return http.Response(_twoFactorHtml(csrf: '2FA_CSRF_1'), 200);
      }
      if (req.method == 'POST' && req.url.toString() == 'https://neptun.elte.hu/Account/VerifyTotp') {
        expect(req.bodyFields['TotpCode'], '654321');
        expect(req.bodyFields['__RequestVerificationToken'], '2FA_CSRF_1');
        return http.Response(
          '',
          302,
          headers: {'location': '/', 'set-cookie': '.Potlap.Session=S3; path=/'},
        );
      }
      if (req.method == 'GET' && req.url.toString() == 'https://neptun.elte.hu/') {
        return http.Response(_portalHomeHtml, 200);
      }
      if (req.method == 'GET' && req.url.toString() == 'https://neptun.elte.hu/Redirect/HallgatoWeb') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://hallgato3.neptun.elte.hu/outerlogin?guid=TEST-GUID-123'},
        );
      }
      if (req.method == 'POST' && req.url.toString() == 'https://hallgato3.neptun.elte.hu/api/Account/OuterLogin') {
        final decoded = jsonDecode(req.body) as Map<String, dynamic>;
        expect(decoded['guid'], 'TEST-GUID-123');
        expect(decoded['lcid'], 1038);
        return http.Response(
          jsonEncode({'data': {'accessToken': 'JWT_ELTE_1'}}),
          200,
          headers: {'set-cookie': 'sess-guid=eyJREFRESH; path=/'},
        );
      }
      return http.Response('Unexpected ${req.method} ${req.url}', 500);
    });

    final step1 = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: 'secretpw',
      client: mock,
    );
    expect(step1.status, ElteAuthStatus.twoFactorRequired);
    expect(step1.pendingSession, isNotNull);

    final step2 = await ElteOuterLogin.completeTwoFactor(
      pending: step1.pendingSession!,
      code: '654321',
      client: mock,
    );
    expect(step2.status, ElteAuthStatus.ok);
    expect(step2.accessToken, 'JWT_ELTE_1');
    expect(step2.resolvedBaseUrl, 'https://hallgato3.neptun.elte.hu');
    expect(step2.outerLoginResponse, isNotNull);
  });

  test('Silent auto-relogin with saved TOTP secret completes in a single startLogin call', () async {
    const secret = 'JBSWY3DPEHPK3PXP';
    final fixedNow = DateTime.fromMillisecondsSinceEpoch(59000, isUtc: true);
    final expectedTotp = Totp.generate(secret, at: fixedNow)!;

    final mock = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/Account/Login') {
        return http.Response(_loginPageHtml, 200, headers: {'set-cookie': '.Potlap.Session=S1; path=/'});
      }
      if (req.method == 'POST' && req.url.path == '/Account/Login') {
        return http.Response(_twoFactorHtml(csrf: '2FA_AUTO'), 200);
      }
      if (req.method == 'POST' && req.url.path == '/Account/VerifyTotp') {
        expect(req.bodyFields['TotpCode'], expectedTotp);
        return http.Response(_portalHomeHtml, 200);
      }
      if (req.method == 'GET' && req.url.path == '/Redirect/HallgatoWeb') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://hallgato2.neptun.elte.hu/outerlogin?guid=AUTO-GUID'},
        );
      }
      if (req.method == 'POST' && req.url.toString() == 'https://hallgato2.neptun.elte.hu/api/Account/OuterLogin') {
        return http.Response(jsonEncode({'data': {'accessToken': 'JWT_AUTO'}}), 200);
      }
      return http.Response('Unexpected ${req.method} ${req.url}', 500);
    });

    final outcome = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: 'secretpw',
      totpSecret: secret,
      client: mock,
      now: fixedNow,
    );
    expect(outcome.status, ElteAuthStatus.ok);
    expect(outcome.accessToken, 'JWT_AUTO');
    expect(outcome.resolvedBaseUrl, 'https://hallgato2.neptun.elte.hu');
  });

  test('Wrong password returns failed with Hungarian validation message and skips 2FA', () async {
    final mock = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/Account/Login') {
        return http.Response(_loginPageHtml, 200);
      }
      if (req.method == 'POST' && req.url.path == '/Account/Login') {
        return http.Response(_loginErrorHtml, 200);
      }
      return http.Response('Unexpected ${req.method} ${req.url}', 500);
    });

    final outcome = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: 'wrong',
      totpSecret: 'JBSWY3DPEHPK3PXP',
      client: mock,
    );
    expect(outcome.status, ElteAuthStatus.failed);
    expect(outcome.message, 'Hibás felhasználónév vagy jelszó!');
    expect(outcome.pendingSession, isNull);
  });

  test('Wrong 2FA code refreshes CSRF token on pendingSession for retry', () async {
    var attempt = 0;
    final mock = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/Account/Login') {
        return http.Response(_loginPageHtml, 200, headers: {'set-cookie': '.Potlap.Session=S1; path=/'});
      }
      if (req.method == 'POST' && req.url.path == '/Account/Login') {
        return http.Response(_twoFactorHtml(csrf: '2FA_CSRF_1'), 200);
      }
      if (req.method == 'POST' && req.url.path == '/Account/VerifyTotp') {
        attempt++;
        if (attempt == 1) {
          expect(req.bodyFields['__RequestVerificationToken'], '2FA_CSRF_1');
          return http.Response(
            _twoFactorHtml(csrf: '2FA_CSRF_2', error: 'Hibás TOTP kód!'),
            200,
            headers: {'set-cookie': '.Potlap.Session=S2; path=/'},
          );
        }
        expect(req.bodyFields['__RequestVerificationToken'], '2FA_CSRF_2');
        expect(req.bodyFields['TotpCode'], '999999');
        expect(req.headers['Cookie'], contains('.Potlap.Session=S2'));
        return http.Response(_portalHomeHtml, 200);
      }
      if (req.method == 'GET' && req.url.path == '/Redirect/HallgatoWeb') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://hallgato4.neptun.elte.hu/outerlogin?guid=RETRY-GUID'},
        );
      }
      if (req.method == 'POST' && req.url.toString() == 'https://hallgato4.neptun.elte.hu/api/Account/OuterLogin') {
        return http.Response(jsonEncode({'data': {'accessToken': 'JWT_RETRY'}}), 200);
      }
      return http.Response('Unexpected ${req.method} ${req.url}', 500);
    });

    final started = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: 'secretpw',
      client: mock,
    );
    expect(started.status, ElteAuthStatus.twoFactorRequired);

    final firstTry = await ElteOuterLogin.completeTwoFactor(
      pending: started.pendingSession!,
      code: '000000',
      client: mock,
    );
    expect(firstTry.status, ElteAuthStatus.failed);
    expect(firstTry.message, 'Hibás TOTP kód!');
    expect(firstTry.pendingSession, isNotNull);
    expect(
      firstTry.pendingSession!.twoFactorForm.hiddenFields['__RequestVerificationToken'],
      '2FA_CSRF_2',
    );

    final retry = await ElteOuterLogin.completeTwoFactor(
      pending: firstTry.pendingSession!,
      code: '999999',
      client: mock,
    );
    expect(retry.status, ElteAuthStatus.ok);
    expect(retry.accessToken, 'JWT_RETRY');
    expect(retry.resolvedBaseUrl, 'https://hallgato4.neptun.elte.hu');
  });

  test('findStudentWebHref ignores the external Atlassian docs link and help links', () {
    const html = '''
<a class="dropdown-item" href="/oktig/hweb-new">Új hallgatói web</a>
<a class="dropdown-item" target="_blank" href="https://campuscodeworks.atlassian.net/wiki/spaces/NHDHU20263">Neptun hallgatói web dokumentáció</a>
<a class="dropdown-item" href="/oktig/hweb">Neptun hallgatói web kiegészítő dokumentáció</a>
<a href="/Redirect/HallgatoWeb">Hallgatói web</a>
''';
    expect(ElteHtmlParser.findStudentWebHref(html), '/Redirect/HallgatoWeb');
  });

  test('session cookies are never sent to non-ELTE hosts and such redirects are refused', () async {
    final seen = <String>[];
    final mock = MockClient((req) async {
      seen.add('${req.url.host} cookie=${req.headers['Cookie']}');
      if (req.url.toString() == 'https://neptun.elte.hu/Account/Login') {
        return http.Response('<html></html>', 302, headers: {
          'set-cookie': '.Potlap.Session=S1; path=/',
          'location': 'https://example.com/steal',
        });
      }
      return http.Response('', 200);
    });
    final out = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: 'pw',
      client: mock,
    );
    expect(out.status, ElteAuthStatus.networkError);
    expect(seen.length, 1);
    expect(seen.any((s) => s.startsWith('example.com')), isFalse);
  });

  test('Real post-login nav: ToNeptunHWeb load-balancer link redirects to hallgatoN with guid', () async {
    const homeHtml = '''
<nav class="navbar"><div class="container"><div class="navbar-nav align-items-center">
  <a class="nav-link" href="/">Hirdetések</a>
  <a class="nav-link" href="/ToNeptunWeb/ToNeptunHWeb">Hallgatói web</a>
</div>
<a class="dropdown-item" href="/oktig/hweb-new">Új hallgatói web</a>
<a class="dropdown-item" target="_blank" href="https://campuscodeworks.atlassian.net/wiki/spaces/NHDHU20263">Neptun hallgatói web dokumentáció</a>
</div></nav>
''';
    expect(ElteHtmlParser.findStudentWebHref(homeHtml), '/ToNeptunWeb/ToNeptunHWeb');

    final mock = MockClient((req) async {
      final path = req.url.path;
      if (req.method == 'GET' && path == '/Account/Login') {
        return http.Response(_loginPageHtml, 200, headers: {'set-cookie': '.Potlap.Session=S1; path=/'});
      }
      if (req.method == 'POST' && path == '/Account/Login') {
        return http.Response('', 302, headers: {'location': '/', 'set-cookie': '.Potlap.Session=S2; path=/'});
      }
      if (req.method == 'GET' && req.url.toString() == 'https://neptun.elte.hu/') {
        return http.Response(homeHtml, 200);
      }
      if (req.method == 'GET' && path == '/ToNeptunWeb/ToNeptunHWeb') {
        expect(req.headers['Cookie'], contains('.Potlap.Session=S2'));
        return http.Response('', 302, headers: {'location': 'https://hallgato5.neptun.elte.hu/outerlogin?guid=LB-GUID'});
      }
      if (req.method == 'POST' && req.url.toString() == 'https://hallgato5.neptun.elte.hu/api/Account/OuterLogin') {
        expect((jsonDecode(req.body) as Map)['guid'], 'LB-GUID');
        return http.Response(jsonEncode({'data': {'accessToken': 'JWT_LB'}}), 200);
      }
      return http.Response('Unexpected ${req.method} ${req.url}', 500);
    });

    final out = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: 'pw',
      client: mock,
    );
    expect(out.status, ElteAuthStatus.ok);
    expect(out.accessToken, 'JWT_LB');
    expect(out.resolvedBaseUrl, 'https://hallgato5.neptun.elte.hu');
  });

  // ---- Fixtures captured from a real neptun.elte.hu session (HAR, Dec 2026). ----
  // Values (tokens, keys, codes) are replaced with placeholders; markup is verbatim.

  const realLoginForm = r'''
<form action="/Account/Login" method="post">
    <div class="form-group">
        <label class="form-label" for="LoginName">Azonosító</label>
        <input class="form-control" autofocus="autofocus" autocomplete="username" type="text" data-val="true" data-val-length="The field Azonosító must be a string with a minimum length of 2 and a maximum length of 16." data-val-length-max="16" data-val-length-min="2" data-val-regex="Az azonosító hibás!" data-val-regex-pattern="^[a-zA-Z][a-zA-Z0-9._]{1,13}$" data-val-required="Az azonosító megadása kötelező!" id="LoginName" maxlength="16" name="LoginName" value="" />
    </div>
    <div class="form-group">
        <label class="form-label" for="Password">Jelszó</label>
        <input class="form-control" autocomplete="current-password" type="password" data-val="true" data-val-length-max="255" data-val-length-min="1" data-val-required="A jelszó megadása kötelező!" id="Password" maxlength="255" name="Password" />
    </div>
    <div class="form-group">
        <input type="hidden" id="ReturnUrl" name="ReturnUrl" value="" />
        <input type="submit" value="Belépés" class="btn btn-primary" />
    </div>
<input name="__RequestVerificationToken" type="hidden" value="REAL_LOGIN_CSRF" /></form>''';

  const realTwoFactorForm = r'''
<form action="/Account/Login2FA" method="post">
    <input type="hidden" data-val="true" data-val-required="The Phase field is required." id="Phase" name="Phase" value="RequestTOTP" />
    <input type="hidden" value="RENDERED_VALUE" data-val="true" data-val-required="The Rendered field is required." id="Rendered" name="Rendered" />
    <input type="hidden" id="NeptunCode" name="NeptunCode" value="ABC123" />
    <input type="hidden" data-val="true" data-val-required="The Key field is required." id="Key" name="Key" value="KEY_VALUE" />
    <input type="hidden" id="ReturnUrl" name="ReturnUrl" value="" />
    <input type="hidden" data-val="true" data-val-required="The HasTOTP field is required." id="HasTOTP" name="HasTOTP" value="True" />
    <input type="hidden" data-val="true" data-val-required="The HasEmail field is required." id="HasEmail" name="HasEmail" value="True" />
    <input type="hidden" id="CodePrefix" name="CodePrefix" value="" />
    <div class="row"><div class="form-group col-md-4">
        <label class="form-label" for="TOTPCode">TOTP kód</label> <a href="javascript:void(0);" data-bs-toggle="tooltip" data-bs-html="true" class="tooltip-link" title="A korábban párosított TOTP alkalmazás (pl. Microsoft Authenticator) által generált kód."><i class="bi-question-circle"></i></a>
        <input class="form-control" autofocus inputmode="numeric" autocomplete="one-time-code" pattern="\d{6}" type="text" data-val="true" data-val-length="The field TOTP kód must be a string with a maximum length of 6." data-val-length-max="6" data-val-regex="A TOTP kód csak számjegyekből állhat!" data-val-regex-pattern="^\d*$" id="TOTPCode" maxlength="6" name="TOTPCode" value="" />
    </div></div>
    <div class="form-group"><button type="submit" class="btn btn-primary">Belépés</button></div>
    <div class="form-group"><button type="submit" name="GetTOTPPairing" value="true" class="btn btn-link p-0" formnovalidate>Új TOTP párosítás</button></div>
    <hr />
    <div class="form-group"><button type="submit" name="GetEmail" value="true" class="btn btn-secondary" formnovalidate>E-mail</button></div>
<input name="__RequestVerificationToken" type="hidden" value="REAL_2FA_CSRF" /></form>''';

  const realLangForm = r'''
<form method="post" id="selectLanguageForm" action="/Home/SetLanguage">
    <input type="hidden" name="returnUrl" value="/" />
    <input type="hidden" name="culture" value="en" />
    <button type="submit" class="btn btn-link nav-link" title="Switch language to English"><img src="/img/flag_en.png" alt="Angol zászló" /></button>
<input name="__RequestVerificationToken" type="hidden" value="REAL_LANG_CSRF" /></form>''';

  const realHomeNav = r'''
<div class="navbar-nav align-items-center">
    <a class="nav-link" href="/">Hirdetések</a>
    <a class="nav-link" href="/ToNeptunWeb/ToNeptunHWeb">Hallgatói web</a>
</div>''';

  test('Real ELTE markup: login form, Login2FA form (TOTPCode) and nav are parsed correctly', () {
    final login = ElteHtmlParser.findLoginForm('<html>$realLangForm$realLoginForm</html>');
    expect(login, isNotNull);
    expect(login!.action, '/Account/Login');
    expect(login.hiddenFields.keys.toSet(), {'ReturnUrl', '__RequestVerificationToken'});
    expect(login.hiddenFields['__RequestVerificationToken'], 'REAL_LOGIN_CSRF');

    final twoFactor =
        ElteHtmlParser.findTwoFactorForm('<html>$realLangForm$realTwoFactorForm</html>');
    expect(twoFactor, isNotNull);
    expect(twoFactor!.action, '/Account/Login2FA');
    expect(twoFactor.codeFieldName, 'TOTPCode');
    expect(twoFactor.hiddenFields.keys.toSet(), {
      'Phase', 'Rendered', 'NeptunCode', 'Key', 'ReturnUrl',
      'HasTOTP', 'HasEmail', 'CodePrefix', '__RequestVerificationToken',
    });
    expect(twoFactor.hiddenFields['Phase'], 'RequestTOTP');
    // Submit buttons (GetEmail / GetTOTPPairing) must never be echoed back.
    expect(twoFactor.hiddenFields.containsKey('GetEmail'), isFalse);
    expect(twoFactor.hiddenFields.containsKey('GetTOTPPairing'), isFalse);
    // The login page itself must not be mistaken for a 2FA page (type=submit is not a text input).
    expect(ElteHtmlParser.findTwoFactorForm('<html>$realLangForm$realLoginForm</html>'), isNull);

    expect(ElteHtmlParser.findStudentWebHref(realHomeNav), '/ToNeptunWeb/ToNeptunHWeb');
  });

  test('Real ELTE chain: login 302 -> Login2FA?NeptunCode&Key -> POST Login2FA -> 302 / -> ToNeptunHWeb -> OuterLogin', () async {
    final mock = MockClient((req) async {
      final url = req.url.toString();
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/Account/Login') {
        return _utf8Html('<html>$realLangForm$realLoginForm</html>', headers: {'set-cookie': '.Potlap.Antiforgery=A1; path=/; samesite=strict; httponly, .Potlap.Session=S1; path=/; httponly'});
      }
      if (req.method == 'POST' && url == 'https://neptun.elte.hu/Account/Login') {
        expect(req.bodyFields.keys.toSet(), {'LoginName', 'Password', 'ReturnUrl', '__RequestVerificationToken'});
        expect(req.bodyFields['__RequestVerificationToken'], 'REAL_LOGIN_CSRF');
        return http.Response('', 302, headers: {
          'location': '/Account/Login2FA?NeptunCode=ABC123&Key=KEY_VALUE',
          'set-cookie': '.Potlap.Session=S2; path=/; httponly',
        });
      }
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/Account/Login2FA?NeptunCode=ABC123&Key=KEY_VALUE') {
        expect(req.headers['Cookie'], contains('.Potlap.Session=S2'));
        return _utf8Html('<html>$realLangForm$realTwoFactorForm</html>');
      }
      if (req.method == 'POST' && url == 'https://neptun.elte.hu/Account/Login2FA') {
        // Exactly the nine fields the browser sent; no GetEmail / GetTOTPPairing.
        expect(req.bodyFields.keys.toSet(), {
          'Phase', 'Rendered', 'NeptunCode', 'Key', 'ReturnUrl',
          'HasTOTP', 'HasEmail', 'CodePrefix', 'TOTPCode', '__RequestVerificationToken',
        });
        expect(req.bodyFields['TOTPCode'], '123456');
        expect(req.bodyFields['__RequestVerificationToken'], 'REAL_2FA_CSRF');
        expect(req.bodyFields['Key'], 'KEY_VALUE');
        return http.Response('', 302, headers: {
          'location': '/',
          'set-cookie': '.Potlap.Session=S3; path=/; httponly',
        });
      }
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/') {
        return _utf8Html('<html>$realHomeNav</html>');
      }
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/ToNeptunWeb/ToNeptunHWeb') {
        expect(req.headers['Cookie'], contains('.Potlap.Session=S3'));
        return http.Response('', 302,
            headers: {'location': 'https://hallgato4.neptun.elte.hu/outerlogin?guid=REAL-GUID'});
      }
      if (req.method == 'POST' && url == 'https://hallgato4.neptun.elte.hu/api/Account/OuterLogin') {
        expect((jsonDecode(req.body) as Map)['guid'], 'REAL-GUID');
        return http.Response(jsonEncode({'data': {'accessToken': 'JWT_REAL'}}), 200);
      }
      return http.Response('Unexpected ${req.method} $url', 500);
    });

    final step1 = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: 'pw',
      client: mock,
    );
    expect(step1.status, ElteAuthStatus.twoFactorRequired);
    expect(step1.pendingSession!.twoFactorPageUri.path, '/Account/Login2FA');

    final step2 = await ElteOuterLogin.completeTwoFactor(
      pending: step1.pendingSession!,
      code: '123456',
      client: mock,
    );
    expect(step2.status, ElteAuthStatus.ok);
    expect(step2.accessToken, 'JWT_REAL');
    expect(step2.resolvedBaseUrl, 'https://hallgato4.neptun.elte.hu');
  });

  // The GET page of /ToNeptunWeb/ToNeptunHWeb is NOT in the HAR; this markup is
  // reconstructed from the POST the browser sent (type HWeb, empty index, token).
  const handOverForm = r'''
<form method="post" action="/ToNeptunWeb/ToNeptunHWeb">
    <input type="hidden" name="NeptunWebType" value="HWeb" />
    <input type="hidden" name="NeptunWebIndex" value="" />
    <button type="submit">Hallgatói web</button>
<input name="__RequestVerificationToken" type="hidden" value="HANDOVER_CSRF" /></form>''';

  test('findStudentWebForm picks the NeptunWebType hand-over form and skips language/theme forms', () {
    final form = ElteHtmlParser.findStudentWebForm('<html>$realLangForm$handOverForm</html>');
    expect(form, isNotNull);
    expect(form!.action, '/ToNeptunWeb/ToNeptunHWeb');
    expect(form.hiddenFields['NeptunWebType'], 'HWeb');
    expect(form.hiddenFields['__RequestVerificationToken'], 'HANDOVER_CSRF');
    expect(ElteHtmlParser.findStudentWebForm('<html>$realLangForm$realLoginForm</html>'), isNull);
  });

  test('Real hand-over: GET ToNeptunHWeb gives a form, POST of it 302s to hallgato1 ?GUID=&languageid=, OuterLogin ok', () async {
    final mock = MockClient((req) async {
      final url = req.url.toString();
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/Account/Login') {
        return _utf8Html('<html>$realLangForm$realLoginForm</html>', headers: {'set-cookie': '.Potlap.Session=S1; path=/; httponly'});
      }
      if (req.method == 'POST' && url == 'https://neptun.elte.hu/Account/Login') {
        return http.Response('', 302, headers: {'location': '/', 'set-cookie': '.Potlap.Session=S2; path=/'});
      }
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/') {
        return _utf8Html('<html>$realHomeNav</html>');
      }
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/ToNeptunWeb/ToNeptunHWeb') {
        return _utf8Html('<html>$realLangForm$handOverForm</html>');
      }
      if (req.method == 'POST' && url == 'https://neptun.elte.hu/ToNeptunWeb/ToNeptunHWeb') {
        expect(req.headers['Cookie'], contains('.Potlap.Session=S2'));
        expect(req.bodyFields, {
          'NeptunWebType': 'HWeb',
          'NeptunWebIndex': '',
          '__RequestVerificationToken': 'HANDOVER_CSRF',
        });
        return http.Response('', 302, headers: {
          'location': 'https://hallgato1.neptun.elte.hu/outerlogin?GUID=UPPER-GUID&languageid=1038',
        });
      }
      if (req.method == 'POST' && url == 'https://hallgato1.neptun.elte.hu/api/Account/OuterLogin') {
        expect((jsonDecode(req.body) as Map)['guid'], 'UPPER-GUID');
        return http.Response(
          jsonEncode({
            'data': {
              'userName': 'x',
              'accessToken': 'JWT_POST',
              'isCaptchaRequired': false,
              'isTwoFactorRequired': false,
              'sessionTimeoutInMinutes': 30,
            },
            'notification': [],
          }),
          200,
        );
      }
      return http.Response('Unexpected ${req.method} $url', 500);
    });

    final out = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: 'pw',
      client: mock,
    );
    expect(out.status, ElteAuthStatus.ok);
    expect(out.accessToken, 'JWT_POST');
    expect(out.resolvedBaseUrl, 'https://hallgato1.neptun.elte.hu');
  });

  test('Diagnostics trail names the failing step and never leaks queries, tokens or credentials', () async {
    final mock = MockClient((req) async {
      final url = req.url.toString();
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/Account/Login') {
        return _utf8Html('<html>$realLangForm$realLoginForm</html>');
      }
      if (req.method == 'POST' && url == 'https://neptun.elte.hu/Account/Login') {
        return http.Response('', 302, headers: {
          'location': '/Account/Login2FA?NeptunCode=ABC123&Key=SECRET_KEY',
        });
      }
      if (req.method == 'GET' && req.url.path == '/Account/Login2FA') {
        // Server misbehaves: redirects off ELTE.
        return http.Response('', 302, headers: {'location': 'http://evil.example.com/x?t=SECRET_TOKEN'});
      }
      return http.Response('Unexpected ${req.method} $url', 500);
    });

    final out = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: 'hunter2-secret',
      client: mock,
    );
    expect(out.status, ElteAuthStatus.networkError);
    final d = out.diagnostics!;
    expect(d, contains('G neptun.elte.hu/Account/Login 200'));
    expect(d, contains('P neptun.elte.hu/Account/Login 302->neptun.elte.hu/Account/Login2FA'));
    expect(d, contains('StateError(Refusing redirect to http://evil.example.com)'));
    for (final secret in ['SECRET_KEY', 'SECRET_TOKEN', 'hunter2-secret', 'NeptunCode', '?']) {
      expect(d.contains(secret), isFalse, reason: 'diagnostics leaked "$secret": $d');
    }
  });

  test('DiagLog.sanitize removes secrets and token-like values', () {
    DiagLog.debugForceEnabled(true);
    DiagLog.clear();
    DiagLog.addSecret('Hunter2-Secret');
    DiagLog.addSecret('ABC123');
    const jwt = 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.c2lnbmF0dXJl';
    final out = DiagLog.sanitize(
      'pw=hunter2-secret user=abc123 jwt=$jwt '
      'guid=123e4567-e89b-12d3-a456-426614174000 mail=a.b@elte.hu '
      'tok=${'A' * 40} code=XY12Z9 url=https://neptun.elte.hu/Account/Login2FA?NeptunCode=Q&Key=K',
    );
    for (final leaked in [
      'unter2', 'ABC123', 'abc123', 'eyJ', '123e4567', 'a.b@', 'AAAAAAAA', 'XY12Z9', 'Key=K', 'NeptunCode',
    ]) {
      expect(out.contains(leaked), isFalse, reason: 'leaked "$leaked" in: $out');
    }
    expect(out, contains('https://neptun.elte.hu/Account/Login2FA?<query>'));
    DiagLog.clear();
    DiagLog.debugForceEnabled(false);
  });

  test('DiagLog is a no-op when disabled', () {
    DiagLog.debugForceEnabled(false);
    DiagLog.clear();
    DiagLog.log('x', 'anything');
    expect(DiagLog.hasEntries, isFalse);
  });

  test('Full ELTE chain with logging on: log shows the steps and contains no secret', () async {
    DiagLog.debugForceEnabled(true);
    DiagLog.clear();
    const password = 'hunter2-secret';
    final mock = MockClient((req) async {
      final url = req.url.toString();
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/Account/Login') {
        return _utf8Html('<html><head><title>Belépés</title></head>$realLangForm$realLoginForm</html>',
            headers: {'set-cookie': '.Potlap.Session=SESSION_SECRET_VALUE_1234567; path=/; httponly'});
      }
      if (req.method == 'POST' && url == 'https://neptun.elte.hu/Account/Login') {
        return http.Response('', 302, headers: {
          'location': '/Account/Login2FA?NeptunCode=ABC123&Key=KEY_VALUE',
        });
      }
      if (req.method == 'GET' && req.url.path == '/Account/Login2FA') {
        return _utf8Html('<html>$realLangForm$realTwoFactorForm</html>');
      }
      if (req.method == 'POST' && url == 'https://neptun.elte.hu/Account/Login2FA') {
        return http.Response('', 302, headers: {'location': '/'});
      }
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/') {
        return _utf8Html('<html>$realHomeNav</html>');
      }
      if (req.method == 'GET' && url == 'https://neptun.elte.hu/ToNeptunWeb/ToNeptunHWeb') {
        return _utf8Html('<html>$realLangForm$handOverForm</html>');
      }
      if (req.method == 'POST' && url == 'https://neptun.elte.hu/ToNeptunWeb/ToNeptunHWeb') {
        return http.Response('', 302, headers: {
          'location': 'https://hallgato1.neptun.elte.hu/outerlogin?GUID=123e4567-e89b-12d3-a456-426614174000&languageid=1038',
        });
      }
      if (req.method == 'POST' && url == 'https://hallgato1.neptun.elte.hu/api/Account/OuterLogin') {
        return http.Response(
          jsonEncode({
            'data': {
              'userName': 'ABC123',
              'accessToken': 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.c2lnbmF0dXJl',
              'isCaptchaRequired': false,
              'isTwoFactorRequired': false,
              'sessionTimeoutInMinutes': 30,
            },
            'notification': [],
          }),
          200,
        );
      }
      return http.Response('Unexpected ${req.method} $url', 500);
    });

    final step1 = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: password,
      client: mock,
    );
    expect(step1.status, ElteAuthStatus.twoFactorRequired);
    final step2 = await ElteOuterLogin.completeTwoFactor(
      pending: step1.pendingSession!,
      code: '987654',
      client: mock,
    );
    expect(step2.status, ElteAuthStatus.ok);

    final dump = DiagLog.dump(header: 'test');
    // The log is useful ...
    for (final expected in [
      'startLogin', '2FA form found', 'codeField=TOTPCode', 'Login2FA', 'ToNeptunHWeb',
      'hand-over POST', 'OuterLogin response 200', 'accessToken:str', 'result=ok',
      'NeptunWebType', 'GetEmail',
    ]) {
      expect(dump, contains(expected), reason: 'missing "$expected" in:\n$dump');
    }
    // ... and contains no secret, value or query string.
    for (final leaked in [
      password, 'ABC123', '987654', 'SESSION_SECRET_VALUE', 'KEY_VALUE', 'REAL_2FA_CSRF',
      'REAL_LOGIN_CSRF', 'HANDOVER_CSRF', 'eyJhbGci', '123e4567', 'NeptunCode=', 'Key=',
    ]) {
      expect(dump.contains(leaked), isFalse, reason: 'leaked "$leaked" in:\n$dump');
    }
    DiagLog.clear();
    DiagLog.debugForceEnabled(false);
  });

  test('A TLS failure is reported with its reason and the host, not just the type', () async {
    final mock = MockClient((req) async {
      throw _FakeHandshake(
        'HandshakeException: Handshake error in client (OS Error: \n\tCERTIFICATE_VERIFY_FAILED: '
        'unable to get local issuer certificate(handshake.cc:393))',
      );
    });
    final out = await ElteOuterLogin.startLogin(
      baseUrl: 'https://hallgato1.neptun.elte.hu',
      username: 'ABC123',
      password: 'pw',
      client: mock,
    );
    expect(out.status, ElteAuthStatus.networkError);
    expect(out.diagnostics, contains('HandshakeException'));
    expect(out.diagnostics, contains('CERTIFICATE_VERIFY_FAILED'));
    expect(out.diagnostics, contains('unable to get local issuer certificate'));
    expect(out.diagnostics, contains('@ GET neptun.elte.hu/Account/Login'));
  });

  test('ELTE client with the bundled HARICA root can be created', () {
    final c = createElteHttpClient();
    expect(c, isNotNull);
    c.close();
  });
}

class _FakeHandshake implements Exception {
  final String text;
  _FakeHandshake(this.text);
  @override
  String toString() => text;
}
