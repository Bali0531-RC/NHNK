# ELTE authentication flow (Q-tér / "Pótlap" + OuterLogin)

ELTE does **not** use the standard Neptun `POST /api/Account/Authenticate` login. Users sign in on a separate ASP.NET Core MVC portal (`https://neptun.elte.hu`, a.k.a. Pótlap / Q-tér) with Neptun code + password + TOTP, and the portal then hands the browser over to the Angular student web (`hallgatoN.neptun.elte.hu`) with a one-time `guid`. The student web exchanges that guid for the normal Neptun JWT via `Account/OuterLogin`.

After the exchange everything is the regular modern Neptun API (see [endpoints.md](endpoints.md)), so only the **login** differs.

Reference implementation (Android/Flutter): `lib/API/elte_outer_login.dart`, wired in through `lib/API/api_coms.dart` (`_tryElteLogin`, `submitTwoFactorCode`). Tests: `test/elte_outer_login_test.dart`. Context: GitHub issue #1.

> Status legend: **[verified]** = observed on the live site without credentials (login page, failed login, OuterLogin with a bogus guid, Angular bundle source). **[HAR]** = observed in real browser captures (Dec 2026): one for the portal login with 2FA (steps 1–3, post-login page), one for the hand-over and student web (steps 4–5). **[reported]** = from a real user's screenshots/HTML in issue #1. **[inferred]** = not yet observed; the parser is written defensively around it.

## When to use this flow

Use it when the institute URL host is exactly `neptun.elte.hu` or ends with `.neptun.elte.hu`, and the institute is not an old `.aspx` one. Everything else keeps using `Authenticate`.

```
isElteUrl(url) = host == "neptun.elte.hu" || host.endsWith(".neptun.elte.hu")
```

## Flow overview

```
 1. GET  https://neptun.elte.hu/Account/Login            -> login form + antiforgery cookie/token
 2. POST https://neptun.elte.hu/Account/Login            -> bad creds: 200 + error HTML
        (LoginName, Password, ReturnUrl, __RequestVerificationToken)
                                                          good creds: 302 -> /Account/Login2FA?NeptunCode=<code>&Key=<key>   [HAR]
 2b. GET https://neptun.elte.hu/Account/Login2FA?...      -> 200, TOTP form                                                   [HAR]
 3. POST https://neptun.elte.hu/Account/Login2FA         -> 9 hidden/visible fields incl. TOTPCode
                                                          wrong code: 2FA page again + error
                                                          good code: 302 -> / (portal home)                                    [HAR]
 4. GET  https://neptun.elte.hu/ToNeptunWeb/ToNeptunHWeb -> 200, page with the hand-over form                             [inferred, see 4]
    POST https://neptun.elte.hu/ToNeptunWeb/ToNeptunHWeb -> 302 -> https://hallgato1.neptun.elte.hu/outerlogin?GUID=<GUID>&languageid=<id>   [HAR]
        (NeptunWebType=HWeb, NeptunWebIndex=<empty>, __RequestVerificationToken)
 5. POST https://hallgatoN.neptun.elte.hu/api/Account/OuterLogin   {"guid": "<GUID>", "lcid": 1038}
                                                         -> {"data": {"accessToken": "...", "sessionTimeoutInMinutes": N, ...}}
 6. Store accessToken + the resolved hallgatoN base URL; continue as a normal modern-API session.
```

Steps 1–3 happen on `neptun.elte.hu` with a cookie session; steps 4–5 consume the cookie session once to obtain the guid. After step 5 the portal cookies are no longer needed.

## Step details

### 1. `GET /Account/Login` [verified]

Response 200 HTML. Cookies set: `.Potlap.Antiforgery` (httponly, `SameSite=Strict`), `.Potlap.Session`, and a deleted `.AspNetCore.Mvc.CookieTempDataProvider` (`expires=1970`).

The page contains **three** forms; only the third is the login form:

| Form action | Purpose | Ignore |
|---|---|---|
| `/Home/SetLanguage` | language switch | yes |
| `/Home/SetTheme` | theme switch | yes |
| `/Account/Login` | login | **use** |

Login form fields:

| Field | Type | Notes |
|---|---|---|
| `LoginName` | text | max 16 chars, regex `^[a-zA-Z][a-zA-Z0-9._]{1,13}$` |
| `Password` | password | max 255 |
| `ReturnUrl` | hidden | empty |
| `__RequestVerificationToken` | hidden | antiforgery, must be echoed. Each form has its own copy; take the one **inside the login form** |

