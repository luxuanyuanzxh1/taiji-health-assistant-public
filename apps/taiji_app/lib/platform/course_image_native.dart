import 'dart:io';

import 'package:flutter/widgets.dart';

Widget courseFileImage(String path, Widget placeholder) => Image.file(
  File(path),
  fit: BoxFit.cover,
  excludeFromSemantics: true,
  errorBuilder: (_, _, _) => placeholder,
);
