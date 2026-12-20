"""
UI bridge for pyren-mobile.

pyren is a console program: it prints screens, asks for menu choices with
input() and polls the keyboard while showing live data. When a UI bridge is
installed (see install()), all of that is turned into structured events for
the mobile app instead of terminal I/O:

  menu    - a list of choices (mod_utils.Choice / ChoiceLong / ChoiceFromDict)
  prompt  - free text input (builtins.input)
  out     - text printed by pyren
  clear   - the screen was cleared (start of a new page/refresh)
  keys    - pyren is polling the keyboard (live data screen); the app shows
            a key bar and sends keys back

Without a bridge everything works exactly as in the console version.
"""

import builtins
import queue
import sys
import threading

import mod_globals

_bridge = None


class StopPyren(SystemExit):
    """Raised inside the pyren thread when the app asks to stop."""


def active():
    return _bridge is not None


def bridge():
    return _bridge


class _UIStream(object):
    """sys.stdout replacement that forwards text to the app in batches."""

    encoding = 'utf-8'

    def __init__(self, br):
        self._br = br
        self._buf = []
        self._lock = threading.Lock()

    def write(self, s):
        if not s:
            return 0
        if isinstance(s, bytes):
            s = s.decode('utf-8', errors='replace')
        if '\x00' in s:  # empty CSTRING values from ECUs
            s = s.replace('\x00', '')
        # ANSI clear-screen sequences produced by pyren
        if '\x1b[2J' in s:
            before, _, after = s.partition('\x1b[2J')
            self.write(before)
            self.flush()
            self._br.emit({'ev': 'clear'})
            return self.write(after.replace('\x1b[;H', ''))
        s = s.replace('\x1b[;H', '')
        with self._lock:
            self._buf.append(s)
            big = sum(len(x) for x in self._buf) > 4096
        if big or '\n' in s:
            self.flush()
        return len(s)

    def flush(self):
        with self._lock:
            if not self._buf:
                return
            text = ''.join(self._buf)
            self._buf = []
        self._br.emit({'ev': 'out', 'text': text})

    def isatty(self):
        return False

    def fileno(self):
        raise OSError('UI stream has no file descriptor')


class Bridge(object):
    """Connects pyren (running in its own thread) with an event sink.

    `send` is a callable that receives event dicts (it is called from the
    pyren thread). Replies from the app are fed with `reply()`.
    """

    def __init__(self, send):
        self._send = send
        self._replies = queue.Queue()
        self._keys = queue.Queue()
        self._stop = threading.Event()
        self.stdout = _UIStream(self)
        self._in_keys_mode = False

    # ---- app -> pyren -------------------------------------------------
    def reply(self, value):
        self._replies.put(value)

    def key(self, k):
        self._keys.put(k)

    def stop(self):
        self._stop.set()
        self._replies.put(None)
        self._keys.put(None)

    @property
    def stopped(self):
        return self._stop.is_set()

    # ---- pyren -> app -------------------------------------------------
    def emit(self, ev):
        if ev.get('ev') != 'out':
            self.stdout.flush()
        self._send(ev)

    def _check_stop(self):
        if self._stop.is_set():
            raise StopPyren(0)

    def _wait_reply(self):
        self.stdout.flush()
        while True:
            self._check_stop()
            try:
                v = self._replies.get(timeout=0.5)
            except queue.Empty:
                continue
            self._check_stop()
            return v

    def _leave_keys_mode(self):
        if self._in_keys_mode:
            self._in_keys_mode = False
            self.emit({'ev': 'keys', 'on': False})

    def menu(self, items, question, header='', long_list=False):
        """items: list of (key, label). Returns the chosen key."""
        self._leave_keys_mode()
        keys = [k for k, _ in items]
        self.emit({'ev': 'menu', 'title': question, 'header': header,
                   'long': long_list,
                   'items': [{'key': k, 'label': l} for k, l in items]})
        while True:
            v = self._wait_reply()
            v = '' if v is None else str(v)
            if v == 'q':
                v = 'Q'
            if v in keys:
                return v

    def prompt(self, text=''):
        self._leave_keys_mode()
        self.emit({'ev': 'prompt', 'text': str(text)})
        v = self._wait_reply()
        return '' if v is None else str(v)

    def kbhit(self):
        self._check_stop()
        if not self._in_keys_mode:
            self._in_keys_mode = True
            self.emit({'ev': 'keys', 'on': True})
        self.stdout.flush()
        return not self._keys.empty()

    def getch(self):
        while True:
            self._check_stop()
            try:
                k = self._keys.get(timeout=0.5)
            except queue.Empty:
                continue
            self._check_stop()
            if k:
                return k[0]


def _ui_input(prompt=''):
    return _bridge.prompt(prompt)


_orig = {}


def install(br):
    """Route pyren's terminal I/O through `br` (a Bridge)."""
    global _bridge
    _bridge = br
    _orig['input'] = builtins.input
    _orig['stdout'] = sys.stdout
    _orig['stderr'] = sys.stderr
    builtins.input = _ui_input
    sys.stdout = br.stdout
    sys.stderr = br.stdout  # e.g. argparse errors for wrong extra options
    if not mod_globals.os:
        mod_globals.os = 'mobile'


def uninstall():
    global _bridge
    if _bridge is None:
        return
    try:
        _bridge.stdout.flush()
    except Exception:
        pass
    builtins.input = _orig.get('input', builtins.input)
    sys.stdout = _orig.get('stdout', sys.__stdout__)
    sys.stderr = _orig.get('stderr', sys.__stderr__)
    _bridge = None
