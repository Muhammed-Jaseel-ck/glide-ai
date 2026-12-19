import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../models/glide_models.dart';
import '../theme/glide_theme.dart';
import 'voice_orb.dart';

/// Hero stage card displaying Glide's live voice status, partial transcript,
/// latest user prompt, latest spoken reply, and quick replay/copy/history actions.
class ReplyStageCard extends StatelessWidget {
  const ReplyStageCard({
    super.key,
    required this.voiceState,
    required this.statusLabel,
    required this.latestReply,
    required this.isLoading,
    required this.backendConnected,
    required this.historyCount,
    this.latestPrompt,
    this.recognizedWords = '',
    this.lastProvider,
    this.onReplay,
    this.onCopy,
    this.onOpenHistory,
    this.onRetryConnection,
    this.onOpenSettings,
  });

  final VoiceState voiceState;
  final String statusLabel;
  final String latestReply;
  final bool isLoading;
  final bool backendConnected;
  final int historyCount;
  final String? latestPrompt;
  final String recognizedWords;
  final String? lastProvider;
  final VoidCallback? onReplay;
  final VoidCallback? onCopy;
  final VoidCallback? onOpenHistory;
  final VoidCallback? onRetryConnection;
  final VoidCallback? onOpenSettings;

  Color _accentForState() {
    switch (voiceState) {
      case VoiceState.listening:
        return GlideColors.warning;
      case VoiceState.speaking:
        return GlideColors.accent;
      case VoiceState.thinking:
        return GlideColors.violet;
      case VoiceState.offline:
        return GlideColors.warning;
      case VoiceState.ready:
        return GlideColors.success;
    }
  }

  String _friendlyProvider(String raw) {
    if (raw.startsWith('groq:')) return 'Groq';
    if (raw.startsWith('gemini:')) return 'Gemini';
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final accent = _accentForState();
    final isActive = voiceState == VoiceState.listening ||
        voiceState == VoiceState.speaking ||
        voiceState == VoiceState.thinking;

    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Glide latest spoken reply',
      value: '$statusLabel. $latestReply',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              isActive
                  ? Color.alphaBlend(
                      accent.withValues(alpha: 0.08),
                      GlideColors.surface,
                    )
                  : GlideColors.surfaceRaised.withValues(alpha: 0.85),
              GlideColors.surface,
            ],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: isActive
                ? accent.withValues(alpha: 0.65)
                : GlideColors.border,
            width: isActive ? 1.4 : 1,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
            if (isActive)
              BoxShadow(
                color: accent.withValues(alpha: 0.14),
                blurRadius: 28,
                offset: const Offset(0, 6),
              ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Top status bar
              Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.28),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        VoiceWaveformBars(
                          voiceState: voiceState,
                          height: 13,
                          color: accent,
                        ),
                        const SizedBox(width: 7),
                        Text(
                          statusLabel,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                            color: accent,
                          ),
                        ),
                        if (isLoading) ...<Widget>[
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: accent,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (lastProvider != null &&
                      lastProvider!.isNotEmpty) ...<Widget>[
                    const SizedBox(width: 8),
                    ExcludeSemantics(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: GlideColors.bg.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: GlideColors.borderSubtle),
                        ),
                        child: Text(
                          _friendlyProvider(lastProvider!),
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: GlideColors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (kIsWeb)
                    ExcludeSemantics(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: GlideColors.bg.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: GlideColors.borderSubtle),
                        ),
                        child: const Text(
                          'Esc to stop',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: GlideColors.textMuted,
                          ),
                        ),
                      ),
                    ),
                ],
              ),

              // Live recognized voice transcript while listening
              if (voiceState == VoiceState.listening) ...<Widget>[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: GlideColors.warningBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: GlideColors.warning.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    recognizedWords.isNotEmpty
                        ? '"$recognizedWords"'
                        : 'Listening for your voice… speak naturally.',
                    style: TextStyle(
                      fontSize: 15,
                      fontStyle: recognizedWords.isEmpty
                          ? FontStyle.normal
                          : FontStyle.italic,
                      height: 1.4,
                      color: GlideColors.warningText,
                    ),
                  ),
                ),
              ],

              // Recent prompt context chip
              if (latestPrompt != null &&
                  latestPrompt!.trim().isNotEmpty &&
                  voiceState != VoiceState.listening) ...<Widget>[
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.subdirectory_arrow_right_rounded,
                        size: 16,
                        color: GlideColors.textMuted,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        latestPrompt!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: GlideColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: 14),

              // Main readable reply body
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: SingleChildScrollView(
                  child: SelectableText(
                    latestReply,
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.55,
                      fontWeight: FontWeight.w400,
                      letterSpacing: -0.1,
                      color: GlideColors.textPrimary,
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 16),
              const Divider(height: 1, color: GlideColors.borderSubtle),
              const SizedBox(height: 10),

              // Quick utility bar: Replay, Copy, History, Offline recovery
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  _StageUtilityButton(
                    icon: Icons.volume_up_rounded,
                    label: 'Replay',
                    semanticHint: 'Reads the latest reply aloud again',
                    onPressed: onReplay,
                  ),
                  _StageUtilityButton(
                    icon: Icons.copy_rounded,
                    label: 'Copy',
                    semanticHint: 'Copies the latest reply to clipboard',
                    onPressed: onCopy,
                  ),
                  if (onOpenHistory != null)
                    _StageUtilityButton(
                      icon: Icons.history_rounded,
                      label: historyCount > 0
                          ? 'History ($historyCount)'
                          : 'History',
                      semanticHint: 'Opens recent conversation history',
                      onPressed: onOpenHistory,
                    ),
                  if (!backendConnected && onRetryConnection != null)
                    _StageUtilityButton(
                      icon: Icons.refresh_rounded,
                      label: 'Retry',
                      accentColor: GlideColors.warning,
                      semanticHint: 'Retries connection to the Glide backend',
                      onPressed: onRetryConnection,
                    ),
                  if (!backendConnected && onOpenSettings != null)
                    _StageUtilityButton(
                      icon: Icons.tune_rounded,
                      label: 'Server URL',
                      accentColor: GlideColors.accent,
                      semanticHint: 'Opens backend server URL settings',
                      onPressed: onOpenSettings,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StageUtilityButton extends StatelessWidget {
  const _StageUtilityButton({
    required this.icon,
    required this.label,
    required this.semanticHint,
    this.accentColor,
    this.onPressed,
  });

  final IconData icon;
  final String label;
  final String semanticHint;
  final Color? accentColor;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final fg = accentColor ?? GlideColors.textSecondary;
    return Semantics(
      button: true,
      label: label,
      hint: semanticHint,
      child: TextButton.icon(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: fg,
          backgroundColor: (accentColor ?? GlideColors.surfaceRaised)
              .withValues(alpha: accentColor == null ? 0.65 : 0.14),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          minimumSize: const Size(44, 36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
            side: BorderSide(
              color: (accentColor ?? GlideColors.border)
                  .withValues(alpha: accentColor == null ? 0.8 : 0.35),
            ),
          ),
        ),
        icon: Icon(icon, size: 15),
        label: Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
