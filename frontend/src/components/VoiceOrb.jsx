import { AudioLines, Mic, Sparkles, Volume2, WifiOff } from 'lucide-react';

export function VoiceWaveformBars({ voiceState, barCount = 4, height = 18, color }) {
  const isAnimated =
    voiceState === 'listening' ||
    voiceState === 'speaking' ||
    voiceState === 'thinking';

  const barHeights = [0.45, 0.95, 0.65, 0.85];
  const staticHeights = [0.3, 0.5, 0.5, 0.3];

  return (
    <span
      className={`waveform${isAnimated ? ' animated' : ''}`}
      style={{ height, color }}
      aria-hidden="true"
    >
      {Array.from({ length: barCount }, (_, idx) => {
        const fraction = isAnimated
          ? barHeights[idx % barHeights.length]
          : staticHeights[idx % staticHeights.length];
        const barH = Math.max(4, Math.round(height * fraction));
        return <span key={idx} className="waveform-bar" style={{ height: barH }} />;
      })}
    </span>
  );
}

export function VoiceOrb({ voiceState, disabled, onClick }) {
  let glyph = <Mic size={26} strokeWidth={2} />;
  let ariaLabel = 'Tap to talk to Glide AI';

  if (voiceState === 'listening') {
    glyph = <VoiceWaveformBars voiceState="listening" height={24} color="#ffffff" />;
    ariaLabel = 'Listening. Tap to stop and send your request';
  } else if (voiceState === 'speaking') {
    glyph = <Volume2 size={26} strokeWidth={2} />;
    ariaLabel = 'Glide is speaking. Tap to interrupt and talk';
  } else if (voiceState === 'thinking') {
    glyph = <Sparkles size={24} strokeWidth={2} />;
    ariaLabel = 'Glide is thinking';
  } else if (voiceState === 'offline') {
    glyph = <WifiOff size={24} strokeWidth={1.9} />;
    ariaLabel = 'Backend offline. Tap to talk once connected';
  }

  return (
    <button
      type="button"
      className={`voice-orb-btn state-${voiceState}`}
      disabled={disabled}
      onClick={onClick}
      aria-label={ariaLabel}
    >
      <span className="voice-orb-halo" aria-hidden="true" />
      <span className="voice-orb-core" aria-hidden="true">
        {glyph}
      </span>
    </button>
  );
}

export function GlideBrandMark({ size = 28 }) {
  return (
    <span
      className="brand-mark"
      style={{ width: size, height: size }}
      aria-hidden="true"
    >
      <AudioLines size={Math.round(size * 0.54)} strokeWidth={2.2} />
    </span>
  );
}
