'''Loopback-only Windows routing probe. Pass HiddifyCore.exe and the matrix test log.'''
import ipaddress
import json
import os
from pathlib import Path
import secrets
import select
import shutil
import socket
import subprocess
import sys
import tempfile
import time

LOCAL = '127.0.0.1'


def take(conn, n):
    buf = b''
    while len(buf) < n:
        part = conn.recv(n - len(buf))
        if not part:
            raise EOFError
        buf += part
    return buf


def target(host, port):
    try:
        ip = ipaddress.ip_address(host)
        address = (b'\1' if ip.version == 4 else b'\4') + ip.packed
    except ValueError:
        address = bytes([3, len(host)]) + host.encode('ascii')
    return address + port.to_bytes(2, 'big')


def bind(udp=False):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM if udp else socket.SOCK_STREAM)
    sock.bind((LOCAL, 0))
    if not udp:
        sock.listen()
    sock.settimeout(2)
    return sock


def client(port, proto, host, uid, pwd):
    with socket.create_connection((LOCAL, int(port)), timeout=2) as c:
        c.sendall(b'\5\1\2')
        assert take(c, 2) == b'\5\2'
        c.sendall(b'\1' + bytes([len(uid)]) + uid.encode() + bytes([len(pwd)]) + pwd.encode())
        assert take(c, 2) == b'\1\0'
        dest = target(host, 443)
        if proto == 'tcp':
            c.sendall(b'\5\1\0' + dest + b'probe')
            c.recv(64)
        else:
            with bind(True) as u:
                c.sendall(b'\5\3\0' + target(*u.getsockname()))
                assert take(c, 4) == b'\5\0\0\1'
                ip = socket.inet_ntoa(take(c, 4))
                assert ip == LOCAL
                u.sendto(b'\0\0\0' + dest + b'probe', (ip, int.from_bytes(take(c, 2), 'big')))
                c.recv(1)


def observe(sock, proto, host):
    with sock.accept()[0] as c:
        c.settimeout(2)
        assert take(c, 1) == b'\5'
        assert 0 in take(c, take(c, 1)[0])
        c.sendall(b'\5\0')
        assert take(c, 3) == (b'\5\1\0' if proto == 'tcp' else b'\5\3\0')
        kind = take(c, 1)[0]
        size = take(c, 1)[0] if kind == 3 else {1: 4, 4: 16}[kind]
        address = take(c, size + 2)
        dest = target(host, 443)
        with bind(True) as udp:
            c.sendall(b'\5\0\0' + target(*udp.getsockname()))
            if proto == 'tcp':
                assert address == dest[-len(address):]
                assert take(c, 5) == b'probe'
            else:
                assert udp.recv(512) == b'\0\0\0' + dest + b'probe'


def generate(cli, folder, wire):
    settings = {'route-rule': wire, 'direct-dns-address': LOCAL, 'remote-dns-address': LOCAL, 'ipv6-mode': 'prefer_ipv4'}
    source = {'outbounds': [{'type': 'socks', 'tag': 'test', 'server': '192.0.2.10', 'server_port': 12345}]}
    for name, value in [('settings', settings), ('source', source)]:
        (folder / (name + '.json')).write_text(json.dumps(value))
    subprocess.run([cli, 'build', '-c', 'source.json', '-d', 'settings.json', '-o', 'built.json'],
                   cwd=folder, check=True, stdout=subprocess.PIPE, timeout=10)
    rules = json.loads((folder / 'built.json').read_text(encoding='utf8'))['route']['rules']
    return rules[-len(wire['rules']):]


