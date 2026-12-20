import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'adapters.dart';
import 'core_client.dart';
import 'storage.dart';

/// Runs one pyren session and renders its menus, prompts and live screens.
class SessionPage extends StatefulWidget {
  final Settings settings;
  const SessionPage({super.key, required this.settings});

  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> {
  final core = PyrenCore.instance;
  final _scroll = ScrollController();
  StreamSubscription? _sub;
  TcpBridge? _bridge;

  String _screen = '';
  Map<String, dynamic>? _menu;
  bool _keys = false;
  bool _running = false;
  bool _finished = false;
  String? _error;
  bool _promptOpen = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _sub?.cancel();
    if (_running) core.stop();
    _bridge?.stop();
    super.dispose();
  }

  void _log(String s) => setState(() => _screen += s);

  Future<void> _start() async {
    final st = widget.settings;
    try {
      _log('Запуск ядра pyren… (перший запуск може тривати до хвилини)\n');
      await core.ensureStarted();
      _sub = core.events.listen(_onEvent);

      String port;
      final a = st.adapter;
      if (st.demo) {
        port = '127.0.0.1:1';
      } else if (a == null) {
        throw Exception('Спершу виберіть адаптер');
      } else if (a.kind == AdapterKind.wifi) {
        port = a.address;
      } else {
        _log('Підключення до ${a.name}…\n');
        final AdapterLink link = a.kind == AdapterKind.classic
            ? await ClassicLink.connect(a.address)
            : await BleLink.connect(a.address);
        _bridge = TcpBridge(link, onError: (e) {
          if (mounted && _running) _log('\n*** Зв\'язок з адаптером втрачено: $e\n');
        });
        final p = await _bridge!.start();
        port = '127.0.0.1:$p';
        _log('Адаптер підключено.\n');
      }

      final wd = await Storage.workdir();
      setState(() => _running = true);
      core.run(['-p', port, ...st.pyrenArgs()], wd.path);
    } catch (e) {
      setState(() {
        _error = '$e';
        _finished = true;
      });
    }
  }

  void _onEvent(Map<String, dynamic> ev) {
    if (!mounted) return;
    switch (ev['ev']) {
      case 'out':
        setState(() {
          _screen = _appendTerminal(_screen, ev['text'] as String);
          if (_screen.length > 200000) {
            _screen = _screen.substring(_screen.length - 150000);
          }
        });
        _scrollToEnd();
        break;
      case 'clear':
        setState(() => _screen = '');
        break;
      case 'menu':
        setState(() => _menu = ev);
        break;
      case 'keys':
        setState(() => _keys = ev['on'] == true);
        break;
      case 'prompt':
        _askInput(ev['text'] as String? ?? '');
        break;
      case 'exit':
        setState(() {
          _running = false;
          _finished = true;
          _menu = null;
          _keys = false;
          final err = ev['error'] as String? ?? '';
          if (err.isNotEmpty) _error = err;
        });
        _bridge?.stop();
        _bridge = null;
        break;
    }
  }

