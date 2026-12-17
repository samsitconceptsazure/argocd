#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
cluster_access
validate_config
[[ "$GIT_PRIVATE" == yes ]] || die "Public repository: no Argo credential required"
echo "Use a read-only repository credential for Argo CD (not your AWS password)."
read -r -p "Git HTTPS username: " git_user
read -r -s -p "Read-only Git token: " git_token
echo
[[ -n "$git_user" && -n "$git_token" ]] || die "Both fields required"
tmp="$(mktemp -d)"
chmod 700 "$tmp"
trap 'rm -rf "$tmp"' EXIT
printf '%s' "$git_user" > "$tmp/username"
printf '%s' "$git_token" > "$tmp/password"
unset git_token
k -n argocd create secret generic studio-git-repo --from-literal=type=git --from-literal=url="$GIT_REPO_URL" --from-file=username="$tmp/username" --from-file=password="$tmp/password" --dry-run=client -o yaml | k apply -f -
k -n argocd label secret studio-git-repo argocd.argoproj.io/secret-type=repository --overwrite
echo "Argo repository credential configured."
