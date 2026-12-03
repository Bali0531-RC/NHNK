# Biztonsági irányelvek / Security Policy

<details open>
<summary><b>Magyar</b></summary>

## Támogatott verziók

Kizárólag a legfrissebb kiadási ágak kapnak biztonsági frissítéseket. Kérjük, mindig frissíts a legújabb verzióra (Google Play-en, GitHub Releases-en vagy az Apple App Store-on keresztül).

| Platform | Verzió | Támogatott | Megjegyzés |
| --- | --- | --- | --- |
| **Android** (`lib/`, `android/`) | `2.1.0+` | Igen | `RSA-OAEP` + `AES-GCM` tárolás (`AndroidKeyStore`), biometrikus zár, automatikus KeyStore önteszt |
| **iOS** (`ios-app/`) | `1.0.0+` | Igen | Hardveres iOS Keychain (`expo-secure-store`), Face ID / Touch ID alkalmazászár (App Store-ban elérhető 2026. nov. 30. óta) |
| **Android** | `< 2.1.0` | Nem | Elavult; frissíts a legújabb `2.1.x` verzióra |

## Biztonsági architektúra

Az NHNK tervezésekor az elsődleges szempont az volt, hogy a hallgatói belépési és tanulmányi adatok soha ne hagyják el a felhasználó saját eszközét és az intézményi Neptun-kiszolgálót:

1. **Köztes szerver nélküli (Zero-Server) kommunikáció és TLS-validáció:**
   - Az alkalmazás közvetlenül az adott egyetem hivatalos HTTPS végpontjával kommunikál. Nem üzemeltetünk proxy-, analitikai vagy közvetítő szervert.
   - A hálózati réteg (`lib/tls_certs.dart`) az operációs rendszer natív tanúsítványtárát használja szigorú, 20 másodperces időkorláttal; érvénytelen vagy önaláírt TLS-tanúsítványokat nem fogad el. Egyetlen kivétel a hiányzó köztes CA-t pótló, az alkalmazásba csomagolt Sectigo OV R36 tanúsítvány (`assets/certs/`) a Semmelweis Neptunhoz.
   - **Intézmény-URL ellenőrzés:** A futásidőben letöltött intézménylista és a kézzel megadott egyedi URL csak akkor fogadható el, ha `https`, valódi DNS-hostnév (nem IP-cím), nincs benne felhasználónév/jelszó és nem szabványos port. Így hamisított lista vagy elgépelés sem irányíthatja át a jelszót máshová.
2. **Hardveres kulcstároló (`AndroidKeyStore` / iOS Keychain):**
   - A jelszó, a munkamenet-tokenek (`JWT`, `sessionCookie`, `deviceCookie`), az `.ics` naptárlink és az opcionális 2FA (TOTP) titkos kulcs a `flutter_secure_storage` v11 segítségével kerül tárolásra:
     - **Androidon:** `RSA/ECB/OAEPWithSHA-256AndMGF1Padding` (`AndroidKeyStore`) által csomagolt `AES/GCM/NoPadding` kulcsok, indításkori integritás-ellenőrzéssel (`MainActivity.java`).
     - **iOS-en:** iOS Keychain hardveres védelemmel.
   - Az Android felhőalapú automatikus biztonsági mentés ki van kapcsolva (`android:allowBackup="false"`, `android:fullBackupContent="false"`), így a titkosított állományok nem kerülnek fel külső felhőtárhelyre.
   - Kijelentkezéskor (`DataCache.fullCleanReset()`) mind a `SharedPreferences`, mind a `FlutterSecureStorage` és az `AndroidKeyStore` kulcsok maradéktalanul törlődnek.
3. **Alapértelmezett biometrikus / PIN alkalmazászár (`lib/biometric_lock.dart`):**
   - Az alkalmazás megnyitáskor alapértelmezetten biometrikus azonosítást (ujjlenyomat, arcfelismerés) vagy a készülék képernyőzárát (`BiometricPrompt` / `KeyguardManager` / `LAContext`) kéri.
   - **Fail-closed működés:** Ha a zár állapota nem ellenőrizhető (pl. hiányzó vagy hibás plugin), az alkalmazás zárva marad, nem nyílik meg ellenőrzés nélkül.
4. **Személyes adatok szűrése a diagnosztikában (PII Redaction):**
   - A fejlesztői diagnosztikai napló (`lib/dev/`) automatikusan kiszűri az önállóan hitelesítő `.ics` URL-eket, tokeneket, sütiket és jelszavakat.
