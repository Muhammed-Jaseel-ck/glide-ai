import {
  Copy,
  CornerDownRight,
  History,
  RefreshCw,
  SlidersHorizontal,
  Volume2,
} from 'lucide-react';
import { friendlyProvider } from '../utils/glideModels.js';
import { VoiceWaveformBars } from './VoiceOrb.jsx';

export function ReplyStageCard({
  voiceState,
  statusLabel,
  latestReply,
  latestPrompt,
  recognizedWords,
  lastProvider,
  isLoading,
  backendConnected,
  historyCount,
  onReplay,
  onCopy,
  onOpenHistory,
  onRetryConnection,
  onOpenSettings,
}) {
  const isActive =
    voiceState === 'listening' ||
    voiceState === 'speaking' ||
    voiceState === 'thinking';

  const providerBadge = friendlyProvider(lastProvider);

  return (
    <section
      className={`reply-card state-${voiceState}${isActive ? ' active' : ''}`}
      aria-live="polite"
      aria-label="Glide latest spoken reply"
    >
      <div className="reply-header">
        <span className="stage-status-chip">
          <VoiceWaveformBars voiceState={voiceState} height={13} />
          <span>{statusLabel}</span>
          {isLoading && <span className="spinner" aria-hidden="true" />}
        </span>

        {providerBadge && (
          <span className="meta-chip" aria-hidden="true">
            {providerBadge}
          </span>
        )}

        <span className="esc-chip" aria-hidden="true">
          Esc to stop
        </span>
      </div>

      {voiceState === 'listening' && (
        <div
          className={`transcript-box${recognizedWords ? ' spoken' : ''}`}
          aria-live="polite"
        >
          {recognizedWords
            ? `"${recognizedWords}"`
            : 'Listening for your voice… speak naturally.'}
        </div>
      )}

      {latestPrompt && latestPrompt.trim() && voiceState !== 'listening' && (
        <div className="prompt-line">
          <CornerDownRight size={16} aria-hidden="true" />
          <span className="prompt-line-text">{latestPrompt}</span>
        </div>
      )}

      <div className="reply-body">{latestReply}</div>

      <hr className="card-divider" />

      <div className="utility-row">
        <button
          type="button"
          className="utility-btn"
          onClick={onReplay}
          aria-label="Replay latest reply aloud"
        >
          <Volume2 size={15} aria-hidden="true" />
          Replay
        </button>

        <button
          type="button"
          className="utility-btn"
          onClick={onCopy}
          aria-label="Copy latest reply to clipboard"
        >
          <Copy size={15} aria-hidden="true" />
          Copy
        </button>

        {onOpenHistory && (
          <button
            type="button"
            className="utility-btn"
            onClick={onOpenHistory}
            aria-label="Open recent conversation history"
          >
            <History size={15} aria-hidden="true" />
            {historyCount > 0 ? `History (${historyCount})` : 'History'}
          </button>
        )}

        {!backendConnected && onRetryConnection && (
          <button
            type="button"
            className="utility-btn warning"
            onClick={onRetryConnection}
            aria-label="Retry connection to the Glide backend"
          >
            <RefreshCw size={15} aria-hidden="true" />
            Retry
          </button>
        )}

        {!backendConnected && onOpenSettings && (
          <button
            type="button"
            className="utility-btn accent"
            onClick={onOpenSettings}
            aria-label="Open backend server URL settings"
          >
            <SlidersHorizontal size={15} aria-hidden="true" />
            Server URL
          </button>
        )}
      </div>
    </section>
  );
}
