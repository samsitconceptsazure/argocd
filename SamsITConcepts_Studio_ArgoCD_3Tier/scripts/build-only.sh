#!/usr/bin/env bash
source "$(dirname "$0")/release-common.sh"
ver="${1:-}"
check_version "$ver"
login_ecr
build_image ui "$ver"
build_image api "$ver"
echo "$ver pushed to ECR only. Argo CD won't deploy it until the desired Git digest changes."
