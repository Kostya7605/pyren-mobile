#!/usr/bin/env python3
"""Minimal ELM327 emulator over TCP for testing pyren-mobile without a car.

Answers AT commands with OK, ATI/ATZ with a version string, and a few
UDS/KWP requests with canned responses. Unknown requests -> NO DATA.
Usage: python3 fake_elm.py [port]
"""
import socket
import sys
import threading

CANNED = {
    '0100': '41 00 BE 3F B8 13',
    '1003': '50 03 00 32 01 F4',
    '10C0': '50 C0',
    '2180': '61 80 82 00 23 69 14 33 44 30 30 30 31 32 33 34 35 36 37 38 30 31',
    '3E01': '7E 01',
    '1902AF': '59 02 FF',
    '17FF00': '57 00',
}


def isotp_frames(rsp):
    """Split a response into raw ISO-TP frames (as ELM prints them with CAF0)."""
    data = rsp.replace(' ', '')
    n = len(data) // 2
    if n <= 7:
        return ['%02X' % n + data.ljust(14, '5')[:14]]
    frames = ['1%03X' % n + data[:12]]
    data = data[12:]
    i = 1
    while data:
        frames.append('2%X' % (i % 16) + data[:14].ljust(14, '5'))
        data = data[14:]
        i += 1
    return frames


def handle(conn):
    buf = ''
    echo = True
    caf = True
    while True:
        data = conn.recv(256)
        if not data:
            break
        buf += data.decode('latin-1')
        while '\r' in buf:
            line, buf = buf.split('\r', 1)
            cmd = line.strip().upper().replace(' ', '')
            out = line + '\r' if echo else ''
            if cmd == '':
                out += '\r>'
            elif cmd in ('ATZ', 'ATWS', 'ATI'):
                out += '\rELM327 v1.5\r\r>'
            elif cmd == 'ATE0':
                echo = False
                out += 'OK\r\r>'
            elif cmd.startswith('ST'):
                out += '?\r\r>'  # not an STN/OBDLink chip
            elif cmd in ('ATCAF0', 'ATCAF1'):
                caf = cmd == 'ATCAF1'
                out += 'OK\r\r>'
            elif cmd.startswith('AT'):
                if cmd == 'ATRV':
                    out += '12.6V\r\r>'
                elif cmd == 'ATDP':
                    out += 'ISO 15765-4 (CAN 11/500)\r\r>'
                else:
                    out += 'OK\r\r>'
            elif not caf and cmd[:1] == '0':
                req = cmd[2:2 + 2 * int(cmd[1], 16)]
                if req in CANNED:
                    out += '\r'.join(isotp_frames(CANNED[req])) + '\r\r>'
                else:
                    out += 'NO DATA\r\r>'
            elif cmd in CANNED:
                out += CANNED[cmd] + '\r\r>'
            else:
                out += 'NO DATA\r\r>'
            conn.sendall(out.encode('latin-1'))
    conn.close()


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 35000
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(('127.0.0.1', port))
    srv.listen(1)
    print('fake ELM327 on 127.0.0.1:%d' % port)
    while True:
        c, _ = srv.accept()
        threading.Thread(target=handle, args=(c,), daemon=True).start()


if __name__ == '__main__':
    main()
