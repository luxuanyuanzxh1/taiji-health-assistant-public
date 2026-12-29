import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../data/app_store.dart';
import '../data/apple_bridge.dart';
import '../features/pages.dart';
import '../features/visuals.dart';
import '../features/web_connection.dart';

class TaijiApp extends StatelessWidget {
  const TaijiApp({super.key, required this.store, this.bridge});
  final AppStore store;
  final AppleBridge? bridge;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '太极 · 每日节律',
    debugShowCheckedModeBanner: false,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            disableAnimations: media.disableAnimations || store.reducedMotion,
          ),
          child: child!,
        );
      },
    ),
    theme: ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: cream,
      colorScheme: const ColorScheme.light(
        primary: green,
        onPrimary: Colors.white,
        secondary: green,
        onSecondary: Colors.white,
        secondaryContainer: sage,
        onSecondaryContainer: green,
        surface: cream,
        onSurface: green,
        surfaceContainerHighest: sage,
      ),
      fontFamily: kIsWeb ? 'TaijiSans' : 'PingFang SC',
      fontFamilyFallback: const ['TaijiSans'],
      textTheme: const TextTheme(
        bodyMedium: TextStyle(color: green, fontSize: 16, height: 1.5),
        bodyLarge: TextStyle(color: green),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: cream,
        foregroundColor: green,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: green,
          foregroundColor: cream,
          textStyle: const TextStyle(
            fontFamily: kIsWeb ? 'TaijiSans' : 'PingFang SC',
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
          ),
        ),
      ),
    ),
    home: TaijiShell(store: store, bridge: bridge ?? AppleBridge()),
  );
}

class TaijiShell extends StatefulWidget {
  const TaijiShell({super.key, required this.store, required this.bridge});
  final AppStore store;
  final AppleBridge bridge;
  @override
  State<TaijiShell> createState() => _TaijiShellState();
}

