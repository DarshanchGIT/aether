import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Clean voice-to-text dictation wrapper around [SpeechToText].
class VoiceService extends ChangeNotifier {
  VoiceService({SpeechToText? speech}) : _speech = speech ?? SpeechToText();

  final SpeechToText _speech;
  bool _initialized = false;
  bool _isAvailable = false;
  bool _isListening = false;
  String _partialTranscript = '';
  double _soundLevel = 0.0;
  String? _lastError;

  bool get isListening => _isListening;
  bool get isAvailable => _isAvailable;
  String get partialTranscript => _partialTranscript;
  double get soundLevel => _soundLevel;
  String? get lastError => _lastError;

  Future<bool> _ensureInitialized() async {
    if (_initialized) return _isAvailable;
    try {
      _isAvailable = await _speech.initialize(
        onStatus: (status) {
          if (status == SpeechToText.doneStatus ||
              status == SpeechToText.notListeningStatus) {
            if (_isListening) {
              _isListening = false;
              _soundLevel = 0.0;
              notifyListeners();
            }
          }
        },
        onError: (error) {
          _lastError = error.errorMsg;
          _isListening = false;
          _soundLevel = 0.0;
          notifyListeners();
        },
      );
      _initialized = true;
    } on MissingPluginException {
      _isAvailable = false;
      _lastError = 'Speech recognition unavailable on this device.';
    } on PlatformException catch (e) {
      _isAvailable = false;
      _lastError = e.message ?? 'Microphone permission unavailable.';
    } catch (e) {
      _isAvailable = false;
      _lastError = e.toString();
    }
    notifyListeners();
    return _isAvailable;
  }

  Future<bool> startListening({
    ValueChanged<String>? onTranscriptChanged,
  }) async {
    _lastError = null;
    final available = await _ensureInitialized();
    if (!available) {
      _lastError ??= 'Microphone or speech recognition unavailable.';
      notifyListeners();
      return false;
    }

    _partialTranscript = '';
    _isListening = true;
    notifyListeners();

    try {
      await _speech.listen(
        onResult: (result) {
          _partialTranscript = result.recognizedWords;
          onTranscriptChanged?.call(_partialTranscript);
          if (result.finalResult) {
            _isListening = false;
            _soundLevel = 0.0;
          }
          notifyListeners();
        },
        onSoundLevelChange: (level) {
          _soundLevel = level;
          notifyListeners();
        },
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          partialResults: true,
          cancelOnError: true,
          pauseFor: const Duration(seconds: 4),
          listenFor: const Duration(minutes: 2),
        ),
      );
      return true;
    } catch (e) {
      _isListening = false;
      _lastError = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<String> stopListening() async {
    if (_isListening) {
      try {
        await _speech.stop();
      } catch (_) {}
      _isListening = false;
      _soundLevel = 0.0;
      notifyListeners();
    }
    return _partialTranscript;
  }

  void clear() {
    _partialTranscript = '';
    _lastError = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _speech.cancel();
    super.dispose();
  }
}
