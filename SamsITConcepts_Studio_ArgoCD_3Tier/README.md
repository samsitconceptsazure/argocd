# SamsITConcepts | Studio Analytics – Three-tier GitOps Lab

**A fictional photography business simulation inspired by the Captura business domain.** No real Captura source code, data, interface, infrastructure or credentials are used.

## Objective

Create an independent AWS environment to demonstrate ECR, EKS, Argo CD, ALB ingress and Kubernetes RollingUpdate. Operate a photo-order dashboard, publish five successive application releases, verify both tiers and demonstrate data persistence and rollback.

## Architecture

```mermaid
flowchart LR
  Browser[Studio operator] -->|HTTP 80 / restricted IPv4| ALB[Public AWS ALB]
  subgraph AWS["Dedicated AWS VPC"]
    ALB
    subgraph EKS["Amazon EKS / two private worker nodes"]
      I[Ingress: studio-public]
      UI[UI ClusterIP / 2 pods :3000]
      API[FastAPI ClusterIP / 2 pods :8000]
      DB[(PostgreSQL StatefulSet / 1 pod :5432)]
      PVC[(Encrypted gp3 EBS / PVC)]
      ARGO[Argo CD / private admin UI]
      LBC[AWS Load Balancer Controller]
      I -. ingress config .-> ALB
      ALB -->|IP targets| UI
      UI -->|internal same-origin proxy| API
      API --> DB
      DB --> PVC
      ARGO -->|reconcile desired manifests| I
      ARGO --> UI
      ARGO --> API
      ARGO --> DB
      LBC -. manages .-> ALB
    end
  end
  DEV[Release scripts / Docker] -->|push immutable tags| ECR[Amazon ECR: 3 repositories]
  DEV -->|commit image digests| GIT[Private Git repository]
  GIT -->|poll Git| ARGO
  ECR -->|kubelet image pull| UI
  ECR -->|kubelet image pull| API
  ECR -->|kubelet image pull| DB
```

| Layer | Technology | Workload | Exposure |
|---|---|---|---|
| Presentation | Python HTTP server + original HTML/CSS/JS | 2 pods, port 3000 | Only through public ALB, restricted to your public IPv4/32 |
| Application | FastAPI + psycopg | 2 pods, port 8000 | Internal ClusterIP; selected routes proxied by the frontend |
| Data | PostgreSQL 16 | 1 StatefulSet pod, port 5432 | Internal headless service + 5 GiB encrypted EBS |
| Continuous delivery | ECR + Git + Argo CD | Three immutable ECR repos, Git digest pins | Argo CD server remains ClusterIP |

The lab uses a single NAT gateway and two managed EC2 workers, not production HA. PostgreSQL runs inside EKS, not Aurora. No real image uploads, Databricks, authentication, WAF, ACM or production transactions. The UI has no user authentication: **synthetic data only, HTTP allowed only from your own public IPv4 /32**. A ClusterIP limits external exposure, but is not network policy isolation between Kubernetes workloads. The EKS API uses the standard authenticated endpoint. For production, add TLS, app auth, appropriate network policy, private API access controls, least-privilege IAM, secure secret management and managed database HA/backups. 

## Prerequisites

Run the whole lab on your Mac (recommended if Docker Desktop or another working Docker daemon is installed). Alternatively use AWS CloudShell **only if Docker/buildx works and there is space**; /tmp tools do not survive every session. Avoid mixing identities without granting the second IAM principal EKS access. The IAM principal that creates this cluster must be permitted to administer it and provision EKS, CloudFormation, EC2/VPC, ECR, IAM/OIDC, EBS and ELB resources. Use a disposable sandbox account, not your employer's environment.

On Mac, if missing:
```bash
brew install eksctl kubectl helm git
# AWS CLI v2: official installer recommended if Homebrew AWS CLI is broken.
aws sts get-caller-identity
docker info
```
AWS CLI reference: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html

For CloudShell install eksctl if missing. Use /tmp instead of your home quota; verify ONLY the actual archive, not the similarly named SBOM.
```bash
(
  set -euo pipefail
  cd "$(mktemp -d)"
  case "$(uname -m)" in
    x86_64) ARCH=amd64 ;;
    aarch64|arm64) ARCH=arm64 ;;
    *) echo "Unsupported architecture"; exit 1 ;;
  esac
  T="eksctl_Linux_${ARCH}.tar.gz"
  BASE="https://github.com/eksctl-io/eksctl/releases/latest/download"
  curl -fL "$BASE/$T" -o "$T"
  curl -fsSL "$BASE/eksctl_checksums.txt" | awk -v f="$T" '$2==f || $2=="*"f' > checksum
  test -s checksum
  sha256sum -c checksum
  tar -xzf "$T"
  sudo install -m 0755 eksctl /usr/local/bin/eksctl
  eksctl version
)
```
Install helm if not available: https://helm.sh/docs/intro/install/
CloudShell may need a new eksctl installation before cleanup. Keep config.env safe outside the ephemeral session, never commit it.

