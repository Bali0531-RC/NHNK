package hu.bali0531.nhnk.app;

import android.Manifest;
import android.app.Activity;
import android.app.KeyguardManager;
import android.app.NotificationManager;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.hardware.biometrics.BiometricManager;
import android.hardware.biometrics.BiometricPrompt;
import android.net.Uri;
import android.os.Build;
import android.os.CancellationSignal;
import android.os.PersistableBundle;
import android.os.PowerManager;
import android.provider.Settings;
import android.util.Base64;

import androidx.annotation.NonNull;

import java.nio.charset.StandardCharsets;
import java.security.Key;
import java.security.KeyStore;
import java.security.spec.MGF1ParameterSpec;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.OAEPParameterSpec;
import javax.crypto.spec.PSource;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterActivity {
    private static final String CHANNEL = "hu.bali0531.nhnk/power";
    private static final String BIOMETRIC_CHANNEL = "hu.bali0531.nhnk/biometrics";
    private static final String CLASS_SILENCE_CHANNEL = "hu.bali0531.nhnk/class_silence";
    private static final String CALENDAR_SYNC_CHANNEL = "hu.bali0531.nhnk/calendar_sync";
    private static final int REQ_CONFIRM_CREDENTIAL = 4102;
    private static final int REQ_CALENDAR_PERMS = 4103;

    private MethodChannel.Result pendingAuthResult;
    private MethodChannel.Result pendingCalendarPermissionResult;

    /**
     * Vendor "protected apps" screens. These sit outside Android's own battery
     * optimisation list, so being exempt there does not satisfy them. Ordered most
     * to least specific per vendor; the manifest <queries> block must list every
     * package named here or package visibility hides them on Android 11+.
     */
    private static final String[][] OEM_SCREENS = {
            // Honor split from Huawei and renamed the package, so this must come first:
            // an Honor device carries no com.huawei.systemmanager at all.
            {"com.hihonor.systemmanager", "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity"},
            {"com.hihonor.systemmanager", "com.hihonor.systemmanager.appcontrol.activity.StartupAppControlActivity"},
            // Huawei
            {"com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"},
            {"com.huawei.systemmanager", "com.huawei.systemmanager.appcontrol.activity.StartupAppControlActivity"},
            {"com.huawei.systemmanager", "com.huawei.systemmanager.optimize.process.ProtectActivity"},
            // Xiaomi
            {"com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"},
            {"com.miui.powerkeeper", "com.miui.powerkeeper.ui.HiddenAppsConfigActivity"},
            // Oppo
            {"com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"},
            {"com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"},
            {"com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity"},
            // Vivo
            {"com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"},
            {"com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity"},
            // OnePlus
            {"com.oneplus.security", "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity"},
            // Samsung
            {"com.samsung.android.lool", "com.samsung.android.sm.ui.battery.BatteryActivity"},
            // Asus
            {"com.asus.mobilemanager", "com.asus.mobilemanager.autostart.AutoStartActivity"},
    };

    /** With the app lock on, the recents screen must not keep a picture of what it guards. */
    @Override
    protected void onPause() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            SharedPreferences prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
            boolean locked = prefs.getLong("flutter.SETTING_BiometricLock", 1) != 0 && isDeviceSecure();
            setRecentsScreenshotEnabled(!locked);
        }
        super.onPause();
    }

    /** Keeps 2FA keys and codes out of the clipboard preview and keyboard history. */
    private void copySensitive(String text) {
        ClipData clip = ClipData.newPlainText("NHNK", text == null ? "" : text);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            PersistableBundle extras = new PersistableBundle();
            extras.putBoolean("android.content.extra.IS_SENSITIVE", true);
            clip.getDescription().setExtras(extras);
        }
        ((ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE)).setPrimaryClip(clip);
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);

        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    switch (call.method) {
                        case "isIgnoringBatteryOptimizations":
                            result.success(isIgnoringBatteryOptimizations());
                            break;
                        case "openBatteryOptimizationSettings":
                            result.success(openBatteryOptimizationSettings());
                            break;
                        case "hasOemBackgroundSettings":
                            result.success(resolveOemScreen() != null);
                            break;
                        case "openOemBackgroundSettings":
                            result.success(openOemBackgroundSettings());
                            break;
                        default:
                            result.notImplemented();
                    }
                });

        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), BIOMETRIC_CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    switch (call.method) {
                        case "isDeviceSupported":
                            result.success(isDeviceSecure());
                            break;
                        case "authenticate":
                            String title = call.argument("title");
                            String subtitle = call.argument("subtitle");
                            authenticateUser(
                                    title != null ? title : "NHNK",
                                    subtitle != null ? subtitle : "",
                                    result
                            );
                            break;
                        case "copySensitive":
                            copySensitive(call.argument("text"));
                            result.success(true);
                            break;
                        case "readLegacySecureStorage":
                            result.success(readLegacyV9SecureStorage());
                            break;
                        case "clearLegacySecureStorage":
                            clearLegacyV9SecureStorageKey();
                            result.success(true);
                            break;
                        case "hardResetSecureStorage":
                            hardResetSecureStorage();
                            result.success(true);
                            break;
                        default:
                            result.notImplemented();
                    }
                });

        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), CLASS_SILENCE_CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    switch (call.method) {
                        case "hasPolicyAccess":
                            result.success(ClassSilenceReceiver.hasNotificationPolicyAccess(this));
                            break;
                        case "openPolicyAccessSettings":
                            try {
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                    Intent intent = new Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS);
                                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                                    startActivity(intent);
                                    result.success(true);
                                } else {
                                    result.success(false);
                                }
                            } catch (Exception ignored) {
                                result.success(false);
                            }
                            break;
                        case "scheduleWindows": {
                            @SuppressWarnings("unchecked")
                            List<Map<String, Object>> windows = call.argument("windows");
                            String mode = call.argument("mode");
                            ClassSilenceReceiver.scheduleWindows(
                                    getApplicationContext(),
                                    windows,
                                    mode != null ? mode : "vibrate"
                            );
                            result.success(true);
                            break;
                        }
                        case "cancelAll": {
                            Boolean restore = call.argument("restore");
                            ClassSilenceReceiver.cancelAll(
                                    getApplicationContext(),
                                    restore == null || restore
                            );
                            result.success(true);
                            break;
                        }
                        case "isCurrentlySilenced":
                            result.success(ClassSilenceReceiver.isCurrentlySilenced(getApplicationContext()));
                            break;
                        default:
                            result.notImplemented();
                    }
                });

        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), CALENDAR_SYNC_CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    switch (call.method) {
                        case "hasPermission":
                            result.success(CalendarSyncManager.hasPermission(this));
                            break;
                        case "requestPermission":
                            if (CalendarSyncManager.hasPermission(this)) {
                                result.success(true);
                                break;
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                if (pendingCalendarPermissionResult != null) {
                                    result.error("IN_PROGRESS", "Calendar permission request already in progress", null);
                                    break;
                                }
                                pendingCalendarPermissionResult = result;
                                requestPermissions(
                                        new String[]{Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR},
                                        REQ_CALENDAR_PERMS
                                );
                            } else {
                                result.success(true);
                            }
                            break;
                        case "syncEvents": {
                            String displayName = call.argument("displayName");
                            Number startObj = call.argument("windowStartMs");
                            Number endObj = call.argument("windowEndMs");
                            @SuppressWarnings("unchecked")
                            List<Map<String, Object>> events = call.argument("events");
                            long startMs = startObj != null ? startObj.longValue() : 0L;
                            long endMs = endObj != null ? endObj.longValue() : 0L;
                            // Off the UI thread: the provider is written one event at a time.
                            Context app = getApplicationContext();
                            new Thread(() -> {
                                try {
                                    Map<String, Integer> stats = CalendarSyncManager.syncEvents(
                                            app,
                                            displayName != null ? displayName : "NHNK",
                                            startMs,
                                            endMs,
                                            events
                                    );
                                    runOnUiThread(() -> result.success(stats));
                                } catch (Exception e) {
                                    runOnUiThread(() -> result.error("calendar", e.getMessage(), null));
                                }
                            }).start();
                            break;
                        }
                        case "clearCalendar": {
                            Context app = getApplicationContext();
                            new Thread(() -> {
                                try {
                                    Object cleared = CalendarSyncManager.clearCalendar(app);
                                    runOnUiThread(() -> result.success(cleared));
                                } catch (Exception e) {
                                    runOnUiThread(() -> result.error("calendar", e.getMessage(), null));
                                }
                            }).start();
                            break;
                        }
                        default:
                            result.notImplemented();
                    }
                });
    }

    /**
     * Decrypts entries written by flutter_secure_storage v9 (RSA/ECB/PKCS1Padding +
     * AES/CBC/PKCS7Padding) AND verifies that any existing v11 (RSA-OAEP + AES-GCM)
     * store is actually readable by the current AndroidKeyStore keys. If a reinstall
     * or OEM backup restored ciphertext whose KeyStore key is gone, wipes the broken
     * secure storage files synchronously so flutter_secure_storage never deadlocks.
     */
    private Map<String, String> readLegacyV9SecureStorage() {
        Map<String, String> out = new HashMap<>();
        String v9KeyName = "VGhpcyBpcyB0aGUga2V5IGZvciBhIHNlY3VyZSBzdG9yYWdlIEFFUyBLZXkK";
        String v11KeyName = "AESVGhpcyBpcyB0aGUga2V5IGZvciBhIHNlY3VyZSBzdG9yYWdlIEFFUyBLZXkK";
        String prefix = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg_";

        try {
            SharedPreferences keyPrefs = getSharedPreferences("FlutterSecureKeyStorage", Context.MODE_PRIVATE);
            SharedPreferences dataPrefs = getSharedPreferences("FlutterSecureStorage", Context.MODE_PRIVATE);
            KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
            ks.load(null);

            // 1. Try to rescue v9 entries if a v9 wrapped key exists.
            String wrappedV9B64 = keyPrefs.getString(v9KeyName, null);
            if (wrappedV9B64 == null || wrappedV9B64.isEmpty()) {
                wrappedV9B64 = keyPrefs.getString(v9KeyName + "_BACKUP", null);
            }
            if (wrappedV9B64 != null && !wrappedV9B64.isEmpty()) {
                try {
                    String rsaAlias = getPackageName() + ".FlutterSecureStoragePluginKey";
                    Key privateKey = ks.getKey(rsaAlias, null);
                    if (privateKey != null) {
                        String legacyRsaSpec = new StringBuilder("RSA/ECB/PKCS1").append("Padding").toString();
                        Cipher rsaCipher = Cipher.getInstance(legacyRsaSpec, "AndroidKeyStoreBCWorkaround");
                        rsaCipher.init(Cipher.UNWRAP_MODE, privateKey);
                        Key aesKey = rsaCipher.unwrap(
                                Base64.decode(wrappedV9B64, Base64.DEFAULT),
                                "AES",
                                Cipher.SECRET_KEY
                        );
                        String legacyAesSpec = new StringBuilder("AES/CBC/PKCS7").append("Padding").toString();
                        Cipher aesCipher = Cipher.getInstance(legacyAesSpec);
                        SharedPreferences.Editor dataEditor = dataPrefs.edit();

                        for (Map.Entry<String, ?> entry : dataPrefs.getAll().entrySet()) {
                            String rawKey = entry.getKey();
                            Object rawVal = entry.getValue();
                            if (rawKey.startsWith("FlutterSecureSAlgorithm")) {
                                dataEditor.remove(rawKey);
                                continue;
                            }
                            if (!(rawVal instanceof String) || !rawKey.startsWith(prefix)) {
                                continue;
                            }
                            String logicalKey = rawKey.substring(prefix.length());
                            if (logicalKey.endsWith("_BACKUP")) {
                                logicalKey = logicalKey.substring(0, logicalKey.length() - "_BACKUP".length());
                            }
                            try {
                                byte[] decoded = Base64.decode((String) rawVal, Base64.DEFAULT);
                                if (decoded.length <= 16) continue;
                                byte[] iv = new byte[16];
                                System.arraycopy(decoded, 0, iv, 0, 16);
                                int payloadSize = decoded.length - 16;
                                byte[] payload = new byte[payloadSize];
                                System.arraycopy(decoded, 16, payload, 0, payloadSize);

                                aesCipher.init(Cipher.DECRYPT_MODE, aesKey, new IvParameterSpec(iv));
                                String cleartext = new String(aesCipher.doFinal(payload), StandardCharsets.UTF_8);
                                out.put(logicalKey, cleartext);
                                dataEditor.remove(rawKey);
                            } catch (Exception ignored) {
                            }
                        }
                        dataEditor.commit();
                    }
                } catch (Exception ignored) {
                }
                keyPrefs.edit().remove(v9KeyName).remove(v9KeyName + "_BACKUP").commit();
            }

            // 2. Verify health of any existing v11 store (or leftover undecryptable entries).
            if (!isV11StoreHealthy(ks, keyPrefs, dataPrefs, v11KeyName, prefix)) {
                hardResetSecureStorage();
            }
        } catch (Exception ignored) {
            hardResetSecureStorage();
        }
        return out;
    }

    private boolean isV11StoreHealthy(
            KeyStore ks,
            SharedPreferences keyPrefs,
            SharedPreferences dataPrefs,
            String v11KeyName,
            String prefix
    ) {
        try {
            String wrappedV11B64 = keyPrefs.getString(v11KeyName, null);
            boolean hasPrefixedData = false;
            for (String k : dataPrefs.getAll().keySet()) {
                if (k.startsWith(prefix)) {
                    hasPrefixedData = true;
                    break;
                }
            }
            if (wrappedV11B64 == null || wrappedV11B64.isEmpty()) {
                // If data entries exist without a v11 wrapped key, they are orphaned/corrupt.
                return !hasPrefixedData;
            }

            String oaepAlias = getPackageName() + ".FlutterSecureStoragePluginKeyOAEP";
            Key oaepPrivateKey = ks.getKey(oaepAlias, null);
            if (oaepPrivateKey == null) {
                return false;
            }

            Cipher oaepCipher = Cipher.getInstance("RSA/ECB/OAEPPadding", "AndroidKeyStoreBCWorkaround");
            OAEPParameterSpec spec = new OAEPParameterSpec(
                    "SHA-256",
                    "MGF1",
                    MGF1ParameterSpec.SHA1,
                    PSource.PSpecified.DEFAULT
            );
            oaepCipher.init(Cipher.UNWRAP_MODE, oaepPrivateKey, spec);
            Key gcmKey = oaepCipher.unwrap(
                    Base64.decode(wrappedV11B64, Base64.DEFAULT),
                    "AES",
                    Cipher.SECRET_KEY
            );

            Cipher gcmCipher = Cipher.getInstance("AES/GCM/NoPadding");
            for (Map.Entry<String, ?> entry : dataPrefs.getAll().entrySet()) {
                String rawKey = entry.getKey();
                Object rawVal = entry.getValue();
                if (!(rawVal instanceof String) || !rawKey.startsWith(prefix)) {
                    continue;
                }
                if (rawKey.endsWith("_BACKUP")) {
                    return false;
                }
                byte[] decoded = Base64.decode((String) rawVal, Base64.DEFAULT);
                if (decoded.length <= 12) {
                    return false;
                }
                byte[] iv = new byte[12];
                System.arraycopy(decoded, 0, iv, 0, 12);
                int payloadSize = decoded.length - 12;
                byte[] payload = new byte[payloadSize];
                System.arraycopy(decoded, 12, payload, 0, payloadSize);
                gcmCipher.init(Cipher.DECRYPT_MODE, gcmKey, new GCMParameterSpec(128, iv));
                gcmCipher.doFinal(payload);
            }
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private void hardResetSecureStorage() {
        try {
            String[] prefNames = new String[]{
                    "FlutterSecureStorage",
                    "FlutterSecureKeyStorage",
                    "FlutterSecureStorageConfiguration",
                    "FlutterSecureStorageConfiguration:FlutterSecureStorage"
            };
            for (String name : prefNames) {
                SharedPreferences sp = getSharedPreferences(name, Context.MODE_PRIVATE);
                sp.edit().clear().commit();
            }
            KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
            ks.load(null);
            String pkg = getPackageName();
            String[] aliases = new String[]{
                    pkg + ".FlutterSecureStoragePluginKey",
                    pkg + ".FlutterSecureStoragePluginKeyOAEP",
                    pkg + ".FlutterSecureStoragePluginKeyAES"
            };
            for (String alias : aliases) {
                try {
                    if (ks.containsAlias(alias)) {
                        ks.deleteEntry(alias);
                    }
                } catch (Exception ignored) {
                }
            }
        } catch (Exception ignored) {
        }
    }

    private void clearLegacyV9SecureStorageKey() {
        try {
            SharedPreferences keyPrefs = getSharedPreferences("FlutterSecureKeyStorage", Context.MODE_PRIVATE);
            keyPrefs.edit()
                    .remove("VGhpcyBpcyB0aGUga2V5IGZvciBhIHNlY3VyZSBzdG9yYWdlIEFFUyBLZXkK")
                    .remove("VGhpcyBpcyB0aGUga2V5IGZvciBhIHNlY3VyZSBzdG9yYWdlIEFFUyBLZXkK_BACKUP")
                    .commit();
            SharedPreferences dataPrefs = getSharedPreferences("FlutterSecureStorage", Context.MODE_PRIVATE);
            dataPrefs.edit()
                    .remove("FlutterSecureSAlgorithmKey")
                    .remove("FlutterSecureSAlgorithmStorage")
                    .commit();
        } catch (Exception ignored) {
        }
    }

    private boolean isDeviceSecure() {
        KeyguardManager km = (KeyguardManager) getSystemService(Context.KEYGUARD_SERVICE);
        return km != null && km.isDeviceSecure();
    }

    private void authenticateUser(String title, String subtitle, MethodChannel.Result result) {
        if (!isDeviceSecure()) {
            result.success(true);
            return;
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                final AtomicBoolean completed = new AtomicBoolean(false);
                BiometricPrompt prompt = new BiometricPrompt.Builder(this)
                        .setTitle(title)
                        .setSubtitle(subtitle)
                        .setAllowedAuthenticators(
                                BiometricManager.Authenticators.BIOMETRIC_STRONG
                                        | BiometricManager.Authenticators.BIOMETRIC_WEAK
                                        | BiometricManager.Authenticators.DEVICE_CREDENTIAL
                        )
                        .build();

                // When DEVICE_CREDENTIAL (PIN/pattern) is allowed alongside biometrics on Android 11+,
                // Android OS forbids passing a CryptoObject to BiometricPrompt.authenticate().
                // Instead, we verify authResult.getAuthenticationType() in the callback.
                prompt.authenticate(
                        new CancellationSignal(),
                        getMainExecutor(),
                        new BiometricPrompt.AuthenticationCallback() {
                            @Override
                            public void onAuthenticationSucceeded(BiometricPrompt.AuthenticationResult authResult) {
                                boolean validType = authResult != null
                                        && (authResult.getAuthenticationType()
                                                == BiometricPrompt.AUTHENTICATION_RESULT_TYPE_BIOMETRIC
                                                || authResult.getAuthenticationType()
                                                        == BiometricPrompt.AUTHENTICATION_RESULT_TYPE_DEVICE_CREDENTIAL
                                                || authResult.getCryptoObject() != null);
                                if (completed.compareAndSet(false, true)) {
                                    result.success(validType);
                                }
                            }

                            @Override
                            public void onAuthenticationError(int errorCode, CharSequence errString) {
                                if (completed.compareAndSet(false, true)) {
                                    result.success(false);
                                }
                            }
                        }
                );
                return;
            } catch (Exception ignored) {
                // Fall back to Keyguard credential intent below if BiometricPrompt fails on custom OEM ROMs.
            }
        }
        launchConfirmDeviceCredential(title, subtitle, result);
    }

    @SuppressWarnings("deprecation")
    private void launchConfirmDeviceCredential(String title, String subtitle, MethodChannel.Result result) {
        KeyguardManager km = (KeyguardManager) getSystemService(Context.KEYGUARD_SERVICE);
        if (km == null) {
            result.success(true);
            return;
        }
        Intent intent = km.createConfirmDeviceCredentialIntent(title, subtitle);
        if (intent == null) {
            result.success(true);
            return;
        }
        if (pendingAuthResult != null) {
            pendingAuthResult.success(false);
        }
        pendingAuthResult = result;
        try {
            startActivityForResult(intent, REQ_CONFIRM_CREDENTIAL);
        } catch (Exception e) {
            pendingAuthResult = null;
            result.success(false);
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQ_CONFIRM_CREDENTIAL && pendingAuthResult != null) {
            MethodChannel.Result res = pendingAuthResult;
            pendingAuthResult = null;
            res.success(resultCode == Activity.RESULT_OK);
        }
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, @NonNull String[] permissions, @NonNull int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQ_CALENDAR_PERMS && pendingCalendarPermissionResult != null) {
            MethodChannel.Result res = pendingCalendarPermissionResult;
            pendingCalendarPermissionResult = null;
            res.success(CalendarSyncManager.hasPermission(this));
        }
    }

    private boolean isIgnoringBatteryOptimizations() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return true;
        }
        PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
        return pm != null && pm.isIgnoringBatteryOptimizations(getPackageName());
    }

    /**
     * Opens the system list so the user exempts the app themselves. The direct-grant
     * action is deliberately not used: Play only permits it where power management
     * breaks the app's core function, which is not the case here.
     */
    private boolean openBatteryOptimizationSettings() {
        try {
            Intent intent = new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS);
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(intent);
            return true;
        } catch (Exception ignored) {
            try {
                Intent fallback = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
                fallback.setData(Uri.parse("package:" + getPackageName()));
                fallback.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                startActivity(fallback);
                return true;
            } catch (Exception alsoIgnored) {
                return false;
            }
        }
    }

    private Intent resolveOemScreen() {
        PackageManager pm = getPackageManager();
        for (String[] screen : OEM_SCREENS) {
            Intent intent = new Intent();
            intent.setComponent(new ComponentName(screen[0], screen[1]));
            if (pm.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY) != null) {
                return intent;
            }
        }
        return null;
    }

    private boolean openOemBackgroundSettings() {
        Intent intent = resolveOemScreen();
        if (intent == null) {
            return false;
        }
        try {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(intent);
            return true;
        } catch (Exception ignored) {
            return false;
        }
    }
}
