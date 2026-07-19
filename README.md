# Multi-Stage Azure DevOps CI/CD for AKS Microservices

Production-grade, multi-stage CI/CD pipeline deploying **3 microservices** (2× Python Flask, 1× Node.js Express) to **Azure Kubernetes Service** across **dev → staging → prod**, with manual approval gates, automatic production rollback, Azure Key Vault secret management, and Slack notifications.

Built to reflect enterprise delivery patterns used in regulated (government / utility) environments: no secrets in code, segregated approval authority per environment, zero-downtime rolling updates, and auditable release gates.

---

## Architecture

```mermaid
flowchart LR
    subgraph GitHub
        R[Repo: services + pipelines + k8s]
    end

    subgraph AzureDevOps["Azure DevOps"]
        B[build-pipeline<br/>test + build + push]
        D1[deploy-dev<br/>auto]
        D2[deploy-staging<br/>approval #1]
        D3[deploy-prod<br/>approval #2 + rollback]
    end

    KV[(Azure Key Vault<br/>slack-webhook-url, acr-name)]
    ACR[(Azure Container Registry)]

    subgraph AKS["AKS Cluster"]
        NS1[ns: dev<br/>1 replica each]
        NS2[ns: staging<br/>2 replicas each]
        NS3[ns: prod<br/>3 replicas each]
    end

    SL[Slack]

    R --> B --> ACR
    B --> D1 --> NS1
    D1 --> D2 --> NS2
    D2 --> D3 --> NS3
    KV -.secrets.-> B & D1 & D2 & D3
    ACR -.pull.-> AKS
    B & D1 & D2 & D3 -.notify.-> SL
```

## Pipeline Flow

```
 ┌────────────┐   auto    ┌────────────┐   auto+   ┌──────────────┐  approval  ┌───────────────┐
 │   BUILD    │──────────▶│ DEPLOY DEV │──────────▶│DEPLOY STAGING│───────────▶│  DEPLOY PROD  │
 │ unit tests │  on green │ ns: dev    │  approval │ ns: staging  │  gate #2   │ ns: prod      │
 │ 3x docker  │           │ 1 replica  │  gate #1  │ 2 replicas   │            │ 3 replicas    │
 │ push → ACR │           │ rollout ✓  │           │ rollout ✓    │            │ rollout ✓ or  │
 └────────────┘           └────────────┘           └──────────────┘            │ AUTO-ROLLBACK │
       │                        │                        │                     └───────────────┘
       └────────────────────────┴───────── Slack notification on every stage ─────────┘
```

Each deploy pipeline is triggered as a **pipeline resource** of the previous one, so the image tag (`Build.BuildNumber`) is carried through the entire chain — the exact image tested in dev is what ships to prod.

---

## Repo Structure

```
aks-multistage-cicd/
├── services/
│   ├── service-a/          # Flask, /  /healthz  /readyz, pytest, Dockerfile
│   ├── service-b/          # Flask (same contract), pytest, Dockerfile
│   └── service-c/          # Express, jest + supertest, multi-stage Dockerfile
├── pipelines/
│   ├── build-pipeline.yml
│   ├── deploy-dev.yml
│   ├── deploy-staging.yml
│   ├── deploy-prod.yml
│   └── templates/
│       ├── build-and-push.yml     # test + docker buildAndPush per service
│       ├── deploy-services.yml    # KV fetch → kubectl apply → rollout wait → optional rollback
│       └── slack-notify.yml       # reusable success/failure notifier
├── k8s/
│   ├── base/
│   │   ├── namespaces.yaml
│   │   └── service-{a,b,c}-deployment.yaml   # Deployment + ClusterIP Service, envsubst vars
│   └── overlays/{dev,staging,prod}/values.env # NAMESPACE + REPLICAS per environment
├── scripts/azure-setup.sh          # one-shot RG + ACR + AKS + Key Vault bootstrap
└── README.md
```

---

## Approval Gate Configuration

Approvals live on **Azure DevOps Environments**, not in YAML — this keeps the gate auditable and prevents anyone from bypassing it via a code change.

1. **Pipelines → Environments → New environment**: create `aks-dev`, `aks-staging`, `aks-prod`.
2. `aks-dev`: leave with **no checks** (fast feedback).
3. `aks-staging` → **Approvals and checks → Approvals**: add your dev-lead group. Set a timeout (e.g. 24h) and "Approvers can approve their own runs" = **off**.
4. `aks-prod` → **Approvals and checks → Approvals**: add a **different** group (release managers / change board). This gives you two independent human gates before production, which mirrors change-control expectations in government/utility environments.
5. Optionally add a **Business Hours** check on `aks-prod` to block deployments outside a change window.

The `deployment` jobs in the YAML reference these environments by name (`environment: 'aks-prod'`), so the gate fires automatically before the job starts.

---

## Rollback Strategy

Rollback is armed **only in production** (`rollbackOnFailure: true` in `deploy-prod.yml`).

**Trigger conditions** — the rollback step runs when the post-deploy health check fails, specifically when any of the three deployments fails:

```
kubectl rollout status deployment/service-X -n prod --timeout=180s
```

