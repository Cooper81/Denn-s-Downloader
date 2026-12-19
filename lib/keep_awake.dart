import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';

typedef _Native = Uint32 Function(Uint32);
typedef _Dart = int Function(int);

const _android = MethodChannel('denns/background');

final _Dart? _setState = Platform.isWindows
    ? DynamicLibrary.open('kernel32.dll')
          .lookupFunction<_Native, _Dart>('SetThreadExecutionState')
    : null;

/// Solange geladen wird: Windows nicht schlafen legen, unter Android die App
/// als Vordergrunddienst weiterlaufen lassen. Der Bildschirm darf ausgehen.
Future<void> keepAwake(bool busy) async {
  if (Platform.isAndroid) {
    try {
      await _android.invokeMethod<void>(busy ? 'start' : 'stop');
    } on PlatformException {
      // Aus dem Hintergrund erlaubt Android den Start nicht immer.
    }
    return;
  }
  const continuous = 0x80000000;
  const systemRequired = 0x00000001;
  _setState?.call(busy ? continuous | systemRequired : continuous);
}