### Git repository requirement (not an extra deployment service)

Argo CD reads Git desired state. Create one **empty private** repository in Bitbucket (or GitHub); no README, initial commit or branch protection for this lab. You need a push-capable Git HTTPS credential for Git CLI and a separate read-only repository token for Argo CD. Follow the provider's current token instructions, use the corresponding HTTPS username, and do not put tokens in the URL or config.env. For GitHub use your GitHub username and PAT; Bitbucket credentials depend on the API/repository token type. Git CLI prompts for push credentials unless a credential helper provides them.
 
A push to ECR alone does not trigger Argo CD. A commit to Git changing the digest does. No Jenkins, Bitbucket Pipeline, webhook, Lambda or CronJob is required for this lab. The scripts run wherever Docker and AWS CLI are installed.

## 1. Configure
```bash
unzip SamsITConcepts_Studio_ArgoCD_3Tier.zip
cd SamsITConcepts_Studio_ArgoCD_3Tier
cp config.env.example config.env
cat config.env
```
On **your Mac**, obtain the public IPv4:
```bash
curl -4 -fsS https://checkip.amazonaws.com
```
Edit config.env (use `nano config.env`), replace GIT_REPO_URL and ALB_CIDR with the actual repository URL and that IP plus /32. Use default LAB_NAME and region if resources don't already exist. Keep ARCH=amd64 for default t3.medium, even on Apple Silicon: buildx cross-builds Linux AMD64. Choose arm64 only with matching Graviton nodes. For a public repo deliberately set GIT_PRIVATE=no, but private is recommended. Do not store tokens in config.
```bash
bash scripts/preflight.sh
```

## 2. Create infrastructure
```bash
bash scripts/01-cluster.sh
bash scripts/02-infra.sh
```
First script creates tagged EKS, private managed node group, VPC, two AZs' public/private subnets, NAT and OIDC. Second creates three immutable ECR repositories, IAM roles for ALB/CSI, EBS CSI add-on, AWS Load Balancer Controller, storage class, application namespace/secret and Argo CD. It uses `ARGOCD_REF=stable` by default for the current official install; pin a tested Argo CD release for repeatability if needed. Initial setup can take tens of minutes; don't run both in parallel. Billable resources begin at creation time.

If an install fails, inspect its output and AWS CloudFormation first; do not blindly redeploy against a shared cluster. Do not create the cluster through the AWS console instead and bypass the ownership checks.

## 3. Register private Git credentials & deploy v0.0.0
```bash
# Skip git-auth only if GIT_PRIVATE=no.
bash scripts/git-auth.sh
bash scripts/03-bootstrap.sh
bash scripts/verify.sh v0.0.0
bash scripts/status.sh
```
Bootstrap builds the initial three images with Docker, pushes them into ECR, initializes the local checkout at .lab/gitops, commits rendered manifests to the empty remote and registers the Argo CD AppProject/Application. The Kubernetes Application automatically deploys the desired resources: DB → API → UI → ALB ingress. It uses sync waves so DB readiness gates the application. If push succeeded but registration failed, correct the issue and run `bash scripts/register-app.sh`. If bootstrap stops before a successful push, inspect .lab/gitops and the git remote; if the local repo contains the initial commit, retry the push using `git -C .lab/gitops push -u origin main` (adjust branch), then register. Do not delete a remote repository to recover.

## 4. Open the application
```bash
bash scripts/status.sh
```
Copy `http://<ALB-DNS-name>` into the browser on your Mac (the public IP must match ALB_CIDR). DNS and target health can take additional minutes. Do not open the EKS API endpoint; it is not the application's web address. A different source IP will fail by design. If the IP changes, edit the inbound-cidrs annotation in .lab/gitops/studio-lab/ingress.yaml, commit and push. No need to recreate the ALB.

The dashboard initially shows five sample orders, two in NEW, one PROCESSING and two FULFILLED, $1,154 total order value; this is not actual recognized revenue. In the UI, create a portrait order, change it to PROCESSING and FULFILLED, then note its order ID. Or use:
```bash
bash scripts/business-test.sh
```
It creates a synthetic order, tests the invalid status transition, completes fulfillment, and verifies a DB-backed read.

