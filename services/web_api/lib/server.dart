import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:shelf_static/shelf_static.dart';
import 'credentials.dart';
import 'providers.dart';
import 'store.dart';
import 'camera_relay.dart';

Map<String, dynamic> reply(
  String status, [
  String message = '',
  Map<String, dynamic> data = const {},
]) => {'status': status, 'message': message, 'data': data};
Response jsonResponse(Object? value, [int status = 200]) => Response(
  status,
  body: jsonEncode(value),
  headers: {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-store',
    'x-content-type-options': 'nosniff',
  },
);

class TaijiServer {
  TaijiServer({
    required this.webRoot,
    required this.mediaRoot,
    required this.stateRoot,
    required this.owner,
    String? secretsHelper,
    Providers? providerTransport,
    CameraRelay? cameraRelay,
    this.development = false,
    this.localOnly = false,
    this.lanHosts,
  }) : store = StateStore(stateRoot),
       credentials = Credentials(secretsHelper),
       camera = cameraRelay ?? CameraRelay() {
    providers = providerTransport ?? Providers(credentials);
    staticFiles = createStaticHandler(webRoot, defaultDocument: 'index.html');
  }
  final String webRoot, mediaRoot, stateRoot, owner;
  final bool development, localOnly;
  final Set<String>? lanHosts;
  final StateStore store;
  final Credentials credentials;
  final CameraRelay camera;
  late final Providers providers;
  late final Handler staticFiles;
  Map<String, Object?>? _voiceStartupError;
  void close() {
    camera.close();
    store.close();
  }

