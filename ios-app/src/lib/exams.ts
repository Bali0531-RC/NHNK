import { Directory, File, Paths } from 'expo-file-system';
import { useEffect, useSyncExternalStore } from 'react';

import { sameDay } from '@/lib/format';
import { log } from '@/neptun/log';
import { Store } from '@/neptun/storage';

// zh / quiz the user adds by hand. kept per account in the keychain, attachments in that account's folder
export type ManualExam = {
  id: string;
  title: string;
  notes: string;
  atMs: number;
  photos: string[]; // attachment file names inside the account's exams folder, images and any other file
  remindEvening: boolean;
  remindHour: boolean;
  // the lesson it hangs on. instance id first, normalized title + start as fallback when neptun reshuffles ids
  lesson: { title: string; startMs: number; endMs: number; instance: string };
};

const norm = (t: string) => t.trim().toLowerCase().replace(/\s+/g, ' ');
const safe = (u: string) => u.toUpperCase().replace(/[^A-Za-z0-9]/g, '_');

const root = () => new Directory(Paths.document, 'exams');
const accountDir = (user: string) => new Directory(root(), safe(user));
// before accounts, everything sat right in the root folder
const legacyIndex = () => new File(root(), 'exams.json');

let exams: ManualExam[] = [];
let account: string | null = null;
let loadedFor: string | null | undefined;
let pending: { user: string | null; p: Promise<void> } | null = null;
const listeners = new Set<() => void>();

function emit() {
  listeners.forEach((fn) => fn());
}

function parse(raw: string): ManualExam[] {
  const parsed = JSON.parse(raw) as unknown;
  return Array.isArray(parsed) ? (parsed as ManualExam[]) : [];
}

// the pre-account list belonged to whoever was signed in, it moves under them once
async function adoptLegacy(user: string): Promise<ManualExam[]> {
  const f = legacyIndex();
  if (!f.exists) return [];
  const list = parse(await f.text());
  const d = accountDir(user);
  if (!d.exists) d.create({ intermediates: true });
  for (const x of list)
    for (const name of x.photos) {
      try {
        const src = new File(root(), name);
        if (src.exists) src.move(d);
      } catch (err) {
        log.warn('exams', 'attachment move failed', err);
      }
    }
  await Store.setExams(user, JSON.stringify(list));
  f.delete();
  return list;
}

async function read(user: string | null): Promise<void> {
  let list: ManualExam[] = [];
  if (user) {
    try {
      const raw = await Store.getExams(user);
      list = raw ? parse(raw) : await adoptLegacy(user);
    } catch (err) {
      log.warn('exams', 'load failed', err);
    }
  }
  if (pending?.user !== user) return;
  account = user;
  exams = list;
  loadedFor = user;
  emit();
}

export async function loadExams(): Promise<ManualExam[]> {
  const user = await Store.getUsername();
  if (loadedFor === user) return exams;
  if (!pending || pending.user !== user) pending = { user, p: read(user) };
  await pending.p;
  return exams;
}

// sign in / out swaps the list to the new account
export function reloadExams(): void {
  loadedFor = undefined;
  pending = null;
  account = null;
  exams = [];
  emit();
  void loadExams();
}

async function persist() {
  if (!account) return;
  try {
    await Store.setExams(account, JSON.stringify(exams));
  } catch (err) {
    log.warn('exams', 'save failed', err);
  }
}

const dir = () => (account ? accountDir(account) : new Directory(root(), '_'));

export function photoUri(name: string): string {
  return new File(dir(), name).uri;
}

const IMAGE = /\.(jpe?g|png|heic|heif|gif|webp|bmp|tiff?)$/i;
export const isImage = (name: string) => IMAGE.test(name);

// stored as <stamp>--<original name>, old photos have no original name
export function attachmentLabel(name: string): string {
  const i = name.indexOf('--');
  return i === -1 ? name : name.slice(i + 2);
}

