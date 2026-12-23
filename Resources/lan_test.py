"""WalkFi LAN test. Control over SSH, fixed-size random memory buffers over Wi-Fi."""
import os
import signal
import sys
import time
import socket
import selectors
import subprocess
import shlex
import json
import ipaddress
import re
import contextlib

HOST = ""
ALIAS = ""
# The receiver times first to last payload, including any queue draining at the end.
SHARED = r'''
import os, socket, sys, time, selectors, contextlib, secrets
def exact(s, n):
    b = bytearray()
    while len(b) < n:
        part = s.recv(n-len(b))
        if not part:
            raise EOFError("stream closed")
        b.extend(part)
    return bytes(b)

def transfer(sockets, send, duration):
    block = os.urandom(128*1024) if send else bytearray(128*1024)
    count = 0
    clock = time.monotonic
    with selectors.DefaultSelector() as poll:
        for s in sockets:
            s.setblocking(False)
            poll.register(s, selectors.EVENT_WRITE if send else selectors.EVENT_READ)
        start = clock()
        end = start + duration
        first = last = None
        while poll.get_map():
            left = end-clock()
            if send and left <= 0:
                for s in sockets:
                    s.shutdown(socket.SHUT_WR)
                break
            if left < -6:
                raise TimeoutError("data stalled")
            for key, _ in poll.select(min(0.2,left) if send else 0.2):
                s = key.fileobj
                try:
                    n = s.send(block) if send else s.recv_into(block)
                except BlockingIOError:
                    continue
                if n:
                    count += n
                    last = clock()
                    if first is None:
                        first = last
                elif not send:
                    poll.unregister(s)
                else:
                    raise EOFError("write closed")
    if not count or (not send and last <= first):
        raise ValueError("empty stream")
    return count, (clock()-start if send else last-first)
'''
# Open the data streams once, before the idle test. Reuse them in the other
# direction after the server half-closes its sending side.
SERVER = SHARED + r'''
peer, _, host, _ = os.environ["SSH_CONNECTION"].split()
if host != sys.argv[1] or peer != sys.argv[2]:
    raise ValueError("unexpected SSH endpoints")
print("READY",peer,flush=True)
streams, seconds = map(int,sys.stdin.readline().split())
if streams not in (1,4) or not 1 <= seconds <= 15:
    raise ValueError("invalid test")
with contextlib.ExitStack() as scope:
    connections = []
    token = secrets.token_bytes(24)
    with socket.socket() as listener:
        listener.bind((host,0))
        listener.listen(8)
        listener.settimeout(6)
        print("PORT",listener.getsockname()[1],token.hex(),flush=True)
        while len(connections)<streams:
            s, addr = listener.accept()
            scope.enter_context(s)
            if addr[0] != peer:
                s.close()
                continue
            s.settimeout(3)
            if not secrets.compare_digest(exact(s,len(token)),token):
                raise ValueError("bad peer")
            s.sendall(b"Y")
            connections.append(s)
    print("GO",flush=True)
    for mode in ("down","up"):
        if sys.stdin.readline().strip()!=mode:
            break
        print("START",mode,flush=True)
        n, dt = transfer(connections, mode=="down", seconds)
        print("END",n,dt,flush=True)
'''

