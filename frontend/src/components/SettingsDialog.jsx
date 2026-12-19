import {
  AlertCircle,
  CheckCircle2,
  SlidersHorizontal,
  Volume2,
  Wifi,
} from 'lucide-react';
import { useEffect, useState } from 'react';
import { GlideApiClient } from '../services/glideApiClient.js';
import { cleanServerUrl, validateServerUrl } from '../utils/glideModels.js';

export function SettingsDialog({
  open,
  initialUrl,
  defaultUrl,
  initialVoiceSettings,
  initialHealth,
  onSave,
  onTestVoice,
  onValidationError,
  onClose,
}) {
  const [url, setUrl] = useState(initialUrl);
  const [voiceSettings, setVoiceSettings] = useState(initialVoiceSettings);
  const [health, setHealth] = useState(initialHealth);
  const [testing, setTesting] = useState(false);
  const [testError, setTestError] = useState(null);
  const [urlError, setUrlError] = useState(null);

  useEffect(() => {
    if (!open) return;
    setUrl(initialUrl);
    setVoiceSettings(initialVoiceSettings);
    setHealth(initialHealth);
    setTesting(false);
    setTestError(null);
    setUrlError(null);
  }, [open, initialUrl, initialVoiceSettings, initialHealth]);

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
    onSave(cleaned, voiceSettings);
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
        <div className="modal-title-group">
          <span className="modal-icon-badge accent" aria-hidden="true">
            <SlidersHorizontal size={19} />
          </span>
          <h2 id="settings-dialog-title" className="modal-title">
            Backend Server URL
          </h2>
        </div>

        <p className="settings-desc">
          Configure your local or Render HTTPS backend URL, voice preferences, and
          connection status.
        </p>

        <input
          type="url"
          className={`glide-input${urlError ? ' error' : ''}`}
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

        <div className="test-conn-row">
          <button
            type="button"
            className="btn btn-outline"
            style={{ minHeight: 38, fontSize: 13.5, color: 'var(--accent)' }}
            disabled={testing}
            onClick={handleTestConnection}
          >
            {testing ? (
              <span className="spinner" aria-hidden="true" />
            ) : (
              <Wifi size={16} aria-hidden="true" />
            )}
            {testing ? 'Testing…' : 'Test Connection'}
          </button>
          {health?.connected && (
            <span className="test-ok">
              {health.latencyMs != null
                ? `Online (${health.latencyMs} ms)`
                : 'Online'}
            </span>
          )}
        </div>

        {testError && <div className="field-error">{testError}</div>}

        {health &&
          (health.groqConfigured !== null || health.geminiConfigured !== null) && (
            <div className="provider-chips">
              {health.groqConfigured !== null && (
                <span
                  className={`provider-chip ${
                    health.groqConfigured ? 'ok' : 'warn'
                  }`}
                >
                  {health.groqConfigured ? (
                    <CheckCircle2 size={13} aria-hidden="true" />
                  ) : (
                    <AlertCircle size={13} aria-hidden="true" />
                  )}
                  {health.groqConfigured ? 'Groq Ready' : 'Groq Key Missing'}
                </span>
              )}
              {health.geminiConfigured !== null && (
                <span
                  className={`provider-chip ${
                    health.geminiConfigured ? 'ok' : 'warn'
                  }`}
                >
                  {health.geminiConfigured ? (
                    <CheckCircle2 size={13} aria-hidden="true" />
                  ) : (
                    <AlertCircle size={13} aria-hidden="true" />
                  )}
                  {health.geminiConfigured
                    ? 'Gemini Ready'
                    : 'Gemini Key Missing'}
                </span>
              )}
            </div>
          )}

        <hr className="card-divider" style={{ margin: '18px 0 14px' }} />

        <h3 className="section-heading">Voice &amp; Accessibility</h3>

        <label className="switch-row">
          <span>
            <span className="switch-title" style={{ display: 'block' }}>
              Auto-speak replies
            </span>
            <span className="switch-subtitle" style={{ display: 'block' }}>
              Read responses aloud automatically after each command
            </span>
          </span>
          <input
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

        <div className="rate-row">
          <label htmlFor="speech-rate-slider" className="switch-title">
            Speech rate
          </label>
          <span className="rate-value">
            {voiceSettings.speechRateMultiplier.toFixed(1)}×
          </span>
        </div>

        <input
          id="speech-rate-slider"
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

        <div>
          <button
            type="button"
            className="btn-ghost"
            style={{ paddingLeft: 0 }}
            onClick={() => onTestVoice(voiceSettings.speechRateMultiplier)}
          >
            <Volume2
              size={16}
              style={{ verticalAlign: 'middle', marginRight: 6 }}
              aria-hidden="true"
            />
            Preview Voice Speed
          </button>
        </div>

        <div className="shortcuts-box">
          <div className="shortcuts-title">Keyboard Shortcuts</div>
          <ul className="shortcuts-list">
            <li>Esc — Stop speaking &amp; cancel mic</li>
            <li>Enter — Send command</li>
            <li>Ctrl / Cmd + Enter — Analyze code in Copilot</li>
          </ul>
        </div>

        <div className="modal-actions">
          <button
            type="button"
            className="btn-ghost"
            aria-label="Reset server URL to default"
            onClick={() => {
              setUrl(defaultUrl);
              setUrlError(null);
            }}
          >
            Reset Default
          </button>
          <button
            type="button"
            className="btn-ghost"
            aria-label="Cancel server settings"
            onClick={onClose}
          >
            Cancel
          </button>
          <button
            type="button"
            className="btn btn-accent"
            style={{ minHeight: 40 }}
            aria-label="Save server settings"
            onClick={handleSave}
          >
            Save
          </button>
        </div>
      </div>
    </div>
  );
}
