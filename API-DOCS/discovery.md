# How endpoint compatibility is documented

The route inventory in [endpoints.md](endpoints.md) reflects read-only routes observed in a user's own authenticated browser session on the modern Neptun web client for client-side interoperability.

## Safety and privacy rules

- **Never record personal response bodies or query strings.** Responses contain grades, messages, financial records, and personal details, and query strings can carry identifiers. Only endpoint paths, HTTP methods, status codes, and field shapes matter.
- **Never trigger state-changing or submission controls.** Actions such as course registration, exam signup, semester registration, module/specialisation selection, dorm/student-card applications, or requests (*jelentkezés, igénylés, felvétel, regisztráció, kérelem, választás*) are strictly out of scope.
- **Always log out afterwards** when reviewing a session in developer tools so tokens do not remain active unnecessarily.

## Inspecting JSON shapes safely

Use `tool/json_shape.py` to inspect JSON field paths and types without printing personal values:

    curl -s '<url>' -H 'Authorization: Bearer <token>' | python3 tool/json_shape.py

It prints field paths and types (such as `$.data.requiredCredit  int`) instead of values, and surfaces standard `{"message": "..."}` error envelopes.

## Adding an endpoint to NHNK

1. Confirm the response shape safely and document nullable or missing fields in [schemas.md](schemas.md).
2. Add the path constant on `ModernApi` in `lib/API/api_coms.dart` (or `NeptunModernClient` for newer extras routes).
3. Route requests through `ModernApi.fetchData` / `NeptunModernClient` so per-institution capability caching, legacy fallback, and demo mode behave consistently.
4. **Keep a graceful fallback.** Institutions run varying Neptun versions, so a `404` / `null` response must degrade cleanly rather than surface as an app error.
5. Add unit tests verifying behavior when endpoints return empty or null payloads (see `test/modern_api_test.dart` and `test/neptun_extras_test.dart`).
