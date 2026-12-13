import 'dart:async';
import 'dart:io';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import 'adapters.dart';

/// Lets the user choose an ELM327 adapter: BLE, Bluetooth Classic (Android) or WiFi.
class AdapterPage extends StatefulWidget {
  const AdapterPage({super.key});

  @override
  State<AdapterPage> createState() => _AdapterPageState();
}

class _AdapterPageState extends State<AdapterPage> {
  List<AdapterInfo> _classic = [];
  List<ScanResult> _ble = [];
  StreamSubscription? _scanSub;
  bool _scanning = false;
  String? _error;
  final _wifi = TextEditingController(text: '192.168.0.10:35000');

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    BleLink.stopScan();
    super.dispose();
  }

  Future<void> _init() async {
    if (Platform.isAndroid) {
      await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.locationWhenInUse,
      ].request();
      try {
        final c = await ClassicLink.bonded();
        setState(() => _classic = c);
      } catch (e) {
        setState(() => _error = '$e');
      }
    }
    _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _error = null;
    });
    try {
      if (await FlutterBluePlus.isSupported == false) {
        throw Exception('Bluetooth LE не підтримується на цьому пристрої');
      }
      _scanSub?.cancel();
      _scanSub = BleLink.scan().listen((r) {
        final named = r.where((x) => x.device.platformName.isNotEmpty || x.advertisementData.advName.isNotEmpty).toList()
          ..sort((a, b) => b.rssi.compareTo(a.rssi));
        setState(() => _ble = named);
      });
      await Future.delayed(const Duration(seconds: 8));
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _scanning = false);
  }

  String _bleName(ScanResult r) => r.device.platformName.isNotEmpty
      ? r.device.platformName
      : r.advertisementData.advName;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Вибір адаптера'),
        actions: [
          IconButton(
            onPressed: _scanning ? null : _scan,
            icon: _scanning
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          _section(t, 'Bluetooth LE (iPhone і Android)',
              'Vgate iCar Pro BLE, vLinker BLE, Konnwei BT 5.0. Не з\'єднуйте адаптер у налаштуваннях телефона.'),
          if (_ble.isEmpty)
            ListTile(
              leading: const Icon(Icons.bluetooth_searching),
              title: Text(_scanning ? 'Пошук…' : 'BLE-адаптерів не знайдено'),
            ),
          for (final r in _ble)
            ListTile(
              leading: const Icon(Icons.bluetooth),
              title: Text(_bleName(r)),
              subtitle: Text('${r.device.remoteId.str}   ${r.rssi} dBm'),
              onTap: () => Navigator.pop(
                  context, AdapterInfo(AdapterKind.ble, _bleName(r), r.device.remoteId.str)),
            ),
          if (Platform.isAndroid) ...[
            _section(t, 'Bluetooth Classic (лише Android)',
                'Спершу з\'єднайте адаптер у налаштуваннях Bluetooth телефона (PIN зазвичай 1234 або 0000).'),
            if (_classic.isEmpty)
              const ListTile(
                leading: Icon(Icons.bluetooth_disabled),
                title: Text('Немає з\'єднаних пристроїв'),
              ),
            for (final d in _classic)
              ListTile(
                leading: const Icon(Icons.bluetooth_connected),
                title: Text(d.name),
                subtitle: Text(d.address),
                onTap: () => Navigator.pop(context, d),
              ),
          ],
          _section(t, 'WiFi', 'Підключіть телефон до WiFi-мережі адаптера, потім вкажіть адресу.'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _wifi,
                  decoration: const InputDecoration(labelText: 'IP:порт'),
                  keyboardType: TextInputType.url,
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: () {
                  final v = _wifi.text.trim();
                  if (!RegExp(r'^\d{1,3}(\.\d{1,3}){3}:\d{1,5}$').hasMatch(v)) {
                    setState(() => _error = 'Адреса має бути у форматі 192.168.0.10:35000');
                    return;
                  }
                  Navigator.pop(context, AdapterInfo(AdapterKind.wifi, 'WiFi $v', v));
                },
                child: const Text('Вибрати'),
              ),
            ]),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _section(TextTheme t, String title, String hint) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: t.titleMedium),
          const SizedBox(height: 2),
          Text(hint, style: t.bodySmall),
        ]),
      );
}
