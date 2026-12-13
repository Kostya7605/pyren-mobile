"""Tests for the UI bridge and the JSON socket protocol (no car, no DB)."""
import json
import os
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORE = os.path.join(ROOT, 'core')
sys.path.insert(0, CORE)

import mod_ui  # noqa: E402
import mod_utils  # noqa: E402


class BridgeTest(unittest.TestCase):

    def setUp(self):
        self.events = []
        self.br = mod_ui.Bridge(self.events.append)
        mod_ui.install(self.br)

    def tearDown(self):
        mod_ui.uninstall()

    def test_choice_menu(self):
        threading.Timer(0.1, lambda: self.br.reply('2')).start()
        res = mod_utils.Choice(['first', 'second', '<Up>'], 'Choose :')
        self.assertEqual(res, ['second', '2'])
        menu = [e for e in self.events if e['ev'] == 'menu'][0]
        self.assertEqual([i['key'] for i in menu['items']], ['1', '2', 'Q'])

    def test_choice_from_dict(self):
        threading.Timer(0.1, lambda: self.br.reply('1')).start()
        res = mod_utils.ChoiceFromDict({'B': 'bee', 'A': 'ay'}, 'Pick')
        self.assertEqual(res, ['A', '1'])

    def test_input_print_clear(self):
        threading.Timer(0.1, lambda: self.br.reply('hello')).start()
        print('line one')
        mod_utils.clearScreen()
        v = input('Enter:')
        self.assertEqual(v, 'hello')
        kinds = [e['ev'] for e in self.events]
        self.assertEqual(kinds, ['out', 'clear', 'prompt'])

    def test_kbhit(self):
        kb = mod_utils.KBHit()
        self.assertFalse(kb.kbhit())
        self.br.key('q')
        self.assertTrue(kb.kbhit())
        self.assertEqual(kb.getch(), 'q')

    def test_stop(self):
        threading.Timer(0.1, self.br.stop).start()
        with self.assertRaises(SystemExit):
            input('wait')


class ServerTest(unittest.TestCase):

    def test_run_without_db(self):
        port = 18765
        env = dict(os.environ, PYREN_UI_PORT=str(port))
        p = subprocess.Popen([sys.executable, os.path.join(CORE, 'pyren_server.py')],
                             env=env, stderr=subprocess.PIPE)
        try:
            for _ in range(50):
                try:
                    s = socket.create_connection(('127.0.0.1', port))
                    break
                except OSError:
                    time.sleep(0.1)
            f = s.makefile('rb')
            self.assertEqual(json.loads(f.readline())['ev'], 'hello')
            wd = tempfile.mkdtemp()
            s.sendall((json.dumps({'cmd': 'run', 'workdir': wd,
                                   'args': ['-p', '127.0.0.1:1']}) + '\n').encode())
            text = ''
            while True:
                ev = json.loads(f.readline())
                if ev['ev'] == 'out':
                    text += ev['text']
                if ev['ev'] == 'exit':
                    break
            self.assertIn('DB not found', text)
            self.assertTrue(os.path.isdir(os.path.join(wd, 'cache')))
        finally:
            p.kill()


if __name__ == '__main__':
    unittest.main()
