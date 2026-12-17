#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
need aws eksctl kubectl helm docker git python3 curl
validate_config
aws sts get-caller-identity
eksctl version
kubectl version --client
helm version --short
docker info >/dev/null
docker buildx version
echo "PASS: tool availability, AWS identity, Docker daemon and config format. AWS IAM permissions still need an actual API call."
