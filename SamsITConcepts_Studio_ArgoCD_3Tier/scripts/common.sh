#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
die() { echo "ERROR: $*" >&2; exit 1; }
need() { for tool in "$@"; do command -v "$tool" >/dev/null || die "$tool required; see README."; done; }
[[ -f config.env ]] || die "cp config.env.example config.env and edit it first"
# This is a local, trusted shell configuration file, never committed to Git.
source config.env
: "${AWS_REGION:?}" "${LAB_NAME:?}" "${ARCH:?}" "${NODE_TYPE:?}" "${GIT_REPO_URL:?}" "${GIT_BRANCH:?}" "${GIT_PRIVATE:?}" "${ALB_CIDR:?}" "${LBC_VERSION:?}" "${ARGOCD_REF:?}"
[[ "$LAB_NAME" =~ ^[a-z][a-z0-9-]{2,21}$ && "$LAB_NAME" != *- ]] || die "LAB_NAME must be 3–22 lowercase letters/digits/hyphens, start with a letter and not end with a hyphen"
[[ "$ARCH" == amd64 || "$ARCH" == arm64 ]] || die "ARCH must be amd64 or arm64"
export AWS_REGION AWS_DEFAULT_REGION="$AWS_REGION" AWS_PAGER=""
need aws
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
[[ "$ACCOUNT_ID" =~ ^[0-9]{12}$ ]] || die "AWS authentication failed"
CLUSTER="$LAB_NAME-eks"
NS="$LAB_NAME"
LB_NAME="$LAB_NAME-alb"
REGISTRY="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
CONTEXT="$ACCOUNT_ID:$AWS_REGION:$CLUSTER"
ARGO_APP="$LAB_NAME"
WORK="$ROOT/.lab"
GIT_DIR_LOCAL="$WORK/gitops"
mkdir -p "$WORK"
k() { kubectl --context "$CONTEXT" "$@"; }
cluster_owned() {
  [[ "$(aws eks describe-cluster --name "$CLUSTER" --query 'cluster.tags."samsitconcepts-lab"' --output text)" == "$LAB_NAME" ]] || die "Cluster missing or not tagged as this lab"
}
cluster_access() {
  need kubectl
  cluster_owned
  aws eks update-kubeconfig --name "$CLUSTER" --alias "$CONTEXT" >/dev/null
  local expected actual
  expected="$(aws eks describe-cluster --name "$CLUSTER" --query cluster.endpoint --output text)"
  actual="$(k config view --minify -o jsonpath='{.clusters[0].cluster.server}')"
  [[ "$actual" == "$expected" ]] || die "Kubeconfig endpoint mismatch"
}
validate_config() {
  need git python3
  git check-ref-format --branch "$GIT_BRANCH" >/dev/null || die "Invalid Git branch"
  [[ "$GIT_PRIVATE" == yes || "$GIT_PRIVATE" == no ]] || die "GIT_PRIVATE must be yes or no"
  python3 - "$GIT_REPO_URL" "$ALB_CIDR" <<'PY'
import sys, ipaddress, urllib.parse
u=urllib.parse.urlsplit(sys.argv[1])
assert u.scheme=='https' and u.hostname and not (u.username or u.password or u.query or u.fragment) and 'YOUR_' not in sys.argv[1], 'Set a clean HTTPS repository URL without credentials'
n=ipaddress.ip_network(sys.argv[2],strict=True)
assert n.version==4 and n.prefixlen==32 and n.network_address.is_global, 'Set your public IPv4/32 (not the example)'
PY
}
repo_owned() {
  local repo="$1" arn="arn:aws:ecr:$AWS_REGION:$ACCOUNT_ID:repository/$1"
  [[ "$(aws ecr list-tags-for-resource --resource-arn "$arn" --query 'tags[?Key==`samsitconcepts-lab`].Value | [0]' --output text)" == "$LAB_NAME" ]] || die "ECR repository $repo is not tagged as this lab"
}
