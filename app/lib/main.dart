import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'adapter_page.dart';
import 'adapters.dart';
import 'session_page.dart';
import 'storage.dart';

void main() {
  runApp(const PyrenApp());
}

class PyrenApp extends StatelessWidget {
  const PyrenApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'pyren',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFFFFCC33), useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: const Color(0xFFFFCC33),
          brightness: Brightness.dark,
          useMaterial3: true),
      home: const HomePage(),
    );
  }
}

/// Languages available in CLIP databases (pyren -L option).
const languages = {
  'RU': 'Русский',
  'GB': 'English',
  'FR': 'Français',
  'IT': 'Italiano',
  'SP': 'Español',
  'PO': 'Português',
  'BR': 'Português (BR)',
  'PL': 'Polski',
  'CZ': 'Čeština',
  'RO': 'Română',
  'TR': 'Türkçe',
  'NL': 'Nederlands',
  'AL': 'Deutsch',
  'DK': 'Dansk',
  'FI': 'Suomi',
  'SD': 'Svenska',
  'HG': 'Magyar',
  'EL': 'Ελληνικά',
  'CR': 'Hrvatski',
  'SL': 'Slovenščina',
  'CO': '한국어',
  'JP': '日本語',
  'CNT': '中文',
  'NG': 'Norsk',
};

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Settings? _s;
  List<File> _dbs = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await Settings.load();
    final dbs = await Storage.databases();
    setState(() {
      _s = s;
      _dbs = dbs;
    });
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _import({bool strictZip = true}) async {
    try {
      final n = await Storage.importDatabase(strictZip: strictZip);
      if (n != null) _snack('Базу імпортовано: $n');
    } catch (e) {
      _snack('$e');
    }
    _load();
  }

  Future<void> _pickAdapter() async {
    final a = await Navigator.push<AdapterInfo>(
        context, MaterialPageRoute(builder: (_) => const AdapterPage()));
    if (a != null) {
      _s!.adapter = a;
      await _s!.save();
      setState(() {});
    }
  }

  void _startSession() {
    final s = _s!;
    if (_dbs.isEmpty) {
      _snack('Спершу імпортуйте базу pyrendata*.zip');
      return;
    }
    if (s.adapter == null && !s.demo) {
      _pickAdapter();
      return;
    }
    s.save();
    Navigator.push(context, MaterialPageRoute(builder: (_) => SessionPage(settings: s)));
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (s == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final t = Theme.of(context).textTheme;
    final a = s.adapter;
    return Scaffold(
      appBar: AppBar(title: const Text('pyren — діагностика Renault')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            child: ListTile(
              leading: Icon(a == null
                  ? Icons.bluetooth_disabled
                  : a.kind == AdapterKind.wifi
                      ? Icons.wifi
                      : Icons.bluetooth),
              title: Text(a?.name ?? 'Адаптер не вибрано'),
              subtitle: Text(a == null
                  ? 'Натисніть, щоб знайти ELM327'
                  : {
                      AdapterKind.ble: 'Bluetooth LE',
                      AdapterKind.classic: 'Bluetooth Classic',
                      AdapterKind.wifi: 'WiFi',
                    }[a.kind]!),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickAdapter,
            ),
          ),
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  leading: const Icon(Icons.storage),
                  title: const Text('Бази даних'),
                  subtitle: Text(_dbs.isEmpty
                      ? 'Не імпортовано. Потрібен pyrendata*.zip (CLIP) і/або DDT2000data*.zip'
                      : '${_dbs.length} шт.'),
                  trailing: PopupMenuButton<bool>(
                    tooltip: 'Імпортувати',
                    icon: const Icon(Icons.add),
                    onSelected: (strict) => _import(strictZip: strict),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: true, child: Text('Вибрати zip-архів бази')),
                      PopupMenuItem(
                          value: false,
                          child: Text('Інший спосіб (якщо zip не видно або він відкривається як папка)')),
                    ],
                  ),
                ),
                for (final f in _dbs)
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: 72, right: 8),
                    title: Text(f.uri.pathSegments.last),
                    subtitle: Text('${(f.lengthSync() / 1048576).toStringAsFixed(1)} МБ'),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await Storage.deleteDatabase(f);
                        _load();
                      },
                    ),
                  ),
              ],
            ),
          ),
          Card(
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.translate),
                title: const Text('Мова екранів pyren'),
                trailing: DropdownButton<String>(
                  value: languages.containsKey(s.language) ? s.language : 'RU',
                  items: [
                    for (final e in languages.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() => s.language = v ?? 'RU'),
                ),
              ),
              ExpansionTile(
                leading: const Icon(Icons.tune),
                title: const Text('Додаткові параметри'),
                children: [
                  SwitchListTile(
                    title: const Text('CAN2 (контакти 13 і 12)'),
                    value: s.can2,
                    onChanged: (v) => setState(() => s.can2 = v),
                  ),
                  SwitchListTile(
                    title: const Text('Спершу SlowInit (старі ISO-блоки)'),
                    value: s.slowInit,
                    onChanged: (v) => setState(() => s.slowInit = v),
                  ),
                  SwitchListTile(
                    title: const Text('Сумісний режим для дешевих клонів (--cfc)'),
                    subtitle: const Text('Вмикайте, якщо блоки не читаються або є помилки кадрів'),
                    value: s.cfc,
                    onChanged: (v) => setState(() => s.cfc = v),
                  ),
                  SwitchListTile(
                    title: const Text('Пояснення параметрів (-vv)'),
                    value: s.verbose,
                    onChanged: (v) => setState(() => s.verbose = v),
                  ),
                  SwitchListTile(
                    title: const Text('Демо-режим без автомобіля'),
                    value: s.demo,
                    onChanged: (v) => setState(() => s.demo = v),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: TextFormField(
                      initialValue: s.extraArgs,
                      decoration: const InputDecoration(
                        labelText: 'Додаткові параметри pyren',
                        hintText: '--minordtc --performance',
                        helperText: 'Як у командному рядку pyren, через пробіл',
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: (v) => s.extraArgs = v,
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.restart_alt),
                    title: const Text('Повторно сканувати блоки'),
                    subtitle: const Text('Забути знайдені ЕБУ і вибрати модель заново'),
                    onTap: () async {
                      await Storage.forgetScan();
                      _snack('Наступний запуск виконає повне сканування');
                    },
                  ),
                ],
              ),
            ]),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _startSession,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Підключитися до авто'),
          ),
          const SizedBox(height: 16),
          Text(
            'Використовуйте на власний ризик. Зміна конфігурації блоків може пошкодити автомобіль.',
            style: t.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
