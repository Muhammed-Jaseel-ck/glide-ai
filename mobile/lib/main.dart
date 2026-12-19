import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:accessible_flutter_tts/accessible_flutter_tts.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'models/glide_models.dart';
import 'services/glide_api_client.dart';
import 'services/ocr_service.dart';
import 'theme/glide_theme.dart';
import 'widgets/action_tiles.dart';
import 'widgets/code_help_sheet.dart';
import 'widgets/confirmation_banner.dart';
import 'widgets/history_sheet.dart';
import 'widgets/reply_stage_card.dart';
import 'widgets/settings_dialog.dart';
import 'widgets/tasks_panel.dart';
import 'widgets/voice_orb.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GlideApp());
}

class GlideApp extends StatelessWidget {
  const GlideApp({super.key, this.httpClient});

  /// Optional injected HTTP client for unit/widget testing.
  final http.Client? httpClient;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Glide AI',
      debugShowCheckedModeBanner: false,
      theme: buildGlideTheme(),
      home: GlideHomeScreen(httpClient: httpClient),
    );
  }
}

class GlideHomeScreen extends StatefulWidget {
  const GlideHomeScreen({super.key, this.httpClient});

  final http.Client? httpClient;

  @override
  State<GlideHomeScreen> createState() => _GlideHomeScreenState();
}

