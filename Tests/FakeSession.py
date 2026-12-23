# Offline fixture for SpeedCheck. No network activity.
import sys
import json
import time
print(json.dumps({"event":"fallback","detail":"CONNECT 1/4 · OSError 65"}),flush=True)
print(json.dumps({"event":"ready","transport":"SSH"}),flush=True)
for name,n in [("down",80000000),("up",40000000)]:
    if sys.stdin.readline().strip()!=name:
        sys.exit(1)
    print(json.dumps({"event":"started","direction":name}),flush=True)
    time.sleep(1.6)
    print(json.dumps({"event":"result","direction":name,"bytes":n,"seconds":1.6}),flush=True)
