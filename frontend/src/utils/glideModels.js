export const DEFAULT_BACKEND_URL = (
  import.meta.env?.VITE_BACKEND_URL || 'https://glide-ai-backend.onrender.com'
).replace(/\/+$/, '');

export const MAX_HISTORY_ENTRIES = 50;
export const DESKTOP_BREAKPOINT = 880;
export const STORAGE_KEYS = {
  backendUrl: 'glide_ai_backend_url',
  voiceSettings: 'glide_ai_voice_settings',
  theme: 'glide_ai_theme',
  history: 'glide_ai_history',
  historyRetention: 'glide_ai_history_retention',
  aiProvider: 'glide_ai_provider',
  wakeWord: 'glide_ai_wake_word',
};

export const AI_PROVIDER_OPTIONS = [
  { id: 'gemini', label: 'Gemini', subtitle: 'Default fast multimodal AI' },
  { id: 'deepseek', label: 'DeepSeek', subtitle: 'deepseek-flash' },
  { id: 'groq', label: 'Groq', subtitle: 'Low-latency backup' },
];

export const DEFAULT_AI_PROVIDER = 'gemini';

export const VOICE_LANGUAGE_OPTIONS = [
  { id: 'en-US', label: 'English', shortLabel: 'EN', subtitle: 'English voice' },
  { id: 'ml-IN', label: 'മലയാളം', shortLabel: 'ML', subtitle: 'Malayalam voice' },
];

export const DEFAULT_VOICE_LANGUAGE = 'auto';

export function normalizeVoiceLanguage(raw) {
  const value = String(raw ?? '').trim().toLowerCase();
  if (!value || value === 'auto') return 'auto';
  if (value.startsWith('ml') || value === 'malayalam') return 'ml-IN';
  return 'en-US';
}

export function getVoiceLanguageOption(langId) {
  const normalized = normalizeVoiceLanguage(langId);
  return (
    VOICE_LANGUAGE_OPTIONS.find((opt) => opt.id === normalized) ||
    VOICE_LANGUAGE_OPTIONS[0]
  );
}

export function getInitialReply(langId) {
  if (normalizeVoiceLanguage(langId) === 'ml-IN') {
    return 'മലയാളത്തിൽ സംസാരിക്കാൻ മൈക്ക് അമർത്തുക, അല്ലെങ്കിൽ താഴെയുള്ള ടൂൾ തിരഞ്ഞെടുക്കുക.';
  }
  return INITIAL_REPLY;
}

export function getVoiceSampleText(langId, multiplier = 1.0) {
  if (normalizeVoiceLanguage(langId) === 'ml-IN') {
    return `നമസ്കാരം, ഞാൻ ഗ്ലൈഡ് എ ഐ ആണ്. ${multiplier.toFixed(1)} മടങ്ങ് വേഗതയിലാണ് ഞാൻ മറുപടി പറയുക.`;
  }
  return `This is how Glide will read responses at ${multiplier.toFixed(1)} times speed.`;
}

export const HISTORY_RETENTION_OPTIONS = [
  { id: '1h', label: '1 hour', ms: 60 * 60 * 1000 },
  { id: '24h', label: '24 hours', ms: 24 * 60 * 60 * 1000 },
  { id: '7d', label: '7 days', ms: 7 * 24 * 60 * 60 * 1000 },
  { id: '30d', label: '30 days', ms: 30 * 24 * 60 * 60 * 1000 },
  { id: 'never', label: 'Never', ms: null },
];

export const DEFAULT_HISTORY_RETENTION = '24h';

export function getRetentionOption(retentionId) {
  return (
    HISTORY_RETENTION_OPTIONS.find((opt) => opt.id === retentionId) ||
    HISTORY_RETENTION_OPTIONS.find((opt) => opt.id === DEFAULT_HISTORY_RETENTION)
  );
}

export function pruneHistoryEntries(entries, retentionId, nowMs = Date.now()) {
  if (!Array.isArray(entries)) return [];
  const option = getRetentionOption(retentionId);
  const cutoff = option.ms == null ? null : nowMs - option.ms;

  return entries
    .filter((entry) => {
      if (!entry || typeof entry !== 'object' || typeof entry.reply !== 'string') {
        return false;
      }
      const ts = new Date(entry.timestamp).getTime();
      if (!Number.isFinite(ts)) return false;
      if (cutoff !== null && ts < cutoff) return false;
      return true;
    })
    .map((entry) => ({
      id: String(entry.id ?? `entry_${Date.now()}_${Math.random()}`),
      kind: typeof entry.kind === 'string' ? entry.kind : 'system',
      prompt: typeof entry.prompt === 'string' ? entry.prompt : null,
      reply: entry.reply,
      meta: typeof entry.meta === 'string' ? entry.meta : null,
      timestamp: new Date(entry.timestamp).toISOString(),
    }))
    .slice(0, MAX_HISTORY_ENTRIES);
}