5. **Helyi mentés (`.nhnk`) mint nem megbízható bemenet (`lib/local_backup.dart`):**
   - A mentés nem tartalmaz jelszót, tokent vagy 2FA-kulcsot. Visszaállításkor a fájl nem megbízható bemenetnek számít: csak előre engedélyezett kulcsok kerülnek vissza, értéktartomány-ellenőrzéssel (a bejelentkezési URL-t, felhasználónevet és hasonló kulcsokat egy kézzel készített mentés nem írhatja felül).
   - A témák mérete és száma korlátozott, a mentés mérete legfeljebb 128 MB, a ZH-melléklet útvonalai pedig csak az alkalmazás saját `exams` mappáján belülre mutathatnak.
6. **Biztonságos linkkezelés a levelekben:**
   - A Neptun-üzenetek HTML-tartalmát mások írják, ezért a linkek csak `http(s)` és `mailto` sémát nyithatnak meg (`intent:`, `tel:`, `sms:`, `market:` stb. nem). Ha a látható szöveg és a valódi cél eltér, az app megerősítést kér.
7. **Biztonságos alkalmazásfrissítés (csak `github` flavor):**
   - A frissítő kizárólag a `Bali0531-RC/NHNK` kiadásainak `github.com/.../releases/download/` címéről tölt le, időkorlátokkal. Ha a kiadás tartalmaz `SHA256SUMS.txt` fájlt, a letöltött APK SHA-256 ellenőrzőösszegét az app telepítés előtt ellenőrzi, eltérés esetén nem telepít. Az Android emellett eleve elutasítja a más kulccsal aláírt APK-t.
8. **Kiadási integritás és jogosultság-ellenőrzés (CI/CD):**
   - A `.github/workflows/release.yml` minden kiadásnál ellenőrzi a kiadási aláírást, és garantálja, hogy a Google Play (`playstore`) build nem tartalmazza a `REQUEST_INSTALL_PACKAGES` vagy más felesleges jogosultságokat (`READ_MEDIA_*`, `FOREGROUND_SERVICE`).
   - A Gradle megtagadja a kiadási build készítését kiadási aláírókulcs nélkül (véletlen debug-aláírású kiadás ellen); a CI-ban használt GitHub Actions lépések teljes commit SHA-ra vannak rögzítve (supply chain védelem), és a kiadás `SHA256SUMS.txt` fájlt is tartalmaz.

## Sérülékenység bejelentése (Responsible Disclosure)

Ha biztonsági hibát vagy sérülékenységet találsz az alkalmazásban vagy a weboldalon:

