import {
  Camera,
  Image as ImageIcon,
  Radio,
  SwitchCamera,
  X,
} from 'lucide-react';
import { useCallback, useEffect, useRef, useState } from 'react';

const MAX_CAPTURE_WIDTH = 1600;
const AUTO_INTERVAL_MS = 8000;

export function LiveCameraModal({
  open,
  mode,
  isBusy,
  isSpeaking = false,
  lastCaption,
  onModeChange,
  onCapture,
  onPickGallery,
  onClose,
  onSpeak,
}) {
  const [facingMode, setFacingMode] = useState('environment');
  const [streamReady, setStreamReady] = useState(false);
  const [cameraError, setCameraError] = useState(null);
  const [autoMode, setAutoMode] = useState(false);
  const [flash, setFlash] = useState(false);

  const videoRef = useRef(null);
  const canvasRef = useRef(null);
  const streamRef = useRef(null);
  const isBusyRef = useRef(isBusy);
  isBusyRef.current = isBusy;
  const isSpeakingRef = useRef(isSpeaking);
  isSpeakingRef.current = isSpeaking;
  const onCaptureRef = useRef(onCapture);
  onCaptureRef.current = onCapture;
  const onSpeakRef = useRef(onSpeak);
  onSpeakRef.current = onSpeak;
  const modeRef = useRef(mode);
  modeRef.current = mode;

  const stopStream = useCallback(() => {
    const stream = streamRef.current;
    streamRef.current = null;
    if (stream) {
      stream.getTracks().forEach((track) => {
        try {
          track.stop();
        } catch {
          // Ignore stop errors.
        }
      });
    }
    if (videoRef.current) {
      videoRef.current.srcObject = null;
    }
    setStreamReady(false);
  }, []);

  const startStream = useCallback(
    async (desiredFacing) => {
      stopStream();
      setCameraError(null);

      if (
        typeof navigator === 'undefined' ||
        !navigator.mediaDevices ||
        typeof navigator.mediaDevices.getUserMedia !== 'function'
      ) {
        const msg =
          'Live camera is not supported in this browser. Choose a photo from your files instead.';
        setCameraError(msg);
        onSpeakRef.current?.(msg);
        return;
      }

      try {
        const stream = await navigator.mediaDevices.getUserMedia({
          audio: false,
          video: {
            facingMode: { ideal: desiredFacing },
            width: { ideal: 1280 },
            height: { ideal: 720 },
          },
        });
        streamRef.current = stream;
        if (videoRef.current) {
          videoRef.current.srcObject = stream;
          await videoRef.current.play().catch(() => {});
        }
        setStreamReady(true);
      } catch (err) {
        const denied =
          err?.name === 'NotAllowedError' || err?.name === 'PermissionDeniedError';
        const notFound =
          err?.name === 'NotFoundError' || err?.name === 'DevicesNotFoundError';
        const msg = denied
          ? 'Camera permission was denied. Allow camera access or choose a photo from your files.'
          : notFound
            ? 'No camera was found on this device. Choose a photo from your files instead.'
            : 'Unable to start live camera. Choose a photo from your files instead.';
        setCameraError(msg);
        onSpeakRef.current?.(msg);
      }
    },
    [stopStream]
  );

  useEffect(() => {
    if (!open) {
      setAutoMode(false);
      setCameraError(null);
      stopStream();
      return undefined;
    }
    startStream(facingMode);
    return () => {
      stopStream();
    };
  }, [open, facingMode, startStream, stopStream]);

  const captureFrame = useCallback(
    ({ keepOpen = false } = {}) => {
      const video = videoRef.current;
      const canvas = canvasRef.current;
      if (!video || !canvas || !streamReady || video.videoWidth === 0) return;

      const scale =
        video.videoWidth > MAX_CAPTURE_WIDTH
          ? MAX_CAPTURE_WIDTH / video.videoWidth
          : 1;
      canvas.width = Math.round(video.videoWidth * scale);
      canvas.height = Math.round(video.videoHeight * scale);

      const ctx = canvas.getContext('2d');
      if (!ctx) return;

      if (facingMode === 'user') {
        ctx.translate(canvas.width, 0);
        ctx.scale(-1, 1);
      }
      ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
      ctx.setTransform(1, 0, 0, 1, 0, 0);

      setFlash(true);
      setTimeout(() => setFlash(false), 160);

      canvas.toBlob(
        (blob) => {
          if (!blob || blob.size === 0) return;
          const file = new File([blob], `glide-${modeRef.current}.jpg`, {
            type: 'image/jpeg',
          });
          if (!keepOpen) {
            setAutoMode(false);
            stopStream();
          }
          onCaptureRef.current?.(file, {
            mode: modeRef.current,
            keepCameraOpen: keepOpen,
          });
        },
        'image/jpeg',
        0.86
      );
    },
    [facingMode, stopStream, streamReady]
  );

  // Auto live-describe loop while autoMode is ON (waits until previous analysis & speech finish).
  useEffect(() => {
    if (!open || !autoMode || !streamReady || cameraError) return undefined;
    if (!isBusyRef.current && !isSpeakingRef.current) {
      captureFrame({ keepOpen: true });
    }
    const id = setInterval(() => {
      if (!isBusyRef.current && !isSpeakingRef.current) {
        captureFrame({ keepOpen: true });
      }
    }, AUTO_INTERVAL_MS);
    return () => clearInterval(id);
  }, [open, autoMode, streamReady, cameraError, captureFrame]);

  useEffect(() => {
    if (!open) return undefined;
    const handleKey = (e) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        setAutoMode(false);
        stopStream();
        onClose();
      } else if (
        (e.key === ' ' || e.key === 'Enter') &&
        streamReady &&
        !isBusyRef.current &&
        e.target.tagName !== 'BUTTON'
      ) {
        e.preventDefault();
        captureFrame({ keepOpen: autoMode });
      }
    };
    window.addEventListener('keydown', handleKey, true);
    return () => window.removeEventListener('keydown', handleKey, true);
  }, [open, streamReady, autoMode, captureFrame, onClose, stopStream]);

  if (!open) return null;

  return (
    <div
      className="modal-backdrop center"
      role="dialog"
      aria-modal="true"
      aria-label={mode === 'scene' ? 'Live camera scene describer' : 'Live camera text reader'}
      onClick={(e) => {
        if (e.target === e.currentTarget) {
          setAutoMode(false);
          stopStream();
          onClose();
        }
      }}
    >
      <div className="camera-modal">
        <div className="camera-topbar">
          <div className="seg-nav camera-mode-nav" role="group" aria-label="Camera mode">
            <button
              type="button"
              className={`seg-tab${mode === 'scene' ? ' active' : ''}`}
              aria-pressed={mode === 'scene'}
              onClick={() => onModeChange('scene')}
            >
              Scene
            </button>
            <button
              type="button"
              className={`seg-tab${mode === 'ocr' ? ' active' : ''}`}
              aria-pressed={mode === 'ocr'}
              onClick={() => onModeChange('ocr')}
            >
              Read Text
            </button>
          </div>

          <button
            type="button"
            className="camera-icon-pill"
            aria-label="Close live camera"
            onClick={() => {
              setAutoMode(false);
              stopStream();
              onClose();
            }}
          >
            <X size={20} />
          </button>
        </div>

        <div className="camera-stage">
          {cameraError ? (
            <div className="camera-fallback">
              <Camera size={32} strokeWidth={1.6} aria-hidden="true" />
              <p>{cameraError}</p>
              <button
                type="button"
                className="btn btn-primary"
                onClick={() => {
                  stopStream();
                  onPickGallery();
                }}
              >
                <ImageIcon size={17} aria-hidden="true" />
                Choose Photo from Files
              </button>
            </div>
          ) : (
            <>
              <video
                ref={videoRef}
                className={`camera-video${facingMode === 'user' ? ' mirrored' : ''}`}
                autoPlay
                playsInline
                muted
              />
              {flash && <div className="camera-flash" aria-hidden="true" />}
              {!streamReady && (
                <div className="camera-loading" role="status">
                  <span className="spinner" aria-hidden="true" />
                  <span>Starting camera…</span>
                </div>
              )}
              {(isBusy || autoMode || lastCaption) && streamReady && (
                <div className="camera-overlay-caption" aria-live="polite">
                  {isBusy ? (
                    <span style={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}>
                      <span className="spinner" aria-hidden="true" />
                      {mode === 'scene' ? 'Describing scene…' : 'Reading text…'}
                    </span>
                  ) : (
                    <span>
                      {lastCaption ||
                        (autoMode
                          ? 'Live Vision active — capturing every 8s…'
                          : '')}
                    </span>
                  )}
                </div>
              )}
            </>
          )}
          <canvas ref={canvasRef} hidden />
        </div>

        <div className="camera-controls">
          <div className="camera-left-controls">
            <button
              type="button"
              className="camera-side-btn"
              aria-label="Choose an existing photo or screenshot"
              onClick={() => {
                setAutoMode(false);
                stopStream();
                onPickGallery();
              }}
            >
              <ImageIcon size={20} aria-hidden="true" />
              <span>Gallery</span>
            </button>
          </div>

          <button
            type="button"
            className="camera-shutter-btn"
            disabled={!streamReady || isBusy}
            aria-label={
              mode === 'scene'
                ? 'Take photo to describe scene'
                : 'Take photo to read text'
            }
            onClick={() => captureFrame({ keepOpen: autoMode })}
          >
            <span className="camera-shutter-inner" />
          </button>

          <div className="camera-right-controls">
            <button
              type="button"
              className={`camera-side-btn${autoMode ? ' live-on' : ''}`}
              disabled={!streamReady}
              aria-pressed={autoMode}
              aria-label={
                autoMode
                  ? 'Stop automatic live camera narration'
                  : 'Start automatic live camera narration every 8 seconds'
              }
              onClick={() => setAutoMode((prev) => !prev)}
            >
              <Radio size={19} aria-hidden="true" />
              <span>{autoMode ? 'Live On' : 'Auto'}</span>
            </button>

            <button
              type="button"
              className="camera-side-btn"
              disabled={!streamReady}
              aria-label="Switch front or rear camera"
              onClick={() =>
                setFacingMode((prev) =>
                  prev === 'environment' ? 'user' : 'environment'
                )
              }
            >
              <SwitchCamera size={20} aria-hidden="true" />
              <span>Flip</span>
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
