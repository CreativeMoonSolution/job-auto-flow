import 'package:flutter/services.dart';

const _channel = MethodChannel('job_auto_flow/documents');

Future<Uint8List?> pickPdf() => _channel.invokeMethod<Uint8List>('pickPdf');

Future<bool> savePdf(Uint8List bytes, String filename) async =>
    await _channel.invokeMethod<bool>('savePdf', {
      'bytes': bytes,
      'name': filename,
    }) ==
    true;