That command fails (and triggers rollback) if within 180 seconds:
- New pods crash-loop (image bug, bad startup) — **liveness probe** `/healthz` failing 3× at 15s intervals
- New pods never become Ready — **readiness probe** `/readyz` failing 3× at 10s intervals
- The image can't be pulled from ACR (bad tag, auth failure)
- Insufficient cluster resources to schedule the new ReplicaSet

**Rollback action:** `kubectl rollout undo` on all three deployments, restoring the previous ReplicaSet, followed by another rollout wait to confirm recovery. Because the deployment strategy is `RollingUpdate` with `maxUnavailable: 0`, the old pods were never torn down before the new ones passed readiness — so users see **zero downtime** even during a failed deploy + rollback cycle.

The pipeline still reports **failed** after a rollback (by design — the release did not ship), Slack is notified, and `revisionHistoryLimit: 5` keeps prior ReplicaSets available for further manual `kubectl rollout undo --to-revision=N` if needed.

---

## Key Vault Integration Pattern

No secret ever appears in YAML, variable groups, or code:

1. Secrets stored in Key Vault: `slack-webhook-url`, `acr-name`.
2. Every stage that needs a secret runs the `AzureKeyVault@2` task first. It authenticates via the **service connection's service principal / workload identity** and maps each secret to a pipeline variable **marked secret** (masked in logs).
3. Steps consume them with `$(slack-webhook-url)` — value is injected at runtime, never persisted.
4. ACR pull credentials for AKS are handled by `az aks create --attach-acr`, which grants the cluster's kubelet identity `AcrPull` — no imagePullSecrets, no registry passwords anywhere.
5. Grant the Azure DevOps service principal a Key Vault access policy with **Get + List on secrets only** (least privilege).

Rotation = update the secret in Key Vault; next pipeline run picks it up automatically.

---

## Prerequisites

- Azure subscription (free tier works — see costs below)
- Azure DevOps organization + project
- Azure CLI ≥ 2.60, kubectl
- A Slack incoming webhook URL
- GitHub repo containing this code

## Setup Steps

1. **Bootstrap Azure resources**
   ```bash
   export SLACK_WEBHOOK="https://hooks.slack.com/services/XXX/YYY/ZZZ"
   ./scripts/azure-setup.sh
   ```
   Note the outputs (resource group, AKS name, Key Vault name, ACR).

2. **Service connections** (Project Settings → Service connections):
   - `azure-sub-connection` — Azure Resource Manager, scoped to the resource group.
   - `acr-connection` — Docker Registry → Azure Container Registry.
   - Grant the ARM connection's identity a Key Vault access policy (Get/List secrets).

3. **Variable group** (Pipelines → Library → `aks-cicd-common`), non-secret values only:

   | Variable | Value |
   |---|---|
   | `azureServiceConnection` | `azure-sub-connection` |
   | `acrServiceConnection` | `acr-connection` |
   | `keyVaultName` | from setup output |
   | `resourceGroup` | `rg-aks-cicd-demo` |
   | `aksClusterName` | `aks-cicd-demo` |

4. **Create the 4 pipelines** (Pipelines → New pipeline → GitHub → existing YAML), named exactly `build-pipeline`, `deploy-dev`, `deploy-staging`, `deploy-prod` so the pipeline-resource triggers resolve.

5. **Create Environments + approvals** as described above.

6. Push to `main` — the whole chain runs: build → dev auto-deploys → staging awaits approval #1 → prod awaits approval #2.

7. **Verify**
   ```bash
   kubectl get pods -n prod
   kubectl port-forward svc/service-a 8080:80 -n prod
   curl localhost:8080   # {"service":"a","status":"healthy","version":"20260705.1"}
   ```

---

## Cost Estimate (Azure Free Tier / Minimal Config)

| Resource | SKU in this project | Approx. monthly cost |
|---|---|---|
| AKS control plane | Free tier | **$0** |
| AKS node | 1 × Standard_B2s | ~$30–38 (or ~750 free hrs of B1s/B2pts on new-account free tier) |
| Managed disk (node OS) | P4/P6 | ~$3–6 |
| Azure Container Registry | Basic | ~$5 |
| Azure Key Vault | Standard, secret ops | < $1 |
| Azure DevOps | Free tier: 1 Microsoft-hosted parallel job, 1,800 min/mo | **$0** |
| Load balancer / egress | ClusterIP only, no public LB | ~$0–4 |

**Realistic total: roughly $35–50/month if left running**, or **a few dollars** if you follow the demo pattern: run `azure-setup.sh`, execute the pipelines, capture screenshots for your portfolio, then `az group delete -n rg-aks-cicd-demo` the same day. New Azure accounts also get $200 credit for 30 days, which comfortably covers extended experimentation. Prices vary slightly by region (figures approximate for UAE North / West Europe — verify with the Azure Pricing Calculator).

---

## What This Project Demonstrates

- Multi-stage YAML pipelines with **pipeline-resource chaining** and immutable image promotion
- **Segregation of duties**: separate approver groups per environment (change-control friendly)
- **Automated rollback** on failed health checks with zero-downtime rolling updates
- **Secretless repo**: Key Vault + service connections + `--attach-acr`
- Reusable **YAML templates** (DRY across 4 pipelines)
- K8s hygiene: resource requests/limits, liveness/readiness probes, non-root containers, `readOnlyRootFilesystem`

## License

MIT
