"""UI and narrow same-origin API gateway (not an arbitrary HTTP proxy)."""
import json
import os
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.request import urlopen, Request

VERSION=os.getenv("APP_VERSION","v0.0.0")
API=os.getenv("API_URL","http://studio-api:8000").rstrip("/")
HTML=Path(__file__).with_name("index.html").read_text().replace("@@VERSION@@",VERSION)
ROUTES={("GET","/api/orders"),("GET","/api/summary"),("GET","/api/version"),("POST","/api/orders")}


class Handler(BaseHTTPRequestHandler):
    def send(self, code, data, typ="application/json"):
        if isinstance(data, str): data=data.encode()
        self.send_response(code)
        self.send_header("Content-Type",typ)
        self.send_header("Content-Length",str(len(data)))
        self.send_header("Cache-Control","no-store")
        self.send_header("X-Content-Type-Options","nosniff")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path=self.path.split("?",1)[0]
        if path=="/": return self.send(200,HTML,"text/html; charset=utf-8")
        if path=="/healthz": return self.send(200,'{"status":"ok"}')
        if path=="/ui-version": return self.send(200,json.dumps({"ui_version":VERSION,"pod":os.getenv("HOSTNAME","local")}))
        return self.proxy("GET",path)

    def do_POST(self): return self.proxy("POST",self.path.split("?",1)[0])
    def do_PATCH(self): return self.proxy("PATCH",self.path.split("?",1)[0])

    def proxy(self,method,path):
        if (method,path) not in ROUTES and not (method=="PATCH" and re.fullmatch(r"/api/orders/[0-9]+/status",path)):
            return self.send(404,'{"detail":"Not found"}')
        data=None
        if method in ("POST","PATCH"):
            if not self.headers.get("Content-Type","").startswith("application/json"):
                return self.send(415,'{"detail":"JSON required"}')
            try: n=int(self.headers.get("Content-Length","0"))
            except ValueError: return self.send(400,'{"detail":"Invalid length"}')
            if n < 0 or n > 16384: return self.send(413,'{"detail":"Too large"}')
            data=self.rfile.read(n)
        req=Request(API+path,data=data,method=method,headers={"Content-Type":"application/json"} if data is not None else {})
        try:
            with urlopen(req,timeout=8) as r: self.send(r.status,r.read())
        except HTTPError as exc: self.send(exc.code,exc.read())
        except (URLError, TimeoutError, OSError): self.send(503,'{"detail":"API unavailable"}')


if __name__=="__main__":
    ThreadingHTTPServer(("0.0.0.0",3000),Handler).serve_forever()
