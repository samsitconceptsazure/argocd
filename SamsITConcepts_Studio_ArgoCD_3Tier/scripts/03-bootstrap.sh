#!/usr/bin/env bash
source "$(dirname "$0")/release-common.sh"
need git python3 kubectl docker
validate_config
cluster_access
k -n argocd get deployment argocd-server >/dev/null
k -n "$NS" get secret studio-db-auth >/dev/null
if [[ "$GIT_PRIVATE" == yes ]]; then
  k -n argocd get secret studio-git-repo >/dev/null || die "Run scripts/git-auth.sh first"
fi
[[ ! -e "$GIT_DIR_LOCAL" ]] || die "Local Git directory exists. Inspect $GIT_DIR_LOCAL; don't overwrite Git history."
remote_refs="$(git ls-remote "$GIT_REPO_URL")" || die "Git repository unavailable"
[[ -z "$remote_refs" ]] || die "Use an EMPTY Git repository without README or initial commit."
login_ecr
build_image db pg16-lab
build_image ui v0.0.0
build_image api v0.0.0
mkdir -p "$GIT_DIR_LOCAL/studio-lab"
git -C "$GIT_DIR_LOCAL" init -b "$GIT_BRANCH"
git -C "$GIT_DIR_LOCAL" remote add origin "$GIT_REPO_URL"
git -C "$GIT_DIR_LOCAL" config user.name "Studio Lab"
git -C "$GIT_DIR_LOCAL" config user.email "studio-lab@example.invalid"
cp gitops/*.yaml "$GIT_DIR_LOCAL/studio-lab/"
python3 - "$GIT_DIR_LOCAL/studio-lab/ingress.yaml" "$ALB_CIDR" "$LB_NAME" "$LAB_NAME" <<'PY'
import pathlib,sys
p=pathlib.Path(sys.argv[1])
p.write_text(p.read_text().replace("@@ALB_CIDR@@",sys.argv[2]).replace("@@LB_NAME@@",sys.argv[3]).replace("@@LAB_NAME@@",sys.argv[4]))
PY
render_release v0.0.0
push_release v0.0.0
bash scripts/register-app.sh
echo "Bootstrap committed: Argo CD now owns the application. Run scripts/verify.sh v0.0.0"
