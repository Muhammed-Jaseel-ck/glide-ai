import { AudioLines } from 'lucide-react';

export function VoiceWaveformBars({ voiceState, barCount = 4, height = 18, color }) {
  const isAnimated =
    voiceState === 'listening' ||
    voiceState === 'speaking' ||
    voiceState === 'thinking';

  const barHeights = [0.45, 0.95, 0.65, 0.85];
  const staticHeights = [0.28, 0.45, 0.45, 0.28];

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
        return (
          <span
            key={idx}
            className="waveform-bar"
            style={{ height: barH }}
          />
        );
      })}
    </span>
  );
}

export function GlideBrandMark({ size = 36 }) {
  return (
    <span
      className="brand-mark"
      style={{
        width: size,
        height: size,
        borderRadius: Math.round(size * 0.31),
      }}
      aria-hidden="true"
    >
      <AudioLines size={Math.round(size * 0.56)} strokeWidth={2.3} />
    </span>
  );
}
