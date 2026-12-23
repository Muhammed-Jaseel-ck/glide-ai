const WAKE_PATTERNS = [
  // English phrases & common Chrome phonetic mishearings (longest first).
  /(?:^|\b)(?:hey|hi|ok|okay|hello)\s+(?:glide|glyde|glid|clyde|glad)\s*(?:a\s*\.?\s*i\.?|ay\s*i)?(?:\b|$)/i,
  /(?:^|\b)(?:glide|glyde)\s+a\s*\.?\s*i\.?(?:\b|$)/i,
  // Malayalam wake phrases (put longer variants first; avoid `?` after virama/combining marks).
  /(?:ഹേയ്|ഹേ|ഹെ|ഹലോ)\s*ഗ്ലൈഡ്(?:\s*എ\s*\.?\s*ഐ\.?)?/i,
  /ഗ്ലൈഡ്\s*എ\s*\.?\s*ഐ\.?/i,
];

/**
 * Checks whether a speech transcript contains the "Hey Glide AI" wake phrase.
 * Returns `{ matched: boolean, command: string }` where `command` is any spoken
 * text immediately following the wake phrase (stripped of leading punctuation).
 */
export function parseWakeWord(transcript) {
  const raw = String(transcript ?? '').trim();
  if (!raw) return { matched: false, command: '' };

  for (const pattern of WAKE_PATTERNS) {
    const match = pattern.exec(raw);
    if (match) {
      const after = raw
        .slice(match.index + match[0].length)
        .replace(/^[\s,.:;!?–—-]+/, '')
        .trim();
      return { matched: true, command: after };
    }
  }
  return { matched: false, command: '' };
}

const ALLOWED_HTTPS_HOSTS = new Set([
  'www.youtube.com',
  'youtube.com',
  'www.google.com',
  'google.com',
  'wa.me',
  'web.whatsapp.com',
  'mail.google.com',
  'open.spotify.com',
  'calendar.google.com',
]);

/**
 * Defense-in-depth validation for external URLs returned by `client_action`.
 * Permits only allowlisted HTTPS hosts plus sanitized `tel:` / `sms:` links.
 */
export function getSafeActionUrl(rawUrl) {
  const value = String(rawUrl ?? '').trim();
  if (!value) return null;

  if (/^tel:[+0-9]*$/i.test(value) || /^sms:[+0-9]*$/i.test(value)) {
    return value;
  }

  try {
    const parsed = new URL(value);
    if (parsed.protocol !== 'https:') return null;
    if (!ALLOWED_HTTPS_HOSTS.has(parsed.hostname.toLowerCase())) return null;
    return parsed.toString();
  } catch {
    return null;
  }
}
