import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/glide_models.dart';
import '../theme/glide_theme.dart';

/// Animated equalizer / pulse indicator reflecting Glide's live audio state.
/// Automatically becomes static when the user prefers reduced motion.
class VoiceWaveformBars extends StatefulWidget {
  const VoiceWaveformBars({
    super.key,
    required this.voiceState,
    this.barCount = 4,
    this.height = 18,
    this.color,
  });

  final VoiceState voiceState;
  final int barCount;
  final double height;
  final Color? color;

  @override
  State<VoiceWaveformBars> createState() => _VoiceWaveformBarsState();
}

class _VoiceWaveformBarsState extends State<VoiceWaveformBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  bool get _isAnimatedState =>
      widget.voiceState == VoiceState.listening ||
      widget.voiceState == VoiceState.speaking ||
      widget.voiceState == VoiceState.thinking;

  @override
  void didUpdateWidget(covariant VoiceWaveformBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.voiceState != widget.voiceState) {
      _syncAnimation();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  void _syncAnimation() {
    final disableAnimations = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_isAnimatedState && !disableAnimations) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0.25;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Color _resolveColor() {
    if (widget.color != null) return widget.color!;
    switch (widget.voiceState) {
      case VoiceState.listening:
        return GlideColors.warning;
      case VoiceState.speaking:
        return GlideColors.accent;
      case VoiceState.thinking:
        return GlideColors.violet;
      case VoiceState.offline:
        return GlideColors.warning;
      case VoiceState.ready:
        return GlideColors.textSecondary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final barColor = _resolveColor();
    final active = _isAnimatedState;

    return ExcludeSemantics(
      child: SizedBox(
        height: widget.height,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (BuildContext context, _) {
            return Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: List<Widget>.generate(widget.barCount, (int index) {
                double fraction;
                if (!active) {
                  fraction = (index == 1 || index == 2) ? 0.45 : 0.28;
                } else {
                  final phase =
                      (_controller.value * 2 * math.pi) + (index * 0.95);
                  final wave = (math.sin(phase) + 1) / 2;
                  fraction = 0.28 + (wave * 0.72);
                }

                return Container(
                  width: 3,
                  height: (widget.height * fraction).clamp(4.0, widget.height),
                  margin: EdgeInsets.only(
                    right: index == widget.barCount - 1 ? 0 : 3,
                  ),
                  decoration: BoxDecoration(
                    color: barColor,
                    borderRadius: BorderRadius.circular(999),
                  ),
                );
              }),
            );
          },
        ),
      ),
    );
  }
}

/// Subtle radial brand orb used on the hero reply stage to communicate state.
class GlideBrandMark extends StatelessWidget {
  const GlideBrandMark({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: GlideColors.brandGradient,
        borderRadius: BorderRadius.circular(size * 0.31),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: GlideColors.accent.withValues(alpha: 0.22),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Icon(
        Icons.graphic_eq_rounded,
        color: GlideColors.accentDarkText,
        size: size * 0.56,
      ),
    );
  }
}
