"""A computer on the test tailnet: conterm-x's cx-tailnet, signed in, and its
callers handed to a cxd that listens on this computer.
tailnet-peer.py <cx-tailnet> <dir> <hostname> <control url> <port of cxd, or 0>"""
import json, os, socket, subprocess, sys, threading, time

tool, dir, name, control, port = sys.argv[1:]
os.makedirs(dir, 0o700, exist_ok=True)
take, sock = dir + "/deliver", dir + "/s"

def copy(a, b):
    try:
        while d := a.recv(65536): b.sendall(d)
        b.shutdown(socket.SHUT_WR)
    except OSError:
        for s in (a, b):
            try: s.shutdown(socket.SHUT_RDWR)
            except OSError: pass

def caller(c):
    while c.recv(1) not in (b"\n", b""): pass
    far = socket.create_connection(("127.0.0.1", int(port)))
    ts = [threading.Thread(target=copy, args=p, daemon=True) for p in ((c, far), (far, c))]
    for t in ts: t.start()
    for t in ts: t.join()
    c.close(); far.close()

def ask(q):
    s = socket.socket(socket.AF_UNIX); s.connect(sock)
    s.sendall(json.dumps(q).encode() + b"\n")
    return json.loads(s.makefile().readline())

if os.path.exists(take): os.unlink(take)
l = socket.socket(socket.AF_UNIX); l.bind(take); l.listen(16)
node = subprocess.Popen([tool, "--dir", dir + "/state", "--socket", sock, "--hostname", name, "--control-url", control, "--deliver", take], stdin=subprocess.PIPE)
for _ in range(100):
    try: st = ask({"op": "status"}); break
    except OSError: time.sleep(.1)
if st["state"] == "off": ask({"op": "login"})
shown = ""
while (st := ask({"op": "status"}))["state"] != "running":
    if st["loginURL"] != shown:
        shown = st["loginURL"]
        with open(dir + "/login", "w") as f: f.write(shown + "\n")
    time.sleep(.2)
if port != "0": print(name, ask({"op": "listen", "on": True}), flush=True)
open(dir + "/up", "w").close()
while True: threading.Thread(target=caller, args=(l.accept()[0],), daemon=True).start()
