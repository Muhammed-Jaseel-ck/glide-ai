import { ArrowUp, Mic, Moon, Settings, Square, Sun } from 'lucide-react';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { ActionTilesGrid } from './components/ActionTilesGrid.jsx';
import { CodeHelpSheet } from './components/CodeHelpSheet.jsx';
import {
  ActiveDocumentBanner,
  ConfirmationBanner,
} from './components/ConfirmationBanner.jsx';
import { ActivityTabPanel } from './components/HistorySheet.jsx';
import { LiveCameraModal } from './components/LiveCameraModal.jsx';
import { ReplyStageCard } from './components/ReplyStageCard.jsx';
import { SettingsDialog } from './components/SettingsDialog.jsx';
import { TasksPanel } from './components/TasksPanel.jsx';
import { Toast } from './components/Toast.jsx';
import { GlideBrandMark, VoiceWaveformBars } from './components/VoiceOrb.jsx';
import { useSpeech } from './hooks/useSpeech.js';
import { GlideApiClient, GlideApiException } from './services/glideApiClient.js';
import {
  AI_PROVIDER_OPTIONS,
  DEFAULT_AI_PROVIDER,
  DEFAULT_BACKEND_URL,
  DEFAULT_HISTORY_RETENTION,
  DEFAULT_THEME_ID,
  HISTORY_RETENTION_OPTIONS,
  INITIAL_REPLY,
  INITIAL_VOICE_SETTINGS,
  MAX_HISTORY_ENTRIES,
  STORAGE_KEYS,
  THEMES,
  cleanServerUrl,
  friendlyProvider,
  getInitialReply,
  getRetentionOption,
  getVoiceSampleText,
  normalizeVoiceLanguage,
  pruneHistoryEntries,
  validateServerUrl,
} from './utils/glideModels.js';
import { getSafeActionUrl } from './utils/wakeWord.js';

function loadStoredAiProvider() {
  try {
    const saved = window.localStorage.getItem(STORAGE_KEYS.aiProvider);
    if (AI_PROVIDER_OPTIONS.some((opt) => opt.id === saved)) {
      return saved;
    }
  } catch {
    // Ignore storage errors.
  }
  return DEFAULT_AI_PROVIDER;
}

function loadStoredRetention() {
  try {
    const saved = window.localStorage.getItem(STORAGE_KEYS.historyRetention);
    if (HISTORY_RETENTION_OPTIONS.some((opt) => opt.id === saved)) {
      return saved;
    }
  } catch {
    // Ignore storage errors.
  }
  return DEFAULT_HISTORY_RETENTION;
}

function loadStoredHistory(retentionId) {
  try {
    const raw = window.localStorage.getItem(STORAGE_KEYS.history);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return pruneHistoryEntries(parsed, retentionId);
  } catch {
    return [];
  }
}

function loadStoredTheme() {
  try {
    const saved = window.localStorage.getItem(STORAGE_KEYS.theme);
    if (THEMES.some((t) => t.id === saved)) return saved;
  } catch {
    // Ignore storage errors.
  }
  return DEFAULT_THEME_ID;
}

function loadStoredBackendUrl() {
  try {
    const saved = window.localStorage.getItem(STORAGE_KEYS.backendUrl);
    if (saved && !validateServerUrl(saved)) {
      return cleanServerUrl(saved);
    }
  } catch {
    // Ignore storage errors.
  }
  return DEFAULT_BACKEND_URL;
}

function loadStoredVoiceSettings() {
  try {
    const raw = window.localStorage.getItem(STORAGE_KEYS.voiceSettings);
    if (raw) {
      const parsed = JSON.parse(raw);
      const rate = Number(parsed?.speechRateMultiplier);
      return {
        autoSpeak: typeof parsed?.autoSpeak === 'boolean' ? parsed.autoSpeak : true,
        speechRateMultiplier: Number.isFinite(rate)
          ? Math.min(1.5, Math.max(0.6, rate))
          : 1.0,
        voiceName: typeof parsed?.voiceName === 'string' ? parsed.voiceName : '',
        language: normalizeVoiceLanguage(parsed?.language),
      };
    }
  } catch {
    // Ignore storage errors.
  }
  return INITIAL_VOICE_SETTINGS;
}

