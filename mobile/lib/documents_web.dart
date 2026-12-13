import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'platform_api.dart';

Future<Uint8List?> pickPdf() async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'application/pdf,.pdf';
  final selected = Completer<web.File?>();
  input.onchange = ((web.Event _) => selected.complete(
    input.files?.item(0),
  )).toJS;
  input.oncancel = ((web.Event _) => selected.complete(null)).toJS;
  input.click();
  final file = await selected.future;
  if (file == null) return null;
  if (file.size > 8 * 1024 * 1024) {
    throw const ApiFailure('PDF faylı 8 MB-dan böyükdür.');
  }
  final buffer = await file.arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}

Future<bool> savePdf(Uint8List bytes, String filename) async {
  final blob = web.Blob(
    [bytes.toJS].toJS,
    web.BlobPropertyBag(type: 'application/pdf'),
  );
  final url = web.URL.createObjectURL(blob);
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = filename;
  link.click();
  Timer(const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
  return true;
}
