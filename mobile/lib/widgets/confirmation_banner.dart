import 'package:material_ui/material_ui.dart';

import '../models/glide_models.dart';
import '../theme/glide_theme.dart';

/// Displays active document context with metadata and clear action.
class ActiveDocumentBanner extends StatelessWidget {
  const ActiveDocumentBanner({
    super.key,
    required this.document,
    required this.isLoading,
    required this.onClear,
    this.onAskAboutDoc,
  });

  final ActiveDocumentInfo document;
  final bool isLoading;
  final VoidCallback onClear;
  final VoidCallback? onAskAboutDoc;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: 'Active document: ${document.name}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: <Color>[
              GlideColors.accent.withValues(alpha: 0.12),
              GlideColors.surfaceRaised,
            ],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: GlideColors.accent.withValues(alpha: 0.4),
          ),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: GlideColors.accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.description_outlined,
                color: GlideColors.accent,
                size: 19,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    document.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: GlideColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    document.metaSummary,
                    style: const TextStyle(
                      fontSize: 12,
                      color: GlideColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (onAskAboutDoc != null)
              Semantics(
                button: true,
                label: 'Debug or ask about ${document.name}',
                child: IconButton(
                  onPressed: isLoading ? null : onAskAboutDoc,
                  tooltip: 'Open in Code Help',
                  icon: const Icon(
                    Icons.code_rounded,
                    size: 19,
                    color: GlideColors.violet,
                  ),
                ),
              ),
            Semantics(
              button: true,
              label: 'Close active document ${document.name}',
              hint: 'Clears the active document context',
              child: IconButton(
                onPressed: isLoading ? null : onClear,
                tooltip: 'Close document',
                icon: const Icon(
                  Icons.close_rounded,
                  size: 19,
                  color: GlideColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// High-contrast safety guardrail banner shown before destructive actions.
class ConfirmationBanner extends StatelessWidget {
  const ConfirmationBanner({
    super.key,
    required this.description,
    required this.isLoading,
    required this.onConfirm,
    required this.onCancel,
  });

  final String description;
  final bool isLoading;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Confirmation required: $description',
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: GlideColors.warningBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: GlideColors.warning.withValues(alpha: 0.85),
            width: 1.5,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: GlideColors.warning.withValues(alpha: 0.14),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: GlideColors.warning.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.warning_amber_rounded,
                    color: GlideColors.warning,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'CONFIRMATION REQUIRED',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.9,
                          color: GlideColors.warning,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        description,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: GlideColors.warningText,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: Semantics(
                    button: true,
                    label: 'Confirm action',
                    hint: 'Executes: $description',
                    child: SizedBox(
                      height: 46,
                      child: FilledButton.icon(
                        onPressed: isLoading ? null : onConfirm,
                        style: FilledButton.styleFrom(
                          backgroundColor: GlideColors.danger,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: const Text(
                          'Confirm',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    button: true,
                    label: 'Cancel action',
                    hint: 'Cancels the pending deletion safely',
                    child: SizedBox(
                      height: 46,
                      child: OutlinedButton(
                        onPressed: isLoading ? null : onCancel,
                        style: OutlinedButton.styleFrom(
                          backgroundColor: GlideColors.surface,
                          foregroundColor: GlideColors.textPrimary,
                          side: const BorderSide(
                            color: GlideColors.borderStrong,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