class _TaijiShellState extends State<TaijiShell> with WidgetsBindingObserver {
  int tab = 0;
  bool reminderOpening = false;
  Timer? ticker;
  StreamSubscription<Map<String, dynamic>>? cameraEvents;
  AppStore get store => widget.store;
  static const routes = [
    'today',
    'practice',
    'records',
    'companion',
    'profile',
  ];
  @override
  void initState() {
    super.initState();
    store.setAppActive(
      WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    );
    WidgetsBinding.instance.addObserver(this);
    AppleBridge.channel.setMethodCallHandler((call) async {
      if (call.method == 'reminderTapped') await openReminder();
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(openReminder()),
    );
    cameraEvents = widget.bridge.cameraEvents.listen(
      store.cameraEvent,
      onError: (_) {
        if (store.active != null) unawaited(store.pauseTraining());
      },
    );
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && store.active != null) {
        unawaited(store.checkpointTraining());
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    AppleBridge.channel.setMethodCallHandler(null);
    store.setAppActive(false);
    store.cancelVoiceIntent();
    store.cancelPendingTraining();
    unawaited(store.pauseTraining());
    unawaited(widget.bridge.stopCamera());
    ticker?.cancel();
    unawaited(cameraEvents?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(openReminder());
    store.setAppActive(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      store.cancelVoiceIntent();
      store.cancelPendingTraining();
    }
    if (state != AppLifecycleState.resumed) {
      if (state != AppLifecycleState.inactive ||
          !store.trainingStarting ||
          store.active?.status.name == 'running') {
        unawaited(store.pauseTraining());
      }
      if (state != AppLifecycleState.inactive) {
        unawaited(widget.bridge.stopCamera());
      }
      unawaited(widget.bridge.stopSpeech());
      unawaited(widget.bridge.music('pause', 'tea', 0.6));
    }
  }

  Future<void> selectTab(int value) async {
    if (value != tab) {
      store.cancelVoiceIntent();
      store.cancelPendingTraining();
    }
    if (value != tab && store.voiceConversationActive) {
      await widget.bridge.cancelVoice();
      await widget.bridge.trainingVoiceMode(false);
    } else if (tab == 3 && value != tab) {
      unawaited(widget.bridge.cancelVoice());
    }
    if (tab == 1 && value != 1 && store.active != null) {
      await store.pauseTraining();
      unawaited(widget.bridge.stopCamera());
    }
    if (mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      setState(() => tab = value);
    }
  }

  Future<void> openReminder() async {
    if (reminderOpening || !mounted || store.loadFailed) return;
    reminderOpening = true;
    try {
      final receipt = await widget.bridge.consumeReminderTap();
      if (mounted && receipt.ok && receipt.data['pending'] == true) {
        unawaited(open(store.weekPlan == null ? 'plan' : 'weekly-plan'));
      }
    } finally {
      reminderOpening = false;
    }
  }

  Future<void> open(String route) async {
    store.cancelVoiceIntent();
    store.cancelPendingTraining();
    if (store.voiceConversationActive) {
      await widget.bridge.cancelVoice();
      await widget.bridge.trainingVoiceMode(false);
    } else if (tab == 3) {
      unawaited(widget.bridge.cancelVoice());
    }
    if (store.active?.status.name == 'running') {
      await store.pauseTraining();
      await widget.bridge.stopCamera();
    }
    if (!mounted) return;
    if (routes.contains(route) && route != 'companion' && route != 'records') {
      Navigator.of(context).popUntil((r) => r.isFirst);
      setState(() => tab = routes.indexOf(route));
      return;
    }
    await Navigator.of(context).push(
      _MotionRoute<void>(
        reduceMotion:
            store.reducedMotion || MediaQuery.disableAnimationsOf(context),
        builder: (context) => ListenableBuilder(
          listenable: store,
          builder: (context, _) => Scaffold(
            appBar:
                const {'prepare', 'memory', 'training-history'}.contains(route)
                ? null
                : _bar(
                    title: route == 'web-sync' ? '手机与网页同步' : pageTitle(route),
                  ),
            body: _content(route),
            bottomNavigationBar:
                route == 'courses' || route == 'training-courses'
                ? _navigation(courses: true)
                : null,
          ),
        ),
      ),
    );
    if (route == 'prepare' &&
        (store.trainingStarting || store.active != null)) {
      store.cancelVoiceIntent();
      store.cancelPendingTraining();
      await store.pauseTraining();
      await widget.bridge.stopCamera();
    }
  }

  Future<void> start() async {
    final available =
        store.active != null ||
        await store.beginTraining(camera: widget.bridge);
    if (available && mounted) setState(() {});
  }

  PreferredSizeWidget _bar({String? title}) => AppBar(
    leading: title == null && tab != 0
        ? IconButton(
            tooltip: '返回首页',
            onPressed: () => selectTab(0),
            icon: const Icon(Icons.arrow_back),
          )
        : null,
    title: title == null
        ? const Row(
            children: [
              TaijiMark(size: 36),
              SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '太极爱助手',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '你的太极健康伙伴',
                    style: TextStyle(fontSize: 13, color: muted),
                  ),
                ],
              ),
            ],
          )
        : Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
    actions: title == null
        ? [
            if (tab == 4)
              IconButton(
                key: const Key('web-sync-settings'),
                tooltip: '手机与网页同步',
                onPressed: () => open('web-sync'),
                icon: const Icon(Icons.sync),
              ),
            IconButton(
              tooltip: tab == 0 ? '提醒设置' : '系统设置',
              onPressed: () => open(tab == 0 ? 'reminders' : 'settings'),
              icon: Icon(
                tab == 0
                    ? Icons.notifications_none_rounded
                    : Icons.settings_outlined,
              ),
            ),
          ]
        : [],
  );
  Widget _content(String route) => Column(
    children: [
      if (store.error != null)
        MaterialBanner(
          content: Text(store.error!, style: const TextStyle(fontSize: 13)),
          backgroundColor: sage,
          actions: [
            if (store.loadFailed)
              TextButton(
                key: const Key('retry-local-load'),
                onPressed: store.initialize,
                child: const Text('重试读取'),
              )
            else
              TextButton(
                onPressed: () {
                  store.error = null;
                  setState(() {});
                },
                child: const Text('知道了'),
              ),
          ],
        ),
      Expanded(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: route == 'onboarding'
                  ? 680
                  : (route == 'prepare' ||
                        (route == 'practice' && store.active != null))
                  ? double.infinity
                  : 1120,
            ),
            child: route == 'web-sync'
                ? WebConnectionPage(store: store, bridge: widget.bridge)
                : FeaturePage(
                    key: ValueKey(route),
                    route: route,
                    store: store,
                    bridge: widget.bridge,
                    open: open,
                    start: start,
                  ),
          ),
        ),
      ),
    ],
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final wide = MediaQuery.sizeOf(context).width >= 1000;
      final training = tab == 1 && store.active != null;
      final content = store.firstRun
          ? _content('onboarding')
          : _content(routes[tab]);
      return Scaffold(
        appBar: !store.firstRun && tab == 1 && store.active != null
            ? null
            : _bar(),
        body: wide && !store.firstRun && !training
            ? Row(
                children: [
                  NavigationRail(
                    extended: MediaQuery.sizeOf(context).width >= 1200,
                    selectedIndex: tab == 1
                        ? 1
                        : tab == 4
                        ? 2
                        : 0,
                    onDestinationSelected: (value) =>
                        selectTab([0, 1, 4][value]),
                    backgroundColor: Colors.white,
                    destinations: const [
                      NavigationRailDestination(
                        icon: Icon(Icons.home_outlined, key: Key('tab-today')),
                        label: Text('首页'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(
                          Icons.menu_book_outlined,
                          key: Key('tab-practice'),
                        ),
                        label: Text('课程'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(
                          Icons.person_outline_rounded,
                          key: Key('tab-profile'),
                        ),
                        label: Text('我的'),
                      ),
                    ],
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: content),
                ],
              )
            : content,
        bottomNavigationBar: store.firstRun || training || wide
            ? null
            : _navigation(),
      );
    },
  );

  Widget _navigation({bool courses = false}) => NavigationBar(
    backgroundColor: Colors.white,
    indicatorColor: sage,
    animationDuration:
        (store.reducedMotion || MediaQuery.disableAnimationsOf(context))
        ? Duration.zero
        : null,
    selectedIndex: courses
        ? 1
        : tab == 1
        ? 1
        : tab == 4
        ? 2
        : 0,
    onDestinationSelected: (value) {
      if (courses) {
        if (value != 1) open(value == 0 ? 'today' : 'profile');
      } else {
        selectTab([0, 1, 4][value]);
      }
    },
    destinations: const [
      NavigationDestination(
        key: Key('tab-today'),
        icon: Icon(Icons.home_outlined),
        selectedIcon: Icon(Icons.home_rounded),
        label: '首页',
      ),
      NavigationDestination(
        key: Key('tab-practice'),
        icon: Icon(Icons.menu_book_outlined),
        selectedIcon: Icon(Icons.menu_book),
        label: '课程',
      ),
      NavigationDestination(
        key: Key('tab-profile'),
        icon: Icon(Icons.person_outline_rounded),
        selectedIcon: Icon(Icons.person),
        label: '我的',
      ),
    ],
  );
}

class _MotionRoute<T> extends CupertinoPageRoute<T> {
  _MotionRoute({required super.builder, required this.reduceMotion});
  final bool reduceMotion;
  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : super.transitionDuration;
  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : super.reverseTransitionDuration;
}