Identify the login form by "has inputs named `LoginName` and `Password`" (case-insensitive), not by position. Always send **all hidden fields found in the form** plus the two credentials, rather than hard-coding the field list.

### 2. `POST /Account/Login` [verified for failure, HAR for success]

`application/x-www-form-urlencoded`.

- **Wrong credentials:** HTTP 200, the same login form is rendered again, and the markup contains
  `<div class="text-danger validation-summary-errors"><ul><li>Hibás azonosító vagy jelszó. Próbálja újra!</li>`.
  Detect failure by "response again contains a login form", and show the text of `.validation-summary-errors` / `.alert-danger` / `.field-validation-error` if present.
- **Correct credentials [HAR]:** the server answers **302** with a *relative* `Location: /Account/Login2FA?NeptunCode=<neptun code>&Key=<opaque key>` (no body that matters). The `Key` is a per-attempt token that is also echoed in the 2FA form's hidden fields, so treat it like a secret and never log the URL. Follow the redirect (GET, with cookies) and remember the **final URL** of the 2FA page: relative form actions resolve against it.
- Fixed form fields on the login POST [HAR]: `LoginName`, `Password`, `ReturnUrl` (empty), `__RequestVerificationToken`. The login form also has an unnamed `<input type="submit" value="Belépés">`, which is **not** sent.
- Still detect the 2FA page structurally (below) instead of relying on the exact path, in case the portal changes it.

### 3. 2FA page `/Account/Login2FA` [HAR]

Screenshot shows: heading "Belépés", a field labelled "TOTP kód", a "Belépés" submit button, a link "Új TOTP párosítás", and an alternative **E-mail** button (a separate form that sends a one-time code by mail).

Parsing rules (as implemented in `ElteHtmlParser.findTwoFactorForm`):

1. Consider every `<form>`; skip actions containing `setlanguage`, `settheme`, `logout`.
2. Collect visible inputs: `type` in `text | number | tel | password` (default `text`) that have a `name`.
3. The form with a visible input is the TOTP form. Pick the code field as the first input whose name matches `/totp|code|token|otp|pin/i`, otherwise the only visible input.
4. The e-mail fallback form has only hidden inputs, so it is naturally skipped.
5. Submit: all hidden fields of that form (antiforgery token, any `RememberDevice`-style flags) + `<codeField> = <6 digit code>` as form-urlencoded, to the form `action` resolved against the 2FA page URL.

Real form, from the HAR (all hidden fields are echoed back unchanged; only `TOTPCode` is typed by the user):

| Field | Type | Value / notes |
|---|---|---|
| `Phase` | hidden | `RequestTOTP` |
| `Rendered` | hidden | opaque server value, echo as is |
| `NeptunCode` | hidden | the user's Neptun code |
| `Key` | hidden | opaque per-attempt key (same one as in the page URL) |
| `ReturnUrl` | hidden | empty |
| `HasTOTP` / `HasEmail` | hidden | `True` / `True` |
| `CodePrefix` | hidden | empty |
| `TOTPCode` | text | the visible code field: `maxlength=6`, `pattern=\d{6}`, digits only |
| `__RequestVerificationToken` | hidden | antiforgery; **changes** on every render of the page |

The request is `application/x-www-form-urlencoded`, `POST https://neptun.elte.hu/Account/Login2FA`. The page also contains two **named submit buttons that must not be sent**: `GetTOTPPairing=true` ("Új TOTP párosítás", starts re-pairing) and `GetEmail=true` ("E-mail", sends an emergency code by mail). They are `<button>`s, not `<input>`s, so the parser naturally ignores them; a client that serialises the whole form (like a browser) must leave them out. The code field name is still detected by pattern (`TOTPCode` matches `totp|code`), not hard-coded.

Outcomes of the 2FA POST:

- **Wrong/expired code:** the 2FA page is rendered again (200) with a validation error. Keep the *new* form (its antiforgery token changes) and let the user retry.
- **Success [HAR]:** 302 with `Location: /` to the portal home (announcements, "Hirdetések"), then `GET /` returns 200 with the navbar below.

Post-login navbar [HAR] (also contains a help menu with `/oktig/hweb-new` "Új hallgatói web", an Atlassian docs link and `/oktig/oweb` pages, which must **not** be picked; plus a "Q-tér" link to `/Qter`):

