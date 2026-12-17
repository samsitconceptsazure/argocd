#!/usr/bin/env bash
source "$(dirname "$0")/release-common.sh"
need git python3
ver="${1:-}"
check_version "$ver"
cluster_access
git_update
revision="$(git -C "$GIT_DIR_LOCAL" rev-parse HEAD)"
committed="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["version"])' "$GIT_DIR_LOCAL/studio-lab/release.json")"
[[ "$committed" == "$ver" ]] || die "Git desired release is $committed, not $ver"
echo "Waiting for Argo CD to sync Git revision $revision ($ver)..."
deadline=$((SECONDS+900))
while true; do
  state="$(k -n argocd get application "$ARGO_APP" -o jsonpath='{.status.sync.revision} {.status.sync.status} {.status.health.status}')"
  echo "$state"
  [[ "$state" == "$revision Synced Healthy" ]] && break
  (( SECONDS < deadline )) || die "Argo sync timed out; inspect application and pod events"
  sleep 15
done
for tier in ui api; do
  k -n "$NS" rollout status "deployment/studio-$tier" --timeout=600s
  expected="$REGISTRY/$LAB_NAME-$tier@$(image_digest "$LAB_NAME-$tier" "$ver")"
  actual="$(k -n "$NS" get deployment "studio-$tier" -o jsonpath='{.spec.template.spec.containers[0].image}')"
  [[ "$actual" == "$expected" ]] || die "Deployment digest mismatch for $tier"
  pods="$(k -n "$NS" get pods -l app=studio-"$tier" -o json)"
  mapfile_cmd='import json,sys; d=json.load(sys.stdin); pods=[p for p in d["items"] if not p["metadata"].get("deletionTimestamp")]; assert len(pods)==2, "Expected two active replicas"; assert all(p["spec"]["containers"][0]["image"]==sys.argv[1] and p["status"].get("containerStatuses",[{}])[0].get("ready") for p in pods), "Pod image/readiness mismatch"; print("\n".join(p["metadata"]["name"] for p in pods))'
  names="$(printf '%s' "$pods" | python3 -c "$mapfile_cmd" "$expected")"
  if [[ "$tier" == ui ]]; then port=3000; path=ui-version; else port=8000; path=api/version; fi
  while IFS= read -r pod; do
    k -n "$NS" exec "$pod" -- python -c 'import json,sys,urllib.request; d=json.load(urllib.request.urlopen("http://127.0.0.1:"+sys.argv[1]+"/"+sys.argv[2],timeout=5)); print(d); assert d[sys.argv[3]+"_version"]==sys.argv[4]' "$port" "$path" "$tier" "$ver"
  done <<< "$names"
done
k -n "$NS" rollout status statefulset/studio-db --timeout=300s
db_expected="$REGISTRY/$LAB_NAME-db@$(image_digest "$LAB_NAME-db" pg16-lab)"
[[ "$(k -n "$NS" get sts studio-db -o jsonpath='{.spec.template.spec.containers[0].image}')" == "$db_expected" ]] || die "DB digest mismatch"
k -n "$NS" exec deployment/studio-ui -- python -c 'import json,urllib.request; print("End-to-end DB summary:",json.load(urllib.request.urlopen("http://127.0.0.1:3000/api/summary",timeout=10)))'
k -n "$NS" get pods,pvc
echo "PASS: Git revision, Argo CD, ECR digest, four active replicas and UI/API/DB request agree for $ver."
