#!/usr/bin/env bash
# Checks node readiness, DNS and pod-to-pod traffic between all nodes.
# The context is required so this can't run against the wrong cluster by accident.
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <kubectl-context>" >&2
  exit 2
fi

k() { kubectl --context "$CONTEXT" "$@"; }
CONTEXT=$1
NS="smoke-test-$(date +%s)"

k wait --for=condition=Ready nodes --all --timeout=120s
k get nodes -o wide

k create namespace "$NS"
trap 'k delete namespace "$NS" --wait=false' EXIT

k -n "$NS" apply -f - <<'YAML'
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: web
spec:
  selector:
    matchLabels: {app: web}
  template:
    metadata:
      labels: {app: web}
    spec:
      terminationGracePeriodSeconds: 1
      containers:
        - name: web
          image: docker.io/library/busybox:1.37
          command: [sh, -c, 'mkdir -p /www && echo ok > /www/index.html && exec httpd -f -p 8080 -h /www']
          readinessProbe:
            httpGet: {path: /, port: 8080}
---
apiVersion: v1
kind: Service
metadata:
  name: web
spec:
  selector: {app: web}
  ports: [{port: 8080}]
YAML
k -n "$NS" rollout status daemonset/web --timeout=180s

pods=$(k -n "$NS" get pods -l app=web -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.podIP}{" "}{.spec.nodeName}{"\n"}{end}')
failed=0
while read -r pod _ node; do
  while read -r _ ip target; do
    if k -n "$NS" exec "$pod" -- wget -q -T 5 -O /dev/null "http://$ip:8080/" </dev/null; then
      echo "ok   $node -> $target"
    else
      echo "FAIL $node -> $target"
      failed=1
    fi
  done <<<"$pods"
  # A new service needs a moment before it accepts connections, so retry.
  if k -n "$NS" exec "$pod" -- sh -c \
    "for i in 1 2 3 4 5; do wget -q -T 3 -O /dev/null http://web.$NS.svc.cluster.local:8080/ 2>/dev/null && exit 0; sleep 1; done; exit 1" </dev/null; then
    echo "ok   $node -> service through DNS"
  else
    echo "FAIL $node -> service through DNS"
    failed=1
  fi
done <<<"$pods"

exit "$failed"
