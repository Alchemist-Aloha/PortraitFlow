import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

final _worker = _PhotoWorker();

Future<List<Object?>> runPhotoTask(String task, List<Object?> arguments) =>
    _worker.run(task, arguments);

class _PhotoWorker {
  web.Worker? _thread;
  final _pending = <int, Completer<List<Object?>>>{};
  int _sequence = 0;

  web.Worker _open() {
    final thread = web.Worker(
      Uri.parse(
        web.document.baseURI,
      ).resolve('image-worker.js').toString().toJS,
    );
    thread.onmessage = ((web.MessageEvent event) {
      final [id, value, error] = event.data.dartify() as List;
      final job = _pending.remove(id as int);
      if (error == null) {
        job?.complete((value as List).cast<Object?>());
      } else if (error is String && error.startsWith('FormatException: ')) {
        job?.completeError(
          FormatException(error.substring('FormatException: '.length)),
        );
      } else {
        job?.completeError(StateError(error.toString()));
      }
    }).toJS;
    thread.onerror = ((web.Event _) {
      for (final job in _pending.values) {
        job.completeError(
          StateError('The portrait image worker could not run.'),
        );
      }
      _pending.clear();
      thread.terminate();
      _thread = null;
    }).toJS;
    return thread;
  }

  Future<List<Object?>> run(String task, List<Object?> arguments) async {
    final thread = _thread ??= _open();
    final id = ++_sequence;
    final job = Completer<List<Object?>>();
    _pending[id] = job;
    try {
      thread.postMessage([id, task, arguments].jsify());
      return await job.future;
    } finally {
      _pending.remove(id);
    }
  }
}
