import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../models/glide_models.dart';
import '../services/glide_api_client.dart';
import '../theme/glide_theme.dart';

class CodeHelpSheet extends StatefulWidget {
  const CodeHelpSheet({
    super.key,
    required this.apiClient,
    required this.activeDocName,
    required this.speech,
    required this.speechStatusNotifier,
    required this.onEnsureSpeechInitialized,
    required this.onSpeak,
    required this.onStopSpeaking,
    required this.onResultRecorded,
  });

  final GlideApiClient apiClient;
  final String? activeDocName;
  final stt.SpeechToText speech;
  final ValueNotifier<String> speechStatusNotifier;
  final Future<bool> Function() onEnsureSpeechInitialized;
  final Future<void> Function(String text) onSpeak;
  final Future<void> Function() onStopSpeaking;
  final void Function(String question, String summary) onResultRecorded;

  @override
  State<CodeHelpSheet> createState() => _CodeHelpSheetState();
}

class _CodeHelpSheetState extends State<CodeHelpSheet> {
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _questionController = TextEditingController();

  bool _isAnalyzing = false;
  bool _isDictating = false;
  bool _copied = false;
  String _spokenSummary = '';
  String _codeFix = '';
  String? _loadedFileName;
  String? _lastProvider;
  Timer? _copiedTimer;

  @override
  void initState() {
    super.initState();
    widget.speechStatusNotifier.addListener(_onSpeechStatusChanged);
  }

  void _onSpeechStatusChanged() {
    final status = widget.speechStatusNotifier.value;
    if ((status == stt.SpeechToText.doneStatus ||
            status == stt.SpeechToText.notListeningStatus) &&
        _isDictating &&
        mounted) {
      setState(() => _isDictating = false);
    }
  }

  @override
  void dispose() {
    widget.speechStatusNotifier.removeListener(_onSpeechStatusChanged);
    _copiedTimer?.cancel();
    if (_isDictating) {
      unawaited(widget.speech.cancel());
    }
    _codeController.dispose();
    _questionController.dispose();
    super.dispose();
  }

  Future<void> _stopModalAudioAndMic() async {
    await widget.onStopSpeaking();
    if (_isDictating) {
      try {
        await widget.speech.cancel();
      } catch (_) {
        // Ignore if speech plugin is unavailable.
      }
      if (!mounted) return;
      setState(() => _isDictating = false);
    }
  }

  Future<void> _pasteFromClipboard() async {
    unawaited(HapticFeedback.selectionClick());
    final data = await Clipboard.getData('text/plain');
    final text = data?.text;
    if (text == null || text.trim().isEmpty) {
      await widget.onSpeak('Clipboard is empty.');
      return;
    }
    if (!mounted) return;
    setState(() {
      _codeController.text = text;
      _loadedFileName = null;
    });
  }

  Future<void> _loadCodeFile() async {
    unawaited(HapticFeedback.selectionClick());
    try {
      final PlatformFile? picked = await FilePicker.pickFile(type: FileType.any);
      if (picked == null) return;
      final Uint8List bytes = await picked.readAsBytes();
      if (bytes.isEmpty) return;
      final text = utf8.decode(bytes, allowMalformed: true);
      if (!mounted) return;
      setState(() {
        _codeController.text = text;
        _loadedFileName = picked.name;
      });
    } catch (_) {
      await widget.onSpeak('Could not load that code file.');
    }
  }

  void _clearInputs() {
    setState(() {
      _codeController.clear();
      _questionController.clear();
      _loadedFileName = null;
      _spokenSummary = '';
      _codeFix = '';
      _lastProvider = null;
    });
  }

