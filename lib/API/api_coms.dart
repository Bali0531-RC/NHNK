import 'package:nhnk/platform_support.dart';
import 'dart:async';
import 'dart:convert' as conv;
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:nhnk/API/elte_outer_login.dart';
import 'package:nhnk/API/renewal_prompt_gate.dart';
import 'package:nhnk/study_week.dart';
import 'package:nhnk/API/ics_calendar.dart';
import 'package:nhnk/API/totp.dart';
import 'package:nhnk/API/training_switcher.dart';
import 'package:nhnk/Misc/clickable_text_span.dart';
import 'package:nhnk/colors.dart';
import 'package:nhnk/language.dart';
import '../neptun_outage_watch.dart';
import '../Misc/html_message_view.dart';
import '../storage.dart' as storage;
import '../startup_trace.dart';
import 'dart:developer' as debug;
import '../storage.dart';

/// The demo account's fixtures are the only thing most visitors ever see, so they
/// follow the app language instead of staying Hungarian.
String _demoText(String hu, String en) => AppStrings.getCurrentLangCode() == 'hu' ? hu : en;

/// The language, theme and version manifests are fetched from GitHub rather than
/// Neptun. Every caller already treats null as "not available", but with no network
/// these threw out of fire-and-forget startup tasks instead of returning it.
Future<http.Response?> _tryGet(Uri url) async {
  try {
    return await http.get(url);
  } catch (_) {
    return null;
  }
}
  
  class URLs{
    static const String TRAININGS_URL = "/api/GetTrainings";
    static const String CALENDAR_URL = "/api/GetCalendarData";
    static const String PERIODTERMS_URL = "/api/GetPeriodTerms";
    static const String PERIODS_URL = "/api/GetPeriods";
    static const String GETCASHIN_URL = "/api/GetCashinData";
    static const String MARKBOOK_URL = "/api/GetMarkbookData";
    static const String MESSAGES_URL = "/api/GetMessages";
    static const String MESSAGE_SET_READ = "/api/SetReadedMessage";
  }

  /// Some institutes run several interchangeable Neptun nodes -- Pannon answers on
  /// neptun-ws01 and neptun-ws03, and a dead node tends to hang rather than refuse,
  /// so a stalled request is the signal to move to another host.
  class InstituteFailover{
    static bool _switching = false;

    static String? originOf(String? url){
      if(url == null || url.isEmpty) return null;
      final parsed = Uri.tryParse(url);
      if(parsed == null || !parsed.hasAuthority) return null;
      return '${parsed.scheme}://${parsed.authority}';
    }

    /// Keeps whatever path the stored URL picked up during login -- the old API appends
    /// /MobileService.svc -- and only moves it onto a different host.
    static String? swapOrigin(String url, String newOrigin){
      final parsed = Uri.tryParse(url);
      if(parsed == null || !parsed.hasAuthority) return null;
      final idx = url.indexOf(parsed.authority);
      if(idx < 0) return null;
      return '$newOrigin${url.substring(idx + parsed.authority.length)}';
    }

    /// Points a request that was built against the old host at the current one.
    static Uri? rebuild(Uri original){
      final origin = originOf(storage.DataCache.getInstituteUrl());
      if(origin == null) return null;
      final swapped = swapOrigin(original.toString(), origin);
      return swapped == null ? null : Uri.tryParse(swapped);
    }

    /// Statuses that mean the whole node is unavailable, not that one endpoint failed.
    /// A plain 500 is left out: it is usually one broken endpoint, and switching hosts
    /// over it would log in again for nothing.
    static bool isHostDown(int statusCode) =>
        statusCode == 502 || statusCode == 503 || statusCode == 504;

    static Future<bool> _isAlive(String baseUrl) async{
      try{
        // Short on purpose: the whole point is not to sit through another stalled connect.
        final resp = await http.get(Uri.parse('$baseUrl/api/Account/Authenticate'))
            .timeout(const Duration(seconds: 6));
        // A live node rejects the GET with JSON; a web front-end on the same name
        // answers with a page, and logging into that would never work.
        final body = resp.body.trimLeft();
        if(body.startsWith('<!DOCTYPE') || body.startsWith('<html')) return false;
        return true;
      }
      catch(_){
        return false;
      }
    }

    static Future<List<String>> _lookupPool(String? currentOrigin) async{
      if(currentOrigin == null) return [];
      try{
        final json = await InstitutesRequest.fetchInstitutesJSON();
        if(json == null) return [];
        for(final institute in InstitutesRequest.getDataFromInstitutesJSON(json)){
          if(institute.Fallbacks.isEmpty) continue;
          final pool = [institute.URL, ...institute.Fallbacks];
          if(pool.any((u) => originOf(u) == currentOrigin)){
            return pool;
          }
        }
      }
      catch(_){ }
      return [];
    }

    /// Tokens and cookies are issued per host, so the saved credentials have to be
    /// replayed against the new one before anything else will work.
    static Future<bool> trySwitch() async{
      // Also stops the login inside a switch from recursing back into here.
      if(_switching) return false;

      final current = storage.DataCache.getInstituteUrl();
      final username = storage.DataCache.getUsername();
      final password = await storage.DataCache.getPassword();

      if(current == null || current.isEmpty) return false;
      if(username == null || username.isEmpty || password == null || password.isEmpty) return false;
      if(storage.DataCache.getIsDemoAccount() ?? false) return false;

      final currentOrigin = originOf(current);
      var pool = storage.DataCache.getInstituteFallbackUrls();
      if(pool.isEmpty){
        pool = await _lookupPool(currentOrigin);
        if(pool.isNotEmpty){
          await storage.DataCache.setInstituteFallbackUrls(pool);
        }
      }
      if(pool.isEmpty) return false;

      _switching = true;
      try{
        for(final candidate in pool){
          final candidateOrigin = originOf(candidate);
          if(candidateOrigin == null || candidateOrigin == currentOrigin) continue;
          if(!await _isAlive(candidate)) continue;

          final target = swapOrigin(current, candidateOrigin);
          if(target == null) continue;

          // Leaves the existing session untouched unless the new host accepts the
          // credentials, so a failed attempt cannot log the user out.
          final result = await InstitutesRequest.validateLoginCredentialsUrl(target, username, password);
          if(result == 1){
            debug.log('Institute endpoint switched to $candidateOrigin');
            CalendarRequest.invalidateTrainingId();
            return true;
          }
        }
      }
      catch(e){
        debug.log('Endpoint switch failed: $e');
      }
      finally{
        _switching = false;
      }
      return false;
    }
  }
  
  class _APIRequest{
    // POST-REQUEST for old API and modern login
    static Future<String> postRequest(Uri url, String requestBody,{String? bearerToken, bool isRetry = false}) async{
      // dart:io has no web implementation; the demo build never makes these calls anyway.
      if(!AppPlatform.isWeb) HttpOverrides.global = NeptunCerts.getCerts();
  
      final client = http.Client();
      final request = http.Request('POST', url);

      request.headers['Content-Type'] = 'application/json';
      if (bearerToken != null && bearerToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $bearerToken';
      }
      request.body = requestBody;

      var response;
      try{
        response = await client.send(request).then((response) {
          // Read and return the response
          return response.stream.bytesToString();
        });

        if (response != null) {
          String responseString = response.toString().trim();
          if (responseString.startsWith('<!DOCTYPE html') || responseString.startsWith('<html')){
            client.close();
            return '{"ErrorMessage": "Hibás URL vagy a Neptun szervere weboldalt küldött válaszként"}';
          }
          NeptunOutageWatch.reportSuccess();
        }
      }
      catch(error){
        client.close();
        if(!isRetry && await InstituteFailover.trySwitch()){
          final rebuilt = InstituteFailover.rebuild(url);
          if(rebuilt != null){
            final refreshed = bearerToken == null || bearerToken.isEmpty
                ? bearerToken
                : await storage.DataCache.getAccessToken();
            return postRequest(rebuilt, requestBody, bearerToken: refreshed, isRetry: true);
          }
        }
        NeptunOutageWatch.reportOutage();
        return '{"ErrorMessage": "Hálózati hiba: $error"}';
      }

      // Close the client when done
      client.close();
  
      return response ?? '{}';
    }

    static Future<http.Response> postRequestRaw(Uri url, String requestBody,{String? bearerToken, String? cookie, bool isRetry = false}) async {
      // dart:io has no web implementation; the demo build never makes these calls anyway.
      if(!AppPlatform.isWeb) HttpOverrides.global = NeptunCerts.getCerts();
  
      final client = http.Client();
      final request = http.Request('POST', url);

      request.headers['Content-Type'] = 'application/json';
      if (bearerToken != null && bearerToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $bearerToken';
      }
      if (cookie != null && cookie.isNotEmpty) {
        request.headers['Cookie'] = cookie;
      }
      request.body = requestBody;

      final sw = Stopwatch()..start();
      try {
        final streamedResponse = await client.send(request);
        final response = await http.Response.fromStream(streamedResponse);
        client.close();
        NetTrace.record(url, sw.elapsedMilliseconds,
            method: 'POST', status: response.statusCode,
            bytes: response.bodyBytes.length, sentBytes: requestBody.length);
        if (response.statusCode >= 500) {
          NeptunOutageWatch.reportOutage();
        } else {
          NeptunOutageWatch.reportSuccess();
        }
        return response;
      } catch (e) {
        client.close();
        NetTrace.record(url, sw.elapsedMilliseconds,
            method: 'POST', failed: true, sentBytes: requestBody.length);
        if(!isRetry && await InstituteFailover.trySwitch()){
          final rebuilt = InstituteFailover.rebuild(url);
          final refreshedToken = await storage.DataCache.getAccessToken();
          final refreshedCookie = await storage.DataCache.getSessionCookie();
          if(rebuilt != null){
            return postRequestRaw(
              rebuilt,
              requestBody,
              bearerToken: refreshedToken ?? bearerToken,
              cookie: refreshedCookie ?? cookie,
              isRetry: true,
            );
          }
        }
        NeptunOutageWatch.reportOutage();
        rethrow;
      }
    }

    static Future<void> _extractAndSaveCookiesAndTokens(http.Response response, String username) async {
      final setCookie = response.headers['set-cookie'];
      if (setCookie == null || setCookie.isEmpty) return;

      // Extract device cookie: devicecookie-<BASE64_NEPTUN_CODE>=<VALUE>
      final deviceCookieRegExp = RegExp(r'devicecookie-[a-zA-Z0-9+/=]+=([a-zA-Z0-9+/=]+)');
      final deviceCookieMatch = deviceCookieRegExp.firstMatch(setCookie);
      if (deviceCookieMatch != null) {
        final cookieValue = deviceCookieMatch.group(1);
        await storage.DataCache.setDeviceCookie(username, cookieValue);
      }

      // Session cookie: <GUID>=<JWT>. GetNewTokens needs the whole pair, so the name is kept too.
      final refreshTokenRegExp = RegExp(r'([^=;\s,]+)=(eyJ[a-zA-Z0-9\-_\.]+)');
      final refreshTokenMatch = refreshTokenRegExp.firstMatch(setCookie);
      if (refreshTokenMatch != null) {
        await storage.DataCache.setRefreshToken(refreshTokenMatch.group(2));
        await storage.DataCache.setSessionCookie(refreshTokenMatch.group(0));
      }
    }

    static bool _isRefreshingToken = false;
    static DateTime? _lastRenewalFinishedAt;

    static Future<bool> tryTokenRefresh() async {
      try {
        // GetNewTokens authenticates with the *access* token plus the session cookie;
        // either one alone is rejected, and no 2FA code is involved.
        final accessToken = await storage.DataCache.getAccessToken();
        final sessionCookie = await storage.DataCache.getSessionCookie();
        if (accessToken == null || accessToken.isEmpty || sessionCookie == null || sessionCookie.isEmpty) {
          return false;
        }

        final baseUrl = storage.DataCache.getInstituteUrl();
        if (baseUrl == null || baseUrl.isEmpty) {
          return false;
        }

        String cookieHeader = sessionCookie;
        final username = storage.DataCache.getUsername();
        if (username != null && username.isNotEmpty) {
          final deviceCookie = await storage.DataCache.getDeviceCookie(username);
          if (deviceCookie != null && deviceCookie.isNotEmpty) {
            final b64 = conv.base64.encode(conv.utf8.encode(username.toUpperCase()));
            cookieHeader = '$cookieHeader; devicecookie-$b64=$deviceCookie';
          }
        }

        final refreshUrl = Uri.parse("$baseUrl/api/Account/GetNewTokens");
        final response = await postRequestRaw(refreshUrl, "{}", bearerToken: accessToken, cookie: cookieHeader);

        if (response.statusCode == 200) {
          final bodyJson = conv.jsonDecode(response.body);
          // The token sits at the root here, unlike Account/Authenticate which nests it under "data".
          final newAccessToken = bodyJson["accessToken"] ?? bodyJson["data"]?["accessToken"];
          if (newAccessToken != null) {
            await storage.DataCache.setAccessToken(newAccessToken);
            CalendarRequest.invalidateTrainingId();

            if (username != null) {
              await _extractAndSaveCookiesAndTokens(response, username);
            }
            return true;
          }
        }
      } catch (e) {
        debug.log("Error during token refresh: $e");
      }
      return false;
    }

    /// Renews the session once even when several requests hit a 401 together.
    static Future<void> _renewSession() async {
      // Requests that failed together queue up here. The first renewal already replaced
      // the tokens they retry with, so a second full login right behind it only
      // creates another portal session (and, without a stored secret, another 2FA
      // challenge) for nothing.
      final last = _lastRenewalFinishedAt;
      if (!_isRefreshingToken && last != null && DateTime.now().difference(last) < const Duration(seconds: 5)) {
        return;
      }
      if (!_isRefreshingToken) {
        _isRefreshingToken = true;
        try {
          debug.log("Token lejárt! Automatikus újra-bejelentkezés indítása...");

          bool refreshSuccess = false;
          if (storage.DataCache.getIsModernApi()) {
            refreshSuccess = await tryTokenRefresh();
          }

          if (!refreshSuccess) {
            final username = storage.DataCache.getUsername();
            final password = await storage.DataCache.getPassword();
            final baseUrl = storage.DataCache.getInstituteUrl();

            if (username == null ||
                username.isEmpty ||
                password == null ||
                password.isEmpty ||
                baseUrl == null ||
                baseUrl.isEmpty) {
              InstitutesRequest.onCorruptedSessionDetected?.call();
              return;
            }

            // A code prompt is open (or was just dismissed): a new login would replace the
            // portal session that code is meant for.
            if (InstitutesRequest.renewalPromptGate.blocksRelogin) return;

            final result = await InstitutesRequest.validateLoginCredentialsUrl(baseUrl, username, password);
            // 2: the login needs a code and no stored secret could answer it. Ask the
            // user instead of leaving every request failing until they sign in again.
            final prompt = InstitutesRequest.onTwoFactorNeededForRenewal;
            if (result == 2) {
              if (prompt == null) {
                InstitutesRequest.twoFactorPromptPending = true;
              } else if (InstitutesRequest.renewalPromptGate.tryOpen()) {
                prompt();
              }
            }
          }
        } catch (e) {
          debug.log("Hiba a munkamenet megújításakor: $e");
        } finally {
          _isRefreshingToken = false;
          _lastRenewalFinishedAt = DateTime.now();
        }
      } else {
        debug.log("Egy másik fül már frissít, várakozás...");
        int waitedMs = 0;
        while (_isRefreshingToken && waitedMs < 15000) {
          await Future.delayed(const Duration(milliseconds: 100));
          waitedMs += 100;
        }
      }
    }

    /// For binary downloads, where decoding the body as text would corrupt it.
    static Future<http.Response?> getBytes(Uri url, {required String bearerToken, bool isRetry = false}) async {
      if(!AppPlatform.isWeb) HttpOverrides.global = NeptunCerts.getCerts();
      final client = http.Client();
      final request = http.Request('GET', url);
      request.headers['Authorization'] = 'Bearer $bearerToken';

      final sw = Stopwatch()..start();
      try {
        final response = await http.Response.fromStream(await client.send(request));
        client.close();
        NetTrace.record(url, sw.elapsedMilliseconds,
            method: 'GET', status: response.statusCode, bytes: response.bodyBytes.length);
        if (response.statusCode == 401 && !isRetry) {
          await _renewSession();
          final newToken = await storage.DataCache.getAccessToken();
          if (newToken == null) return null;
          return await getBytes(url, bearerToken: newToken, isRetry: true);
        }
        return response;
      } catch (e) {
        client.close();
        debug.log('Download failed: $e');
        return null;
      }
    }

    static Future<({int statusCode, String body})> getRequestWithStatus(Uri url, {required String bearerToken, bool isRetry = false}) async {
      // dart:io has no web implementation; the demo build never makes these calls anyway.
      if(!AppPlatform.isWeb) HttpOverrides.global = NeptunCerts.getCerts();
      final client = http.Client();
      final request = http.Request('GET', url);
      request.headers['Authorization'] = 'Bearer $bearerToken';
      request.headers['Content-Type'] = 'application/json';

      final sw = Stopwatch()..start();
      try {
        final streamedResponse = await client.send(request);
        final response = await http.Response.fromStream(streamedResponse);
        client.close();
        NetTrace.record(url, sw.elapsedMilliseconds,
            method: 'GET', status: response.statusCode, bytes: response.bodyBytes.length);

        // Ha a token lejárt:
        if (InstitutesRequest.isTopLevelAuthFailure(response.statusCode, response.body) && !isRetry) {

          await _renewSession();

          // Mindenki megkapja az új tokent, és újra próbálkozik
          final newToken = await storage.DataCache.getAccessToken();
          if (newToken != null && newToken.isNotEmpty) {
            return await getRequestWithStatus(url, bearerToken: newToken, isRetry: true);
          }
        }

        // The host is up but not serving (gateway error, app pool stopped). Move to a
        // fallback node like a refused connection does; otherwise a session that once
        // failed over to this node stays on it for as long as it is down.
        if (InstituteFailover.isHostDown(response.statusCode) && !isRetry && await InstituteFailover.trySwitch()) {
          final rebuilt = InstituteFailover.rebuild(url);
          final refreshed = await storage.DataCache.getAccessToken();
          if (rebuilt != null && refreshed != null) {
            return await getRequestWithStatus(rebuilt, bearerToken: refreshed, isRetry: true);
          }
        }

        if (response.statusCode >= 500) {
          NeptunOutageWatch.reportOutage();
        } else {
          NeptunOutageWatch.reportSuccess();
        }

        return (statusCode: response.statusCode, body: response.body);
      } catch (e) {
        client.close();
        if(!isRetry && await InstituteFailover.trySwitch()){
          final rebuilt = InstituteFailover.rebuild(url);
          final refreshed = await storage.DataCache.getAccessToken();
          if(rebuilt != null && refreshed != null){
            return await getRequestWithStatus(rebuilt, bearerToken: refreshed, isRetry: true);
          }
        }
        NeptunOutageWatch.reportOutage();
        return (statusCode: 0, body: conv.json.encode({'ErrorMessage': '$e'}));
      }
    }

    static Future<String> getRequest(Uri url, {required String bearerToken, bool isRetry = false}) async {
      final res = await getRequestWithStatus(url, bearerToken: bearerToken, isRetry: isRetry);
      return res.body;
    }

    static String getGenericPostData(String username, String password){
      return conv.json.encode({
        'UserLogin': username,
        'Password': password,
      });
    }
  
    static Future<List<Term>> _getTermIDs() async{
      if(storage.DataCache.getIsDemoAccount()!){
        return <Term>[Term(70876, _demoText('DEMO Félév', 'DEMO Semester'))];
      }
      return getTerms();
    }

    static Future<List<Term>> getTerms() async{
      if(storage.DataCache.getIsDemoAccount()!){
        return <Term>[Term(70876, _demoText('DEMO Félév', 'DEMO Semester'))];
      }
      final username = storage.DataCache.getUsername();
      final password = await storage.DataCache.getPassword();
      final url = Uri.parse(storage.DataCache.getInstituteUrl()! + URLs.PERIODTERMS_URL);
      final request = await _APIRequest.postRequest(url, _APIRequest.getGenericPostData(username!, password!));

      final decoded = conv.json.decode(request);
      if (decoded['PeriodTermsList'] == null) return [];
      List<dynamic> termList = decoded['PeriodTermsList'];



      List<Term> terms = [];
      for (var term in termList){
        final map = term as Map<String, dynamic>;
        terms.add(Term(map['Id'], map['TermName']));
      }
      return terms;
    }
  }
  
  class InstitutesRequest{
    static Future<List<dynamic>?> fetchInstitutesJSON() async{
      var json;
      try{
        json = await getRawJsonWithNameUrlPairs();
      }
      catch(error){
      }
      return json;
    }

    static Future<List<dynamic>?> getRawJsonWithNameUrlPairs() async{
      final url = Uri.parse('https://raw.githubusercontent.com/Bali0531-RC/NHNK/refs/heads/main/universityNameUrlPairs.json');
      final response = await http.get(url).timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) {
        return null;
      }

      Map<String, dynamic> jsonMap = conv.json.decode(response.body);
      return jsonMap["Institutes"];
    }
  
    /// Whether [raw] may ever become the address the Neptun password is sent to.
    ///
    /// The institute list is downloaded at runtime and the custom URL is typed by hand,
    /// so neither is trusted blindly: it has to be https, name a real DNS host (not an IP
    /// or a bare name) and carry no credentials or odd port in the authority.
    static bool isAcceptableInstituteUrl(String? raw){
      if(raw == null) return false;
      final uri = Uri.tryParse(raw.trim());
      if(uri == null) return false;
      if(uri.scheme.toLowerCase() != 'https') return false;
      if(uri.userInfo.isNotEmpty) return false;
      if(uri.hasPort && uri.port != 443) return false;
      final host = uri.host.toLowerCase();
      if(host.isEmpty || !host.contains('.')) return false;
      if(RegExp(r'^[0-9.]+$').hasMatch(host) || host.contains(':')) return false;
      return RegExp(r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$').hasMatch(host);
    }

    static List<Institute> getDataFromInstitutesJSON(List<dynamic> jsonMap){
      var newList = <Institute>[].toList();
      for (var item in jsonMap){
        if(item is! Map) continue;
        var item2 = Map<String, dynamic>.from(item);
        final name = item2['Name'];
        final url = item2['Url'];
        if(name is! String || url is! String) continue;
        // Optional, and older releases parsing this same file simply ignore it.
        final rawFallbacks = item2['Fallbacks'];
        final fallbacks = rawFallbacks is List
            ? rawFallbacks.whereType<String>().where(isAcceptableInstituteUrl).toList()
            : <String>[];
        //remove obsolete or non existent entries, and anything that is not a safe https host
        if(name != "DEMO" && isAcceptableInstituteUrl(url)) {
          newList.add(Institute(name, url, fallbacks));
        }
      }
      return newList;
    }
    /// Whatever Neptun said about the most recent login attempt, or null.
    ///
    /// Shown instead of guessing, because a suspended account, an expired password and
    /// a typo all used to reach the login screen as the same red "wrong password".
    static String? lastLoginMessage;

    /// True when the attempt never got an answer, as opposed to being refused.
    static bool lastLoginWasNetworkFailure = false;

    /// ELTE only: secret-free step trail of the last attempt (hosts, paths, status
    /// codes, exception types), shown on failures so a bug report says which step broke.
    static String? lastLoginDiagnostics;

    /// Invoked when a background/foreground session renewal discovers that stored
    /// credentials could not be decoded (e.g. after an unmigrated keystore or OEM
    /// cloud backup restore), so the UI can offer a one-tap clean OOBE reset.
    static void Function()? onCorruptedSessionDetected;

    /// Set by the home screen. Called when a background session renewal fell back to a
    /// full login and got as far as the 2FA prompt, which nobody could answer before.
    static void Function()? onTwoFactorNeededForRenewal;

    /// Keeps renewals from starting another login while that prompt is open.
    static final RenewalPromptGate renewalPromptGate = RenewalPromptGate();

    /// A renewal needed a 2FA code before the home screen existed to ask for it (cold
    /// start with an expired session). The home screen picks this up when it opens.
    static bool twoFactorPromptPending = false;

    /// Pulls the human readable part out of the `notification` envelope.
    ///
    /// Entries have been seen as plain strings and as objects, so both are handled.
    static String? serverMessageFrom(dynamic decoded){
      if(decoded is! Map) return null;
      final notifications = decoded['notification'];
      if(notifications is! List || notifications.isEmpty) return null;

      final messages = <String>[];
      for(final item in notifications){
        if(item is String && item.trim().isNotEmpty){
          messages.add(item.trim());
        }
        else if(item is Map){
          for(final key in const ['message', 'Message', 'text', 'Text', 'description']){
            final value = item[key];
            if(value is String && value.trim().isNotEmpty){
              messages.add(value.trim());
              break;
            }
          }
        }
      }
      return messages.isEmpty ? null : messages.join(' ');
    }

    /// A portal login/landing page where JSON was expected. ELTE answers an expired
    /// session with a redirect to its login page, which the HTTP client follows, so the
    /// request ends as a 200 carrying HTML instead of a 401.
    static bool looksLikeHtmlPage(String body) {
      final head = body.trimLeft();
      if (!head.startsWith('<')) return false;
      final start = head.substring(0, head.length < 300 ? head.length : 300).toLowerCase();
      return start.contains('<!doctype html') || start.contains('<html');
    }

    static bool isTopLevelAuthFailure(int statusCode, String body) {
      if (statusCode == 401) return true;
      // A down or overloaded server answers with an HTML error page (IIS 503 "Service
      // Unavailable"). That is an outage, not an expired session: a password login
      // against it cannot help and repeated ones risk locking the account.
      if (statusCode >= 500) return false;
      if (body.trim().isEmpty) return false;
      if (looksLikeHtmlPage(body)) return true;
      try {
        final decoded = conv.json.decode(body);
        if (decoded is Map) {
          final code = decoded['statusCode'] ?? decoded['StatusCode'];
          if (code == 401 || code == 410 || code == '401' || code == '410') {
            return true;
          }
          final msg = decoded['Message'] ?? decoded['message'];
          if (msg is String && msg.startsWith('Authorization has been denied')) {
            return true;
          }
        }
      } catch (_) {}
      return false;
    }

    static EltePendingSession? _pendingElteSession;

    static Future<int> validateLoginCredentials(Institute institute, String username, String password) async{      // Stores the primary too, so a switch away from it can later switch back.
      await storage.DataCache.setInstituteFallbackUrls(
        institute.Fallbacks.isEmpty ? [] : [institute.URL, ...institute.Fallbacks],
      );
      return validateLoginCredentialsUrl(institute.URL, username, password);
    }
    //
// --- 2FA
    static Future<int> validateLoginCredentialsUrl(String rawUrl, String username, String password) async {
      if(username == 'DEMO' && password == 'DEMO'){
        await storage.DataCache.setIsDemoAccount(1);
        return 1;
      }

      String url = rawUrl.trim();
      if (url.endsWith('/')) url = url.substring(0, url.length - 1);
      bool containsAspx = url.toLowerCase().contains('.aspx');

      String baseUrl = url.replaceAll(RegExp(r'/login(\.aspx)?$', caseSensitive: false), '');
      baseUrl = baseUrl.replaceAll(RegExp(r'/MobileService\.svc$', caseSensitive: false), '');

      // Path normalization for specific institutions is handled by the modern API detection below.

      if (!containsAspx && ElteOuterLogin.isElteUrl(baseUrl)) {
        return await _tryElteLogin(baseUrl, username, password);
      }

      if (containsAspx) {

        bool success = await _tryOldLogin(baseUrl, username, password);
        return success ? 1 : 0;
      } else {
        return await _tryModernLogin(baseUrl, username, password);
      }
    }

    static Future<void> _persistElteSuccess(
      String baseUrl,
      String username,
      ElteAuthOutcome outcome,
    ) async {
      await storage.DataCache.setAccessToken(outcome.accessToken);
      await storage.DataCache.setIsModernApi(true);
      await storage.DataCache.setInstituteUrl(outcome.resolvedBaseUrl ?? baseUrl);
      if (outcome.outerLoginResponse != null) {
        await _APIRequest._extractAndSaveCookiesAndTokens(
          outcome.outerLoginResponse!,
          username,
        );
      }
      CalendarRequest.invalidateTrainingId();
      _pendingElteSession = null;
      unawaited(TrainingSwitcher.restorePreferredTrainingIfNeeded());
    }

    static Future<int> _tryElteLogin(
      String baseUrl,
      String username,
      String password,
    ) async {
      lastLoginMessage = null;
      lastLoginWasNetworkFailure = false;
      lastLoginDiagnostics = null;
      _pendingElteSession = null;

      final secret = await storage.DataCache.getTotpSecret();
      final outcome = await ElteOuterLogin.startLogin(
        baseUrl: baseUrl,
        username: username,
        password: password,
        totpSecret: secret,
      );
      lastLoginDiagnostics = outcome.diagnostics;

      switch (outcome.status) {
        case ElteAuthStatus.ok:
          await _persistElteSuccess(baseUrl, username, outcome);
          return 1;
        case ElteAuthStatus.twoFactorRequired:
          _pendingElteSession = outcome.pendingSession;
          await storage.DataCache.setInstituteUrl(baseUrl);
          return 2;
        case ElteAuthStatus.networkError:
          lastLoginWasNetworkFailure = true;
          return 0;
        case ElteAuthStatus.failed:
          lastLoginMessage = outcome.message;
          return 0;
      }
    }

    static Future<int> _tryModernLogin(String baseUrl, String username, String password) async {
      lastLoginMessage = null;
      lastLoginWasNetworkFailure = false;
      lastLoginDiagnostics = null;
      try {
        final modernApiUrl = Uri.parse("$baseUrl/api/Account/Authenticate");
        final body = conv.jsonEncode({
          "userName": username, "password": password,
          "captcha": "", "captchaIdentifier": "", "token": "", "LCID": 1038
        });

        // Load device cookie if exists
        final savedCookieVal = await storage.DataCache.getDeviceCookie(username);
        String? cookieHeader;
        if (savedCookieVal != null && savedCookieVal.isNotEmpty) {
          final b64 = conv.base64.encode(conv.utf8.encode(username.toUpperCase()));
          cookieHeader = 'devicecookie-$b64=$savedCookieVal';
        }

        final responseRaw = await _APIRequest.postRequestRaw(modernApiUrl, body, cookie: cookieHeader);
        final response = conv.jsonDecode(responseRaw.body);

        // Neptun explains itself in `notification`, which used to be dropped, so a
        // locked account and a mistyped password both surfaced as "wrong password".
        lastLoginMessage = serverMessageFrom(response);

        // Extract and save cookies/tokens
        await _APIRequest._extractAndSaveCookiesAndTokens(responseRaw, username);

        final is2fa = response["data"] != null && (response["data"]["isTwoFactorRequired"] == true || response["data"]["requiresTwoFactor"] == true);

        // A rejected request must never open the code prompt. Asking for codes against
        // credentials the server already refused is what burns login attempts, and
        // enough of those suspend the Neptun account.
        if (is2fa && responseRaw.statusCode < 400) {
          await storage.DataCache.setInstituteUrl(baseUrl);

          // With a stored secret the app can answer the challenge itself, so an expired
          // session does not force the user to retype a code.
          final secret = await storage.DataCache.getTotpSecret();
          if (secret != null && secret.isNotEmpty) {
            final code = Totp.generate(secret);
            if (code != null && await submitTwoFactorCode(username, password, code)) {
              return 1;
            }
          }

          // Deliberately leaves the stored token alone: twoFactorLoginToken does not exist on
          // this API, so writing it here wiped a session that was still usable.
          return 2; // 2FA KELL
        }

        if (response["data"] != null && response["data"]["accessToken"] != null) {
          await storage.DataCache.setAccessToken(response["data"]["accessToken"]);
          await storage.DataCache.setIsModernApi(true);
          await storage.DataCache.setInstituteUrl(baseUrl);
          CalendarRequest.invalidateTrainingId();
          unawaited(TrainingSwitcher.restorePreferredTrainingIfNeeded());
          return 1;
        }
      } catch (e) {
        // Never reached the server, or it answered with something unparseable. That is
        // not the same as the credentials being wrong and must not be shown as such.
        lastLoginWasNetworkFailure = true;
      }
      return 0; // HIBA
    }


    static Future<bool> submitTwoFactorCode(String username, String password, String code) async {
      try {
        String baseUrl = storage.DataCache.getInstituteUrl() ?? '';
        if (ElteOuterLogin.isElteUrl(baseUrl)) {
          return await _submitElteTwoFactorCode(baseUrl, username, password, code);
        }

        final url = Uri.parse("$baseUrl/api/Account/Authenticate");
        final body = conv.jsonEncode({
          "userName": username,
          "password": password,
          "captcha":"",
          "captchaIdentifier":"",
          "token": code,
          "LCID":1038
        });

        // Load device cookie if exists
        final savedCookieVal = await storage.DataCache.getDeviceCookie(username);
        String? cookieHeader;
        if (savedCookieVal != null && savedCookieVal.isNotEmpty) {
          final b64 = conv.base64.encode(conv.utf8.encode(username.toUpperCase()));
          cookieHeader = 'devicecookie-$b64=$savedCookieVal';
        }

        final responseRaw = await _APIRequest.postRequestRaw(url, body, cookie: cookieHeader);
        final response = conv.jsonDecode(responseRaw.body);

        // Extract and save cookies/tokens
        await _APIRequest._extractAndSaveCookiesAndTokens(responseRaw, username);

        if (response["data"] != null && response["data"]["accessToken"] != null) {
          await storage.DataCache.setAccessToken(response["data"]["accessToken"]);
          await storage.DataCache.setIsModernApi(true);
          CalendarRequest.invalidateTrainingId();
          unawaited(TrainingSwitcher.restorePreferredTrainingIfNeeded());
          return true;
        }
      } catch (e) { }
      return false;
    }

    static Future<bool> _submitElteTwoFactorCode(
      String baseUrl,
      String username,
      String password,
      String code,
    ) async {
      var pending = _pendingElteSession;
      if (pending == null) {
        final started = await ElteOuterLogin.startLogin(
          baseUrl: baseUrl,
          username: username,
          password: password,
        );
        if (started.status == ElteAuthStatus.ok) {
          await _persistElteSuccess(baseUrl, username, started);
          return true;
        }
        pending = started.pendingSession;
        if (pending == null) {
          lastLoginMessage = started.message;
          return false;
        }
      }

      final outcome = await ElteOuterLogin.completeTwoFactor(
        pending: pending,
        code: code,
      );
      if (outcome.status == ElteAuthStatus.ok) {
        await _persistElteSuccess(baseUrl, username, outcome);
        return true;
      }
      _pendingElteSession = outcome.pendingSession ?? _pendingElteSession;
      lastLoginMessage = outcome.message;
      lastLoginDiagnostics = outcome.diagnostics;
      return false;
    }

    static Future<bool> _tryOldLogin(String baseUrl, String username, String password) async {
      try {
        final oldApiUrl = Uri.parse("$baseUrl/MobileService.svc" + URLs.TRAININGS_URL);
        final request = await _APIRequest.postRequest(
            oldApiUrl,
            _APIRequest.getGenericPostData(username, password)
        );

        if (request.trim().startsWith('{')) {
          final decodedResponse = conv.json.decode(request);
          if (decodedResponse["ErrorMessage"] == null) {
            await storage.DataCache.setIsModernApi(false);
            await storage.DataCache.setInstituteUrl("$baseUrl/MobileService.svc");
            return true;
          }
        }
      } catch (e) { }
      return false;
    }

    static Future<int?> getFirstStudyweek() async{
      final periods = await PeriodsRequest.getPeriods();
      if(storage.DataCache.getIsDemoAccount()!){
        return DateTime(2024, 9, 2).millisecondsSinceEpoch; // a Monday
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      if(periods == null){
        return null;
      }
  
      // The study period ("Szorgalmi időszak") is Neptun's own statement of when
      // teaching starts; registration periods are only a fallback guess. Same rule as
      // the iOS app, in lib/study_week.dart.
      final first = StudyWeek.firstStudyMonday([
        for (final p in periods)
          StudyPeriod(
            p.name,
            DateTime.fromMillisecondsSinceEpoch(p.startEpoch),
            DateTime.fromMillisecondsSinceEpoch(p.endEpoch),
          ),
      ], DateTime.fromMillisecondsSinceEpoch(now));
      return first?.millisecondsSinceEpoch;
    }
  }

class CalendarRequest {
  static String? _cachedTrainingId;
  static int _sessionGeneration = 0;

  static int get sessionGeneration => _sessionGeneration;

  // Neptun regenerates studentTrainingId on every login, so any new session invalidates it.
  static void invalidateTrainingId() {
    _cachedTrainingId = null;
    _sessionGeneration++;
  }

  static void setActiveTrainingId(String? id) {
    _cachedTrainingId = id;
    _sessionGeneration++;
  }

  static void invalidateUpcomingCache() {
    _upcomingCache = null;
    _upcomingFetchedMs = 0;
  }

  static Future<String?> getStudentTrainingId({bool forceRefresh = false}) async {
    if (forceRefresh) {
      _cachedTrainingId = null;
    }
    if (_cachedTrainingId != null) return _cachedTrainingId;
    if (!(storage.DataCache.getIsModernApi())) return null;

    try {
      final token = await storage.DataCache.getAccessToken();
      String baseUrl = storage.DataCache.getInstituteUrl() ?? '';
      if (token == null || token.isEmpty || baseUrl.isEmpty) return null;
      final url = Uri.parse("$baseUrl/api/Calendar/GetStudentTrainings");

      final responseRaw = await _APIRequest.getRequest(url, bearerToken: token);
      final decoded = conv.json.decode(responseRaw);

      final parsed = StudentTraining.parseList(decoded);
      if (parsed.isNotEmpty) {
        final preferredKey = await TrainingSwitcher.getPreferredTrainingKey();
        final picked = TrainingSwitcher.resolveActive(
          parsed,
          preferredKey: preferredKey,
        );
        if (picked != null) {
          _cachedTrainingId = picked.id;
          return _cachedTrainingId;
        }
      }
    } catch (e) { }
    return null;
  }

  static List<CalendarEntry>? _icsFallbackCache;
  static int _icsFallbackFetchedMs = 0;

  static List<CalendarEntry>? _upcomingCache;
  static int _upcomingFetchedMs = 0;

  static const String _upcomingKey = 'UpcomingCacheEntries';
  static const String _upcomingTimeKey = 'UpcomingCacheTime';

  /// Restores the last Upcoming result if it is still inside [ttlMs].
  ///
  /// Reuses the newline format [CalendarEntry.toString] already writes for the
  /// weekly calendar cache rather than inventing a second one.
  static Future<List<CalendarEntry>?> _readPersistedUpcoming(int ttlMs) async{
    final stampedAt = await storage.getInt(_upcomingTimeKey);
    if(stampedAt == null) return null;
    if(DateTime.now().millisecondsSinceEpoch - stampedAt > ttlMs) return null;

    final raw = await storage.getStringList(_upcomingKey);
    if(raw == null) return null;

    final restored = <CalendarEntry>[];
    for(final line in raw){
      try{
        restored.add(CalendarEntry('0', '0', 'NULL', 'NULL', false).fillWithExisting(line));
      }
      catch(_){ }
    }
    if(restored.isEmpty) return null;
    _upcomingFetchedMs = stampedAt;
    return restored;
  }

  /// Cache-only view for the home-screen widget: ignores the TTL and the network,
  /// and adds whatever exams the saved timetable weeks already hold.
  static Future<List<CalendarEntry>> readCachedUpcoming() async{
    final now = DateTime.now().millisecondsSinceEpoch;
    final out = <CalendarEntry>[];
    final seen = <String>{};
    for(final key in [_upcomingKey, 'BackgroundCalendarEntries']){
      for(final line in await storage.getStringList(key) ?? const <String>[]){
        try{
          final e = CalendarEntry('0', '0', 'NULL', 'NULL', false).fillWithExisting(line);
          if((e.isExam || e.isTask) && e.startEpoch > now && seen.add('${e.startEpoch}|${e.title}')){
            out.add(e);
          }
        }
        catch(_){ }
      }
    }
    out.sort((a, b) => a.startEpoch.compareTo(b.startEpoch));
    return out;
  }

  static Future<void> _writePersistedUpcoming(List<CalendarEntry> entries) async{
    await storage.saveStringList(_upcomingKey, [for(final e in entries) e.toString()]);
    await storage.saveInt(_upcomingTimeKey, DateTime.now().millisecondsSinceEpoch);
  }

  /// Exams and task deadlines from the weeks ahead.
  ///
  /// The calendar view only ever holds one week, so anything further out is
  /// invisible unless the user happens to page to exactly the right week. This
  /// walks a few weeks forward and keeps only the dated things worth chasing.
  static Future<List<CalendarEntry>> fetchUpcoming({int weeks = 8, bool force = false}) async{
    const int cacheTtlMs = 3 * 60 * 60 * 1000;
    final int now = DateTime.now().millisecondsSinceEpoch;
    // Demo fixtures are generated in the current language, so caching them would
    // strand the list in whichever language it was first opened with.
    final bool isDemo = storage.DataCache.getIsDemoAccount() ?? false;
    if(!force && !isDemo && _upcomingCache != null && _upcomingCache!.isNotEmpty && now - _upcomingFetchedMs < cacheTtlMs){
      return _upcomingCache!;
    }

    // The in-memory cache dies with the process, so a cold start used to repeat all
    // eight week requests even when the answer was minutes old.
    if(!force && !isDemo){
      final persisted = await _readPersistedUpcoming(cacheTtlMs);
      if(persisted != null){
        _upcomingCache = persisted;
        NetTrace.reset('fetchUpcoming served from disk');
        return persisted;
      }
    }

    final out = <CalendarEntry>[];
    final seen = <String>{};
    NetTrace.reset('fetchUpcoming start');
    final swUpcoming = Stopwatch()..start();

    void take(Iterable<CalendarEntry> entries){
      for(final e in entries){
        if(!e.isExam && !e.isTask) continue;
        if(e.startEpoch < now) continue;
        if(!seen.add('${e.startEpoch}|${e.title}')) continue;
        out.add(e);
      }
    }

    if(storage.DataCache.getHasICSFile() ?? false){
      final end = DateTime.now().add(Duration(days: weeks * 7)).millisecondsSinceEpoch;
      take(ICSCalendar.getCalendarInterval(now, end));
    }
    else{
      final username = storage.DataCache.getUsername() ?? '';
      final password = await storage.DataCache.getPassword() ?? '';

      Future<List<CalendarEntry>> fetchWeek(int w) async {
        try{
          final raw = await makeCalendarRequest(getCalendarOneWeekJSON(username, password, w));
          return getCalendarEntriesFromJSON(raw);
        }
        catch(e){
          debug.log('Upcoming: a $w. hét lekérése nem sikerült: $e');
          return const <CalendarEntry>[];
        }
      }

      // weekOffset 1 is the current week. The weeks do not depend on each other, so
      // they go out in parallel batches. Sequentially one slow week stalled the whole
      // screen: a measured run spent 3.2 s of its 4.0 s waiting on a single request.
      const int batchSize = 4;
      for(int start = 1; start <= weeks; start += batchSize){
        final int end = start + batchSize - 1 > weeks ? weeks : start + batchSize - 1;
        final batch = await Future.wait([
          for(int w = start; w <= end; w++) fetchWeek(w),
        ]);
        for(final entries in batch){
          take(entries);
        }
      }

      if(out.isEmpty && (storage.DataCache.getHasCachedCalendar() ?? false)){
        final len = await storage.getInt('CachedCalendarLength') ?? 0;
        final cached = <CalendarEntry>[];
        for(int i = 0; i < len; i++){
          final line = await storage.getString('CachedCalendar_$i');
          if(line == null) continue;
          try{
            cached.add(CalendarEntry('0', '0', 'NULL', 'NULL', false).fillWithExisting(line));
          }
          catch(_){ }
        }
        take(cached);
      }
    }

    out.sort((a, b) => a.startEpoch.compareTo(b.startEpoch));
    if(out.isNotEmpty){
      _upcomingCache = out;
      _upcomingFetchedMs = now;
      if(!isDemo) await _writePersistedUpcoming(out);
    }
    NetTrace.reset('fetchUpcoming done in ${swUpcoming.elapsedMilliseconds} ms');
    return out;
  }

  /// Whole-semester timetable from the personal iCal export, rather than the one
  /// week the calendar view holds.
  static Future<List<CalendarEntry>?> fetchFullTimetable() => _fetchIcsFallback();

  /// Some institutions leave GetCalendarEvents empty even though the timetable exists;
  /// the personal iCal export is populated in that case, so it is used as a fallback.
  static Future<List<CalendarEntry>?> _fetchIcsFallback({int cacheTtlMs = 6 * 60 * 60 * 1000}) async {
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (_icsFallbackCache != null && now - _icsFallbackFetchedMs < cacheTtlMs) {
      return _icsFallbackCache;
    }

    try {
      // The export link carries its own token, so it keeps working with no session at all.
      String? icsUrl = await storage.DataCache.getIcsExportUrl();

      if (icsUrl == null || icsUrl.isEmpty) {
        final token = await storage.DataCache.getAccessToken();
        final String baseUrl = storage.DataCache.getInstituteUrl() ?? '';
        if (token == null || token.isEmpty || baseUrl.isEmpty) return null;

        final linkUrl = Uri.parse("$baseUrl/api/Calendar/GetLinksForCalendarExport");
        final decoded = conv.json.decode(await _APIRequest.getRequest(linkUrl, bearerToken: token));
        icsUrl = decoded['data']?['urlForWebCalendars'];
        if (icsUrl == null || icsUrl.isEmpty) return null;
        await storage.DataCache.setIcsExportUrl(icsUrl);
      }

      final icsSw = Stopwatch()..start();
      final resp = await http.get(Uri.parse(icsUrl));
      // This link authenticates on its own, so it is a credential in URL form and
      // never goes in the log, not even its host.
      NetTrace.record(Uri.parse(icsUrl), icsSw.elapsedMilliseconds,
          method: 'GET', status: resp.statusCode, bytes: resp.bodyBytes.length,
          redactUrl: true);
      if (resp.statusCode != 200) {
        // A regenerated link invalidates the old one; drop it so the next call re-fetches.
        await storage.DataCache.setIcsExportUrl(null);
        return null;
      }

      final text = conv.utf8.decode(resp.bodyBytes);
      if(!text.contains('BEGIN:VCALENDAR') || !text.contains('END:VCALENDAR')) return null;
      final entries = parseIcsEntries(text);
      _icsFallbackCache = entries;
      _icsFallbackFetchedMs = now;
      return entries;
    } catch (e) {
      debug.log("iCal tartal\u00e9k lek\u00e9r\u00e9s hiba: $e");
    }
    return null;
  }

  // "Programoz\u00e1s I. ( - HNV_01) - Heckl Istv\u00e1n - Tan\u00f3ra"
  static final RegExp _icsSummary = RegExp(r'^(.*?)\s*\(\s*([^()]*?)\s*\)(?:\s*-\s*([^-]*?))?(?:\s*-\s*([^-]*))?$');

  static List<CalendarEntry> parseIcsEntries(String ics) {
    final List<CalendarEntry> out = [];
    String? start, end, location, summary;

    for (var raw in ics.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line == 'BEGIN:VEVENT') {
        start = end = location = summary = null;
      } else if (line == 'END:VEVENT') {
        if (start == null || end == null) continue;
        final startDt = DateTime.tryParse(start);
        final endDt = DateTime.tryParse(end);
        if (startDt == null || endDt == null) continue;

        String title = summary ?? 'Ismeretlen';
        String teacher = 'Nincs megadva';
        String code = '-';
        int type = 0;

        final m = _icsSummary.firstMatch(title);
        if (m != null) {
          title = (m.group(1) ?? title).trim();
          teacher = (m.group(3) ?? 'Nincs megadva').trim();
          final kind = (m.group(4) ?? '').toLowerCase();
          if (kind.contains('vizsga')) type = 1;

          // The bracket holds "<subjectCode> - <courseCode>", either of which may be blank.
          final parts = (m.group(2) ?? '').split('-').map((p) => p.trim()).where((p) => p.isNotEmpty);
          code = parts.isEmpty ? '-' : parts.join(' - ');
        }

        out.add(CalendarEntry.fromModern(
          startEpoch: startDt.millisecondsSinceEpoch,
          endEpoch: endDt.millisecondsSinceEpoch,
          location: (location == null || location.isEmpty) ? 'Nincs megadva' : location,
          title: title.isEmpty ? 'Ismeretlen' : title,
          eventType: type,
          subjectCode: code.isEmpty ? '-' : code,
          teacher: teacher.isEmpty ? 'Nincs megadva' : teacher,
          classInstanceId: '',
          taskId: '',
        ));
      } else if (line.startsWith('DTSTART')) {
        start = line.substring(line.indexOf(':') + 1);
      } else if (line.startsWith('DTEND')) {
        end = line.substring(line.indexOf(':') + 1);
      } else if (line.startsWith('LOCATION:')) {
        location = line.substring(9).trim();
      } else if (line.startsWith('SUMMARY:')) {
        summary = line.substring(8).trim();
      }
    }
    return out;
  }

  static List<CalendarEntry> getCalendarEntriesFromJSON(String jsonString) {
    if (jsonString == '{}') return [];
    final decoded = conv.json.decode(jsonString);
    List<CalendarEntry> list = [];
    // The demo feed is emitted in the modern shape so it skips the legacy DST correction.
    if (storage.DataCache.getIsModernApi() || (storage.DataCache.getIsDemoAccount() ?? false)) {
      if (decoded['calendarData'] != null) {
        for (var item in decoded['calendarData']) {
          list.add(CalendarEntry.fromModern(
            startEpoch: item['start_ms'],
            endEpoch: item['end_ms'],
            location: item['location'] ?? "Nincs megadva",
            title: item['title'] ?? "Nincs cím",
            eventType: item['type'],
            subjectCode: item['subjectCode'],
            teacher: item['teacher'],
            classInstanceId: item['classInstanceId'],
            taskId: item['taskId'],
          ));
        }
      }
      return list;
    }

    if (decoded['calendarData'] != null) {
      for (var item in decoded['calendarData']) {
        String rawStart = item['start']?.toString().replaceAll(RegExp(r'[^0-9]'), '') ?? '';
        String rawEnd = item['end']?.toString().replaceAll(RegExp(r'[^0-9]'), '') ?? '';

        list.add(CalendarEntry(
          rawStart.isEmpty ? '0' : rawStart,
          rawEnd.isEmpty ? '0' : rawEnd,
          item['location'] ?? "Nincs megadva",
          item['title'] ?? "Nincs cím",
          item['type'] == 1,
        ));
      }
    }
    return list;
  }

  static Future<String> makeCalendarRequest(String calendarJson, {bool requireSuccess = false}) async {
    if (storage.DataCache.getIsDemoAccount()!) {
      final isSecond = await TrainingSwitcher.isDemoSecondTraining();
      return _demoCalendarJson(calendarJson, isSecondTraining: isSecond);
    }
    if (storage.DataCache.getHasICSFile()!) {
      return '{}';
    }

    if (storage.DataCache.getIsModernApi()) {
      final oldPayload = conv.json.decode(calendarJson);
      final startDateRaw = (oldPayload['startDate'] ?? oldPayload['StartDate']).toString();
      final endDateRaw = (oldPayload['endDate'] ?? oldPayload['EndDate']).toString();

      final numRegex = RegExp(r'\d+');
      final startEpoch = int.parse(numRegex.firstMatch(startDateRaw)!.group(0)!);
      final endEpoch = int.parse(numRegex.firstMatch(endDateRaw)!.group(0)!);

      // Used whenever the JSON endpoint yields nothing, including when the session is gone.
      Future<String> fromIcsOnly() async {
        final fallback = await _fetchIcsFallback(cacheTtlMs: requireSuccess ? 60000 : 6 * 60 * 60 * 1000);
        if(fallback == null && requireSuccess){
          throw StateError('Calendar refresh unavailable');
        }
        final List<Map<String, dynamic>> list = [];
        if (fallback != null) {
          for (var e in fallback) {
            if (e.startEpoch < startEpoch || e.startEpoch > endEpoch) continue;
            list.add({
              'start_ms': e.startEpoch,
              'end_ms': e.endEpoch,
              'location': e.location,
              'title': e.title,
              'type': e.eventType,
              'subjectCode': e.subjectCode,
              'teacher': e.teacher,
              'classInstanceId': '',
              'taskId': '',
            });
          }
          list.sort((a, b) => (a['start_ms'] as int).compareTo(b['start_ms'] as int));
        }
        return conv.jsonEncode({"calendarData": list});
      }

      try {
        final startIso = DateTime.fromMillisecondsSinceEpoch(startEpoch).toIso8601String();
        final endIso = DateTime.fromMillisecondsSinceEpoch(endEpoch).toIso8601String();

        String baseUrl = storage.DataCache.getInstituteUrl() ?? '';
        String responseRaw = "";
        bool needsReAuth = false;

        bool dispClasses = storage.DataCache.getDisplayClasses() ?? true;
        bool dispExams = storage.DataCache.getDisplayExams() ?? true;
        bool dispPeriods = storage.DataCache.getDisplayPeriods() ?? true;

        String buildEventsUrl(String trainingId) =>
            "$baseUrl/api/Calendar/GetCalendarEvents?startDate=$startIso&endDate=$endIso"
            "&studentTrainingIds[0]=$trainingId"
            "&displayClasses=$dispClasses&displayExams=$dispExams"
            "&displayOnlineMeetings=false&displayOtherEvents=true"
            "&displayPeriods=$dispPeriods&displayTasks=true";

        try {
          final generationBefore = sessionGeneration;
          final trainingId = await getStudentTrainingId(forceRefresh: false);
          if (trainingId != null) {
            var token = await storage.DataCache.getAccessToken();
            if (token == null || token.isEmpty) {
              await _APIRequest._renewSession();
              token = await storage.DataCache.getAccessToken();
            }
            if (token == null || token.isEmpty) {
              return await fromIcsOnly();
            }

            final url = Uri.parse(buildEventsUrl(trainingId));

            responseRaw = await _APIRequest.getRequest(url, bearerToken: token);

            if (InstitutesRequest.isTopLevelAuthFailure(200, responseRaw)) {
              needsReAuth = true;
            } else if (sessionGeneration != generationBefore) {
              // Session was already renewed by _APIRequest.getRequest; only the training ID needs refreshing.
              final freshTrainingId = await getStudentTrainingId(forceRefresh: true);
              final freshToken = await storage.DataCache.getAccessToken();
              if (freshTrainingId != null && freshToken != null && freshToken.isNotEmpty) {
                responseRaw = await _APIRequest.getRequest(
                  Uri.parse(buildEventsUrl(freshTrainingId)),
                  bearerToken: freshToken,
                  isRetry: true,
                );
              } else {
                needsReAuth = true;
              }
            }
          } else {
            needsReAuth = true;
          }
        } catch (e) {
          needsReAuth = true;
        }

        if (needsReAuth) {
          debug.log("Naptár: Lejárt token/ID érzékelve. Újra-azonosítás indul...");
          // Serialize renewal through _APIRequest._renewSession() so parallel
          // fetchUpcoming() calls never stampede Account/Authenticate.
          await _APIRequest._renewSession();

          final newTrainingId = await getStudentTrainingId(forceRefresh: true);
          final newToken = await storage.DataCache.getAccessToken();
          if (newTrainingId == null || newToken == null || newToken.isEmpty) {
            return await fromIcsOnly();
          }

          final retryUrl = Uri.parse(buildEventsUrl(newTrainingId));

          responseRaw = await _APIRequest.getRequest(retryUrl, bearerToken: newToken, isRetry: true);
        }

        final newApiData = conv.json.decode(responseRaw);
        List<Map<String, dynamic>> mappedList = [];

        if (newApiData['data'] != null) {
          var dataPart = newApiData['data'];
          Iterable items = dataPart is List ? dataPart : [dataPart];

          for (var event in items) {
            final eventStartEpoch = DateTime.parse(event['startDate']).millisecondsSinceEpoch;
            final eventEndEpoch = DateTime.parse(event['endDate']).millisecondsSinceEpoch;

            mappedList.add({
              'start_ms': eventStartEpoch,
              'end_ms': eventEndEpoch,
              'location': event['rooms'] ?? event['room'] ?? 'Nincs megadva',
              'title': event['name'] ?? event['subjectName'] ?? 'Ismeretlen',
              'type': event['eventTypeId'] ?? 0,
              'subjectCode': event['courseCode'] ?? '-',
              'teacher': event['courseTutor'] ?? 'Nincs megadva',
              'classInstanceId': event['classInstanceId'] ?? '',
              'taskId': event['id'] ?? event['taskId'] ?? event['midTermTaskId'] ?? '',
            });
          }
        }

        if (mappedList.isEmpty) {
          return await fromIcsOnly();
        }

        return conv.jsonEncode({"calendarData": mappedList});

      } catch (e) {
        debug.log("Naptár lekérési hiba: $e");
        try {
          return await fromIcsOnly();
        } catch (_) {
          if(requireSuccess) rethrow;
          return '{"calendarData": []}';
        }
      }
    } else {

      final url = Uri.parse(storage.DataCache.getInstituteUrl()! + URLs.CALENDAR_URL);
      final request = await _APIRequest.postRequest(url, calendarJson);
      if(requireSuccess){
        final decoded = conv.jsonDecode(request);
        if(decoded is! Map || decoded['calendarData'] is! List || decoded['ErrorMessage'] != null){
          throw StateError('Calendar refresh unavailable');
        }
      }
      return request;
    }
  }


  static Future<Map<String, String>> getCourseDetails(String classInstanceId) async {
    if (storage.DataCache.getIsModernApi() != true) {
      return {"room": "Nem támogatott (Régi API)", "teacher": "Nem támogatott"};
    }

    final cachedRoom = await storage.getString('room_$classInstanceId');
    final cachedTeacher = await storage.getString('teacher_$classInstanceId');

    if (!(storage.DataCache.getHasNetwork())) {
      if (cachedRoom != null) {
        return {"room": cachedRoom, "teacher": cachedTeacher ?? "Nincs tanár"};
      }
      return {"room": "Nincs internet", "teacher": "Offline mód"};
    }

    try {
      final token = await storage.DataCache.getAccessToken();
      String baseUrl = storage.DataCache.getInstituteUrl() ?? '';
      if (token == null || token.isEmpty || baseUrl.isEmpty) {
        return {"room": "Hiba a betöltésnél", "teacher": "Hiba a betöltésnél"};
      }

      final url = Uri.parse("$baseUrl/api/Calendar/GetCourseDetails?classInstanceId=$classInstanceId&webexMeetingId=null");
      final responseRaw = await _APIRequest.getRequest(url, bearerToken: token);
      final decoded = conv.json.decode(responseRaw);

      if (decoded['data'] != null) {
        final r = decoded['data']['room'] ?? "Nincs terem";
        final t = decoded['data']['courseTutor'] ?? "Nincs tanár";


        await storage.saveString('room_$classInstanceId', r);
        await storage.saveString('teacher_$classInstanceId', t);

        return {"room": r, "teacher": t};
      }
    } catch (e) {
      debug.log("Hiba az óra részleteinek lekérésekor: $e");
    }


    if (cachedRoom != null) {
      return {"room": cachedRoom, "teacher": cachedTeacher ?? "Nincs tanár"};
    }

    return {"room": "Hiba a betöltésnél", "teacher": "Hiba a betöltésnél"};
  }


  //missing details definition. pulls class location and uh... idk just fills the class
  static Future<void> fillMissingDetails(List<CalendarEntry> entries, Function onUpdate) async {
    bool hasNetwork = storage.DataCache.getHasNetwork();
    String? token;
    String baseUrl = '';

    if (hasNetwork) {
      token = await storage.DataCache.getAccessToken();
      baseUrl = storage.DataCache.getInstituteUrl() ?? '';
    }

    bool didUpdateUI = false;
    // Régi: for (var entry in entries) {
    for (var entry in entries.toList()) {
      if (entry.isTask && entry.taskId != null && entry.taskId!.isNotEmpty) {
        final cachedSubject = await storage.getString('task_sub_${entry.taskId}');


        if (cachedSubject != null && cachedSubject.isNotEmpty) {
          if (entry.location != cachedSubject) {
            entry.location = cachedSubject;
            didUpdateUI = true;
          }
          continue;
        }

        if (hasNetwork && token != null) {
          try {
            final url = Uri.parse("$baseUrl/api/Tasks/GetTaskDetail?midtermTaskId=${entry.taskId}");
            final responseRaw = await _APIRequest.getRequest(url, bearerToken: token);
            final decoded = conv.json.decode(responseRaw);

            if (decoded['data'] != null) {
              final subject = decoded['data']['subjectName'] ?? "Ismeretlen tárgy";
              final type = decoded['data']['midtermTaskType'] ?? "Feladat";
              final result = decoded['data']['midtermResult'] ?? "Nincs eredmény";

              entry.location = subject;
              didUpdateUI = true;


              await storage.saveString('task_sub_${entry.taskId}', subject);
              await storage.saveString('task_type_${entry.taskId}', type);
              await storage.saveString('task_res_${entry.taskId}', result);

              onUpdate();
            }
          } catch(e) {}
          await Future.delayed(const Duration(milliseconds: 75));
        }
        continue;
      }
      if (entry.classInstanceId == null || entry.classInstanceId!.isEmpty) continue;

      final cachedRoom = await storage.getString('room_${entry.classInstanceId}');
      final cachedTeacher = await storage.getString('teacher_${entry.classInstanceId}');

      if (cachedRoom != null && cachedRoom.isNotEmpty && cachedRoom != "Nincs terem") {
        if (entry.location != cachedRoom || entry.teacher != cachedTeacher) {
          entry.location = cachedRoom;
          entry.teacher = cachedTeacher ?? "Nincs tanár";
          didUpdateUI = true;
        }
        continue;
      }

      if (hasNetwork && token != null) {
        try {
          final url = Uri.parse("$baseUrl/api/Calendar/GetCourseDetails?classInstanceId=${entry.classInstanceId}&webexMeetingId=null");
          final responseRaw = await _APIRequest.getRequest(url, bearerToken: token);
          final decoded = conv.json.decode(responseRaw);

          if (decoded['data'] != null) {
            final r = decoded['data']['room'];
            final finalRoom = (r == null || r.toString().trim().isEmpty) ? "Nincs terem" : r.toString();
            final t = decoded['data']['courseTutor'] ?? "Nincs tanár";

            entry.location = finalRoom;
            entry.teacher = t;
            didUpdateUI = true;

            await storage.saveString('room_${entry.classInstanceId}', finalRoom);
            await storage.saveString('teacher_${entry.classInstanceId}', t);

            onUpdate();
          }
        } catch(e) {}

        await Future.delayed(const Duration(milliseconds: 300));
      }
    }

    if (didUpdateUI) {
      onUpdate();
    }
  }

    // weekOffset 1 means the current week, matching HomePageState.currentWeekOffset.
    // Pure calendar arithmetic: Duration-based day maths drifts across DST boundaries.
    static DateTime weekStartFor(int weekOffset){
      final DateTime now = DateTime.now();
      final DateTime thisMonday = DateTime(now.year, now.month, now.day - (now.weekday - DateTime.monday));
      return DateTime(thisMonday.year, thisMonday.month, thisMonday.day + ((weekOffset - 1) * 7));
    }

    static DateTime weekEndFor(int weekOffset){
      final DateTime start = weekStartFor(weekOffset);
      return DateTime(start.year, start.month, start.day + 6, 23, 59, 59);
    }

    // Sandboxed demo timetable. Repeats the same teaching week around whichever week the
    // user paged to, so the calendar stays populated without touching the network.
    static String _demoCalendarJson(String requestJson, {bool isSecondTraining = false}){
      DateTime monday;
      try{
        final decoded = conv.json.decode(requestJson);
        monday = DateTime.fromMillisecondsSinceEpoch(decoded['demoWeekStart']);
      }
      catch(_){
        monday = weekStartFor(1);
      }

      final thisMonday = weekStartFor(1);
      final weekIndex = DateTime(monday.year, monday.month, monday.day)
          .difference(DateTime(thisMonday.year, thisMonday.month, thisMonday.day))
          .inDays ~/ 7;

      Map<String, dynamic> entry(int day, int fromHour, int fromMin, int toHour, int toMin,
          String title, String location, String teacher, String code, int type){
        return {
          'start_ms': DateTime(monday.year, monday.month, monday.day + day, fromHour, fromMin).millisecondsSinceEpoch,
          'end_ms': DateTime(monday.year, monday.month, monday.day + day, toHour, toMin).millisecondsSinceEpoch,
          'location': location,
          'title': title,
          'type': type,
          'subjectCode': code,
          'teacher': teacher,
          'classInstanceId': null,
          'taskId': null,
        };
      }

      if (isSecondTraining) {
        return conv.json.encode({'calendarData': [
          // Friday evening
          entry(4, 16, 0, 17, 30, _demoText('Elosztott rendszerek (előadás)', 'Distributed Systems (lecture)'), 'Q-BF09', 'Prof. Dr. Balogh István', 'DEMO-MSC301', 0),
          entry(4, 18, 0, 19, 30, _demoText('Felhő-architektúrák (labor)', 'Cloud Architectures (lab)'), 'IB-134', 'Dr. Németh Kristóf', 'DEMO-MSC304', 0),
          // Saturday
          entry(5, 8, 30, 10, 0, _demoText('Gépi tanulás és mélyhálók (előadás)', 'Machine Learning & Deep Nets (lecture)'), 'Q-A403', 'Dr. Takács Eszter', 'DEMO-MSC310', 0),
          entry(5, 10, 30, 12, 0, _demoText('Gépi tanulás (labor)', 'Machine Learning (lab)'), 'IB-210', 'Takács Gergő', 'DEMO-MSC310', 0),
          entry(5, 13, 30, 15, 0, _demoText('Kiberbiztonsági architektúrák', 'Cybersecurity Architectures'), 'Q-B204', 'Dr. Fekete Márton', 'DEMO-MSC318', 0),
          // Sunday
          entry(6, 9, 0, 10, 30, _demoText('Kutatásmódszertan (szeminárium)', 'Research Methodology (seminar)'), 'IE-312', 'Dr. Papp Zsófia', 'DEMO-MSC325', 0),
          entry(6, 11, 0, 12, 30, _demoText('Elosztott rendszerek (konzultáció)', 'Distributed Systems (consultation)'), 'IE-312', 'Prof. Dr. Balogh István', 'DEMO-MSC301', 0),
          if (weekIndex == 0)
            entry(6, 23, 59, 23, 59, _demoText('Beadandó: Elosztott konszenzus szimulátor', 'Assignment: Distributed consensus simulator'), '-', 'Prof. Dr. Balogh István', 'DEMO-MSC301', 2),
          if (weekIndex == 1)
            entry(5, 15, 30, 17, 30, _demoText('Gépi tanulás zárthelyi vizsga', 'Machine Learning exam'), 'Q-A403', 'Dr. Takács Eszter', 'DEMO-MSC310', 1),
          if (weekIndex == 1)
            entry(6, 23, 59, 23, 59, _demoText('Kiberbiztonsági audit beszámoló', 'Cybersecurity audit report'), '-', 'Dr. Fekete Márton', 'DEMO-MSC318', 2),
          if (weekIndex == 2)
            entry(4, 17, 45, 19, 45, _demoText('Felhő-architektúrák gyakorlati vizsga', 'Cloud Architectures practical exam'), 'IB-134', 'Dr. Németh Kristóf', 'DEMO-MSC304', 1),
          if (weekIndex == 3)
            entry(5, 23, 59, 23, 59, _demoText('Kutatási tervezet feltöltése', 'Research proposal submission'), '-', 'Dr. Papp Zsófia', 'DEMO-MSC325', 2),
        ]});
      }

      return conv.json.encode({'calendarData': [
        entry(0, 8, 0, 9, 30, _demoText('Analízis I. (előadás)', 'Calculus I (lecture)'), 'E-101', 'Dr. Kovács Anna', 'DEMO-MAT101', 0),
        entry(0, 10, 0, 11, 30, _demoText('Programozás alapjai (gyakorlat)', 'Intro to Programming (lab)'), 'L-204', 'Nagy Péter', 'DEMO-INF102', 0),
        entry(0, 14, 0, 15, 30, _demoText('Adatbázisok (labor)', 'Databases (lab)'), 'L-112', 'Dr. Molnár Éva', 'DEMO-INF115', 0),
        entry(1, 10, 0, 11, 30, _demoText('Diszkrét matematika (előadás)', 'Discrete Mathematics (lecture)'), 'E-102', 'Dr. Szabó Béla', 'DEMO-MAT110', 0),
        entry(1, 12, 15, 13, 45, _demoText('Számítógép-architektúrák (előadás)', 'Computer Architecture (lecture)'), 'E-103', 'Dr. Varga Zsolt', 'DEMO-INF120', 0),
        entry(2, 8, 0, 9, 30, _demoText('Programozás alapjai (előadás)', 'Intro to Programming (lecture)'), 'E-101', 'Dr. Tóth Gábor', 'DEMO-INF102', 0),
        entry(2, 12, 0, 13, 30, _demoText('Szaknyelvi kommunikáció', 'Technical English'), 'N-12', 'Kiss Judit', 'DEMO-ANG201', 0),
        entry(2, 15, 0, 16, 30, _demoText('Analízis I. (gyakorlat)', 'Calculus I (practice)'), 'F-205', 'Farkas Dóra', 'DEMO-MAT101', 0),
        entry(3, 10, 0, 11, 30, _demoText('Számítógép-architektúrák (labor)', 'Computer Architecture (lab)'), 'L-301', 'Dr. Varga Zsolt', 'DEMO-INF120', 0),
        entry(3, 13, 0, 14, 30, _demoText('Diszkrét matematika (gyakorlat)', 'Discrete Mathematics (practice)'), 'F-104', 'Dr. Szabó Béla', 'DEMO-MAT110', 0),
        entry(4, 9, 0, 10, 30, _demoText('Szoftvertechnológia (szeminárium)', 'Software Engineering (seminar)'), 'I-210', 'Horváth Ádám', 'DEMO-INF204', 0),
        // Dated items are spread across the weeks so the upcoming list has something
        // to show rather than the same exam repeating every week.
        if(weekIndex == 0)
          entry(4, 9, 0, 11, 0, _demoText('Analízis I. vizsga', 'Calculus I exam'), 'A-201', 'Dr. Kovács Anna', 'DEMO-MAT101', 1),
        if(weekIndex == 0)
          entry(2, 23, 59, 23, 59, _demoText('Beadandó: Programozás alapjai', 'Assignment: Intro to Programming'), '-', 'Nagy Péter', 'DEMO-INF102', 2),
        if(weekIndex == 1)
          entry(1, 23, 59, 23, 59, _demoText('Zárthelyi dolgozat beadás', 'Midterm paper submission'), '-', 'Dr. Szabó Béla', 'DEMO-MAT110', 2),
        if(weekIndex == 2)
          entry(2, 10, 0, 12, 0, _demoText('Diszkrét matematika vizsga', 'Discrete Mathematics exam'), 'A-105', 'Dr. Szabó Béla', 'DEMO-MAT110', 1),
        if(weekIndex == 4)
          entry(3, 14, 0, 16, 0, _demoText('Számítógép-architektúrák vizsga', 'Computer Architecture exam'), 'A-201', 'Dr. Varga Zsolt', 'DEMO-INF120', 1),
      ]});
    }

    static String getCalendarOneWeekJSON(String username, String password, int weekOffset){
      if(storage.DataCache.getIsDemoAccount()!){
        // Only the week bounds matter offline; _demoCalendarJson builds the entries from them.
        return '{"demoWeekStart":${weekStartFor(weekOffset).millisecondsSinceEpoch}}';
      }

      final epochStart = weekStartFor(weekOffset).millisecondsSinceEpoch;
      final epochEnd = weekEndFor(weekOffset).millisecondsSinceEpoch;

      return conv.json.encode({
        'UserLogin': username,
        'Password': password,
        'Time': true,
        'Exam': true,
        'startDate': '/Date($epochStart)/',
        'endDate': '/Date($epochEnd)/',
        'TotalRowCount': -1,
      });
    }
  }

