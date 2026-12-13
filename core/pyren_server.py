#!/usr/bin/env python3
"""
pyren-mobile backend: runs pyren and talks to the app over a local socket.

Protocol: one JSON object per line, UTF-8, over TCP on 127.0.0.1.

App -> core
  {"cmd": "run", "args": ["-p", "127.0.0.1:35000", "-L", "RU"],
   "workdir": "/path/with/databases"}     start pyren with these arguments
  {"cmd": "choice", "key": "3"}            answer to a "menu" event
  {"cmd": "input", "text": "..."}          answer to a "prompt" event
  {"cmd": "key", "key": "q"}               key press on a live data screen
  {"cmd": "stop"}                          stop pyren
  {"cmd": "ping"}

Core -> app
  {"ev": "hello", "version": ...}
  {"ev": "out", "text": "..."}             printed text
  {"ev": "clear"}                          screen cleared
  {"ev": "menu", "title": ..., "header": ..., "long": bool,
   "items": [{"key": "1", "label": "..."}, ...]}
  {"ev": "prompt", "text": "..."}
  {"ev": "keys", "on": bool}               live data screen started/ended
  {"ev": "exit", "code": int, "error": "traceback or empty"}
  {"ev": "pong"}

Environment: PYREN_UI_PORT (default 8765).
"""

import json
import os
import socket
import sys
import threading
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import mod_ui  # noqa: E402

VERSION = '0.1.0'


class Session(object):

    def __init__(self, conn):
        self.conn = conn
        self.wlock = threading.Lock()
        self.bridge = None
        self.thread = None

    def send(self, ev):
        data = (json.dumps(ev, ensure_ascii=False) + '\n').encode('utf-8')
        with self.wlock:
            try:
                self.conn.sendall(data)
            except OSError:
                pass

    # ------------------------------------------------------------------
    def _run_pyren(self, args, workdir):
        code = 0
        err = ''
        try:
            if workdir:
                os.makedirs(workdir, exist_ok=True)
                os.environ['PYREN_WORKDIR'] = workdir
            sys.argv = ['pyren.py'] + list(args)
            if 'pyren' in sys.modules:
                pyren = sys.modules['pyren']
                if workdir:
                    os.chdir(workdir)
            else:
                import pyren  # noqa: F401  (module import chdirs to workdir)
            pyren.main()
        except mod_ui.StopPyren:
            code = 0
        except SystemExit as e:
            code = e.code if isinstance(e.code, int) else (0 if e.code is None else 1)
            if e.code not in (None, 0) and not isinstance(e.code, int):
                err = str(e.code)
        except BaseException:
            code = 1
            err = traceback.format_exc()
        finally:
            try:
                self.bridge.stdout.flush()
            except Exception:
                pass
            mod_ui.uninstall()
            self.send({'ev': 'exit', 'code': code, 'error': err})

    def start(self, args, workdir):
        if self.thread and self.thread.is_alive():
            self.send({'ev': 'out', 'text': 'pyren is already running\n'})
            return
        self.bridge = mod_ui.Bridge(self.send)
        mod_ui.install(self.bridge)
        self.thread = threading.Thread(target=self._run_pyren,
                                       args=(args, workdir), daemon=True)
        self.thread.start()

    def handle(self, msg):
        cmd = msg.get('cmd')
        if cmd == 'ping':
            self.send({'ev': 'pong'})
        elif cmd == 'run':
            self.start(msg.get('args', []), msg.get('workdir'))
        elif cmd == 'choice' and self.bridge:
            self.bridge.reply(str(msg.get('key', '')))
        elif cmd == 'input' and self.bridge:
            self.bridge.reply(str(msg.get('text', '')))
        elif cmd == 'key' and self.bridge:
            self.bridge.key(str(msg.get('key', '')))
        elif cmd == 'stop' and self.bridge:
            self.bridge.stop()

    def serve(self):
        self.send({'ev': 'hello', 'version': VERSION})
        buf = b''
        while True:
            try:
                data = self.conn.recv(4096)
            except OSError:
                break
            if not data:
                break
            buf += data
            while b'\n' in buf:
                line, buf = buf.split(b'\n', 1)
                if not line.strip():
                    continue
                try:
                    msg = json.loads(line.decode('utf-8'))
                except ValueError:
                    continue
                self.handle(msg)
        if self.bridge:
            self.bridge.stop()


def main():
    port = int(os.environ.get('PYREN_UI_PORT', '8765'))
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(('127.0.0.1', port))
    srv.listen(1)
    # On Android/iOS sys.stderr may be None: never let logging kill the server
    try:
        sys.__stderr__.write('pyren_server listening on 127.0.0.1:%d\n' % port)
    except Exception:
        pass
    while True:
        conn, _ = srv.accept()
        conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        Session(conn).serve()
        conn.close()


if __name__ == '__main__':
    main()