### Argo CD GUI (private localhost only)
On the Mac with authorized kubeconfig:
```bash
# Terminal 1
bash scripts/argocd-view.sh
# Terminal 2 (use your chosen config values if different)
export AWS_REGION=us-east-1
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
CTX="$ACCOUNT_ID:$AWS_REGION:studio-gitops-lab-eks"
kubectl --context "$CTX" -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
echo
```
Open https://localhost:8443, username admin, use the initial password privately. The default lab certificate is self-signed; verify you're connecting to your *local port-forward*, not an external server. Do not expose Argo CD publicly. If working only in CloudShell, its localhost is not your Mac. The application ALB URL, however, is accessible from your allowed Mac IP regardless of where provisioning ran.

## 5. Release testing – five GitOps deployments
Run each pair, wait for PASS, refresh the same ALB URL and record the displayed UI/API version.
```bash
bash scripts/release.sh v1.0.0
bash scripts/verify.sh v1.0.0

bash scripts/release.sh v2.0.0
bash scripts/verify.sh v2.0.0

bash scripts/release.sh v3.0.0
bash scripts/verify.sh v3.0.0

bash scripts/release.sh v4.0.0
bash scripts/verify.sh v4.0.0

bash scripts/release.sh v5.0.0
bash scripts/verify.sh v5.0.0
```
Or automate the five sequential tests from baseline: `bash scripts/run-five-tests.sh`.
Each release makes distinct UI and API container contents by embedding the version; UI accent color changes, functionality and database schema remain compatible. Version output is served by the running pods, not inferred from Git tags. Immutable images are reused if already published; don't edit source and expect the same immutable tag to rebuild. During rolling deployment the browser may briefly observe mixed versions; after verification all active replicas must match. Argo CD polling can take several minutes. Verify waits for the *exact* Git revision, Synced/Healthy status, matching deployment digests, both UI pods and both API pods, DB readiness, and the UI → API → DB request. Database image and PVC are unchanged.

### Prove ECR alone isn't enough
From baseline, run:
```bash
bash scripts/build-only.sh v1.0.0
bash scripts/verify.sh v0.0.0
# Now change desired state, without building or kubectl editing:
bash scripts/promote.sh v1.0.0
bash scripts/verify.sh v1.0.0
```
Repeat release v2–v5. This is why a standard GitOps architecture requires a Git commit rather than "latest" polling.

### Rollback after v5
```bash
bash scripts/promote.sh v3.0.0
bash scripts/verify.sh v3.0.0
```
This creates a new Git commit pinning the earlier ECR digests. The same ALB and database remain. Don't use kubectl rollout undo against an Argo-managed deployment; Git will reconcile back.

## 6. Troubleshooting and tests

Open [docs/LAB-TESTS.md](docs/LAB-TESTS.md) for more test scenarios and evidence checklist. Offline check (optional, requires Python + PyYAML): `python3 tests/local-test.py`.

## 7. Cleanup – irreversible
This removes the dedicated EKS cluster, EC2 nodes, ALB, volume, lab database, VPC/NAT managed by eksctl, ALB/CSI IAM service-account stacks, and all three tagged ECR repositories with images. It first deletes the Argo Application and waits for Kubernetes-managed resources before deleting the cluster. It leaves the remote Git repository and local checkout; Git credentials should be revoked manually if no longer needed.
```bash
eksctl version
bash scripts/cleanup.sh --yes
```
If eksctl is missing, reinstall as above, then retry. Cleanup requires AWS identity and Kubernetes access. A failure must be investigated, not treated as cleanup success. If deletion stops with a remaining ALB/PVC/CloudFormation stack, preserve the controller until it reconciles. Verify in AWS console **EKS, EC2 load balancers and target groups, EC2 volumes, VPC NAT gateways/EIPs, ECR, CloudFormation and lab IAM roles/policy**. Inspect independently tagged resources and leftover failed-stack resources; do not delete unrelated resources. Remote Git repo is intentionally not deleted.

## Official references
- AWS ALB ingress: https://docs.aws.amazon.com/eks/latest/userguide/alb-ingress.html
- AWS Load Balancer Controller Helm: https://docs.aws.amazon.com/eks/latest/userguide/lbc-helm.html
- EBS CSI: https://docs.aws.amazon.com/eks/latest/userguide/ebs-csi.html
- Argo CD getting started: https://argo-cd.readthedocs.io/en/stable/getting_started/
- Automated sync: https://argo-cd.readthedocs.io/en/stable/user-guide/auto_sync/
- Sync waves: https://argo-cd.readthedocs.io/en/stable/user-guide/sync-waves/
- Kubernetes RollingUpdate: https://kubernetes.io/docs/concepts/workloads/controllers/deployment/

**Validation status:** offline scripts and backend proxy/manifest tests passed; real Docker builds, AWS provisioning, Argo CD synchronization, ALB traffic, PostgreSQL and cleanup were not executed in this workspace. Run the live test plan in your own account. AWS EKS, EC2, NAT, ALB, EBS and ECR incur charges until cleaned up.
