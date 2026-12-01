// all auth stuff in the keychain, stored password + totp let us re-login silently

import * as SecureStore from 'expo-secure-store';

const K = {
  instituteUrl: 'nhnk.instituteUrl',
  username: 'nhnk.username',
  password: 'nhnk.password',
  accessToken: 'nhnk.accessToken',
  sessionCookie: 'nhnk.sessionCookie',
  totpSecret: 'nhnk.totpSecret',
  isModernApi: 'nhnk.isModernApi',
  isDemo: 'nhnk.isDemo',
  fallbacks: 'nhnk.fallbacks',
} as const;

// usernames that have something kept past sign out, so a full wipe can find them
const ACCOUNTS = 'nhnk.accounts';

// securestore keys are picky, strip the odd char
const acct = (username: string) => username.toUpperCase().replace(/[^A-Za-z0-9]/g, '_');
const deviceCookieKey = (username: string) => 'nhnk.deviceCookie.' + acct(username);
const totpKey = (username: string) => 'nhnk.totpSecret.' + acct(username);
const examsKey = (username: string) => 'nhnk.exams.' + acct(username);

async function get(key: string): Promise<string | null> {
  try {
    return await SecureStore.getItemAsync(key);
  } catch {
    return null;
  }
}

// the background sync runs with the phone locked, the default when unlocked made every token read come back empty
export const KEYCHAIN: SecureStore.SecureStoreOptions = { keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK };
const MIGRATED = 'nhnk.keychain.v2';

// rewrites old items in place with the new accessibility, runs once while the app is open and unlocked
export async function migrateKeychain(extra: string[]): Promise<void> {
  try {
    if ((await SecureStore.getItemAsync(MIGRATED)) === '1') return;
    const username = await get(K.username);
    const keys = [...Object.values(K), ...extra, ...(username ? [deviceCookieKey(username)] : [])];
    for (const k of keys) {
      const v = await SecureStore.getItemAsync(k);
      if (v != null) await SecureStore.setItemAsync(k, v, KEYCHAIN);
    }
    await SecureStore.setItemAsync(MIGRATED, '1', KEYCHAIN);
  } catch {
    // try again next launch
  }
}

async function set(key: string, value: string | null): Promise<void> {
  try {
    if (value == null) await SecureStore.deleteItemAsync(key);
    else await SecureStore.setItemAsync(key, value, KEYCHAIN);
  } catch {
    // failed keychain write shouldnt crash anything, caller just logs in again
  }
}

export const Store = {
  getInstituteUrl: () => get(K.instituteUrl),
  setInstituteUrl: (v: string | null) => set(K.instituteUrl, v),

  getUsername: () => get(K.username),
  setUsername: (v: string | null) => set(K.username, v),

  getPassword: () => get(K.password),
  setPassword: (v: string | null) => set(K.password, v),

  getAccessToken: () => get(K.accessToken),
  setAccessToken: (v: string | null) => set(K.accessToken, v),

  getSessionCookie: () => get(K.sessionCookie),
  setSessionCookie: (v: string | null) => set(K.sessionCookie, v),

  // per account, so signing out and back in keeps it. no username = whoever is signed in
  async getTotpSecret(username?: string | null): Promise<string | null> {
    const u = username ?? (await get(K.username));
    return u ? get(totpKey(u)) : null;
  },
  async setTotpSecret(v: string | null, username?: string | null): Promise<void> {
    const u = username ?? (await get(K.username));
    if (!u) return;
    if (v) await rememberAccount(u);
    await set(totpKey(u), v);
  },

  async getExams(username: string): Promise<string | null> {
    return get(examsKey(username));
  },
  async setExams(username: string, json: string | null): Promise<void> {
    if (json) await rememberAccount(username);
    await set(examsKey(username), json);
  },

  getDeviceCookie: (username: string) => get(deviceCookieKey(username)),
  async setDeviceCookie(username: string, v: string | null): Promise<void> {
    if (v) await rememberAccount(username);
    await set(deviceCookieKey(username), v);
  },

  async getIsModernApi(): Promise<boolean> {
    return (await get(K.isModernApi)) === '1';
  },
  setIsModernApi: (v: boolean) => set(K.isModernApi, v ? '1' : '0'),

  async getIsDemo(): Promise<boolean> {
    return (await get(K.isDemo)) === '1';
  },
  setIsDemo: (v: boolean) => set(K.isDemo, v ? '1' : '0'),

  async getFallbacks(): Promise<string[]> {
    const raw = await get(K.fallbacks);
    if (!raw) return [];
    try {
      const parsed = JSON.parse(raw);
      return Array.isArray(parsed) ? parsed.filter((e) => typeof e === 'string') : [];
    } catch {
      return [];
    }
  },
  setFallbacks: (v: string[]) => set(K.fallbacks, JSON.stringify(v)),

  // sign out drops the session only. the 2fa key, device cookie and exams stay with the account
  async clear(): Promise<void> {
    await Promise.all(Object.values(K).map((k) => set(k, null)));
  },

  // reset app / fresh install: every account too
  async clearAll(): Promise<void> {
    const username = await get(K.username);
    const users = await accounts();
    if (username) users.push(username);
    const keys: string[] = [...Object.values(K), ACCOUNTS];
    for (const u of users) keys.push(deviceCookieKey(u), totpKey(u), examsKey(u));
    await Promise.all(keys.map((k) => set(k, null)));
  },
};

async function accounts(): Promise<string[]> {
  try {
    const parsed = JSON.parse((await get(ACCOUNTS)) ?? '[]');
    return Array.isArray(parsed) ? parsed.filter((e) => typeof e === 'string') : [];
  } catch {
    return [];
  }
}

async function rememberAccount(username: string): Promise<void> {
  const list = await accounts();
  if (list.some((u) => acct(u) === acct(username))) return;
  await set(ACCOUNTS, JSON.stringify([...list, username]));
}

// the old single 2fa key belonged to whoever was signed in, move it under that account once
export async function migrateAccountData(): Promise<void> {
  try {
    const legacy = await get(K.totpSecret);
    if (!legacy) return;
    const username = await get(K.username);
    if (username && !(await get(totpKey(username)))) await Store.setTotpSecret(legacy, username);
    await set(K.totpSecret, null);
  } catch {
    // next launch
  }
}