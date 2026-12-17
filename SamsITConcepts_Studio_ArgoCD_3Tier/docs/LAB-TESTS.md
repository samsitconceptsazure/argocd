# Studio Analytics | Live validation checklist

All tests are to be performed in the disposable, tagged lab. Use synthetic orders. Capture screenshots from the console and browser, but never credentials or tokens. Record the actual results, not just expected results.

## Terminal context
From the project directory:
```bash
source scripts/common.sh
cluster_access
k get nodes -o wide
k get pods -n kube-system
k -n "$NS" get deployment,statefulset,service,ingress,pvc
```
`source scripts/common.sh` sets strict shell flags; use a dedicated terminal. Every `k` command is scoped to this lab's kubeconfig context via the helper. For normal commands use the scripts rather than manually sourcing. If you use raw kubectl, specify --context and --namespace explicitly.

| ID | Test | Procedure | Expected evidence |
|---|---|---|---|
| 01 | AWS infrastructure | Run 01 and 02 scripts; inspect EKS, managed node group, IAM and ECR | Two Ready private workers, three IMMUTABLE repositories |
| 02 | Argo baseline | 03 bootstrap, verify v0.0.0; view private Argo UI | Synced + Healthy; DB, API, UI and Ingress managed |
| 03 | ALB access | Open URL from status.sh on allowlisted Mac | Dashboard with baseline release; ALB targets healthy |
| 04 | Exposure boundary | Inspect Services and Ingress | No API or DB public LoadBalancer; Ingress routes only to UI |
| 05 | Business transaction | Run business-test.sh; record ID | NEW → PROCESSING → FULFILLED; invalid direct change rejected |
| 06 | ECR-only detection | build-only v1, verify v0 | ECR has new tags, Git and deployment remain v0 |
| 07 | Release 1 | promote v1, verify v1 | Digest pin, Git SHA, four application pods, live version v1 |
| 08 | Release 2 | release v2, verify v2 | Same evidence, v2 |
| 09 | Release 3 | release v3, verify v3 | Same evidence, v3 |
| 10 | Release 4 | release v4, verify v4 | Same evidence, v4 |
| 11 | Release 5 | release v5, verify v5 | Same evidence, v5 |
| 12 | Stable endpoint | Compare ALB DNS before and after releases | Same DNS |
| 13 | Persistent data | Find test 05 order in browser after all releases | Same ID and status |
| 14 | Git rollback | promote v3, verify v3 | New Git commit, previous ECR digests, healthy pods |
| 15 | Self-healing | Optional scale studio-ui to 1 temporarily; watch Argo restore 2 | Desired replica count restored |
| 16 | DB pod recreation | Optional delete DB pod and wait; recheck saved order | PVC data survives pod restart; transient downtime is expected |
| 17 | Cleanup | cleanup.sh --yes and console inventory | Cluster, ALB, PVC volume and lab ECRs removed |

## Console verification
- ECR: open each lab repository → image tag/digest. Verify new tags are independent by digest and tag mutability is IMMUTABLE.
- EKS: open cluster → Compute → two workers. Workloads can be verified via kubectl or console with appropriate authorization.
- EC2: Load Balancers → named ALB → listener HTTP:80 → target group. Targets should be the ready UI pod IPs.
- EC2: Volumes → identify PVC volume via PV CSI volumeHandle, gp3 encrypted.
- Argo CD private UI: app detail tree, Git revision, Sync and Health status, resources and history.
- Git: review changes to studio-lab/kustomization.yaml, showing digest updates, and release.json.

## Optional live observations
```bash
# In a separate authorized terminal after sourcing common.sh
k -n "$NS" get pods -w
k -n argocd get application "$ARGO_APP" -w
k -n "$NS" get events --sort-by=.lastTimestamp
```
Watch during a release and confirm availability. RollingUpdate maxUnavailable=0 and readiness checks reduce disruption, but no zero-downtime guarantee (e.g., single DB or node failure).

For target health:
```bash
LB_ARN=$(aws elbv2 describe-load-balancers --names "$LB_NAME" --query 'LoadBalancers[0].LoadBalancerArn' --output text)
aws elbv2 describe-target-groups --load-balancer-arn "$LB_ARN"
# Use the actual target group ARN:
aws elbv2 describe-target-health --target-group-arn TARGET_GROUP_ARN
```

For optional self-heal (deliberately modifying desired replicas only in the lab):
```bash
k -n "$NS" scale deployment/studio-ui --replicas=1
k -n "$NS" get deploy studio-ui -w
```
Argo CD should restore replicas=2; if not, inspect application sync status, project permissions and server logs.

For optional persistence/recovery (brief API outage expected):
```bash
k -n "$NS" get pvc studio-data
k -n "$NS" delete pod studio-db-0
k -n "$NS" rollout status statefulset/studio-db --timeout=600s
bash scripts/verify.sh v3.0.0  # replace with currently promoted version
```
Refresh the UI and verify the same saved order is present. This is **not a backup test**.

## Diagnosis
| Symptom | Check |
|---|---|
| eksctl not found | Reinstall using README's /tmp checksum method; check PATH and eksctl version. |
| Unauthorized kubectl | Compare aws sts get-caller-identity with original cluster creator, update kubeconfig; EKS access must be granted to this principal. Do not use an incorrect IAM ARN. |
| Git auth failure | Check provider token type, username, repo URL and read access; Git push and Argo read auth are different. Do not echo the token. |
| ComparisonError | Check repository and AppProject conditions: `k -n argocd describe application "$ARGO_APP"` |
| Argo unsynced | Wait for Git polling, check branch/path/commit. ECR publication alone is not desired state. |
| Pending DB PVC | `k -n "$NS" describe pvc studio-data`, CSI addon and role, node capacity/AZ. WaitForFirstConsumer needs pod scheduling. |
| ImagePullBackOff | Describe pod, confirm ECR repo/digest, node IAM permission, matching image architecture and private node outbound access. |
| API unready | `k -n "$NS" logs deployment/studio-api --tail=100` and DB pod logs; confirm DB service + password secret + PVC and probe. |
| ALB URL missing | Inspect Ingress events, controller logs and tagged public subnets; wait for ALB provisioning. |
| ALB timeout | Confirm Mac public IPv4 matches allowed CIDR and DNS; inspect ALB security group. Do not open the ALB to the world. |
| ALB 503 | Check target group health, ready UI pods, health check path and security groups. |
| Cleanup stuck | Keep LBC/EBS CSI alive; inspect namespace, Ingress finalizers, PV reclaim, CloudFormation events before deleting cluster. |

## Release evidence template
| Release | Git SHA | UI digest | API digest | Argo state | UI/API displayed | Persistent order ID |
|---|---|---|---|---|---|---|
| v0.0.0 | | | | | | |
| v1.0.0 | | | | | | |
| v2.0.0 | | | | | | |
| v3.0.0 | | | | | | |
| v4.0.0 | | | | | | |
| v5.0.0 | | | | | | |
| rollback v3.0.0 | | | | | | |