export const THEMES = [
  {
    id: 'ivory',
    label: 'Ivory',
    description: 'Clean warm paper with matte obsidian ink',
    swatch: ['#FFFFFF', '#111110'],
    themeColor: '#FBFBF9',
  },
  {
    id: 'graphite',
    label: 'Graphite',
    description: 'True neutral matte carbon with bone-white ink',
    swatch: ['#27272A', '#F4F3EF'],
    themeColor: '#0C0C0D',
  },
  {
    id: 'sand',
    label: 'Sand',
    description: 'Warm linen editorial with terracotta accent',
    swatch: ['#EFE7DA', '#B85432'],
    themeColor: '#F6F0E6',
  },
];

export const DEFAULT_THEME_ID = 'ivory';

export const INITIAL_VOICE_SETTINGS = {
  autoSpeak: true,
  speechRateMultiplier: 1.0,
  voiceName: '',
  language: DEFAULT_VOICE_LANGUAGE,
};

export function cleanTextForSpeech(text) {
  let cleaned = String(text ?? '').trim();
  if (!cleaned) return '';
  cleaned = cleaned.replace(/```[\s\S]*?```/g, ' code snippet omitted. ');
  cleaned = cleaned.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '$1');
  cleaned = cleaned.replace(/https?:\/\/\S+/g, 'link');
  cleaned = cleaned.replace(/[`*_~#>|]+/g, '');
  cleaned = cleaned.replace(/^\s*[-+•]\s+/gm, '');
  cleaned = cleaned.replace(/^\s*\d+\.\s+/gm, '');
  cleaned = cleaned.replace(/\s+/g, ' ').trim();
  return cleaned;
}

export const INITIAL_REPLY =
  'Tap the mic to speak with Glide, or choose a tool below.';

export function normalizeTask(json) {
  return {
    id: Number(json.id),
    title: String(json.title ?? ''),
    completed: json.completed === true,
    createdAt: typeof json.created_at === 'string' ? json.created_at : null,
  };
}

export function formatDocumentMeta(doc) {
  if (!doc) return '';
  if (doc.wordCount != null && doc.wordCount > 0) {
    return `${doc.wordCount} ${doc.wordCount === 1 ? 'word' : 'words'}`;
  }
  if (doc.charCount != null && doc.charCount > 0) {
    return `${doc.charCount} chars`;
  }
  return 'Loaded';
}

export function normalizeHealth(json, latencyMs = null) {
  const docInfoJson = json.active_document_info;
  const docName = typeof json.active_document === 'string' ? json.active_document : null;
  let activeDocument = null;

  if (docInfoJson && typeof docInfoJson === 'object' && docInfoJson.name != null) {
    activeDocument = {
      name: String(docInfoJson.name),
      charCount: docInfoJson.char_count != null ? Number(docInfoJson.char_count) : null,
      wordCount: docInfoJson.word_count != null ? Number(docInfoJson.word_count) : null,
    };
  } else if (docName) {
    activeDocument = {
      name: docName,
      charCount: null,
      wordCount: null,
    };
  }

  const aiJson = json.ai_configured;
  let groqConfigured = null;
  let geminiConfigured = null;
  let deepseekConfigured = null;
  if (aiJson && typeof aiJson === 'object') {
    groqConfigured = aiJson.groq === true;
    geminiConfigured = aiJson.gemini === true;
    if ('deepseek' in aiJson) {
      deepseekConfigured = aiJson.deepseek === true;
    }
  }

  return {
    connected: true,
    activeDocument,
    pendingConfirmation: json.pending_confirmation === true,
    pendingDescription:
      typeof json.pending_description === 'string' ? json.pending_description : null,
    groqConfigured,
    geminiConfigured,
    deepseekConfigured,
    latencyMs,
  };
}

export function normalizeAssist(json) {
  let clientAction = null;
  if (json.client_action && typeof json.client_action === 'object') {
    const type = typeof json.client_action.type === 'string'
      ? json.client_action.type.trim().toLowerCase()
      : '';
    if (type) {
      clientAction = {
        type,
        label:
          typeof json.client_action.label === 'string'
            ? json.client_action.label
            : type,
        url:
          typeof json.client_action.url === 'string'
            ? json.client_action.url
            : null,
        arg:
          typeof json.client_action.arg === 'string'
            ? json.client_action.arg
            : null,
      };
    }
  }
  return {
    reply: String(json.reply ?? 'Done.'),
    requiresConfirmation: json.requires_confirmation === true,
    pendingDescription:
      typeof json.pending_description === 'string' ? json.pending_description : null,
    tasksChanged:
      json.new_task != null ||
      json.tasks_changed === true ||
      json.action_executed === true,
    clientAction,
    language: typeof json.language === 'string' ? json.language : null,
    provider: typeof json.provider === 'string' ? json.provider : null,
  };
}

export function normalizeCodeHelp(json) {
  return {
    spokenSummary: String(json.spoken_summary ?? json.reply ?? ''),
    codeFix: String(json.code_fix ?? ''),
    source: typeof json.source === 'string' ? json.source : null,
    provider: typeof json.provider === 'string' ? json.provider : null,
  };
}

export function normalizeDocumentUpload(json, fallbackName) {
  return {
    document: {
      name: String(json.document_name ?? fallbackName),
      charCount: json.char_count != null ? Number(json.char_count) : null,
      wordCount: json.word_count != null ? Number(json.word_count) : null,
    },
    summary: String(json.summary ?? json.reply ?? 'Document loaded.'),
  };
}

export function normalizeConfirmationStage(json) {
  const requiresConfirmation = json.requires_confirmation === true;
  const reply = String(json.reply ?? 'Confirm action?');
  return {
    reply,
    requiresConfirmation,
    pendingDescription: requiresConfirmation
      ? String(json.pending_description ?? reply)
      : null,
  };
}

export function friendlyProvider(raw) {
  if (!raw) return '';
  if (raw === 'quick-action') return 'Quick Action';
  if (raw.startsWith('groq:') || raw === 'groq') return 'Groq';
  if (raw.startsWith('gemini:') || raw === 'gemini') return 'Gemini';
  if (raw.startsWith('deepseek:') || raw === 'deepseek') return 'DeepSeek';
  return raw;
}

export function formatEntryTime(timestamp, now = new Date()) {
  const dt = timestamp instanceof Date ? timestamp : new Date(timestamp);
  if (!Number.isFinite(dt.getTime())) return '';
  const hh = String(dt.getHours()).padStart(2, '0');
  const mm = String(dt.getMinutes()).padStart(2, '0');
  const sameDay =
    dt.getFullYear() === now.getFullYear() &&
    dt.getMonth() === now.getMonth() &&
    dt.getDate() === now.getDate();
  if (sameDay) return `${hh}:${mm}`;
  const dayLabel = dt.toLocaleDateString(undefined, {
    month: 'short',
    day: 'numeric',
  });
  return `${dayLabel} · ${hh}:${mm}`;
}

export function describeConversationKind(kind) {
  switch (kind) {
    case 'voice':
      return { label: 'Voice', color: 'var(--accent)' };
    case 'text':
      return { label: 'Command', color: 'var(--ink-secondary)' };
    case 'document':
      return { label: 'Document', color: 'var(--info)' };
    case 'scene':
      return { label: 'Scene', color: 'var(--success)' };
    case 'ocr':
      return { label: 'Read Text', color: 'var(--warning)' };
    case 'code':
      return { label: 'Code Help', color: 'var(--violet)' };
    case 'task':
      return { label: 'Task', color: 'var(--success)' };
    case 'error':
      return { label: 'Alert', color: 'var(--danger)' };
    default:
      return { label: 'Glide', color: 'var(--ink-secondary)' };
  }
}

export function cleanServerUrl(raw) {
  return String(raw ?? '').trim().replace(/\/+$/, '');
}

export function validateServerUrl(raw) {
  const cleaned = cleanServerUrl(raw);
  try {
    const parsed = new URL(cleaned);
    if ((parsed.protocol !== 'http:' && parsed.protocol !== 'https:') || !parsed.host) {
      return 'Please enter a valid http or https server URL.';
    }
    return null;
  } catch {
    return 'Please enter a valid http or https server URL.';
  }
}

function cleanPart(value) {
  const text = typeof value === 'string' ? value.trim() : '';
  return text.length > 0 ? text : null;
}

export function parseStructuredCodeSummary(raw) {
  const trimmed = String(raw ?? '').trim();
  if (!trimmed) return null;

  const scopeMatch = trimmed.match(
    /Scope(?:\s+or\s+File)?:\s*([\s\S]*?)(?=\s*Function:|\s*Issue:|\s*Fix:|$)/i
  );
  const fnMatch = trimmed.match(
    /Function:\s*([\s\S]*?)(?=\s*Issue:|\s*Fix:|$)/i
  );
  const issueMatch = trimmed.match(
    /Issue:\s*([\s\S]*?)(?=\s*Fix:|$)/i
  );
  const fixMatch = trimmed.match(/Fix:\s*([\s\S]*)$/i);

  const summary = {
    scope: cleanPart(scopeMatch?.[1]),
    functionName: cleanPart(fnMatch?.[1]),
    issue: cleanPart(issueMatch?.[1]),
    fix: cleanPart(fixMatch?.[1]),
  };

  const hasParts =
    summary.scope || summary.functionName || summary.issue || summary.fix;
  if (!hasParts || (!summary.issue && !summary.fix)) {
    return null;
  }
  return summary;
}

export function countLines(text) {
  if (!text || !text.trim()) return 0;
  return text.split('\n').length;
}