class MarkbookRequest{
  /// Every term the student has ever taken, newest last.
  ///
  /// The grade endpoint is one request per subject, so a six semester history is
  /// dozens of calls. Past terms cannot change once they are closed, which is why
  /// [getSemesterHistory] caches them individually and only refetches the newest.
  static Future<List<SemesterResult>> getSemesterHistory({bool force = false}) async{
    if(storage.DataCache.getIsDemoAccount()!){
      final isSecond = await TrainingSwitcher.isDemoSecondTraining();
      return _demoHistory(isSecondTraining: isSecond);
    }
    if(storage.DataCache.getHasICSFile() ?? false){ return []; }

    if(!storage.DataCache.getIsModernApi()){
      // The legacy markbook endpoint returns everything at once with no term on it,
      // so the best that can be offered is a single combined bucket.
      var all = await getMarkbookSubjects();
      if(all == null || all.isEmpty){
        all = await _readCachedMarkbookSubjects();
      }
      if(all.isEmpty) return [];
      final label = AppStrings.getCurrentLangCode() == 'hu' ? 'Összes tárgy' : 'All subjects';
      return [SemesterResult('legacy', label, all)];
    }

    try{
      final token = await storage.DataCache.getAccessToken() ?? '';
      final baseUrl = storage.DataCache.getInstituteUrl() ?? '';
      if(baseUrl.isEmpty) return await _fallbackSemesterHistory();

      final termsUrl = Uri.parse("$baseUrl/api/TakenSubjects/Terms");
      final termsResponse = await _APIRequest.getRequest(termsUrl, bearerToken: token);
      final termsDecoded = conv.json.decode(termsResponse);
      if(termsDecoded['data'] == null || termsDecoded['data'].isEmpty){
        return await _fallbackSemesterHistory();
      }

      final terms = NeptunTermOrder.sortOldestFirst(termsDecoded['data'] as List<dynamic>);
      final lastIndex = terms.length - 1;
      String termIdAt(int i) => terms[i]['value'].toString();
      String termNameAt(int i) => (terms[i]['text'] ?? termIdAt(i)).toString();

      await storage.saveStringList('TermHistoryIds', [for(int i = 0; i < terms.length; i++) termIdAt(i)]);
      await storage.saveStringList('TermHistoryNames', [for(int i = 0; i < terms.length; i++) termNameAt(i)]);

      // Terms do not depend on each other. The cached ones are read together, then
      // whatever is missing is fetched in small parallel batches instead of walking
      // the whole history one request chain at a time.
      final cached = await Future.wait([
        for(int t = 0; t < terms.length; t++)
          (!force && t != lastIndex)
              ? _readCachedTerm(termIdAt(t))
              : Future<SemesterResult?>.value(null),
      ]);

      final results = List<SemesterResult?>.filled(terms.length, null);
      final missing = <int>[];
      for(int t = 0; t < terms.length; t++){
        if(cached[t] != null && cached[t]!.subjects.isNotEmpty){
          results[t] = cached[t];
          continue;
        }
        missing.add(t);
      }

      // Each term already fans out to six subject requests internally, so this stays
      // deliberately small: two terms at a time is twelve in flight at the peak.
      const int termBatchSize = 2;
      for(int start = 0; start < missing.length; start += termBatchSize){
        final end = start + termBatchSize > missing.length ? missing.length : start + termBatchSize;
        final slice = missing.sublist(start, end);
        final fetched = await Future.wait([
          for(final t in slice) _fetchTermSubjects(baseUrl, termIdAt(t)),
        ]);
        for(int i = 0; i < slice.length; i++){
          final t = slice[i];
          final termId = termIdAt(t);
          final termName = termNameAt(t);
          var subjects = fetched[i];
          if(subjects.isEmpty){
            final fallbackTerm = await _readCachedTerm(termId);
            if(fallbackTerm != null && fallbackTerm.subjects.isNotEmpty){
              subjects = fallbackTerm.subjects;
            }
            else if(t == lastIndex){
              subjects = await _readCachedMarkbookSubjects();
            }
          }
          final result = SemesterResult(termId, termName, subjects);
          results[t] = result;
          if(subjects.isNotEmpty) await _writeCachedTerm(result);
        }
      }

      final nonNull = results.whereType<SemesterResult>().toList();
      if(nonNull.isEmpty || nonNull.every((s) => s.subjects.isEmpty)){
        final fallback = await _fallbackSemesterHistory();
        if(fallback.isNotEmpty) return fallback;
      }
      return nonNull;
    }
    catch(e){
      debug.log("Hiba a félévek lekérésekor: $e");
      return await _fallbackSemesterHistory();
    }
  }

