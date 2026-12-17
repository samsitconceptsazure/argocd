#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
cluster_access
k -n "$NS" exec -i deployment/studio-ui -- python - <<'PY'
import urllib.request,urllib.error,json
base="http://127.0.0.1:3000"
def req(path,method="GET",body=None):
    data=json.dumps(body).encode() if body is not None else None
    r=urllib.request.Request(base+path,method=method,data=data,headers={"Content-Type":"application/json"})
    with urllib.request.urlopen(r,timeout=10) as resp:
        return json.load(resp)
before=req("/api/summary")
o=req("/api/orders","POST",{"studio":"Harbor Studio","package":"Portrait","quantity":2})
assert o["status"]=="NEW" and float(o["amount"])==158
path=f'/api/orders/{o["id"]}/status'
try:
    req(path,"PATCH",{"status":"FULFILLED"})
    raise AssertionError("Invalid transition accepted")
except urllib.error.HTTPError as e:
    assert e.code==409
assert req(path,"PATCH",{"status":"PROCESSING"})["status"]=="PROCESSING"
assert req(path,"PATCH",{"status":"FULFILLED"})["status"]=="FULFILLED"
assert any(x["id"]==o["id"] and x["status"]=="FULFILLED" for x in req("/api/orders"))
after=req("/api/summary")
assert after["total_orders"]>=before["total_orders"]+1
print("PASS: create order, calculate amount, reject invalid transition, fulfill, read persisted order, update dashboard.")
print(f"Record order ID {o['id']} for persistence checks. This test adds a synthetic order.")
print(after)
PY