  Future<Response> handle(Request request) async {
    if (lanHosts != null || localOnly) {
      final hosts = lanHosts ?? const {'localhost', '127.0.0.1', '::1'};
      if (!hosts.contains(request.requestedUri.host))
        return jsonResponse(reply('denied', '访问地址不匹配。'), 403);
    } else {
      if (!development &&
          (owner.isEmpty || request.headers['tailscale-user-login'] != owner))
        return jsonResponse(reply('denied', '仅允许本人私网设备访问。'), 403);
    }
    final origin = request.headers['origin'];
    if (origin != null &&
        (localOnly || lanHosts != null
            ? origin != request.requestedUri.origin
            : Uri.tryParse(origin)?.host != request.requestedUri.host))
      return jsonResponse(reply('denied', '请求来源不匹配。'), 403);
    try {
      final path = request.url.path;
      if (path.startsWith('api/v1/camera/')) return await camera.handle(request);
      if (path == 'api/v1/diagnostics/voice') {
        if (request.method == 'GET') {
          return jsonResponse({'startup_error': _voiceStartupError});
        }
        if (request.method == 'POST') {
          return _recordVoiceStartup(await readJson(request));
        }
        return jsonResponse(reply('error', '请求方式不支持。'), 405);
      }
      if (path == 'api/v1/status')
        return jsonResponse({
          'status': 'ok',
          'version': 'web-1',
          'phone_sync': store.load('phone_receipt').payload,
          'development': development,
        });
      if (path == 'api/v1/credentials' && request.method == 'POST') {
        final body = await readJson(request);
        final provider = body['provider'], key = body['key'];
        if (!['minimax', 'jev'].contains(provider) ||
            key is! String ||
            key.isEmpty ||
            key.length > 4096)
          return jsonResponse(reply('error', '连接信息无效。'), 400);
        final saved = await credentials.save(provider as String, key);
        return jsonResponse(
          reply(
            saved ? 'ok' : 'error',
            saved ? '已存入服务电脑钥匙串，实际连接在首次使用时验证。' : '服务电脑钥匙串未完成保存，请在电脑上检查。',
          ),
        );
      }
      if (path == 'api/v1/sync' && request.method == 'POST')
        return _sync(await readJson(request));
      if (path == 'api/v1/reminders/applied' && request.method == 'POST') {
        final args = await readJson(request), actual = args['actual'];
        final row = store.load('reminder');
        if (args['revision'] != row.revision)
          return jsonResponse(reply('conflict', '提醒安排已更新，需重新同步。'), 409);
        if (actual is! Map || actual['authorization'] == 'denied')
          return jsonResponse(reply('error', '系统未确认提醒权限。'), 400);
        final desired = row.payload;
        if (desired == null ||
            actual['enabled'] != desired['enabled'] ||
            (desired['enabled'] == true &&
                (actual['hour'] != desired['hour'] ||
                    actual['minute'] != desired['minute']))) {
          return jsonResponse(reply('conflict', '手机回读的提醒安排不同，需重新同步。'), 409);
        }
        store.save('reminder', {
          ...?(row.payload),
          'pending_sync': false,
          'applied': true,
          'authorization': actual['authorization'] ?? 'authorized',
        }, row.revision);
        return jsonResponse(reply('ok', '手机系统提醒已回读。'));
      }
      if (path == 'api/v1/chat' && request.method == 'POST') {
        final args = await readJson(request);
        _validateChat(args);
        if (!await credentials.configured('minimax'))
          return jsonResponse(reply('unavailable', '请先连接 MiniMax。'), 400);
        return Response.ok(
          _chat(args),
          headers: {
            'content-type': 'text/event-stream; charset=utf-8',
            'cache-control': 'no-store',
            'x-accel-buffering': 'no',
          },
        );
      }
      if (path.startsWith('api/v1/bridge/') && request.method == 'POST')
        return await _bridge(
          path.substring('api/v1/bridge/'.length),
          await readJson(request),
        );
      if (path == 'v1/session')
        return jsonResponse({
          'status': 'verified',
          'configured': await credentials.configured('minimax'),
        });
      if ((path == 'v1/tts' || path == 'api/v1/tts') &&
          request.method == 'POST') {
        final args = await readLegacyText(request), text = args['text'];
        if (text is! String || text.isEmpty || text.runes.length > 2000)
          return jsonResponse(reply('error', '朗读内容过长或为空。'), 400);
        final audio = await providers.speech(text);
        if (path == 'v1/tts')
          return jsonResponse({
            'base_resp': {'status_code': 0},
            'data': {
              'audio': audio
                  .map((b) => b.toRadixString(16).padLeft(2, '0'))
                  .join(),
            },
          });
        return Response.ok(
          audio,
          headers: {'content-type': 'audio/mpeg', 'cache-control': 'no-store'},
        );
      }
      if (path == 'v1/asr' && request.method == 'POST') {
        final wav = await readBytes(request, 2000000);
        if (wav.length < 44 ||
            ascii.decode(wav.take(4).toList(), allowInvalid: true) != 'RIFF')
          return jsonResponse(reply('error', '录音格式无效。'), 400);
        return jsonResponse({'text': await providers.transcribe(wav)});
      }
      if (path == 'v1/chat' && request.method == 'POST') {
        final args = await readLegacyText(request);
        _validateChat(args);
        return jsonResponse(await providers.chat(args));
      }
      if (path == 'api/v1/courses/upload' && request.method == 'POST')
        return await _upload(request);
      final media = RegExp(
        r'^media/([A-Za-z0-9_-]{1,100})/(video\.(?:mp4|mov|webm)|cover\.jpg|reference\.json)$',
      ).firstMatch(path);
      if (media != null && ['GET', 'HEAD'].contains(request.method))
        return await serveFile(
          request,
          File('$mediaRoot/${media.group(1)}/${media.group(2)}'),
        );
      if (path == 'api/v1/courses/reference' && request.method == 'POST') {
        final args = await readJson(request),
            id = args['id'],
            reference = args['reference'];
        if (id is! String ||
            !RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id) ||
            reference is! Map ||
            reference['clips'] is! List ||
            !Directory('$mediaRoot/$id').existsSync())
          return jsonResponse(reply('error', '动作参考无效。'), 400);
        await File(
          '$mediaRoot/$id/reference.json',
        ).writeAsString(jsonEncode(reference), flush: true);
        return jsonResponse(reply('ok', '动作参考已保存。'));
      }
      if (request.method != 'GET' && request.method != 'HEAD')
        return jsonResponse(reply('error', '接口不存在。'), 404);
      return await staticFiles(request);
    } on StateConflict {
      return jsonResponse(
        reply('conflict', '另一台设备已更新资料。请重新打开页面后再保存，原资料保留。'),
        409,
      );
    } on ProviderFailure catch (e) {
      return jsonResponse(reply('error', e.message), 502);
    } on FormatException {
      return jsonResponse(reply('error', '请求内容不完整或格式不符。'), 400);
    } on TimeoutException {
      return jsonResponse(reply('error', '服务响应超时，请重试。'), 504);
    } catch (_) {
      return jsonResponse(reply('error', '本次操作未完成，原资料保留，请重试。'), 500);
    }
  }

  Response _recordVoiceStartup(Map<String, dynamic> args) {
    final name = args['error_name'],
        detail = args['detail'],
        build = args['build'];
    if (args['stage'] != 'model' ||
        name is! String ||
        !RegExp(r'^[A-Za-z]{1,40}Error$|^Error$').hasMatch(name) ||
        detail is! String ||
        detail.length > 240 ||
        build is! String ||
        !RegExp(r'^[A-Za-z0-9-]{1,60}$').hasMatch(build)) {
      return jsonResponse(reply('error', '模型检查信息无效。'), 400);
    }
    _voiceStartupError = {
      'stage': 'model',
      'error_name': name,
      'detail': detail
          .replaceAll(RegExp(r'(?:https?|blob):\S+'), '[资源地址]')
          .replaceAll(RegExp(r'[\r\n\t]+'), ' '),
      'build': build,
      'received_at': DateTime.now().toUtc().toIso8601String(),
    };
    return jsonResponse(reply('ok'));
  }

  Future<Response> _bridge(String method, Map<String, dynamic> args) async {
    switch (method) {
      case 'load':
        if (args['mode'] is! String) throw const FormatException();
        return jsonResponse(store.load(args['mode'] as String).toJson());
      case 'save':
        final mode = args['mode'],
            payload = args['payload'],
            revision = args['revision'];
        if (mode is! String || payload is! Map || revision is! int)
          throw const FormatException();
        return jsonResponse({
          'revision': store.save(
            mode,
            Map<String, dynamic>.from(payload),
            revision,
          ),
        });
      case 'clearAll':
        store.clear();
        return jsonResponse(null);
      case 'prepareRecordImport':
        store.backup();
        return jsonResponse(null);
      case 'writePersonalMemory':
        final text = args['markdown'];
        if (text is! String || text.length > 2000000)
          throw const FormatException();
        final current = File('$stateRoot/我的AI档案.md');
        if (current.existsSync()) {
          if (await current.readAsString() == text) return jsonResponse(null);
          await current.copy('$stateRoot/我的AI档案.previous.md');
        }
        await current.writeAsString(text, flush: true);
        return jsonResponse(null);
      case 'voiceStatus':
        final configured = await credentials.configured('minimax');
        return jsonResponse(
          reply('ok', '', {
            'connected': configured,
            'can_speak': configured,
            'recording_status': 'idle',
          }),
        );
      case 'disconnectVoice':
        final removed = await credentials.remove('minimax');
        return jsonResponse(
          reply(removed ? 'ok' : 'error', removed ? '服务连接已关闭。' : '关闭未完成，请重试。'),
        );
      case 'jevStatus':
        return jsonResponse(
          reply('ok', '', {
            'connected': await credentials.configured('jev'),
            ...?(store.load('jev_consent').payload),
          }),
        );
      case 'authorizeJev':
      case 'disableJev':
      case 'authorizeJevCoach':
      case 'disableJevCoach':
        final row = store.load('jev_consent');
        final next = {
          ...?(row.payload),
          method.contains('Coach') ? 'coach_consent' : 'consent': method
              .startsWith('authorize'),
        };
        store.save('jev_consent', next, row.revision);
        return jsonResponse(
          reply(
            'ok',
            method.startsWith('authorize') ? '本次用途已启用。' : '该用途已关闭。',
            next,
          ),
        );
      case 'evaluateJev':
      case 'evaluateJevCoach':
        final consent = store.load('jev_consent').payload;
        if (consent?[method == 'evaluateJev' ? 'consent' : 'coach_consent'] !=
            true)
          return jsonResponse(reply('denied', '该摘要用途尚未同意。'), 403);
        final payload = Map<String, dynamic>.from(args['payload'] as Map);
        return jsonResponse(reply('ok', '', await providers.jev(payload)));
      case 'cloudChat':
        _validateChat(args);
        return jsonResponse(reply('ok', '', await providers.chat(args)));
      case 'requestHealth':
      case 'syncHealth':
      case 'healthClock':
      case 'commitHealthSync':
        return jsonResponse(
          reply('unavailable', '请在手机 App 读取并同步 Apple 健康，然后重新打开网页查看。'),
        );
      case 'cancelHealthSync':
        return jsonResponse(reply('ok', '网页未进行健康读取。'));
      case 'reminders':
        final hour = args['hour'], minute = args['minute'];
        if (hour is! int ||
            hour < 0 ||
            hour > 23 ||
            minute is! int ||
            minute < 0 ||
            minute > 59 ||
            args['enabled'] is! bool)
          throw const FormatException();
        final quiet = args['quiet_enabled'] ?? true,
            start = args['quiet_start'] ?? 1320,
            end = args['quiet_end'] ?? 480;
        if (quiet is! bool ||
            start is! int ||
            end is! int ||
            start < 0 ||
            start >= 1440 ||
            end < 0 ||
            end >= 1440)
          throw const FormatException();
        final now = hour * 60 + minute;
        if (args['enabled'] == true &&
            quiet &&
            (start == end ||
                (start < end
                    ? (now >= start && now < end)
                    : (now >= start || now < end))))
          return jsonResponse(reply('error', '提醒时间在勿扰时段内，请调整。'), 400);
        final row = store.load('reminder');
        final value = {
          ...args,
          'authorization': 'pending_sync',
          'applied': false,
          'pending_sync': true,
        };
        store.save('reminder', value, row.revision);
        return jsonResponse(reply('ok', '安排已保存，待手机同步后启用系统提醒。', value));
      case 'reminderStatus':
        return jsonResponse(
          reply(
            'ok',
            '',
            store.load('reminder').payload ??
                {
                  'enabled': false,
                  'authorization': 'pending_sync',
                  'pending_sync': true,
                },
          ),
        );
      case 'consumeReminderTap':
        return jsonResponse(reply('ok', '', {'pending': false}));
      case 'appInfo':
        return jsonResponse(
          reply('ok', '', {
            'version': '1.0.0',
            'build': 'web-1',
            'platform': 'web',
            'phone_sync': store.load('phone_receipt').payload,
          }),
        );
      case 'voiceLatency':
        return jsonResponse(reply('ok'));
      case 'listAvailableBuiltIns':
        return jsonResponse([
          for (final c in catalog)
            if (_video(c['id'] as String) != null) c['id'],
        ]);
      case 'listUserCourses':
        return jsonResponse(store.load('courses').payload?['items'] ?? []);
      case 'listAnalyzed':
        return jsonResponse([
          for (final c in [...catalog, ...userCourses])
            if (File('$mediaRoot/${c['id']}/reference.json').existsSync())
              c['id'],
        ]);
      case 'setUserFavorite':
      case 'removeUserCourse':
      case 'addLink':
        final row = store.load('courses'), items = userCourses;
        Map<String, dynamic>? result;
        if (method == 'addLink') {
          final uri = Uri.tryParse(args['url'] as String? ?? '');
          if (uri == null ||
              !['http', 'https'].contains(uri.scheme) ||
              uri.host.isEmpty)
            throw const FormatException();
          result = {
            'id': 'link-${DateTime.now().microsecondsSinceEpoch}',
            'title': uri.host,
            'kind': 'link',
            'url': uri.toString(),
          };
          items.add(result);
        } else {
          final index = items.indexWhere((c) => c['id'] == args['id']);
          if (index < 0) throw const FormatException();
          if (method == 'removeUserCourse')
            items.removeAt(index);
          else
            items[index] = {
              ...items[index],
              'favorite': args['favorite'] == true,
            };
        }
        store.save('courses', {'items': items}, row.revision);
        return jsonResponse(result);
      case 'prepareCourseVideo':
        final id = args['course_id'] as String?;
        if (id == null || _video(id) == null)
          return jsonResponse(reply('unavailable', '本课程视频未部署。'));
        return jsonResponse(
          reply('ok', '', {'id': id, 'url': 'media/$id/${_video(id)}'}),
        );
      default:
        return jsonResponse(reply('unavailable', '该方法应由浏览器设备处理。'), 404);
    }
  }

  List<Map<String, dynamic>> get catalog {
    final f = File('$mediaRoot/catalog.json');
    return f.existsSync()
        ? (jsonDecode(f.readAsStringSync()) as List)
              .map((x) => Map<String, dynamic>.from(x as Map))
              .toList()
        : [];
  }

  List<Map<String, dynamic>> get userCourses =>
      ((store.load('courses').payload?['items'] as List?) ?? [])
          .map((x) => Map<String, dynamic>.from(x as Map))
          .toList();
  String? _video(String id) {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id)) return null;
    for (final name in ['video.mp4', 'video.mov', 'video.webm']) {
      if (File('$mediaRoot/$id/$name').existsSync()) return name;
    }
    return null;
  }

  Response _sync(Map<String, dynamic> args) {
    final batch = args['batch_id'], modes = args['modes'];
    if (batch is! String ||
        batch.length > 200 ||
        modes is! Map ||
        modes.keys.any(
          (k) => ![
            'settings',
            'healthkit',
            'health_sync',
            'courses',
            'phone_reminders',
          ].contains(k),
        ) ||
        modes.values.any((v) => v is! Map))
      throw const FormatException();
    store.backup();
    final base = args['base'];
    if (base is! Map || base.values.any((v) => v is! Map))
      throw const FormatException();
    final result = store.mergePhoneSnapshot(
      batch,
      {
        for (final e in modes.entries)
          e.key as String: Map<String, dynamic>.from(e.value as Map),
      },
      baseModes: {
        for (final e in base.entries)
          e.key as String: Map<String, dynamic>.from(e.value as Map),
      },
    );
    final receipt = store.load('phone_receipt');
    store.save('phone_receipt', {
      'last_sync': DateTime.now().toUtc().toIso8601String(),
      'batch_id': batch,
    }, receipt.revision);
    return jsonResponse({
      'modes': result,
      'reminder': store.load('reminder').toJson(),
      'last_sync': store.load('phone_receipt').payload?['last_sync'],
    });
  }

  Stream<List<int>> _chat(Map<String, dynamic> args) async* {
    var text = '';
    try {
      await for (final part in providers.chatStream(args)) {
        text += part;
        yield utf8.encode(
          'data: ${jsonEncode({'id': args['stream_id'], 'text': part})}\n\n',
        );
      }
      yield utf8.encode(
        'data: ${jsonEncode({
          'done': true,
          'data': {'text': text},
        })}\n\n',
      );
    } on ProviderFailure catch (e) {
      yield utf8.encode('data: ${jsonEncode({'error': e.message})}\n\n');
    } catch (_) {
      yield utf8.encode('data: ${jsonEncode({'error': '回答未完成，请重试。'})}\n\n');
    }
  }

  Future<Response> _upload(Request request) async {
    final ext = request.url.queryParameters['ext'],
        title = request.url.queryParameters['title'];
    if (!['mp4', 'mov', 'webm'].contains(ext) ||
        title == null ||
        title.isEmpty ||
        title.length > 200)
      throw const FormatException();
    final id = 'user-${DateTime.now().microsecondsSinceEpoch}';
    // Allocate the media ID once; only this newly allocated file is cleaned on failure.
    final target = Directory('$mediaRoot/$id');
    await target.create(recursive: true);
    final file = File('${target.path}/video.$ext');
    final sink = file.openWrite();
    var count = 0;
    try {
      await for (final chunk in request.read()) {
        count += chunk.length;
        if (count > 2147483648) throw const FormatException('too large');
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      final row = store.load('courses'),
          course = {
            'id': id,
            'title': title,
            'kind': 'file',
            'coverPath': 'media/$id/cover.jpg',
            'durationSeconds': double.tryParse(
              request.url.queryParameters['duration'] ?? '',
            ),
          };
      store.save('courses', {
        'items': [...userCourses, course],
      }, row.revision);
      return jsonResponse(course);
    } catch (_) {
      await sink.close();
      if (file.existsSync()) await file.delete();
      rethrow;
    }
  }
}