  static Future<List<Subject>> _readCachedMarkbookSubjects() async{
    final len = await storage.getInt('CachedMarkbookLength') ?? 0;
    final out = <Subject>[];
    for(int i = 0; i < len; i++){
      final raw = await storage.getString('CachedMarkbook_$i');
      if(raw == null) continue;
      try{
        out.add(Subject(false, 0, 'NULL', 0, 0, 0).fillWithExisting(raw));
      }
      catch(_){ }
    }
    return out;
  }

  static Future<List<SemesterResult>> _fallbackSemesterHistory() async{
    final ids = await storage.getStringList('TermHistoryIds') ?? const <String>[];
    final names = await storage.getStringList('TermHistoryNames') ?? const <String>[];
    final out = <SemesterResult>[];
    for(int i = 0; i < ids.length; i++){
      final cached = await _readCachedTerm(ids[i]);
      if(cached != null && cached.subjects.isNotEmpty){
        out.add(cached);
      }
      else if(i == ids.length - 1){
        final markbook = await _readCachedMarkbookSubjects();
        if(markbook.isNotEmpty){
          final name = i < names.length ? names[i] : ids[i];
          out.add(SemesterResult(ids[i], name, markbook));
        }
      }
    }
    if(out.isNotEmpty) return out;

    final markbook = await _readCachedMarkbookSubjects();
    if(markbook.isNotEmpty){
      final rawTermId = markbook.first.termId ?? '';
      final termId = rawTermId.isNotEmpty ? rawTermId : 'current';
      final label = rawTermId.isNotEmpty
          ? rawTermId
          : (AppStrings.getCurrentLangCode() == 'hu' ? 'Aktuális félév' : 'Current semester');
      return [SemesterResult(termId, label, markbook)];
    }
    return [];
  }

