#!/usr/bin/env bash
# Applies every lesson to the k8s-notes cluster and checks that it does what the notes say.
set -euo pipefail
cd "$(dirname "$0")/.."

k() { kubectl --context kind-k8s-notes -n notes "$@"; }
pass() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; exit 1; }

eventually() {
  local name=$1 want=$2
  shift 2
  for _ in $(seq 1 60); do
    if [[ "$("$@" 2>/dev/null || true)" == *"$want"* ]]; then
      pass "$name"
      return
    fi
    sleep 2
  done
  fail "$name (wanted: $want)"
}

waiting_reason() {
  k get pod "$1" -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}{.status.containerStatuses[0].lastState.terminated.reason}'
}

kubectl --context kind-k8s-notes apply -f 01-pods/namespace.yaml >/dev/null
eventually "default service account is ready" default k get serviceaccount default -o name
k apply -f 01-pods/pod.yaml >/dev/null
k apply -f 02-workloads -f 03-networking -f 05-storage >/dev/null
k apply -f 07-security/rbac.yaml >/dev/null
k apply -f 08-troubleshooting >/dev/null

k wait --for=condition=Ready pod/hello --timeout=120s >/dev/null && pass "01 pod is ready" || fail "01 pod is ready"
k rollout status deployment/web --timeout=120s >/dev/null && pass "02 deployment rolls out" || fail "02 deployment rolls out"
k rollout status daemonset/node-agent --timeout=120s >/dev/null && pass "02 daemonset runs on the workers" || fail "02 daemonset runs on the workers"
k wait --for=condition=Complete job/one-off --timeout=120s >/dev/null && pass "02 job completes" || fail "02 job completes"
eventually "03 service answers on localhost:8080" "nginx" curl -s -m 3 http://localhost:8080

k apply -f 04-config >/dev/null
k rollout status deployment/web --timeout=120s >/dev/null
eventually "04 page comes from the ConfigMap" "hello from a ConfigMap" curl -s -m 3 http://localhost:8080
[[ "$(k exec deploy/web -- printenv API_KEY)" == "example-only" ]] && pass "04 secret is in the environment" || fail "04 secret is in the environment"

k rollout status statefulset/store --timeout=120s >/dev/null
before=$(k exec store-0 -- wc -l /data/starts.txt | awk '{print $1}')
k delete pod store-0 >/dev/null
k rollout status statefulset/store --timeout=120s >/dev/null
after=$(k exec store-0 -- wc -l /data/starts.txt | awk '{print $1}')
[[ "$after" -gt "$before" ]] && pass "05 data survives a deleted pod" || fail "05 data survives a deleted pod"

eventually "03 web can reach store" "UTC" k exec deploy/web -- wget -qO- -T 3 http://store:8080/starts.txt
hello_to_store() {
  k exec hello -- wget -qO- -T 2 http://store:8080/starts.txt >/dev/null 2>&1 && echo allowed || echo blocked
}
eventually "03 network policy starts blocking other pods" "blocked" hello_to_store
for _ in 1 2 3; do
  [[ "$(hello_to_store)" == blocked ]] || fail "03 network policy keeps blocking"
done
pass "03 network policy keeps blocking"

k apply -f 06-reliability >/dev/null
k rollout status deployment/web --timeout=120s >/dev/null && pass "06 probes pass" || fail "06 probes pass"
eventually "06 autoscaler reads cpu" "True" k get hpa web -o jsonpath='{.status.conditions[?(@.type=="ScalingActive")].status}'
eventually "06 disruption budget allows one eviction" "1" k get pdb web -o jsonpath='{.status.disruptionsAllowed}'

viewer=system:serviceaccount:notes:viewer
[[ "$(k auth can-i list pods --as "$viewer")" == yes ]] && pass "07 viewer can list pods" || fail "07 viewer can list pods"
[[ "$(k auth can-i delete pods --as "$viewer" || true)" == no ]] && pass "07 viewer can't delete pods" || fail "07 viewer can't delete pods"
if k apply -f 07-security/rejected-pod.yaml >/dev/null 2>&1; then
  fail "07 privileged pod is rejected"
fi
pass "07 privileged pod is rejected"

eventually "08 broken-1 can't pull its image" "Pull" waiting_reason broken-1
eventually "08 broken-2 keeps crashing" "Error" waiting_reason broken-2
eventually "08 broken-3 can't be scheduled" "Unschedulable" k get pod broken-3 -o jsonpath='{.status.conditions[?(@.type=="PodScheduled")].reason}'
[[ -z "$(k get endpointslice -l kubernetes.io/service-name=broken-4 -o jsonpath='{.items[*].endpoints[*].addresses[*]}')" ]] && pass "08 broken-4 has no endpoints" || fail "08 broken-4 has no endpoints"

echo "all lessons work"