  Future<void> _toggleDictation() async {
    unawaited(HapticFeedback.mediumImpact());
    await widget.onStopSpeaking();

    if (_isDictating) {
      try {
        await widget.speech.stop();
      } catch (_) {
        // Ignore stop errors.
      }
      if (!mounted) return;
      setState(() => _isDictating = false);
      return;
    }

    final available = await widget.onEnsureSpeechInitialized();
    if (!available) {
      const msg =
          'Microphone speech recognition is unavailable. Please type your debugging question.';
      if (!mounted) return;
      setState(() => _spokenSummary = msg);
      await widget.onSpeak(msg);
      return;
    }

    setState(() => _isDictating = true);

    try {
      await widget.speech.listen(
        onResult: (SpeechRecognitionResult result) {
          if (!mounted) return;
          setState(() {
            _questionController.text = result.recognizedWords;
            _questionController.selection = TextSelection.fromPosition(
              TextPosition(offset: _questionController.text.length),
            );
            if (result.finalResult) {
              _isDictating = false;
            }
          });
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.dictation,
          partialResults: true,
          cancelOnError: true,
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 3),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isDictating = false;
        _spokenSummary =
            'Unable to start microphone dictation. Please type your debugging question.';
      });
    }
  }

  Future<void> _analyzeCode() async {
    unawaited(HapticFeedback.mediumImpact());
    await _stopModalAudioAndMic();

    final question = _questionController.text.trim();
    if (question.isEmpty) {
      const msg = 'Please enter or dictate a debugging question first.';
      setState(() => _spokenSummary = msg);
      await widget.onSpeak(msg);
      return;
    }

    setState(() {
      _isAnalyzing = true;
      _copied = false;
    });

    try {
      final result = await widget.apiClient.analyzeCode(
        question: question,
        code: _codeController.text,
      );
      if (!mounted) return;
      setState(() {
        _spokenSummary = result.spokenSummary;
        _codeFix = result.codeFix;
        _lastProvider = result.provider;
        _isAnalyzing = false;
      });
      widget.onResultRecorded(question, result.spokenSummary);
      await widget.onSpeak(result.spokenSummary);
    } on GlideApiException catch (exc) {
      if (!mounted) return;
      setState(() {
        _spokenSummary = exc.message;
        _codeFix = '';
        _isAnalyzing = false;
      });
      await widget.onSpeak(exc.message);
    } catch (_) {
      const msg =
          'Could not reach Coding Copilot. Make sure the Glide backend is running.';
      if (!mounted) return;
      setState(() {
        _spokenSummary = msg;
        _isAnalyzing = false;
      });
      await widget.onSpeak(msg);
    }
  }

  Future<void> _copyFix() async {
    if (_codeFix.trim().isEmpty) return;
    unawaited(HapticFeedback.mediumImpact());
    await Clipboard.setData(ClipboardData(text: _codeFix));
    _copiedTimer?.cancel();
    if (mounted) {
      setState(() => _copied = true);
      _copiedTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _copied = false);
      });
    }
    await widget.onSpeak('Code fix copied.');
  }

  int _lineCount(String text) {
    if (text.trim().isEmpty) return 0;
    return '\n'.allMatches(text).length + 1;
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.92;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final structured = StructuredCodeSummary.tryParse(_spokenSummary);
    final codeLines = _lineCount(_codeController.text);
    final fixLines = _lineCount(_codeFix);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          unawaited(_stopModalAudioAndMic());
        },
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
          if (!_isAnalyzing) unawaited(_analyzeCode());
        },
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () {
          if (!_isAnalyzing) unawaited(_analyzeCode());
        },
      },
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 680),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: GlideColors.borderStrong,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Semantics(
                        header: true,
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: GlideColors.violet
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(
                                  color: GlideColors.violet
                                      .withValues(alpha: 0.3),
                                ),
                              ),
                              child: const Icon(
                                Icons.code_rounded,
                                color: GlideColors.violet,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 10),
                            const Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  'Coding Copilot',
                                  style: TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700,
                                    color: GlideColors.textPrimary,
                                  ),
                                ),
                                Text(
                                  'Screen-reader-friendly debugging',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: GlideColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: 'Close Coding Copilot',
                        child: IconButton(
                          onPressed: () {
                            unawaited(_stopModalAudioAndMic());
                            Navigator.of(context).pop();
                          },
                          tooltip: 'Close',
                          icon: const Icon(
                            Icons.close_rounded,
                            color: GlideColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (widget.activeDocName != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: GlideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: GlideColors.accent.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          const Icon(
                            Icons.description_outlined,
                            size: 16,
                            color: GlideColors.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Active file: ${widget.activeDocName} (used when code box is empty)',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: GlideColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  // Code toolbar
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      Text(
                        _loadedFileName != null
                            ? '$_loadedFileName · $codeLines lines'
                            : (codeLines > 0
                                ? 'Snippet · $codeLines lines'
                                : 'Code Input'),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: GlideColors.textSecondary,
                        ),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: <Widget>[
                          _MiniToolbarButton(
                            icon: Icons.content_paste_rounded,
                            label: 'Paste',
                            onTap: _pasteFromClipboard,
                          ),
                          _MiniToolbarButton(
                            icon: Icons.folder_open_rounded,
                            label: 'Load File',
                            onTap: _loadCodeFile,
                          ),
                          if (_codeController.text.isNotEmpty ||
                              _questionController.text.isNotEmpty)
                            _MiniToolbarButton(
                              icon: Icons.clear_all_rounded,
                              label: 'Clear',
                              onTap: _clearInputs,
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Semantics(
                    textField: true,
                    label: 'Code snippet input',
                    child: TextField(
                      controller: _codeController,
                      minLines: 4,
                      maxLines: 8,
                      onChanged: (_) => setState(() {}),
                      style: GlideTypography.codeStyle.copyWith(
                        color: GlideColors.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText:
                            'Paste code here, load a file, or leave blank to analyze the active document…',
                        hintStyle: const TextStyle(
                          color: GlideColors.textMuted,
                          fontSize: 13,
                        ),
                        filled: true,
                        fillColor: GlideColors.codeBg,
                        contentPadding: const EdgeInsets.all(14),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: GlideColors.border,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: GlideColors.violet,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Semantics(
                          textField: true,
                          label: 'Debugging question',
                          child: TextField(
                            controller: _questionController,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _analyzeCode(),
                            onChanged: (_) => setState(() {}),
                            style: const TextStyle(
                              fontSize: 15,
                              color: GlideColors.textPrimary,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Ask what is wrong or how to fix it…',
                              hintStyle: const TextStyle(
                                color: GlideColors.textMuted,
                              ),
                              filled: true,
                              fillColor: GlideColors.bg,
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                  color: GlideColors.border,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                  color: GlideColors.accent,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Semantics(
                        button: true,
                        label: _isDictating
                            ? 'Stop dictating question'
                            : 'Dictate debugging question',
                        child: SizedBox(
                          height: 50,
                          width: 50,
                          child: FilledButton(
                            onPressed: _isAnalyzing ? null : _toggleDictation,
                            style: FilledButton.styleFrom(
                              backgroundColor: _isDictating
                                  ? GlideColors.warning
                                  : GlideColors.surfaceRaised,
                              foregroundColor: _isDictating
                                  ? GlideColors.accentDarkText
                                  : GlideColors.violet,
                              side: BorderSide(
                                color: _isDictating
                                    ? GlideColors.warning
                                    : GlideColors.border,
                              ),
                              padding: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: Icon(
                              _isDictating
                                  ? Icons.mic_rounded
                                  : Icons.mic_none_rounded,
                              size: 22,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Semantics(
                    button: true,
                    label: 'Analyze Code',
                    hint: 'Sends your code and question to Glide Coding Copilot',
                    child: SizedBox(
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: _isAnalyzing ? null : _analyzeCode,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GlideColors.accent,
                          foregroundColor: GlideColors.accentDarkText,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: _isAnalyzing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: GlideColors.accentDarkText,
                                ),
                              )
                            : const Icon(Icons.auto_fix_high_rounded, size: 20),
                        label: Text(
                          _isAnalyzing ? 'Analyzing…' : 'Analyze Code',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_spokenSummary.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 16),
                    Row(
                      children: <Widget>[
                        const Text(
                          'Diagnosis',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: GlideColors.textSecondary,
                          ),
                        ),
                        if (_lastProvider != null) ...<Widget>[
                          const SizedBox(width: 8),
                          Text(
                            _lastProvider!.startsWith('groq:')
                                ? '· Groq'
                                : (_lastProvider!.startsWith('gemini:')
                                    ? '· Gemini'
                                    : ''),
                            style: const TextStyle(
                              fontSize: 12,
                              color: GlideColors.textMuted,
                            ),
                          ),
                        ],
                        const Spacer(),
                        TextButton.icon(
                          onPressed: () =>
                              unawaited(widget.onSpeak(_spokenSummary)),
                          icon: const Icon(Icons.volume_up_rounded, size: 16),
                          label: const Text('Replay'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Semantics(
                      container: true,
                      liveRegion: true,
                      label: 'Coding Copilot spoken summary',
                      value: _spokenSummary,
                      child: structured != null
                          ? _StructuredDiagnosisCard(summary: structured)
                          : Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: GlideColors.bg,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: GlideColors.accent
                                      .withValues(alpha: 0.45),
                                ),
                              ),
                              child: SelectableText(
                                _spokenSummary,
                                style: const TextStyle(
                                  fontSize: 15,
                                  height: 1.5,
                                  color: GlideColors.textPrimary,
                                ),
                              ),
                            ),
                    ),
                  ],
                  if (_codeFix.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 16),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        Text(
                          'Suggested Code Fix ($fixLines ${fixLines == 1 ? "line" : "lines"})',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: GlideColors.textSecondary,
                          ),
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  _codeController.text = _codeFix;
                                  _loadedFileName = 'applied fix';
                                });
                              },
                              child: const Text('Use as input'),
                            ),
                            Semantics(
                              button: true,
                              label: 'Copy Fix',
                              hint: 'Copies the suggested code fix to clipboard',
                              child: FilledButton.icon(
                                onPressed: _copyFix,
                                style: FilledButton.styleFrom(
                                  backgroundColor: GlideColors.success,
                                  foregroundColor: GlideColors.successDarkText,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                icon: Icon(
                                  _copied
                                      ? Icons.check_rounded
                                      : Icons.copy_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  _copied ? 'Copied' : 'Copy Fix',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: GlideColors.codeBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: GlideColors.success.withValues(alpha: 0.35),
                        ),
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SelectableText(
                          _codeFix,
                          style: GlideTypography.codeStyle,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniToolbarButton extends StatelessWidget {
  const _MiniToolbarButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: GlideColors.surfaceRaised,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: GlideColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 14, color: GlideColors.textSecondary),
            const SizedBox(width: 5),
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: GlideColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StructuredDiagnosisCard extends StatelessWidget {
  const _StructuredDiagnosisCard({required this.summary});

  final StructuredCodeSummary summary;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: GlideColors.bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: GlideColors.accent.withValues(alpha: 0.42)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (summary.scope != null)
            _DiagnosisRow(
              label: 'SCOPE',
              text: summary.scope!,
              color: GlideColors.accent,
            ),
          if (summary.functionName != null)
            _DiagnosisRow(
              label: 'FUNCTION',
              text: summary.functionName!,
              color: GlideColors.violet,
            ),
          if (summary.issue != null)
            _DiagnosisRow(
              label: 'ISSUE',
              text: summary.issue!,
              color: GlideColors.warning,
            ),
          if (summary.fix != null)
            _DiagnosisRow(
              label: 'FIX',
              text: summary.fix!,
              color: GlideColors.success,
              isLast: true,
            ),
        ],
      ),
    );
  }
}

class _DiagnosisRow extends StatelessWidget {
  const _DiagnosisRow({
    required this.label,
    required this.text,
    required this.color,
    this.isLast = false,
  });

  final String label;
  final String text;
  final Color color;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: color,
            ),
          ),
          const SizedBox(height: 3),
          SelectableText(
            text,
            style: const TextStyle(
              fontSize: 14.5,
              height: 1.45,
              color: GlideColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
