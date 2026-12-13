import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// Kind of ELM327 adapter connection.
enum AdapterKind { classic, ble, wifi }

/// A discovered/known adapter the user can choose.
class AdapterInfo {
  final AdapterKind kind;
  final String name;

  /// MAC address (classic), remote id (BLE) or "host:port" (WiFi).
  final String address;

  const AdapterInfo(this.kind, this.name, this.address);

  Map<String, String> toJson() =>
      {'kind': kind.name, 'name': name, 'address': address};

  static AdapterInfo? fromJson(Map<String, dynamic>? j) {
    if (j == null) return null;
    final kind = AdapterKind.values
        .where((k) => k.name == j['kind'])
        .cast<AdapterKind?>()
        .firstWhere((_) => true, orElse: () => null);
    if (kind == null) return null;
    return AdapterInfo(kind, j['name'] ?? '', j['address'] ?? '');
  }
}

/// A byte pipe to the adapter.
abstract class AdapterLink {
  Stream<Uint8List> get input;
  Future<void> write(Uint8List data);
  Future<void> close();
}

// ---------------------------------------------------------------------------
// Bluetooth Classic (SPP) — Android only, implemented in MainActivity.kt
// ---------------------------------------------------------------------------
class ClassicLink implements AdapterLink {
  static const _m = MethodChannel('pyren/spp');
  static const _e = EventChannel('pyren/spp/data');

  final _ctrl = StreamController<Uint8List>.broadcast();
  StreamSubscription? _sub;

  static Future<List<AdapterInfo>> bonded() async {
    if (!Platform.isAndroid) return [];
    final list = await _m.invokeListMethod<Map>('bonded') ?? [];
    return list
        .map((d) => AdapterInfo(AdapterKind.classic, '${d['name']}', '${d['address']}'))
        .toList();
  }

  static Future<ClassicLink> connect(String address) async {
    final link = ClassicLink._();
    link._sub = _e.receiveBroadcastStream().listen(
          (d) => link._ctrl.add(d as Uint8List),
          onError: (e) => link._ctrl.addError(e),
        );
    await _m.invokeMethod('connect', {'address': address});
    return link;
  }

  ClassicLink._();

  @override
  Stream<Uint8List> get input => _ctrl.stream;

  @override
  Future<void> write(Uint8List data) => _m.invokeMethod('write', {'data': data});

  @override
  Future<void> close() async {
    await _sub?.cancel();
    await _m.invokeMethod('close');
    await _ctrl.close();
  }
}

// ---------------------------------------------------------------------------
// Bluetooth LE — iOS and Android (Vgate iCar Pro BLE, vLinker, Konnwei, ...)
// ---------------------------------------------------------------------------
class BleLink implements AdapterLink {
  final BluetoothDevice device;
  final BluetoothCharacteristic rx; // notify
  final BluetoothCharacteristic tx; // write
  final _ctrl = StreamController<Uint8List>.broadcast();
  StreamSubscription? _sub;
  StreamSubscription? _state;

  BleLink._(this.device, this.rx, this.tx);

  /// Standard GATT services that never carry ELM327 data.
  static const _skip = {'1800', '1801', '180a', '180f', '1805'};

  static Stream<List<ScanResult>> scan({Duration timeout = const Duration(seconds: 8)}) {
    FlutterBluePlus.startScan(timeout: timeout);
    return FlutterBluePlus.scanResults;
  }

  static Future<void> stopScan() => FlutterBluePlus.stopScan();

  static Future<BleLink> connect(String remoteId) async {
    final device = BluetoothDevice.fromId(remoteId);
    // Personal / non-profit use. A commercial product needs a FlutterBluePlus licence.
    await device.connect(license: License.nonprofit, timeout: const Duration(seconds: 15));
    final services = await device.discoverServices();

    BluetoothCharacteristic? rx, tx;
    // Prefer one service that has both a notify and a write characteristic.
    for (final s in services) {
      final id = s.uuid.str.toLowerCase();
      if (_skip.contains(id)) continue;
      BluetoothCharacteristic? n, w;
      for (final c in s.characteristics) {
        final p = c.properties;
        if (n == null && (p.notify || p.indicate)) n = c;
        if (w == null && (p.write || p.writeWithoutResponse)) w = c;
      }
      if (n != null && w != null) {
        rx = n;
        tx = w;
        break;
      }
    }
    if (rx == null || tx == null) {
      await device.disconnect();
      throw Exception('Не знайдено сервіс ELM327 на цьому BLE-пристрої');
    }
    final link = BleLink._(device, rx, tx);
    await rx.setNotifyValue(true);
    link._sub = rx.onValueReceived.listen((v) => link._ctrl.add(Uint8List.fromList(v)));
    link._state = device.connectionState.listen((st) {
      if (st == BluetoothConnectionState.disconnected && !link._ctrl.isClosed) {
        link._ctrl.addError(Exception('Adapter disconnected'));
      }
    });
    return link;
  }

  @override
  Stream<Uint8List> get input => _ctrl.stream;

  @override
  Future<void> write(Uint8List data) async {
    final noResp = tx.properties.writeWithoutResponse && !tx.properties.write;
    // keep chunks within the smallest BLE MTU payload
    const chunk = 20;
    for (var i = 0; i < data.length; i += chunk) {
      final end = i + chunk < data.length ? i + chunk : data.length;
      await tx.write(data.sublist(i, end), withoutResponse: noResp);
    }
  }

  @override
  Future<void> close() async {
    await _sub?.cancel();
    await _state?.cancel();
    try {
      await device.disconnect();
    } catch (_) {}
    await _ctrl.close();
  }
}

// ---------------------------------------------------------------------------
// Local TCP bridge: pyren connects to 127.0.0.1:<port> exactly like to a WiFi
// ELM327, and every byte is forwarded to/from the real adapter link.
// ---------------------------------------------------------------------------
class TcpBridge {
  final AdapterLink link;
  ServerSocket? _server;
  Socket? _client;
  StreamSubscription? _fromAdapter;
  void Function(Object error)? onError;

  TcpBridge(this.link, {this.onError});

  int get port => _server!.port;

  Future<int> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _fromAdapter = link.input.listen(
      (d) => _client?.add(d),
      onError: (e) => onError?.call(e),
    );
    _server!.listen((c) {
      _client?.destroy();
      _client = c;
      c.setOption(SocketOption.tcpNoDelay, true);
      c.listen(
        (d) => link.write(Uint8List.fromList(d)).catchError((e) => onError?.call(e)),
        onDone: () {
          if (_client == c) _client = null;
        },
        onError: (_) {},
      );
    });
    return port;
  }

  Future<void> stop() async {
    await _fromAdapter?.cancel();
    _client?.destroy();
    await _server?.close();
    await link.close();
  }
}
