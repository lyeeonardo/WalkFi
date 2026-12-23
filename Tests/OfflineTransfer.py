"""Exercise the two-end protocol locally without SSH, IP networking or disk traffic."""
import sys, os, socket, subprocess, shlex, io, json, contextlib, runpy, pathlib
from unittest.mock import patch

module = runpy.run_path(str(pathlib.Path(__file__).resolve().parents[1]/"Resources"/"lan_test.py"))
mac = "10.23.42.8"
server = "10.23.42.9"
pairs = [socket.socketpair() for _ in range(4)]
ends = [b.fileno() for a,b in pairs]
inputs = iter(a for a,b in pairs)
popen = subprocess.Popen

class LocalClient:
    def __init__(self,*args):
        self.s = next(inputs)
    def __getattr__(self,name):
        return getattr(self.s,name)
    def __enter__(self):
        return self
    def __exit__(self,*_):
        self.s.close()
    def setsockopt(self,*values):
        assert values[:2]==(socket.IPPROTO_IP,25)
    def getsockname(self): return mac,34567
    def connect(self,address):
        assert address==(server,31000)

def fake_ssh(argv, **kwargs):
    assert argv[-2]=="test-server" and argv[0]=="/usr/bin/ssh"
    source, host, client = shlex.split(argv[-1])[-3:]
    assert (host,client) == (server,mac)
    assert "Hostname="+server in argv and "StrictHostKeyChecking=yes" in argv and "BatchMode=yes" in argv
    assert source in (module["SERVER"],module["PIPE_SERVER"])
    # Replace the IP listener with inherited anonymous connected sockets.
    setup = """
import socket,os
os.environ['SSH_CONNECTION']='10.23.42.8 12345 10.23.42.9 22'
sock=socket.socket
fds=iter(%r)
class Fake:
    def __enter__(self):return self
    def __exit__(self,*_):pass
    def bind(self,address):assert address==("10.23.42.9",0)
    def listen(self,n):pass
    def settimeout(self,t):pass
    def getsockname(self):return '10.23.42.9',31000
    def accept(self):return sock(fileno=next(fds)),('10.23.42.8',10000)
socket.socket=Fake
""" % ends
    kwargs['stderr']=None
    return popen([sys.executable,"-I","-u","-c",setup+source,host,client],pass_fds=ends,**kwargs)

def check(fail):
    buf=io.StringIO()
    def fail_connect(*args):
        raise OSError(65,"No route to host")
    with patch.object(subprocess,"Popen",fake_ssh),patch.object(socket,"socket",fail_connect if fail else LocalClient),patch.object(sys,"stdin",io.StringIO("down\nup\n")),contextlib.redirect_stdout(buf):
        module["run"]("en0",mac,4,1,server,"test-server")
    rows = [json.loads(x) for x in buf.getvalue().splitlines()]
    if fail:
        assert rows[0]["event"]=="fallback" and "OSError 65" in rows[0]["detail"]
        rows=rows[1:]
    assert rows[0]["transport"]==("SSH" if fail else "TCP")
    assert [row['event'] for row in rows]==['ready','started','result','started','result']
    for row in [rows[2],rows[4]]:
        assert row['bytes']>0 and .7<row['seconds']<2
        print("PASS",rows[0]["transport"],row["direction"],"4 local streams, byte counts agree, elapsed",round(row["seconds"],3))
check(True)
check(False)
for a,b in pairs:
    a.close()
    b.close()
