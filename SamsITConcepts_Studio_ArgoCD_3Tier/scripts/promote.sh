#!/usr/bin/env bash
source "$(dirname "$0")/release-common.sh"
need git python3
ver="${1:-}"
check_version "$ver"
git_update
for tier in ui api db; do repo_owned "$LAB_NAME-$tier"; done
render_release "$ver"
push_release "$ver"
echo "Promoted existing images for $ver. Same GitOps mechanism supports rollback."
