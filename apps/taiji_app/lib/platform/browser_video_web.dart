import 'dart:js_interop';

import 'package:flutter/widgets.dart';

@JS('taijiWeb.mountVideo')
external void _mountVideo(JSString source, JSAny element);

Widget browserVideo(String source) => HtmlElementView.fromTagName(
  tagName: 'div',
  onElementCreated: (element) => _mountVideo(source.toJS, element as JSAny),
);
