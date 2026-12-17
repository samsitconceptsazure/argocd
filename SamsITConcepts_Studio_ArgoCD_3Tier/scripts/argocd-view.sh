#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
cluster_access
echo "Open https://localhost:8443 on this computer; Argo's lab certificate is self-signed."
echo "Username: admin. Initial password: use commands in README."
k -n argocd port-forward svc/argocd-server 8443:443