  static Future<List<Subject>> _fetchTermSubjects(String baseUrl, String termId) async{
    final token = await storage.DataCache.getAccessToken() ?? '';
    final subjectsUrl = Uri.parse("$baseUrl/api/TakenSubjects?request.termId=$termId&sortAndPage.firstRow=0&sortAndPage.lastRow=50");
    final subjectsResponse = await _APIRequest.getRequest(subjectsUrl, bearerToken: token);
    final subjectsDecoded = conv.json.decode(subjectsResponse);
    if(subjectsDecoded['data'] == null) return [];

    final entries = (subjectsDecoded['data'] as List<dynamic>);
    final out = <Subject>[];

    const int batchSize = 6;
    for(int i = 0; i < entries.length; i += batchSize){
      final activeToken = await storage.DataCache.getAccessToken() ?? token;
      final batch = entries.skip(i).take(batchSize).map((item){
        return _fetchSubjectGrade(
          baseUrl, activeToken, item['subjectId'], termId,
          item['subjectName'] ?? 'Ismeretlen', item['subjectCredit'] ?? 0,
          requirementType: (item['requirementType'] ?? '').toString(),
          code: (item['subjectCode'] ?? '').toString(),
        );
      }).toList();
      for(var res in await Future.wait(batch)){
        if(res != null) out.add(res);
      }
    }
    return out;
  }

  // Closed terms rarely change, but grades do get amended after the fact, so the
  // cache expires instead of living forever with no way to correct itself.
  static const int _termCacheTtlMs = 30 * 24 * 60 * 60 * 1000;

  static Future<SemesterResult?> _readCachedTerm(String termId) async{
    final raw = await storage.getString('TermCache_$termId');
    if(raw == null) return null;

    final stampedAt = await storage.getInt('TermCacheTime_$termId');
    final now = DateTime.now().millisecondsSinceEpoch;
    if(stampedAt == null){
      // Written before this cache had a TTL. Start its clock now rather than making
      // every existing user refetch their whole history on upgrade.
      await storage.saveInt('TermCacheTime_$termId', now);
    }
    else if(now - stampedAt > _termCacheTtlMs){
      return null;
    }

    try{ return SemesterResult.fromJson(conv.json.decode(raw)); }
    catch(_){ return null; }
  }

  static Future<void> _writeCachedTerm(SemesterResult result) async{
    await storage.saveString('TermCache_${result.termId}', conv.json.encode(result.toJson()));
    await storage.saveInt('TermCacheTime_${result.termId}', DateTime.now().millisecondsSinceEpoch);
  }

  static List<SemesterResult> _demoHistory({bool isSecondTraining = false}){
    if (isSecondTraining) {
      return <SemesterResult>[
        SemesterResult('dm1', '2025/26/2', [
          Subject(true, 5, _demoText('Párhuzamos algoritmusok', 'Parallel Algorithms'), 101, 5, 0,
              code: 'DEMO-MSC201', requirementType: _demoText('Vizsga', 'Exam')),
          Subject(true, 4, _demoText('Adatintenzív rendszerek', 'Data-Intensive Systems'), 102, 4, 0,
              code: 'DEMO-MSC204', requirementType: _demoText('Évközi jegy', 'Course grade')),
          Subject(true, 5, _demoText('Hálózatbiztonság', 'Network Security'), 103, 5, 0,
              code: 'DEMO-MSC210', requirementType: _demoText('Vizsga', 'Exam')),
          Subject(true, 3, _demoText('Technológiamenedzsment', 'Technology Management'), 104, 3, 0,
              code: 'DEMO-MSC215', requirementType: _demoText('Évközi jegy', 'Course grade')),
        ]),
        SemesterResult('dm2', '2026/27/1', _demoCurrentSubjects(isSecondTraining: true)),
      ];
    }
    return <SemesterResult>[
      SemesterResult('d1', '2024/25/1', [
        Subject(true, 4, _demoText('Lineáris algebra', 'Linear Algebra'), 11, 4, 0,
            code: 'DEMO-MAT090', requirementType: _demoText('Vizsga', 'Exam')),
        Subject(true, 5, _demoText('Programozási alapismeretek', 'Programming Fundamentals'), 12, 5, 0,
            code: 'DEMO-INF095', requirementType: _demoText('Gyakorlati jegy', 'Course grade')),
        Subject(true, 3, _demoText('Digitális technika', 'Digital Logic'), 13, 3, 0,
            code: 'DEMO-INF098', requirementType: _demoText('Vizsga', 'Exam')),
        Subject(true, 2, _demoText('Tanulásmódszertan', 'Study Skills'), 14, 5, 0,
            code: 'DEMO-GEN010', requirementType: _demoText('Évközi jegy', 'Course grade')),
      ]),
      SemesterResult('d2', '2024/25/2', [
        Subject(true, 5, _demoText('Analízis II.', 'Calculus II'), 21, 4, 0,
            code: 'DEMO-MAT102', requirementType: _demoText('Vizsga', 'Exam')),
        Subject(true, 5, _demoText('Objektumorientált programozás', 'Object-Oriented Programming'), 22, 5, 0,
            code: 'DEMO-INF105', requirementType: _demoText('Gyakorlati jegy', 'Course grade')),
        Subject(true, 4, _demoText('Webfejlesztés', 'Web Development'), 23, 4, 0,
            code: 'DEMO-INF108', requirementType: _demoText('Gyakorlati jegy', 'Course grade')),
        Subject(true, 3, _demoText('Valószínűségszámítás', 'Probability Theory'), 24, 2, 0,
            code: 'DEMO-MAT120', requirementType: _demoText('Vizsga', 'Exam')),
      ]),
      SemesterResult('d3', '2025/26/1', [
        Subject(true, 5, _demoText('Algoritmusok és adatszerkezetek', 'Algorithms & Data Structures'), 31, 5, 0,
            code: 'DEMO-INF150', requirementType: _demoText('Vizsga', 'Exam')),
        Subject(true, 4, _demoText('Számítógépes hálózatok', 'Computer Networks'), 32, 5, 0,
            code: 'DEMO-INF160', requirementType: _demoText('Vizsga', 'Exam')),
        Subject(true, 5, _demoText('Operációs rendszerek', 'Operating Systems'), 33, 4, 0,
            code: 'DEMO-INF170', requirementType: _demoText('Évközi jegy', 'Course grade')),
        Subject(true, 4, _demoText('Szoftvertechnológia', 'Software Engineering'), 34, 4, 0,
            code: 'DEMO-INF204', requirementType: _demoText('Gyakorlati jegy', 'Course grade')),
      ]),
      SemesterResult('d4', '2025/26/2', _demoCurrentSubjects(isSecondTraining: false)),
    ];
  }

  /// Shared by the markbook and the newest semester so a subject opened from either
  /// place lines up with the timetable.
  static List<Subject> _demoCurrentSubjects({bool isSecondTraining = false}) {
    if (isSecondTraining) {
      return <Subject>[
        Subject(false, 5, _demoText('Elosztott rendszerek', 'Distributed Systems'), 200, 0, 0,
            code: 'DEMO-MSC301', requirementType: _demoText('Vizsga', 'Exam')),
        Subject(false, 6, _demoText('Gépi tanulás és mélyhálók', 'Machine Learning & Deep Nets'), 201, 0, 0,
            code: 'DEMO-MSC310', requirementType: _demoText('Vizsga', 'Exam')),
        Subject(true, 4, _demoText('Felhő-architektúrák', 'Cloud Architectures'), 202, 5, 0,
            code: 'DEMO-MSC304', requirementType: _demoText('Gyakorlati jegy', 'Course grade')),
        Subject(true, 4, _demoText('Kiberbiztonsági architektúrák', 'Cybersecurity Architectures'), 203, 4, 0,
            code: 'DEMO-MSC318', requirementType: _demoText('Vizsga', 'Exam')),
        Subject(true, 3, _demoText('Kutatásmódszertan', 'Research Methodology'), 204, 5, 0,
            code: 'DEMO-MSC325', requirementType: _demoText('Évközi jegy', 'Course grade')),
      ];
    }
    return <Subject>[
      Subject(false, 5, _demoText('Analízis I.', 'Calculus I'), 0, 0, 0,
          code: 'DEMO-MAT101', requirementType: _demoText('Vizsga', 'Exam')),
      Subject(false, 5, _demoText('Programozás alapjai', 'Intro to Programming'), 1, 0, 0,
          code: 'DEMO-INF102', requirementType: _demoText('Gyakorlati jegy', 'Course grade')),
      Subject(true, 4, _demoText('Diszkrét matematika', 'Discrete Mathematics'), 2, 4, 0,
          code: 'DEMO-MAT110', requirementType: _demoText('Vizsga', 'Exam')),
      Subject(true, 3, _demoText('Számítógép-architektúrák', 'Computer Architecture'), 3, 5, 0,
          code: 'DEMO-INF120', requirementType: _demoText('Vizsga', 'Exam')),
      Subject(true, 4, _demoText('Adatbázisok', 'Databases'), 4, 5, 0,
          code: 'DEMO-INF115', requirementType: _demoText('Évközi jegy', 'Course grade')),
      Subject(true, 2, _demoText('Szaknyelvi kommunikáció', 'Technical English'), 5, 0, 0,
          code: 'DEMO-ANG201', requirementType: _demoText('Aláírás', 'Signature')),
    ];
  }

