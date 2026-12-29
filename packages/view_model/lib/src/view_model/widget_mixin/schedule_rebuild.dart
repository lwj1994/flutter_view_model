import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Runs [rebuild], which marks the element of [context] dirty, as soon as
/// Flutter allows it. An element that is gone by then is left alone.
void scheduleRebuild(BuildContext context, VoidCallback rebuild) {
  void rebuildMounted() {
    if (context.mounted) rebuild();
  }

  final scheduler = SchedulerBinding.instance;
  if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
    scheduler.addPostFrameCallback((_) => rebuildMounted());
  } else if (context.owner?.debugBuilding ?? false) {
    // `runApp` builds the first tree outside of a frame, and a debug build
    // rejects a dirty ancestor there. The first frame is still to come. In a
    // release build the flag is always false and that build picks it up.
    scheduleMicrotask(rebuildMounted);
  } else {
    rebuildMounted();
  }
}
