# Kubernetes Interview Preparation Guide

A detailed, hands-on guide covering **30 Kubernetes interview questions** across three levels: architecture, deployment and administration, and production troubleshooting. Every answer includes explanations, commands and runnable YAML examples.

## Table of Contents

- [How to use this guide](#how-to-use-this-guide)
- [Lab setup](#lab-setup)
- [Level 1: Architecture and fundamentals](#level-1--architecture-and-fundamentals)
- [Level 2: Deployment and administration](#level-2--deployment-and-administration)
- [Level 3: Production troubleshooting](#level-3--production-troubleshooting)
- [Quick reference cheat sheet](#quick-reference-cheat-sheet)
- [Study plan](#study-plan)

---

## How to use this guide

Priority tags:

| Tag | Meaning |
|-----|---------|
| **Critical** | Almost always asked. Be able to answer without notes and demo it live. |
| **High** | Commonly asked. Know the concept and one concrete example. |
| **Medium** | Asked occasionally. Know the definition and a use case. |

Answer format for interviews: **Definition, how it works, example, failure/edge case.** For troubleshooting, always narrate a **method** (observe, narrow down, fix, verify), not just commands.

## Lab setup

Practice every example locally with [kind](https://kind.sigs.k8s.io/) (Kubernetes in Docker).

```bash
# Install kind and kubectl first, then create a 1 control-plane + 2 worker cluster
cat <<EOF > kind-config.yaml
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
  - role: worker
  - role: worker
EOF

kind create cluster --name interview --config kind-config.yaml
kubectl get nodes
```

Create a practice namespace:

```bash
kubectl create namespace demo
kubectl config set-context --current --namespace=demo
```

---

# Level 1 – Architecture and fundamentals

## 1. Explain Kubernetes architecture. `Critical`

Kubernetes is a distributed system split into a **control plane** (decision making) and **worker nodes** (run workloads).

```
                  ┌─────────────────── Control Plane ───────────────────┐
  kubectl ──────► │ kube-apiserver ◄──► etcd                            │
                  │      ▲                                              │
                  │      ├── kube-scheduler                             │
                  │      └── kube-controller-manager                    │
                  │          (+ cloud-controller-manager)               │
                  └──────────────────────┬──────────────────────────────┘
                                         │
              ┌──────────────────────────┴───────────────────────┐
              ▼                                                  ▼
     ┌──────── Worker Node 1 ────────┐              ┌──────── Worker Node 2 ────────┐
     │ kubelet                       │              │ kubelet                       │
     │ kube-proxy                    │              │ kube-proxy                    │
     │ container runtime (containerd)│              │ container runtime (containerd)│
     │ [Pod] [Pod] [Pod]             │              │ [Pod] [Pod]                   │
     └───────────────────────────────┘              └───────────────────────────────┘
```

**Control plane components**

| Component | Role |
|-----------|------|
| `kube-apiserver` | Single front door. Validates and processes REST requests, handles authN/authZ/admission, and is the **only** component that talks to etcd. |
| `etcd` | Consistent key-value store holding all cluster state. |
| `kube-scheduler` | Watches for unscheduled Pods and picks a node for each. |
| `kube-controller-manager` | Runs controllers (Node, ReplicaSet, Deployment, Endpoints, Job...) that drive actual state toward desired state. |
| `cloud-controller-manager` | Integrates with the cloud provider (load balancers, volumes, node lifecycle). |

**Worker node components**

| Component | Role |
|-----------|------|
| `kubelet` | Node agent. Ensures containers described in PodSpecs are running and healthy; reports status to the API server. |
| `kube-proxy` | Programs iptables/IPVS rules so Service virtual IPs route to Pod endpoints. |
| Container runtime | Runs containers (containerd, CRI-O) via the Container Runtime Interface. |

**See it live**

```bash
kubectl get pods -n kube-system -o wide      # control plane + addons as Pods (kubeadm/kind)
kubectl get componentstatuses                # deprecated, but still shows a quick view
kubectl cluster-info
```

**Interview tip:** Emphasize that every component talks to the API server, never directly to each other, and that the system is **declarative and level-triggered**.

---

## 2. What happens internally when you run `kubectl apply`? `Critical`

```bash
kubectl apply -f deployment.yaml
```

Step by step:

1. **kubectl** reads the manifest, validates it client-side, discovers the API group/version (via discovery), and sends an HTTP `PATCH`/`POST` to the API server. For client-side apply it stores the last applied config in the annotation `kubectl.kubernetes.io/last-applied-configuration`; with server-side apply (`--server-side`) the server tracks field ownership.
2. **API server** runs: **authentication**, **authorization** (RBAC), then **admission control** (mutating webhooks, then schema validation, then validating webhooks, e.g. ResourceQuota, PodSecurity).
3. The object is **persisted to etcd**.
4. The **Deployment controller** (watching via the API server) sees a new Deployment and creates a **ReplicaSet**.
5. The **ReplicaSet controller** sees desired replicas > actual and creates **Pod objects** (still unscheduled, `spec.nodeName` empty).
6. The **scheduler** sees unscheduled Pods, filters nodes (resources, taints, affinity) and scores them, then **binds** the Pod by writing `nodeName`.
7. The **kubelet** on that node sees a Pod assigned to it, calls the **CRI** to pull the image and start containers, sets up volumes and networking (via **CNI**), and reports Pod status back.
8. **kube-proxy / Endpoint controllers** update Services/EndpointSlices once the Pod is Ready.

**Watch it happen**

```bash
kubectl apply -f deployment.yaml
kubectl get events --sort-by=.metadata.creationTimestamp
kubectl get deploy,rs,pods
kubectl apply -f deployment.yaml -v=8   # see the actual HTTP calls
```

---

## 3. Difference between Pod, ReplicaSet and Deployment? `Critical`

| Object | Purpose |
|--------|---------|
| **Pod** | Smallest deployable unit; one or more containers sharing network namespace (same IP) and volumes. Not self-healing if created alone. |
| **ReplicaSet** | Ensures a specified number of identical Pods are running. Replaces failed Pods. Does **not** manage updates. |
| **Deployment** | Manages ReplicaSets and provides declarative updates, rolling updates, rollback and revision history. |

Relationship: `Deployment ──owns──► ReplicaSet ──owns──► Pods`

```yaml
# deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
spec:
  replicas: 3
  selector:
    matchLabels:
      app: web
  template:
    metadata:
      labels:
        app: web
    spec:
      containers:
        - name: nginx
          image: nginx:1.25
          ports:
            - containerPort: 80
```

```bash
kubectl apply -f deployment.yaml
kubectl get deploy,rs,pods -l app=web
kubectl delete pod <one-pod-name>    # ReplicaSet recreates it
kubectl set image deploy/web nginx=nginx:1.26   # new ReplicaSet created, old scaled down
kubectl get rs                        # note the two ReplicaSets
```

**Key point:** a bare Pod that dies stays dead. A Pod owned by a ReplicaSet gets replaced. A Deployment adds safe versioned rollout on top.

---

## 4. What happens when a worker node goes down? `Critical`

Timeline (default settings):

1. The kubelet stops sending **heartbeats** (Lease objects in `kube-node-lease`, plus node status updates).
2. After `node-monitor-grace-period` (default **40s**) the **Node controller** marks the node `Ready=Unknown`/`NotReady`.
3. The control plane adds taints: `node.kubernetes.io/unreachable` and `node.kubernetes.io/not-ready` (`NoExecute`).
4. Pods tolerate these taints for `tolerationSeconds` (default **300s**). After that they are **evicted** (marked for deletion).
5. Controllers (ReplicaSet/Deployment/StatefulSet) create **replacement Pods** which the scheduler places on healthy nodes.
6. Services stop routing to the dead node's Pods once they are not Ready (removed from EndpointSlices).

**Caveats to mention**

- **Pods stay `Terminating`** on an unreachable node because the kubelet cannot confirm deletion. StatefulSet Pods are *not* force-replaced automatically (to avoid two Pods with the same identity). Fix by restoring the node or `kubectl delete pod <name> --force --grace-period=0` after confirming the node is truly gone.
- **PVCs with ReadWriteOnce** may need the volume to detach from the dead node first.
- **DaemonSet** Pods are not rescheduled elsewhere (by design).

**Shorten failover per workload**

```yaml
spec:
  tolerations:
    - key: node.kubernetes.io/unreachable
      operator: Exists
      effect: NoExecute
      tolerationSeconds: 30
    - key: node.kubernetes.io/not-ready
      operator: Exists
      effect: NoExecute
      tolerationSeconds: 30
```

**Simulate it in kind**

```bash
docker stop interview-worker
kubectl get nodes -w
kubectl get pods -o wide -w
```

---

## 5. What is etcd? How do you back it up? `High`

**etcd** is a distributed, strongly consistent key-value store using the **Raft** consensus algorithm. It stores *all* cluster state (objects, secrets, config). Lose etcd without a backup and you lose the cluster's state. Run 3 or 5 members for quorum (`(n/2)+1`).

**Backup with `etcdctl snapshot`** (kubeadm cluster, run on a control-plane node):

```bash
ETCDCTL_API=3 etcdctl snapshot save /backup/etcd-$(date +%F).db \
  --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key

# Verify
ETCDCTL_API=3 etcdctl snapshot status /backup/etcd-2026-01-01.db --write-out=table
```

**Restore**

```bash
ETCDCTL_API=3 etcdctl snapshot restore /backup/etcd-2026-01-01.db \
  --data-dir=/var/lib/etcd-restored

# Then edit /etc/kubernetes/manifests/etcd.yaml so the hostPath volume
# "etcd-data" points to /var/lib/etcd-restored; kubelet restarts etcd.
```

**Best practices**

- Automate snapshots (CronJob/systemd timer), ship them off-cluster, and **test restores**.
- Encrypt secrets at rest (`EncryptionConfiguration`) and protect backups.
- Managed services (EKS/GKE/AKS) handle etcd for you; back up workloads with tools like **Velero** instead.

---

## 6. Difference between Scheduler and Kubelet? `High`

| | **kube-scheduler** | **kubelet** |
|---|---|---|
| Runs on | Control plane | Every node |
| Decides | **Which node** a Pod runs on | **How** to run Pods assigned to its node |
| Input | Unscheduled Pods (`nodeName` empty) | Pods with `nodeName == this node` |
| Output | Writes a **binding** (sets `nodeName`) | Starts/stops containers, runs probes, reports status |
| Phases | Filter (predicates) then Score (priorities) | Pull images, mount volumes, CNI setup, restart policy |

The scheduler never starts a container; the kubelet never chooses a node.

```bash
kubectl describe pod <pod> | grep -A3 Events
# Events: "Scheduled ... Successfully assigned demo/web-xxx to interview-worker"  <- scheduler
#         "Pulling image", "Started container"                                   <- kubelet
```

---

## 7. What is the reconciliation loop? `High`

Kubernetes is **declarative**: you declare *desired state* (`spec`), and controllers continuously compare it to *observed state* (`status`/reality) and act to close the gap.

```
        ┌──────────────┐   observe    ┌───────────────┐
        │ Desired state│─────────────►│  Controller   │
        │   (spec)     │              │ compare & act │
        └──────────────┘              └───────┬───────┘
                ▲                             │ create/update/delete
                └─────── actual state ◄───────┘
```

Pseudo-code of a controller:

```
for {
    desired := getDesiredState()
    actual  := getActualState()
    if desired != actual {
        takeAction(diff(desired, actual))
    }
}
```

It is **level-triggered** (reacts to current state, not just events), so missed events are self-corrected.

**Demo**

```bash
kubectl scale deploy web --replicas=3
kubectl delete pod -l app=web --wait=false     # delete all
kubectl get pods -w                            # ReplicaSet recreates them
```

---

## 8. Difference between static Pods and managed Pods? `Medium`

| | **Static Pod** | **Managed Pod** |
|---|---|---|
| Defined by | YAML file on a node's disk (`/etc/kubernetes/manifests`) | API server object (via Deployment, etc.) |
| Managed by | **kubelet directly** | Controllers + scheduler |
| Scheduler | Not used | Used |
| Self-healing | Kubelet restarts it | Controller replaces it |
| Delete via kubectl | Only deletes the read-only **mirror Pod**; it reappears | Actually deleted |
| Typical use | Control plane components in kubeadm (apiserver, etcd, scheduler, controller-manager) | Applications |

```bash
# On a kubeadm control-plane node
ls /etc/kubernetes/manifests
# etcd.yaml  kube-apiserver.yaml  kube-controller-manager.yaml  kube-scheduler.yaml

# Static pods have the node name appended
kubectl get pods -n kube-system | grep control-plane
```

Static Pods solve the bootstrap problem: you can run the API server as a Pod before an API server exists.

---

## 9. What is a DaemonSet? Where would you use it? `High`

A **DaemonSet** ensures **one Pod runs on every (or selected) node**. New nodes automatically get the Pod; removed nodes' Pods are garbage collected.

**Use cases:** log collectors (Fluent Bit, Filebeat), monitoring agents (node-exporter, Datadog), CNI plugins, `kube-proxy`, storage daemons, security agents.

```yaml
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: node-exporter
spec:
  selector:
    matchLabels:
      app: node-exporter
  updateStrategy:
    type: RollingUpdate
    rollingUpdate:
      maxUnavailable: 1
  template:
    metadata:
      labels:
        app: node-exporter
    spec:
      tolerations:                         # also run on control-plane nodes
        - key: node-role.kubernetes.io/control-plane
          operator: Exists
          effect: NoSchedule
      containers:
        - name: node-exporter
          image: prom/node-exporter:v1.8.1
          ports:
            - containerPort: 9100
              hostPort: 9100
          resources:
            requests: { cpu: 50m, memory: 64Mi }
            limits:   { memory: 128Mi }
```

```bash
kubectl get ds
kubectl get pods -l app=node-exporter -o wide    # one per node
```

Restrict to some nodes with `nodeSelector` or `nodeAffinity`.

---

## 10. Difference between StatefulSet and Deployment? `High`

| Feature | **Deployment** | **StatefulSet** |
|---------|---------------|-----------------|
| Pod names | Random (`web-7d9f-abc12`) | Stable ordinal (`db-0`, `db-1`, `db-2`) |
| Identity | Interchangeable | Stable network identity and storage |
| Storage | Shared/ephemeral | **volumeClaimTemplates**, one PVC per Pod, retained on reschedule |
| Start/stop order | Parallel | Ordered (0, 1, 2...) by default (`podManagementPolicy: OrderedReady`) |
| DNS | Via Service | Needs a **headless Service**: `db-0.db.demo.svc.cluster.local` |
| Use for | Stateless apps | Databases, Kafka, Zookeeper, Elasticsearch |

```yaml
apiVersion: v1
kind: Service
metadata:
  name: db
spec:
  clusterIP: None            # headless
  selector:
    app: db
  ports:
    - port: 5432
---
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: db
spec:
  serviceName: db
  replicas: 3
  selector:
    matchLabels:
      app: db
  template:
    metadata:
      labels:
        app: db
    spec:
      containers:
        - name: postgres
          image: postgres:16
          env:
            - name: POSTGRES_PASSWORD
              value: example        # use a Secret in real life
          volumeMounts:
            - name: data
              mountPath: /var/lib/postgresql/data
  volumeClaimTemplates:
    - metadata:
        name: data
      spec:
        accessModes: ["ReadWriteOnce"]
        resources:
          requests:
            storage: 1Gi
```

```bash
kubectl get pods -l app=db        # db-0, db-1, db-2
kubectl get pvc                   # data-db-0, data-db-1, data-db-2
kubectl delete pod db-1           # comes back as db-1, reattaches data-db-1
```

---

# Level 2 – Deployment and administration

## 11. How do you deploy an application in Kubernetes? `Critical`

A typical production-grade deployment has: **Deployment + Service + ConfigMap/Secret + probes + resources**, optionally an **Ingress** and **HPA**.

```yaml
# app.yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: web-config
data:
  APP_MODE: production
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
  labels: { app: web }
spec:
  replicas: 3
  selector:
    matchLabels: { app: web }
  strategy:
    type: RollingUpdate
    rollingUpdate: { maxSurge: 1, maxUnavailable: 0 }
  template:
    metadata:
      labels: { app: web }
    spec:
      containers:
        - name: web
          image: nginx:1.25
          ports:
            - containerPort: 80
          envFrom:
            - configMapRef: { name: web-config }
          resources:
            requests: { cpu: 100m, memory: 128Mi }
            limits:   { cpu: 500m, memory: 256Mi }
          readinessProbe:
            httpGet: { path: /, port: 80 }
            initialDelaySeconds: 3
            periodSeconds: 5
          livenessProbe:
            httpGet: { path: /, port: 80 }
            initialDelaySeconds: 10
            periodSeconds: 10
---
apiVersion: v1
kind: Service
metadata:
  name: web
spec:
  selector: { app: web }
  ports:
    - port: 80
      targetPort: 80
  type: ClusterIP
```

```bash
kubectl apply -f app.yaml
kubectl rollout status deploy/web
kubectl get all -l app=web
kubectl port-forward svc/web 8080:80 &
curl -s localhost:8080 | head
```

Other ways: `kubectl create deployment` (quick), **Helm** charts, **Kustomize**, and GitOps (Argo CD / Flux) for production.

---

## 12. How do you perform a rolling update? `Critical`

A rolling update replaces Pods gradually so there is no downtime. It is the default Deployment strategy.

```yaml
strategy:
  type: RollingUpdate
  rollingUpdate:
    maxSurge: 25%          # extra Pods allowed above desired count
    maxUnavailable: 0      # never drop below desired count -> zero downtime
```

Trigger it by changing the Pod template (image, env, etc.):

```bash
kubectl set image deployment/web web=nginx:1.26 --record   # or edit YAML and apply
kubectl rollout status deployment/web
kubectl get rs -l app=web -w      # watch new RS scale up, old scale down
```

How it works: a new ReplicaSet is created; Pods are added to it only when previous new Pods pass **readiness**; old Pods are scaled down in step. **Readiness probes are essential**, otherwise traffic hits unready Pods.

Related settings: `minReadySeconds`, `progressDeadlineSeconds` (default 600s, after which the rollout is marked failed), `revisionHistoryLimit`.

Alternatives: **Recreate** strategy (downtime, for apps that cannot run two versions), **blue/green** and **canary** (via Argo Rollouts, Istio, or two Deployments).

---

## 13. How do you roll back a failed deployment? `Critical`

```bash
kubectl rollout status deploy/web          # hangs / reports failure
kubectl rollout history deploy/web         # list revisions
kubectl rollout history deploy/web --revision=2   # inspect a revision

kubectl rollout undo deploy/web                    # back to previous revision
kubectl rollout undo deploy/web --to-revision=2    # back to specific revision

kubectl rollout status deploy/web          # confirm recovery
```

**Example failure and fix**

```bash
kubectl set image deploy/web web=nginx:does-not-exist
kubectl rollout status deploy/web --timeout=60s
# error: timed out waiting for the condition
kubectl get pods        # new Pod: ImagePullBackOff, old Pods still serving (maxUnavailable: 0)
kubectl rollout undo deploy/web
```

Notes:

- Rollback restores the previous **Pod template**; it does not roll back data/schema or ConfigMaps.
- Keep enough history: `spec.revisionHistoryLimit` (default 10).
- Better: use `kubectl rollout pause/resume`, automated checks, and GitOps (`git revert`).

---

## 14. How do you scale Pods manually? `High`

```bash
kubectl scale deployment web --replicas=5
kubectl scale deployment web --replicas=0         # stop everything, keep config
kubectl scale --replicas=3 -f app.yaml
kubectl scale deploy/web --current-replicas=3 --replicas=5   # conditional

# Or edit the manifest / patch
kubectl patch deploy web -p '{"spec":{"replicas":4}}'
```

Verify: `kubectl get deploy web` (READY column) and `kubectl get pods -l app=web`.

Note: if an **HPA** manages the Deployment, manual changes get overwritten. Automatic scaling:

```bash
kubectl autoscale deployment web --cpu-percent=70 --min=2 --max=10
kubectl get hpa
```

(Requires `metrics-server` and CPU **requests** to be set.) Node-level scaling is done by Cluster Autoscaler or Karpenter.

---

## 15. Difference between requests and limits? `Critical`

| | **Requests** | **Limits** |
|---|---|---|
| Meaning | Guaranteed/reserved minimum | Maximum allowed |
| Used by | **Scheduler** (node must have this much unreserved) | **kubelet/runtime** (cgroups) |
| CPU exceeded | n/a | Container is **throttled** |
| Memory exceeded | n/a | Container is **OOMKilled** |

```yaml
resources:
  requests:
    cpu: 250m          # 0.25 core
    memory: 256Mi
  limits:
    cpu: 500m
    memory: 512Mi
```

**QoS classes** (determine eviction order under node pressure):

| Class | Condition |
|-------|-----------|
| **Guaranteed** | requests == limits for all containers (CPU and memory) |
| **Burstable** | At least one request/limit set, but not equal |
| **BestEffort** | No requests or limits; evicted first |

```bash
kubectl describe pod web-xxx | grep -i "QoS"
kubectl top pod                                   # needs metrics-server
kubectl describe node <node> | grep -A8 "Allocated resources"
```

Good practice: always set **memory request = limit** (memory is not compressible) and consider leaving CPU limits loose or off to avoid throttling, while always setting CPU requests. Enforce defaults with **LimitRange** and caps with **ResourceQuota**.

---

## 16. What are liveness and readiness probes? `Critical`

| Probe | Question it answers | On failure |
|-------|--------------------|-----------|
| **Liveness** | "Is the container stuck/dead?" | Kubelet **restarts** the container |
| **Readiness** | "Can it serve traffic now?" | Pod **removed from Service endpoints** (no restart) |
| **Startup** | "Has a slow app finished starting?" | Disables liveness/readiness until success; kills if it never succeeds |

```yaml
containers:
  - name: api
    image: myapi:1.0
    startupProbe:
      httpGet: { path: /healthz, port: 8080 }
      failureThreshold: 30
      periodSeconds: 10           # up to 300s to start
    livenessProbe:
      httpGet: { path: /healthz, port: 8080 }
      periodSeconds: 10
      timeoutSeconds: 2
      failureThreshold: 3
    readinessProbe:
      httpGet: { path: /ready, port: 8080 }
      periodSeconds: 5
      failureThreshold: 3
```

Probe types: `httpGet`, `tcpSocket`, `exec`, `grpc`.

**Pitfalls**

- Liveness probe that checks dependencies (DB) can cause **restart storms**; keep it light.
- Too-aggressive `initialDelaySeconds`/timeouts cause **CrashLoopBackOff**.
- Missing readiness probe means traffic during startup and rollout errors.

```bash
kubectl describe pod <pod> | grep -iE "liveness|readiness|unhealthy"
```

---

## 17. How do you manage environment variables? `High`

Four main ways:

```yaml
containers:
  - name: app
    image: myapp:1.0
    env:
      # 1. Literal
      - name: LOG_LEVEL
        value: "info"
      # 2. From a ConfigMap key
      - name: APP_MODE
        valueFrom:
          configMapKeyRef:
            name: app-config
            key: APP_MODE
      # 3. From a Secret key
      - name: DB_PASSWORD
        valueFrom:
          secretKeyRef:
            name: db-secret
            key: password
      # 4. Downward API (Pod metadata)
      - name: POD_NAME
        valueFrom:
          fieldRef:
            fieldPath: metadata.name
    # Load every key of a ConfigMap/Secret as env vars
    envFrom:
      - configMapRef:
          name: app-config
```

Create a ConfigMap:

```bash
kubectl create configmap app-config --from-literal=APP_MODE=production --from-env-file=.env
kubectl exec deploy/web -- env | sort
```

Notes:

- Env vars are read **at container start**. Changing a ConfigMap does **not** update running Pods' env; restart with `kubectl rollout restart deploy/web`. ConfigMaps mounted as **volumes** are updated eventually (not with `subPath`).
- For many environments use **Helm values** or **Kustomize** overlays.

---

## 18. How do you manage application secrets? `High`

```bash
kubectl create secret generic db-secret \
  --from-literal=username=admin \
  --from-literal=password='S3cr3t!'
```

```yaml
# Consume as env var
env:
  - name: DB_PASSWORD
    valueFrom:
      secretKeyRef: { name: db-secret, key: password }

# Or mount as files (preferred; can be rotated)
volumes:
  - name: creds
    secret:
      secretName: db-secret
containers:
  - name: app
    volumeMounts:
      - { name: creds, mountPath: /etc/creds, readOnly: true }
```

**Important:** Secrets are only **base64-encoded, not encrypted** by default.

```bash
kubectl get secret db-secret -o jsonpath='{.data.password}' | base64 -d
```

**Hardening checklist**

1. Enable **encryption at rest** for etcd (`EncryptionConfiguration`, or KMS provider).
2. Restrict access with **RBAC** (limit `get/list` on secrets).
3. Prefer **external secret managers**: HashiCorp Vault, AWS Secrets Manager / Azure Key Vault via **External Secrets Operator** or the **Secrets Store CSI Driver**.
4. For GitOps, use **Sealed Secrets** or **SOPS**; never commit plain Secrets.
5. Mount as files rather than env vars (env vars leak in logs and crash dumps).
6. Rotate regularly and audit access.

---

## 19. How do you schedule Pods on particular nodes? `High`

From simplest to most flexible:

**1. nodeSelector**

```bash
kubectl label node interview-worker disktype=ssd
```
```yaml
spec:
  nodeSelector:
    disktype: ssd
```

**2. Node affinity** (expressive, soft or hard)

```yaml
spec:
  affinity:
    nodeAffinity:
      requiredDuringSchedulingIgnoredDuringExecution:
        nodeSelectorTerms:
          - matchExpressions:
              - key: topology.kubernetes.io/zone
                operator: In
                values: [us-east-1a, us-east-1b]
      preferredDuringSchedulingIgnoredDuringExecution:
        - weight: 50
          preference:
            matchExpressions:
              - { key: disktype, operator: In, values: [ssd] }
```

**3. Pod affinity / anti-affinity** (relative to other Pods), e.g. spread replicas across nodes:

```yaml
spec:
  affinity:
    podAntiAffinity:
      requiredDuringSchedulingIgnoredDuringExecution:
        - labelSelector:
            matchLabels: { app: web }
          topologyKey: kubernetes.io/hostname
```

**4. Taints and tolerations** (nodes repel Pods unless tolerated)

```bash
kubectl taint nodes interview-worker2 dedicated=gpu:NoSchedule
```
```yaml
spec:
  tolerations:
    - key: dedicated
      operator: Equal
      value: gpu
      effect: NoSchedule
```

**5. Topology spread constraints** for even zone/node distribution

```yaml
spec:
  topologySpreadConstraints:
    - maxSkew: 1
      topologyKey: topology.kubernetes.io/zone
      whenUnsatisfiable: ScheduleAnyway
      labelSelector:
        matchLabels: { app: web }
```

**6. `nodeName`** bypasses the scheduler (rarely appropriate).

Remember: a taint **keeps others off**; it does not **attract** a Pod. Combine taint + nodeSelector/affinity for dedicated nodes.

---

## 20. How do you perform Kubernetes version upgrades? `High`

Rules: upgrade **one minor version at a time** (1.29 → 1.30 → 1.31), **control plane first, then nodes**; kubelet may be up to 3 minor versions older than the API server (since v1.28) but never newer; check **deprecated APIs** and release notes first.

**Pre-flight**

```bash
kubectl version
kubectl get nodes
# Check deprecated API usage (e.g. with pluto or kubent)
pluto detect-all-in-cluster
# Back up etcd (see Q5) and critical manifests
```

**kubeadm upgrade flow**

```bash
# --- First control-plane node ---
apt-get update && apt-cache madison kubeadm
apt-mark unhold kubeadm && apt-get install -y kubeadm=1.30.x-* && apt-mark hold kubeadm
kubeadm upgrade plan
kubeadm upgrade apply v1.30.x

# Upgrade kubelet/kubectl
kubectl drain cp1 --ignore-daemonsets
apt-get install -y kubelet=1.30.x-* kubectl=1.30.x-*
systemctl daemon-reload && systemctl restart kubelet
kubectl uncordon cp1

# --- Other control-plane nodes ---
kubeadm upgrade node

# --- Each worker node, one at a time ---
kubectl drain worker1 --ignore-daemonsets --delete-emptydir-data
# on worker1: upgrade kubeadm, run `kubeadm upgrade node`, upgrade kubelet, restart
kubectl uncordon worker1
```

**Production safeguards:** PodDisruptionBudgets so `drain` does not take down all replicas, enough spare capacity, a staging cluster rehearsal, and a rollback plan (etcd snapshot).

```yaml
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: web-pdb
spec:
  minAvailable: 2
  selector:
    matchLabels: { app: web }
```

**Managed clusters:** EKS/GKE/AKS upgrade the control plane via console/CLI; then upgrade node groups (rolling replace or blue/green node pools). Upgrade add-ons (CNI, CoreDNS, kube-proxy) too.

---

# Level 3 – Production troubleshooting

## General troubleshooting method

```
1. What is the symptom?        kubectl get pods -o wide
2. What does Kubernetes say?   kubectl describe <resource>   (Events section!)
3. What does the app say?      kubectl logs <pod> [--previous] [-c container]
4. Is it the node/network?     kubectl get nodes, kubectl top, kubectl get events -A
5. Fix, then verify.           kubectl rollout status, kubectl get pods -w
```

Most-used commands:

```bash
kubectl get events -A --sort-by=.lastTimestamp | tail -30
kubectl describe pod <pod>
kubectl logs <pod> --previous
kubectl exec -it <pod> -- sh
kubectl debug -it <pod> --image=busybox --target=<container>    # ephemeral debug container
kubectl get pod <pod> -o yaml
```

---

## 21. Pod is stuck in Pending. How do you troubleshoot?

**Meaning:** the Pod was accepted but not scheduled to a node, or its volumes/images are not ready yet.

```bash
kubectl describe pod <pod>      # read Events at the bottom
```

| Event message | Cause | Fix |
|---------------|-------|-----|
| `0/3 nodes are available: 3 Insufficient cpu/memory` | Requests exceed free capacity | Lower requests, add nodes, free resources; check `kubectl describe node` |
| `node(s) had untolerated taint {...}` | Taints | Add toleration or remove taint |
| `node(s) didn't match Pod's node affinity/selector` | Wrong labels | Fix `nodeSelector`/affinity or label nodes |
| `pod has unbound immediate PersistentVolumeClaims` | PVC Pending (no PV/StorageClass) | `kubectl get pvc,pv,sc`; fix StorageClass/provisioner |
| `didn't match pod anti-affinity rules` | Too strict anti-affinity | Relax rules/add nodes |
| `exceeded quota` | ResourceQuota in namespace | `kubectl describe quota` |
| No events at all | Scheduler down | `kubectl get pods -n kube-system \| grep scheduler` |

**Example**

```yaml
resources:
  requests: { cpu: "64", memory: 512Gi }   # impossible request
```
```bash
kubectl describe pod big-pod | tail
# Warning FailedScheduling  0/3 nodes are available: 3 Insufficient cpu.
kubectl describe nodes | grep -A6 "Allocated resources"
```

Also check cordoned nodes: `kubectl get nodes` (`SchedulingDisabled`) and fix with `kubectl uncordon`.

---

## 22. Pod is in CrashLoopBackOff. What will you check?

**Meaning:** the container starts, exits, and the kubelet restarts it with exponentially increasing back-off (10s, 20s... up to 5m).

```bash
kubectl get pod <pod>                     # RESTARTS count
kubectl logs <pod> --previous             # logs of the crashed instance
kubectl describe pod <pod>                # Last State, Exit Code, Reason
```

Look at **Last State → Exit Code**:

| Exit code | Typical cause |
|-----------|---------------|
| `1` | Application error (bad config, missing env var, exception) |
| `126/127` | Command not executable / not found (wrong `command`/`args` or image) |
| `137` | SIGKILL: **OOMKilled** or killed by failing liveness probe |
| `139` | Segmentation fault |
| `143` | SIGTERM (graceful stop) |
| `0` | Process exits normally (container is not a long-running process; wrong `restartPolicy`/command) |

**Checklist**

1. App logs: missing config/Secret/ConfigMap, DB connection failure, port already in use.
2. Wrong `command`/`args`/entrypoint.
3. **Liveness probe failing** (events show `Liveness probe failed`); loosen it or add `startupProbe`.
4. Memory limit too low (OOMKilled, see Q27).
5. Permissions: read-only filesystem, `securityContext`, volume mount errors.
6. Dependency unavailable at startup (use retry logic or init containers).

**Debug when the container exits instantly**

```bash
kubectl run debug --image=<same-image> --command -- sleep 3600
kubectl exec -it debug -- sh                 # run the entrypoint manually
# or override the command in a copy of the Pod
kubectl debug <pod> -it --copy-to=debug-copy --container=app -- sh
```

---

## 23. Pod is showing ImagePullBackOff. How do you fix it?

**Meaning:** the kubelet cannot pull the image (`ErrImagePull`, then back-off).

```bash
kubectl describe pod <pod> | sed -n '/Events/,$p'
```

| Event | Cause | Fix |
|-------|-------|-----|
| `manifest unknown` / `not found` | Wrong image name or **tag** | Correct `image:` (typos, missing tag) |
| `pull access denied` / `unauthorized` | Private registry without credentials | Create and reference an `imagePullSecret` |
| `no such host` / `i/o timeout` | DNS/network/proxy/firewall from node | Test from node: `crictl pull <image>` or `curl` the registry |
| `toomanyrequests` | Docker Hub rate limit | Authenticate or mirror images to a private registry |
| `exec format error` (after pull) | Wrong CPU architecture (arm64 vs amd64) | Use multi-arch image |

**Private registry example**

```bash
kubectl create secret docker-registry regcred \
  --docker-server=registry.example.com \
  --docker-username=user \
  --docker-password='pass' \
  --docker-email=me@example.com
```
```yaml
spec:
  imagePullSecrets:
    - name: regcred
  containers:
    - name: app
      image: registry.example.com/team/app:1.4.2
```

Or attach it to the ServiceAccount so all Pods use it:

```bash
kubectl patch sa default -p '{"imagePullSecrets":[{"name":"regcred"}]}'
```

Avoid `:latest` in production; use immutable tags or digests. Check `imagePullPolicy`.

---

## 24. Application Pods are Running but users cannot access the application.

Walk the request path from the outside in, or inside out:

```
User → DNS → LB/Ingress → Service → Endpoints → Pod → Container port → App
```

**Step 1: Is the Pod actually healthy and listening?**

```bash
kubectl get pods -o wide            # READY 1/1?
kubectl logs <pod>
kubectl exec -it <pod> -- sh -c 'ss -tlnp || netstat -tlnp'   # listening on 0.0.0.0, not 127.0.0.1?
kubectl port-forward pod/<pod> 8080:<containerPort>
curl localhost:8080                  # works => app OK, problem is networking
```

Common: app binds to `127.0.0.1` instead of `0.0.0.0`.

**Step 2: Service and Endpoints**

```bash
kubectl get svc web -o wide
kubectl get endpoints web           # EMPTY? -> selector/readiness issue (see Q30)
kubectl describe svc web            # port vs targetPort correct?
```

**Step 3: Test from inside the cluster**

```bash
kubectl run tmp --rm -it --image=nicolaka/netshoot -- bash
curl -sv http://web.demo.svc.cluster.local:80
```
Works inside but not outside means Ingress/LoadBalancer/NodePort/firewall.

**Step 4: Ingress / LoadBalancer**

```bash
kubectl get ingress; kubectl describe ingress web
kubectl get pods -n ingress-nginx; kubectl logs -n ingress-nginx deploy/ingress-nginx-controller
kubectl get svc -A | grep LoadBalancer     # EXTERNAL-IP <pending>?
```
Check host/path rules, `ingressClassName`, TLS secret, backend service name/port, DNS record, cloud security groups.

**Step 5: NetworkPolicy and others**

```bash
kubectl get networkpolicy -A
```
A default-deny policy may block ingress. Also check Service type (`ClusterIP` is not reachable externally), NodePort range 30000-32767 and firewall rules.

**Quick decision table**

| Finding | Likely cause |
|---------|-------------|
| `port-forward` to Pod fails | App/container issue |
| Pod OK, Service fails | Selector/port/Endpoints mismatch |
| Service OK in cluster, fails outside | Ingress/LB/NodePort/DNS/firewall |
| Intermittent failures | Some Pods unready; readiness probe; resource limits |

---

## 25. One worker node is NotReady. How do you investigate?

```bash
kubectl get nodes
kubectl describe node <node>      # Conditions, Taints, Events, Allocatable
```

Check **Conditions**: `Ready`, `MemoryPressure`, `DiskPressure`, `PIDPressure`, `NetworkUnavailable`.

SSH to the node:

```bash
systemctl status kubelet
journalctl -u kubelet -n 200 --no-pager     # kubelet errors
systemctl status containerd                 # container runtime
crictl ps; crictl info
df -h; df -i                                # disk/inode exhaustion (/var/lib/kubelet, /var/lib/containerd)
free -m; top                                # memory/CPU pressure
dmesg | tail; journalctl -k | grep -i oom
ping <api-server-ip>; curl -k https://<api-server>:6443/healthz   # connectivity
timedatectl                                 # clock skew breaks certificates
```

**Common causes and fixes**

| Cause | Fix |
|-------|-----|
| kubelet stopped/crashed | `systemctl restart kubelet`; read logs for root cause |
| Container runtime down | Restart containerd; check disk |
| Disk full (`DiskPressure`) | Clean images (`crictl rmi --prune`), logs; expand disk |
| Memory pressure | Find noisy Pods; set limits; add capacity |
| CNI plugin broken (`NetworkUnavailable`) | Check CNI DaemonSet Pod on that node, `/etc/cni/net.d` |
| Expired kubelet client certificates | `kubeadm certs renew`; restart kubelet |
| Network partition / firewall to API server | Fix routing, security groups, port 6443/10250 |
| VM/instance down (cloud) | Check instance status; replace node |

If the node cannot be recovered quickly: **cordon and drain**, then replace.

```bash
kubectl cordon <node>
kubectl drain <node> --ignore-daemonsets --delete-emptydir-data --force
# After repair
kubectl uncordon <node>
```

---

## 26. Application is restarting frequently. How do you find the reason?

```bash
kubectl get pods                                    # RESTARTS column
kubectl describe pod <pod>                          # Last State: Reason / Exit Code / Finished
kubectl logs <pod> --previous                       # last crashed container
kubectl get events --field-selector involvedObject.name=<pod>
kubectl get pod <pod> -o jsonpath='{.status.containerStatuses[*].lastState}'
```

**Triage by `Reason`**

| Reason | Meaning | Next step |
|--------|---------|-----------|
| `OOMKilled` | Exceeded memory limit | Q27 |
| `Error` (exit 1, etc.) | App crashed | Read logs; check config, dependencies |
| `Completed` (exit 0) | Process ended | Wrong entrypoint, or should be a Job |
| Liveness probe failures in events | Kubelet killed the container | Tune probe (`timeoutSeconds`, `failureThreshold`), add startupProbe, check app latency |
| `Evicted` | Node pressure | `kubectl describe node`; set requests/limits |
| Node-level: Pod rescheduled | Node issue or spot/preemptible reclaim | Check node events and age |

**Also check**

- Restart pattern: at startup (config/dependency), after hours (memory leak), at regular intervals (cron, probe, cert expiry).
- Recent changes: `kubectl rollout history deploy/<name>`, image tag, ConfigMap changes.
- Metrics: `kubectl top pod --containers`, Prometheus `container_memory_working_set_bytes`, `kube_pod_container_status_restarts_total`.
- Centralized logs (Loki/ELK) to see logs across restarts.

---

## 27. Pod is getting OOMKilled. What is your approach?

**Confirm**

```bash
kubectl describe pod <pod>
#   Last State:   Terminated
#     Reason:     OOMKilled
#     Exit Code:  137
kubectl get pod <pod> -o jsonpath='{.status.containerStatuses[0].lastState.terminated.reason}'
```

Two kinds of OOM: **container limit** hit (cgroup OOM, Pod-level) versus **node** out of memory (kubelet evicts BestEffort/Burstable Pods; kernel OOM killer). Check `kubectl describe node` and `dmesg`.

**Investigate**

```bash
kubectl top pod <pod> --containers          # current usage vs limit
kubectl get pod <pod> -o jsonpath='{.spec.containers[*].resources}'
```

Use historical metrics (Prometheus/Grafana): is usage a steady climb (**leak**) or a spike (large request, batch job, cache)?

**Fix options**

1. **Raise the limit/request** if the workload legitimately needs more (right-size using p95/p99 usage plus headroom; VPA can recommend).
2. **Fix the application**: memory leak, unbounded cache/queue, loading whole files in memory, too many threads.
3. **Runtime tuning:**
   - Java: `-XX:MaxRAMPercentage=75` (heap must be below the container limit; remember metaspace/threads).
   - Node.js: `--max-old-space-size`.
   - Go: `GOMEMLIMIT`.
4. Reduce per-Pod concurrency and scale out horizontally.
5. Set requests = limits for critical Pods for **Guaranteed** QoS.

```yaml
resources:
  requests: { memory: 512Mi }
  limits:   { memory: 768Mi }
env:
  - name: JAVA_TOOL_OPTIONS
    value: "-XX:MaxRAMPercentage=70"
```

**Reproduce quickly**

```yaml
apiVersion: v1
kind: Pod
metadata: { name: oom-demo }
spec:
  containers:
    - name: stress
      image: polinux/stress
      command: ["stress"]
      args: ["--vm", "1", "--vm-bytes", "200M", "--vm-hang", "1"]
      resources:
        limits: { memory: 100Mi }
```
```bash
kubectl apply -f oom-demo.yaml && kubectl get pod oom-demo -w
```

---

## 28. Application is running slowly. How do you troubleshoot CPU and memory?

**1. Measure resource usage**

```bash
kubectl top nodes
kubectl top pods -A --sort-by=cpu | head
kubectl top pod <pod> --containers
kubectl describe node <node> | grep -A10 "Allocated resources"   # overcommit?
```

**2. CPU throttling (very common cause of latency)**

A container using its **limit** is throttled even if the node has idle CPU.

```bash
# On the node / via cadvisor metrics (Prometheus)
rate(container_cpu_cfs_throttled_periods_total[5m]) /
rate(container_cpu_cfs_periods_total[5m])
```
Fix: raise or remove CPU limits, increase requests, scale out with HPA.

**3. Memory**

- Usage near limit: GC thrashing, swapping-like behavior, or approaching OOM.
- Check for leaks via trending memory and restart counts.

**4. Node-level contention**

```bash
kubectl get pods -A -o wide --field-selector spec.nodeName=<node>   # noisy neighbors
# On node: top, iostat -x 1, vmstat 1
```
Look at BestEffort/Burstable Pods stealing resources, and disk I/O or network saturation.

**5. Application and dependencies**

- Slow DB queries, external API latency, connection pool exhaustion, too few replicas.
- Check readiness: unready Pods concentrate load on remaining Pods.
- Use `kubectl exec` + `curl -w '%{time_total}'`, tracing (Jaeger/OpenTelemetry) and APM.

**6. Actions**

| Finding | Action |
|---------|--------|
| High CPU, throttled | Increase limits/requests; HPA |
| High memory, near limit | Increase limit; fix leak; tune runtime |
| Node saturated | Add nodes; spread Pods (topology spread, anti-affinity) |
| Few replicas under load | `kubectl scale` / HPA |
| Slow dependency | Fix downstream; add caching, timeouts, retries |

```bash
kubectl autoscale deploy web --cpu-percent=60 --min=3 --max=15
```

---

## 29. DNS resolution is failing between Pods. What do you check?

Kubernetes DNS is served by **CoreDNS** (Service `kube-dns` in `kube-system`). Pod name format: `<svc>.<namespace>.svc.cluster.local`.

**1. Reproduce from a Pod**

```bash
kubectl run dnsutils --rm -it --image=registry.k8s.io/e2e-test-images/jessie-dnsutils:1.3 -- bash
nslookup kubernetes.default
nslookup web.demo.svc.cluster.local
cat /etc/resolv.conf
# nameserver 10.96.0.10
# search demo.svc.cluster.local svc.cluster.local cluster.local
# options ndots:5
```

**2. CoreDNS health**

```bash
kubectl get pods -n kube-system -l k8s-app=kube-dns -o wide
kubectl logs -n kube-system -l k8s-app=kube-dns
kubectl get svc,endpoints -n kube-system kube-dns       # endpoints present?
kubectl get cm coredns -n kube-system -o yaml           # Corefile (forward, loop, etc.)
```

**3. Common causes**

| Symptom | Cause | Fix |
|---------|-------|-----|
| Cluster names fail, external works | CoreDNS down / no endpoints | Restart/scale CoreDNS; check resources |
| `connection timed out; no servers` | Pod cannot reach kube-dns IP | CNI or kube-proxy issue; **NetworkPolicy** blocking UDP/TCP 53 to `kube-system` |
| External names fail only | CoreDNS `forward` upstream broken | Fix upstream resolver in Corefile / node `/etc/resolv.conf` |
| `NXDOMAIN` for a Service | Wrong name/namespace, Service not existing | Use FQDN; `kubectl get svc -A` |
| Intermittent / slow | `ndots:5` causing many search-domain lookups; CoreDNS overloaded; conntrack race | Use FQDNs with trailing dot, tune `ndots`, enable **NodeLocal DNSCache**, scale CoreDNS |
| CoreDNS `CrashLoopBackOff` with "loop detected" | Corefile forwards to itself | Fix `forward . /etc/resolv.conf` upstream (node resolv.conf pointing to 127.0.0.53) |
| Pod uses custom `dnsPolicy` | `Default`/`None` bypasses cluster DNS | Use `ClusterFirst` |

**Allow DNS in a default-deny policy**

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: kube-system
      ports:
        - { protocol: UDP, port: 53 }
        - { protocol: TCP, port: 53 }
```

Verify connectivity to the DNS IP directly: `nc -vz 10.96.0.10 53` (TCP) or `dig @10.96.0.10 kubernetes.default.svc.cluster.local`.

---

## 30. How do you troubleshoot a Service with no endpoints?

```bash
kubectl get endpoints web        # ENDPOINTS: <none>
kubectl get endpointslices -l kubernetes.io/service-name=web
kubectl describe svc web         # check Selector and Endpoints fields
```

A Service gets endpoints only for Pods that: (1) **match its selector**, (2) are in the **same namespace**, and (3) are **Ready**.

**Step 1: Does the selector match any Pods?**

```bash
kubectl get svc web -o jsonpath='{.spec.selector}'          # {"app":"web"}
kubectl get pods -l app=web --show-labels                   # any results?
```

Typical bug:

```yaml
# Service
selector:
  app: web
# Pod template labels
labels:
  app: webapp        # <- mismatch, no endpoints
```

**Step 2: Are matching Pods Ready?**

```bash
kubectl get pods -l app=web            # READY 0/1?
kubectl describe pod <pod>             # Readiness probe failed
```
Fix the readiness probe path/port or the application. Unready Pods are removed from endpoints (`kubectl get endpoints web -o yaml` shows `notReadyAddresses`).

**Step 3: Ports**

`targetPort` must match the **container port** the app listens on (or a named port). A wrong targetPort still creates endpoints but gives connection refused.

```yaml
ports:
  - port: 80
    targetPort: 8080     # app listens on 8080
```

**Step 4: Other causes**

- Pods in a different namespace than the Service.
- Pods not running yet (Pending, CrashLoopBackOff).
- Service has **no selector** (manual Endpoints/EndpointSlice needed, e.g. for external services).
- `kube-controller-manager` (endpoints controller) not running: `kubectl get pods -n kube-system`.
- Headless services with `publishNotReadyAddresses` expectations.

**Fix and verify**

```bash
kubectl label pod <pod> app=web --overwrite     # quick test (permanent fix is in the Deployment template)
kubectl get endpoints web -w
kubectl run tmp --rm -it --image=busybox -- wget -qO- http://web
```

---

# Quick reference cheat sheet

```bash
# Inspect
kubectl get pods -A -o wide
kubectl describe pod <pod>
kubectl logs <pod> -c <container> --previous -f
kubectl get events -A --sort-by=.lastTimestamp
kubectl top nodes|pods
kubectl api-resources; kubectl explain pod.spec.containers

# Change
kubectl apply -f file.yaml
kubectl set image deploy/web web=nginx:1.26
kubectl scale deploy/web --replicas=5
kubectl rollout status|history|undo|restart deploy/web
kubectl edit deploy/web
kubectl delete pod <pod> --grace-period=0 --force

# Debug
kubectl exec -it <pod> -- sh
kubectl debug -it <pod> --image=busybox --target=<container>
kubectl port-forward svc/web 8080:80
kubectl run tmp --rm -it --image=nicolaka/netshoot -- bash

# Nodes
kubectl cordon|uncordon <node>
kubectl drain <node> --ignore-daemonsets --delete-emptydir-data
kubectl taint nodes <node> key=value:NoSchedule

# Auth
kubectl auth can-i create pods --as=system:serviceaccount:demo:default
```

**Pod status quick map**

| Status | First command | Usual root cause |
|--------|---------------|------------------|
| `Pending` | `describe pod` | Resources, taints, PVC, quota |
| `ContainerCreating` (stuck) | `describe pod` | CNI, volume mount, image pull |
| `ImagePullBackOff` | `describe pod` | Image name/tag, registry auth |
| `CrashLoopBackOff` | `logs --previous` | App error, bad config, probe |
| `OOMKilled` | `describe pod` | Memory limit too low / leak |
| `Evicted` | `describe node` | Node pressure |
| `Running` but unreachable | `get endpoints` | Selector, readiness, ports, network |
| `Terminating` (stuck) | `describe pod` | Finalizers, dead node, volume detach |

---

# Study plan

| Day | Focus | Hands-on |
|-----|-------|----------|
| 1 | Q1-Q4: architecture, `apply` flow, workload objects | Build kind cluster; trace events during `apply` |
| 2 | Q5-Q10: etcd, scheduler/kubelet, DaemonSet, StatefulSet | Take an etcd snapshot; deploy a StatefulSet |
| 3 | Q11-Q16: deploy, rolling update, rollback, resources, probes | Break and roll back a deployment |
| 4 | Q17-Q20: config, secrets, scheduling, upgrades | Taints, affinity, PDB, drain a node |
| 5 | Q21-Q25: Pending, CrashLoop, ImagePull, access, NotReady | Intentionally create each failure and fix it |
| 6 | Q26-Q30: restarts, OOM, performance, DNS, endpoints | Reproduce the OOM and Service selector mismatch |
| 7 | Mock interview | Explain each answer aloud in 2 minutes with a live demo |

**Interview delivery tips**

- Use the structure: *concept, internal flow, example command, gotcha*.
- For troubleshooting, state your method first (events, logs, node, network), then dive into specifics.
- Mention production concerns: PDBs, resource requests, observability, GitOps, and backups.
- Be honest about what you have not used; describe how you would find out.

---

## Further reading

- Kubernetes documentation: https://kubernetes.io/docs/
- Kubernetes troubleshooting guide: https://kubernetes.io/docs/tasks/debug/
- `kubectl` cheat sheet: https://kubernetes.io/docs/reference/kubectl/cheatsheet/
- CKA / CKAD curriculum: https://github.com/cncf/curriculum
