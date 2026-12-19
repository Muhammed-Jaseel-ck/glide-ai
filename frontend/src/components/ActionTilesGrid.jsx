import {
  Camera,
  ChevronRight,
  Code2,
  FileUp,
  Image as ImageIcon,
  ScanText,
  X,
} from 'lucide-react';
import { useEffect } from 'react';

export function ActionTilesGrid({
  isBusy,
  activeDocument,
  onReadDoc,
  onScene,
  onReadText,
  onCodeHelp,
}) {
  const tiles = [
    {
      key: 'doc',
      label: 'Read Doc',
      subtitle: activeDocument ? activeDocument.name : 'PDF, DOCX & code',
      badge: activeDocument ? 'Loaded' : null,
      ariaLabel: 'Read Doc. Pick a PDF, Word, text, or code document for Glide to summarize',
      accent: 'var(--accent)',
      Icon: FileUp,
      onClick: onReadDoc,
    },
    {
      key: 'scene',
      label: 'Scene',
      subtitle: 'Camera or photo',
      ariaLabel: 'Scene. Capture or choose a photo for a blind-friendly scene description',
      accent: 'var(--success)',
      Icon: Camera,
      onClick: onScene,
    },
    {
      key: 'ocr',
      label: 'Read Text',
      subtitle: 'Cloud OCR',
      ariaLabel: 'Read Text. Capture or choose a photo to read visible text aloud',
      accent: 'var(--warning)',
      Icon: ScanText,
      onClick: onReadText,
    },
    {
      key: 'code',
      label: 'Code Help',
      subtitle: 'Debug copilot',
      ariaLabel: 'Code Help. Open Coding Copilot to debug pasted code or the loaded document',
      accent: 'var(--violet)',
      Icon: Code2,
      onClick: onCodeHelp,
    },
  ];

  return (
    <section className="actions-grid" aria-label="Quick actions">
      {tiles.map((tile) => {
        const IconComponent = tile.Icon;
        return (
          <button
            key={tile.key}
            type="button"
            className="action-tile"
            style={{ '--tile-accent': tile.accent }}
            disabled={isBusy}
            onClick={tile.onClick}
            aria-label={tile.ariaLabel}
          >
            <span className="action-tile-icon" aria-hidden="true">
              <IconComponent size={21} />
            </span>
            <span className="action-tile-body">
              <span className="action-tile-title-row">
                <span className="action-tile-title">{tile.label}</span>
                {tile.badge && (
                  <span className="action-tile-badge">{tile.badge}</span>
                )}
              </span>
              <span className="action-tile-subtitle">{tile.subtitle}</span>
            </span>
            <ChevronRight
              size={18}
              className="action-tile-chevron"
              aria-hidden="true"
            />
          </button>
        );
      })}
    </section>
  );
}

export function ImageSourcePicker({ mode, onPick, onClose }) {
  useEffect(() => {
    if (!mode) return undefined;
    const handleKey = (e) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        onClose();
      }
    };
    window.addEventListener('keydown', handleKey, true);
    return () => window.removeEventListener('keydown', handleKey, true);
  }, [mode, onClose]);

  if (!mode) return null;

  const title = mode === 'scene' ? 'Describe Scene' : 'Read Text from Image';
  const accent = mode === 'scene' ? 'var(--success)' : 'var(--warning)';

  return (
    <div
      className="modal-backdrop"
      role="dialog"
      aria-modal="true"
      aria-labelledby="source-picker-title"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div className="modal-sheet">
        <div className="sheet-handle" aria-hidden="true" />
        <div className="modal-header">
          <h2 id="source-picker-title" className="modal-title">
            {title}
          </h2>
          <button
            type="button"
            className="icon-btn compact"
            onClick={onClose}
            aria-label="Close image source picker"
          >
            <X size={20} />
          </button>
        </div>
        <p className="settings-desc">
          Choose whether to capture a live photo or pick an existing image or screenshot.
        </p>

        <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
          <button
            type="button"
            className="source-option"
            onClick={() => onPick('camera')}
          >
            <span
              className="source-option-icon"
              style={{
                color: accent,
                background: `color-mix(in srgb, ${accent} 14%, transparent)`,
              }}
              aria-hidden="true"
            >
              <Camera size={21} />
            </span>
            <span style={{ flex: 1 }}>
              <span className="action-tile-title" style={{ display: 'block' }}>
                Take Photo
              </span>
              <span className="action-tile-subtitle" style={{ display: 'block' }}>
                Use your camera right now
              </span>
            </span>
            <ChevronRight size={18} color="var(--text-muted)" aria-hidden="true" />
          </button>

          <button
            type="button"
            className="source-option"
            onClick={() => onPick('gallery')}
          >
            <span
              className="source-option-icon"
              style={{
                color: 'var(--accent)',
                background: 'rgba(56, 189, 248, 0.14)',
              }}
              aria-hidden="true"
            >
              <ImageIcon size={21} />
            </span>
            <span style={{ flex: 1 }}>
              <span className="action-tile-title" style={{ display: 'block' }}>
                Choose from Gallery or File
              </span>
              <span className="action-tile-subtitle" style={{ display: 'block' }}>
                Pick a saved photo or screenshot
              </span>
            </span>
            <ChevronRight size={18} color="var(--text-muted)" aria-hidden="true" />
          </button>
        </div>
      </div>
    </div>
  );
}