# Fallback: run the payload over existing SSH sessions. No TCP listener
# or forwarding is used. Binary frames keep control data out of the byte count.
PIPE_CODE = r'''
import os, sys, time, struct
FRAME = 65536
def writeall(out, data):
    view = memoryview(data)
    while view:
        n = out.write(view)
        if not n:
            raise BrokenPipeError("stream closed")
        view = view[n:]

def readall(inp, n):
    data = inp.read(n)
    if not data:
        raise EOFError("stream closed")
    while len(data)<n:
        chunk = inp.read(n-len(data))
        if not chunk:
            raise EOFError("incomplete frame")
        data += chunk
    return data

def pipe_send(out, seconds):
    packet = b"D" + os.urandom(FRAME)
    n = 0
    stop = time.monotonic()+seconds
    while time.monotonic()<stop:
        writeall(out,packet)
        n += FRAME
    writeall(out,b"E"+struct.pack("!Q",n))
    out.flush()
    return n

def pipe_recv(inp):
    n = 0
    first = None
    while True:
        tag = readall(inp,1)
        if tag == b"E":
            if struct.unpack("!Q",readall(inp,8))[0]!=n or not n:
                raise ValueError("incomplete payload")
            return n,last-first
        if tag!=b"D":
            raise ValueError("invalid frame")
        if first is None:
            first=time.monotonic()
        readall(inp,FRAME)
        last=time.monotonic()
        n+=FRAME
'''
PIPE_SERVER = PIPE_CODE + r'''
peer, _, host, _ = os.environ["SSH_CONNECTION"].split()
if host != sys.argv[1] or peer != sys.argv[2]:
    raise ValueError("unexpected SSH endpoints")
print("READY",peer,flush=True)
inp,out=sys.stdin.buffer,sys.stdout.buffer
seconds=readall(inp,1)[0]
if not 1<=seconds<=15:
    raise ValueError("invalid duration")
pipe_send(out,seconds)
count,elapsed=pipe_recv(inp)
writeall(out,struct.pack("!Qd",count,elapsed))
out.flush()
'''
exec(SHARED)
exec(PIPE_CODE)

from concurrent.futures import ThreadPoolExecutor

def emit(event, **kwargs):
    print(json.dumps(dict(event=event, **kwargs)), flush=True)

def read_control(p, expected, seconds):
    with selectors.DefaultSelector() as ready:
        ready.register(p.stdout, selectors.EVENT_READ)
        if not ready.select(seconds):
            raise TimeoutError("control "+expected)
    parts = p.stdout.readline(1024).decode("ascii").split()
    if not parts or parts[0]!=expected:
        raise RuntimeError("control "+expected)
    return parts[1:]

def reason(err):
    code=getattr(err,"errno",None)
    if code is not None:
        return "%s %s"%(type(err).__name__,code)
    return type(err).__name__

def close_process(child):
    try:
        child.stdin.close()
    except OSError:
        pass
    try:
        if child.poll() is None:
            child.terminate()
        child.wait(timeout=1)
    except subprocess.TimeoutExpired:
        child.kill()
        child.wait()
    finally:
        child.stdout.close()

def open_session(scope,ip,source):
    remote = "exec /usr/bin/timeout 80s /usr/bin/python3 -I -u -c " + shlex.quote(source) + " " + shlex.quote(HOST) + " " + shlex.quote(ip)
    ssh = ["/usr/bin/ssh","-4","-T","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes",
           "-o","ConnectTimeout=5","-o","ClearAllForwardings=yes","-o","ControlPath=none",
           "-o","Compression=no","-o","ForwardAgent=no","-o","ForwardX11=no","-o","ProxyCommand=none",
           "-o","PermitLocalCommand=no","-o","Hostname="+HOST,"-b",ip,"--",ALIAS,remote]
    p = subprocess.Popen(ssh,stdin=subprocess.PIPE,stdout=subprocess.PIPE,bufsize=0,stderr=subprocess.DEVNULL)
    scope.callback(close_process,p)
    return p

def verify(p,ip):
    if read_control(p,"READY",10) != [ip]:
        raise ValueError("unexpected Wi-Fi endpoint")

def result(mode,n,seconds,duration):
    if not n or not duration*0.7 <= seconds <= duration+6:
        raise ValueError("invalid duration")
    emit("result",direction=mode,bytes=n,seconds=seconds)

def connect_data(scope,ip,iface,streams,seconds,p):
    global step
    step = "PORT"
    p.stdin.write(("%d %d\n"%(streams,seconds)).encode("ascii"))
    port,token=read_control(p,"PORT",6)
    sockets=[]
    for i in range(streams):
        step = "CONNECT %d/%d"%(i+1,streams)
        s=scope.enter_context(socket.socket(socket.AF_INET,socket.SOCK_STREAM))
        s.settimeout(3)
        # Select only the Wi-Fi interface. Darwin chooses the source port and
        # address, which must match the authenticated SSH client before any data.
        s.setsockopt(socket.IPPROTO_IP,getattr(socket,"IP_BOUND_IF",25),socket.if_nametoindex(iface))
        s.connect((HOST,int(port)))
        if s.getsockname()[0]!=ip:
            raise ValueError("wrong Wi-Fi route")
        step = "VERIFY %d/%d"%(i+1,streams)
        s.sendall(bytes.fromhex(token))
        if exact(s,1)!=b"Y":
            raise ValueError("handshake error")
        sockets.append(s)
    read_control(p,"GO",5)
    return sockets

