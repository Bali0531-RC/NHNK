const ENTITIES: Record<string, string> = {
  nbsp: ' ',
  amp: '&',
  lt: '<',
  gt: '>',
  quot: '"',
  apos: "'",
  ndash: '–',
  mdash: '—',
  hellip: '…',
  bull: '•',
  laquo: '«',
  raquo: '»',
  bdquo: '„',
  rdquo: '”',
  ldquo: '“',
  lsquo: '‘',
  rsquo: '’',
  copy: '©',
  euro: '€',
  deg: '°',
  // Hungarian accented letters
  aacute: 'á',
  eacute: 'é',
  iacute: 'í',
  oacute: 'ó',
  uacute: 'ú',
  ouml: 'ö',
  uuml: 'ü',
  odblac: 'ő',
  udblac: 'ű',
  Aacute: 'Á',
  Eacute: 'É',
  Iacute: 'Í',
  Oacute: 'Ó',
  Uacute: 'Ú',
  Ouml: 'Ö',
  Uuml: 'Ü',
  Odblac: 'Ő',
  Udblac: 'Ű',
  // Common legacy/mis-encoded Latin-1 stand-ins & German letters
  otilde: 'õ',
  Otilde: 'Õ',
  ucirc: 'û',
  Ucirc: 'Û',
  auml: 'ä',
  Auml: 'Ä',
  szlig: 'ß',
};

const ENTITY_RE = /&(#x[0-9a-f]+|#\d+|[a-z]+);/gi;

function decodeOnce(s: string): string {
  return s.replace(ENTITY_RE, (m, e: string) => {
    if (e[0] === '#') {
      const code =
        e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
      return Number.isFinite(code) && code > 0 && code < 0x110000 ? String.fromCodePoint(code) : '';
    }
    return ENTITIES[e] ?? ENTITIES[e.toLowerCase()] ?? m;
  });
}

// Decodes named & numeric HTML entities, including double-encoded sequences like &amp;aacute;.
export function decodeHtmlEntities(s: string): string {
  if (!s.includes('&')) return s;
  const first = decodeOnce(s);
  if (first !== s && first.includes('&')) {
    return decodeOnce(first);
  }
  return first;
}

export function htmlToPlainText(html: string): string {
  const withoutBlocks = html
    .replace(/<!--[\s\S]*?-->/g, '')
    .replace(/<(script|style)\b[\s\S]*?<\/\1>/gi, '')
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<\/(p|div|li|tr|h[1-6]|blockquote)>/gi, '\n')
    .replace(/<[^>]+>/g, '');

  return decodeHtmlEntities(withoutBlocks)
    .replace(/\r\n?/g, '\n')
    .replace(/[ \t]+\n/g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}
