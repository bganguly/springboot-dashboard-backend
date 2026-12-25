# Dashboard Backend — Spring Boot + GCP Cloud Run (JDK 29)

> **Branch:** `main` — Java 29 Early Access build (EA build 3, 2026-12-17). Showcases JDK 29 features: structured concurrency (JEP 505), stream gatherers, scoped values, and unnamed variables — all running on Spring Boot 4.2.1 / Spring Framework 7. For the stable JDK 21 baseline, see the [`jdk-21`](https://github.com/bganguly/springboot-dashboard-backend/tree/jdk-21) branch.

Production-grade **Java 29 EA / Spring Boot 4.2.1** REST API delivering sub-second responses across
4 million orders: full-text search, pre-aggregated analytics tables, serverless autoscaling,
and declarative Pulumi IaC on GCP. Supports both Cloud Run and GKE as backend runtimes with
container images stored in Artifact Registry (analogous to ECR + ECS/EKS in AWS deployments).

### JDK 29 features applied

| Feature | Where used |
|---|---|
| Structured concurrency (`StructuredTaskScope.open()`, JEP 505) | `AggregateController` — parallel data + total fetch |
| Stream gatherers (`Gatherers.mapConcurrent`) | `AggregatesCacheWarmup` — concurrent warmup |
| Scoped values (`ScopedValue`) | `RequestCorrelationFilter` — per-request correlation ID |
| Unnamed variables (`_`) | `OrderService`, `FlywayConfig` — catch clauses |

---

## Live Service

This backend is shared by two independent frontends — one React SPA (Vite) and one Next.js App Router app — deployed as separate Cloud Run services. Both proxy `/api/*` through Nginx to the same Spring Boot instance; the backend has no knowledge of which frontend is calling it.

### React + Spring Boot (GKE backend)

| Endpoint | URL |
|---|---|
| **Dashboard** | https://dash-react-frontend-77y7e2wykq-uc.a.run.app |
| **API Explorer** | https://dash-react-frontend-77y7e2wykq-uc.a.run.app/api-explorer |
| **Portfolio demo** | https://bganguly.github.io/#orders_dashboard |

### Next.js + Spring Boot (Cloud Run backend)

| Endpoint | URL |
|---|---|
| **Dashboard** | https://dash-nextjs-full-frontend-77y7e2wykq-uc.a.run.app/ |
| **API Explorer** | https://dash-nextjs-full-frontend-77y7e2wykq-uc.a.run.app/api-explorer |
| **Portfolio demo** | https://bganguly.github.io/#nextjs_springboot |

> Cloud Run scales to zero when idle; the first request after a period of inactivity may have a slight delay.

---

## Using the App

Open the **API Explorer** to run live requests against every endpoint from the browser.

1. **List orders** — `GET /api/orders` returns a paginated, date-sorted list of orders; response header shows total row count and query time.
2. **Full-text search** — `GET /api/orders?q=<term>` hits the GIN pg_bigm index; enter at least 2 characters and observe sub-second response times on 4 M+ rows.
3. **Aggregates** — `GET /api/aggregates?from=<date>&to=<date>&topCategories=<n>` returns daily order totals and revenue by product category from the pre-aggregated summary tables.
4. **Customers** — `GET /api/customers` lists customers; supports optional `q` filter.
5. **Regions** — `GET /api/regions` returns the distinct region list used by the filter sidebar in the frontend.

---

## Architecture

### Search & chart request flow — step by step

1. **Browser → Nginx frontend** — the Next.js UI sends `GET /api/orders?q=sara` to the Cloud Run frontend service (Nginx on port 80), which proxies the `/api/*` path upstream to the Spring Boot backend over HTTPS with SNI.
2. **Spring Boot → search** — if a Typesense cluster is reachable, `TypesenseService` handles the query (sub-5ms); otherwise Spring Boot falls back automatically to `SELECT * FROM orders WHERE search_text ILIKE '%sara%'` against the GCE Postgres VM via the GIN index. The active search backend is visible as a badge in the UI (`search · typesense` / `search · postgres`).
3. **Chart path** — `GET /api/aggregates` is served entirely from pre-aggregated `daily_summary` and related rollup tables; Spring Boot never touches raw `orders` on the chart path.
4. **Secret injection** — Spring Boot reads `DATABASE_URL` from GCP Secret Manager at container start via `secretKeyRef`; no credentials are stored in the image or env files.
5. **Results → browser** — Spring Boot returns paginated JSON; the Next.js frontend renders the orders table and Recharts chart.

```mermaid
sequenceDiagram
    participant B as Browser
    participant FE as Cloud Run Frontend (Nginx)
    participant SB as Spring Boot (Cloud Run / GKE)
    participant PG as GCE Postgres 16

    B->>FE: GET /api/orders?q=sara
    FE->>SB: proxy (HTTPS + SNI)
    SB->>PG: SELECT * FROM orders WHERE search_text ILIKE '%sara%' (GIN index)
    PG-->>B: paginated orders

    B->>FE: GET /api/aggregates
    FE->>SB: proxy
    SB->>PG: SELECT from daily_summary (pre-agg tables)
    PG-->>B: chart data
```

### Topology

```
┌─────────────────────────────────────────────────────────────────────────┐
│                              GCP Project                                │
│                                                                         │
│   Artifact Registry                                                     │
│   ┌──────────────────┐                                                  │
│   │  frontend image  │                                                  │
│   │  backend image   │                                                  │
│   └──────────────────┘                                                  │
│           │ image pull                  Pulumi TypeScript (IaC)         │
│           ▼                             manages all resources below     │
│   ┌───────────────────────────────────────────────────────────────┐     │
│   │                       dash-vpc (private)                      │     │
│   │                                                               │     │
│   │  Cloud Run: dash-frontend      dash-backend (CR or GKE)      │     │
│   │  ┌─────────────────────────┐   ┌────────────────────────┐    │     │
│   │  │ Nginx (port 80)         │   │ Spring Boot (8080)     │    │     │
│   │  │ • serves Vite dist      │ HTTPS • REST /api/*        │    │     │
│   │  │ • proxies /api/* ───────┼──►│ • Flyway migrations   │    │     │
│   │  │   proxy_ssl_server_name │SNI│ • NamedParameterJdbc  │    │     │
│   │  │ • 0–3 instances         │   │ CR: 0–5 instances     │    │     │
│   │  └─────────────────────────┘   │ GKE: 1 pod, e2-std-2  │    │     │
│   │           ▲                    └──────────┬────────────┘    │     │
│   │           │ HTTPS                Direct VPC Egress          │     │
│   └───────────┼─────────────────────────────┼───────────────────┘     │
│               │                             │                           │
│           Browser              ┌────────────▼──────────┐               │
│                                │  GCE VM: Postgres 16  │               │
│                                │  dash-lite-pg         │               │
│                                │  • orders (4 M rows)  │               │
│                                │  • GIN index          │               │
│                                │  • pre-agg summary    │               │
│                                └───────────────────────┘               │
│                                                                         │
│   Secret Manager                                                        │
│   ┌──────────────────────┐                                              │
│   │ dash-database-url    │◄── secretKeyRef (backend container env)      │
│   └──────────────────────┘                                              │
└─────────────────────────────────────────────────────────────────────────┘

Deploy flow
───────────
local machine
  └─ deploy.sh
       ├─ docker build + push → Artifact Registry
       ├─ pulumi up --yes
       │    ├─ VPC / subnets / firewall
       │    ├─ GCE VM (Postgres 16, startup script installs + configures)
       │    ├─ Secret Manager secret (DATABASE_URL)
       │    ├─ Cloud Run frontend (BACKEND_URL env pointing at backend)
       │    └─ Cloud Run backend  [default]
       │         or GKE cluster + Deployment  [BACKEND_RUNTIME=gke]
       ├─ psql SSH row-count check → bake VM restore if DB empty
       └─ frontend deploy (chained)

Seed flow (bake VM, triggered when DB empty)
────────────────────────────────────────────
deploy.sh (auto) or scripts/bake-demo-snapshot.sh
  ├─ create ephemeral n2-standard-8 bake VM on same VPC
  ├─ gsutil cp gs://bikram-java-dash-snapshots/dash/demo-lite.dump → pg_restore
  └─ delete bake VM on completion
```

### Key design decisions

| Concern | Approach |
|---|---|
| **Search performance** | Denormalized `search_text` column (name + notes + total + id + status + region + date) with one GIN index — sub-second ILIKE on 4 M rows, single index hit per token, no cross-table OR |
| **Typesense search layer** | Optional Typesense cluster as a faster search path (sub-5ms); `TypesenseService` probes `GET /health` on first use and caches the result 30 s — dead cluster falls back to Postgres silently with no request hanging |
| **Search backend visibility** | `GET /api/status` returns `{runtime, typesense: bool}`; the UI renders a live badge (`search · typesense` / `search · postgres`) reflecting the actual runtime state, not config |
| **Chart performance** | Pre-aggregated `daily_summary`, `daily_customer_category_summary`, `daily_status_category_summary`, `daily_filter_category_summary` — sub-second chart aggregates, queries never touch raw `orders` |
| **Trigger maintenance** | `fn_order_search_text()` (BEFORE INSERT/UPDATE on orders) + `fn_customer_name_to_orders()` (AFTER UPDATE on customers) keep `search_text` current without application-level logic |
| **Startup resilience** | Cloud Run startup probe with `failureThreshold: 60` × `periodSeconds: 15` = 15 min — survives long Flyway migrations (e.g. UPDATE + CREATE INDEX on 4 M rows) |
| **Zero-credential deploys** | Backend SA with `roles/secretmanager.secretAccessor` + `roles/cloudsql.client`; no passwords in code or Docker image |

---

## Stack

| Component | Implementation |
|---|---|
| **Java / Spring Boot back-end** | Spring Boot 4, Java 21, NamedParameterJdbcTemplate, Flyway |
| **PostgreSQL — SQL, DML/DDL, performance tuning** | GCE VM Postgres 16; Flyway DDL migrations; GIN index; pre-aggregated summary tables for sub-second chart queries on 4 M rows |
| **Serverless / cloud-native computing** | Cloud Run (default) or GKE — images in Artifact Registry; min-instances: 0, scales to zero, Direct VPC Egress to private Postgres; toggled via `BACKEND_RUNTIME` |
| **IaC (Terraform equivalent)** | Pulumi TypeScript (`infra/index.ts`) — VPC, GCE Postgres VM, Cloud Run service, IAM, Secret Manager, Artifact Registry all declared |
| **CI/CD pipelines** | `deploy.sh` — build → push to Artifact Registry → `pulumi up --yes`; auto bake via ephemeral GCE VM when DB is empty |
| **Secrets management** | GCP Secret Manager; `DATABASE_URL` injected at runtime via `secretKeyRef`, never stored in image or env file |
| **Networking, storage, DB architecture** | Private VPC, Direct VPC Egress, GCE VM Postgres on private IP (VPC firewall rules), pg-SSD boot disk |
| **Full-text search (optional)** | Typesense cluster as an optional fast-path; seeded from Postgres at deploy time via `seed-typesense.sh`; two keys stored separately — admin key for seeding, search-only key injected into the running service |
| **BFF / integration layer** | Nginx frontend proxies `/api/*` to Cloud Run backend (TLS + SNI); Spring Boot orchestrates REST + DB |
| **RESTful APIs / microservices** | Two independent Cloud Run services; paginated list endpoint + aggregates endpoint |
| **Performance optimization** | Sub-second ILIKE search on 4 M rows via GIN index; pre-aggregated daily tables cut chart query time from seconds to milliseconds |
| **System design diagrams** | See architecture section below |

---


## Deployment / Running

```bash
./scripts/deploy.sh      # local [1] or GCP [2]
./scripts/infra-down.sh  # stop local [1] or teardown GCP [2]
```

`./scripts/deploy.sh` prompts for local or GCP. The GCP remote flow:

| Step | What happens |
|---|---|
| **Check GCP access** | Verifies `gcloud` CLI; checks active account — installs or authorises if missing |
| **Resolve project & region** | Reads `gcloud config` for project ID and region |
| **Build backend image (if needed)** | Hashes `src/` + `Dockerfile` + `build.gradle.kts` → 16-char tag; skips Cloud Build if already in Artifact Registry, otherwise submits build (Spring Boot compiled + containerised) |

**If backend is already live (image + Cloud Run + DB unchanged):**
- Seeds Typesense — if opted in; prompts to override URL/keys
- Redeploys frontend — if asked

**Full deploy (otherwise):**
- Check ADC — app-default credentials used by Pulumi; runs `gcloud auth application-default login` if missing
- `pulumi up` — deploys the backend image to Cloud Run, provisions networking + IAM; runs DB migrations; seeds & syncs order data
- Seeds Typesense — if opted in; prompts to override URL/keys
- Redeploys frontend — if asked

---

## Scale & Performance

> **4 M+ orders** in Cloud SQL PostgreSQL 16 — sub-second full-text search via GIN index on a denormalized `search_text` column; millisecond chart aggregates via pre-aggregated summary tables; zero sequential scans on the hot path.

```
Browser ──HTTPS──► Nginx / Cloud Run ──proxy /api/* (SNI)──► Spring Boot (CR or GKE) ──VPC──► GCE VM: Postgres 16
                   dash-frontend                             dash-backend                             dash-pg
                   0–3 instances                            CR: 0–5 / GKE: 1 pod                    4 M+ rows · GIN index
                                    ▲─────────────── Pulumi TypeScript IaC ──────────────────────────▲
```

---

## Snapshot Data

Demo data is seeded from a pre-built PostgreSQL dump stored in GCS:

```
gs://bikram-java-dash-snapshots/dash/demo-lite.dump
```

`deploy.sh` automatically triggers a restore when the `orders` table is empty:

1. Creates an ephemeral n2-standard-8 bake VM on the same VPC.
2. Runs `pg_restore` from the GCS snapshot into the GCE Postgres instance.
3. Deletes the bake VM on completion.

To manually trigger a restore:

```bash
./scripts/bake-demo-snapshot.sh
```

The snapshot contains 4 M+ orders across multiple customers, regions, and statuses — sized for realistic query performance testing without needing to generate synthetic data.