export default function App() {
  const [theme, setTheme] = useState(loadStoredTheme);
  const [activeTab, setActiveTab] = useState('assist');
  const [backendUrl, setBackendUrl] = useState(loadStoredBackendUrl);
  const [aiProvider, setAiProvider] = useState(loadStoredAiProvider);
  const [voiceSettings, setVoiceSettings] = useState(loadStoredVoiceSettings);
  const [lastHealth, setLastHealth] = useState(null);
  const [backendConnected, setBackendConnected] = useState(false);

  const [isLoading, setIsLoading] = useState(false);
  const [statusLabel, setStatusLabel] = useState('Ready');
  const [latestPrompt, setLatestPrompt] = useState(null);
  const [latestReply, setLatestReply] = useState(() =>
    getInitialReply(loadStoredVoiceSettings().language)
  );
  const [lastProvider, setLastProvider] = useState(null);

  const [activeDocument, setActiveDocument] = useState(null);
  const [requiresConfirmation, setRequiresConfirmation] = useState(false);
  const [pendingDescription, setPendingDescription] = useState(null);

  const [tasks, setTasks] = useState([]);
  const [taskFilter, setTaskFilter] = useState('all');
  const [isRefreshingTasks, setIsRefreshingTasks] = useState(false);
  const [isCreatingTask, setIsCreatingTask] = useState(false);
  const [busyTaskIds, setBusyTaskIds] = useState(() => new Set());

  const [historyRetention, setHistoryRetention] = useState(loadStoredRetention);
  const [history, setHistory] = useState(() =>
    loadStoredHistory(loadStoredRetention())
  );
  const entryCounterRef = useRef(0);

  const [typedPrompt, setTypedPrompt] = useState('');
  const [toast, setToast] = useState(null);
  const toastTimerRef = useRef(null);

  const [settingsOpen, setSettingsOpen] = useState(false);
  const [codeHelpOpen, setCodeHelpOpen] = useState(false);
  const [cameraMode, setCameraMode] = useState(null);
  const [lastCameraCaption, setLastCameraCaption] = useState('');
  const [mainMicActive, setMainMicActive] = useState(false);
  const [isLiveMode, setIsLiveMode] = useState(false);
  const [isWakeArmed, setIsWakeArmed] = useState(false);
  const [pendingActionLink, setPendingActionLink] = useState(null);

  const liveModeRef = useRef(false);
  const liveResumeTimerRef = useRef(null);
  const liveSilenceCountRef = useRef(0);
  const startLiveListenRef = useRef(null);
  const wakeArmedRef = useRef(false);
  const wakeResumeTimerRef = useRef(null);
  const startWakeListenRef = useRef(null);
  const sendAssistQueryRef = useRef(null);
  const cameraModeRef = useRef(null);
  cameraModeRef.current = cameraMode;
  const codeHelpOpenRef = useRef(false);
  codeHelpOpenRef.current = codeHelpOpen;

  const docInputRef = useRef(null);
  const imageInputRef = useRef(null);
  const pendingVisionModeRef = useRef('scene');

  const speech = useSpeech(voiceSettings);
  const speakRef = useRef(speech.speak);
  speakRef.current = speech.speak;

  const apiClient = useMemo(() => {
    return new GlideApiClient({
      baseUrl: DEFAULT_BACKEND_URL,
      onSlowWake: () => {
        speakRef.current('Waking up the Glide server, one moment', { force: true });
      },
    });
  }, []);

  useEffect(() => {
    apiClient.setBaseUrl(backendUrl);
  }, [apiClient, backendUrl]);

  useEffect(() => {
    document.documentElement.setAttribute('data-theme', theme);
    const meta = document.querySelector('meta[name="theme-color"]');
    const themeObj = THEMES.find((t) => t.id === theme);
    if (meta && themeObj) meta.setAttribute('content', themeObj.themeColor);
    const statusMeta = document.querySelector(
      'meta[name="apple-mobile-web-app-status-bar-style"]'
    );
    if (statusMeta) {
      statusMeta.setAttribute(
        'content',
        theme === 'graphite' ? 'black-translucent' : 'default'
      );
    }
    try {
      window.localStorage.setItem(STORAGE_KEYS.theme, theme);
    } catch {
      // Ignore storage errors.
    }
  }, [theme]);

  useEffect(() => {
    return () => {
      if (toastTimerRef.current) clearTimeout(toastTimerRef.current);
      if (liveResumeTimerRef.current) clearTimeout(liveResumeTimerRef.current);
      if (wakeResumeTimerRef.current) clearTimeout(wakeResumeTimerRef.current);
      liveModeRef.current = false;
      wakeArmedRef.current = false;
    };
  }, []);

  const clearWakeResumeTimer = useCallback(() => {
    if (wakeResumeTimerRef.current !== null) {
      clearTimeout(wakeResumeTimerRef.current);
      wakeResumeTimerRef.current = null;
    }
  }, []);

  const scheduleWakeResume = useCallback(
    (delayMs = 240) => {
      clearWakeResumeTimer();
      if (
        !wakeArmedRef.current ||
        liveModeRef.current ||
        cameraModeRef.current ||
        codeHelpOpenRef.current
      ) {
        return;
      }
      wakeResumeTimerRef.current = setTimeout(() => {
        wakeResumeTimerRef.current = null;
        if (
          wakeArmedRef.current &&
          !liveModeRef.current &&
          !cameraModeRef.current &&
          !codeHelpOpenRef.current
        ) {
          startWakeListenRef.current?.();
        }
      }, delayMs);
    },
    [clearWakeResumeTimer]
  );

  const disarmWakeWord = useCallback(
    ({ silent = false } = {}) => {
      wakeArmedRef.current = false;
      clearWakeResumeTimer();
      setIsWakeArmed(false);
      speech.stopWakeWordListening();
      if (!silent) {
        setStatusLabel('Ready');
      }
    },
    [clearWakeResumeTimer, speech]
  );

  const clearLiveResumeTimer = useCallback(() => {
    if (liveResumeTimerRef.current !== null) {
      clearTimeout(liveResumeTimerRef.current);
      liveResumeTimerRef.current = null;
    }
  }, []);

  const stopLiveMode = useCallback(
    ({ silent = false } = {}) => {
      liveModeRef.current = false;
      liveSilenceCountRef.current = 0;
      clearLiveResumeTimer();
      setIsLiveMode(false);
      setMainMicActive(false);
      speech.cancelListening();
      if (!silent) {
        speech.stopSpeaking();
      }
      setStatusLabel('Ready');
    },
    [clearLiveResumeTimer, speech]
  );

  const scheduleLiveResume = useCallback(
    (delayMs = 300) => {
      clearLiveResumeTimer();
      if (!liveModeRef.current) return;
      liveResumeTimerRef.current = setTimeout(() => {
        liveResumeTimerRef.current = null;
        if (liveModeRef.current) {
          startLiveListenRef.current?.();
        }
      }, delayMs);
    },
    [clearLiveResumeTimer]
  );

  const showToast = useCallback((message, isError = false) => {
    if (toastTimerRef.current) clearTimeout(toastTimerRef.current);
    setToast({ message, isError });
    toastTimerRef.current = setTimeout(() => setToast(null), 2200);
  }, []);

  const handleToggleThemeQuick = useCallback(() => {
    const idx = THEMES.findIndex((t) => t.id === theme);
    const next = THEMES[(idx + 1) % THEMES.length];
    setTheme(next.id);
    showToast(`${next.label} theme`);
  }, [theme, showToast]);

  const recordHistory = useCallback(
    ({ kind, reply, prompt = null, meta = null }) => {
      entryCounterRef.current += 1;
      const entry = {
        id: `entry_${Date.now()}_${entryCounterRef.current}`,
        kind,
        prompt,
        reply,
        meta,
        timestamp: new Date().toISOString(),
      };
      setHistory((prev) =>
        pruneHistoryEntries([entry, ...prev], historyRetention).slice(
          0,
          MAX_HISTORY_ENTRIES
        )
      );
    },
    [historyRetention]
  );

  // Persist chat history whenever entries or retention change.
  useEffect(() => {
    try {
      if (history.length === 0) {
        window.localStorage.removeItem(STORAGE_KEYS.history);
      } else {
        window.localStorage.setItem(
          STORAGE_KEYS.history,
          JSON.stringify(history)
        );
      }
    } catch {
      // Ignore storage quota or private-mode errors.
    }
  }, [history]);

  // Periodically auto-delete expired chat messages (and on tab focus).
  useEffect(() => {
    const pruneNow = () => {
      setHistory((prev) => {
        const next = pruneHistoryEntries(prev, historyRetention);
        return next.length === prev.length ? prev : next;
      });
    };

    pruneNow();
    const intervalId = setInterval(pruneNow, 60000);
    const onVisibility = () => {
      if (document.visibilityState === 'visible') pruneNow();
    };
    document.addEventListener('visibilitychange', onVisibility);
    return () => {
      clearInterval(intervalId);
      document.removeEventListener('visibilitychange', onVisibility);
    };
  }, [historyRetention]);

  const setReplyState = useCallback(
    (message, { status = 'Ready', prompt = null, provider = null, kind = null } = {}) => {
      setLatestReply(message);
      setStatusLabel(status);
      setIsLoading(false);
      if (prompt !== null) setLatestPrompt(prompt);
      if (provider !== null) setLastProvider(provider);
      if (kind !== null) recordHistory({ kind, prompt, reply: message, meta: provider });
    },
    [recordHistory]
  );

  const fetchHealth = useCallback(async () => {
    try {
      const status = await apiClient.checkHealth();
      setBackendConnected(true);
      setLastHealth(status);
      setActiveDocument(status.activeDocument);
      setRequiresConfirmation(status.pendingConfirmation);
      setPendingDescription(status.pendingDescription);
    } catch {
      setBackendConnected(false);
    }
  }, [apiClient]);

  const fetchTasks = useCallback(
    async ({ userTriggered = false } = {}) => {
      if (userTriggered) setIsRefreshingTasks(true);
      try {
        const list = await apiClient.fetchTasks();
        setBackendConnected(true);
        setTasks(list);
        if (userTriggered) showToast('Tasks refreshed.');
      } catch (err) {
        if (err instanceof GlideApiException && err.isNetwork) {
          setBackendConnected(false);
        }
        if (userTriggered) {
          showToast(err?.message || 'Could not refresh tasks right now.', true);
        }
      } finally {
        setIsRefreshingTasks(false);
      }
    },
    [apiClient, showToast]
  );

  const loadInitialState = useCallback(async () => {
    await Promise.all([fetchHealth(), fetchTasks()]);
  }, [fetchHealth, fetchTasks]);

  useEffect(() => {
    loadInitialState();
    const onVisible = () => {
      if (document.visibilityState === 'visible') {
        fetchHealth();
      }
    };
    document.addEventListener('visibilitychange', onVisible);
    return () => document.removeEventListener('visibilitychange', onVisible);
  }, [loadInitialState, fetchHealth]);

  const handleUniversalStop = useCallback(() => {
    clearLiveResumeTimer();
    clearWakeResumeTimer();
    speech.stopSpeaking();
    if (wakeArmedRef.current) {
      disarmWakeWord({ silent: true });
    }
    if (liveModeRef.current) {
      liveModeRef.current = false;
      liveSilenceCountRef.current = 0;
      setIsLiveMode(false);
    }
    if (speech.isListening || mainMicActive) {
      speech.cancelListening();
      setMainMicActive(false);
      setStatusLabel('Ready');
    }
  }, [clearLiveResumeTimer, clearWakeResumeTimer, disarmWakeWord, mainMicActive, speech]);

  useEffect(() => {
    const onKeyDown = (e) => {
      if (e.key === 'Escape' && !settingsOpen && !codeHelpOpen && !cameraMode) {
        handleUniversalStop();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [settingsOpen, codeHelpOpen, cameraMode, handleUniversalStop]);

  const executeClientAction = useCallback(
    (clientAction) => {
      if (!clientAction || !clientAction.type) return { skipSpeak: false };
      const { type, label, arg } = clientAction;

      if (type === 'stop_speaking') {
        speech.stopSpeaking();
        return { skipSpeak: true };
      }
      if (type === 'open_camera_scene') {
        clearWakeResumeTimer();
        speech.stopWakeWordListening();
        stopLiveMode({ silent: true });
        pendingVisionModeRef.current = 'scene';
        setLastCameraCaption('');
        setCameraMode('scene');
        return { skipSpeak: false };
      }
      if (type === 'open_camera_ocr') {
        clearWakeResumeTimer();
        speech.stopWakeWordListening();
        stopLiveMode({ silent: true });
        pendingVisionModeRef.current = 'ocr';
        setLastCameraCaption('');
        setCameraMode('ocr');
        return { skipSpeak: false };
      }
      if (type === 'open_code_help') {
        clearWakeResumeTimer();
        speech.stopWakeWordListening();
        stopLiveMode({ silent: true });
        setCodeHelpOpen(true);
        return { skipSpeak: false };
      }
      if (type === 'open_tasks') {
        setActiveTab('tasks');
        return { skipSpeak: false };
      }
      if (type === 'open_history') {
        setActiveTab('history');
        return { skipSpeak: false };
      }
      if (type === 'open_settings') {
        stopLiveMode({ silent: true });
        setSettingsOpen(true);
        return { skipSpeak: false };
      }
      if (type === 'switch_malayalam' || type === 'switch_english') {
        const nextLang = type === 'switch_malayalam' ? 'ml-IN' : 'en-US';
        setVoiceSettings((prev) => {
          const next = { ...prev, language: nextLang, voiceName: '' };
          try {
            window.localStorage.setItem(
              STORAGE_KEYS.voiceSettings,
              JSON.stringify(next)
            );
          } catch {
            // Ignore storage errors.
          }
          return next;
        });
        return { skipSpeak: false, languageOverride: nextLang };
      }
      if (type === 'switch_theme') {
        if (arg && THEMES.some((t) => t.id === arg)) {
          setTheme(arg);
        } else {
          handleToggleThemeQuick();
        }
        return { skipSpeak: false };
      }

      const safeUrl = getSafeActionUrl(clientAction.url);
      if (safeUrl) {
        if (safeUrl.startsWith('https:')) {
          const win = window.open(safeUrl, '_blank', 'noopener,noreferrer');
          if (!win) {
            setPendingActionLink({ label: label || 'Link', url: safeUrl });
            showToast(`Tap Open ${label || 'Link'} to launch.`);
          } else {
            setPendingActionLink(null);
          }
        } else {
          // tel: / sms: deep links
          setPendingActionLink({ label: label || 'Dialer', url: safeUrl });
          try {
            window.location.href = safeUrl;
          } catch {
            // Leave fallback link visible.
          }
        }
      }
      return { skipSpeak: false };
    },
    [clearWakeResumeTimer, handleToggleThemeQuick, showToast, speech, stopLiveMode]
  );

  const sendAssistQuery = useCallback(
    async (rawText, kind = 'text') => {
      const query = String(rawText ?? '').trim();
      if (!query) return;

      setActiveTab('assist');
      setIsLoading(true);
      setStatusLabel('Thinking');
      setLatestPrompt(query);
      setPendingActionLink(null);

      try {
        const result = await apiClient.sendAssistQuery(query, {
          provider: aiProvider,
          language: voiceSettings.language,
        });
        setBackendConnected(true);
        setLatestReply(result.reply);
        if (result.provider) setLastProvider(result.provider);
        setStatusLabel('Ready');
        setIsLoading(false);
        const actionOutcome = result.clientAction
          ? executeClientAction(result.clientAction)
          : { skipSpeak: false };
        if (result.requiresConfirmation) {
          const confirmed = await apiClient.resolvePendingAction('confirm');
          setRequiresConfirmation(false);
          setPendingDescription(null);
          setLatestReply(confirmed.reply);
          recordHistory({
            kind,
            prompt: query,
            reply: confirmed.reply,
            meta: result.provider,
          });
          if (confirmed.tasksChanged) fetchTasks();
          await speech.speak(confirmed.reply, {
            force: kind === 'voice' || liveModeRef.current,
          });
        } else {
          setRequiresConfirmation(false);
          setPendingDescription(null);
          recordHistory({
            kind,
            prompt: query,
            reply: result.reply,
            meta: result.provider,
          });
          if (result.tasksChanged) fetchTasks();
          if (!actionOutcome.skipSpeak) {
            await speech.speak(result.reply, {
              force: kind === 'voice' || liveModeRef.current,
              languageOverride: actionOutcome.languageOverride || null,
            });
          }
        }
        if (liveModeRef.current) {
          liveSilenceCountRef.current = 0;
          scheduleLiveResume(180);
        } else if (wakeArmedRef.current) {
          scheduleWakeResume(240);
        }
      } catch (err) {
        if (err instanceof GlideApiException && err.isNetwork) {
          setBackendConnected(false);
        }
        const msg =
          err?.message ||
          `Could not reach the Glide backend at ${apiClient.baseUrl}. Make sure the server is running.`;
        setReplyState(msg, { prompt: query, kind: 'error' });
        await speech.speak(msg, { force: liveModeRef.current });
        if (liveModeRef.current) {
          stopLiveMode({ silent: true });
        } else if (wakeArmedRef.current) {
          scheduleWakeResume(400);
        }
      }
    },
    [
      apiClient,
      aiProvider,
      voiceSettings.language,
      executeClientAction,
      fetchTasks,
      recordHistory,
      scheduleLiveResume,
      scheduleWakeResume,
      setReplyState,
      speech,
      stopLiveMode,
    ]
  );

  sendAssistQueryRef.current = sendAssistQuery;

  async function handleCreateTask(title) {
    const cleaned = title.trim();
    if (!cleaned || isCreatingTask) return false;
    setIsCreatingTask(true);
    try {
      const res = await apiClient.createTask(cleaned);
      setBackendConnected(true);
      setTasks((prev) => [res.task, ...prev]);
      setLatestReply(res.reply);
      setStatusLabel('Ready');
      recordHistory({
        kind: 'task',
        prompt: `Add task: ${cleaned}`,
        reply: res.reply,
      });
      showToast('Task added.');
      speech.speak(res.reply);
      return true;
    } catch (err) {
      if (err instanceof GlideApiException && err.isNetwork) {
        setBackendConnected(false);
      }
      const msg = err?.message || 'Unable to add task right now.';
      showToast(msg, true);
      if (err instanceof GlideApiException) speech.speak(msg);
      return false;
    } finally {
      setIsCreatingTask(false);
    }
  }

  async function handleToggleTask(task) {
    if (busyTaskIds.has(task.id)) return;
    speech.stopSpeaking();
    setBusyTaskIds((prev) => new Set(prev).add(task.id));
    try {
      const res = await apiClient.toggleTask(task.id);
      setBackendConnected(true);
      setTasks((prev) => prev.map((t) => (t.id === res.task.id ? res.task : t)));
      setLatestReply(res.reply);
      setStatusLabel('Ready');
      recordHistory({ kind: 'task', reply: res.reply });
      await speech.speak(res.reply);
    } catch (err) {
      if (err instanceof GlideApiException && err.isNetwork) {
        setBackendConnected(false);
      }
      const msg = err?.message || 'Unable to update task right now.';
      showToast(msg, true);
      await speech.speak(msg);
    } finally {
      setBusyTaskIds((prev) => {
        const next = new Set(prev);
        next.delete(task.id);
        return next;
      });
    }
  }

  async function handleRequestDeleteTask(task) {
    if (busyTaskIds.has(task.id)) return;
    speech.stopSpeaking();
    setBusyTaskIds((prev) => new Set(prev).add(task.id));
    try {
      const first = await apiClient.requestDeleteTask(task.id);
      const outcome = first.requiresConfirmation
        ? await apiClient.resolvePendingAction('confirm')
        : first;
      setBackendConnected(true);
      setRequiresConfirmation(false);
      setPendingDescription(null);
      setTasks((prev) => prev.filter((t) => t.id !== task.id));
      setLatestReply(outcome.reply);
      setStatusLabel('Ready');
      recordHistory({ kind: 'task', reply: outcome.reply });
      showToast(outcome.reply);
      await speech.speak(outcome.reply);
    } catch (err) {
      if (err instanceof GlideApiException && err.isNetwork) {
        setBackendConnected(false);
      }
      const msg = err?.message || 'Unable to delete task right now.';
      showToast(msg, true);
      await speech.speak(msg);
    } finally {
      setBusyTaskIds((prev) => {
        const next = new Set(prev);
        next.delete(task.id);
        return next;
      });
    }
  }

  async function handleRequestClearCompleted() {
    speech.stopSpeaking();
    setIsLoading(true);
    setStatusLabel('Clearing');
    try {
      const first = await apiClient.requestClearCompleted();
      const outcome = first.requiresConfirmation
        ? await apiClient.resolvePendingAction('confirm')
        : first;
      setBackendConnected(true);
      setIsLoading(false);
      setRequiresConfirmation(false);
      setPendingDescription(null);
      setLatestReply(outcome.reply);
      setStatusLabel('Ready');
      recordHistory({ kind: 'task', reply: outcome.reply });
      await fetchTasks();
      showToast(outcome.reply);
      await speech.speak(outcome.reply);
    } catch (err) {
      if (err instanceof GlideApiException && err.isNetwork) {
        setBackendConnected(false);
      }
      const msg = err?.message || 'Unable to clear completed tasks right now.';
      setReplyState(msg, { kind: 'error' });
      await speech.speak(msg);
    }
  }

  async function handleResolvePendingAction(endpoint) {
    speech.stopSpeaking();
    setIsLoading(true);
    setStatusLabel(endpoint === 'confirm' ? 'Confirming' : 'Cancelling');
    try {
      const res = await apiClient.resolvePendingAction(endpoint);
      setBackendConnected(true);
      setRequiresConfirmation(false);
      setPendingDescription(null);
      setLatestReply(res.reply);
      setStatusLabel('Ready');
      setIsLoading(false);
      recordHistory({ kind: 'task', reply: res.reply });
      if (res.tasksChanged) await fetchTasks();
      await speech.speak(res.reply);
    } catch (err) {
      if (err instanceof GlideApiException && err.isNetwork) {
        setBackendConnected(false);
      }
      const msg =
        err?.message || 'Unable to complete confirmation request right now.';
      setReplyState(msg, { kind: 'error' });
      await speech.speak(msg);
    }
  }

  async function handleDocumentSelected(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;

    if (file.size === 0) {
      const msg = 'The selected file was empty.';
      setReplyState(msg, { kind: 'error' });
      await speech.speak(msg);
      return;
    }

    setActiveTab('assist');
    setIsLoading(true);
    setStatusLabel('Reading');
    setLatestPrompt(`Uploaded ${file.name}`);

    try {
      const result = await apiClient.uploadDocument(file, {
        provider: aiProvider,
        language: voiceSettings.language,
      });
      setBackendConnected(true);
      setActiveDocument(result.document);
      setLatestReply(result.summary);
      setStatusLabel('Ready');
      setIsLoading(false);
      recordHistory({
        kind: 'document',
        prompt: `Document: ${result.document.name}`,
        reply: result.summary,
      });
      await speech.speak(result.summary);
    } catch (err) {
      if (err instanceof GlideApiException && err.isNetwork) {
        setBackendConnected(false);
      }
      const msg =
        err?.message ||
        'Unable to read that document. Please check that the server is reachable.';
      setReplyState(msg, { kind: 'error' });
      await speech.speak(msg);
    }
  }

  async function handleClearDocument() {
    speech.stopSpeaking();
    try {
      const reply = await apiClient.clearDocument();
      setBackendConnected(true);
      setActiveDocument(null);
      setLatestReply(reply);
      setStatusLabel('Ready');
      recordHistory({ kind: 'document', reply });
      showToast('Document removed.');
      await speech.speak(reply);
    } catch (err) {
      if (err instanceof GlideApiException && err.isNetwork) {
        setBackendConnected(false);
      }
      const msg = err?.message || 'Unable to clear the active document.';
      showToast(msg, true);
      await speech.speak(msg);
    }
  }

  function handleOpenVision(mode) {
    clearWakeResumeTimer();
    speech.stopWakeWordListening();
    stopLiveMode();
    pendingVisionModeRef.current = mode;
    setLastCameraCaption('');
    setCameraMode(mode);
  }

  function handleCameraModeChange(nextMode) {
    pendingVisionModeRef.current = nextMode;
    setCameraMode(nextMode);
  }

  function handlePickGalleryFromCamera() {
    setCameraMode(null);
    const input = imageInputRef.current;
    if (!input) return;
    input.removeAttribute('capture');
    input.click();
  }

  const analyzeVisionFile = useCallback(
    async (file, { mode, keepCameraOpen = false } = {}) => {
      if (!file || file.size === 0) {
        const msg = 'The selected image was empty.';
        setReplyState(msg, { kind: 'error' });
        await speech.speak(msg);
        return;
      }

      const activeMode = mode || pendingVisionModeRef.current;
      const promptLabel =
        activeMode === 'scene'
          ? `Scene (${file.name || 'photo'})`
          : `Read text (${file.name || 'photo'})`;

      if (!keepCameraOpen) {
        setCameraMode(null);
        setActiveTab('assist');
      }
      setIsLoading(true);
      setStatusLabel(activeMode === 'scene' ? 'Describing' : 'Reading');
      setLatestPrompt(promptLabel);

      try {
        const reply = await apiClient.analyzeVision({
          mode: activeMode,
          file,
          language: voiceSettings.language,
        });
        setBackendConnected(true);
        setLatestReply(reply);
        setLastCameraCaption(reply);
        setLastProvider('gemini');
        setStatusLabel('Ready');
        setIsLoading(false);
        recordHistory({
          kind: activeMode === 'scene' ? 'scene' : 'ocr',
          prompt: promptLabel,
          reply,
        });
        await speech.speak(reply, { force: keepCameraOpen });
      } catch (err) {
        if (err instanceof GlideApiException && err.isNetwork) {
          setBackendConnected(false);
        }
        const msg =
          err?.message || 'Unable to analyze the selected image right now.';
        setLastCameraCaption(msg);
        setReplyState(msg, { prompt: promptLabel, kind: 'error' });
        await speech.speak(msg, { force: keepCameraOpen });
      }
    },
    [apiClient, voiceSettings.language, recordHistory, setReplyState, speech]
  );

  async function handleImageSelected(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    await analyzeVisionFile(file, {
      mode: pendingVisionModeRef.current,
      keepCameraOpen: false,
    });
  }

  async function handleCopyText(text, label = 'Copied.') {
    if (!String(text ?? '').trim()) return;
    try {
      await navigator.clipboard.writeText(text);
      showToast(label);
      speech.speak(label);
    } catch {
      showToast('Clipboard copy failed.', true);
    }
  }

  const startLiveListen = useCallback(() => {
    if (!liveModeRef.current) return;
    clearLiveResumeTimer();
    setStatusLabel('Listening');
    setMainMicActive(true);

    const started = speech.startListening({
      pauseMs: 850,
      maxListenMs: 30000,
      onFinal: (transcript) => {
        setMainMicActive(false);
        liveSilenceCountRef.current = 0;
        sendAssistQuery(transcript, 'voice');
      },
      onEnd: ({ submitted, errorCode } = {}) => {
        setMainMicActive(false);
        if (!liveModeRef.current) {
          setStatusLabel((prev) => (prev === 'Listening' ? 'Ready' : prev));
          return;
        }
        if (submitted) return;

        // Fatal mic/permission errors stop Live mode cleanly.
        if (
          errorCode === 'not-allowed' ||
          errorCode === 'service-not-allowed' ||
          errorCode === 'audio-capture'
        ) {
          const msg = 'Microphone access is unavailable. Live Voice stopped.';
          stopLiveMode({ silent: true });
          setReplyState(msg, { kind: 'error' });
          speech.speak(msg, { force: true });
          return;
        }

        // Gentle retry on silence, capped at 3 attempts so battery/mic don't hang forever.
        liveSilenceCountRef.current += 1;
        if (liveSilenceCountRef.current <= 3) {
          setStatusLabel('Listening');
          scheduleLiveResume(400);
        } else {
          stopLiveMode({ silent: true });
          showToast('Live Voice paused after silence.');
        }
      },
    });

    if (!started) {
      stopLiveMode({ silent: true });
      const msg =
        'Microphone speech recognition is unavailable or permission was denied. You can type your request below.';
      setReplyState(msg, { kind: 'error' });
      speech.speak(msg, { force: true });
    }
  }, [clearLiveResumeTimer, scheduleLiveResume, sendAssistQuery, setReplyState, showToast, speech, stopLiveMode]);

  startLiveListenRef.current = startLiveListen;

  const startWakeListen = useCallback(() => {
    if (
      !wakeArmedRef.current ||
      liveModeRef.current ||
      cameraModeRef.current ||
      codeHelpOpenRef.current
    ) {
      return false;
    }

    const started = speech.startWakeWordListening({
      onWake: (inlineCommand) => {
        if (!wakeArmedRef.current) return;
        setActiveTab('assist');
        if (inlineCommand && inlineCommand.trim()) {
          sendAssistQueryRef.current?.(inlineCommand, 'voice');
          return;
        }
        setStatusLabel('Listening');
        setMainMicActive(true);
        clearWakeResumeTimer();
        wakeResumeTimerRef.current = setTimeout(() => {
          wakeResumeTimerRef.current = null;
          if (!wakeArmedRef.current && !liveModeRef.current) return;
          const ok = speech.startListening({
            pauseMs: 950,
            maxListenMs: 20000,
            onFinal: (transcript) => {
              setMainMicActive(false);
              sendAssistQueryRef.current?.(transcript, 'voice');
            },
            onEnd: ({ submitted } = {}) => {
              setMainMicActive(false);
              if (!submitted) {
                setStatusLabel('Ready');
                if (wakeArmedRef.current) scheduleWakeResume(300);
              }
            },
            onError: () => {
              setMainMicActive(false);
              setStatusLabel('Ready');
              if (wakeArmedRef.current) scheduleWakeResume(500);
            },
          });
          if (!ok) {
            setMainMicActive(false);
            setStatusLabel('Ready');
            if (wakeArmedRef.current) scheduleWakeResume(600);
          }
        }, 160);
      },
      onError: (errCode) => {
        disarmWakeWord({ silent: true });
        const msg =
          errCode === 'not-allowed' || errCode === 'service-not-allowed'
            ? 'Microphone permission denied. Hey Glide AI stopped.'
            : 'Wake word stopped because the microphone became unavailable.';
        showToast(msg, true);
      },
    });
    return started;
  }, [clearWakeResumeTimer, disarmWakeWord, scheduleWakeResume, showToast, speech]);

  startWakeListenRef.current = startWakeListen;

  function handleToggleWakeWord() {
    if (wakeArmedRef.current) {
      disarmWakeWord();
      try {
        window.localStorage.setItem(STORAGE_KEYS.wakeWord, '0');
      } catch {
        // Ignore storage errors.
      }
      showToast('Hey Glide AI turned off.');
      return;
    }

    if (liveModeRef.current) {
      stopLiveMode({ silent: true });
    }
    speech.stopSpeaking();
    setActiveTab('assist');
    wakeArmedRef.current = true;
    const ok = startWakeListen();
    if (!ok) {
      wakeArmedRef.current = false;
      const msg =
        'Wake word needs browser speech recognition (Chrome or Edge).';
      showToast(msg, true);
      setReplyState(msg, { kind: 'error' });
      return;
    }
    setIsWakeArmed(true);
    try {
      window.localStorage.setItem(STORAGE_KEYS.wakeWord, '1');
    } catch {
      // Ignore storage errors.
    }
    showToast('Listening for "Hey Glide AI" while this tab is open.');
  }

  function handleToggleLiveVoice() {
    if (liveModeRef.current) {
      stopLiveMode();
      showToast('Live Voice ended.');
      if (wakeArmedRef.current) scheduleWakeResume(260);
      return;
    }
    clearWakeResumeTimer();
    speech.stopWakeWordListening();
    speech.stopSpeaking();
    setActiveTab('assist');
    liveModeRef.current = true;
    liveSilenceCountRef.current = 0;
    setIsLiveMode(true);
    showToast('Live Voice started.');
    startLiveListen();
  }

  async function handleTapToTalk() {
    speech.stopSpeaking();
    clearLiveResumeTimer();

    if (liveModeRef.current && speech.isSpeaking) {
      // Barge-in during Live mode: immediately listen again.
      startLiveListen();
      return;
    }

    if (isLoading && !liveModeRef.current) return;

    if (mainMicActive && speech.isListening) {
      setMainMicActive(false);
      setStatusLabel('Ready');
      speech.stopListening();
      return;
    }

    if (liveModeRef.current) {
      startLiveListen();
      return;
    }

    setActiveTab('assist');
    setStatusLabel('Listening');
    setMainMicActive(true);

    const started = speech.startListening({
      onFinal: (transcript) => {
        setMainMicActive(false);
        sendAssistQuery(transcript, 'voice');
      },
      onEnd: () => {
        setMainMicActive(false);
        setStatusLabel((prev) => (prev === 'Listening' ? 'Ready' : prev));
        if (wakeArmedRef.current) scheduleWakeResume(300);
      },
      onError: () => {
        setMainMicActive(false);
        setStatusLabel('Ready');
        if (wakeArmedRef.current) scheduleWakeResume(500);
      },
    });

    if (!started) {
      setMainMicActive(false);
      const msg =
        'Microphone speech recognition is unavailable or permission was denied. You can type your request below.';
      setReplyState(msg, { kind: 'error' });
      await speech.speak(msg);
    }
  }

  async function handleSubmitTyped(e) {
    e.preventDefault();
    const cleaned = typedPrompt.trim();
    if (!cleaned || isLoading) return;
    stopLiveMode();
    setTypedPrompt('');
    await sendAssistQuery(cleaned, 'text');
  }

  function handleToggleLanguageQuick() {
    const nextLang =
      normalizeVoiceLanguage(voiceSettings.language) === 'ml-IN'
        ? 'en-US'
        : 'ml-IN';
    const nextVoice = {
      ...voiceSettings,
      language: nextLang,
      voiceName: '',
    };
    setVoiceSettings(nextVoice);
    try {
      window.localStorage.setItem(
        STORAGE_KEYS.voiceSettings,
        JSON.stringify(nextVoice)
      );
    } catch {
      // Ignore storage errors.
    }
    if (
      !latestPrompt &&
      (latestReply === INITIAL_REPLY ||
        latestReply === getInitialReply('ml-IN'))
    ) {
      setLatestReply(getInitialReply(nextLang));
    }
    const isMl = nextLang === 'ml-IN';
    showToast(
      isMl
        ? speech.hasMalayalamVoice
          ? 'Malayalam voice enabled.'
          : 'Malayalam mode on (text + mic).'
        : 'English voice enabled.'
    );
    speech.speak(isMl ? 'നമസ്കാരം' : 'English voice enabled.', {
      force: true,
      languageOverride: nextLang,
    });
  }

  function handleSaveSettings(newUrl, newVoice, newRetention, newAiProvider) {
    const urlChanged = newUrl !== backendUrl;
    const retentionChanged = newRetention && newRetention !== historyRetention;
    const providerChanged = newAiProvider && newAiProvider !== aiProvider;
    setBackendUrl(newUrl);
    setVoiceSettings(newVoice);

    if (providerChanged) {
      setAiProvider(newAiProvider);
      setLastProvider(null);
    }

    if (retentionChanged) {
      setHistoryRetention(newRetention);
      setHistory((prev) => pruneHistoryEntries(prev, newRetention));
    }

    try {
      window.localStorage.setItem(STORAGE_KEYS.backendUrl, newUrl);
      window.localStorage.setItem(
        STORAGE_KEYS.voiceSettings,
        JSON.stringify(newVoice)
      );
      if (newRetention) {
        window.localStorage.setItem(
          STORAGE_KEYS.historyRetention,
          newRetention
        );
      }
      if (newAiProvider) {
        window.localStorage.setItem(STORAGE_KEYS.aiProvider, newAiProvider);
      }
    } catch {
      // Ignore storage errors.
    }

    if (urlChanged) {
      apiClient.setBaseUrl(newUrl);
      setBackendConnected(false);
      setLastHealth(null);
    }

    if (providerChanged) {
      showToast(`AI model set to ${friendlyProvider(newAiProvider)}.`);
    } else if (retentionChanged) {
      const opt = getRetentionOption(newRetention);
      showToast(
        opt.ms == null
          ? 'Settings saved. History kept until cleared.'
          : `Settings saved. History kept for ${opt.label}.`
      );
    } else {
      showToast('Settings saved.');
    }
    const isMl = normalizeVoiceLanguage(newVoice.language) === 'ml-IN';
    if (
      !latestPrompt &&
      (latestReply === INITIAL_REPLY ||
        latestReply === getInitialReply('ml-IN'))
    ) {
      setLatestReply(getInitialReply(newVoice.language));
    }
    speech.speak(
      isMl ? 'സെറ്റിംഗുകൾ സേവ് ചെയ്തു.' : 'Settings saved. Checking connection.',
      {
        force: true,
        rateOverride: newVoice.speechRateMultiplier,
        languageOverride: newVoice.language,
      }
    );
    setTimeout(() => loadInitialState(), 0);
  }

  const isListeningMain = mainMicActive && speech.isListening;
  const isAudioActive = speech.isSpeaking || speech.isListening || isLiveMode;
  const activeTaskCount = tasks.filter((t) => !t.completed).length;

  let voiceState = 'ready';
  if (isListeningMain) voiceState = 'listening';
  else if (speech.isSpeaking) voiceState = 'speaking';
  else if (isLoading) voiceState = 'thinking';
  else if (!backendConnected) voiceState = 'offline';

  let displayStatusLabel = 'Ready';
  if (speech.isSpeaking) displayStatusLabel = 'Speaking';
  else if (isListeningMain) displayStatusLabel = 'Listening';
  else if (isLoading) displayStatusLabel = statusLabel;
  else if (!backendConnected) displayStatusLabel = 'Offline';

  const statusTooltip = backendConnected
    ? lastHealth?.latencyMs != null
      ? `Connected (${lastHealth.latencyMs} ms)`
      : `Connected to ${backendUrl}`
    : `Cannot reach ${backendUrl}`;

  const renderSegNav = (className = '') => (
    <nav className={`seg-nav ${className}`.trim()} aria-label="Workspace">
      <button
        type="button"
        className={`seg-tab${activeTab === 'assist' ? ' active' : ''}`}
        aria-current={activeTab === 'assist' ? 'page' : undefined}
        onClick={() => setActiveTab('assist')}
      >
        Assist
      </button>
      <button
        type="button"
        className={`seg-tab${activeTab === 'tasks' ? ' active' : ''}`}
        aria-current={activeTab === 'tasks' ? 'page' : undefined}
        onClick={() => setActiveTab('tasks')}
      >
        Tasks
        {activeTaskCount > 0 && (
          <span className="seg-badge">{activeTaskCount}</span>
        )}
      </button>
      <button
        type="button"
        className={`seg-tab${activeTab === 'history' ? ' active' : ''}`}
        aria-current={activeTab === 'history' ? 'page' : undefined}
        onClick={() => setActiveTab('history')}
      >
        History
        {history.length > 0 && (
          <span className="seg-badge">{history.length}</span>
        )}
      </button>
    </nav>
  );

  const confirmBanner = requiresConfirmation && pendingDescription && (
    <ConfirmationBanner
      description={pendingDescription}
      isLoading={isLoading}
      onConfirm={() => handleResolvePendingAction('confirm')}
      onCancel={() => handleResolvePendingAction('cancel')}
    />
  );

  const docBanner = activeDocument && (
    <ActiveDocumentBanner
      document={activeDocument}
      isLoading={isLoading}
      onClear={handleClearDocument}
      onAskAboutDoc={() => {
        speech.stopSpeaking();
        setCodeHelpOpen(true);
      }}
    />
  );

  return (
    <div className="glide-shell">
      <input
        ref={docInputRef}
        type="file"
        hidden
        onChange={handleDocumentSelected}
      />
      <input
        ref={imageInputRef}
        type="file"
        accept="image/*"
        hidden
        onChange={handleImageSelected}
      />

      <header className="glide-header">
        <div className="header-brand-group">
          <GlideBrandMark size={28} />
          <h1 className="glide-title">Glide</h1>
          <button
            type="button"
            className={`conn-dot-btn ${backendConnected ? 'online' : 'offline'}`}
            title={statusTooltip}
            aria-label={statusTooltip}
            onClick={() => {
              stopLiveMode();
              setSettingsOpen(true);
            }}
          >
            <span className="conn-dot" aria-hidden="true" />
            <span className="conn-label">
              {backendConnected ? 'Online' : 'Offline'}
            </span>
          </button>
        </div>

        {renderSegNav('desktop-only')}

        <div className="header-actions">
          <button
            type="button"
            className="icon-btn"
            title={`Theme: ${theme} (click to switch)`}
            aria-label={`Switch theme. Current theme is ${theme}`}
            onClick={handleToggleThemeQuick}
          >
            {theme === 'graphite' ? <Sun size={18} /> : <Moon size={18} />}
          </button>

          <button
            type="button"
            className="icon-btn"
            title="Settings"
            aria-label="Settings"
            onClick={() => {
              stopLiveMode();
              setSettingsOpen(true);
            }}
          >
            <Settings size={18} />
          </button>

          <button
            type="button"
            className={`stop-pill${isAudioActive ? ' active' : ''}`}
            aria-label="Stop speaking immediately, or press Escape"
            onClick={handleUniversalStop}
          >
            <Square size={12} fill="currentColor" aria-hidden="true" />
            <span>Stop</span>
          </button>
        </div>
      </header>

      <div className="mobile-nav-bar">{renderSegNav()}</div>

      <main className="glide-main">
        {activeTab === 'assist' && (
          <div className="assist-canvas" key="assist">
            <ReplyStageCard
              voiceState={voiceState}
              statusLabel={displayStatusLabel}
              latestReply={latestReply}
              latestPrompt={latestPrompt}
              recognizedWords={speech.recognizedWords}
              lastProvider={lastProvider}
              selectedProvider={aiProvider}
              voiceLanguage={voiceSettings.language}
              isLoading={isLoading}
              isLiveMode={isLiveMode}
              isWakeArmed={isWakeArmed}
              pendingActionLink={pendingActionLink}
              backendConnected={backendConnected}
              onOrbClick={handleTapToTalk}
              onToggleLive={handleToggleLiveVoice}
              onToggleWake={handleToggleWakeWord}
              onToggleLanguage={handleToggleLanguageQuick}
              onDismissActionLink={() => setPendingActionLink(null)}
              onReplay={() => speech.speak(latestReply, { force: true })}
              onCopy={() => handleCopyText(latestReply)}
              onRetryConnection={loadInitialState}
              onOpenSettings={() => {
                stopLiveMode();
                setSettingsOpen(true);
              }}
            />

            {(docBanner || confirmBanner) && (
              <div className="inline-banners">
                {confirmBanner}
                {docBanner}
              </div>
            )}

            <ActionTilesGrid
              isBusy={isLoading}
              activeDocument={activeDocument}
              onReadDoc={() => {
                stopLiveMode();
                docInputRef.current?.click();
              }}
              onScene={() => handleOpenVision('scene')}
              onReadText={() => handleOpenVision('ocr')}
              onCodeHelp={() => {
                clearWakeResumeTimer();
                speech.stopWakeWordListening();
                stopLiveMode();
                setCodeHelpOpen(true);
              }}
            />
          </div>
        )}

        {activeTab === 'tasks' && (
          <div className="page-canvas" key="tasks">
            {confirmBanner && (
              <div style={{ marginBottom: 18 }}>{confirmBanner}</div>
            )}
            <TasksPanel
              tasks={tasks}
              filter={taskFilter}
              isRefreshing={isRefreshingTasks}
              isCreatingTask={isCreatingTask}
              isBusy={isLoading}
              busyTaskIds={busyTaskIds}
              onFilterChanged={setTaskFilter}
              onRefresh={() => fetchTasks({ userTriggered: true })}
              onCreateTask={handleCreateTask}
              onToggleTask={handleToggleTask}
              onRequestDeleteTask={handleRequestDeleteTask}
              onRequestClearCompleted={handleRequestClearCompleted}
            />
          </div>
        )}

        {activeTab === 'history' && (
          <div className="page-canvas" key="history">
            <ActivityTabPanel
              entries={history}
              retentionId={historyRetention}
              onOpenSettings={() => {
                stopLiveMode();
                setSettingsOpen(true);
              }}
              onSpeak={(text) => speech.speak(text, { force: true })}
              onCopy={(text) => handleCopyText(text)}
              onClear={() => {
                setHistory([]);
                try {
                  window.localStorage.removeItem(STORAGE_KEYS.history);
                } catch {
                  // Ignore storage errors.
                }
                showToast('History cleared.');
              }}
            />
          </div>
        )}
      </main>

      <footer className="glide-dock">
        <form className="composer-pill" onSubmit={handleSubmitTyped}>
          <input
            id="prompt-input"
            name="prompt"
            type="text"
            className="composer-input"
            value={typedPrompt}
            onChange={(e) => setTypedPrompt(e.target.value)}
            placeholder="Ask Glide anything…"
            aria-label="Type a request for Glide"
          />

          <button
            type="submit"
            className="composer-send-btn"
            disabled={isLoading || !typedPrompt.trim()}
            title="Send"
            aria-label="Send message"
          >
            <ArrowUp size={18} strokeWidth={2.2} />
          </button>

          <button
            type="button"
            className={`composer-mic-btn${isListeningMain ? ' listening' : ''}`}
            disabled={isLoading}
            onClick={handleTapToTalk}
            aria-label={
              isListeningMain
                ? 'Listening. Tap to stop and send'
                : 'Tap to talk'
            }
          >
            {isListeningMain ? (
              <>
                <VoiceWaveformBars
                  voiceState="listening"
                  color="#ffffff"
                  height={16}
                />
                <span className="mic-btn-label">Send</span>
              </>
            ) : (
              <>
                <Mic size={19} strokeWidth={2.2} aria-hidden="true" />
                <span className="mic-btn-label">Talk</span>
              </>
            )}
          </button>
        </form>
        <div className="dock-footnote">
          Press Esc to stop speaking · Click the theme icon to switch Ivory, Graphite, or Sand
        </div>
      </footer>

      <LiveCameraModal
        open={Boolean(cameraMode)}
        mode={cameraMode || 'scene'}
        isBusy={isLoading}
        isSpeaking={speech.isSpeaking}
        lastCaption={lastCameraCaption}
        onModeChange={handleCameraModeChange}
        onCapture={analyzeVisionFile}
        onPickGallery={handlePickGalleryFromCamera}
        onClose={() => {
          setCameraMode(null);
          if (wakeArmedRef.current) scheduleWakeResume(300);
        }}
        onSpeak={(text) => speech.speak(text, { force: true })}
      />

      <CodeHelpSheet
        open={codeHelpOpen}
        apiClient={apiClient}
        aiProvider={aiProvider}
        voiceLanguage={voiceSettings.language}
        activeDocName={activeDocument?.name ?? null}
        onSpeak={(text) => speech.speak(text)}
        onStopSpeaking={speech.stopSpeaking}
        startListening={speech.startListening}
        stopListening={speech.stopListening}
        cancelListening={speech.cancelListening}
        isSpeaking={speech.isSpeaking}
        onResultRecorded={(question, summary) => {
          setBackendConnected(true);
          setLatestPrompt(`Code: ${question}`);
          setLatestReply(summary);
          setActiveTab('assist');
          recordHistory({
            kind: 'code',
            prompt: `Code: ${question}`,
            reply: summary,
          });
        }}
        onClose={() => {
          setCodeHelpOpen(false);
          if (wakeArmedRef.current) scheduleWakeResume(300);
        }}
      />

      <SettingsDialog
        open={settingsOpen}
        initialUrl={backendUrl}
        defaultUrl={DEFAULT_BACKEND_URL}
        initialVoiceSettings={voiceSettings}
        getVoicesForLanguage={speech.getVoicesForLanguage}
        isWakeArmed={isWakeArmed}
        onToggleWake={handleToggleWakeWord}
        initialAiProvider={aiProvider}
        initialHistoryRetention={historyRetention}
        initialHealth={lastHealth}
        theme={theme}
        onThemeChange={(newTheme) => {
          setTheme(newTheme);
          const found = THEMES.find((t) => t.id === newTheme);
          if (found) showToast(`${found.label} theme`);
        }}
        onValidationError={(msg) => speech.speak(msg, { force: true })}
        onTestVoice={(multiplier, voiceName, language) =>
          speech.speak(getVoiceSampleText(language, multiplier), {
            force: true,
            rateOverride: multiplier,
            voiceNameOverride: voiceName || null,
            languageOverride: language || null,
          })
        }
        onSave={handleSaveSettings}
        onClose={() => setSettingsOpen(false)}
      />

      <Toast toast={toast} />
    </div>
  );
}
