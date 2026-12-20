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
  String? _logPath;

  /// Absolute path of the core's startup log (does not depend on the cwd).
  Future<String> logPath() async {
    if (_logPath != null) return _logPath!;
    final base = await getApplicationSupportDirectory();
    final data = Directory('${base.path}/data');
    await data.create(recursive: true);
    return _logPath = '${data.path}/pyren_startup.log';
  }

  /// Starts the interpreter with a tiny inline bootstrap instead of running
  /// main.py directly: the bootstrap writes to an absolute log path first and
  /// sends Python's stdout/stderr there, so any start-up error becomes visible.
  Future<String?> _startPython() async {
    final appDir = await SeriousPython.prepareApp();
    final log = await logPath();
    final data = File(log).parent.path;
    try {
      await File(log).writeAsString('dart: starting python\n');
    } catch (_) {}
    Directory.current = data;
    var main = '$appDir/main.py';
    if (!await File(main).exists()) main = '$appDir/main.pyc';
    final script = '''
import sys
_log = open(${jsonEncode(log)}, "a", buffering=1, encoding="utf-8", errors="replace")
_log.write("bootstrap: python " + sys.version.split()[0] + "\\n")
sys.stdout = sys.stderr = _log
try:
    sys.path.insert(0, ${jsonEncode(appDir)})
    import runpy
    _log.write("bootstrap: running " + ${jsonEncode(main)} + "\\n")
    runpy.run_path(${jsonEncode(main)}, run_name="__main__")
except BaseException:
    import traceback
    traceback.print_exc(file=_log)
''';
    return SeriousPython.runProgram(main, script: script, environmentVariables: {
      'PYREN_UI_PORT': '$uiPort',
      'PYREN_LOG': log,
    });
  }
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
      _runError = await _startPython();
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
      final f = File(await logPath());
      b.writeln('startup log: ${await f.exists() ? await f.readAsString() : '(none)'}');
      b.writeln('support dir: ${base.listSync().map((e) => e.path.split('/').last).join(', ')}');
      final flet = Directory('${base.path}/flet');
      if (await flet.exists()) {
        b.writeln('flet: ${flet.listSync().map((e) => '${e.path.split('/').last}${e is File ? '(${e.lengthSync()})' : ''}').join(', ')}');
      }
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
