import 'dart:js_interop';
import 'dart:typed_data';

import 'package:portrait_flow/photo_tasks.dart';
import 'package:web/web.dart' as web;

@JS('self')
external web.DedicatedWorkerGlobalScope get worker;

void main() {
  worker.onmessage = ((web.MessageEvent event) async {
    final [int id, String task, List rawArgs] = event.data.dartify() as List;
    try {
      final result = await dispatchPhotoTask((task, rawArgs.cast<Object?>()));
      final buffers = <JSArrayBuffer>[];
      final values = <JSAny?>[];
      for (final value in result) {
        switch (value) {
          case Uint8List bytes:
            final data = bytes.toJS;
            values.add(data);
            buffers.add(bytes.buffer.toJS);
          case Float32List samples:
            final data = samples.toJS;
            values.add(data);
            buffers.add(samples.buffer.toJS);
          default:
            values.add(value.jsify());
        }
      }
      worker.postMessage(
        <JSAny?>[id.toJS, values.toJS, null].toJS,
        buffers.toJS,
      );
    } catch (error) {
      worker.postMessage([id, null, error.toString()].jsify());
    }
  }).toJS;
}
