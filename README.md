# pyren-mobile

Cross-platform (iOS + Android) app for **pyren** — Renault diagnostics through an ELM327 adapter.

* `core/` — pyren diagnostic core, ported from Python 2 to Python 3
  (origin: [emtee40/pyren-OBD2](https://github.com/emtee40/pyren-OBD2)).
* `app/` — Flutter app (Android + iOS). Embeds Python 3 via `serious_python` and runs `core/main.py`.
* `tools/fake_elm.py` — tiny ELM327 emulator over TCP for testing without a car.

## Adapters

| Adapter type | Android | iOS |
|---|---|---|
| Bluetooth Classic (SPP), e.g. Vgate iCar2 BT 3.0 | yes | **no** (Apple blocks SPP without MFi) |
| Bluetooth LE (4.0+), e.g. Vgate iCar Pro BLE, vLinker MC+ BLE | yes | yes |
| WiFi (192.168.0.10:35000) | yes | yes |

## How it works

```
Flutter UI  ── JSON lines over 127.0.0.1:8765 ──>  core/pyren_server.py  (pyren in a thread)
                                                        │  pyren menus / input() / prints / key polling
                                                        │  are turned into events by core/mod_ui.py
pyren ELM layer ── TCP 127.0.0.1:<port> ──> Flutter TcpBridge ──> BLE / Bluetooth SPP adapter
                └─ or directly ──> WiFi adapter (192.168.0.10:35000)
```

## Builds

GitHub Actions (`.github/workflows/build.yml`) builds on every push:

* **pyren-android-apk** — install on the phone (allow installs from unknown sources).
* **pyren-ios-unsigned-ipa** — needs signing: install with Sideloadly / AltStore using your Apple ID,
  or build from Xcode on a Mac.

Local build:

```
cd app
export SERIOUS_PYTHON_VERSION=3.13 SERIOUS_PYTHON_APP=$PWD/build/sp_app SERIOUS_PYTHON_SITE_PACKAGES=$PWD/build/sp_site
flutter pub get
dart run serious_python:main package ../core -p Android --skip-site-packages --compile-app --cleanup-app
flutter build apk --release
```

## Databases

The app does **not** ship CLIP / DDT2000 databases. Import your own `pyrendata*.zip`
and/or `DDT2000data*.zip` from within the app.

## Running the core on a desktop (Python 3)

```
python3 tools/fake_elm.py 35000 &
cd core
python3 pyren.py -p 127.0.0.1:35000
```

## Licences

* pyren core: from emtee40/pyren-OBD2 (no explicit licence in the source repository; personal use).
* flutter_blue_plus is used under its non-profit/personal licence. Commercial distribution needs a licence from its author.
