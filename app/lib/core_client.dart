import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:serious_python/serious_python.dart';

/// Talks to the embedded Python pyren core (core/pyren_server.py).
class PyrenCore {
  PyrenCore._();
  static final PyrenCore instance = PyrenCore._();

  static const int uiPort = 8765;

  bool _started = false;
  String? _runError;
  Socket? _sock;
  final _events = StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get events => _events.stream;
  bool get connected => _sock != null;

  /// Starts the Python runtime (once per app process) and connects to it.
  Future<void> ensureStarted() async {
    if (_sock != null) return;
    if (!_started) {
      _started = true;
      // runs main.py / main.pyc from the packaged core (see core/main.py)
      _runError = await SeriousPython.run(
        environmentVariables: {'PYREN_UI_PORT': '$uiPort'},
      );
    }
    // Python needs a moment to boot on the first launch (unpacking on Android).
    Object? lastErr;
    for (var i = 0; i < 180; i++) {
      try {
        final s = await Socket.connect(InternetAddress.loopbackIPv4, uiPort,
            timeout: const Duration(seconds: 1));
        s.setOption(SocketOption.tcpNoDelay, true);
        _sock = s;
        s
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
          try {
            _events.add(jsonDecode(line) as Map<String, dynamic>);
          } catch (_) {}
        }, onDone: () {
          _sock = null;
          _events.add({'ev': 'exit', 'code': -1, 'error': 'core disconnected'});
        });
        return;
      } catch (e) {
        lastErr = e;
        await Future.delayed(const Duration(milliseconds: 500));
      }
    }
    final log = await diagnostics();
    throw Exception('Не вдалося запустити ядро pyren: $lastErr\n'
        '${_runError ?? 'python thread started'}\n$log');
  }

  /// Information for bug reports when the Python core does not start.
  Future<String> diagnostics() async {
    final b = StringBuffer();
    b.writeln('OS: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}');
    b.writeln('Dart: ${Platform.version}'); // includes the CPU ABI, e.g. android_arm
    try {
      final base = await getApplicationSupportDirectory();
      final data = Directory('${base.path}/data');
      final f = File('${data.path}/pyren_startup.log');
      b.writeln('startup log: ${await f.exists() ? await f.readAsString() : '(none — main.py did not run)'}');
      b.writeln('support dir: ${base.listSync().map((e) => e.path.split('/').last).join(', ')}');
    } catch (e) {
      b.writeln('diag error: $e');
    }
    try {
      final app = await SeriousPython.prepareApp();
      final names = Directory(app).listSync().map((e) => e.path.split('/').last).toList()..sort();
      b.writeln('app dir: $app (${names.length} files) ${names.where((n) => n.startsWith('main') || n.startsWith('pyren_server')).join(', ')}');
    } catch (e) {
      b.writeln('app dir error: $e');
    }
    return b.toString();
  }

  void _send(Map<String, dynamic> m) {
    _sock?.write('${jsonEncode(m)}\n');
  }

  void run(List<String> args, String workdir) =>
      _send({'cmd': 'run', 'args': args, 'workdir': workdir});
  void choice(String key) => _send({'cmd': 'choice', 'key': key});
  void input(String text) => _send({'cmd': 'input', 'text': text});
  void key(String k) => _send({'cmd': 'key', 'key': k});
  void stop() => _send({'cmd': 'stop'});
}
