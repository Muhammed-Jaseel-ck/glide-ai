import { ArrowUp, Mic, Settings, Sparkles, Square } from 'lucide-react';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ActionTilesGrid,
  ImageSourcePicker,
} from './components/ActionTilesGrid.jsx';
import { CodeHelpSheet } from './components/CodeHelpSheet.jsx';
import {
  ActiveDocumentBanner,
  ConfirmationBanner,
} from './components/ConfirmationBanner.jsx';
import { HistorySheet, RecentActivityCard } from './components/HistorySheet.jsx';
import { ReplyStageCard } from './components/ReplyStageCard.jsx';
import { SettingsDialog } from './components/SettingsDialog.jsx';
import { TasksPanel } from './components/TasksPanel.jsx';
import { Toast } from './components/Toast.jsx';
import { GlideBrandMark, VoiceWaveformBars } from './components/VoiceOrb.jsx';
import { useSpeech } from './hooks/useSpeech.js';
import { GlideApiClient, GlideApiException } from './services/glideApiClient.js';
import {
  DEFAULT_BACKEND_URL,
  DESKTOP_BREAKPOINT,
  INITIAL_REPLY,
  INITIAL_VOICE_SETTINGS,
  MAX_HISTORY_ENTRIES,
  STORAGE_KEYS,
  cleanServerUrl,
  validateServerUrl,
} from './utils/glideModels.js';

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
      };
    }
  } catch {
    // Ignore storage errors.
  }
  return INITIAL_VOICE_SETTINGS;
}

