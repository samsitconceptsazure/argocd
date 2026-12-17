"""Offline manifest + UI contract test; run from anywhere with Python and PyYAML."""
import json, pathlib, subprocess, sys, threading, urllib.request, urllib.error, os, re, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
ROOT=pathlib.Path(__file__).resolve().parents[1]
import yaml
def yaml_docs(path): return list(yaml.safe_load_all(path.read_text()))
docs=[d for p in (ROOT/"gitops").glob("*.yaml") for d in yaml_docs(p)]
deployments={d["metadata"]["name"]:d for d in docs if d["kind"]=="Deployment"}
assert set(deployments)=={"studio-ui","studio-api"}
for d in deployments.values():
    assert d["spec"]["replicas"]==2
    assert d["spec"]["strategy"]["rollingUpdate"]=={"maxSurge":1,"maxUnavailable":0}
for d in docs:
    if d["kind"]=="Service": assert d["spec"].get("type","ClusterIP")=="ClusterIP"
    if d["kind"]=="Ingress":
        assert d["spec"]["rules"][0]["http"]["paths"][0]["backend"]["service"]["name"]=="studio-ui"
    if d["kind"]=="StatefulSet":
        assert d["spec"]["template"]["spec"]["volumes"][0]["persistentVolumeClaim"]["claimName"]=="studio-data"
assert yaml_docs(ROOT/"infra/storage.yaml")[0]["parameters"]["encrypted"]=="true"
for p in (ROOT/"scripts").glob("*.sh"): subprocess.run(["bash","-n",str(p)],check=True)
for p in [ROOT/"ui/server.py",ROOT/"api/server.py"]: compile(p.read_text(),str(p),"exec")
class Mock(BaseHTTPRequestHandler):
    def do_GET(self):
        self.reply({"api_version":"v3.0.0"} if self.path=="/api/version" else {"total_orders":5})
    def do_POST(self): self.reply({"created":True},201)
    def do_PATCH(self): self.reply({"status":"PROCESSING"})
    def reply(self,data,code=200):
        b=json.dumps(data).encode()
        self.send_response(code); self.send_header("Content-Length",str(len(b))); self.end_headers(); self.wfile.write(b)
mock=ThreadingHTTPServer(("127.0.0.1",0),Mock)
threading.Thread(target=mock.serve_forever,daemon=True).start()
sys.path.insert(0,str(ROOT/"ui"))
os.environ.update(APP_VERSION="v3.0.0",API_URL=f"http://127.0.0.1:{mock.server_port}")
import server
ui=ThreadingHTTPServer(("127.0.0.1",0),server.Handler)
threading.Thread(target=ui.serve_forever,daemon=True).start()
base=f"http://127.0.0.1:{ui.server_port}"
def req(path,method="GET",body=None):
    r=urllib.request.Request(base+path,method=method,data=body,headers={"Content-Type":"application/json"})
    with urllib.request.urlopen(r,timeout=3) as resp: return resp.status,resp.read()
try:
    assert b"UI v3.0.0" in req("/")[1]
    assert json.loads(req("/ui-version")[1])["ui_version"]=="v3.0.0"
    assert json.loads(req("/api/version")[1])["api_version"]=="v3.0.0"
    assert json.loads(req("/api/summary")[1])["total_orders"]==5
    assert req("/api/orders","POST",b"{}")[0]==201
    assert req("/api/orders/1/status","PATCH",b"{}")[0]==200
    try: req("/api/not-allowed"); raise AssertionError("Unexpected route")
    except urllib.error.HTTPError as e: assert e.code==404
finally:
    ui.shutdown();mock.shutdown()
print("PASS: YAML invariants, shell and Python syntax, UI release and narrow API proxy with mock backend.")
print("Not tested here: Docker builds, real PostgreSQL, AWS/EKS/ALB, and live Argo CD sync.")
