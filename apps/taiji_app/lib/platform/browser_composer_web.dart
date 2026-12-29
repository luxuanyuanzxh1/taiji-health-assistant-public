import 'dart:js_interop';

import 'package:flutter/widgets.dart';

@JS('taijiWeb.mountComposer')
external _ComposerHandle _mountComposer(
  JSAny element,
  JSString text,
  JSBoolean processing,
  JSFunction onText,
  JSFunction onSend,
  JSFunction onDictate,
  JSFunction onConversation,
);

extension type _ComposerHandle(JSObject _) implements JSObject {
  external void update(JSString text, JSBoolean processing);
  external void dispose();
}

Widget browserChatComposer({
  required TextEditingController controller,
  required bool processing,
  required VoidCallback onSend,
  required VoidCallback onDictate,
  required VoidCallback onConversation,
}) => _BrowserChatComposer(
  controller: controller,
  processing: processing,
  onSend: onSend,
  onDictate: onDictate,
  onConversation: onConversation,
);

class _BrowserChatComposer extends StatefulWidget {
  const _BrowserChatComposer({
    required this.controller,
    required this.processing,
    required this.onSend,
    required this.onDictate,
    required this.onConversation,
  });
  final TextEditingController controller;
  final bool processing;
  final VoidCallback onSend, onDictate, onConversation;
  @override
  State<_BrowserChatComposer> createState() => _BrowserChatComposerState();
}

class _BrowserChatComposerState extends State<_BrowserChatComposer> {
  _ComposerHandle? handle;
  void update() =>
      handle?.update(widget.controller.text.toJS, widget.processing.toJS);
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(update);
  }

  @override
  void didUpdateWidget(_BrowserChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(update);
      widget.controller.addListener(update);
    }
    update();
  }

  @override
  void dispose() {
    widget.controller.removeListener(update);
    handle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 76,
    child: HtmlElementView.fromTagName(
      tagName: 'div',
      onElementCreated: (element) {
        if (!mounted) return;
        handle = _mountComposer(
          element as JSAny,
          widget.controller.text.toJS,
          widget.processing.toJS,
          ((JSString value) {
            final text = value.toDart;
            widget.controller.value = TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
            );
          }).toJS,
          (() => widget.onSend()).toJS,
          (() => widget.onDictate()).toJS,
          (() => widget.onConversation()).toJS,
        );
      },
    ),
  );
}