export default function App() {
  const [backendUrl, setBackendUrl] = useState(loadStoredBackendUrl);
  const [voiceSettings, setVoiceSettings] = useState(loadStoredVoiceSettings);
  const [lastHealth, setLastHealth] = useState(null);
  const [backendConnected, setBackendConnected] = useState(false);

  const [isLoading, setIsLoading] = useState(false);
  const [statusLabel, setStatusLabel] = useState('Ready');
  const [latestPrompt, setLatestPrompt] = useState(null);
  const [latestReply, setLatestReply] = useState(INITIAL_REPLY);
  const [lastProvider, setLastProvider] = useState(null);

  const [activeDocument, setActiveDocument] = useState(null);
  const [requiresConfirmation, setRequiresConfirmation] = useState(false);
  const [pendingDescription, setPendingDescription] = useState(null);

  const [tasks, setTasks] = useState([]);
  const [taskFilter, setTaskFilter] = useState('all');
  const [isRefreshingTasks, setIsRefreshingTasks] = useState(false);
  const [isCreatingTask, setIsCreatingTask] = useState(false);
  const [busyTaskIds, setBusyTaskIds] = useState(() => new Set());

  const [history, setHistory] = useState([]);
  const entryCounterRef = useRef(0);

  const [typedPrompt, setTypedPrompt] = useState('');
  const [toast, setToast] = useState(null);
  const toastTimerRef = useRef(null);

  const [settingsOpen, setSettingsOpen] = useState(false);
  const [historyOpen, setHistoryOpen] = useState(false);
  const [codeHelpOpen, setCodeHelpOpen] = useState(false);
  const [imagePickerMode, setImagePickerMode] = useState(null);
  const [isWide, setIsWide] = useState(() =>
    typeof window !== 'undefined' ? window.innerWidth >= DESKTOP_BREAKPOINT : true
  );
  const [mainMicActive, setMainMicActive] = useState(false);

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
    const onResize = () => setIsWide(window.innerWidth >= DESKTOP_BREAKPOINT);
    window.addEventListener('resize', onResize);
    return () => window.removeEventListener('resize', onResize);
  }, []);

  useEffect(() => {
    return () => {
      if (toastTimerRef.current) clearTimeout(toastTimerRef.current);
    };
  }, []);

  const showToast = useCallback((message, isError = false) => {
    if (toastTimerRef.current) clearTimeout(toastTimerRef.current);
    setToast({ message, isError });
    toastTimerRef.current = setTimeout(() => setToast(null), 2200);
  }, []);

  const recordHistory = useCallback(({ kind, reply, prompt = null, meta = null }) => {
    entryCounterRef.current += 1;
    const entry = {
      id: `entry_${entryCounterRef.current}`,
      kind,
      prompt,
      reply,
      meta,
      timestamp: new Date(),
    };
    setHistory((prev) => [entry, ...prev].slice(0, MAX_HISTORY_ENTRIES));
  }, []);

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
  }, [loadInitialState]);

  const handleUniversalStop = useCallback(() => {
    speech.stopSpeaking();
    if (speech.isListening) {
      speech.cancelListening();
      setMainMicActive(false);
      setStatusLabel('Ready');
    }
  }, [speech]);

  useEffect(() => {
    const onKeyDown = (e) => {
      if (e.key === 'Escape' && !settingsOpen && !historyOpen && !codeHelpOpen && !imagePickerMode) {
        handleUniversalStop();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [settingsOpen, historyOpen, codeHelpOpen, imagePickerMode, handleUniversalStop]);

  const sendAssistQuery = useCallback(
    async (rawText, kind = 'text') => {
      const query = String(rawText ?? '').trim();
      if (!query) return;

      setIsLoading(true);
      setStatusLabel('Thinking…');
      setLatestPrompt(query);

      try {
        const result = await apiClient.sendAssistQuery(query);
        setBackendConnected(true);
        setLatestReply(result.reply);
        if (result.provider) setLastProvider(result.provider);
        setStatusLabel('Ready');
        setIsLoading(false);
        setRequiresConfirmation(result.requiresConfirmation);
        setPendingDescription(
          result.requiresConfirmation
            ? result.pendingDescription ?? result.reply
            : null
        );
        recordHistory({
          kind,
          prompt: query,
          reply: result.reply,
          meta: result.provider,
        });
        if (result.tasksChanged) {
          await fetchTasks();
        }
        await speech.speak(result.reply);
      } catch (err) {
        if (err instanceof GlideApiException && err.isNetwork) {
          setBackendConnected(false);
        }
        const msg =
          err?.message ||
          `Could not reach the Glide backend at ${apiClient.baseUrl}. Make sure the server is running.`;
        setReplyState(msg, { prompt: query, kind: 'error' });
        await speech.speak(msg);
      }
    },
    [apiClient, fetchTasks, recordHistory, setReplyState, speech]
  );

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
      const staged = await apiClient.requestDeleteTask(task.id);
      setBackendConnected(true);
      setRequiresConfirmation(staged.requiresConfirmation);
      setPendingDescription(staged.pendingDescription);
      setLatestReply(staged.reply);
      setStatusLabel('Ready');
      await speech.speak(staged.reply);
    } catch (err) {
      if (err instanceof GlideApiException && err.isNetwork) {
        setBackendConnected(false);
      }
      const msg = err?.message || 'Unable to request task deletion right now.';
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
    setStatusLabel('Checking tasks…');
    try {
      const staged = await apiClient.requestClearCompleted();
      setBackendConnected(true);
      setIsLoading(false);
      setRequiresConfirmation(staged.requiresConfirmation);
      setPendingDescription(staged.pendingDescription);
      setLatestReply(staged.reply);
      setStatusLabel('Ready');
      await speech.speak(staged.reply);
    } catch (err) {
      if (err instanceof GlideApiException && err.isNetwork) {
        setBackendConnected(false);
      }
      const msg =
        err?.message || 'Unable to prepare clear completed action right now.';
      setReplyState(msg, { kind: 'error' });
      await speech.speak(msg);
    }
  }

  async function handleResolvePendingAction(endpoint) {
    speech.stopSpeaking();
    setIsLoading(true);
    setStatusLabel(endpoint === 'confirm' ? 'Confirming…' : 'Cancelling…');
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

    setIsLoading(true);
    setStatusLabel('Reading document…');
    setLatestPrompt(`Uploaded ${file.name}`);

    try {
      const result = await apiClient.uploadDocument(file);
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
      showToast('Active document removed.');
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
    speech.stopSpeaking();
    pendingVisionModeRef.current = mode;
    setImagePickerMode(mode);
  }

  function handlePickImageSource(source) {
    setImagePickerMode(null);
    const input = imageInputRef.current;
    if (!input) return;
    if (source === 'camera') {
      input.setAttribute('capture', 'environment');
    } else {
      input.removeAttribute('capture');
    }
    input.click();
  }

  async function handleImageSelected(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;

    if (file.size === 0) {
      const msg = 'The selected image was empty.';
      setReplyState(msg, { kind: 'error' });
      await speech.speak(msg);
      return;
    }

    const mode = pendingVisionModeRef.current;
    const promptLabel =
      mode === 'scene'
        ? `Scene description (${file.name || 'photo'})`
        : `Read text (${file.name || 'photo'})`;

    setIsLoading(true);
    setStatusLabel(mode === 'scene' ? 'Describing scene…' : 'Reading text…');
    setLatestPrompt(promptLabel);

    try {
      const reply = await apiClient.analyzeVision({ mode, file });
      setBackendConnected(true);
      setLatestReply(reply);
      setLastProvider('gemini');
      setStatusLabel('Ready');
      setIsLoading(false);
      recordHistory({
        kind: mode === 'scene' ? 'scene' : 'ocr',
        prompt: promptLabel,
        reply,
      });
      await speech.speak(reply);
    } catch (err) {
      if (err instanceof GlideApiException && err.isNetwork) {
        setBackendConnected(false);
      }
      const msg =
        err?.message || 'Unable to analyze the selected image right now.';
      setReplyState(msg, { prompt: promptLabel, kind: 'error' });
      await speech.speak(msg);
    }
  }

  async function handleCopyText(text, label = 'Reply copied.') {
    if (!String(text ?? '').trim()) return;
    try {
      await navigator.clipboard.writeText(text);
      showToast(label);
      speech.speak(label);
    } catch {
      showToast('Clipboard copy failed.', true);
    }
  }

  async function handleTapToTalk() {
    speech.stopSpeaking();
    if (isLoading) return;

    if (mainMicActive && speech.isListening) {
      setMainMicActive(false);
      setStatusLabel('Ready');
      speech.stopListening();
      return;
    }

    setStatusLabel('Listening…');
    setMainMicActive(true);

    const started = speech.startListening({
      onFinal: (transcript) => {
        setMainMicActive(false);
        sendAssistQuery(transcript, 'voice');
      },
      onEnd: () => {
        setMainMicActive(false);
        setStatusLabel((prev) => (prev === 'Listening…' ? 'Ready' : prev));
      },
      onError: () => {
        setMainMicActive(false);
        setStatusLabel('Ready');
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
    speech.stopSpeaking();
    setTypedPrompt('');
    await sendAssistQuery(cleaned, 'text');
  }

  function handleSaveSettings(newUrl, newVoice) {
    const urlChanged = newUrl !== backendUrl;
    setBackendUrl(newUrl);
    setVoiceSettings(newVoice);

    try {
      window.localStorage.setItem(STORAGE_KEYS.backendUrl, newUrl);
      window.localStorage.setItem(
        STORAGE_KEYS.voiceSettings,
        JSON.stringify(newVoice)
      );
    } catch {
      // Ignore storage errors.
    }

    if (urlChanged) {
      apiClient.setBaseUrl(newUrl);
      setBackendConnected(false);
      setLastHealth(null);
    }

    showToast('Settings saved.');
    speech.speak('Settings saved. Checking connection.', {
      force: true,
      rateOverride: newVoice.speechRateMultiplier,
    });
    setTimeout(() => {
      loadInitialState();
    }, 0);
  }

  const isListeningMain = mainMicActive && speech.isListening;
  const isAudioActive = speech.isSpeaking || speech.isListening;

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
      ? `Connected to ${backendUrl} (${lastHealth.latencyMs} ms)`
      : `Connected to ${backendUrl}`
    : `Cannot reach ${backendUrl}`;

  const replyStage = (
    <ReplyStageCard
      voiceState={voiceState}
      statusLabel={displayStatusLabel}
      latestReply={latestReply}
      latestPrompt={latestPrompt}
      recognizedWords={speech.recognizedWords}
      lastProvider={lastProvider}
      isLoading={isLoading}
      backendConnected={backendConnected}
      historyCount={history.length}
      onReplay={() => speech.speak(latestReply, { force: true })}
      onCopy={() => handleCopyText(latestReply)}
      onOpenHistory={() => setHistoryOpen(true)}
      onRetryConnection={loadInitialState}
      onOpenSettings={() => {
        speech.stopSpeaking();
        setSettingsOpen(true);
      }}
    />
  );

  const actionGrid = (
    <ActionTilesGrid
      isBusy={isLoading}
      activeDocument={activeDocument}
      onReadDoc={() => {
        speech.stopSpeaking();
        docInputRef.current?.click();
      }}
      onScene={() => handleOpenVision('scene')}
      onReadText={() => handleOpenVision('ocr')}
      onCodeHelp={() => {
        speech.stopSpeaking();
        setCodeHelpOpen(true);
      }}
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

  const confirmBanner = requiresConfirmation && pendingDescription && (
    <ConfirmationBanner
      description={pendingDescription}
      isLoading={isLoading}
      onConfirm={() => handleResolvePendingAction('confirm')}
      onCancel={() => handleResolvePendingAction('cancel')}
    />
  );

  const tasksPanel = (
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
  );

  return (
    <div className="glide-shell">
      {/* Hidden file pickers */}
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
        <div
          className="glide-header-brand"
          aria-label={
            backendConnected
              ? 'Glide AI, backend connected'
              : 'Glide AI, backend offline'
          }
        >
          <GlideBrandMark size={32} />
          <h1 className="glide-title">Glide AI</h1>
          <button
            type="button"
            className={`status-pill-btn ${
              backendConnected ? 'online' : 'offline'
            }`}
            title={statusTooltip}
            aria-label={statusTooltip}
            onClick={() => {
              speech.stopSpeaking();
              setSettingsOpen(true);
            }}
          >
            <span className="status-dot" aria-hidden="true" />
            <span>{backendConnected ? 'Online' : 'Offline'}</span>
          </button>
        </div>

        <div className="glide-header-actions">
          <button
            type="button"
            className="icon-btn"
            title="Settings"
            aria-label="Server settings"
            onClick={() => {
              speech.stopSpeaking();
              setSettingsOpen(true);
            }}
          >
            <Settings size={21} />
          </button>

          <button
            type="button"
            className={`stop-speaking-btn${isAudioActive ? ' active' : ''}`}
            aria-label="Stop Speaking. Stops Glide voice playback immediately, or press Escape"
            onClick={handleUniversalStop}
          >
            <Square size={15} fill="currentColor" aria-hidden="true" />
            <span>Stop Speaking</span>
          </button>
        </div>
      </header>

      <main className="glide-main">
        <div className="glide-container">
          {isWide ? (
            <div className="glide-grid">
              <div className="glide-col">
                {replyStage}
                {actionGrid}
                <RecentActivityCard
                  entries={history}
                  onSpeak={(text) => speech.speak(text, { force: true })}
                  onCopy={(text) => handleCopyText(text)}
                  onOpenAll={() => setHistoryOpen(true)}
                />
              </div>
              <div className="glide-col">
                {docBanner}
                {confirmBanner}
                {tasksPanel}
              </div>
            </div>
          ) : (
            <div className="glide-stack">
              {replyStage}
              {docBanner}
              {actionGrid}
              {confirmBanner}
              {tasksPanel}
            </div>
          )}
        </div>
      </main>

      <footer className="glide-dock">
        <div className="glide-dock-inner">
          <form className="prompt-form" onSubmit={handleSubmitTyped}>
            <span className="prompt-form-prefix" aria-hidden="true">
              <Sparkles size={18} />
            </span>
            <input
              type="text"
              className="prompt-input"
              value={typedPrompt}
              onChange={(e) => setTypedPrompt(e.target.value)}
              placeholder="Ask Glide or type a command…"
              aria-label="Type a request for Glide"
            />
            <button
              type="submit"
              className="prompt-send-btn"
              disabled={isLoading || !typedPrompt.trim()}
              title="Send"
              aria-label="Send typed message"
            >
              <ArrowUp size={20} />
            </button>
          </form>

          <button
            type="button"
            className={`talk-btn${isListeningMain ? ' listening' : ''}`}
            disabled={isLoading}
            onClick={handleTapToTalk}
            aria-label={
              isListeningMain
                ? 'Listening. Tap to stop and send your spoken request to Glide'
                : 'Tap to Talk. Stops Glide speaking and starts voice input'
            }
          >
            {isListeningMain ? (
              <>
                <VoiceWaveformBars
                  voiceState="listening"
                  color="var(--accent-dark-text)"
                  height={20}
                />
                <span>Listening… Tap to Send</span>
              </>
            ) : (
              <>
                <Mic size={24} aria-hidden="true" />
                <span>Tap to Talk</span>
              </>
            )}
          </button>
        </div>
      </footer>

      <ImageSourcePicker
        mode={imagePickerMode}
        onPick={handlePickImageSource}
        onClose={() => setImagePickerMode(null)}
      />

      <HistorySheet
        open={historyOpen}
        entries={history}
        onSpeak={(text) => speech.speak(text, { force: true })}
        onCopy={(text) => handleCopyText(text)}
        onClear={() => {
          setHistory([]);
          showToast('Session history cleared.');
        }}
        onClose={() => setHistoryOpen(false)}
      />

      <CodeHelpSheet
        open={codeHelpOpen}
        apiClient={apiClient}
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
          recordHistory({
            kind: 'code',
            prompt: `Code: ${question}`,
            reply: summary,
          });
        }}
        onClose={() => setCodeHelpOpen(false)}
      />

      <SettingsDialog
        open={settingsOpen}
        initialUrl={backendUrl}
        defaultUrl={DEFAULT_BACKEND_URL}
        initialVoiceSettings={voiceSettings}
        initialHealth={lastHealth}
        onValidationError={(msg) => speech.speak(msg, { force: true })}
        onTestVoice={(multiplier) =>
          speech.speak(
            `This is how Glide will read responses at ${multiplier.toFixed(1)} times speed.`,
            { force: true, rateOverride: multiplier }
          )
        }
        onSave={handleSaveSettings}
        onClose={() => setSettingsOpen(false)}
      />

      <Toast toast={toast} />
    </div>
  );
}