// copies a picked file in so it survives the picker's temp cleanup
export async function importPhoto(uri: string, original?: string): Promise<string | null> {
  try {
    await loadExams();
    const d = dir();
    if (!d.exists) d.create({ intermediates: true });
    const stamp = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
    const base = (original ?? decodeURIComponent(uri.split('?')[0].split('/').pop() ?? '')).replace(/[\\/:*?"<>|]/g, '_').slice(-80);
    const name = original ? `${stamp}--${base}` : `${stamp}.${(base.split('.').pop() || 'jpg').toLowerCase().slice(0, 5)}`;
    await new File(uri).copy(new File(d, name));
    return name;
  } catch (err) {
    log.warn('exams', 'attachment import failed', err);
    return null;
  }
}

export function deletePhotoFile(name: string) {
  try {
    const f = new File(dir(), name);
    if (f.exists) f.delete();
  } catch (err) {
    log.warn('exams', 'attachment delete failed', err);
  }
}

export async function saveExam(exam: ManualExam): Promise<void> {
  await loadExams();
  const prev = exams.find((x) => x.id === exam.id);
  prev?.photos.filter((p) => !exam.photos.includes(p)).forEach(deletePhotoFile);
  exams = [...exams.filter((x) => x.id !== exam.id), exam].sort((a, b) => a.atMs - b.atMs);
  emit();
  await persist();
}

export async function removeExam(id: string): Promise<void> {
  await loadExams();
  exams.find((x) => x.id === id)?.photos.forEach(deletePhotoFile);
  exams = exams.filter((x) => x.id !== id);
  emit();
  await persist();
}

// one account's list and files, the demo uses it so it starts clean every time
export async function forgetExams(user: string): Promise<void> {
  await Store.setExams(user, null);
  try {
    const d = accountDir(user);
    if (d.exists) d.delete();
  } catch (err) {
    log.warn('exams', 'forget failed', err);
  }
  if (account && safe(account) === safe(user)) reloadExams();
}

// reset app: every account's files. the keychain side goes with Store.clearAll
export async function wipeAllExams(): Promise<void> {
  exams = [];
  account = null;
  loadedFor = undefined;
  pending = null;
  emit();
  try {
    const d = root();
    if (d.exists) d.delete();
  } catch (err) {
    log.warn('exams', 'clear failed', err);
  }
}

export function examsFor(list: ManualExam[], lesson: { title: string; startMs: number; instance?: string }): ManualExam[] {
  return list.filter(
    (x) =>
      (!!lesson.instance && x.lesson.instance === lesson.instance && Math.abs(x.lesson.startMs - lesson.startMs) < 3 * 86_400_000) ||
      (norm(x.lesson.title) === norm(lesson.title) && x.lesson.startMs === lesson.startMs),
  );
}

export function useExams(): ManualExam[] {
  useEffect(() => {
    void loadExams();
  }, []);
  return useSyncExternalStore(
    (fn) => {
      listeners.add(fn);
      return () => listeners.delete(fn);
    },
    () => exams,
  );
}

// added from the + button, no lesson behind it. lives on its own day in the calendar
export const isLoose = (x: ManualExam) => !x.lesson.title && !x.lesson.instance;

// evenings are when the zh-s actually happen. if 18:00 already passed, next full hour
export function defaultExamTime(dayMs: number, now = Date.now()): number {
  const d = new Date(dayMs);
  const evening = new Date(d.getFullYear(), d.getMonth(), d.getDate(), 18, 0).getTime();
  if (evening > now) return evening;
  const next = new Date(now);
  next.setMinutes(0, 0, 0);
  return next.getTime() + 3_600_000;
}

export function newExamId(): string {
  return `ex-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 7)}`;
}

export const DEMO_EXAM_ID = 'demo-zh';

// demo only: today's evening zh. moves to today, follows the language, anything the user changed by hand stays
export async function syncDemoExam(atMs: number, titles: readonly string[], title: string): Promise<void> {
  await loadExams();
  const prev = exams.find((x) => x.id === DEMO_EXAM_ID);
  const next: ManualExam = prev
    ? { ...prev, atMs: sameDay(prev.atMs, atMs) ? prev.atMs : atMs, title: titles.includes(prev.title) ? title : prev.title }
    : {
        id: DEMO_EXAM_ID,
        title,
        notes: '',
        atMs,
        photos: [],
        remindEvening: false,
        remindHour: false,
        lesson: { title: '', startMs: 0, endMs: 0, instance: '' },
      };
  if (prev && prev.atMs === next.atMs && prev.title === next.title) return;
  await saveExam(next);
}