  static Future<List<Subject>?> getMarkbookSubjects() async{
    if(storage.DataCache.getIsDemoAccount()!){
      final isSecond = await TrainingSwitcher.isDemoSecondTraining();
      return _demoCurrentSubjects(isSecondTraining: isSecond);
    }
    else if(storage.DataCache.getHasICSFile() ?? false){ return []; }

    // --- MODERN API ÁG (Párhuzamos lekéréssel!) ---
    if (storage.DataCache.getIsModernApi() /*?? false*/) {
      try {
        final token = await storage.DataCache.getAccessToken() ?? '';
        String baseUrl = storage.DataCache.getInstituteUrl() ?? '';

        // 1. Félévek lekérése
        final termsUrl = Uri.parse("$baseUrl/api/TakenSubjects/Terms");
        final termsResponse = await _APIRequest.getRequest(termsUrl, bearerToken: token);
        final termsDecoded = conv.json.decode(termsResponse);
        if (termsDecoded['data'] == null || termsDecoded['data'].isEmpty) return [];

        // Legutolsó félév kiválasztása (kronologikusan rendezve, mert egyes egyetemek fordítva küldik)
        final terms = NeptunTermOrder.sortOldestFirst(termsDecoded['data'] as List<dynamic>);
        String activeTermId = terms.last['value'].toString();

        // 2. Felvett tárgyak listájának lekérése
        final subjectsToken = await storage.DataCache.getAccessToken() ?? token;
        final subjectsUrl = Uri.parse("$baseUrl/api/TakenSubjects?request.termId=$activeTermId&sortAndPage.firstRow=0&sortAndPage.lastRow=50");
        final subjectsResponse = await _APIRequest.getRequest(subjectsUrl, bearerToken: subjectsToken);
        final subjectsDecoded = conv.json.decode(subjectsResponse);

        List<Subject> modernSubjects = [];

        if (subjectsDecoded['data'] != null) {
          final entries = (subjectsDecoded['data'] as List<dynamic>);

          // Fetched in small batches: firing every subject at once gets throttled by Neptun.
          const int batchSize = 6;
          for (int i = 0; i < entries.length; i += batchSize) {
            final activeToken = await storage.DataCache.getAccessToken() ?? subjectsToken;
            final batch = entries.skip(i).take(batchSize).map((item) {
              String subjectId = item['subjectId'];
              String subjectName = item['subjectName'] ?? 'Ismeretlen';
              int credit = item['subjectCredit'] ?? 0;
              return _fetchSubjectGrade(baseUrl, activeToken, subjectId, activeTermId, subjectName, credit,
                  requirementType: (item['requirementType'] ?? '').toString(), code: (item['subjectCode'] ?? '').toString());
            }).toList();

            for (var res in await Future.wait(batch)) {
              if (res != null) {
                modernSubjects.add(res);
              }
            }
          }
        }
        return modernSubjects;
      } catch (e) {
        debug.log("Hiba a modern tárgyak lekérésekor: $e");
        return [];
      }
    }

    // --- RÉGI API ÁG (Ahol még él a /MobileService.svc) ---
    String responseJson = await _getMarkbookJSon();
    List<dynamic> markbooklistRaw = [];
    final decoded = conv.json.decode(responseJson);
    if (decoded['MarkBookList'] == null) return null;
    markbooklistRaw = decoded['MarkBookList'];

    if(responseJson.isEmpty || markbooklistRaw.isEmpty){ return null; }

    List<Subject> subjects = [];
    for (var markbook in markbooklistRaw){
      final markbookMap = markbook as Map<String, dynamic>;
      subjects.add(Subject(
          markbookMap['Completed'], markbookMap['Credit'], markbookMap['SubjectName'],
          markbookMap['ID'], parseTextToGrade(markbookMap['Values']), parseTextToFailstate(markbookMap['Signer'])
      ));
    }
    return subjects;
  }

  // --- ÚJ SEGÉDFÜGGVÉNY: Egy adott tárgy érdemjegyének letöltése ---
  static Future<Subject?> _fetchSubjectGrade(String baseUrl, String token, String subjectId, String termId, String subjectName, int credit, {String requirementType = '', String code = ''}) async {
    try {
      final url = Uri.parse("$baseUrl/api/SubjectCourse/GetSubjectDetails?subjectId=$subjectId&termId=$termId");
      final responseRaw = await _APIRequest.getRequest(url, bearerToken: token);
      final decoded = conv.json.decode(responseRaw);

      if (decoded['data'] != null) {
        int grade = 0;
        bool isCompleted = false;

        if (decoded['data']['subjectResult'] != null) {
          var result = decoded['data']['subjectResult'];
          isCompleted = result['passed'] ?? false;

          // Ha van konkrét számes jegy (pl. 3)
          if (result['resultValue'] != null) {
            grade = result['resultValue'];
          }
          // Ha csak szöveg van (pl. "Megfelelt", "Jeles")
          else if (result['resultName'] != null) {
            grade = parseTextToGrade(result['resultName']);
          }
        }
        // Ha nincs subjectResult, de a statusText azt mondja "Teljesített"
        else if (decoded['data']['subjectStatus'] != null) {
          if (decoded['data']['subjectStatus']['statusText'] == 'Teljesített') {
            isCompleted = true;
            grade = 0; // Pass/fail completion: checkmark without inflating numeric GPA
          }
        }

        return Subject(isCompleted, credit, subjectName, 0, grade, 0,
            subjectId: subjectId, termId: termId, requirementType: requirementType, code: code);
      }
    } catch (e) {
      debug.log("Hiba a(z) $subjectName jegyének lekérésekor: $e");
    }
    return null;
  }

  static Future<String> _getMarkbookJSon() async{
    final username = storage.DataCache.getUsername();
    final password = await storage.DataCache.getPassword();
    final url = Uri.parse(storage.DataCache.getInstituteUrl()! + URLs.MARKBOOK_URL);
    final json = conv.json.encode({
      'UserLogin': username,
      'Password': password,
      'CurrentPage': 1,
      'filter': {'TermID': 0},
      'TotalRowCount': -1,
    });
    return await _APIRequest.postRequest(url, json);
  }

  static int parseTextToFailstate(String failstate){
    RegExp regex = RegExp(r'(aláírva|megtagadva)');
    final matches = regex.allMatches(failstate.toLowerCase());
    if(matches.isEmpty) return 0;
    int best = 99;
    for(var match in matches){
      final result = (match.group(1) ?? '').trim().toLowerCase();
      if(result.isEmpty) return 0;
      switch (result){
        case "megtagadva": if(best > 1) best = 1; break;
        default: if(best > 0) best = 0; break;
      }
    }
    return best;
  }

  static bool isMark(String txt){
    switch(txt){
      case 'jeles': case 'jó': case 'közepes': case 'elégséges': case 'elégtelen': return true;
      default: return false;
    }
  }

  static int parseTextToGrade(String gradeTxt){
    RegExp regex = RegExp(r'(elégtelen|elégséges|közepes|jó|jeles|megfelelt)');
    final matches = regex.allMatches(gradeTxt.toLowerCase());
    if(matches.isEmpty) return 0;

    int latest = 0;
    for(var match in matches){
      final result = (match.group(1) ?? '').trim().toLowerCase();
      if(result.isEmpty) break;
      switch (result){
        case 'jeles': latest = 5; break;
        case 'jó': latest = 4; break;
        case 'közepes': latest = 3; break;
        case 'elégséges': latest = 2; break;
        case 'elégtelen': latest = 1; break;
        case 'megfelelt': latest = 0; break; // Pass/fail completion: checkmark only
      }
    }
    return latest;
  }
}

class CashinRequest{
  static Future<List<CashinEntry>?> getAllCashins() async{
    if(storage.DataCache.getIsDemoAccount()!){
      final isSecond = await TrainingSwitcher.isDemoSecondTraining();
      final now = DateTime.now();
      if (isSecond) {
        return <CashinEntry>[
          CashinEntry(195000, now.add(const Duration(days: 14)).millisecondsSinceEpoch,
              _demoText('Önköltségi díj (1. részlet)', 'Tuition fee (1st installment)'), 'demo-msc-1', 'aktív'),
          CashinEntry(6000, now.subtract(const Duration(days: 20)).millisecondsSinceEpoch,
              _demoText('Késedelmes tárgyfelvételi díj', 'Late registration fee'), 'demo-msc-2', 'teljesített'),
          CashinEntry(-65000, now.subtract(const Duration(days: 8)).millisecondsSinceEpoch,
              _demoText('Szakmai kutatási ösztöndíj', 'Research fellowship grant'), 'demo-msc-3', 'teljesített'),
          CashinEntry(4000, now.subtract(const Duration(days: 30)).millisecondsSinceEpoch,
              _demoText('Különeljárási díj', 'Special procedure fee'), 'demo-msc-4', 'törölt'),
        ];
      }
      return <CashinEntry>[
        CashinEntry(12500, now.add(const Duration(days: 12)).millisecondsSinceEpoch,
            _demoText('Kollégiumi díj', 'Dormitory fee'), 'demo-bsc-1', 'aktív'),
        CashinEntry(4500, now.subtract(const Duration(days: 25)).millisecondsSinceEpoch,
            _demoText('Diákigazolvány matrica', 'Student ID sticker'), 'demo-bsc-2', 'teljesített'),
        CashinEntry(-42000, now.subtract(const Duration(days: 10)).millisecondsSinceEpoch,
            _demoText('Tanulmányi ösztöndíj', 'Academic scholarship'), 'demo-bsc-3', 'teljesített'),
        CashinEntry(3500, now.subtract(const Duration(days: 18)).millisecondsSinceEpoch,
            _demoText('Vizsgahalasztási díj', 'Exam deferral fee'), 'demo-bsc-4', 'érvénytelen'),
      ];
    }
    else if(storage.DataCache.getHasICSFile() ?? false){
      return [];
    }


    if (storage.DataCache.getIsModernApi()/* ?? false*/) {
      try {
        final token = await storage.DataCache.getAccessToken();
        String baseUrl = storage.DataCache.getInstituteUrl() ?? '';
        if (token == null || token.isEmpty || baseUrl.isEmpty) {
          return [];
        }

        final url = Uri.parse("$baseUrl/api/Transactions/GetStudentPreviousTransactions?sortAndPage.firstRow=0&sortAndPage.lastRow=50&sortAndPage.transferDate=desc");

        final responseRaw = await _APIRequest.getRequest(url, bearerToken: token);
        final decoded = conv.json.decode(responseRaw);

        List<CashinEntry> modernCashins = [];

        if (decoded['data'] != null) {
          for (var item in decoded['data']) {
            // JSON whole numbers decode as int, so a hard `as double` cast would throw.
            int amount = ((item['transactionValue'] as num?) ?? 0).round();
            if (item['sign'] == '-') {
              amount = -amount;
            }

            modernCashins.add(CashinEntry(
                amount,
                DateTime.parse(item['transferDate']).millisecondsSinceEpoch,
                item['transactionPayingType'] ?? 'Ismeretlen tranzakció',
                item['transactionId'] ?? 'ismeretlen_id',
                item['transactionStatus'] ?? 'Ismeretlen státusz'
            ));
          }
        }
        return modernCashins;
      } catch (e) {
        debug.log("Hiba a modern tranzakciók lekérésekor: $e");
        return [];
      }
    }


    final username = storage.DataCache.getUsername();
    final password = await storage.DataCache.getPassword();
    final json = conv.json.encode({
      'UserLogin': username,
      'Password': password,
      'TotalRowCount': -1,
    });
    final url = Uri.parse(storage.DataCache.getInstituteUrl()! + URLs.GETCASHIN_URL);

    List<CashinEntry> entries = _jsonToCashinEntry(await _APIRequest.postRequest(url, json));
    return entries;
  }

  static List<CashinEntry> _jsonToCashinEntry(String json){
    if(storage.DataCache.getIsDemoAccount()!){ return []; }
    List<CashinEntry> ls = [];
    try {
      final List<dynamic> cashins = conv.json.decode(json)['CashinDataRows'];
      for (var cashin in cashins) {
        ls.add(CashinEntry(
            cashin['amount'],
            int.parse(cashin['deadline'] == null ? '0' : cashin['deadline'].toString().replaceAll('/Date(', '').replaceAll(')/', '')),
            cashin['appellation'],
            cashin['ID'].toString(),
            cashin['status_name']
        ));
      }
    }
    catch (_){ return []; }
    return ls;
  }
}

class PeriodsRequest{

  static Future<List<PeriodEntry>?> getPeriods() async{
    if(storage.DataCache.getIsDemoAccount()!){
      final isSecond = await TrainingSwitcher.isDemoSecondTraining();
      final now = DateTime.now();
      if (isSecond) {
        return <PeriodEntry>[
          PeriodEntry(
            _demoText('MSc előzetes tárgyfelvétel', 'MSc preliminary course registration'),
            now.subtract(const Duration(days: 45)).millisecondsSinceEpoch,
            now.subtract(const Duration(days: 30)).millisecondsSinceEpoch,
            1,
          ),
          PeriodEntry(
            _demoText('Szakdolgozati témajelentkezés (MSc)', 'MSc thesis topic registration'),
            now.subtract(const Duration(days: 3)).millisecondsSinceEpoch,
            now.add(const Duration(days: 4)).millisecondsSinceEpoch,
            1,
          ),
          PeriodEntry(
            _demoText('Hétvégi vizsgajelentkezési időszak', 'Weekend exam registration period'),
            now.add(const Duration(days: 10)).millisecondsSinceEpoch,
            now.add(const Duration(days: 28)).millisecondsSinceEpoch,
            1,
          ),
        ];
      }
      return <PeriodEntry>[
        PeriodEntry(
          _demoText('Előzetes tárgyjelentkezési időszak', 'Preliminary subject registration'),
          now.subtract(const Duration(days: 60)).millisecondsSinceEpoch,
          now.subtract(const Duration(days: 42)).millisecondsSinceEpoch,
          1,
        ),
        PeriodEntry(
          _demoText('Bejelentkezési és tárgyfelvételi időszak', 'Enrolment & course registration period'),
          now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
          now.add(const Duration(days: 6)).millisecondsSinceEpoch,
          1,
        ),
        PeriodEntry(
          _demoText('Vizsgajelentkezési időszak', 'Exam registration period'),
          now.add(const Duration(days: 14)).millisecondsSinceEpoch,
          now.add(const Duration(days: 35)).millisecondsSinceEpoch,
          1,
        ),
      ];
    }
    else if(storage.DataCache.getHasICSFile() ?? false){
      return [PeriodEntry('végleges tárgyjelentkezés', await ICSCalendar.getFirstEventStartMs(), await ICSCalendar.getFirstEventStartMs() + Duration(days: 365).inMilliseconds, 1)];
    }

    // --- MODERN API ÁG ---
    if (storage.DataCache.getIsModernApi()/* ?? false*/) {
      try {
        final token = await storage.DataCache.getAccessToken() ?? '';
        String baseUrl = storage.DataCache.getInstituteUrl() ?? '';

        // 1. Félévek (Terms) lekérése
        final termsUrl = Uri.parse("$baseUrl/api/Periods/GetTerms");
        final termsResponse = await _APIRequest.getRequest(termsUrl, bearerToken: token);
        final termsDecoded = conv.json.decode(termsResponse);

        if (termsDecoded['data'] == null || termsDecoded['data'].isEmpty) {
          return await _readCachedPeriods();
        }

        // 2. Legutolsó félév (pl. "2025/26/2") kiválasztása kronologikusan rendezve
        final terms = NeptunTermOrder.sortOldestFirst(termsDecoded['data'] as List<dynamic>);
        String activeTermId = terms.last['value'].toString();

        // 3. Időszakok lekérése az adott félévhez
        final periodsToken = await storage.DataCache.getAccessToken() ?? token;
        final periodsUrl = Uri.parse("$baseUrl/api/Periods/GetPeriods?request.termId=$activeTermId&sortAndPage.firstRow=0&sortAndPage.lastRow=50&sortAndPage.fromDate=asc");
        final periodsResponse = await _APIRequest.getRequest(periodsUrl, bearerToken: periodsToken);
        final periodsDecoded = conv.json.decode(periodsResponse);

        List<PeriodEntry> modernPeriods = [];
        if (periodsDecoded['data'] != null) {
          for (var item in periodsDecoded['data']) {
            modernPeriods.add(PeriodEntry(
                item['periodName'] ?? 'Ismeretlen időszak',
                DateTime.parse(item['fromDate']).millisecondsSinceEpoch,
                DateTime.parse(item['toDate']).millisecondsSinceEpoch,
                1 // partOfSemester fake adat (nem használja igazán a UI)
            ));
          }
        }
        if (modernPeriods.isEmpty) {
          return await _readCachedPeriods();
        }
        return modernPeriods;

      } catch (e) {
        debug.log("Hiba a modern időszakok lekérésekor: $e");
        return await _readCachedPeriods();
      }
    }

    // --- RÉGI API ÁG ---
    final terms = await _APIRequest._getTermIDs();
    if(terms.isEmpty) return <PeriodEntry>[PeriodEntry('Hiba lépett fel!\nNincs term id.', DateTime.now().millisecondsSinceEpoch, DateTime.now().millisecondsSinceEpoch, 1)];

    List<PeriodEntry> periods = <PeriodEntry>[];
    int cntperiod = terms.length;
    for(var term in terms){
      final jsonresult = await _getPeriodJSon(term.id);
      final result = conv.json.decode(jsonresult)['PeriodList'] as List<dynamic>;
      for(var period in result){
        final currPeriod = period as Map<String, dynamic>;
        periods.add(PeriodEntry(currPeriod['PeriodTypeName'], int.parse(currPeriod['FromDate'].toString().replaceAll('/Date(', '').replaceAll(')/', '')), int.parse(currPeriod['ToDate'].toString().replaceAll('/Date(', '').replaceAll(')/', '')), cntperiod));
      }
      cntperiod--;
    }
    return periods;
  }

  static Future<String> _getPeriodJSon(int termID) async{
    final username = storage.DataCache.getUsername();
    final password = await storage.DataCache.getPassword();
    final url = Uri.parse(storage.DataCache.getInstituteUrl()! + URLs.PERIODS_URL);
    final json = conv.json.encode({
      'UserLogin': username,
      'Password': password,
      'PeriodTermID': termID,
      'TotalRowCount': -1,
    });
    return await _APIRequest.postRequest(url, json);
  }

  static Future<List<PeriodEntry>> _readCachedPeriods() async{
    final len = await storage.getInt('CachedPeriodsLength') ?? 0;
    final out = <PeriodEntry>[];
    for(int i = 0; i < len; i++){
      final raw = await storage.getString('CachedPeriods_$i');
      if(raw == null) continue;
      try{
        out.add(PeriodEntry('ERROR', 0, 0, 0).fillWithExisting(raw));
      }
      catch(_){ }
    }
    return out;
  }
}

/// Endpoints that exist on the modern Neptun web client but not on every install.
///
/// Institutions run different Neptun builds, so each endpoint is tried once and the
/// answer remembered. A miss is never fatal: callers fall back to the old path.
class ModernApi{
  static const String unreadMessageCount = 'Message/GetUnreadedMessagesCount';
  static const String creditProgress = 'dashboard/creditprogress';

  static final Map<String, bool> _known = {};

  static String _prefKey(String path) => 'ModernSupport_${path.replaceAll('/', '_')}';

  static Future<bool> _isUnsupported(String path) async{
    final cached = _known[path];
    if(cached != null) return !cached;
    final stored = await storage.getInt(_prefKey(path));
    if(stored == null || stored == 0) return false;
    _known[path] = stored == 1;
    return stored == 2;
  }

  static Future<void> _remember(String path, bool supported) async{
    if(_known[path] == supported) return;
    _known[path] = supported;
    await storage.saveInt(_prefKey(path), supported ? 1 : 2);
  }

  /// The `data` object for [path], or null when it cannot be used.
  ///
  /// Null covers all of: legacy API, demo mode, no session, a transient failure, and
  /// an institution whose Neptun build predates the endpoint.
  static Future<dynamic> fetchData(String path) async{
    if(!storage.DataCache.getIsModernApi()) return null;
    if(storage.DataCache.getIsDemoAccount() ?? false) return null;
    if(await _isUnsupported(path)) return null;

    final token = await storage.DataCache.getAccessToken();
    final baseUrl = storage.DataCache.getInstituteUrl() ?? '';
    if(token == null || token.isEmpty || baseUrl.isEmpty) return null;

    final res = await _APIRequest.getRequestWithStatus(Uri.parse('$baseUrl/api/$path'), bearerToken: token);

    // Only definitive unsupported HTTP responses should blacklist an endpoint.
    // Transient 401/410/5xx or transport errors must not permanently disable capabilities.
    if (res.statusCode == 403 || res.statusCode == 404 || res.statusCode == 405) {
      await _remember(path, false);
      return null;
    }
    if (res.statusCode == 0 ||
        res.statusCode >= 500 ||
        InstitutesRequest.isTopLevelAuthFailure(res.statusCode, res.body) ||
        res.body.contains('"ErrorMessage"')) {
      return null;
    }

    try{
      final decoded = conv.json.decode(res.body);
      if(decoded is Map && decoded['data'] != null){
        await _remember(path, true);
        return decoded['data'];
      }
      return null;
    }
    catch(_){
      return null;
    }
  }

  /// Lets the user re-test endpoints after an institution upgrades its Neptun.
  static Future<void> forgetCapabilities() async{
    for(final path in [unreadMessageCount, creditProgress]){
      _known.remove(path);
      await storage.saveInt(_prefKey(path), 0);
    }
  }
}

