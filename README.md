# pyren-mobile

Cross-platform (iOS + Android) app for **pyren** — Renault diagnostics through an ELM327 adapter.

* `core/` — pyren diagnostic core, ported from Python 2 to Python 3
  (origin: [emtee40/pyren-OBD2](https://github.com/emtee40/pyren-OBD2)).
* `app/` — Flutter UI (coming next).
* `tools/fake_elm.py` — tiny ELM327 emulator over TCP for testing without a car.

## Adapters

| Adapter type | Android | iOS |
|---|---|---|
| Bluetooth Classic (SPP), e.g. Vgate iCar2 BT 3.0 | yes | **no** (Apple blocks SPP without MFi) |
| Bluetooth LE (4.0+), e.g. Vgate iCar Pro BLE, vLinker MC+ BLE | yes | yes |
| WiFi (192.168.0.10:35000) | yes | yes |

## Databases

The app does **not** ship CLIP / DDT2000 databases. Import your own `pyrendata*.zip`
and/or `DDT2000data*.zip` from within the app.

## Running the core on a desktop (Python 3)

```
python3 tools/fake_elm.py 35000 &
cd core
python3 pyren.py -p 127.0.0.1:35000
```
