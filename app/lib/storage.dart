import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'adapters.dart';

/// Working folder of pyren: databases, cache, logs, saved ECU lists.
class Storage {
  static Future<Directory> workdir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}/pyren');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Imported database archives (pyrendata*.zip, DDT2000data*.zip).
  static Future<List<File>> databases() async {
    final d = await workdir();
    return d
        .listSync()
        .whereType<File>()
        .where((f) {
          final n = f.uri.pathSegments.last.toLowerCase();
          return n.endsWith('.zip') &&
              (n.startsWith('pyrendata') || n.startsWith('ddt2000data'));
        })
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  }

  /// Lets the user pick a database zip and copies it into the work folder.
  /// Returns the imported file name or null if cancelled.
  ///
  /// [strictZip]: ask the system picker for application/zip only. Older
  /// Android file pickers otherwise open a .zip as a folder instead of
  /// returning it. Some storage providers label zips differently, so the
  /// caller can fall back to [strictZip] = false.
  static Future<String?> importDatabase({bool strictZip = true}) async {
    final res = strictZip
        ? await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['zip'])
        : await FilePicker.pickFiles(type: FileType.any);
    final path = res.isEmpty ? null : res.single.path;
    if (path == null) return null;
    var name = path.split(Platform.pathSeparator).last;
    final lower = name.toLowerCase();
    if (!lower.endsWith('.zip')) {
      throw Exception('Потрібен .zip архів бази (pyrendata*.zip або DDT2000data*.zip)');
    }
    // pyren recognises archives by their prefix
    if (!lower.startsWith('pyrendata') && !lower.startsWith('ddt2000data')) {
      name = lower.contains('ddt') ? 'DDT2000data_$name' : 'pyrendata_$name';
    }
    final d = await workdir();
    await File(path).copy('${d.path}/$name');
    // A new database invalidates pyren's caches
    final cache = Directory('${d.path}/cache');
    if (await cache.exists()) await cache.delete(recursive: true);
    return name;
  }

  static Future<void> deleteDatabase(File f) async {
    await f.delete();
    final cache = Directory('${(await workdir()).path}/cache');
    if (await cache.exists()) await cache.delete(recursive: true);
  }

  /// Forget detected ECUs so that the next start does a full scan.
  static Future<void> forgetScan() async {
    final d = await workdir();
    for (final n in ['savedEcus.p', 'savedEcus2.p']) {
      final f = File('${d.path}/$n');
      if (await f.exists()) await f.delete();
    }
  }
}

/// User settings.
class Settings {
  AdapterInfo? adapter;
  String language = 'RU';
  bool can2 = false;
  bool slowInit = false;
  bool cfc = false;
  bool demo = false;
  bool verbose = false;

  /// Free-form extra pyren options, e.g. "--minordtc --performance".
  String extraArgs = '';

  static Future<Settings> load() async {
    final p = await SharedPreferences.getInstance();
    final s = Settings();
    final a = p.getString('adapter');
    if (a != null) s.adapter = AdapterInfo.fromJson(jsonDecode(a));
    s.language = p.getString('language') ?? 'RU';
    s.can2 = p.getBool('can2') ?? false;
    s.slowInit = p.getBool('slowInit') ?? false;
    s.cfc = p.getBool('cfc') ?? false;
    s.demo = p.getBool('demo') ?? false;
    s.verbose = p.getBool('verbose') ?? false;
    s.extraArgs = p.getString('extraArgs') ?? '';
    return s;
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    if (adapter != null) {
      await p.setString('adapter', jsonEncode(adapter!.toJson()));
    }
    await p.setString('language', language);
    await p.setBool('can2', can2);
    await p.setBool('slowInit', slowInit);
    await p.setBool('cfc', cfc);
    await p.setBool('demo', demo);
    await p.setBool('verbose', verbose);
    await p.setString('extraArgs', extraArgs);
  }

  /// pyren command line options except the port.
  List<String> pyrenArgs() => [
        '-L', language,
        if (can2) '--can2',
        if (slowInit) '--si',
        if (cfc) '--cfc',
        if (demo) '--demo',
        if (verbose) '-vv',
        ...extraArgs.trim().split(RegExp(r'\s+')).where((a) => a.isNotEmpty),
      ];
}