def direct(p,sockets,seconds):
    global step
    emit("ready",transport="TCP")
    for mode in ("down","up"):
        if sys.stdin.readline().strip()!=mode:
            return
        step="TCP down" if mode=="down" else "TCP up"
        p.stdin.write((mode+"\n").encode("ascii"))
        if read_control(p,"START",5)!=[mode]:
            raise RuntimeError("wrong direction")
        emit("started",direction=mode)
        n, dt = transfer(sockets, mode=="up", seconds)
        remote_count, remote_dt = read_control(p,"END",8)
        if n!=int(remote_count):
            raise ValueError("byte count mismatch")
        result(mode,n,dt if mode=="down" else float(remote_dt),seconds)

def pipe_test(ip,streams,seconds,why):
    global step
    step = "FALLBACK"
    emit("fallback",detail=why)
    with contextlib.ExitStack() as scope:
        children=[open_session(scope,ip,PIPE_SERVER) for _ in range(streams)]
        for p in children:
            verify(p,ip)
        emit("ready",transport="SSH")
        def upload(p):
            sent=pipe_send(p.stdin,seconds)
            received,dt=struct.unpack("!Qd",readall(p.stdout,16))
            if sent!=received:
                raise ValueError("byte count mismatch")
            return received,dt
        pool=ThreadPoolExecutor(max_workers=streams)
        try:
            for mode in ("down","up"):
                if sys.stdin.readline().strip()!=mode:
                    return
                step="SSH down" if mode=="down" else "SSH up"
                emit("started",direction=mode)
                if mode=="down":
                    for p in children:
                        writeall(p.stdin,bytes([seconds]))
                    values=list(pool.map(lambda p:pipe_recv(p.stdout),children,timeout=seconds+8))
                else:
                    values=list(pool.map(upload,children,timeout=seconds+8))
                result(mode,sum(n for n,dt in values),max(dt for n,dt in values),seconds)
        finally:
            pool.shutdown(wait=False)

step="SSH"
def run(iface,ip,streams,seconds,host,alias):
    global step, HOST, ALIAS
    networks = [ipaddress.ip_network(n) for n in ("10.0.0.0/8","172.16.0.0/12","192.168.0.0/16")]
    if not any(ipaddress.IPv4Address(ip) in lan and ipaddress.IPv4Address(host) in lan for lan in networks):
        raise ValueError("expected private LAN addresses")
    if len(alias)>160 or not re.fullmatch(r"[A-Za-z0-9_.][A-Za-z0-9_.-]*(?:@[A-Za-z0-9_.][A-Za-z0-9_.-]*)?",alias):
        raise ValueError("invalid SSH host")
    HOST, ALIAS = host, alias
    if ip==HOST or streams not in (1,4) or not 1<=seconds<=15:
        raise ValueError("invalid test")
    with contextlib.ExitStack() as scope:
        p=open_session(scope,ip,SERVER)
        verify(p,ip)
        try:
            sockets=connect_data(scope,ip,iface,streams,seconds,p)
        except (OSError,RuntimeError,EOFError) as e:
            why=step+" · "+reason(e)
        else:
            return direct(p,sockets,seconds)
    # Only fall back during preflight. Never change the path between directions.
    pipe_test(ip,streams,seconds,why)

if __name__=="__main__":
    def stop(*_):
        raise SystemExit(1)
    signal.signal(signal.SIGTERM,stop)
    try:
        run(sys.argv[1],sys.argv[2],int(sys.argv[3]),int(sys.argv[4]),sys.argv[5],sys.argv[6])
    except Exception as e:
        emit("error",kind=reason(e),detail=step)
        sys.exit(1)