- **Kérjük, NE nyiss nyilvános GitHub Issue-t** a sérülékenység részleteivel!
- Jelentsd privátban a [**GitHub Security Advisories**](https://github.com/Bali0531-RC/NHNK/security/advisories/new) felületen, vagy írj közvetlenül az **`admin@nhnk.hu`** (vagy `contact@nhnk.hu`) e-mail címre.
- A bejelentéshez mellékeld az érintett verziót, a reprodukálás lépéseit és (ha releváns) a javasolt javítást. **Soha ne küldj valódi Neptun belépési adatokat vagy személyes tanulmányi adatokat!**
- A bejelentésekre 72 órán belül válaszolunk, és a javítás kiadása után (kérésre) feltüntetjük a nevedet a kiadási jegyzetben.

</details>

<details>
<summary><b>English</b></summary>

## Supported Versions

Only the latest release branches receive security updates. Please keep your installation up to date via Google Play, GitHub Releases, or the Apple App Store.

| Platform | Version | Supported | Notes |
| --- | --- | --- | --- |
| **Android** (`lib/`, `android/`) | `2.1.0+` | Yes | `RSA-OAEP` + `AES-GCM` storage (`AndroidKeyStore`), default biometric lock, startup KeyStore self-test |
| **iOS** (`ios-app/`) | `1.0.0+` | Yes | Hardware-backed iOS Keychain (`expo-secure-store`), Face ID / Touch ID app lock (available on the App Store since Nov 30, 2026) |
| **Android** | `< 2.1.0` | No | End of life; please upgrade to the latest `2.1.x` release |

## Security Architecture

NHNK is designed so that student credentials and academic records never leave the user's device and their institution's official Neptun server:

1. **Zero-Server Direct TLS Communication:**
   - The client connects directly to the institution's HTTPS Neptun server. There is no middleman proxy, analytics backend, or telemetry collector.
   - Network requests (`lib/tls_certs.dart`) enforce platform TLS certificate validation with a 20-second timeout; invalid or self-signed certificates are rejected. The only addition is a bundled Sectigo OV R36 intermediate CA (`assets/certs/`) that fills in a missing chain link for Semmelweis Neptun.
   - **Institute URL validation:** The institute list is downloaded at runtime and a custom URL can be typed by hand, so an address is only accepted if it is `https`, names a real DNS host (not an IP), carries no credentials and uses no unusual port. A tampered list or a typo cannot redirect your password elsewhere.
2. **Hardware-Backed Credential Storage (`AndroidKeyStore` / iOS Keychain):**
   - Passwords, session tokens (`JWT`, `sessionCookie`, `deviceCookie`), `.ics` calendar export URLs, and optional 2FA (TOTP) secrets are stored via `flutter_secure_storage` v11:
     - **Android:** `AES/GCM/NoPadding` keys wrapped with `RSA/ECB/OAEPWithSHA-256AndMGF1Padding` in `AndroidKeyStore`, verified on startup (`MainActivity.java`).
     - **iOS:** Hardware-backed iOS Keychain.
   - Android cloud auto-backup is disabled (`android:allowBackup="false"`, `android:fullBackupContent="false"`) so encrypted storage files are never uploaded to cloud backups.
   - Logging out (`DataCache.fullCleanReset()`) wipes `SharedPreferences`, `FlutterSecureStorage`, and `AndroidKeyStore` aliases completely.
3. **Default Biometric / Device Credential Lock (`lib/biometric_lock.dart`):**
   - Prompts for fingerprint, face unlock, or device screen lock (`BiometricPrompt` / `KeyguardManager` / `LAContext`) by default on app launch.
   - **Fail-closed:** If the lock state cannot be verified (e.g. a missing or broken plugin), the app stays locked instead of opening unchecked.
4. **PII Redaction in Diagnostics:**
   - Optional on-device diagnostic logs (`lib/dev/`) automatically redact self-authenticating `.ics` URLs, tokens, cookies, and credentials.
5. **Local Backups (`.nhnk`) as Untrusted Input (`lib/local_backup.dart`):**
   - Backups never contain passwords, tokens or 2FA secrets. On restore the file is treated as untrusted: only allowlisted keys are written, with range checks (a crafted backup cannot overwrite the login URL, username or similar keys).
   - Theme size and count are capped, backup size is limited to 128 MB, and exam attachment paths must resolve inside the app's own `exams` directory.
6. **Safe Link Handling in Mail:**
   - Neptun message HTML is written by other people, so links may only open `http(s)` and `mailto` (not `intent:`, `tel:`, `sms:`, `market:`, etc.). If the visible text and the real target differ, the app asks for confirmation.
7. **Safe App Updates (`github` flavor only):**
   - The updater only downloads from `github.com/.../releases/download/` of the `Bali0531-RC/NHNK` repository, with timeouts. If the release ships a `SHA256SUMS.txt`, the APK's SHA-256 is verified before install and a mismatch aborts the update. Android additionally rejects any APK signed with a different key.
8. **Release Integrity & Permission Verification (CI/CD):**
   - `.github/workflows/release.yml` verifies release signing certificates and ensures the `playstore` flavor strips `REQUEST_INSTALL_PACKAGES`, `READ_MEDIA_*`, and `FOREGROUND_SERVICE` permissions on every release.
   - Gradle refuses to build a release without a release signing key (no accidental debug-signed releases), GitHub Actions used in CI are pinned to full commit SHAs (supply-chain protection), and each release publishes a `SHA256SUMS.txt`.

## Reporting a Vulnerability

If you discover a security vulnerability in the NHNK app or website:

- **Please do NOT open a public GitHub Issue** with exploit details.
- Report it privately via [**GitHub Security Advisories**](https://github.com/Bali0531-RC/NHNK/security/advisories/new) or email **`admin@nhnk.hu`** (or `contact@nhnk.hu`).
- Include the affected version and reproduction steps. **Never include real Neptun credentials or personal student records.**
- Reports are acknowledged within 72 hours, and credit is given in the release notes upon disclosure if desired.

</details>
