import 'package:material_ui/material_ui.dart';

import '../models/glide_models.dart';
import '../services/glide_api_client.dart';
import '../theme/glide_theme.dart';

/// Proper StatefulWidget Settings Dialog so TextEditingController is disposed
/// cleanly inside State.dispose() with no closing-animation races.
class GlideSettingsDialog extends StatefulWidget {
  const GlideSettingsDialog({
    super.key,
    required this.initialUrl,
    required this.defaultUrl,
    required this.initialVoiceSettings,
    required this.onSave,
    required this.onTestConnection,
    required this.onTestVoice,
    required this.onValidationError,
    this.initialHealth,
  });

  final String initialUrl;
  final String defaultUrl;
  final VoiceSettings initialVoiceSettings;
  final HealthStatus? initialHealth;
  final void Function(String url, VoiceSettings voiceSettings) onSave;
  final Future<HealthStatus> Function(String url) onTestConnection;
  final ValueChanged<double> onTestVoice;
  final ValueChanged<String> onValidationError;

  @override
  State<GlideSettingsDialog> createState() => _GlideSettingsDialogState();
}

class _GlideSettingsDialogState extends State<GlideSettingsDialog> {
  late final TextEditingController _urlController;
  late VoiceSettings _voiceSettings;

  bool _testing = false;
  HealthStatus? _health;
  String? _testError;
  String? _urlError;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl);
    _voiceSettings = widget.initialVoiceSettings;
    _health = widget.initialHealth;
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  String? _validateUrl(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(cleaned);
    if (uri == null ||
        !(uri.isScheme('http') || uri.isScheme('https')) ||
        uri.host.isEmpty) {
      return 'Please enter a valid http or https server URL.';
    }
    return null;
  }

  Future<void> _testConnection() async {
    final validation = _validateUrl(_urlController.text);
    if (validation != null) {
      setState(() {
        _urlError = validation;
        _testError = null;
      });
      widget.onValidationError(validation);
      return;
    }

    final cleaned = _urlController.text.trim().replaceAll(RegExp(r'/+$'), '');
    setState(() {
      _urlError = null;
      _testing = true;
      _testError = null;
    });

    try {
      final status = await widget.onTestConnection(cleaned);
      if (!mounted) return;
      setState(() {
        _health = status;
        _testing = false;
      });
    } on GlideApiException catch (exc) {
      if (!mounted) return;
      setState(() {
        _health = null;
        _testError = exc.message;
        _testing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _health = null;
        _testError = 'Could not reach that backend server.';
        _testing = false;
      });
    }
  }

  void _handleSave() {
    final validation = _validateUrl(_urlController.text);
    if (validation != null) {
      setState(() => _urlError = validation);
      widget.onValidationError(validation);
      return;
    }
    final cleaned = _urlController.text.trim().replaceAll(RegExp(r'/+$'), '');
    Navigator.of(context).pop();
    widget.onSave(cleaned, _voiceSettings);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: GlideColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: GlideColors.borderStrong),
      ),
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
      contentPadding: const EdgeInsets.fromLTRB(22, 8, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      title: Semantics(
        header: true,
        child: Row(
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: GlideColors.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.tune_rounded,
                color: GlideColors.accent,
                size: 19,
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Backend Server URL',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: GlideColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text(
                'Configure your local or Render HTTPS backend URL, voice preferences, and connection status.',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.4,
                  color: GlideColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Semantics(
                textField: true,
                label: 'Backend server URL',
                child: TextField(
                  controller: _urlController,
                  keyboardType: TextInputType.url,
                  onChanged: (_) {
                    if (_urlError != null) {
                      setState(() => _urlError = null);
                    }
                  },
                  style: const TextStyle(
                    fontSize: 14.5,
                    color: GlideColors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: 'https://glide-ai-backend.onrender.com',
                    hintStyle: const TextStyle(color: GlideColors.textMuted),
                    errorText: _urlError,
                    filled: true,
                    fillColor: GlideColors.bg,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: GlideColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: GlideColors.accent,
                        width: 1.5,
                      ),
                    ),
                    errorBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: GlideColors.danger),
                    ),
                    focusedErrorBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: GlideColors.danger,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  OutlinedButton.icon(
                    onPressed: _testing ? null : _testConnection,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: GlideColors.accent,
                      side: const BorderSide(color: GlideColors.borderStrong),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: _testing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: GlideColors.accent,
                            ),
                          )
                        : const Icon(Icons.wifi_tethering_rounded, size: 17),
                    label: Text(_testing ? 'Testing…' : 'Test Connection'),
                  ),
                  const SizedBox(width: 8),
                  if (_health != null && _health!.connected)
                    Expanded(
                      child: Text(
                        _health!.latencyMs != null
                            ? 'Online (${_health!.latencyMs} ms)'
                            : 'Online',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: GlideColors.success,
                        ),
                      ),
                    ),
                ],
              ),
              if (_testError != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _testError!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: GlideColors.dangerSoft,
                  ),
                ),
              ],
              if (_health != null &&
                  (_health!.groqConfigured != null ||
                      _health!.geminiConfigured != null)) ...<Widget>[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    if (_health!.groqConfigured != null)
                      _ProviderStatusChip(
                        name: 'Groq',
                        configured: _health!.groqConfigured!,
                      ),
                    if (_health!.geminiConfigured != null)
                      _ProviderStatusChip(
                        name: 'Gemini',
                        configured: _health!.geminiConfigured!,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              const Divider(color: GlideColors.borderSubtle),
              const SizedBox(height: 12),
              const Text(
                'Voice & Accessibility',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: GlideColors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                value: _voiceSettings.autoSpeak,
                onChanged: (bool value) {
                  setState(() {
                    _voiceSettings = _voiceSettings.copyWith(autoSpeak: value);
                  });
                },
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Auto-speak replies',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: GlideColors.textPrimary,
                  ),
                ),
                subtitle: const Text(
                  'Read responses aloud automatically after each command',
                  style: TextStyle(
                    fontSize: 12,
                    color: GlideColors.textSecondary,
                  ),
                ),
                activeTrackColor: GlideColors.accent,
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  const Text(
                    'Speech rate',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: GlideColors.textPrimary,
                    ),
                  ),
                  Text(
                    '${_voiceSettings.speechRateMultiplier.toStringAsFixed(1)}×',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: GlideColors.accent,
                    ),
                  ),
                ],
              ),
              Slider(
                value: _voiceSettings.speechRateMultiplier,
                min: 0.6,
                max: 1.5,
                divisions: 9,
                activeColor: GlideColors.accent,
                inactiveColor: GlideColors.border,
                onChanged: (double value) {
                  setState(() {
                    _voiceSettings =
                        _voiceSettings.copyWith(speechRateMultiplier: value);
                  });
                },
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () =>
                      widget.onTestVoice(_voiceSettings.speechRateMultiplier),
                  icon: const Icon(Icons.volume_up_rounded, size: 17),
                  label: const Text('Preview Voice Speed'),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: GlideColors.bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: GlideColors.borderSubtle),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Keyboard Shortcuts',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: GlideColors.textSecondary,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Esc — Stop speaking & cancel mic\n'
                      'Enter — Send command\n'
                      'Ctrl / Cmd + Enter — Analyze code in Copilot',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: GlideColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        Semantics(
          button: true,
          label: 'Reset server URL to default',
          child: TextButton(
            onPressed: () {
              setState(() {
                _urlController.text = widget.defaultUrl;
                _urlError = null;
              });
            },
            child: const Text('Reset Default'),
          ),
        ),
        Semantics(
          button: true,
          label: 'Cancel server settings',
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
        Semantics(
          button: true,
          label: 'Save server URL',
          child: FilledButton(
            onPressed: _handleSave,
            style: FilledButton.styleFrom(
              backgroundColor: GlideColors.accent,
              foregroundColor: GlideColors.accentDarkText,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text(
              'Save',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }
}

class _ProviderStatusChip extends StatelessWidget {
  const _ProviderStatusChip({required this.name, required this.configured});

  final String name;
  final bool configured;

  @override
  Widget build(BuildContext context) {
    final color = configured ? GlideColors.success : GlideColors.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            configured ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            size: 13,
            color: color,
          ),
          const SizedBox(width: 5),
          Text(
            configured ? '$name Ready' : '$name Key Missing',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
