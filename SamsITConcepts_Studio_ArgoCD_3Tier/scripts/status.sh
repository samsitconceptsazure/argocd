#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
cluster_access
k -n argocd get application "$ARGO_APP"
k -n "$NS" get deploy,sts,pod,svc,ingress,pvc -o wide
host="$(k -n "$NS" get ingress studio-public -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')"
echo "Browser URL (from your allowed source IP): http://$host"
