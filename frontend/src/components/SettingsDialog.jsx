import { AlertCircle, CheckCircle2, Volume2, Wifi, X } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';
import { GlideApiClient } from '../services/glideApiClient.js';
import {
  AI_PROVIDER_OPTIONS,
  HISTORY_RETENTION_OPTIONS,
  THEMES,
  VOICE_LANGUAGE_OPTIONS,
  cleanServerUrl,
  normalizeVoiceLanguage,
  validateServerUrl,
} from '../utils/glideModels.js';

export function SettingsDialog({
  open,
  initialUrl,
  defaultUrl,
  initialVoiceSettings,
  getVoicesForLanguage,
  isWakeArmed = false,
  onToggleWake,
  initialAiProvider,
  initialHistoryRetention,
  initialHealth,
  theme,
  onThemeChange,
  onSave,
  onTestVoice,
  onValidationError,
  onClose,
}) {
  const [url, setUrl] = useState(initialUrl);
  const [voiceSettings, setVoiceSettings] = useState(initialVoiceSettings);
  const [aiProvider, setAiProvider] = useState(initialAiProvider);
  const [historyRetention, setHistoryRetention] = useState(
    initialHistoryRetention
  );
  const [health, setHealth] = useState(initialHealth);
  const [testing, setTesting] = useState(false);
  const [testError, setTestError] = useState(null);
  const [urlError, setUrlError] = useState(null);
  const prevOpenRef = useRef(false);

  // Initialize form draft only when opening so background health refreshes never overwrite unsaved edits.
  useEffect(() => {
    const justOpened = open && !prevOpenRef.current;
    prevOpenRef.current = open;
    if (!justOpened) return;
    setUrl(initialUrl);
    setVoiceSettings(initialVoiceSettings);
    setAiProvider(initialAiProvider);
    setHistoryRetention(initialHistoryRetention);
    setHealth(initialHealth);
    setTesting(false);
    setTestError(null);
    setUrlError(null);
  }, [
    open,
    initialUrl,
    initialVoiceSettings,
    initialAiProvider,
    initialHistoryRetention,
    initialHealth,
  ]);

  useEffect(() => {
    if (open && initialHealth) {
      setHealth(initialHealth);
    }
  }, [open, initialHealth]);

  useEffect(() => {
    if (!open) return undefined;
    const handleKey = (e) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        onClose();
      }
    };
    window.addEventListener('keydown', handleKey, true);
    return () => window.removeEventListener('keydown', handleKey, true);
  }, [open, onClose]);

  if (!open) return null;

  async function handleTestConnection() {
    const validation = validateServerUrl(url);
    if (validation) {
      setUrlError(validation);
      setTestError(null);
      onValidationError(validation);
      return;
    }

    const cleaned = cleanServerUrl(url);
    setUrlError(null);
    setTestError(null);
    setTesting(true);

    try {
      const probe = new GlideApiClient({ baseUrl: cleaned });
      const status = await probe.checkHealth();
      setHealth(status);
    } catch (err) {
      setHealth(null);
      setTestError(err?.message || 'Could not reach that backend server.');
    } finally {
      setTesting(false);
    }
  }

  function handleSave() {
    const validation = validateServerUrl(url);
    if (validation) {
      setUrlError(validation);
      onValidationError(validation);
      return;
    }
    const cleaned = cleanServerUrl(url);
    onClose();
    onSave(cleaned, voiceSettings, historyRetention, aiProvider);
  }

  return (
    <div
      className="modal-backdrop center"
      role="dialog"
      aria-modal="true"
      aria-labelledby="settings-dialog-title"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div className="modal-dialog">
        <div className="sheet-handle" aria-hidden="true" />
        <div className="modal-header">
          <h2 id="settings-dialog-title" className="modal-title">
            Settings
          </h2>
          <button
            type="button"
            className="icon-btn compact"
            onClick={onClose}
            aria-label="Close settings"
          >
            <X size={20} />
          </button>
        </div>

        <hr className="modal-divider" style={{ margin: '14px 0 16px' }} />

        <h3 className="section-label">Theme</h3>
        <div className="theme-grid" role="group" aria-label="Color theme">
          {THEMES.map((item) => {
            const selected = item.id === theme;
            return (
              <button
                key={item.id}
                type="button"
                className={`theme-card${selected ? ' selected' : ''}`}
                aria-pressed={selected}
                aria-label={`${item.label} theme. ${item.description}`}
                onClick={() => onThemeChange(item.id)}
              >
                <span
                  className="theme-swatch"
                  style={{
                    background: `linear-gradient(135deg, ${item.swatch[0]} 50%, ${item.swatch[1]} 50%)`,
                  }}
                  aria-hidden="true"
                />
                <span>{item.label}</span>
              </button>
            );
          })}
        </div>

        <hr className="modal-divider" />

        <h3 className="section-label">AI Model</h3>
        <div className="theme-grid" role="group" aria-label="AI model provider">
          {AI_PROVIDER_OPTIONS.map((opt) => {
            const selected = opt.id === aiProvider;
            let configured = null;
            if (health) {
              if (opt.id === 'gemini') configured = health.geminiConfigured;
              else if (opt.id === 'deepseek') configured = health.deepseekConfigured;
              else if (opt.id === 'groq') configured = health.groqConfigured;
            }
            return (
              <button
                key={opt.id}
                type="button"
                className={`theme-card${selected ? ' selected' : ''}`}
                aria-pressed={selected}
                aria-label={`${opt.label} AI model`}
                onClick={() => setAiProvider(opt.id)}
              >
                <span className="model-card-top">
                  <span>{opt.label}</span>
                  {configured !== null && (
                    <span
                      className={`model-status-dot ${configured ? 'ok' : 'warn'}`}
                      aria-hidden="true"
                    />
                  )}
                </span>
                <span className="model-card-sub">
                  {configured === false
                    ? 'Key missing'
                    : configured === true
                      ? 'Ready'
                      : opt.id === 'deepseek'
                        ? 'deepseek-flash'
                        : opt.id === 'gemini'
                          ? 'Default'
                          : 'Backup'}
                </span>
              </button>
            );
          })}
        </div>
        {aiProvider === 'deepseek' && health?.deepseekConfigured === false && (
          <div className="field-error" style={{ color: 'var(--warning)' }}>
            Add DEEPSEEK_API_KEY in Render backend environment variables to enable DeepSeek.
          </div>
        )}

        <hr className="modal-divider" />

        <h3 className="section-label">Backend Server</h3>
        <input
          id="backend-url-input"
          name="backendUrl"
          type="url"
          className={`field-input${urlError ? ' error' : ''}`}
          value={url}
          onChange={(e) => {
            setUrl(e.target.value);
            if (urlError) setUrlError(null);
          }}
          placeholder="https://glide-ai-backend.onrender.com"
          aria-label="Backend server URL"
          aria-invalid={Boolean(urlError)}
        />
        {urlError && (
          <div className="field-error" role="alert">
            {urlError}
          </div>
        )}

        <div className="conn-test-row">
          <button
            type="button"
            className="btn btn-outline"
            style={{ minHeight: 38, fontSize: 13 }}
            disabled={testing}
            onClick={handleTestConnection}
          >
            {testing ? <span className="spinner" /> : <Wifi size={15} />}
            {testing ? 'Testing…' : 'Test Connection'}
          </button>
          {health?.connected && (
            <span className="conn-ok">
              {health.latencyMs != null
                ? `Online (${health.latencyMs} ms)`
                : 'Online'}
            </span>
          )}
        </div>

        {testError && <div className="field-error">{testError}</div>}

        {health &&
          (health.groqConfigured !== null ||
            health.geminiConfigured !== null ||
            health.deepseekConfigured !== null) && (
            <div className="provider-chips">
              {health.geminiConfigured !== null && (
                <span
                  className={`provider-chip ${
                    health.geminiConfigured ? 'ok' : 'warn'
                  }`}
                >
                  {health.geminiConfigured ? (
                    <CheckCircle2 size={12} />
                  ) : (
                    <AlertCircle size={12} />
                  )}
                  {health.geminiConfigured ? 'Gemini Ready' : 'Gemini Missing'}
                </span>
              )}
              {health.deepseekConfigured !== null && (
                <span
                  className={`provider-chip ${
                    health.deepseekConfigured ? 'ok' : 'warn'
                  }`}
                >
                  {health.deepseekConfigured ? (
                    <CheckCircle2 size={12} />
                  ) : (
                    <AlertCircle size={12} />
                  )}
                  {health.deepseekConfigured ? 'DeepSeek Ready' : 'DeepSeek Missing'}
                </span>
              )}
              {health.groqConfigured !== null && (
                <span
                  className={`provider-chip ${
                    health.groqConfigured ? 'ok' : 'warn'
                  }`}
                >
                  {health.groqConfigured ? (
                    <CheckCircle2 size={12} />
                  ) : (
                    <AlertCircle size={12} />
                  )}
                  {health.groqConfigured ? 'Groq Ready' : 'Groq Missing'}
                </span>
              )}
            </div>
          )}

        <hr className="modal-divider" />

        <h3 className="section-label">Voice</h3>
        <div
          className="lang-grid"
          role="group"
          aria-label="Voice language"
        >
          {VOICE_LANGUAGE_OPTIONS.map((opt) => {
            const selected =
              normalizeVoiceLanguage(voiceSettings.language) === opt.id;
            return (
              <button
                key={opt.id}
                type="button"
                className={`theme-card${selected ? ' selected' : ''}`}
                aria-pressed={selected}
                aria-label={`${opt.subtitle}`}
                onClick={() =>
                  setVoiceSettings((prev) => ({
                    ...prev,
                    language: opt.id,
                    voiceName: '',
                  }))
                }
              >
                <span className="model-card-top">
                  <span>{opt.label}</span>
                </span>
                <span className="model-card-sub">{opt.subtitle}</span>
              </button>
            );
          })}
        </div>

        <label htmlFor="auto-speak-toggle" className="switch-row">
          <span>
            <span className="switch-title" style={{ display: 'block' }}>
              Auto-speak replies
            </span>
            <span className="switch-sub" style={{ display: 'block' }}>
              Read responses aloud automatically
            </span>
          </span>
          <input
            id="auto-speak-toggle"
            name="autoSpeak"
            type="checkbox"
            className="switch-input"
            checked={voiceSettings.autoSpeak}
            onChange={(e) =>
              setVoiceSettings((prev) => ({
                ...prev,
                autoSpeak: e.target.checked,
              }))
            }
          />
        </label>

        {onToggleWake && (
          <label
            htmlFor="wake-word-toggle"
            className="switch-row"
            style={{ marginTop: 10 }}
          >
            <span>
              <span className="switch-title" style={{ display: 'block' }}>
                &ldquo;Hey Glide AI&rdquo; wake word
              </span>
              <span className="switch-sub" style={{ display: 'block' }}>
                Hands-free while this tab is open (browsers pause mic when closed or locked)
              </span>
            </span>
            <input
              id="wake-word-toggle"
              name="wakeWord"
              type="checkbox"
              className="switch-input"
              checked={isWakeArmed}
              onChange={() => onToggleWake()}
            />
          </label>
        )}

        <label
          htmlFor="voice-select"
          className="switch-title"
          style={{ display: 'block', marginTop: 14 }}
        >
          Speaking voice
        </label>
        <select
          id="voice-select"
          name="voiceName"
          className="field-select"
          style={{ marginTop: 6 }}
          value={voiceSettings.voiceName || ''}
          onChange={(e) =>
            setVoiceSettings((prev) => ({
              ...prev,
              voiceName: e.target.value,
            }))
          }
        >
          <option value="">
            {normalizeVoiceLanguage(voiceSettings.language) === 'ml-IN'
              ? 'Auto (Malayalam system voice)'
              : 'Auto (clearest natural voice)'}
          </option>
          {(getVoicesForLanguage
            ? getVoicesForLanguage(voiceSettings.language)
            : []
          ).map((voice) => (
            <option key={`${voice.name}-${voice.lang}`} value={voice.name}>
              {voice.name} ({voice.lang})
            </option>
          ))}
        </select>
        {normalizeVoiceLanguage(voiceSettings.language) === 'ml-IN' &&
          getVoicesForLanguage &&
          getVoicesForLanguage('ml-IN').length === 0 && (
            <div className="voice-hint">
              No local Malayalam voice detected in this browser. Malayalam replies
              and speech input still work; for spoken Malayalam audio, try Chrome
              on Android or Microsoft Edge (Midhun / Sobhana voices).
            </div>
          )}

        <div className="rate-row">
          <label htmlFor="speech-rate-slider" className="switch-title">
            Speech rate
          </label>
          <span style={{ fontSize: 13.5, fontWeight: 700, color: 'var(--ink)' }}>
            {voiceSettings.speechRateMultiplier.toFixed(1)}×
          </span>
        </div>

        <input
          id="speech-rate-slider"
          name="speechRate"
          type="range"
          className="glide-slider"
          min="0.6"
          max="1.5"
          step="0.1"
          value={voiceSettings.speechRateMultiplier}
          onChange={(e) =>
            setVoiceSettings((prev) => ({
              ...prev,
              speechRateMultiplier: Number(e.target.value),
            }))
          }
        />

        <button
          type="button"
          className="btn-ghost"
          style={{ paddingLeft: 0 }}
          onClick={() =>
            onTestVoice(
              voiceSettings.speechRateMultiplier,
              voiceSettings.voiceName,
              voiceSettings.language
            )
          }
        >
          <Volume2
            size={15}
            style={{ verticalAlign: 'middle', marginRight: 6 }}
            aria-hidden="true"
          />
          Preview Voice
        </button>

        <hr className="modal-divider" />

        <h3 className="section-label">Chat History Storage</h3>
        <label
          htmlFor="history-retention-select"
          className="switch-sub"
          style={{ display: 'block', marginBottom: 8 }}
        >
          Keep chat history saved in this browser and auto-delete after:
        </label>
        <select
          id="history-retention-select"
          name="historyRetention"
          className="field-select"
          value={historyRetention}
          onChange={(e) => setHistoryRetention(e.target.value)}
        >
          {HISTORY_RETENTION_OPTIONS.map((opt) => (
            <option key={opt.id} value={opt.id}>
              {opt.ms == null ? 'Never auto-delete' : opt.label}
            </option>
          ))}
        </select>

        <div className="shortcuts-note">
          Esc — Stop speaking &amp; cancel mic
          <br />
          Enter — Send command
          <br />
          Ctrl / Cmd + Enter — Analyze code
        </div>

        <div className="modal-actions">
          <button
            type="button"
            className="btn-ghost"
            onClick={() => {
              setUrl(defaultUrl);
              setUrlError(null);
            }}
          >
            Reset
          </button>
          <button type="button" className="btn-ghost" onClick={onClose}>
            Cancel
          </button>
          <button
            type="button"
            className="btn btn-primary"
            style={{ minHeight: 40 }}
            onClick={handleSave}
          >
            Save
          </button>
        </div>
      </div>
    </div>
  );
}