/// Shared modern-API JSON helpers for new Neptun endpoints (`Profile`, `Top-Up`,
/// `Requests`, `Documents`, `Questionnaires`, `SetLanguage`).
class NeptunModernClient {
  static Future<dynamic> getData(String path) async {
    if (!storage.DataCache.getIsModernApi()) return null;
    if (storage.DataCache.getIsDemoAccount() ?? false) return null;

    var token = await storage.DataCache.getAccessToken();
    final baseUrl = storage.DataCache.getInstituteUrl() ?? '';
    if (baseUrl.isEmpty) return null;
    if (token == null || token.isEmpty) {
      await _APIRequest._renewSession();
      token = await storage.DataCache.getAccessToken();
      if (token == null || token.isEmpty) return null;
    }

    final res = await _APIRequest.getRequestWithStatus(
      Uri.parse('$baseUrl/api/$path'),
      bearerToken: token,
    );
    if (res.statusCode == 0 ||
        res.statusCode == 403 ||
        res.statusCode == 404 ||
        res.statusCode == 405 ||
        res.statusCode >= 500 ||
        InstitutesRequest.isTopLevelAuthFailure(res.statusCode, res.body) ||
        res.body.contains('"ErrorMessage"')) {
      return null;
    }
    try {
      final decoded = conv.json.decode(res.body);
      if (decoded is Map) {
        return decoded['data'];
      }
      return decoded;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> postJson(String path, Map<String, dynamic> body) =>
      _postRaw(path, conv.json.encode(body));

  static Future<bool> postEmpty(String path) => _postRaw(path, '');

  static Future<bool> _postRaw(String path, String encoded) async {
    if (!storage.DataCache.getIsModernApi()) return false;
    if (storage.DataCache.getIsDemoAccount() ?? false) return false;

    final token = await storage.DataCache.getAccessToken();
    final baseUrl = storage.DataCache.getInstituteUrl() ?? '';
    if (token == null || token.isEmpty || baseUrl.isEmpty) return false;

    final url = Uri.parse('$baseUrl/api/$path');
    try {
      var res = await _APIRequest.postRequestRaw(url, encoded, bearerToken: token, isRetry: false);
      if (InstitutesRequest.isTopLevelAuthFailure(res.statusCode, res.body)) {
        await _APIRequest._renewSession();
        final fresh = await storage.DataCache.getAccessToken();
        if (fresh == null || fresh.isEmpty) return false;
        res = await _APIRequest.postRequestRaw(url, encoded, bearerToken: fresh, isRetry: true);
      }
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}

/// Degree progress, which Neptun does know about after all.
class ProgressRequest{
  /// Credits the programme requires, as Neptun reports it, or null if it will not say.
  ///
  /// The breakdown fields alongside it are frequently null even on institutions that
  /// serve this endpoint, so only the headline requirement is trusted.
  static Future<int?> getRequiredCredits() async{
    if (storage.DataCache.getIsDemoAccount() ?? false) {
      final isSecond = await TrainingSwitcher.isDemoSecondTraining();
      final target = isSecond ? 120 : 180;
      await storage.DataCache.setServerDegreeCreditTarget(target);
      return target;
    }
    final data = await ModernApi.fetchData(ModernApi.creditProgress);
    if(data is! Map) return null;
    final required = data['requiredCredit'];
    if(required is int && required > 0){
      await storage.DataCache.setServerDegreeCreditTarget(required);
      return required;
    }
    return null;
  }
}

class MailContent{
  final String text;
  final bool markedRead;
  final String? html;
  const MailContent(this.text, this.markedRead, {this.html});
}

class MailRequest{
  static const int _modernMailCountWindow = 200;
  /// Unread count without downloading the message list, or null if unavailable.
  ///
  /// The list based count pulls up to [_modernMailCountWindow] records to work out
  /// one number, which is wasteful anywhere, and expensive in the background worker.
  static Future<int?> getUnreadCountFast() async{
    if(storage.DataCache.getIsDemoAccount() ?? false) return 2;
    final data = await ModernApi.fetchData(ModernApi.unreadMessageCount);
    if(data is Map && data['count'] is int) return data['count'] as int;
    return null;
  }

  static Future<List<int>> getUnreadMessagesAndAllMessages()async{
    // Every other endpoint short-circuits for the demo account; this one did not,
    // so demo mode still fired a request at whatever the institute URL resolved to.
    if(storage.DataCache.getIsDemoAccount() ?? false){
      return [2, 3, 3];
    }
    try{
      if (storage.DataCache.getIsModernApi()/* ?? false*/) {
        final token = await storage.DataCache.getAccessToken();
        final baseUrl = storage.DataCache.getInstituteUrl() ?? '';
        if (token == null || token.isEmpty || baseUrl.isEmpty) {
          return [0, 0, 0];
        }

        // The modern API exposes no count endpoint, so the list itself is counted.
        final url = Uri.parse("$baseUrl/api/Message/GetReceivedMessages?firstRow=0&lastRow=$_modernMailCountWindow&filterType=0");
        final decoded = conv.json.decode(await _APIRequest.getRequest(url, bearerToken: token));
        final messages = decoded['data']?['receivedMessages'] as List<dynamic>?;
        if (messages == null) {
          return [0, 0, 0];
        }

        int unread = 0;
        for (var item in messages) {
          if (((item['unreadedPostCount'] ?? 0) as int) > 0) {
            unread++;
          }
        }
        return [unread, messages.length];
      }
      List<int> list = [];
      final json = await _getMailJson(0);
      var result = conv.json.decode(json)['NewMessagesNumber'];
      list.add(result);
      result = conv.json.decode(json)['TotalRowCount'];
      list.add(result);
      return list;
    }
    catch(_){
      return [0, 0, 0];
    }
  }

  static List<MailEntry> _demoMails({required bool isSecondTraining}) {
    final now = DateTime.now();
    if (isSecondTraining) {
      return <MailEntry>[
        MailEntry(
          _demoText('Hétvégi konzultációs teremrend – Mérnökinformatikus MSc', 'Weekend lab & consultation schedule – Computer Engineering MSc'),
          _demoText('Koppints a péntek esti, szombati és vasárnapi teremlistához...', 'Tap to view the Friday evening, Saturday and Sunday schedule...'),
          _demoText('VIK Tanulmányi Osztály', "VIK Registrar's Office"),
          now.subtract(const Duration(minutes: 45)).millisecondsSinceEpoch,
          false,
          'demo-msc-1',
        ),
        MailEntry(
          _demoText('Szakdolgozati témajelentkezés és kutatási ösztöndíj', 'MSc thesis registration & research fellowship notice'),
          _demoText('A konzultációs és ösztöndíj-információk az üzenetben olvashatók.', 'See consultation deadlines and fellowship details inside.'),
          'Prof. Dr. Balogh István',
          now.subtract(const Duration(hours: 3)).millisecondsSinceEpoch,
          false,
          'demo-msc-2',
        ),
        MailEntry(
          _demoText('Neptun mobilapp: 2FA és többképzéses váltás tippek', 'Neptun mobile guide: 2FA & multi-program switching'),
          _demoText('Beépített 2FA hitelesítő és képzésváltó használata.', 'Using the built-in 2FA authenticator and program switcher.'),
          _demoText('Neptun Rendszerüzemeltetés', 'Neptun System Admin'),
          now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
          true,
          'demo-msc-3',
        ),
      ];
    }
    return <MailEntry>[
      MailEntry(
        _demoText('Vizsgaidőszaki teremkiosztás és fontos határidők', 'Exam period room schedule & key deadlines'),
        _demoText('Koppints a részletes terem- és időpont-táblázat megnyitásához...', 'Tap to open the full exam room & timetable table...'),
        _demoText('IK Tanulmányi Hivatal', 'IK Academic Office'),
        now.subtract(const Duration(minutes: 50)).millisecondsSinceEpoch,
        false,
        'demo-bsc-1',
      ),
      MailEntry(
        _demoText('Tanulmányi ösztöndíj utalási értesítő', 'Academic scholarship payout notice'),
        _demoText('A félévi ösztöndíj jóváírásának részletei.', 'Details of your semester scholarship disbursement.'),
        _demoText('Ösztöndíjbizottság', 'Scholarship Committee'),
        now.subtract(const Duration(hours: 4)).millisecondsSinceEpoch,
        false,
        'demo-bsc-2',
      ),
      MailEntry(
        _demoText('Üdvözlünk az NHNK demóban!', 'Welcome to the NHNK demo!'),
        _demoText('Több képzés, HTML levelek, statisztika és offline funkciók bemutatója.', 'Overview of multi-program support, HTML mail, statistics & offline tools.'),
        _demoText('NHNK Csapat', 'NHNK Team'),
        now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
        true,
        'demo-bsc-3',
      ),
    ];
  }

  static String? _demoMailHtml(String id, bool isSecondTraining) {
    final hu = AppStrings.getCurrentLangCode() == 'hu';
    if (isSecondTraining || id.startsWith('demo-msc-')) {
      if (id == 'demo-msc-1') {
        return hu
            ? '<h3>Hétvégi levelező blokkok</h3>'
              '<p>Tisztelt Hallgató! Az alábbi táblázat foglalja össze a <strong>Mérnökinformatikus MSc</strong> hétvégi jelenléti alkalmainak termeit:</p>'
              '<table><tr><th>Nap</th><th>Idősáv</th><th>Tantárgy</th><th>Terem</th></tr>'
              '<tr><td>Péntek</td><td>16:00–17:30</td><td>Elosztott rendszerek</td><td>Q-BF09</td></tr>'
              '<tr><td>Szombat</td><td>08:30–12:00</td><td>Gépi tanulás</td><td>Q-A403 / IB-210</td></tr>'
              '<tr><td>Vasárnap</td><td>09:00–12:30</td><td>Kutatásmódszertan</td><td>IE-312</td></tr></table>'
              '<p>További információ: <a href="https://nhnk.hu">nhnk.hu</a></p>'
            : '<h3>Weekend Part-time Sessions</h3>'
              '<p>Dear Student, below is the room schedule for <strong>Computer Engineering MSc</strong> weekend blocks:</p>'
              '<table><tr><th>Day</th><th>Time</th><th>Course</th><th>Room</th></tr>'
              '<tr><td>Friday</td><td>16:00–17:30</td><td>Distributed Systems</td><td>Q-BF09</td></tr>'
              '<tr><td>Saturday</td><td>08:30–12:00</td><td>Machine Learning</td><td>Q-A403 / IB-210</td></tr>'
              '<tr><td>Sunday</td><td>09:00–12:30</td><td>Research Methodology</td><td>IE-312</td></tr></table>'
              '<p>More info: <a href="https://nhnk.hu">nhnk.hu</a></p>';
      }
      if (id == 'demo-msc-2') {
        return hu
            ? '<p>Kedves Hallgató!</p>'
              '<p>A félévben két határidőre érdemes figyelni:</p>'
              '<ul><li><strong>Szakdolgozati témajelentkezés:</strong> online leadás a Neptunban a megadott időszakban.</li>'
              '<li><strong>Kutatási ösztöndíj:</strong> a jóváírt kifizetést a <em>Befizetések / Kifizetések</em> fülön láthatod.</li></ul>'
            : '<p>Dear Student,</p>'
              '<p>Please keep these two milestones in mind this semester:</p>'
              '<ul><li><strong>Thesis topic registration:</strong> submit online via Neptun before the window closes.</li>'
              '<li><strong>Research fellowship:</strong> credited payouts appear under <em>Payments / Payouts</em>.</li></ul>';
      }
      return hu
          ? '<p>Tipp: a bal oldali menüben bármikor átválthatsz a <strong>Programtervező informatikus BSc</strong> és a <strong>Mérnökinformatikus MSc</strong> között, valamint megnyithatod a beépített <strong>2FA kódgenerátort</strong>.</p>'
          : '<p>Tip: use the drawer anytime to switch between <strong>Computer Science BSc</strong> and <strong>Computer Engineering MSc</strong>, or open the built-in <strong>2FA Authenticator</strong>.</p>';
    }

    if (id == 'demo-bsc-1') {
      return hu
          ? '<h3>Vizsgaidőszaki beosztás</h3>'
            '<p>Kedves Hallgató! A legfontosabb közelgő vizsgák és termek összefoglalója:</p>'
            '<table><tr><th>Tárgy</th><th>Típus</th><th>Terem</th><th>Kreditérték</th></tr>'
            '<tr><td>Analízis I.</td><td>Kollokvium</td><td>A-201</td><td>5 kr</td></tr>'
            '<tr><td>Diszkrét matematika</td><td>Kollokvium</td><td>A-105</td><td>4 kr</td></tr>'
            '<tr><td>Számítógép-architektúrák</td><td>Vizsga</td><td>A-201</td><td>3 kr</td></tr></table>'
            '<p>Bármelyik tárgyat megérintheted a <strong>Leckekönyv</strong> fülön a szellem-jegy szimulátorhoz, részletek: <a href="https://nhnk.hu">nhnk.hu</a>.</p>'
          : '<h3>Exam Room Schedule</h3>'
            '<p>Dear Student, here is the room summary for your upcoming BSc exams:</p>'
            '<table><tr><th>Subject</th><th>Type</th><th>Room</th><th>Credits</th></tr>'
            '<tr><td>Calculus I</td><td>Exam</td><td>A-201</td><td>5 cr</td></tr>'
            '<tr><td>Discrete Mathematics</td><td>Exam</td><td>A-105</td><td>4 cr</td></tr>'
            '<tr><td>Computer Architecture</td><td>Exam</td><td>A-201</td><td>3 cr</td></tr></table>'
            '<p>Tap any subject in the <strong>Markbook</strong> tab to try the Ghost Grade simulator, or visit <a href="https://nhnk.hu">nhnk.hu</a>.</p>';
    }
    if (id == 'demo-bsc-2') {
      return hu
          ? '<p>Értesítünk, hogy a <strong>42 000 Ft</strong> összegű tanulmányi ösztöndíjad feldolgozása megtörtént.</p>'
            '<ul><li>A tételt a <strong>Befizetések</strong> fül alján (Kifizetések / Ösztöndíjak) találod.</li>'
            '<li>A korábbi <em>érvénytelen</em> státuszú vizsgahalasztási díj nem terheli az egyenlegedet.</li></ul>'
          : '<p>Your <strong>42,000 HUF</strong> academic scholarship payout has been processed.</p>'
            '<ul><li>Check the bottom of the <strong>Payments</strong> tab (Payouts / Scholarships).</li>'
            '<li>Cancelled / <em>invalid</em> items are excluded from your spent total.</li></ul>';
    }
    return hu
        ? '<p>Fedezd fel az NHNK minden funkcióját demó módban:</p>'
          '<ul><li><strong>Bal oldali menü → Képzés váltása:</strong> válts át a hétvégi órarendű MSc képzésre!</li>'
          '<li><strong>Órarend jobb felső megosztás gomb:</strong> PNG export és szervermentes közös lyukasóra QR.</li>'
          '<li><strong>Statisztika, Közelgő (+ saját ZH), Kérvények, Dokumentumok, 2FA kódgenerátor.</strong></li></ul>'
        : '<p>Explore every NHNK feature in Demo mode:</p>'
          '<ul><li><strong>Drawer → Switch program:</strong> switch to the weekend-schedule MSc track!</li>'
          '<li><strong>Top-right Share button:</strong> clean timetable PNG &amp; zero-server free-slot QR comparator.</li>'
          '<li><strong>Statistics, Upcoming (+ personal exams), Requests, Documents, 2FA Authenticator.</strong></li></ul>';
  }

  static Future<List<MailEntry>?> getMails(int page) async{
    if(storage.DataCache.getIsDemoAccount()!){
      final isSecond = await TrainingSwitcher.isDemoSecondTraining();
      return _demoMails(isSecondTraining: isSecond);
    }
    else if(storage.DataCache.getHasICSFile() ?? false){
      return [];
    }

    if (storage.DataCache.getIsModernApi()/* ?? false*/) {
      try {
        final token = await storage.DataCache.getAccessToken();
        String baseUrl = storage.DataCache.getInstituteUrl() ?? '';
        if (token == null || token.isEmpty || baseUrl.isEmpty) {
          return [];
        }

        int actualPage = page > 0 ? page - 1 : 0;
        int firstRow = actualPage * 20;
        int lastRow = firstRow + 20;

        final url = Uri.parse("$baseUrl/api/Message/GetReceivedMessages?firstRow=$firstRow&lastRow=$lastRow&filterType=0");
        final responseRaw = await _APIRequest.getRequest(url, bearerToken: token);
        final decoded = conv.json.decode(responseRaw);

        List<MailEntry> modernMails = [];
        if (decoded['data'] != null && decoded['data']['receivedMessages'] != null) {
          for (var item in decoded['data']['receivedMessages']) {
            modernMails.add(MailEntry(
              item['subject'] ?? "Nincs tárgy",
              "A szöveg letöltéséhez kattints ide...",
              item['senderName'] ?? "Ismeretlen",
              DateTime.parse(item['lastPostDate']).millisecondsSinceEpoch,
              item['unreadedPostCount'] == 0,
              item['messageId'].toString(),
            ));
          }
        }
        return modernMails;
      } catch (e) {
        debug.log("Hiba a modern üzenetek lekérésekor: $e");
        return [];
      }
    }

    final request = await _getMailJson(page);
    List<MailEntry> mails = getMailEntrysJson(request);
    return mails;
  }

  static Future<String> _getMailJson(int page)async{
    final username = storage.DataCache.getUsername();
    final password = await storage.DataCache.getPassword();
    final url = Uri.parse(storage.DataCache.getInstituteUrl()! + URLs.MESSAGES_URL);
    final json = conv.json.encode({
      'UserLogin': username,
      'Password': password,
      'CurrentPage': page,
      'TotalRowCount': -1,
      'MessageID': 0,
      'MessageSortEnum': 0,
    });
    return await _APIRequest.postRequest(url, json);
  }

  static List<MailEntry> getMailEntrysJson(String json){
    List<MailEntry> mails = [];
    final decoded = conv.json.decode(json);
    if (decoded['MessagesList'] == null) return [];
    final result = decoded['MessagesList'] as List<dynamic>;

    for(var item in result){
      mails.add(MailEntry(item['Subject'], removeBloatFromMail(item['Detail']), item['Name'], int.parse(item['SendDate'].toString().replaceAll('\/Date(', '').replaceAll(')\/', '')), !item['IsNew'], item['PersonMessageId'].toString()));
    }
    return mails;
  }

  static String removeBloatFromMail(String raw){
    var sanitised = raw.trim();
    sanitised = sanitised.replaceAll(RegExp(r'\.\w+\{[^}]*\}'), '');
    return sanitised.trim();
  }

  static Future<List<Map<String, dynamic>>> _getPosts(String id) async{
    final token = await storage.DataCache.getAccessToken();
    final baseUrl = storage.DataCache.getInstituteUrl() ?? '';
    if(token == null || token.isEmpty || baseUrl.isEmpty || id.isEmpty){
      throw StateError('Message session unavailable');
    }
    final url = Uri.parse('$baseUrl/api/Messages/${Uri.encodeComponent(id)}/Posts');
    final decoded = conv.jsonDecode(await _APIRequest.getRequest(url, bearerToken: token));
    final posts = decoded is Map && decoded['data'] is Map ? decoded['data']['posts'] : null;
    if(posts is! List || posts.any((post) => post is! Map<String, dynamic>)){
      throw StateError('Message content unavailable');
    }
    return posts.cast<Map<String, dynamic>>();
  }

  static Future<bool> _markPostsRead(String id, List<Map<String, dynamic>> posts) async{
    if(posts.isEmpty) return false;
    final unread = posts.where((post) => post['isRead'] != true).toList();
    if(unread.isEmpty) return true;
    final postIds = <String>[];
    for(final post in unread){
      final postId = post['postId'];
      if(postId is! String || postId.isEmpty) return false;
      postIds.add(postId);
    }
    final baseUrl = storage.DataCache.getInstituteUrl() ?? '';
    final token = await storage.DataCache.getAccessToken();
    if(baseUrl.isEmpty || token == null || token.isEmpty) return false;
    final url = Uri.parse('$baseUrl/api/Messages/${Uri.encodeComponent(id)}/Posts/Processed');
    final body = conv.jsonEncode({'postIds': postIds.toSet().toList()});
    var response = await _APIRequest.postRequestRaw(url, body, bearerToken: token, isRetry: true);
    if(response.statusCode == 401){
      await _APIRequest._renewSession();
      final refreshed = await storage.DataCache.getAccessToken();
      if(refreshed == null || refreshed.isEmpty) return false;
      response = await _APIRequest.postRequestRaw(url, body, bearerToken: refreshed, isRetry: true);
    }
    if(response.statusCode < 200 || response.statusCode >= 300) return false;
    if(response.body.trim().isEmpty) return true;
    final decoded = conv.jsonDecode(response.body);
    if(decoded is! Map || decoded['ErrorMessage'] != null || decoded['data'] == false) return false;
    if(decoded['data'] is Map && decoded['data']['isSuccessful'] == false) return false;
    return true;
  }

  static Future<bool> setMailRead(String id)async{
    if ((storage.DataCache.getIsDemoAccount() ?? false) || (storage.DataCache.getHasICSFile() ?? false)) {
      return true;
    }
    try {
      if (storage.DataCache.getIsModernApi()) {
        return await _markPostsRead(id, await _getPosts(id));
      }
      final username = storage.DataCache.getUsername();
      final password = await storage.DataCache.getPassword();
      final baseUrl = storage.DataCache.getInstituteUrl();
      final messageId = int.tryParse(id);
      if (username == null || password == null || baseUrl == null || messageId == null) {
        return false;
      }
      final url = Uri.parse(baseUrl + URLs.MESSAGE_SET_READ);
      final response = await _APIRequest.postRequestRaw(url, conv.jsonEncode({
        'UserLogin': username, 'Password': password, 'MessageID': messageId,
      }), isRetry: true);
      if(response.statusCode < 200 || response.statusCode >= 300) return false;
      final decoded = conv.jsonDecode(response.body);
      return decoded is Map && decoded['ErrorMessage'] == null;
    } catch (e) {
      return false;
    }
  }

  static Future<String> getMailContent(String messageId, String oldDetails) async {
    return (await openMail(messageId, oldDetails)).text;
  }

  static Future<MailContent> openMail(String messageId, String oldDetails) async{
    if(storage.DataCache.getIsDemoAccount() ?? false) {
      final isSecond = await TrainingSwitcher.isDemoSecondTraining();
      return MailContent(oldDetails, true, html: _demoMailHtml(messageId, isSecond));
    }
    if(!storage.DataCache.getIsModernApi()){
      return MailContent(oldDetails, await setMailRead(messageId));
    }
    try{
      List<Map<String, dynamic>> posts;
      try{
        posts = await _getPosts(messageId);
      } catch(e){
        // Right after a cold start the stored access token is often already expired and
        // the first call can fail in a way that does not look like a plain 401. Renew
        // the session once and ask again, which is what pulling down to refresh did.
        debug.log('Message posts failed, renewing session and retrying: $e');
        await _APIRequest._renewSession();
        posts = await _getPosts(messageId);
      }
      if(posts.isEmpty) throw StateError('Empty message');
      final rawHtml = posts
          .map((post) => (post['htmlText'] as String? ?? '').trim())
          .where((h) => h.isNotEmpty)
          .join('<hr>');
      final text = posts.map((post) => (post['htmlText'] as String? ?? '')
          .replaceAll(RegExp(r'<style[^>]*>[\s\S]*?</style>'), '')
          .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'</p>'), '\n\n')
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .replaceAll('&nbsp;', ' ').trim()).join('\n\n');
      var markedRead = false;
      try{
        markedRead = await _markPostsRead(messageId, posts);
      } catch(_) {}
      return MailContent(text, markedRead, html: rawHtml.isEmpty ? null : rawHtml);
    } catch(e){
      debug.log('Message could not be opened: $e');
      throw StateError(_demoText('Az üzenet nem tölthető le. Próbáld újra később.',
          'Could not load the message. Try again later.'));
    }
  }
}
  
  class Term{
    int id;
    String termName;
  
    Term(this.id, this.termName);
  }

  /// One semester's subjects plus the figures every student actually cares about.
  class SemesterResult{
    final String termId;
    final String termName;
    final List<Subject> subjects;

    SemesterResult(this.termId, this.termName, this.subjects);

    /// Credit weighted average over graded subjects only. Pass/fail subjects carry
    /// no grade, so counting them would drag the number down for no reason.
    double get average{
      var points = 0.0;
      var credits = 0;
      for(final s in subjects){
        if(s.completed && s.grade >= 2){
          points += s.grade * s.credit;
          credits += s.credit;
        }
      }
      return credits == 0 ? 0 : points / credits;
    }

    /// Neptun's scholarship index: the same weighted sum divided by a fixed 30.
    double get averageOver30{
      var points = 0.0;
      for(final s in subjects){
        if(s.completed && s.grade >= 2) points += s.grade * s.credit;
      }
      return points / 30;
    }

    int get totalCredits => subjects.fold(0, (a, s) => a + s.credit);
    int get completedCredits => subjects.where((s) => s.completed).fold(0, (a, s) => a + s.credit);
    int get gradedCredits => subjects.where((s) => s.completed && s.grade >= 2).fold(0, (a, s) => a + s.credit);
    bool get hasGrades => gradedCredits > 0;

    /// Count of each grade 1..5, for the distribution chart.
    Map<int, int> get gradeDistribution{
      final out = <int, int>{for(var i = 1; i <= 5; i++) i: 0};
      for(final s in subjects){
        if(s.completed && s.grade >= 1 && s.grade <= 5){
          out[s.grade] = out[s.grade]! + 1;
        }
      }
      return out;
    }

    Map<String, dynamic> toJson() => {
      'termId': termId,
      'termName': termName,
      'subjects': subjects.map((s) => s.toString()).toList(),
    };

    factory SemesterResult.fromJson(Map<String, dynamic> json) => SemesterResult(
      json['termId'] ?? '',
      json['termName'] ?? '',
      (json['subjects'] as List<dynamic>? ?? [])
          .map((s) => Subject(false, 0, 'NULL', 0, 0, 0).fillWithExisting(s as String))
          .toList(),
    );
  }
  
  String _sanitizeCacheField(String value) =>
      value.replaceAll(RegExp(r'[\r\n]+'), ' ');

  class Subject{
    bool completed;
    int credit;
    int id;
    String name;
    int grade = 0;
    int failState = 0;
    /// The modern API's own ids, which detail and thematics requests need. Null for the old API.
    String? subjectId;
    String? termId;
    /// How the subject is assessed, as Neptun words it ("Vizsga", "Évközi jegy", ...).
    String requirementType;
    String code;
  
  
    Subject(this.completed, this.credit, this.name, this.id, this.grade, this.failState, {this.subjectId, this.termId, this.requirementType = '', this.code = ''});
  
    @override
    String toString() {
      return '$completed\n$credit\n$id\n${_sanitizeCacheField(name)}\n$grade\n$failState\n${_sanitizeCacheField(subjectId ?? "")}\n${_sanitizeCacheField(termId ?? "")}\n${_sanitizeCacheField(requirementType)}\n${_sanitizeCacheField(code)}';
    }
  
    Subject fillWithExisting(String existing){
      var data = existing.split('\n');
      if(data.length < 6){
        completed = false;
        credit = 0;
        id = 0;
        name = 'ERROR';
        grade = 0;
        failState = 1;
        return this;
      }
      completed = bool.tryParse(data[0]) ?? false;
      credit = int.tryParse(data[1]) ?? 0;
      id = int.tryParse(data[2]) ?? 0;
      name = data[3];
      grade = int.tryParse(data[4]) ?? 0;
      failState = int.tryParse(data[5]) ?? 0;
      if(data.length >= 10){
        subjectId = data[6].isEmpty ? null : data[6];
        termId = data[7].isEmpty ? null : data[7];
        requirementType = data[8];
        code = data[9];
      }
      return this;
    }
  }

  /// What GetSubjectDetails says about a subject, trimmed to what the app shows.
  class SubjectDetails{
    final String requirementType;
    final String resultType;
    final String teacher;
    final String department;
    final String preRequirement;
    final Map<String, int> hoursPerWeek;
    final Map<String, int> hoursPerTerm;
    final String description;
    final bool thematicsAvailable;

    const SubjectDetails({
      required this.requirementType,
      required this.resultType,
      required this.teacher,
      required this.department,
      required this.preRequirement,
      required this.hoursPerWeek,
      required this.hoursPerTerm,
      required this.description,
      required this.thematicsAvailable,
    });

    /// The description is stored as HTML, which a Text widget would show as raw tags
    /// or raw HTML entities (e.g. &aacute;, &#337;) if not stripped and decoded.
    static String plainText(String html){
      final stripped = html
          .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
          .replaceAll(RegExp(r'<(script|style)\b[\s\S]*?</\1>', caseSensitive: false), '')
          .replaceAll(RegExp(r'<\s*br\s*/?>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'</\s*(p|li|div|tr|h[1-6]|blockquote)\s*>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'<[^>]*>'), '');
      return HtmlMessageView.decodeEntities(stripped)
          .replaceAll(RegExp(r'\r\n?'), '\n')
          .replaceAll(RegExp(r'[ \t]+\n'), '\n')
          .replaceAll(RegExp(r'\n{3,}'), '\n\n')
          .trim();
    }

    static Map<String, int> _hours(dynamic rows, String key){
      final out = <String, int>{};
      if(rows is List){
        for(final row in rows){
          if(row is Map && row['courseType'] != null && row[key] is int){
            out[row['courseType'].toString()] = row[key] as int;
          }
        }
      }
      return out;
    }

    factory SubjectDetails.fromJson(Map<String, dynamic> data){
      String text(String key) => (data[key] ?? '').toString().trim();
      return SubjectDetails(
        requirementType: text('requirementType'),
        resultType: ((data['subjectResult'] as Map?)?['typeName'] ?? '').toString().trim(),
        teacher: text('ownerPrintName'),
        department: text('interiorOrganization'),
        preRequirement: text('preRequirement'),
        hoursPerWeek: _hours(data['classesPerWeek'], 'classesPerWeek'),
        hoursPerTerm: _hours(data['classesPerTerm'], 'classesPerTerm'),
        description: plainText(text('description')),
        thematicsAvailable: data['downloadSubjectThematicsEnabled'] == true,
      );
    }
  }

  class ThematicsFile{
    final List<int> bytes;
    final String fileName;
    const ThematicsFile(this.bytes, this.fileName);
  }

  class SubjectDetailsRequest{
    static String _normalise(String value){
      var out = value.toLowerCase().trim();
      final paren = out.indexOf('(');
      if(paren > 0) out = out.substring(0, paren);
      return out.replaceAll(RegExp(r'[^a-z0-9áéíóöőúüű]'), '');
    }

    static Future<Map<String, dynamic>?> _getJson(String path) async{
      try{
        final token = await storage.DataCache.getAccessToken();
        final baseUrl = storage.DataCache.getInstituteUrl() ?? '';
        if(token == null) return null;
        final raw = await _APIRequest.getRequest(Uri.parse('$baseUrl/api/$path'), bearerToken: token);
        final decoded = conv.json.decode(raw);
        return decoded is Map<String, dynamic> ? decoded : null;
      }
      catch(_){
        return null;
      }
    }

    /// Cached subjects from before the ids were stored carry none, so they are looked
    /// up again by name, newest term first.
    static Future<Subject> withIds(Subject subject) async{
      if(subject.subjectId != null && subject.termId != null) return subject;
      if(!storage.DataCache.getIsModernApi() || (storage.DataCache.getIsDemoAccount() ?? false)) return subject;
      final terms = await _getJson('TakenSubjects/Terms');
      final list = NeptunTermOrder.sortOldestFirst((terms?['data'] as List?) ?? const []);
      final wanted = _normalise(subject.name);
      for(final term in list.reversed){
        final termId = term['value'].toString();
        final taken = await _getJson('TakenSubjects?request.termId=$termId&sortAndPage.firstRow=0&sortAndPage.lastRow=50');
        for(final item in (taken?['data'] as List?) ?? const []){
          if(_normalise((item['subjectName'] ?? '').toString()) == wanted){
            subject.subjectId = item['subjectId']?.toString();
            subject.termId = termId;
            subject.requirementType = (item['requirementType'] ?? '').toString();
            subject.code = (item['subjectCode'] ?? '').toString();
            return subject;
          }
        }
      }
      return subject;
    }

    static Future<SubjectDetails?> fetch(Subject subject) async{
      if(storage.DataCache.getIsDemoAccount() ?? false){
        final isMsc = subject.code.startsWith('DEMO-MSC') || await TrainingSwitcher.isDemoSecondTraining();
        return SubjectDetails(
          requirementType: subject.requirementType,
          resultType: _demoText(
            subject.grade > 0 || !subject.completed ? 'Ötfokozatú érdemjegy' : 'Aláírás',
            subject.grade > 0 || !subject.completed ? 'Five-grade scale' : 'Signature',
          ),
          teacher: isMsc
              ? _demoText('Prof. Dr. Balogh István / Dr. Takács Eszter', 'Prof. Dr. István Balogh / Dr. Eszter Takács')
              : _demoText('Dr. Kovács Anna / Dr. Szabó Béla', 'Dr. Anna Kovács / Dr. Béla Szabó'),
          department: isMsc
              ? _demoText('Mérnökinformatika Tanszék (VIK)', 'Dept. of Computer Engineering (VIK)')
              : _demoText('Algoritmusok és Programozás Tanszék (IK)', 'Dept. of Algorithms & Programming (IK)'),
          preRequirement: isMsc
              ? _demoText('BSc diploma vagy alapozó algoritmusok', 'BSc degree or Core Algorithms')
              : (subject.code == 'DEMO-MAT101' || subject.code == 'DEMO-INF102'
                  ? _demoText('Nincs előkövetelmény', 'No prerequisite')
                  : _demoText('Analízis I. vagy Programozás alapjai', 'Calculus I or Intro to Programming')),
          hoursPerWeek: {
            _demoText('Előadás', 'Lecture'): 2,
            _demoText('Gyakorlat / Labor', 'Lab / Practice'): 2,
          },
          hoursPerTerm: {
            _demoText('Előadás', 'Lecture'): 28,
            _demoText('Gyakorlat / Labor', 'Lab / Practice'): 28,
          },
          description: isMsc
              ? _demoText(
                  'Hétvégi blokkosított mesterképzési kurzus (${subject.code.isEmpty ? "MSc" : subject.code}): esettanulmányok, laborfeladatok és projektmunka.',
                  'Weekend-block MSc course (${subject.code.isEmpty ? "MSc" : subject.code}): case studies, labs, and project work.',
                )
              : _demoText(
                  'Alapképzési törzstárgy (${subject.code.isEmpty ? "BSc" : subject.code}): heti előadásokkal, gyakorlatokkal és félévközi számonkéréssel.',
                  'Core BSc course (${subject.code.isEmpty ? "BSc" : subject.code}): weekly lectures, hands-on labs, and midterm assessments.',
                ),
          thematicsAvailable: false,
        );
      }
      if(!storage.DataCache.getIsModernApi() || subject.subjectId == null || subject.termId == null) return null;
      final body = await _getJson('SubjectCourse/GetSubjectDetails?subjectId=${subject.subjectId}&termId=${subject.termId}');
      final data = body?['data'];
      return data is Map<String, dynamic> ? SubjectDetails.fromJson(data) : null;
    }

    /// Null when the server has no thematics for this subject or the download failed.
    static Future<ThematicsFile?> downloadThematics(Subject subject) async{
      if(subject.subjectId == null || subject.termId == null) return null;
      final token = await storage.DataCache.getAccessToken();
      final baseUrl = storage.DataCache.getInstituteUrl() ?? '';
      if(token == null) return null;

      final type = (await _getJson('PrintableTemplates/GetPrintSubjectThematicsFormTypeId'))?['data'];
      if(type is! Map) return null;
      final templates = await _getJson(
          'PrintableTemplates/GetPrintableTemplatesList?formType=${type['formTypeId']}&subFormType=${type['subFormTypeId']}');
      final list = (templates?['data'] as List?) ?? const [];
      if(list.isEmpty) return null;

      final response = await _APIRequest.getBytes(
        Uri.parse('$baseUrl/api/PrintableTemplates/PrintSubjectThematics'
            '?formId=${list.first['formsId']}&termId=${subject.termId}&subjectId=${subject.subjectId}'),
        bearerToken: token,
      );
      if(response == null || response.statusCode != 200) return null;
      final bytes = response.bodyBytes;
      // An error body would otherwise be saved as a "PDF" the viewer cannot open.
      if(bytes.length < 5 || String.fromCharCodes(bytes.take(4)) != '%PDF') return null;

      var name = 'tematika.pdf';
      final disposition = response.headers['content-disposition'] ?? '';
      final match = RegExp('filename="?([^";]+)"?').firstMatch(disposition);
      if(match != null){
        try{ name = Uri.decodeComponent(match.group(1)!); } catch(_){ name = match.group(1)!; }
      }
      return ThematicsFile(bytes, name);
    }
  }

  /// The student's funding form for the current term, which decides whether the payments tab is of use.
  class FinancingRequest{
    static Future<String?> fetchFinancialStatus() async{
      if(!storage.DataCache.getIsModernApi()) return null;
      try{
        final token = await storage.DataCache.getAccessToken();
        final baseUrl = storage.DataCache.getInstituteUrl() ?? '';
        if(token == null) return null;
        final raw = await _APIRequest.getRequest(Uri.parse('$baseUrl/api/dashboard/actualterm'), bearerToken: token);
        final status = conv.json.decode(raw)['data']?['financialStatus'];
        return status is String && status.trim().isNotEmpty ? status.trim() : null;
      }
      catch(_){
        return null;
      }
    }
  }
  
  class Institute{
    late final String Name;
    late final String URL;
    late final List<String> Fallbacks;
  
    Institute(String name, String url, [List<String>? fallbacks]){
      Name = name;
      URL = url;
      Fallbacks = fallbacks ?? const [];
    }
  
    getUrl() => Uri.parse(URL);
  }
class CalendarEntry {
  late int startEpoch;
  late int endEpoch;
  late String location;
  late String title;

  late int eventType;

  late String subjectCode;
  late String teacher;
  late String? classInstanceId;
  late String? taskId;

  bool get isExam => eventType == 1;
  bool get isTask => eventType > 1;

  CalendarEntry(String start, String end, String loc, String rawTitle, bool oldIsExam) {
    startEpoch = int.parse(start);
    startEpoch = DateTime.fromMillisecondsSinceEpoch(startEpoch)
        .subtract(Duration(hours: (Generic.isDaylightSavings(DateTime.fromMillisecondsSinceEpoch(startEpoch)) ? 2 : 1)))
        .millisecondsSinceEpoch;

    endEpoch = int.parse(end);
    endEpoch = DateTime.fromMillisecondsSinceEpoch(endEpoch)
        .subtract(Duration(hours: (Generic.isDaylightSavings(DateTime.fromMillisecondsSinceEpoch(endEpoch)) ? 2 : 1)))
        .millisecondsSinceEpoch;

    location = loc;
    classInstanceId = null;
    eventType = oldIsExam ? 1 : 0;

    final regex = RegExp(r'\]([^(]+)\(');
    final match = regex.firstMatch(rawTitle);
    if (match != null) {
      title = match.group(1)!.replaceAll(']', '').replaceAll('(', '').replaceAll('\u0009', '').trim();
    } else {
      title = rawTitle;
    }

    final regex2 = RegExp(r'\(.*?\)');
    final match2 = regex2.firstMatch(rawTitle);
    subjectCode = match2 != null ? match2.group(0)!.replaceAll('(', '').replaceAll(')', '') : "-";

    var regex3 = RegExp(r'\(.*?\)(?=\s*\(.*?\)*$)');
    var match3 = regex3.firstMatch(rawTitle);
    if (match3 != null) {
      teacher = match3.group(0)!.trim().replaceAll('(', '').replaceAll(')', '');
    } else {
      teacher = "-";
    }
  }

  // MODERN API
  CalendarEntry.fromModern({
    required this.startEpoch,
    required this.endEpoch,
    required this.location,
    required this.title,
    required this.eventType,
    required this.subjectCode,
    required this.teacher,
    this.classInstanceId,
    this.taskId,
  });

  @override
  String toString() {
    return '$startEpoch\n$endEpoch\n${_sanitizeCacheField(location)}\n${_sanitizeCacheField(title)}\n$eventType\n${_sanitizeCacheField(teacher)}\n${_sanitizeCacheField(subjectCode)}\n${_sanitizeCacheField(classInstanceId ?? "")}\n${_sanitizeCacheField(taskId ?? "")}';
  }

  CalendarEntry fillWithExisting(String existing) {
    var data = existing.split('\n');
    if (data.isEmpty || data.length < 7) return this;

    startEpoch = int.tryParse(data[0]) ?? 0;
    endEpoch = int.tryParse(data[1]) ?? 0;
    location = data[2];
    title = data[3];

    if (data[4] == 'true') eventType = 1;
    else if (data[4] == 'false') eventType = 0;
    else eventType = int.tryParse(data[4]) ?? 0;

    teacher = data[5];
    subjectCode = data[6];

    if (data.length >= 8 && data[7].trim().isNotEmpty) {
      classInstanceId = data[7].trim();
    } else { classInstanceId = null; }

    if (data.length >= 9 && data[8].trim().isNotEmpty) {
      taskId = data[8].trim();
    } else { taskId = null; }

    return this;
  }
}

/// Chronological ordering helper for Neptun semester dropdowns.
///
/// Most institutions return `TakenSubjects/Terms` and `Periods/GetTerms` oldest
/// first, whereas some (such as BME) return them newest first. Sorting by the
/// parsed academic year and semester keeps `.last` anchored to the newest term.
class NeptunTermOrder {
  static final RegExp _termPattern = RegExp(
    r'(\d{4})\s*[/\-]\s*\d{2,4}\s*[/\-]\s*(\d+)',
  );

  /// Parses `YYYY/YY/S` (or `YYYY/YYYY/S`, `YYYY-YY-S`) into a sortable integer,
  /// returning `null` when [label] does not resemble an academic term.
  static int? sortKey(String? label) {
    if (label == null) return null;
    final match = _termPattern.firstMatch(label);
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final sem = int.tryParse(match.group(2)!);
    if (year == null || sem == null) return null;
    return year * 10 + sem;
  }

  /// Returns a new list ordered oldest-first while preserving the relative order
  /// of ties and unparseable items.
  static List<dynamic> sortOldestFirst(List<dynamic> rawTerms) {
    if (rawTerms.length < 2) return List<dynamic>.from(rawTerms);

    final indexed = <(int, dynamic, int?)>[];
    var parseableCount = 0;
    for (var i = 0; i < rawTerms.length; i++) {
      final item = rawTerms[i];
      final label = item is Map
          ? (item['text'] ?? item['value'])?.toString()
          : item?.toString();
      final key = sortKey(label);
      if (key != null) parseableCount++;
      indexed.add((i, item, key));
    }

    if (parseableCount < 2) return List<dynamic>.from(rawTerms);

    indexed.sort((a, b) {
      final ka = a.$3;
      final kb = b.$3;
      if (ka != null && kb != null) {
        final cmp = ka.compareTo(kb);
        if (cmp != 0) return cmp;
      } else if (ka == null && kb != null) {
        return -1;
      } else if (ka != null && kb == null) {
        return 1;
      }
      return a.$1.compareTo(b.$1);
    });

    return [for (final entry in indexed) entry.$2];
  }
}

class CashinEntry{
  static const Set<String> _cancelledStatuses = {
    'törölt',
    'érvénytelen',
    'érvénytelenített',
    'sztornó',
    'stornó',
    'sztornózott',
    'stornózott',
    'visszavont',
    'deleted',
    'cancelled',
    'canceled',
    'invalid',
    'void',
    'voided',
    'revoked',
    'storno',
    'gelöscht',
    'storniert',
    'ungültig',
    'widerrufen',
  };

  static const Set<String> _settledStatuses = {
    'teljesített',
    'pénzügyileg igazolt',
    'kifizetett',
    'kiutalva',
    'jóváhagyott',
    'completed',
    'fulfilled',
    'paid',
    'paid out',
    'transferred',
    'approved',
    'financially certified',
    'financially verified',
    'erfüllt',
    'erledigt',
    'bezahlt',
    'ausgezahlt',
    'überwiesen',
    'genehmigt',
    'finanziell bestätigt',
  };

  static bool isCancelledStatus(String raw) =>
      _cancelledStatuses.contains(raw.toLowerCase().trim());

  static bool isDoneStatus(String raw) {
    final s = raw.toLowerCase().trim();
    return _cancelledStatuses.contains(s) || _settledStatuses.contains(s);
  }

  late String ID;
  late int ammount;
  late int dueDateMs;
  late String comment;
  late bool completed = false;
  /// Kept verbatim so the card can say which kind of "done" this is. Collapsing it
  /// to a bool made a cancelled transaction look identical to a paid one.
  late String status;

  CashinEntry(this.ammount, this.dueDateMs, this.comment, this.ID, String completedStatus){
    status = completedStatus;
    completed = isDoneStatus(completedStatus);
  }

  /// University-to-student payouts (such as scholarships) arrive from the
  /// modern transactions endpoint with `sign == '-'` (`ammount < 0`).
  bool get isPayout => ammount < 0;

  bool get isCancelled => isCancelledStatus(status);

  /// Translates known Neptun status strings across HU/EN/DE for display while
  /// keeping unknown verbatim statuses intact.
  String get statusLabel{
    switch(status.toLowerCase().trim()){
      case 'aktív':
      case 'active':
      case 'aktiv':
        return _demoText('aktív', 'active');
      case 'teljesített':
      case 'completed':
      case 'fulfilled':
      case 'paid':
      case 'erfüllt':
      case 'erledigt':
      case 'bezahlt':
        return _demoText('teljesített', 'paid');
      case 'törölt':
      case 'deleted':
      case 'cancelled':
      case 'canceled':
      case 'gelöscht':
        return _demoText('törölt', 'cancelled');
      case 'érvénytelen':
      case 'invalid':
      case 'ungültig':
        return _demoText('érvénytelen', 'invalid');
      case 'érvénytelenített':
      case 'void':
      case 'voided':
        return _demoText('érvénytelenített', 'voided');
      case 'sztornó':
      case 'stornó':
      case 'sztornózott':
      case 'stornózott':
      case 'storno':
      case 'storniert':
        return _demoText('sztornózott', 'voided');
      case 'visszavont':
      case 'revoked':
      case 'widerrufen':
        return _demoText('visszavont', 'revoked');
      case 'pénzügyileg igazolt':
      case 'financially certified':
      case 'financially verified':
      case 'finanziell bestätigt':
        return _demoText('pénzügyileg igazolt', 'financially confirmed');
      case 'kifizetett':
      case 'paid out':
      case 'ausgezahlt':
        return _demoText('kifizetett', 'paid out');
      case 'kiutalva':
      case 'transferred':
      case 'überwiesen':
        return _demoText('kiutalva', 'transferred');
      case 'jóváhagyott':
      case 'approved':
      case 'genehmigt':
        return _demoText('jóváhagyott', 'approved');
      case 'utalás alatt':
        return _demoText('utalás alatt', 'in transfer');
      default:
        return status;
    }
  }

  @override
  String toString() {
    return '$ammount\n$dueDateMs\n${_sanitizeCacheField(comment)}\n$completed\n${_sanitizeCacheField(ID)}\n${_sanitizeCacheField(status)}';
  }

  CashinEntry fillWithExisting(String existing){
    var data = existing.split('\n');
    if(data.isEmpty || data.length < 5){
      return this;
    }
    ammount = int.tryParse(data[0]) ?? 0;
    dueDateMs = int.tryParse(data[1]) ?? 0;
    comment = data[2];
    completed = bool.tryParse(data[3]) ?? false;
    ID = data[4];
    // Caches written before the status was kept only have five fields.
    status = data.length > 5 ? data[5] : (completed ? 'Teljesített' : '');
    if (!completed && isDoneStatus(status)) completed = true;
    return this;
  }
}


  
  enum PeriodType{
    timetableRegistration,
    gradingTime,
    loginTime,
    pregivenGradingAccepting,
    timetableFinalization,
    coursesRegistration,
    nerdTime,
    examTime,
    signinTime,
    none
  }
  
  class PeriodEntry{
    late String name;
    late int startEpoch;
    late int endEpoch;
    late bool isActive;
    late int partofSemester;
    late PeriodType type;
  
    PeriodEntry(this.name, int startEpoch, int endEpoch, this.partofSemester){
      final startEp = DateTime.fromMillisecondsSinceEpoch(startEpoch);
      final correctedStartEpoch = DateTime(startEp.year, startEp.month, startEp.day);
      this.startEpoch = correctedStartEpoch.millisecondsSinceEpoch;
  
      final endEp = DateTime.fromMillisecondsSinceEpoch(endEpoch).add(const Duration(days: 1)); // last day counts too
      var correctedEndEpoch = DateTime(endEp.year, endEp.month, endEp.day);
      final isOverflowedByOneDay = endEp.add(Duration(minutes: 1)).hour == 1;
      if(isOverflowedByOneDay){
        correctedEndEpoch = correctedEndEpoch.subtract(Duration(days: 1));
      }
      this.endEpoch = correctedEndEpoch.millisecondsSinceEpoch;
  
  
      fillIsActiveStatus();
    }
  
    @override
    String toString() {
      return '${_sanitizeCacheField(name)}\n$startEpoch\n$endEpoch\n$partofSemester';
    }
  
    String getValue(){
      return '$startEpoch-$endEpoch';
    }
  
    PeriodEntry fillWithExisting(String existing){
      var data = existing.split('\n');
      if(data.isEmpty || data.length < 4){
        return this;
      }
      name = data[0];
      startEpoch = int.tryParse(data[1]) ?? 0;
      endEpoch = int.tryParse(data[2]) ?? 0;
      partofSemester = int.tryParse(data[3]) ?? 0;
      fillIsActiveStatus();
      return this;
    }
  
    void fillIsActiveStatus() {
      final now = DateTime.now().millisecondsSinceEpoch;
      isActive = (startEpoch < now && now < endEpoch);
  
      switch (name.toLowerCase().trim()){
        case 'előzetes tárgyjelentkezés':
        case 'preliminary course registration':
          type = PeriodType.timetableRegistration;
          break;
        case 'jegybeírási időszak':
        case 'grade entry period':
          type = PeriodType.gradingTime;
          break;
        case 'bejelentkezési időszak':
        case 'enrolment period':
          type = PeriodType.loginTime;
          break;
        case 'megajánlott jegy beírási időszak':
        case 'offered grade entry period':
          type = PeriodType.pregivenGradingAccepting;
          break;
        case 'végleges tárgyjelentkezés':
        case 'final course registration':
          type = PeriodType.timetableFinalization;
          break;
        case 'kurzusjelentkezési időszak':
        case 'course registration period':
          type = PeriodType.coursesRegistration;
          break;
        case 'szorgalmi időszak':
        case 'teaching period':
          type = PeriodType.nerdTime;
          break;
        case 'vizsgajelentkezési időszak':
        case 'exam registration period':
          type = PeriodType.examTime;
          break;
        case 'beiratkozási időszak':
        case 'registration period':
          type = PeriodType.signinTime;
          break;
        default:
          type = PeriodType.none;
          break;
      }
    }
  }

  class MailEntry{
    String subject;
    String detail;
    String senderName;
    int sendDateMs;
    bool isRead;
    String ID;

    MailEntry(this.subject, this.detail, this.senderName, this.sendDateMs, this.isRead, this.ID);

    @override
    String toString() {
      return conv.jsonEncode([subject, detail, senderName, sendDateMs, isRead, ID]);
    }

    MailEntry fillWithExisting(String existing){
      final trimmed = existing.trimLeft();
      if (trimmed.startsWith('[')) {
        try {
          final decoded = conv.jsonDecode(existing);
          if (decoded is List && decoded.length >= 6) {
            subject = decoded[0]?.toString() ?? '';
            detail = decoded[1]?.toString() ?? '';
            senderName = decoded[2]?.toString() ?? '';
            sendDateMs = (decoded[3] is int)
                ? decoded[3] as int
                : int.tryParse(decoded[3]?.toString() ?? '0') ?? 0;
            isRead = decoded[4] == true || decoded[4]?.toString() == 'true';
            ID = decoded[5]?.toString() ?? '';
            return this;
          }
        } catch (_) {}
      }
      var data = existing.split('\u0000');
      if(data.isEmpty || data.length < 6){
        return this;
      }
      subject = data[0];
      detail = data[1];
      senderName = data[2];
      sendDateMs = int.parse(data[3]);
      isRead = bool.parse(data[4]);
      ID = data[5];
      return this;
    }
  }
  
  class Generic {
    static String reactionForAvg(double avg) {
      if (avg >= 5.0) {
        return "💀";
      }
      else if (avg >= 4.25) {
        return "🤓";
      }
      else if (avg >= 3.75) {
        return "😌";
      }
      else if (avg >= 2.75) {
        return "😐";
      }
      else if (avg >= 2) {
        return "😬";
      }
      else if (avg > 0) {
        return "🤡";
      }
      else {
        return '🤗';
      }
    }

    static String monthToText(int month) {
      switch (month) {
        case 1:
          return AppStrings.getLanguagePack().api_monthJan_Universal;
        case 2:
          return AppStrings.getLanguagePack().api_monthFeb_Universal;
        case 3:
          return AppStrings.getLanguagePack().api_monthMar_Universal;
        case 4:
          return AppStrings.getLanguagePack().api_monthApr_Universal;
        case 5:
          return AppStrings.getLanguagePack().api_monthMay_Universal;
        case 6:
          return AppStrings.getLanguagePack().api_monthJun_Universal;
        case 7:
          return AppStrings.getLanguagePack().api_monthJul_Universal;
        case 8:
          return AppStrings.getLanguagePack().api_monthAug_Universal;
        case 9:
          return AppStrings.getLanguagePack().api_monthSep_Universal;
        case 10:
          return AppStrings.getLanguagePack().api_monthOkt_Universal;
        case 11:
          return AppStrings.getLanguagePack().api_monthNov_Universal;
        case 12:
          return AppStrings.getLanguagePack().api_monthDec_Universal;
      }
      return "NULL";
    }

    static String dayToText(int day){
      switch(day){
        case 1:
          return AppStrings.getLanguagePack().api_dayMon_Universal;
        case 2:
          return AppStrings.getLanguagePack().api_dayTue_Universal;
        case 3:
          return AppStrings.getLanguagePack().api_dayWed_Universal;
        case 4:
          return AppStrings.getLanguagePack().api_dayThu_Universal;
        case 5:
          return AppStrings.getLanguagePack().api_dayFri_Universal;
        case 6:
          return AppStrings.getLanguagePack().api_daySat_Universal;
        case 7:
          return AppStrings.getLanguagePack().api_daySun_Universal;
        default:
          return '';
      }
    }

    static String capitalizePeriodText(String periodName) {
      final chars = periodName
          .toLowerCase()
          .trim()
          .characters
          .toList();
      String str = '';
      int idx = 0;
      bool setNexttoCapitalize = false;
      for (var item in chars) {
        if (idx == 0 || setNexttoCapitalize) {
          str += item.toUpperCase();
          idx++;
          setNexttoCapitalize = false;
          continue;
        }
        if (item == ' ') {
          setNexttoCapitalize = true;
        }
        str += item;
        idx++;
      }
      return str;
    }

    static String randomLoadingComment(bool familyFriendlyMode) {
      if (!familyFriendlyMode) {
        final gen = Random().nextInt(100) % 7;
        switch (gen) {
          case 0:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendly1_Universal;
          case 1:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendly2_Universal;
          case 2:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendly3_Universal;
          case 3:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendly4_Universal;
          case 4:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendly5_Universal;
          case 5:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendly6_Universal;
          case 6:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendly7_Universal;
          default:
            return 'NHNK';
        }
      }
      final gen = Random().nextInt(100) % 7;
      switch (gen) {
        case 0:
          return AppStrings.getLanguagePack().api_loadingScreenHint1_Universal;
        case 1:
          return AppStrings.getLanguagePack().api_loadingScreenHint2_Universal;
        case 2:
          return AppStrings.getLanguagePack().api_loadingScreenHint3_Universal;
        case 3:
          return AppStrings.getLanguagePack().api_loadingScreenHint4_Universal;
        case 4:
          return AppStrings.getLanguagePack().api_loadingScreenHint5_Universal;
        case 5:
          return AppStrings.getLanguagePack().api_loadingScreenHint6_Universal;
        case 6:
          return AppStrings.getLanguagePack().api_loadingScreenHint7_Universal;
        default:
          return 'NHNK';
      }
    }
    static String randomLoadingCommentMini(bool familyFriendlyMode) {
      if (!familyFriendlyMode) {
        final gen = Random().nextInt(100) % 4;
        switch (gen) {
          case 0:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendlyMini1_Universal;
          case 1:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendlyMini2_Universal;
          case 2:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendlyMini3_Universal;
          case 3:
            return AppStrings.getLanguagePack().api_loadingScreenHintFriendlyMini4_Universal;
          default:
            return 'NHNK';
        }
      }
      final gen = Random().nextInt(100) % 3;
      switch (gen) {
        case 0:
          return AppStrings.getLanguagePack().api_loadingScreenHintMini1_Universal;
        case 1:
          return AppStrings.getLanguagePack().api_loadingScreenHintMini2_Universal;
        case 2:
          return AppStrings.getLanguagePack().api_loadingScreenHintMini3_Universal;
        default:
          return 'NHNK';
      }
    }

    static List<InlineSpan> textToInlineSpan(String text) {
      List<InlineSpan> spans = [];

      final htmlLink = RegExp(r'<a[^>]*>(.*?)</a>|https?://\S+|mailto:\S+');

      // Split the text at anchor tags using the regex pattern
      List<String> matches = htmlLink.allMatches(text)
          .map((m) => m.group(0)!)
          .toList();
      List<String> parts = text.split(htmlLink);

      for (int i = 0; i < parts.length; i++) {
        spans.add(TextSpan(text: parts[i]));
        if (i < matches.length) {
          if (matches[i].startsWith('<a')) {
            final htmlLink2 = RegExp(r'>(.*?)</a>');
            final match = htmlLink2.firstMatch(matches[i]);
            if (match == null) {
              continue;
            }
            String newText = match.group(1)!;

            if(!newText.contains('@') && !newText.contains('https://') && !newText.contains('http://')){
              final htmlLink3 = RegExp(r'href="(.*?)"');
              final match = htmlLink3.firstMatch(matches[i]);
              if (match == null) {
                spans.add(TextSpan(text: newText));
                continue;
              }
              final url = match.group(1)!;
              spans.add(ClickableTextSpan.getNewClickableSpan(
                  ClickableTextSpan.getNewOpenLinkCallback(url), newText,
                  ClickableTextSpan.getStockStyle()));
            }
            else{
              final isMailTo = newText.contains('@') &&
                  !(newText.contains('https://') || newText.contains('http://'));

              spans.add(ClickableTextSpan.getNewClickableSpan(
                  ClickableTextSpan.getNewOpenLinkCallback(
                      isMailTo ? 'mailto:$newText' : newText.contains('www.') && !newText.contains('http:') ? 'https://$newText' : newText), newText,
                  ClickableTextSpan.getStockStyle()));
            }
          }
          else {
            // Handle URLs
            String url = matches[i];
            spans.add(ClickableTextSpan.getNewClickableSpan(
                ClickableTextSpan.getNewOpenLinkCallback(url), url,
                ClickableTextSpan.getStockStyle()));
          }
        }
      }

      return spans;
    }

    static void setupDaylightSavingsTime(){
      final now = DateTime.now();
      var probableSunday = DateTime(now.year, 3, 31, 0, 0, 0);
      if(probableSunday.weekday == 7){
        daylightSavingsTimeFrom = probableSunday;
      }
      else{
        daylightSavingsTimeFrom = probableSunday.subtract(Duration(days: probableSunday.weekday));
        if(daylightSavingsTimeFrom.hour != 0){
          daylightSavingsTimeFrom = DateTime(daylightSavingsTimeFrom.year, daylightSavingsTimeFrom.month, daylightSavingsTimeFrom.day + 1);
        }
      }

      probableSunday = DateTime(now.year, 10, 31, 0, 0, 0);
      if(probableSunday.weekday == 7){
        daylightSavingsTimeTo = probableSunday;
      }
      else{
        daylightSavingsTimeTo = probableSunday.subtract(Duration(days: probableSunday.weekday));
      }
    }

    static DateTime daylightSavingsTimeFrom = DateTime(DateTime.now().year, 3, 31, 0, 0, 0);
    static DateTime daylightSavingsTimeTo = DateTime(DateTime.now().year, 10, 27, 0, 0, 0);

    static bool isDaylightSavings(DateTime time){
      return (daylightSavingsTimeFrom.microsecondsSinceEpoch < time.microsecondsSinceEpoch && time.microsecondsSinceEpoch < daylightSavingsTimeTo.microsecondsSinceEpoch);
    }
    static Future<AppUpdateHelper?> getAppUpdateHelper() async{
      final url = Uri.parse('https://raw.githubusercontent.com/Bali0531-RC/NHNK/refs/heads/main/appMinimumAllowedVersion.json');
      final response = await _tryGet(url);

      if (response == null || response.statusCode != 200) {
        return null;
      }

      Map<String, dynamic> jsonMap = conv.json.decode(response.body);
      return AppUpdateHelper(minAppVer: jsonMap["latestMinimumAllowedVerBuildNum"], minDisableVer: jsonMap["disableAppMinimumVersion"], updateUrl: jsonMap["updatePageJumper"]);
    }
  }

  class AppUpdateHelper{
    final int? minAppVer;
    final int? minDisableVer;
    final String? updateUrl;
    const AppUpdateHelper({required this.minAppVer, required this.minDisableVer, required this.updateUrl});
  }

  class Language{
    static Future<bool> checkSupportedUserLanguage()async{
      final deviceLang = AppPlatform.localeName.split('_')[0].toLowerCase();
      // check language
      final allLang = await Language.getAllLanguages();
      return Language.getHasLanguageById(allLang, deviceLang);
    }

    static bool getHasLanguageById(List<LangPackMap>? languages, String neededId){
      if(languages == null){
        return false;
      }
      for(var item in languages){
        if(item.langId == neededId){
          return true;
        }
      }
      return false;
    }

    static Future<LanguagePack?> getLanguagePackById(List<LangPackMap>? languages, String neededID)async{
      if(languages == null){
        return null;
      }
      String? langUrl;
      for(var item in languages){
        if(item.langId == neededID){
          langUrl = item.langURL;
          break;
        }
      }
      if(langUrl == null){
        return null;
      }

      final url = Uri.parse(langUrl);
      final response = await _tryGet(url);
      if (response == null || response.statusCode != 200) {
        return null;
      }
      return LanguagePack.fromJson(neededID, response.body, (){}); // auto registers itself, as its downloaded, no need for the callback, def not invalid as it has just been downloaded
    }

    static List<LangPackMap>? _langMapCache;
    static List<LangPackMap> getAllLanguagesWithNative(){
      final nativeList = <LangPackMap>[
        LangPackMap(langName: 'Magyar', langId: 'hu', langURL: '', langFlag: '🇭🇺'),
        LangPackMap(langName: 'English', langId: 'en', langURL: '', langFlag: '🇺🇸/🇬🇧')];

      if(!DataCache.getHasNetwork()){
        return nativeList;
      }
      return nativeList + (_langMapCache == null ? <LangPackMap>[].toList() : _langMapCache!);
    }

    static Future<List<LangPackMap>?> getAllLanguages()async{
      if(_langMapCache != null){
        return _langMapCache;
      }
      final url = Uri.parse('https://raw.githubusercontent.com/Bali0531-RC/NHNK/refs/heads/main/Languages/supportedLanguages.json');
      final response = await _tryGet(url);

      if (response == null || response.statusCode != 200) {
        return null;
      }

      Map<String, dynamic> jsonMap = conv.json.decode(response.body);
      final allLangItems = jsonMap['languagesMap'] as List<dynamic>;
      final List<LangPackMap> langPacksRoot = [];
      for (var item in allLangItems){
        langPacksRoot.add(LangPackMap.fromMap(item));
      }
      _langMapCache = langPacksRoot;
      return langPacksRoot;
    }
  }

  class LangPackMap{
    final String langName;
    final String langFlag;
    final String langId;
    final String langURL;

    const LangPackMap({required this.langName, required this.langId, required this.langURL, required this.langFlag});

    static LangPackMap fromMap(Map<String, dynamic> json){
      return LangPackMap(langName: json['langName'], langId: json['langId'], langURL: json['langURL'], langFlag: json['langFlag']);
    }
  }

  class Coloring{
    static List<ThemePackMap>? _themeMapCache;

    static List<ThemePackMap>? getAllThemesCache(){
      return _themeMapCache;
    }

    static Future<List<ThemePackMap>?> getAllThemes()async{
      if(_themeMapCache != null){
        return _themeMapCache;
      }
      final url = Uri.parse('https://raw.githubusercontent.com/Bali0531-RC/NHNK/refs/heads/main/Themes/supportedThemes.json');
      final response = await _tryGet(url);

      if (response == null || response.statusCode != 200) {
        return null;
      }

      Map<String, dynamic> jsonMap = conv.json.decode(response.body);
      final allThemeItems = jsonMap['themesMap'] as List<dynamic>;
      final List<ThemePackMap> themePacksRoot = [];
      for (var item in allThemeItems){
        themePacksRoot.add(ThemePackMap.fromMap(item));
      }
      _themeMapCache = themePacksRoot;
      return themePacksRoot;
    }

    static Future<AppPalette?> getThemePackById(List<ThemePackMap>? themes, String neededID)async{
      if(themes == null){
        return null;
      }
      String? themeUrl;
      for(var item in themes){
        if(item.themeName == neededID){
          themeUrl = item.themeUrl;
          break;
        }
      }
      if(themeUrl == null){
        return null;
      }

      final url = Uri.parse(themeUrl);
      final response = await _tryGet(url);
      if (response == null || response.statusCode != 200) {
        return null;
      }
      return AppPalette.fromJson(response.body, (){}); // auto registers itself, as its downloaded, no need for the callback, def not invalid as it has just been downloaded
    }
  }

  class ThemePackMap{
    final String themeName;
    final String themeUrl;
    final Color themepackAccent;

    const ThemePackMap({required this.themeName, required this.themeUrl, required this.themepackAccent});

    static ThemePackMap fromMap(Map<String, dynamic> json){
      return ThemePackMap(themeName: json['themeName'], themeUrl: json['themeURL'], themepackAccent: Color(json['themeAccent']));
    }
  }
  
  class NeptunCerts extends HttpOverrides {
    static NeptunCerts? _instance;
    static bool hasValidCertificate = true;

    static NeptunCerts getCerts(){
      if(_instance != null){
        return _instance!;
      }
      return NeptunCerts();
    }

    NeptunCerts(){
      _instance = this;
    }
    @override
    HttpClient createHttpClient(SecurityContext? context) {
      // Certificate validation is left at the platform default on purpose:
      // accepting any certificate here would expose the Neptun password to MITM.
      final client = super.createHttpClient(context);
      client.connectionTimeout = const Duration(seconds: 20);
      return client;
    }
  }