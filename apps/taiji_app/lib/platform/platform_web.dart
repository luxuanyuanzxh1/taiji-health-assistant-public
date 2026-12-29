import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import '../domain/course_pose.dart';

@JS('taijiWeb.invoke')
external JSPromise<JSString> _invoke(
  JSString channel,
  JSString method,
  JSString arguments,
);
@JS('taijiWeb.subscribe')
external void _subscribe(JSString channel, JSFunction listener);
@JS('taijiWeb.unsubscribe')
external void _unsubscribe(JSString channel, JSFunction listener);
@JS('taijiWeb.referenceJson')
external JSString get _referenceJson;

CoursePoseTracker _tracker = CoursePoseTracker();
Map<String, dynamic>? _lastCameraEvent;

Future<dynamic> invokePlatform(
  String channel,
  String method, [
  Map<String, dynamic>? arguments,
]) async {
  final result = jsonDecode(
    (await _invoke(
      channel.toJS,
      method.toJS,
      jsonEncode(arguments ?? {}).toJS,
    ).toDart).toDart,
  );
  if (method == 'setReference' || method == 'clearReference') {
    final value = jsonDecode(_referenceJson.toDart);
    _tracker.reference = value == null
        ? null
        : CoursePoseReference.fromJson(Map<String, dynamic>.from(value as Map));
    _tracker.reset();
  }
  if (method == 'startCamera') {
    _lastCameraEvent = null;
    final reference = _tracker.reference;
    _tracker = CoursePoseTracker()..reference = reference;
  }
  if (method == 'stopCamera') {
    if (result is Map && _lastCameraEvent != null) {
      result['data'] = _lastCameraEvent;
    }
    _tracker.reset();
  }
  return result;
}

Stream<Map<String, dynamic>> platformEvents(String channel) {
  late StreamController<Map<String, dynamic>> controller;
  final callback = ((JSString value) {
    final event = Map<String, dynamic>.from(jsonDecode(value.toDart) as Map);
    if (channel == 'app.taiji/camera.v1' && event.containsKey('landmarks')) {
      _lastCameraEvent = _tracker.event(event);
      controller.add(_lastCameraEvent!);
    } else {
      controller.add(event);
    }
  }).toJS;
  controller = StreamController<Map<String, dynamic>>.broadcast(
    onListen: () => _subscribe(channel.toJS, callback),
    onCancel: () => _unsubscribe(channel.toJS, callback),
  );
  return controller.stream;
}
