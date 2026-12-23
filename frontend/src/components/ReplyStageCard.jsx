import {
  Copy,
  ExternalLink,
  Radio,
  RefreshCw,
  SlidersHorizontal,
  Sparkles,
  Volume2,
} from 'lucide-react';
import {
  INITIAL_REPLY,
  friendlyProvider,
  getInitialReply,
  normalizeVoiceLanguage,
} from '../utils/glideModels.js';
import { VoiceOrb } from './VoiceOrb.jsx';

export function ReplyStageCard({
  voiceState,
  statusLabel,
  latestReply,
  latestPrompt,
  recognizedWords,
  lastProvider,
  selectedProvider,
  voiceLanguage = 'en-US',
  isLoading,
  isLiveMode,
  isWakeArmed = false,
  pendingActionLink = null,
  backendConnected,
  onOrbClick,
  onToggleLive,
  onToggleWake,
  onToggleLanguage,
  onDismissActionLink,
  onReplay,
  onCopy,
  onRetryConnection,
  onOpenSettings,
}) {
  const providerBadge = friendlyProvider(lastProvider || selectedProvider);
  const isMalayalam = normalizeVoiceLanguage(voiceLanguage) === 'ml-IN';
  const isWelcome =
    (latestReply === INITIAL_REPLY ||
      latestReply === getInitialReply('ml-IN')) &&
    !latestPrompt;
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
        <span>
          {isLiveMode && voiceState === 'ready'
            ? 'Live'
            : isWakeArmed && voiceState === 'ready'
              ? isMalayalam
                ? 'ഹേ ഗ്ലൈഡ് പറയൂ'
                : 'Say "Hey Glide AI"'
              : statusLabel}
        </span>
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
        {onToggleLanguage && (
          <button
            type="button"
            className={`hero-provider-tag hero-lang-tag${isMalayalam ? ' active' : ''}`}
            onClick={onToggleLanguage}
            aria-pressed={isMalayalam}
            aria-label={
              isMalayalam
                ? 'Malayalam voice active. Tap to switch to English'
                : 'English voice active. Tap to switch to Malayalam'
            }
            title={
              isMalayalam
                ? 'Switch voice to English'
                : 'Switch voice to Malayalam (മലയാളം)'
            }
          >
            {isMalayalam ? 'മലയാളം' : 'EN'}
          </button>
        )}
      </div>

      {voiceState === 'listening' && (
        <div className="hero-transcript" aria-live="polite">
          {recognizedWords
            ? `"${recognizedWords}"`
            : isMalayalam
              ? isLiveMode
                ? 'കേൾക്കുന്നു… മലയാളത്തിൽ സംസാരിക്കൂ.'
                : 'മലയാളത്തിൽ സംസാരിക്കൂ…'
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
        {onToggleWake && (
          <button
            type="button"
            className={`text-action-btn wake-word-btn${isWakeArmed ? ' active' : ''}`}
            aria-pressed={isWakeArmed}
            aria-label={
              isWakeArmed
                ? 'Stop listening for Hey Glide AI wake word'
                : 'Start listening for Hey Glide AI wake word while this tab is open'
            }
            title="Hands-free wake word (works while tab is open)"
            onClick={onToggleWake}
          >
            {isWakeArmed ? (
              <span className="wake-pulse-dot" aria-hidden="true" />
            ) : (
              <Sparkles size={14} aria-hidden="true" />
            )}
            {isWakeArmed ? 'Wake · On' : 'Hey Glide'}
          </button>
        )}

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

        {pendingActionLink?.url && (
          <a
            href={pendingActionLink.url}
            target={pendingActionLink.url.startsWith('https:') ? '_blank' : undefined}
            rel={pendingActionLink.url.startsWith('https:') ? 'noopener noreferrer' : undefined}
            className="text-action-btn action-launch-link"
            onClick={() => onDismissActionLink?.()}
          >
            <ExternalLink size={14} aria-hidden="true" />
            Open {pendingActionLink.label}
          </a>
        )}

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
