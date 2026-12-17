#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
image_digest() {
  local repo="$1" tag="$2" digest
  digest="$(aws ecr batch-get-image --repository-name "$repo" --image-ids imageTag="$tag" --query 'images[0].imageId.imageDigest' --output text)"
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$digest"
}
check_version() { [[ "$1" =~ ^v[0-5]\.0\.0$ ]] || die "Use v0.0.0 through v5.0.0"; }
login_ecr() {
  need docker
  docker buildx version >/dev/null
  aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"
}
build_image() {
  local tier="$1" tag="$2" repo="$LAB_NAME-$1"
  repo_owned "$repo"
  if image_digest "$repo" "$tag" >/dev/null; then
    echo "$repo:$tag exists; reusing immutable release."
  else
    local args=()
    [[ "$tier" == db ]] || args+=(--build-arg "VERSION=$tag")
    docker buildx build --platform "linux/$ARCH" --provenance=false --sbom=false --push -t "$REGISTRY/$repo:$tag" "${args[@]}" "$ROOT/$tier"
  fi
  image_digest "$repo" "$tag" >/dev/null || die "Digest missing for $repo:$tag"
}
git_update() {
  [[ -d "$GIT_DIR_LOCAL/.git" ]] || die "Bootstrap the Git repository first"
  [[ "$(git -C "$GIT_DIR_LOCAL" remote get-url origin)" == "$GIT_REPO_URL" ]] || die "Unexpected Git remote"
  [[ -z "$(git -C "$GIT_DIR_LOCAL" status --porcelain)" ]] || die "Git has uncommitted changes; inspect .lab/gitops"
  [[ "$(git -C "$GIT_DIR_LOCAL" branch --show-current)" == "$GIT_BRANCH" ]] || die "Unexpected Git branch"
  git -C "$GIT_DIR_LOCAL" pull --ff-only origin "$GIT_BRANCH"
}
render_release() {
  local ver="$1" ui api db
  ui="$(image_digest "$LAB_NAME-ui" "$ver")" || die "UI image missing for $ver"
  api="$(image_digest "$LAB_NAME-api" "$ver")" || die "API image missing for $ver"
  db="$(image_digest "$LAB_NAME-db" pg16-lab)" || die "DB image missing"
  python3 - "$GIT_DIR_LOCAL/studio-lab" "$REGISTRY/$LAB_NAME" "$ver" "$ui" "$api" "$db" <<'PY'
import sys,json,pathlib
path,base,version,*digests=sys.argv[1:]
p=pathlib.Path(path)
k={"apiVersion":"kustomize.config.k8s.io/v1beta1","kind":"Kustomization",
   "resources":["db.yaml","api.yaml","ui.yaml","ingress.yaml"],
   "images":[{"name":f"studio-{tier}","newName":f"{base}-{tier}","digest":digest}
             for tier,digest in zip(("ui","api","db"),digests)]}
(p/"kustomization.yaml").write_text(json.dumps(k,indent=2)+"\n")
(p/"release.json").write_text(json.dumps({"version":version,"digests":dict(zip(("ui","api","db"),digests))},indent=2)+"\n")
PY
}
push_release() {
  local ver="$1"
  git -C "$GIT_DIR_LOCAL" add studio-lab
  if ! git -C "$GIT_DIR_LOCAL" diff --cached --quiet; then
    git -C "$GIT_DIR_LOCAL" commit -m "Promote $ver by immutable ECR digest"
  fi
  git -C "$GIT_DIR_LOCAL" push -u origin "$GIT_BRANCH"
}
