import 'dart:async';
import 'dart:convert';

enum AssistantOrigin { remote, failed }

class AssistantAnswer {
  const AssistantAnswer(this.text, [this.origin = AssistantOrigin.remote]);
  final String text;
  final AssistantOrigin origin;
}

class AssistantRequest {
  const AssistantRequest(
    this.text,
    this.summary, {
    this.remoteConsent = false,
    this.history = const [],
    this.voice = false,
    this.onPartial,
    this.purpose = 'chat',
  });
  final String text, summary;
  final bool remoteConsent;
  final List<Map<String, String>> history;
  final bool voice;
  final String purpose;
  final void Function(String fragment)? onPartial;
}

class AssistantCancellation {
  final _done = Completer<void>();
  bool get cancelled => _done.isCompleted;
  Future<void> get whenCancelled => _done.future;
  void cancel() {
    if (!cancelled) _done.complete();
  }
}

abstract interface class AssistantService {
  String? get remoteDestination;
  Future<AssistantAnswer> respond(
    AssistantRequest request,
    AssistantCancellation cancellation,
  );
}

typedef RemoteAssistantTransport = Future<Map<String, Object?>> Function(
  Map<String, String> payload,
  AssistantCancellation cancellation,
);

typedef RemoteAssistantProgressTransport =
    Future<Map<String, Object?>> Function(
      Map<String, String> payload,
      AssistantCancellation cancellation,
      void Function(String fragment) onPartial,
    );

class RemoteAssistantAdapter implements AssistantService {
  const RemoteAssistantAdapter({
    this.transport,
    this.progressTransport,
    this.timeout = const Duration(seconds: 8),
    this.destination = 'MiniMax 国内官方',
  });
  final RemoteAssistantTransport? transport;
  final RemoteAssistantProgressTransport? progressTransport;
  final Duration timeout;
  final String destination;
  @override
  String? get remoteDestination => transport == null ? null : destination;
  @override
  Future<AssistantAnswer> respond(
    AssistantRequest request,
    AssistantCancellation cancellation,
  ) async {
    if (transport == null || cancellation.cancelled) {
      return const AssistantAnswer(
        'MiniMax 联网聊天未连接，请检查连接。',
        AssistantOrigin.failed,
      );
    }
    try {
      final upstream = AssistantCancellation();
      final payload = {
        'text': request.text,
        if (request.remoteConsent && request.summary.isNotEmpty)
          'context': request.summary,
        if (request.purpose != 'chat') 'purpose': request.purpose,
        if (request.voice) 'mode': 'voice',
        if (request.history.isNotEmpty) 'history': jsonEncode(request.history),
      };
      final operation = request.onPartial != null && progressTransport != null
          ? progressTransport!(payload, upstream, (fragment) {
              if (!cancellation.cancelled && !upstream.cancelled) {
                request.onPartial!(fragment);
              }
            })
          : transport!(payload, upstream);
      final result =
          await Future.any<Map<String, Object?>?>([
            operation,
            cancellation.whenCancelled.then((_) {
              upstream.cancel();
              return null;
            }),
          ]).timeout(
            timeout,
            onTimeout: () {
              upstream.cancel();
              return null;
            },
          );
      final text = result?['text'];
      if (!cancellation.cancelled &&
          text is String &&
          text.trim().isNotEmpty &&
          text.length <= 2000) {
        return AssistantAnswer(text, AssistantOrigin.remote);
      }
      final error = result?['error'];
      if (error is String && error.isNotEmpty && error.length <= 200) {
        return AssistantAnswer(error, AssistantOrigin.failed);
      }
    } catch (_) {}
    return const AssistantAnswer(
      'MiniMax 联网聊天未完成，请检查连接后重试。',
      AssistantOrigin.failed,
    );
  }
}
