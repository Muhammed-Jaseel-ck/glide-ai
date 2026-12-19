import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../models/glide_models.dart';
import '../theme/glide_theme.dart';

/// Accessible 2x2 quick action grid for Glide's core multimodal workflows.
class ActionTilesGrid extends StatelessWidget {
  const ActionTilesGrid({
    super.key,
    required this.isBusy,
    required this.onReadDoc,
    required this.onScene,
    required this.onReadText,
    required this.onCodeHelp,
    this.activeDocument,
  });

  final bool isBusy;
  final VoidCallback onReadDoc;
  final VoidCallback onScene;
  final VoidCallback onReadText;
  final VoidCallback onCodeHelp;
  final ActiveDocumentInfo? activeDocument;

  @override
  Widget build(BuildContext context) {
    final docSubtitle = activeDocument != null
        ? activeDocument!.name
        : 'PDF, DOCX & code';

    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _ActionTileButton(
                label: 'Read Doc',
                subtitle: docSubtitle,
                badge: activeDocument != null ? 'Loaded' : null,
                semanticHint:
                    'Pick a PDF, Word, text, or code document for Glide to summarize',
                icon: Icons.upload_file_outlined,
                accentColor: GlideColors.accent,
                onPressed: isBusy ? null : onReadDoc,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ActionTileButton(
                label: 'Scene',
                subtitle: 'Camera or photo',
                semanticHint:
                    'Capture or choose a photo for a blind-friendly scene description',
                icon: Icons.camera_alt_outlined,
                accentColor: GlideColors.success,
                onPressed: isBusy ? null : onScene,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: _ActionTileButton(
                label: 'Read Text',
                subtitle: kIsWeb ? 'Cloud OCR' : 'Offline OCR + tips',
                semanticHint:
                    'Capture or choose a photo to read visible text aloud',
                icon: Icons.document_scanner_outlined,
                accentColor: GlideColors.warning,
                onPressed: isBusy ? null : onReadText,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ActionTileButton(
                label: 'Code Help',
                subtitle: 'Debug copilot',
                semanticHint:
                    'Open Coding Copilot to debug pasted code or the loaded document',
                icon: Icons.code_rounded,
                accentColor: GlideColors.violet,
                onPressed: isBusy ? null : onCodeHelp,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ActionTileButton extends StatefulWidget {
  const _ActionTileButton({
    required this.label,
    required this.subtitle,
    required this.semanticHint,
    required this.icon,
    required this.accentColor,
    required this.onPressed,
    this.badge,
  });

  final String label;
  final String subtitle;
  final String semanticHint;
  final IconData icon;
  final Color accentColor;
  final VoidCallback? onPressed;
  final String? badge;

  @override
  State<_ActionTileButton> createState() => _ActionTileButtonState();
}

class _ActionTileButtonState extends State<_ActionTileButton> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final highlight = enabled && (_hovered || _focused);

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      hint: widget.semanticHint,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.55,
        child: Material(
          color: highlight ? GlideColors.surfaceRaised : GlideColors.surface,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            onTap: widget.onPressed,
            onHover: (bool value) => setState(() => _hovered = value),
            onFocusChange: (bool value) => setState(() => _focused = value),
            borderRadius: BorderRadius.circular(18),
            hoverColor: widget.accentColor.withValues(alpha: 0.06),
            focusColor: widget.accentColor.withValues(alpha: 0.1),
            splashColor: widget.accentColor.withValues(alpha: 0.14),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: highlight
                      ? widget.accentColor.withValues(alpha: 0.65)
                      : GlideColors.border,
                  width: _focused ? 1.5 : 1,
                ),
                boxShadow: highlight
                    ? <BoxShadow>[
                        BoxShadow(
                          color: widget.accentColor.withValues(alpha: 0.12),
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: widget.accentColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: widget.accentColor.withValues(alpha: 0.24),
                      ),
                    ),
                    child: Icon(
                      widget.icon,
                      color: widget.accentColor,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                widget.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.1,
                                  color: GlideColors.textPrimary,
                                ),
                              ),
                            ),
                            if (widget.badge != null) ...<Widget>[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: widget.accentColor
                                      .withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  widget.badge!,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: widget.accentColor,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: GlideColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: highlight
                        ? widget.accentColor
                        : GlideColors.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows an accessible picker sheet so users can either take a photo
/// or choose an existing image/screenshot on mobile, tablet, or desktop web.
Future<ImageSource?> showImageSourcePicker(
  BuildContext context, {
  required String mode,
}) {
  final title = mode == 'scene' ? 'Describe Scene' : 'Read Text from Image';
  final accent =
      mode == 'scene' ? GlideColors.success : GlideColors.warning;

  return showModalBottomSheet<ImageSource>(
    context: context,
    backgroundColor: GlideColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      side: BorderSide(color: GlideColors.border),
    ),
    builder: (BuildContext sheetContext) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: GlideColors.borderStrong,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: GlideColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Choose whether to capture a live photo or pick an existing image or screenshot.',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: GlideColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                _SourceOptionTile(
                  icon: Icons.photo_camera_outlined,
                  title: 'Take Photo',
                  subtitle: 'Use your camera right now',
                  accentColor: accent,
                  onTap: () =>
                      Navigator.of(sheetContext).pop(ImageSource.camera),
                ),
                const SizedBox(height: 10),
                _SourceOptionTile(
                  icon: Icons.photo_library_outlined,
                  title: 'Choose from Gallery or File',
                  subtitle: 'Pick a saved photo or screenshot',
                  accentColor: GlideColors.accent,
                  onTap: () =>
                      Navigator.of(sheetContext).pop(ImageSource.gallery),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _SourceOptionTile extends StatelessWidget {
  const _SourceOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accentColor,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: title,
      hint: subtitle,
      child: Material(
        color: GlideColors.surfaceRaised,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: GlideColors.border),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: accentColor, size: 21),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: GlideColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: GlideColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: GlideColors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
