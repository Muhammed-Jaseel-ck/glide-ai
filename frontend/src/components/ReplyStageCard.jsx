import {
  Copy,
  Radio,
  RefreshCw,
  SlidersHorizontal,
  Volume2,
} from 'lucide-react';
import { INITIAL_REPLY, friendlyProvider } from '../utils/glideModels.js';
import { VoiceOrb } from './VoiceOrb.jsx';

export function ReplyStageCard({
  voiceState,
  statusLabel,
  latestReply,
  latestPrompt,
  recognizedWords,
  lastProvider,
  selectedProvider,
  isLoading,
  isLiveMode,
  backendConnected,
  onOrbClick,
  onToggleLive,
  onReplay,
  onCopy,
  onRetryConnection,
  onOpenSettings,
}) {
  const providerBadge = friendlyProvider(lastProvider || selectedProvider);
  const isWelcome = latestReply === INITIAL_REPLY && !latestPrompt;
  const isLong = latestReply.length > 180;

  return (
    <section
      className="hero-center"
      aria-live="polite"
      aria-label="Glide latest spoken reply"
    >
      <VoiceOrb
        voiceState={voiceState}
        disabled={isLoading && !isLiveMode}
        onClick={onOrbClick}
      />

      <div className={`hero-status-line state-${voiceState}`}>
        <span className="hero-status-dot" aria-hidden="true" />
        <span>{isLiveMode && voiceState === 'ready' ? 'Live' : statusLabel}</span>
        {isLoading && <span className="spinner" aria-hidden="true" />}
        {providerBadge && (
          <button
            type="button"
            className="hero-provider-tag"
            onClick={onOpenSettings}
            aria-label={`AI model: ${providerBadge}. Tap to change model`}
            title="Change AI model"
          >
            {providerBadge}
          </button>
        )}
      </div>

      {voiceState === 'listening' && (
        <div className="hero-transcript" aria-live="polite">
          {recognizedWords
            ? `"${recognizedWords}"`
            : isLiveMode
              ? 'Live listening… speak naturally.'
              : 'Listening… speak naturally.'}
        </div>
      )}

      {latestPrompt && latestPrompt.trim() && voiceState !== 'listening' && (
        <div className="hero-prompt">{latestPrompt}</div>
      )}

      <p
        className={`hero-reply${isWelcome ? ' is-welcome' : ''}${
          !isWelcome && isLong ? ' is-long' : ''
        }`}
      >
        {latestReply}
      </p>

      <div className="hero-utils">
        <button
          type="button"
          className={`text-action-btn live-voice-btn${isLiveMode ? ' active' : ''}`}
          aria-pressed={isLiveMode}
          aria-label={
            isLiveMode
              ? 'End Live Voice conversation'
              : 'Start Live Voice hands-free conversation'
          }
          onClick={onToggleLive}
        >
          {isLiveMode ? (
            <span className="live-pulse-dot" aria-hidden="true" />
          ) : (
            <Radio size={14} aria-hidden="true" />
          )}
          {isLiveMode ? 'Live · End' : 'Live Voice'}
        </button>

        <button
          type="button"
          className="text-action-btn"
          onClick={onReplay}
          aria-label="Replay latest reply aloud"
        >
          <Volume2 size={14} aria-hidden="true" />
          Replay
        </button>

        <button
          type="button"
          className="text-action-btn"
          onClick={onCopy}
          aria-label="Copy latest reply to clipboard"
        >
          <Copy size={14} aria-hidden="true" />
          Copy
        </button>

        {!backendConnected && onRetryConnection && (
          <button
            type="button"
            className="text-action-btn warn"
            onClick={onRetryConnection}
            aria-label="Retry connection to the Glide backend"
          >
            <RefreshCw size={14} aria-hidden="true" />
            Retry
          </button>
        )}

        {!backendConnected && onOpenSettings && (
          <button
            type="button"
            className="text-action-btn"
            onClick={onOpenSettings}
            aria-label="Open backend server URL settings"
          >
            <SlidersHorizontal size={14} aria-hidden="true" />
            Server URL
          </button>
        )}
      </div>
    </section>
  );
}
