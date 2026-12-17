#!/usr/bin/env bash
source "$(dirname "$0")/release-common.sh"
need git python3 docker
ver="${1:-}"
check_version "$ver"
git_update
login_ecr
build_image ui "$ver"
build_image api "$ver"
render_release "$ver"
push_release "$ver"
echo "Published Git release $ver. Argo CD will reconcile it; no kubectl deployment edit was made."