```html
<a class="nav-link" href="/">Hirdetések</a>
<a class="nav-link" href="/ToNeptunWeb/ToNeptunHWeb">Hallgatói web</a>
```

**Auto-2FA:** if the user stored a TOTP secret (same secret the app already uses for standard Neptun 2FA), generate the code locally and submit it immediately, so login stays single-tap. If the automatic code is rejected, fall back to asking the user (the pending session is kept).

### 4. Getting the guid [POST + redirect: HAR]

On the post-login page the navbar contains (from a real session, issue #1):

```html
<div class="navbar-nav align-items-center">
   <a class="nav-link" href="/">Hirdetések</a>
   <a class="nav-link" href="/ToNeptunWeb/ToNeptunHWeb">Hallgatói web</a>
</div>
```

**The hand-over is a POST [HAR].** The browser sends `POST /ToNeptunWeb/ToNeptunHWeb` (`application/x-www-form-urlencoded`, `Origin: https://neptun.elte.hu`, `Referer: https://neptun.elte.hu/ToNeptunWeb/ToNeptunHWeb`, portal cookies) with the fields `NeptunWebType=HWeb`, `NeptunWebIndex=` (empty) and `__RequestVerificationToken`. The answer is an empty-bodied `302` with `Location: https://hallgato1.neptun.elte.hu/outerlogin?GUID=<36-char guid>&languageid=<id>`. Note the query key is upper-case **`GUID`**. The navbar link is a plain `GET` of the same URL, and since the `Referer` of the POST is that URL, the GET evidently returns a page holding this form. That page is **not** in either capture, so the exact markup is unobserved; the Android code finds the form by its `NeptunWebType` hidden field (or an action containing `ToNeptunHWeb`) and always sends `NeptunWebType=HWeb`, `NeptunWebIndex=''` plus every hidden field it finds. A client that only does the GET will not get the guid.

`/ToNeptunWeb/ToNeptunHWeb` is a **load-balancer endpoint**: it redirects to one of `hallgato2` … `hallgato5` (hosts `hallgato1`–`hallgato4` currently resolve; the Android code accepts any `*.neptun.elte.hu`). The redirect `Location` carries the guid as a query parameter (`GUID` observed; `guid` also accepted), matching the Angular route `/outerlogin?guid=…`. The HAR landed on `hallgato1`; other `hallgatoN` hosts are still possible.

Algorithm used on Android (be tolerant, any of these may be how it turns out). Step 3 now ends with POSTing the hand-over form whenever the page (portal home, or the GET of `ToNeptunHWeb`) carries one:

1. If any redirect `Location` in steps 2–3 already points at `*.neptun.elte.hu` with a `guid` param, use it.
2. Otherwise scan the page for a guid URL: `<meta http-equiv=refresh>`, `window.location = "…"`, or any `<a href>` that is a `*.neptun.elte.hu` URL with a `guid`.
3. Otherwise find the "Hallgatói web" anchor and GET it **with the portal cookies**. Anchor matching: the trimmed link text must be **exactly** `Hallgatói web` / `Student web` (case-insensitive). Do not use substring matching: the help menu contains "Neptun hallgatói web dokumentáció" linking to `campuscodeworks.atlassian.net`, and `/oktig/hweb*` help pages. Also skip `.pdf`, `/oktig/`, `oweb`, `oktatoi`, and any absolute href that is not an ELTE Neptun host.
4. Follow redirects; the first hop whose target is `*.neptun.elte.hu` with a `guid` query yields `(baseUrl = scheme://host, guid)`. **Stop there. Do not load that page.**

### 5. `POST {hallgatoN}/api/Account/OuterLogin` [HAR + verified]

```http
POST https://hallgato5.neptun.elte.hu/api/Account/OuterLogin
Content-Type: application/json

{"guid":"<GUID>","lcid":1038}
```

`lcid` 1038 = Hungarian (the SPA sends the user's selected language LCID; 1033 = English).

Success: HTTP 200

```json
{ "data": { "accessToken": "<JWT>", "sessionTimeoutInMinutes": 0 }, "notification": [] }
```

Real response shape [HAR]: `data` = `{ userName, accessToken, isCaptchaRequired, isTwoFactorRequired, sessionTimeoutInMinutes }` (`false`/`false` on a normal ELTE login), `notification: []`. The request has no `Authorization` header; the SPA also sends `X-Return-Url` on API calls, which is not needed. The Android code also tolerates a top-level `accessToken`. The response also sets the usual refresh cookie (`sess-guid=…`), which `Account/GetNewTokens` later needs, exactly as with standard Neptun logins. Persist it with the same cookie handling the iOS app already uses after `Authenticate`.

Failure (bogus guid, verified): the server answered **HTTP 302** with a JSON body

```json
{"data":"https://neptun.elte.hu/Account/LogoutFromNeptun","notification":[]}
```

The browser SPA expects `401` with the same body shape (`data` = logout URL). Treat any response without `data.accessToken` as failure; `data` being a *string* means "guid invalid/expired", so restart the login from step 1. Do not follow that redirect.

The guid is one-time; if the exchange fails, fetch a new one by repeating step 4 (or the whole flow if the portal session expired).

### 6. After login

- Store `accessToken` and **the resolved `hallgatoN` base URL** as the institute URL for all later API calls (it can differ per login because of the load balancer).
- Mark the session as modern API (`Account/GetNewTokens`, `/api/...` routes as in [endpoints.md](endpoints.md)).
- Token refresh/re-login: `GetNewTokens` keeps working through the `sess-guid` cookie. When the session is truly gone, re-run the **whole ELTE flow** (steps 1–5), not `Authenticate`. With a stored password and TOTP secret that is silent.

## State machine

```
start ──► GET login ──► login form? ──no──► 2FA form? ──yes──► [2FA]
              │                  │                │ no
              │                  │                └──► find "Hallgatói web" ──► guid ──► OuterLogin
              │ guid redirect    │
              │ (already signed) │ yes
              ▼                  ▼
          OuterLogin      POST creds ──► login form again? ──► FAILED(message)
                                │ guid in redirect/HTML? ──► OuterLogin
                                │ 2FA form?              ──► [2FA]
                                └ else                    ──► find "Hallgatói web" ──► guid ──► OuterLogin

[2FA]: have stored TOTP secret? ──► submit generated code ──ok──► ... ──► OuterLogin
                         │ no / rejected
                         └──► return TWO_FACTOR_REQUIRED with the pending session
                                (cookies + parsed 2FA form + 2FA page URL)
                              user enters code ──► POST 2FA form ──► same post-2FA handling
                              2FA page again ──► FAILED(message) + NEW pending session
```

Outcome enum used by the Android code: `ok | twoFactorRequired | failed | networkError`. Keep the pending session in memory only (never persist cookies or antiforgery tokens).

## HTTP client requirements (important for iOS / React Native)

1. **Cookie handling.** Steps 1–4 need a cookie jar. The Android code uses its own in-memory jar because `package:http` hands over `Set-Cookie` as one comma-joined string; if you build your own jar, do not split on every comma (cookie `expires=Thu, 01 Jan 1970 …` contains one). Deleted cookies have `expires` in 1970 or `Max-Age<=0` or an empty value. The portal cookies are `HttpOnly`, so the cookie jar must be on the native side or manual.
   - If you rely on the system cookie store (`NSHTTPCookieStorage`, which React Native `fetch` uses), **clear all cookies for `neptun.elte.hu` before step 1** so a stale session from a previous login or account cannot leak in. Because system cookies are domain-scoped, this also gives you the "never send portal cookies off ELTE hosts" rule for free. A manual jar must enforce it itself.
2. **Redirects.** React Native `fetch` on iOS follows redirects automatically and `redirect: 'manual'` is not honored. That is fine here: you only need the **final URL** (`response.url`) of step 4. The guid comes from the **POST** to `ToNeptunHWeb` (step 4): with automatic redirects, that POST ends on `https://hallgatoN.neptun.elte.hu/outerlogin?GUID=<GUID>&languageid=…` (the SPA shell, plain HTML, no JS executed by `fetch`, so the guid is **not consumed**). Read the guid from `response.url` (key `GUID`, match case-insensitively), then call `OuterLogin` yourself. A bare GET of `ToNeptunHWeb` does not get you there. If the final URL carries no guid, fall back to scanning the body (step 4.2). For steps 2–3, if automatic following hides a needed intermediate redirect, use `response.url` as the base for resolving the next form `action`.
   - If you need manual redirect control (e.g. to cap hops or inspect `Location`), use a native `URLSession` delegate (`willPerformHTTPRedirection`) via an Expo module.
3. **Security rules (mirrors commit `001fd58`):**
   - Only talk to `https://` hosts that pass `isElteUrl`. Abort (treat as network error) on any redirect that leaves ELTE Neptun hosts or downgrades to http.
   - Never send portal cookies to a non-ELTE host, and never follow a link whose absolute href is non-ELTE.
   - Max 10 redirect hops.
   - Request timeout 20 s.
   - Do not log passwords, TOTP codes, antiforgery tokens, cookies, guids or JWTs.
4. **Headers.** Android sends `User-Agent: NHNK/2.1` and an HTML `Accept`. Nothing else is required. The OuterLogin call is plain JSON with `Content-Type: application/json`, no `Authorization`.
5. **Form encoding.** `application/x-www-form-urlencoded`, UTF-8; usernames/passwords must be percent-encoded (use `URLSearchParams` or equivalent, not string concatenation).

## Mapping onto `ios-app/src/neptun/api.ts`

- In `login()` route ELTE before `authenticateModern(...)`: `if (isElteUrl(baseUrl)) return authenticateElte(...)`. It must return the same `LoginOutcome` kinds the screen already understands (`ok`, `twoFactor`, failure, network).
- `submitTwoFactorCode(...)` needs an ELTE branch that submits the **pending portal session's** 2FA form (it cannot repeat `Authenticate` with a `token` field). If there is no pending session (app restarted), restart the flow and either auto-2FA or ask for the code again.
- `reauthenticate()` must call the ELTE flow too when the stored institute URL is an ELTE one.
- Reuse `generateTotp` / `Store.getTotpSecret` for auto-2FA.
- After success persist the **resolved `hallgatoN` URL** where `baseUrl` is stored today, plus the refresh cookie from the OuterLogin response.
- Error text: show the portal's validation message (Hungarian, from the page) if present; otherwise the existing generic "wrong Neptun code or password".

## Test fixtures

The Android tests contain ready-made fake HTML for the login page, error page, 2FA page and post-login nav, plus mocked redirect chains for: interactive 2FA, silent auto-2FA with a fixed-time TOTP, retry after a wrong code, the real post-login nav (`/ToNeptunWeb/ToNeptunHWeb` → `hallgato5` guid), and "cookies never reach a non-ELTE host". Port those scenarios 1:1 (see `test/elte_outer_login_test.dart`).

The last two tests use markup copied verbatim from the HAR (placeholders for tokens/keys): the real login form, the real `Login2FA` form, the real navbar, and the exact redirect chain `POST /Account/Login` → `302 /Account/Login2FA?NeptunCode=…&Key=…` → `POST /Account/Login2FA` (nine fields, no `GetEmail`/`GetTOTPPairing`) → `302 /` → `/ToNeptunWeb/ToNeptunHWeb` → `hallgatoN` guid → `OuterLogin`. The `ToNeptunHWeb` → guid hop and `OuterLogin` are mocked, as they are not in the capture.

## Still unverified (needs a real ELTE account)

Verified by the Dec 2026 HARs (no longer open): 2FA URL and field names, `302 /` after a correct code, the `ToNeptunHWeb` POST and its redirect to `hallgato1…?GUID=`, and the `OuterLogin` request/response shape.

Still open (Chrome removes cookies from exports, so no cookie names were captured either):

- The markup of the **GET** `/ToNeptunWeb/ToNeptunHWeb` page (form is inferred from the POST; it may auto-submit via JS).
- The refresh cookie (`sess-guid`?) set by `OuterLogin`, and `Account/GetNewTokens` behaviour for ELTE.
- Whether hosts other than `hallgato1` appear (load balancing), guid lifetime and single-use.
- What a **wrong** TOTP code looks like (2FA page re-rendered with HTTP 200 vs. redirect) and its validation-message markup.
- Accounts without 2FA, and "Új TOTP párosítás" (pairing), which is intentionally not automated.

To close the first item, capture the `GET /ToNeptunWeb/ToNeptunHWeb` response (click "Hallgatói web" with **Preserve log** on, from the portal home) and, if possible, a `GetNewTokens` call later in the same session. Redact guids, JWTs and credentials before sharing.

## Safety and privacy

Follow the rules in [discovery.md](discovery.md): record only paths, methods, status codes and field shapes, never personal data, tokens, cookies or guids; do not trigger state-changing actions; log out of the portal and the student web afterwards.
