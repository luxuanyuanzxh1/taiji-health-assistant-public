import 'package:flutter/widgets.dart';

Widget courseFileImage(String path, Widget placeholder) => Image.network(
  path,
  fit: BoxFit.cover,
  excludeFromSemantics: true,
  errorBuilder: (_, _, _) => placeholder,
);
