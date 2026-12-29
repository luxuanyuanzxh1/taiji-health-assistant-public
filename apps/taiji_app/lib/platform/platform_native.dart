import 'package:flutter/services.dart';

Future<dynamic> invokePlatform(
  String channel,
  String method, [
  Map<String, dynamic>? arguments,
]) => MethodChannel(channel).invokeMethod<dynamic>(method, arguments);

Stream<Map<String, dynamic>> platformEvents(String channel) =>
    EventChannel(channel)
        .receiveBroadcastStream()
        .map((value) => Map<String, dynamic>.from(value as Map))
        .asBroadcastStream();
