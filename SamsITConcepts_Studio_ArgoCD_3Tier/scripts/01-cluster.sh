#!/usr/bin/env bash
source "$(dirname "$0")/common.sh"
need eksctl kubectl
validate_config
if aws eks describe-cluster --name "$CLUSTER" >/dev/null 2>&1; then die "Cluster already exists; do not recreate. Run 02-infra.sh only if this is your new lab cluster."; fi
cat > "$WORK/cluster.yaml" <<YAML
apiVersion: eksctl.io/v1alpha5
kind: ClusterConfig
metadata:
  name: $CLUSTER
  region: $AWS_REGION
  tags:
    samsitconcepts-lab: $LAB_NAME
iam:
  withOIDC: true
vpc:
  nat:
    gateway: Single
managedNodeGroups:
  - name: workers
    instanceType: $NODE_TYPE
    desiredCapacity: 2
    minSize: 2
    maxSize: 2
    privateNetworking: true
    volumeSize: 20
YAML
echo "Creating dedicated billable EKS cluster $CLUSTER in $AWS_REGION ($ACCOUNT_ID)"
eksctl create cluster -f "$WORK/cluster.yaml"
cluster_access
k get nodes -o wide
