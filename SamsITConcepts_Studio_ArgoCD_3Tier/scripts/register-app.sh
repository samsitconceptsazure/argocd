#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
cluster_access
validate_config
python3 - "$LAB_NAME" "$NS" "$GIT_REPO_URL" "$GIT_BRANCH" <<'PY' | k apply -f -
import json,sys
name,ns,url,branch=sys.argv[1:]
dest={"server":"https://kubernetes.default.svc","namespace":ns}
project={"apiVersion":"argoproj.io/v1alpha1","kind":"AppProject","metadata":{"name":name,"namespace":"argocd"},
"spec":{"sourceRepos":[url],"destinations":[dest],"namespaceResourceWhitelist":[
{"group":g,"kind":k} for g,k in [("","Service"),("","PersistentVolumeClaim"),("apps","Deployment"),("apps","StatefulSet"),("networking.k8s.io","Ingress")]]}}
application={"apiVersion":"argoproj.io/v1alpha1","kind":"Application","metadata":{"name":name,"namespace":"argocd","finalizers":["resources-finalizer.argocd.argoproj.io"]},
"spec":{"project":name,"source":{"repoURL":url,"targetRevision":branch,"path":"studio-lab"},"destination":dest,
"syncPolicy":{"automated":{"prune":True,"selfHeal":True},"retry":{"limit":3}}}}
print(json.dumps({"apiVersion":"v1","kind":"List","items":[project,application]}))
PY