class _GlideHomeScreenState extends State<GlideHomeScreen> {
  static const bool _hasExplicitBackendEnv = bool.hasEnvironment('BACKEND_URL');
  static const String _defaultBackendUrl = String.fromEnvironment(
    'BACKEND_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );
  static const int _maxHistoryEntries = 30;
  static const double _desktopBreakpoint = 880;

  static String _resolveInitialBackendUrl() {
    if (_hasExplicitBackendEnv || !kIsWeb) {
      return _defaultBackendUrl;
    }
    final host = Uri.base.host;
    if (host.isEmpty || host == '127.0.0.1' || host == 'localhost') {
      return _defaultBackendUrl;
    }
    return '${Uri.base.scheme}://$host:8000';
  }

  late String _backendUrl = _resolveInitialBackendUrl();
  late final GlideApiClient _api = GlideApiClient(
    baseUrl: _backendUrl,
    httpClient: widget.httpClient,
    onSlowWake: () {
      if (!mounted) return;
      unawaited(_speak('Waking up the Glide server, one moment', force: true));
    },
  );

  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();
  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _textController = TextEditingController();
  final ValueNotifier<String> _speechStatusNotifier = ValueNotifier<String>('');

  VoiceSettings _voiceSettings = const VoiceSettings();
  HealthStatus? _lastHealth;

  bool _speechInitialized = false;
  bool _isListening = false;
  bool _isLoading = false;
  bool _isSpeaking = false;
  bool _isRefreshingTasks = false;
  bool _isCreatingTask = false;
  bool _backendConnected = false;
  bool _hasSubmittedUtterance = false;
  bool _requiresConfirmation = false;

  String _statusLabel = 'Ready';
  String _recognizedWords = '';
  String? _latestPrompt;
  String? _lastProvider;
  String _latestReply =
      'Tap the Talk button below to speak with Glide, or choose Read Doc, Scene, Read Text, or Code Help.';
  ActiveDocumentInfo? _activeDocument;
  String? _pendingDescription;
  List<TaskItem> _tasks = <TaskItem>[];
  TaskFilter _taskFilter = TaskFilter.all;
  final Set<int> _busyTaskIds = <int>{};
  final List<ConversationEntry> _history = <ConversationEntry>[];
  int _entryCounter = 0;

  VoiceState get _voiceState {
    if (_isListening) return VoiceState.listening;
    if (_isSpeaking) return VoiceState.speaking;
    if (_isLoading) return VoiceState.thinking;
    if (!_backendConnected) return VoiceState.offline;
    return VoiceState.ready;
  }

  String get _displayStatusLabel {
    if (_isSpeaking) return 'Speaking';
    if (_isListening) return 'Listening';
    if (_isLoading) return _statusLabel;
    if (!_backendConnected) return 'Offline';
    return 'Ready';
  }

  @override
  void initState() {
    super.initState();
    _initTts();
    _loadInitialState();
  }

  @override
  void dispose() {
    unawaited(_stopSpeaking());
    unawaited(_speech.cancel());
    _textController.dispose();
    _speechStatusNotifier.dispose();
    _api.dispose();
    super.dispose();
  }

  double _platformSpeechRate(double multiplier) {
    final base = kIsWeb ? 1.0 : 0.5;
    return (base * multiplier).clamp(0.25, kIsWeb ? 1.8 : 0.95);
  }

  Future<void> _initTts() async {
    try {
      _tts.setStartHandler(() {
        if (!mounted) return;
        setState(() => _isSpeaking = true);
      });
      _tts.setCompletionHandler(() {
        if (!mounted) return;
        setState(() => _isSpeaking = false);
      });
      _tts.setCancelHandler(() {
        if (!mounted) return;
        setState(() => _isSpeaking = false);
      });
      _tts.setErrorHandler((dynamic _) {
        if (!mounted) return;
        setState(() => _isSpeaking = false);
      });
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(
        _platformSpeechRate(_voiceSettings.speechRateMultiplier),
      );
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
    } catch (_) {
      // Ignore TTS initialization failures in headless test environments.
    }
  }

  Future<void> _applySpeechRate(double multiplier) async {
    try {
      await _tts.setSpeechRate(_platformSpeechRate(multiplier));
    } catch (_) {
      // Ignore if platform channel is unavailable.
    }
  }

  Future<void> _stopSpeaking() async {
    if (mounted && _isSpeaking) {
      setState(() => _isSpeaking = false);
    }
    try {
      await _tts.stop().timeout(const Duration(milliseconds: 500));
    } catch (_) {
      // Ignore if platform channel is unavailable or unresponsive.
    }
  }

  Future<void> _handleUniversalStop() async {
    unawaited(HapticFeedback.mediumImpact());
    await _stopSpeaking();
    if (_isListening) {
      _hasSubmittedUtterance = true;
      try {
        await _speech.cancel();
      } catch (_) {
        // Ignore if speech plugin is unavailable.
      }
      if (!mounted) return;
      setState(() {
        _isListening = false;
        _statusLabel = 'Ready';
      });
    }
  }

  Future<void> _speak(String text, {bool force = false}) async {
    if (!force && !_voiceSettings.autoSpeak) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    await _stopSpeaking();
    if (kIsWeb) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    try {
      if (mounted) {
        setState(() => _isSpeaking = true);
      }
      await _tts.speak(trimmed);
    } catch (_) {
      if (mounted) {
        setState(() => _isSpeaking = false);
      }
    }
  }

  void _showToast(String message, {bool isError = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Row(
          children: <Widget>[
            Icon(
              isError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
              size: 18,
              color: isError ? GlideColors.dangerSoft : GlideColors.success,
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
  }

  void _recordHistory({
    required ConversationKind kind,
    required String reply,
    String? prompt,
    String? meta,
  }) {
    _entryCounter += 1;
    final entry = ConversationEntry(
      id: 'entry_$_entryCounter',
      kind: kind,
      prompt: prompt,
      reply: reply,
      meta: meta,
      timestamp: DateTime.now(),
    );
    _history.insert(0, entry);
    if (_history.length > _maxHistoryEntries) {
      _history.removeRange(_maxHistoryEntries, _history.length);
    }
  }

  void _setReply(
    String message, {
    String status = 'Ready',
    String? prompt,
    String? provider,
    ConversationKind? kind,
  }) {
    if (!mounted) return;
    setState(() {
      _latestReply = message;
      _statusLabel = status;
      _isLoading = false;
      if (prompt != null) _latestPrompt = prompt;
      if (provider != null) _lastProvider = provider;
      if (kind != null) {
        _recordHistory(kind: kind, prompt: prompt, reply: message);
      }
    });
  }

  Future<bool> _ensureSpeechInitialized() async {
    if (_speechInitialized) return true;
    try {
      _speechInitialized = await _speech.initialize(
        onStatus: _handleSpeechStatus,
        onError: (dynamic _) {
          _speechStatusNotifier.value = stt.SpeechToText.notListeningStatus;
          if (!mounted) return;
          setState(() {
            _isListening = false;
            _statusLabel = 'Ready';
          });
        },
      );
    } catch (_) {
      _speechInitialized = false;
    }
    return _speechInitialized;
  }

  Future<void> _loadInitialState() async {
    await Future.wait<void>(<Future<void>>[
      _fetchHealth(),
      _fetchTasks(),
    ]);
  }

  Future<void> _fetchHealth() async {
    try {
      final status = await _api.checkHealth();
      if (!mounted) return;
      setState(() {
        _backendConnected = true;
        _lastHealth = status;
        _activeDocument = status.activeDocument;
        _requiresConfirmation = status.pendingConfirmation;
        _pendingDescription = status.pendingDescription;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _backendConnected = false;
      });
    }
  }

  Future<void> _fetchTasks({bool userTriggered = false}) async {
    if (userTriggered && mounted) {
      setState(() => _isRefreshingTasks = true);
    }
    try {
      final parsed = await _api.fetchTasks();
      if (!mounted) return;
      setState(() {
        _backendConnected = true;
        _tasks = parsed;
        _isRefreshingTasks = false;
      });
      if (userTriggered) {
        _showToast('Tasks refreshed.');
      }
    } on GlideApiException catch (exc) {
      if (!mounted) return;
      setState(() {
        _isRefreshingTasks = false;
        if (exc.isNetwork) _backendConnected = false;
      });
      if (userTriggered) {
        _showToast(exc.message, isError: true);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _isRefreshingTasks = false);
      if (userTriggered) {
        _showToast('Could not refresh tasks right now.', isError: true);
      }
    }
  }

  Future<void> _sendAssistQuery(
    String rawText, {
    ConversationKind kind = ConversationKind.text,
  }) async {
    final query = rawText.trim();
    if (query.isEmpty) return;

    setState(() {
      _isLoading = true;
      _statusLabel = 'Thinking…';
      _latestPrompt = query;
    });

    try {
      final result = await _api.sendAssistQuery(query);
      if (!mounted) return;
      setState(() {
        _backendConnected = true;
        _latestReply = result.reply;
        _lastProvider = result.provider ?? _lastProvider;
        _statusLabel = 'Ready';
        _isLoading = false;
        _requiresConfirmation = result.requiresConfirmation;
        _pendingDescription = result.requiresConfirmation
            ? (result.pendingDescription ?? result.reply)
            : null;
        _recordHistory(
          kind: kind,
          prompt: query,
          reply: result.reply,
          meta: result.provider,
        );
      });
      if (result.tasksChanged) {
        await _fetchTasks();
      }
      await _speak(result.reply);
    } on GlideApiException catch (exc) {
      if (!mounted) return;
      if (exc.isNetwork) {
        setState(() => _backendConnected = false);
      }
      _setReply(
        exc.message,
        prompt: query,
        kind: ConversationKind.error,
      );
      await _speak(exc.message);
    } catch (_) {
      final msg =
          'Could not reach the Glide backend at $_backendUrl. Make sure the server is running.';
      if (!mounted) return;
      setState(() => _backendConnected = false);
      _setReply(msg, prompt: query, kind: ConversationKind.error);
      await _speak(msg);
    }
  }

  Future<bool> _createTaskDirectly(String title) async {
    final cleaned = title.trim();
    if (cleaned.isEmpty || _isCreatingTask) return false;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _isCreatingTask = true);

    try {
      final res = await _api.createTask(cleaned);
      if (!mounted) return false;
      setState(() {
        _backendConnected = true;
        _isCreatingTask = false;
        _tasks = <TaskItem>[res.task, ..._tasks];
        _latestReply = res.reply;
        _statusLabel = 'Ready';
        _recordHistory(
          kind: ConversationKind.task,
          prompt: 'Add task: $cleaned',
          reply: res.reply,
        );
      });
      _showToast('Task added.');
      unawaited(_speak(res.reply));
      return true;
    } on GlideApiException catch (exc) {
      if (!mounted) return false;
      setState(() {
        _isCreatingTask = false;
        if (exc.isNetwork) _backendConnected = false;
      });
      _showToast(exc.message, isError: true);
      unawaited(_speak(exc.message));
      return false;
    } catch (_) {
      if (!mounted) return false;
      setState(() => _isCreatingTask = false);
      _showToast('Unable to add task right now.', isError: true);
      return false;
    }
  }

  Future<void> _toggleTask(TaskItem task) async {
    if (_busyTaskIds.contains(task.id)) return;
    unawaited(HapticFeedback.selectionClick());
    await _stopSpeaking();

    setState(() => _busyTaskIds.add(task.id));
    try {
      final res = await _api.toggleTask(task.id);
      if (!mounted) return;
      setState(() {
        _backendConnected = true;
        _busyTaskIds.remove(task.id);
        _tasks = _tasks
            .map((TaskItem item) => item.id == res.task.id ? res.task : item)
            .toList();
        _latestReply = res.reply;
        _statusLabel = 'Ready';
        _recordHistory(kind: ConversationKind.task, reply: res.reply);
      });
      await _speak(res.reply);
    } on GlideApiException catch (exc) {
      if (!mounted) return;
      setState(() {
        _busyTaskIds.remove(task.id);
        if (exc.isNetwork) _backendConnected = false;
      });
      _showToast(exc.message, isError: true);
      await _speak(exc.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busyTaskIds.remove(task.id));
      const msg = 'Unable to update task right now.';
      _showToast(msg, isError: true);
      await _speak(msg);
    }
  }

  Future<void> _requestDeleteTask(TaskItem task) async {
    if (_busyTaskIds.contains(task.id)) return;
    unawaited(HapticFeedback.mediumImpact());
    await _stopSpeaking();

    setState(() => _busyTaskIds.add(task.id));
    try {
      final staged = await _api.requestDeleteTask(task.id);
      if (!mounted) return;
      setState(() {
        _backendConnected = true;
        _busyTaskIds.remove(task.id);
        _requiresConfirmation = staged.requiresConfirmation;
        _pendingDescription = staged.pendingDescription;
        _latestReply = staged.reply;
        _statusLabel = 'Ready';
      });
      await _speak(staged.reply);
    } on GlideApiException catch (exc) {
      if (!mounted) return;
      setState(() {
        _busyTaskIds.remove(task.id);
        if (exc.isNetwork) _backendConnected = false;
      });
      _showToast(exc.message, isError: true);
      await _speak(exc.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busyTaskIds.remove(task.id));
      const msg = 'Unable to request task deletion right now.';
      _showToast(msg, isError: true);
      await _speak(msg);
    }
  }

  Future<void> _requestClearCompleted() async {
    unawaited(HapticFeedback.mediumImpact());
    await _stopSpeaking();

    setState(() {
      _isLoading = true;
      _statusLabel = 'Checking tasks…';
    });
    try {
      final staged = await _api.requestClearCompleted();
      if (!mounted) return;
      setState(() {
        _backendConnected = true;
        _isLoading = false;
        _requiresConfirmation = staged.requiresConfirmation;
        _pendingDescription = staged.pendingDescription;
        _latestReply = staged.reply;
        _statusLabel = 'Ready';
      });
      await _speak(staged.reply);
    } on GlideApiException catch (exc) {
      if (!mounted) return;
      if (exc.isNetwork) setState(() => _backendConnected = false);
      _setReply(exc.message, kind: ConversationKind.error);
      await _speak(exc.message);
    } catch (_) {
      const msg = 'Unable to prepare clear completed action right now.';
      _setReply(msg, kind: ConversationKind.error);
      await _speak(msg);
    }
  }

  Future<void> _resolvePendingAction(String endpoint) async {
    unawaited(HapticFeedback.mediumImpact());
    await _stopSpeaking();

    setState(() {
      _isLoading = true;
      _statusLabel = endpoint == 'confirm' ? 'Confirming…' : 'Cancelling…';
    });

    try {
      final res = await _api.resolvePendingAction(endpoint);
      if (!mounted) return;
      setState(() {
        _backendConnected = true;
        _requiresConfirmation = false;
        _pendingDescription = null;
        _latestReply = res.reply;
        _statusLabel = 'Ready';
        _isLoading = false;
        _recordHistory(kind: ConversationKind.task, reply: res.reply);
      });
      if (res.tasksChanged) {
        await _fetchTasks();
      }
      await _speak(res.reply);
    } on GlideApiException catch (exc) {
      if (!mounted) return;
      if (exc.isNetwork) setState(() => _backendConnected = false);
      _setReply(exc.message, kind: ConversationKind.error);
      await _speak(exc.message);
    } catch (_) {
      const msg = 'Unable to complete confirmation request right now.';
      _setReply(msg, kind: ConversationKind.error);
      await _speak(msg);
    }
  }

  Future<void> _pickAndUploadDocument() async {
    unawaited(HapticFeedback.lightImpact());
    await _stopSpeaking();

    try {
      final PlatformFile? picked = await FilePicker.pickFile(type: FileType.any);
      if (picked == null) return;

      final Uint8List bytes = await picked.readAsBytes();
      if (bytes.isEmpty) {
        const msg = 'The selected file was empty.';
        _setReply(msg, kind: ConversationKind.error);
        await _speak(msg);
        return;
      }

      if (!mounted) return;
      setState(() {
        _isLoading = true;
        _statusLabel = 'Reading document…';
        _latestPrompt = 'Uploaded ${picked.name}';
      });

      final result = await _api.uploadDocument(
        filename: picked.name,
        bytes: bytes,
      );
      if (!mounted) return;
      setState(() {
        _backendConnected = true;
        _activeDocument = result.document;
        _latestReply = result.summary;
        _statusLabel = 'Ready';
        _isLoading = false;
        _recordHistory(
          kind: ConversationKind.document,
          prompt: 'Document: ${result.document.name}',
          reply: result.summary,
        );
      });
      await _speak(result.summary);
    } on GlideApiException catch (exc) {
      if (!mounted) return;
      if (exc.isNetwork) setState(() => _backendConnected = false);
      _setReply(exc.message, kind: ConversationKind.error);
      await _speak(exc.message);
    } catch (_) {
      const msg =
          'Unable to read that document. Please check that the server is reachable.';
      _setReply(msg, kind: ConversationKind.error);
      await _speak(msg);
    }
  }

  Future<void> _clearDocument() async {
    unawaited(HapticFeedback.mediumImpact());
    await _stopSpeaking();

    try {
      final reply = await _api.clearDocument();
      if (!mounted) return;
      setState(() {
        _backendConnected = true;
        _activeDocument = null;
        _latestReply = reply;
        _statusLabel = 'Ready';
        _recordHistory(kind: ConversationKind.document, reply: reply);
      });
      _showToast('Active document removed.');
      await _speak(reply);
    } on GlideApiException catch (exc) {
      if (!mounted) return;
      if (exc.isNetwork) setState(() => _backendConnected = false);
      _showToast(exc.message, isError: true);
      await _speak(exc.message);
    } catch (_) {
      const msg = 'Unable to clear the active document.';
      _showToast(msg, isError: true);
      await _speak(msg);
    }
  }

  Future<void> _captureAndAnalyzeVision(String mode) async {
    unawaited(HapticFeedback.lightImpact());
    await _stopSpeaking();

    ImageSource? source;
    if (!mounted) return;
    if (kIsWeb) {
      source = ImageSource.gallery;
    } else {
      source = await showImageSourcePicker(context, mode: mode);
    }
    if (source == null || !mounted) return;

    try {
      final XFile? image = await _imagePicker.pickImage(
        source: source,
        imageQuality: 85,
      );
      if (image == null) return;

      final Uint8List bytes = await image.readAsBytes();
      if (bytes.isEmpty) {
        const msg = 'The selected image was empty.';
        _setReply(msg, kind: ConversationKind.error);
        await _speak(msg);
        return;
      }

      var attemptedOfflineOcr = false;
      final promptLabel = mode == 'scene'
          ? 'Scene description (${image.name.isEmpty ? "photo" : image.name})'
          : 'Read text (${image.name.isEmpty ? "photo" : image.name})';

      if (mode == 'ocr' && !kIsWeb) {
        attemptedOfflineOcr = true;
        if (!mounted) return;
        setState(() {
          _isLoading = true;
          _statusLabel = 'Reading text offline…';
          _latestPrompt = promptLabel;
        });

        try {
          final ocrResult = await recognizeTextOffline(image.path, bytes);
          if (ocrResult != null && ocrResult.text.isNotEmpty) {
            final hint = ocrResult.framingHint;
            final displayText =
                hint == null ? ocrResult.text : '$hint\n\n${ocrResult.text}';
            final spokenText =
                hint == null ? ocrResult.text : '$hint ${ocrResult.text}';
            _setReply(
              displayText,
              prompt: promptLabel,
              provider: 'On-device OCR',
              kind: ConversationKind.ocr,
            );
            await _speak(spokenText);
            return;
          }
        } catch (_) {
          // Fall back to /vision if offline ML Kit fails unexpectedly.
        }
      }

      if (!mounted) return;
      setState(() {
        _isLoading = true;
        _statusLabel =
            mode == 'scene' ? 'Describing scene…' : 'Reading text…';
        _latestPrompt = promptLabel;
      });

      try {
        final reply = await _api.analyzeVision(
          mode: mode,
          filename: image.name.isEmpty ? 'capture.jpg' : image.name,
          bytes: bytes,
        );
        if (!mounted) return;
        setState(() {
          _backendConnected = true;
          _latestReply = reply;
          _lastProvider = 'gemini';
          _statusLabel = 'Ready';
          _isLoading = false;
          _recordHistory(
            kind: mode == 'scene'
                ? ConversationKind.scene
                : ConversationKind.ocr,
            prompt: promptLabel,
            reply: reply,
          );
        });
        await _speak(reply);
      } on GlideApiException catch (exc) {
        if (!mounted) return;
        if (exc.isNetwork) setState(() => _backendConnected = false);
        final msg = attemptedOfflineOcr && exc.isNetwork
            ? 'No readable text was found offline, and the Glide server is unreachable.'
            : exc.message;
        _setReply(msg, prompt: promptLabel, kind: ConversationKind.error);
        await _speak(msg);
      }
    } catch (_) {
      const msg = 'Unable to open image picker or read the selected image.';
      _setReply(msg, kind: ConversationKind.error);
      await _speak(msg);
    }
  }

  Future<void> _copyText(String text, {String label = 'Reply copied.'}) async {
    if (text.trim().isEmpty) return;
    unawaited(HapticFeedback.selectionClick());
    await Clipboard.setData(ClipboardData(text: text));
    _showToast(label);
    unawaited(_speak(label));
  }

  void _openHistorySheet() {
    unawaited(HapticFeedback.lightImpact());
    unawaited(
      showConversationHistorySheet(
        context,
        entries: _history,
        onSpeak: (String text) => unawaited(_speak(text, force: true)),
        onCopy: (String text) => unawaited(_copyText(text)),
        onClear: () {
          setState(_history.clear);
          _showToast('Session history cleared.');
        },
      ),
    );
  }

  void _openServerSettingsDialog() {
    unawaited(HapticFeedback.lightImpact());
    unawaited(_stopSpeaking());

    unawaited(
      showDialog<void>(
        context: context,
        builder: (BuildContext dialogContext) {
          return GlideSettingsDialog(
            initialUrl: _backendUrl,
            defaultUrl: _resolveInitialBackendUrl(),
            initialVoiceSettings: _voiceSettings,
            initialHealth: _lastHealth,
            onValidationError: (String msg) {
              unawaited(_speak(msg, force: true));
            },
            onTestConnection: (String url) async {
              final probe = GlideApiClient(
                baseUrl: url,
                httpClient: widget.httpClient,
              );
              try {
                return await probe.checkHealth();
              } finally {
                if (widget.httpClient == null) {
                  probe.dispose();
                }
              }
            },
            onTestVoice: (double multiplier) {
              unawaited(
                _applySpeechRate(multiplier).then(
                  (_) => _speak(
                    'This is how Glide will read responses at ${multiplier.toStringAsFixed(1)} times speed.',
                    force: true,
                  ),
                ),
              );
            },
            onSave: (String url, VoiceSettings updatedVoice) {
              setState(() {
                final urlChanged = url != _backendUrl;
                _backendUrl = url;
                _voiceSettings = updatedVoice;
                if (urlChanged) {
                  _api.setBaseUrl(url);
                  _backendConnected = false;
                  _lastHealth = null;
                }
              });
              unawaited(_applySpeechRate(updatedVoice.speechRateMultiplier));
              _showToast('Settings saved.');
              unawaited(
                _speak('Settings saved. Checking connection.', force: true),
              );
              unawaited(_loadInitialState());
            },
          );
        },
      ),
    );
  }

  void _openCodeHelpSheet() {
    unawaited(HapticFeedback.lightImpact());
    unawaited(_stopSpeaking());
    if (!mounted) return;

    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: GlideColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          side: BorderSide(color: GlideColors.border),
        ),
        builder: (BuildContext sheetContext) {
          return CodeHelpSheet(
            apiClient: _api,
            activeDocName: _activeDocument?.name,
            speech: _speech,
            speechStatusNotifier: _speechStatusNotifier,
            onEnsureSpeechInitialized: _ensureSpeechInitialized,
            onSpeak: (String text) => _speak(text),
            onStopSpeaking: _stopSpeaking,
            onResultRecorded: (String question, String summary) {
              if (!mounted) return;
              setState(() {
                _backendConnected = true;
                _latestPrompt = 'Code: $question';
                _latestReply = summary;
                _recordHistory(
                  kind: ConversationKind.code,
                  prompt: 'Code: $question',
                  reply: summary,
                );
              });
            },
          );
        },
      ),
    );
  }

  Future<void> _onTapToTalk() async {
    unawaited(HapticFeedback.heavyImpact());
    // Instant TTS barge-in whenever the user taps the talk button.
    await _stopSpeaking();

    if (_isLoading) return;

    if (_isListening) {
      try {
        await _speech.stop();
      } catch (_) {
        // Ignore stop errors.
      }
      final pending = _recognizedWords.trim();
      if (!mounted) return;
      setState(() {
        _isListening = false;
        _statusLabel = 'Ready';
      });
      if (pending.isNotEmpty && !_hasSubmittedUtterance) {
        _hasSubmittedUtterance = true;
        await _sendAssistQuery(pending, kind: ConversationKind.voice);
      }
      return;
    }

    final available = await _ensureSpeechInitialized();
    if (!available) {
      const msg =
          'Microphone speech recognition is unavailable or permission was denied. You can type your request below.';
      _setReply(msg, kind: ConversationKind.error);
      await _speak(msg);
      return;
    }

    setState(() {
      _recognizedWords = '';
      _hasSubmittedUtterance = false;
      _isListening = true;
      _statusLabel = 'Listening…';
    });

    try {
      await _speech.listen(
        onResult: _handleSpeechResult,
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
      const msg =
          'Unable to start microphone listening. You can type your request below.';
      setState(() => _isListening = false);
      _setReply(msg, kind: ConversationKind.error);
      await _speak(msg);
    }
  }

  void _handleSpeechResult(SpeechRecognitionResult result) {
    if (!mounted) return;
    setState(() {
      _recognizedWords = result.recognizedWords;
    });

    if (result.finalResult &&
        !_hasSubmittedUtterance &&
        result.recognizedWords.trim().isNotEmpty) {
      _hasSubmittedUtterance = true;
      setState(() => _isListening = false);
      unawaited(_speech.stop());
      unawaited(
        _sendAssistQuery(result.recognizedWords, kind: ConversationKind.voice),
      );
    }
  }

  void _handleSpeechStatus(String status) {
    _speechStatusNotifier.value = status;
    if (!mounted) return;
    if ((status == stt.SpeechToText.doneStatus ||
            status == stt.SpeechToText.notListeningStatus) &&
        _isListening) {
      final pending = _recognizedWords.trim();
      setState(() {
        _isListening = false;
        _statusLabel = 'Ready';
      });
      if (pending.isNotEmpty && !_hasSubmittedUtterance) {
        _hasSubmittedUtterance = true;
        unawaited(_sendAssistQuery(pending, kind: ConversationKind.voice));
      }
    }
  }

  Future<void> _submitTypedPrompt() async {
    final text = _textController.text.trim();
    if (text.isEmpty || _isLoading) return;
    unawaited(HapticFeedback.selectionClick());
    await _stopSpeaking();
    _textController.clear();
    await _sendAssistQuery(text, kind: ConversationKind.text);
  }

  @override
  Widget build(BuildContext context) {
    final isAudioActive = _isSpeaking || _isListening;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          unawaited(_handleUniversalStop());
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          extendBodyBehindAppBar: true,
          appBar: _buildAppBar(isAudioActive),
          body: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -1.05),
                radius: 1.25,
                colors: <Color>[
                  GlideColors.bgGlowCyan,
                  GlideColors.bgGlowIndigo,
                  GlideColors.bg,
                ],
                stops: <double>[0.0, 0.35, 0.8],
              ),
            ),
            child: SafeArea(
              child: Column(
                children: <Widget>[
                  Expanded(
                    child: LayoutBuilder(
                      builder: (BuildContext context, BoxConstraints constraints) {
                        final isWide =
                            constraints.maxWidth >= _desktopBreakpoint;
                        return SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(
                            isWide ? 28 : 16,
                            16,
                            isWide ? 28 : 16,
                            24,
                          ),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: isWide ? 1160 : 660,
                              ),
                              child: isWide
                                  ? _buildWideLayout()
                                  : _buildCompactLayout(),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  _buildBottomDock(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(bool isAudioActive) {
    return AppBar(
      titleSpacing: 18,
      flexibleSpace: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Container(
            color: GlideColors.bg.withValues(alpha: 0.78),
          ),
        ),
      ),
      title: Semantics(
        header: true,
        label: _backendConnected
            ? 'Glide AI, backend connected'
            : 'Glide AI, backend offline',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const GlideBrandMark(size: 32),
            const SizedBox(width: 10),
            const Text(
              'Glide AI',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.35,
              ),
            ),
            const SizedBox(width: 10),
            ExcludeSemantics(
              child: Tooltip(
                message: _backendConnected
                    ? (_lastHealth?.latencyMs != null
                        ? 'Connected to $_backendUrl (${_lastHealth!.latencyMs} ms)'
                        : 'Connected to $_backendUrl')
                    : 'Cannot reach $_backendUrl',
                child: InkWell(
                  onTap: _openServerSettingsDialog,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: (_backendConnected
                              ? GlideColors.success
                              : GlideColors.warning)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: (_backendConnected
                                ? GlideColors.success
                                : GlideColors.warning)
                            .withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _backendConnected
                                ? GlideColors.success
                                : GlideColors.warning,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _backendConnected ? 'Online' : 'Offline',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _backendConnected
                                ? GlideColors.success
                                : GlideColors.warning,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        Semantics(
          button: true,
          label: 'Server settings',
          hint: 'Change backend server URL and voice preferences',
          child: IconButton(
            onPressed: _openServerSettingsDialog,
            tooltip: 'Settings',
            icon: const Icon(
              Icons.settings_outlined,
              color: GlideColors.textSecondary,
              size: 21,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 14, top: 8, bottom: 8),
          child: Semantics(
            button: true,
            label: 'Stop Speaking',
            hint: 'Stops Glide voice playback immediately, or press Escape',
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient:
                    isAudioActive ? GlideColors.stopButtonGradient : null,
                color: isAudioActive ? null : GlideColors.surfaceRaised,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: isAudioActive
                      ? GlideColors.danger
                      : GlideColors.borderStrong,
                ),
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => unawaited(_handleUniversalStop()),
                  borderRadius: BorderRadius.circular(999),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 13),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.stop_rounded,
                          size: 18,
                          color: GlideColors.textPrimary,
                        ),
                        SizedBox(width: 5),
                        Text(
                          'Stop Speaking',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: GlideColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, color: GlideColors.borderSubtle),
      ),
    );
  }

  Widget _buildReplyStage() {
    return ReplyStageCard(
      voiceState: _voiceState,
      statusLabel: _displayStatusLabel,
      latestReply: _latestReply,
      latestPrompt: _latestPrompt,
      recognizedWords: _recognizedWords,
      lastProvider: _lastProvider,
      isLoading: _isLoading,
      backendConnected: _backendConnected,
      historyCount: _history.length,
      onReplay: () => unawaited(_speak(_latestReply, force: true)),
      onCopy: () => unawaited(_copyText(_latestReply)),
      onOpenHistory: _openHistorySheet,
      onRetryConnection: _loadInitialState,
      onOpenSettings: _openServerSettingsDialog,
    );
  }

  Widget _buildActionGrid() {
    return ActionTilesGrid(
      isBusy: _isLoading,
      activeDocument: _activeDocument,
      onReadDoc: _pickAndUploadDocument,
      onScene: () => _captureAndAnalyzeVision('scene'),
      onReadText: () => _captureAndAnalyzeVision('ocr'),
      onCodeHelp: _openCodeHelpSheet,
    );
  }

  Widget _buildTasksPanel() {
    return TasksPanel(
      tasks: _tasks,
      filter: _taskFilter,
      isRefreshing: _isRefreshingTasks,
      isCreatingTask: _isCreatingTask,
      isBusy: _isLoading,
      busyTaskIds: _busyTaskIds,
      onFilterChanged: (TaskFilter f) => setState(() => _taskFilter = f),
      onRefresh: () => unawaited(_fetchTasks(userTriggered: true)),
      onCreateTask: _createTaskDirectly,
      onToggleTask: _toggleTask,
      onRequestDeleteTask: _requestDeleteTask,
      onRequestClearCompleted: _requestClearCompleted,
    );
  }

  Widget _buildCompactLayout() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildReplyStage(),
        if (_activeDocument != null) ...<Widget>[
          const SizedBox(height: 14),
          ActiveDocumentBanner(
            document: _activeDocument!,
            isLoading: _isLoading,
            onClear: _clearDocument,
            onAskAboutDoc: _openCodeHelpSheet,
          ),
        ],
        const SizedBox(height: 16),
        _buildActionGrid(),
        if (_requiresConfirmation && _pendingDescription != null) ...<Widget>[
          const SizedBox(height: 16),
          ConfirmationBanner(
            description: _pendingDescription!,
            isLoading: _isLoading,
            onConfirm: () => _resolvePendingAction('confirm'),
            onCancel: () => _resolvePendingAction('cancel'),
          ),
        ],
        const SizedBox(height: 20),
        _buildTasksPanel(),
      ],
    );
  }

  Widget _buildWideLayout() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          flex: 7,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildReplyStage(),
              const SizedBox(height: 18),
              _buildActionGrid(),
              const SizedBox(height: 18),
              RecentActivityCard(
                entries: _history,
                onSpeak: (String text) => unawaited(_speak(text, force: true)),
                onCopy: (String text) => unawaited(_copyText(text)),
                onOpenAll: _openHistorySheet,
              ),
            ],
          ),
        ),
        const SizedBox(width: 22),
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_activeDocument != null) ...<Widget>[
                ActiveDocumentBanner(
                  document: _activeDocument!,
                  isLoading: _isLoading,
                  onClear: _clearDocument,
                  onAskAboutDoc: _openCodeHelpSheet,
                ),
                const SizedBox(height: 14),
              ],
              if (_requiresConfirmation &&
                  _pendingDescription != null) ...<Widget>[
                ConfirmationBanner(
                  description: _pendingDescription!,
                  isLoading: _isLoading,
                  onConfirm: () => _resolvePendingAction('confirm'),
                  onCancel: () => _resolvePendingAction('cancel'),
                ),
                const SizedBox(height: 14),
              ],
              _buildTasksPanel(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBottomDock() {
    final talkLabel = _isListening ? 'Listening… Tap to Send' : 'Tap to Talk';
    final talkGradient = _isListening
        ? GlideColors.listeningGradient
        : GlideColors.talkButtonGradient;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          decoration: const BoxDecoration(
            color: GlideColors.dockBg,
            border: Border(top: BorderSide(color: GlideColors.borderSubtle)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 740),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Semantics(
                    textField: true,
                    label: 'Type a request for Glide',
                    child: TextField(
                      controller: _textController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _submitTypedPrompt(),
                      style: const TextStyle(
                        fontSize: 15,
                        color: GlideColors.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Ask Glide or type a command…',
                        hintStyle: const TextStyle(
                          color: GlideColors.textMuted,
                        ),
                        filled: true,
                        fillColor: GlideColors.surface,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 13,
                        ),
                        prefixIcon: const Icon(
                          Icons.auto_awesome_rounded,
                          size: 18,
                          color: GlideColors.accent,
                        ),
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
                        suffixIcon: Semantics(
                          button: true,
                          label: 'Send typed message',
                          child: IconButton(
                            onPressed: _isLoading ? null : _submitTypedPrompt,
                            tooltip: 'Send',
                            icon: const Icon(
                              Icons.arrow_upward_rounded,
                              color: GlideColors.accent,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Semantics(
                    button: true,
                    label: talkLabel,
                    hint: _isListening
                        ? 'Stops listening and sends your spoken request to Glide'
                        : 'Stops Glide speaking and starts voice input',
                    child: SizedBox(
                      height: 60,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: talkGradient,
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: (_isListening
                                      ? GlideColors.warning
                                      : GlideColors.accent)
                                  .withValues(alpha: 0.28),
                              blurRadius: 20,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: _onTapToTalk,
                            borderRadius: BorderRadius.circular(16),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                if (_isListening) ...<Widget>[
                                  const VoiceWaveformBars(
                                    voiceState: VoiceState.listening,
                                    color: GlideColors.accentDarkText,
                                    height: 20,
                                  ),
                                  const SizedBox(width: 12),
                                ] else ...<Widget>[
                                  const Icon(
                                    Icons.mic_none_rounded,
                                    size: 25,
                                    color: GlideColors.accentDarkText,
                                  ),
                                  const SizedBox(width: 10),
                                ],
                                Text(
                                  talkLabel,
                                  style: const TextStyle(
                                    fontSize: 17.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.1,
                                    color: GlideColors.accentDarkText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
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
