import { background, listRowBackground, scrollContentBackground } from '@expo/ui/swift-ui/modifiers';

import type { Palette } from '@/constants/theme';

// swiftui forms and lists paint the ios grays, the android theme wants its own background and cards
export const listSkin = (c: Palette) => (c.style === 'android' ? [scrollContentBackground('hidden'), background(c.background)] : []);

export const rowSkin = (c: Palette) => (c.style === 'android' ? [listRowBackground(c.card)] : []);