def run(cli, folder, wire, rows):
    rules = generate(cli, folder, wire)
    listeners = {}
    outbounds = []

    def sink(name):
        s = bind()
        listeners[s] = name
        tag = 'sink' + str(len(listeners))
        outbounds.append(dict(type='socks', tag=tag, server=LOCAL, server_port=s.getsockname()[1]))
        return tag

    for rule, src in zip(rules, wire['rules'], strict=True):
        expected = {k: v[0] if isinstance(v, list) else v for k, v in src.items()
                    if k in ('domain_suffix', 'domain_regex', 'process_name', 'network')}
        assert {k: v for k, v in rule.items() if k not in ('action', 'outbound')} == expected, rule
        if src['outbound'] == 'block':
            assert rule['action'] == 'reject'
        else:
            assert rule['outbound'].split()[0] == {'direct': 'direct', 'proxy': 'select'}[src['outbound']]
            rule['outbound'] = sink(src['name'])
    with bind() as tmp:
        port = tmp.getsockname()[1]
    pwd = secrets.token_hex(16)
    inbound = dict(type='socks', listen=LOCAL, listen_port=port, users=[dict(username='probe', password=pwd)])
    config = dict(log=dict(level='debug', output='trace.log'), inbounds=[inbound],
                  route=dict(rules=rules, final=sink('default'), find_process=True), outbounds=outbounds)
    (folder / 'isolated.json').write_text(json.dumps(config))
    trace = folder / 'trace.log'
    proc = subprocess.Popen([cli, '--disable-color', 'srun', '-c', 'isolated.json'], cwd=folder)
    try:
        for _ in range(100):
            if proc.poll() is not None:
                raise RuntimeError('core exited')
            if trace.exists() and 'started' in trace.read_text(encoding='utf8'):
                break
            time.sleep(.04)
        # Hiddify probes every outbound once on startup. Reject these local handshakes.
        until = time.monotonic() + 3
        while time.monotonic() < until:
            pending = select.select(list(listeners), [], [], .25)[0]
            if not pending:
                continue
            for sock in pending:
                sock.accept()[0].close()
        for mode, proto, host, app, expected, _, outbound, _ in rows:
            before = trace.stat().st_size
            assert app in ('chosen.exe', 'other.exe')
            env = dict(os.environ, PYTHONHOME=sys.base_prefix, PATH=sys.base_prefix + ';' + os.environ['PATH'])
            args = [folder / app, '-S', Path(__file__).resolve(), 'client', str(port), proto, host, 'probe', pwd]
            child = subprocess.Popen(args, cwd=folder, env=env, stderr=subprocess.PIPE)
            try:
                ready = select.select(list(listeners), [], [], .45 if expected == 'filter' else 2)[0]
                actual = 'unobserved'
                if ready:
                    assert len(ready) == 1
                    observe(ready[0], proto, host)
                    actual = listeners[ready[0]]
                time.sleep(.05)
                log = trace.read_bytes()[before:].decode()
                if not ready and 'reject' in log and 'blocked.example.org' in log:
                    actual = 'filter'
                if actual != 'default' and actual != 'unobserved':
                    index = next(i for i, rule in enumerate(wire['rules']) if rule['name'] == actual)
                    assert f'router: match[{index}]' in log, (proto, host, actual)
                if app == 'chosen.exe':
                    assert 'chosen.exe' in log, (proto, host, 'process not observed')
                if actual != expected:
                    raise AssertionError((expected, actual))
                print('|'.join([mode, proto, host, app, expected, actual, outbound]), flush=True)
            finally:
                if child.poll() is None:
                    child.terminate()
                child.communicate(timeout=3)
    finally:
        if proc.poll() is None:
            proc.terminate()
        proc.wait(timeout=5)
        for sock in listeners:
            sock.close()


def main():
    cli = Path(sys.argv[1]).resolve()
    lines = Path(sys.argv[2]).read_text(encoding='utf8').splitlines()
    rows = [line.split('|')[1:] for line in lines if line.startswith('MATRIX|')]
    assert len(rows) == len({tuple(row[:4]) for row in rows}) == 24
    assert {row[0] for row in rows} == {'selected', 'except'}
    for mode in ('selected', 'except'):
        wire = json.loads(next(l.split('|')[2] for l in lines if l.startswith('WIRE|' + mode + '|')))
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            for name in ('chosen.exe', 'other.exe'):
                shutil.copyfile(sys.executable, folder / name)
            run(cli, folder, wire, [row for row in rows if row[0] == mode])


if __name__ == '__main__':
    if not __debug__:
        raise SystemExit('Run without -O so validation checks remain enabled.')
    if sys.argv[1] == 'client':
        client(*sys.argv[2:])
    else:
        main()
