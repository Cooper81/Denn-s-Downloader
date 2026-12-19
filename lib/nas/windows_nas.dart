import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'nas.dart';

/// NETRESOURCEW
final class _NetResource extends Struct {
  @Uint32()
  external int scope;
  @Uint32()
  external int type;
  @Uint32()
  external int displayType;
  @Uint32()
  external int usage;
  external Pointer<Utf16> localName;
  external Pointer<Utf16> remoteName;
  external Pointer<Utf16> comment;
  external Pointer<Utf16> provider;
}

/// SHARE_INFO_1
final class _ShareInfo extends Struct {
  external Pointer<Utf16> name;
  @Uint32()
  external int type;
  external Pointer<Utf16> remark;
}

typedef _AddNative = Uint32 Function(
  Pointer<_NetResource>,
  Pointer<Utf16>,
  Pointer<Utf16>,
  Uint32,
);
typedef _Add = int Function(
  Pointer<_NetResource>,
  Pointer<Utf16>,
  Pointer<Utf16>,
  int,
);
typedef _EnumNative = Uint32 Function(
  Pointer<Utf16>,
  Uint32,
  Pointer<Pointer<_ShareInfo>>,
  Uint32,
  Pointer<Uint32>,
  Pointer<Uint32>,
  Pointer<Uint32>,
);
typedef _Enum = int Function(
  Pointer<Utf16>,
  int,
  Pointer<Pointer<_ShareInfo>>,
  int,
  Pointer<Uint32>,
  Pointer<Uint32>,
  Pointer<Uint32>,
);

/// Meldet sich über Windows an. Danach sind die Freigaben gewöhnliche Ordner.
class WindowsNas implements NasAccess {
  @override
  Future<void> connect(NasServer server, String password) async {
    final target =
        '${server.root}\\${server.share.isEmpty ? r'IPC$' : server.share}';
    final user = server.username;
    // Ein nicht erreichbarer Server lässt Windows lange warten.
    final code = await Isolate.run(() => _add(target, user, password));
    if (code == 0) return;
    // Windows kennt schon eine Anmeldung mit anderen Daten. Reicht sie, gut.
    if (code == 1219) {
      if (server.share.isEmpty || await Directory(target).exists()) return;
    }
    throw NasException(switch (code) {
      5 => 'Zugriff verweigert.',
      53 || 67 || 1203 => 'Server oder Freigabe nicht gefunden.',
      86 || 1326 => 'Benutzername oder Passwort ist falsch.',
      1219 =>
        'Windows ist mit diesem Server schon unter anderem Namen verbunden. '
            'Nach einer Neuanmeldung am PC klappt es.',
      _ => 'Verbindung nicht möglich (Windows-Fehler $code).',
    });
  }

  static int _add(String target, String user, String password) => using((
    arena,
  ) {
    final add = DynamicLibrary.open('mpr.dll')
        .lookupFunction<_AddNative, _Add>('WNetAddConnection2W');
    final resource = arena<_NetResource>();
    resource.ref
      ..scope = 0
      ..type = 1
      ..displayType = 0
      ..usage = 0
      ..localName = nullptr
      ..remoteName = target.toNativeUtf16(allocator: arena)
      ..comment = nullptr
      ..provider = nullptr;
    // Ohne Namen meldet Windows wie gewohnt an. Das Passwort geht nur an diese
    // Funktion, nie über eine Befehlszeile.
    return add(
      resource,
      user.isEmpty ? nullptr : password.toNativeUtf16(allocator: arena),
      user.isEmpty ? nullptr : user.toNativeUtf16(allocator: arena),
      4, // nur bis zur Abmeldung merken
    );
  });

  @override
  Future<List<String>> shares(NasServer server) async {
    final host = server.host;
    final (code, names) = await Isolate.run(() => _list(host));
    if (code != 0) {
      throw const NasException(
        'Der Server nennt seine Freigaben nicht. Trage beim NAS eine Freigabe '
        'ein.',
      );
    }
    return names..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  static (int, List<String>) _list(String host) => using((arena) {
    final library = DynamicLibrary.open('netapi32.dll');
    final enumerate = library.lookupFunction<_EnumNative, _Enum>(
      'NetShareEnum',
    );
    final free = library
        .lookupFunction<
          Uint32 Function(Pointer<Void>),
          int Function(Pointer<Void>)
        >('NetApiBufferFree');
    final buffer = arena<Pointer<_ShareInfo>>();
    final read = arena<Uint32>();
    final total = arena<Uint32>();
    final code = enumerate(
      host.toNativeUtf16(allocator: arena),
      1,
      buffer,
      0xFFFFFFFF, // so viel wie nötig
      read,
      total,
      nullptr,
    );
    final names = <String>[];
    if (code == 0) {
      for (var i = 0; i < read.value; i++) {
        final share = (buffer.value + i).ref;
        final name = share.name.toDartString();
        // Nur sichtbare Ordner: keine Drucker und keine mit "$".
        if (share.type & 0xFFFF == 0 && !name.endsWith(r'$')) names.add(name);
      }
    }
    if (buffer.value != nullptr) free(buffer.value.cast());
    return (code, names);
  });
}
