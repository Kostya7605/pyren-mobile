"""Entry point used by the mobile app (serious_python runs main.py).

The current directory is a writable per-app data folder. Startup problems are
written to pyren_startup.log there, so the app can show them to the user.
"""
import os
import sys
import time
import traceback

# The app passes an absolute log path; fall back to the current directory
LOG = os.environ.get('PYREN_LOG') or os.path.join(os.getcwd(), 'pyren_startup.log')
try:
    os.chdir(os.path.dirname(os.path.abspath(LOG)))
except Exception:
    pass


def _log(msg):
    try:
        with open(LOG, 'a', encoding='utf-8') as f:
            f.write(time.strftime('%Y-%m-%d %H:%M:%S ') + msg + '\n')
    except Exception:
        pass


# Embedded interpreters may start without usable std streams
class _Null(object):
    encoding = 'utf-8'

    def write(self, s):
        return len(s)

    def flush(self):
        pass

    def isatty(self):
        return False


for _name in ('stdout', 'stderr'):
    if getattr(sys, _name, None) is None:
        setattr(sys, _name, _Null())
    if getattr(sys, '__%s__' % _name, None) is None:
        setattr(sys, '__%s__' % _name, getattr(sys, _name))

try:
    _here = globals().get('__file__') or (sys.argv[0] if getattr(sys, 'argv', None) else '')
    if _here:
        sys.path.insert(0, os.path.dirname(os.path.abspath(_here)))
    if not getattr(sys, 'argv', None):
        sys.argv = ['main.py']
    _log('main.py: python %s, cwd %s' % (sys.version.split()[0], os.getcwd()))
    import pyren_server  # noqa: E402
    pyren_server.main()
except BaseException:
    _log(traceback.format_exc())
    raise