void _validateChat(Map<String, dynamic> args) {
  final text = args['text'],
      context = args['context'] ?? '',
      purpose = args['purpose'] ?? 'chat';
  if (text is! String ||
      text.trim().isEmpty ||
      text.runes.length > 500 ||
      context is! String ||
      context.runes.length > 16000 ||
      !['chat', 'report', 'memory', 'command'].contains(purpose))
    throw const FormatException();
}

Future<Map<String, dynamic>> readJson(Request request) async {
  final value = jsonDecode(utf8.decode(await readBytes(request, 67108864)));
  if (value is! Map<String, dynamic>) throw const FormatException();
  return value;
}

Future<Map<String, dynamic>> readLegacyText(Request request) async {
  if (request.headers['content-type']?.startsWith(
        'application/x-www-form-urlencoded',
      ) ==
      true) {
    final form = Uri.splitQueryString(
      utf8.decode(await readBytes(request, 8000)),
    );
    return {'text': form['text']};
  }
  return readJson(request);
}

Future<List<int>> readBytes(Request request, int limit) async {
  final result = <int>[];
  await for (final part in request.read()) {
    if (result.length + part.length > limit)
      throw const FormatException('too large');
    result.addAll(part);
  }
  return result;
}

Future<Response> serveFile(Request request, File file) async {
  if (!await file.exists()) return Response.notFound('文件不存在');
  final length = await file.length(), range = request.headers['range'];
  var start = 0, end = length - 1, status = 200;
  if (range != null) {
    final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
    if (match == null || length == 0)
      return Response(416, headers: {'content-range': 'bytes */$length'});
    if (match[1]!.isEmpty) {
      final suffix = int.tryParse(match[2]!) ?? 0;
      start = (length - suffix).clamp(0, length);
    } else {
      start = int.parse(match[1]!);
      if (match[2]!.isNotEmpty) end = int.parse(match[2]!).clamp(0, length - 1);
    }
    if (start > end || start >= length)
      return Response(416, headers: {'content-range': 'bytes */$length'});
    status = 206;
  }
  final ext = file.path.split('.').last;
  return Response(
    status,
    body: request.method == 'HEAD' ? null : file.openRead(start, end + 1),
    headers: {
      'content-type': switch (ext) {
        'json' => 'application/json',
        'jpg' => 'image/jpeg',
        'mov' => 'video/quicktime',
        'webm' => 'video/webm',
        _ => 'video/mp4',
      },
      'content-length': '${end - start + 1}',
      'accept-ranges': 'bytes',
      'cache-control': 'private, no-store',
      if (status == 206) 'content-range': 'bytes $start-$end/$length',
    },
  );
}
