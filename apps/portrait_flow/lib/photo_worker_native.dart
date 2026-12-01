import 'package:flutter/foundation.dart';

import 'photo_tasks.dart';

Future<List<Object?>> runPhotoTask(String task, List<Object?> arguments) =>
    compute(dispatchPhotoTask, (task, arguments), debugLabel: 'portrait:$task');
