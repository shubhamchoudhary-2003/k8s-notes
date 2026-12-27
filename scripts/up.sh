#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

METRICS_SERVER=v0.9.2
CONTEXT=kind-k8s-notes

if ! kind get clusters 2>/dev/null | grep -qx k8s-notes; then
  kind create cluster --config cluster/kind.yaml --wait 120s
fi

kubectl --context "$CONTEXT" apply -f \
  "https://github.com/kubernetes-sigs/metrics-server/releases/download/$METRICS_SERVER/components.yaml"

# kind's kubelets use self-signed certificates. Don't use this flag on a real cluster.
if ! kubectl --context "$CONTEXT" -n kube-system get deployment metrics-server -o yaml | grep -q kubelet-insecure-tls; then
  kubectl --context "$CONTEXT" -n kube-system patch deployment metrics-server --type=json \
    -p '[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'
fi

kubectl --context "$CONTEXT" get nodes