  /// Appends console text, honouring carriage returns (progress lines).
  static String _appendTerminal(String buf, String text) {
    final parts = text.replaceAll('\r\n', '\n').split('\r');
    buf += parts.first;
    for (final p in parts.skip(1)) {
      final nl = buf.lastIndexOf('\n');
      buf = nl < 0 ? '' : buf.substring(0, nl + 1);
      buf += p;
    }
    return buf;
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients && _menu == null) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _askInput(String prompt) async {
    if (_promptOpen) return;
    _promptOpen = true;
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Введення'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (prompt.trim().isNotEmpty)
              Text(prompt.trim(), style: const TextStyle(fontFamily: 'monospace')),
            TextField(
              controller: ctrl,
              autofocus: true,
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Порожньо')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('OK')),
        ],
      ),
    );
    _promptOpen = false;
    core.input(res ?? '');
  }

  void _choose(String key) {
    setState(() => _menu = null);
    core.choice(key);
  }

  void _press(String k) => core.key(k);

  Future<bool> _confirmStop() async {
    if (!_running) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Завершити сеанс?'),
        content: const Text('Зв\'язок з автомобілем буде розірвано.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Ні')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Так')),
        ],
      ),
    );
    if (ok == true) core.stop();
    return ok == true;
  }

  /// Android back: go one level up in pyren where possible.
  Future<void> _onBack() async {
    final m = _menu;
    if (m != null) {
      final items = (m['items'] as List).cast<Map>();
      if (items.any((i) => i['key'] == 'Q')) {
        _choose('Q');
        return;
      }
    }
    if (_keys) {
      _press('q');
      return;
    }
    final nav = Navigator.of(context);
    if (await _confirmStop()) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_running,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_menu?['title']?.toString().replaceAll(':', '').trim().isNotEmpty == true
              ? _menu!['title'].toString().replaceAll(':', '').trim()
              : 'pyren'),
          actions: [
            if (_running)
              IconButton(
                tooltip: 'Зупинити',
                icon: const Icon(Icons.stop_circle_outlined),
                onPressed: () async {
                  final nav = Navigator.of(context);
                  if (await _confirmStop()) nav.pop();
                },
              ),
            IconButton(
              tooltip: 'Копіювати екран',
              icon: const Icon(Icons.copy),
              onPressed: () {
                Clipboard.setData(ClipboardData(
                    text: _error == null ? _screen : '$_error\n\n$_screen'));
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('Скопійовано')));
              },
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (_error != null)
                MaterialBanner(
                  backgroundColor: theme.colorScheme.errorContainer,
                  content: ConstrainedBox(
                    constraints: BoxConstraints(
                        maxHeight: MediaQuery.of(context).size.height * 0.4),
                    child: SingleChildScrollView(
                      child: SelectableText(_error!, style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                  actions: [
                    TextButton(
                        onPressed: () => setState(() => _error = null),
                        child: const Text('OK')),
                  ],
                ),
              Expanded(
                flex: _menu == null ? 1 : 0,
                child: _menu == null || _screen.trim().isNotEmpty
                    ? _screenView(theme, compact: _menu != null)
                    : const SizedBox.shrink(),
              ),
              if (_menu != null) Expanded(child: _menuView(theme)),
              if (_keys) _keyBar(),
              if (_finished)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back),
                    label: const Text('Сеанс завершено. Назад'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _screenView(ThemeData theme, {bool compact = false}) {
    final text = compact ? _screen.trimRight() : _screen;
    final view = Container(
      width: double.infinity,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Scrollbar(
        controller: _scroll,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.all(8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectableText(
              text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.25),
            ),
          ),
        ),
      ),
    );
    if (!compact) return view;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.28),
      child: view,
    );
  }

  Widget _menuView(ThemeData theme) {
    final m = _menu!;
    final items = (m['items'] as List).cast<Map>();
    final header = (m['header'] as String?)?.trim() ?? '';
    return ListView.separated(
      itemCount: items.length + (header.isEmpty ? 0 : 1),
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (ctx, i) {
        if (header.isNotEmpty) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.all(12),
              child: Text(header, style: theme.textTheme.titleSmall),
            );
          }
          i -= 1;
        }
        final it = items[i];
        final key = it['key'] as String;
        final label = (it['label'] as String).trim();
        final isBack = key == 'Q';
        return ListTile(
          leading: isBack
              ? const Icon(Icons.arrow_back)
              : CircleAvatar(radius: 14, child: Text(key, style: const TextStyle(fontSize: 11))),
          title: Text(isBack ? 'Назад ($label)' : label),
          onTap: () => _choose(key),
        );
      },
    );
  }

  Widget _keyBar() {
    Widget b(String label, String key, IconData icon) => Expanded(
          child: TextButton(
            onPressed: () => _press(key),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 20),
              Text(label, style: const TextStyle(fontSize: 11)),
            ]),
          ),
        );
    return Material(
      elevation: 4,
      child: Row(children: [
        b('Попер.', 'p', Icons.chevron_left),
        b('Наступ.', 'n', Icons.chevron_right),
        b('Довідка', 'h', Icons.help_outline),
        b('Enter', '\n', Icons.keyboard_return),
        b('Вихід', 'q', Icons.logout),
      ]),
    );
  }
}
