import 'dart:async';

/// Plays complete sentences while the rest of a model reply is still arriving.
class ReplySpeechQueue {
  ReplySpeechQueue(this.play);
  final Future<void> Function(String text) play;
  Future<void> _tail = Future.value();
  String _pending = '';
  Object? _failure;
  StackTrace? _failureStack;
  bool _cancelled = false, _closed = false;
  bool get receivedText => _received;
  bool _received = false;
  static final _end = RegExp(r'[。！？!?；;\n]');

  void add(String text) {
    if (_cancelled || _closed || text.isEmpty) return;
    _received = true;
    _pending += text;
    _drain(flush: false);
  }

  void _drain({required bool flush}) {
    while (_pending.isNotEmpty) {
      final boundary = _end.firstMatch(_pending);
      final capped = String.fromCharCodes(_pending.runes.take(120));
      final length = boundary != null && boundary.end <= capped.length
          ? boundary.end
          : capped.length < _pending.length || flush
          ? capped.length
          : 0;
      if (length == 0) return;
      final sentence = _pending.substring(0, length).trim();
      _pending = _pending.substring(length);
      if (sentence.isEmpty) continue;
      _tail = _tail.then((_) async {
        if (_cancelled || _failure != null) return;
        try {
          await play(sentence);
        } catch (error, stack) {
          _failure = error;
          _failureStack = stack;
        }
      });
    }
  }

  void cancel() {
    _cancelled = true;
    _pending = '';
  }

  Future<void> finish() async {
    if (!_closed && !_cancelled) _drain(flush: true);
    _closed = true;
    await _tail;
    if (!_cancelled && _failure != null) {
      Error.throwWithStackTrace(_failure!, _failureStack!);
    }
  }
}
