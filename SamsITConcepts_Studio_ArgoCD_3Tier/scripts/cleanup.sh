#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
need eksctl kubectl
[[ "${1:-}" == --yes ]] || die "This permanently deletes the lab database, ALB, cluster and all three ECR repositories. Re-run with --yes only after confirming."
echo "Deleting ONLY $LAB_NAME resources in $ACCOUNT_ID/$AWS_REGION"
cluster_list="$(aws eks list-clusters --query "clusters[?@=='$CLUSTER']|[0]" --output text)"
if [[ "$cluster_list" == "$CLUSTER" ]]; then
  cluster_access
  pv="$(k -n "$NS" get pvc studio-data -o jsonpath='{.spec.volumeName}' 2>/dev/null || true)"
  volume=""
  if [[ -n "$pv" ]]; then volume="$(k get "pv/$pv" -o jsonpath='{.spec.csi.volumeHandle}' 2>/dev/null || true)"; fi
  if k -n argocd get application "$ARGO_APP" >/dev/null 2>&1; then
    k -n argocd delete application "$ARGO_APP" --wait=true --timeout=15m
  fi
  # Also handle partially deployed labs. Keep LBC and CSI running until their resources are gone.
  if k get namespace "$NS" >/dev/null 2>&1; then
    k -n "$NS" delete ingress studio-public --ignore-not-found --wait=true --timeout=10m
    k -n "$NS" delete sts studio-db --ignore-not-found --wait=true --timeout=5m
    k delete namespace "$NS" --wait=true --timeout=10m
  fi
  if [[ -n "$pv" ]] && k get "pv/$pv" >/dev/null 2>&1; then k wait --for=delete "pv/$pv" --timeout=10m; fi
  if [[ "$volume" == vol-* ]]; then
    aws ec2 wait volume-deleted --volume-ids "$volume"
  fi
  lb_arn="$(aws elbv2 describe-load-balancers --query "LoadBalancers[?LoadBalancerName==\`$LB_NAME\`].LoadBalancerArn | [0]" --output text)"
  if [[ "$lb_arn" != None && -n "$lb_arn" ]]; then
    echo "Waiting for AWS Load Balancer Controller to finish removing $LB_NAME"
    aws elbv2 wait load-balancers-deleted --load-balancer-arns "$lb_arn"
  fi
  eksctl delete cluster --name "$CLUSTER" --region "$AWS_REGION" --wait
fi
policy="arn:aws:iam::$ACCOUNT_ID:policy/$LAB_NAME-lbc"
if aws iam get-policy --policy-arn "$policy" >/dev/null 2>&1; then
  [[ "$(aws iam list-policy-tags --policy-arn "$policy" --query 'Tags[?Key==`samsitconcepts-lab`].Value | [0]' --output text)" == "$LAB_NAME" ]] || die "Unexpected IAM policy ownership"
  aws iam delete-policy --policy-arn "$policy"
fi
for tier in ui api db; do
  repo="$LAB_NAME-$tier"
  present="$(aws ecr describe-repositories --query "repositories[?repositoryName=='$repo'].repositoryName | [0]" --output text)"
  if [[ "$present" == "$repo" ]]; then
    repo_owned "$repo"
    aws ecr delete-repository --repository-name "$repo" --force >/dev/null
  fi
done
echo "Cleanup commands completed. Verify CloudFormation/EBS/ALB/ECR in the console."
echo "Git repository and local .lab remain for audit; delete them separately if desired."
