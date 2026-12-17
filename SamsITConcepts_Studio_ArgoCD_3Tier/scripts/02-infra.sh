#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
need eksctl kubectl helm curl python3
validate_config
cluster_access
echo "Installing infrastructure for $CLUSTER. First-time setup only."
for tier in ui api db; do
  repo="$LAB_NAME-$tier"
  if aws ecr describe-repositories --repository-names "$repo" >/dev/null 2>&1; then
    repo_owned "$repo"
    [[ "$(aws ecr describe-repositories --repository-names "$repo" --query 'repositories[0].imageTagMutability' --output text)" == IMMUTABLE ]] || die "$repo must be immutable"
  else
    aws ecr create-repository --repository-name "$repo" --image-tag-mutability IMMUTABLE --image-scanning-configuration scanOnPush=true --tags Key=samsitconcepts-lab,Value="$LAB_NAME" >/dev/null
  fi
done
eksctl create iamserviceaccount --cluster "$CLUSTER" --region "$AWS_REGION" --namespace kube-system --name ebs-csi-controller-sa --role-name "$LAB_NAME-ebs" --role-only --attach-policy-arn arn:aws:iam::aws:policy/AmazonEBSCSIDriverPolicyV2 --approve
if ! aws eks describe-addon --cluster-name "$CLUSTER" --addon-name aws-ebs-csi-driver >/dev/null 2>&1; then
  aws eks create-addon --cluster-name "$CLUSTER" --addon-name aws-ebs-csi-driver --service-account-role-arn "arn:aws:iam::$ACCOUNT_ID:role/$LAB_NAME-ebs" >/dev/null
fi
aws eks wait addon-active --cluster-name "$CLUSTER" --addon-name aws-ebs-csi-driver
curl -fLSs "https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v$LBC_VERSION/docs/install/iam_policy.json" -o "$WORK/lbc-policy.json"
POLICY="arn:aws:iam::$ACCOUNT_ID:policy/$LAB_NAME-lbc"
if ! aws iam get-policy --policy-arn "$POLICY" >/dev/null 2>&1; then
  aws iam create-policy --policy-name "$LAB_NAME-lbc" --policy-document "file://$WORK/lbc-policy.json" --tags Key=samsitconcepts-lab,Value="$LAB_NAME" >/dev/null
else
  [[ "$(aws iam list-policy-tags --policy-arn "$POLICY" --query 'Tags[?Key==`samsitconcepts-lab`].Value | [0]' --output text)" == "$LAB_NAME" ]] || die "IAM policy already exists but is not lab-owned"
fi
eksctl create iamserviceaccount --cluster "$CLUSTER" --region "$AWS_REGION" --namespace kube-system --name aws-load-balancer-controller --role-name "$LAB_NAME-lbc" --attach-policy-arn "$POLICY" --approve
VPC_ID="$(aws eks describe-cluster --name "$CLUSTER" --query cluster.resourcesVpcConfig.vpcId --output text)"
helm repo add eks https://aws.github.io/eks-charts --force-update
helm repo update eks
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller --kube-context "$CONTEXT" -n kube-system --version "$LBC_VERSION" --set clusterName="$CLUSTER" --set serviceAccount.create=false --set serviceAccount.name=aws-load-balancer-controller --set region="$AWS_REGION" --set vpcId="$VPC_ID" --wait --timeout 10m
k apply -f infra/storage.yaml
k create namespace "$NS" --dry-run=client -o yaml | k apply -f -
if ! k -n "$NS" get secret studio-db-auth >/dev/null 2>&1; then
  tmp="$(mktemp)"
  trap 'rm -f "$tmp"' EXIT
  chmod 600 "$tmp"
  python3 -c 'import secrets,sys; sys.stdout.write(secrets.token_urlsafe(36))' > "$tmp"
  k -n "$NS" create secret generic studio-db-auth --from-file=password="$tmp"
  rm -f "$tmp"
  trap - EXIT
fi
k create namespace argocd --dry-run=client -o yaml | k apply -f -
k apply --server-side -n argocd -f "https://raw.githubusercontent.com/argoproj/argo-cd/$ARGOCD_REF/manifests/install.yaml"
k -n argocd rollout status deployment/argocd-server --timeout=600s
k -n argocd rollout status deployment/argocd-repo-server --timeout=600s
k -n argocd rollout status statefulset/argocd-application-controller --timeout=600s
echo "Infrastructure ready. Next: scripts/03-bootstrap.sh"
