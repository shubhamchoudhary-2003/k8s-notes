# Kubernetes notes

My hands-on guide to Kubernetes: eight short lessons that run on a laptop. Each one has working manifests, commands to try, and something to break and fix.

One script applies every lesson to a local cluster and checks that it behaves the way these notes say.

## Start

You need [Docker](https://docs.docker.com/get-started/get-docker/), [kubectl](https://kubernetes.io/docs/tasks/tools/) and [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation). On a Mac: `brew install kubectl kind`.

```bash
./scripts/up.sh     # three-node cluster and metrics-server
./scripts/test.sh   # apply and check every lesson
./scripts/down.sh   # delete the cluster
```

To learn, skip `test.sh` at first. Run `up.sh`, then work through the lessons by hand. The commands below assume this:

```bash
kubectl config use-context kind-k8s-notes
kubectl config set-context --current --namespace=notes
```

## How it fits together

You tell Kubernetes the state you want, and controllers keep working until the cluster matches it. Most of Kubernetes makes sense once you read it that way.

```text
Deployment  ->  ReplicaSet  ->  Pods  ->  containers
                                 ^
Service  --- finds Pods by label-+
```

| Object | Use it for |
|---|---|
| Pod | One running copy of your app |
| Deployment | An app that can run as several identical copies |
| StatefulSet | An app where each copy keeps its own name and disk |
| DaemonSet | One copy on every node, such as a log collector |
| Job, CronJob | Work that finishes, once or on a schedule |
| Service | A fixed address for a changing set of Pods |
| ConfigMap, Secret | Settings kept out of the image |

## Lessons

### 1. Pods and namespaces

```bash
kubectl apply -f 01-pods/namespace.yaml
kubectl apply -f 01-pods/pod.yaml
kubectl get pods -o wide
kubectl describe pod hello
kubectl logs hello
kubectl port-forward pod/hello 9090:8080   # open http://localhost:9090
```

- Use a namespace for each app or team, not `default`.
- A Pod you create directly is not replaced when you delete it. That is why you rarely create Pods yourself.

**Try it:** delete the Pod and watch nothing bring it back.

### 2. Workloads

```bash
kubectl apply -f 02-workloads
kubectl rollout status deployment/web
kubectl scale deployment/web --replicas=4
kubectl set image deployment/web web=nginxinc/nginx-unprivileged:no-such-tag
kubectl rollout undo deployment/web
```

- `maxUnavailable: 0` keeps the old Pods until new ones are ready, so a bad image doesn't take the app down.
- Pin image versions. `latest` can change without you knowing, and makes a rollback unclear.
- `rollout undo` is for emergencies. Afterwards, fix the manifest and apply it, so your files match the cluster.
- The DaemonSet runs on the two workers. The control plane has a taint that keeps ordinary Pods off it.

**Try it:** set the bad image, check the app still answers, then undo it.

### 3. Networking

```bash
kubectl apply -f 03-networking
curl http://localhost:8080
kubectl get endpointslices -l kubernetes.io/service-name=web
```

- A Service finds Pods by label. If the labels don't match, it has no endpoints and requests fail.
- Inside the cluster, use the name: `http://web`, or `http://web.notes` from another namespace.
- `networkpolicy.yaml` lets only `web` Pods reach `store`. By default every Pod can reach every other Pod.
- A policy can take a moment to cover a new Pod. In testing, traffic still got through for about a second, so don't rely on a policy alone.
- For HTTP routing from outside, learn the [Gateway API](https://kubernetes.io/docs/concepts/services-networking/gateway/). The Ingress API still works but is frozen, and the `ingress-nginx` controller is archived.

**Try it:** after lesson 5, call `http://store:8080/starts.txt` from `web` and from `hello`. Only one works.

### 4. Configuration

```bash
kubectl apply -f 04-config
curl http://localhost:8080
kubectl exec deploy/web -- printenv API_KEY
```

- Secrets are base64 encoded, not encrypted, in the API. Limit who can read them, and never commit real ones.
- Environment variables are read once, when the container starts. After changing one, run `kubectl rollout restart deployment/web`.
- Mounted ConfigMap files update on their own after a short delay.

**Try it:** edit the page in `config.yaml`, apply it, and time how long the change takes to appear.

### 5. Storage

```bash
kubectl apply -f 05-storage
kubectl exec store-0 -- cat /data/starts.txt
kubectl delete pod store-0
kubectl exec store-0 -- cat /data/starts.txt
```

- The volume outlives the Pod. `store-0` returns with the same name and the same data.
- Deleting a StatefulSet keeps its volume claims by default, so you don't lose data by accident.
- For a production database, compare a managed service first. Backups and failover are the hard part.

**Try it:** delete the StatefulSet, apply it again, and check the old start times are still there.

### 6. Reliability

```bash
kubectl apply -f 06-reliability
kubectl top pods
kubectl get hpa web --watch
```

| Probe | Question it answers | If it fails |
|---|---|---|
| Startup | Has the app finished starting? | The container is restarted after the limit |
| Readiness | Can it take traffic now? | It is removed from the Service |
| Liveness | Is it stuck? | The container is restarted |

- Don't check the database in a liveness probe. A database outage would then restart every Pod.
- **Requests** decide where a Pod is placed. Going over a memory **limit** gets the container killed.
- The autoscaler compares CPU use with the CPU request, so it does nothing useful without one.
- A disruption budget protects against planned work, such as draining a node. It can't stop a crash.

**Try it:** put load on the app in one terminal and watch the autoscaler in another.

```bash
while true; do curl -s http://localhost:8080 >/dev/null; done
```

### 7. Security

```bash
kubectl apply -f 07-security/rbac.yaml
kubectl auth can-i list pods --as system:serviceaccount:notes:viewer
kubectl auth can-i delete pods --as system:serviceaccount:notes:viewer
kubectl apply -f 07-security/rejected-pod.yaml   # should be refused
```

- Give each app its own service account, with only the permissions it needs.
- The namespace label turns on the `restricted` Pod Security Standard. It refuses Pods that run as root or ask for extra privileges.

**Try it:** read the error for the rejected Pod, then fix the manifest until it is accepted.

### 8. Troubleshooting

```bash
kubectl apply -f 08-troubleshooting
kubectl get pods
kubectl describe pod broken-1
kubectl logs broken-2 --previous
kubectl get events --sort-by=.lastTimestamp
```

Work out what is wrong with each one before opening the answers.

<details>
<summary>Answers</summary>

| Name | What you see | Cause | Fix |
|---|---|---|---|
| `broken-1` | `ImagePullBackOff` | The image tag doesn't exist | Use a real tag, such as `busybox:1.37` |
| `broken-2` | `CrashLoopBackOff` | The app exits because its config file is missing | Mount the config it needs |
| `broken-3` | `Pending` | It asks for 500 CPUs, and no node has that many | Lower the CPU request |
| `broken-4` | Requests to the Service fail | Its selector is `app: website`, but the Pods use `app: web` | Match the labels |

</details>

**Where to look first**

| Symptom | First command |
|---|---|
| `Pending` | `kubectl describe pod NAME`, then read Events |
| `ImagePullBackOff` | `kubectl describe pod NAME`, then check the image name and registry access |
| `CrashLoopBackOff` | `kubectl logs NAME --previous` |
| `OOMKilled` | `kubectl describe pod NAME`, then compare memory use with the limit |
| Service doesn't answer | `kubectl get endpointslices -l kubernetes.io/service-name=NAME` |
| Rollout is stuck | `kubectl rollout status deployment/NAME`, then describe the newest Pod |

## Check yourself

- [ ] Explain why deleting a Deployment's Pod brings back a new one.
- [ ] Release a bad image without downtime, then roll it back.
- [ ] Say when to use a StatefulSet instead of a Deployment.
- [ ] Explain the difference between readiness and liveness.
- [ ] Find out why a Service has no endpoints.
- [ ] Write a Role that can read Pods and nothing else.
- [ ] Fix all four broken examples without the answers.

## Next

1. Gateway API, with one of its [implementations](https://gateway-api.sigs.k8s.io/implementations/)
2. Helm or Kustomize, to manage several environments
3. GitOps with Argo CD or Flux
4. Prometheus and Grafana, for metrics and alerts
5. A managed cluster, such as EKS, GKE or AKS

## Versions

Tested with kind v0.33.0, Kubernetes v1.37.0 and metrics-server v0.9.2.
