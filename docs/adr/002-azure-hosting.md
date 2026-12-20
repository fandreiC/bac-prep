# ADR-002: Host on Azure Container Apps with Azure SQL and managed identity

- Status: Proposed
- Date: 2026-12-06

## Context
Bac Prep ships as one Docker image (ADR-001). It must run on Azure, stay inside the free
allowances (budget 10 USD a month), hold no passwords in code, config or the pipeline,
and be rebuilt from the repo in one command. Traffic is near zero most of the year.
New subscriptions in West Europe are refused for some services, so the region is Poland Central.

## Decision
All resources live in one resource group (`rg-bacprep-se`, swedencentral; Poland Central refused new Azure SQL servers in Dec 2026) and are described in
`infra/main.bicep`:

| Need | Resource | Settings that matter |
| --- | --- | --- |
| Run the API | Container Apps (Consumption environment) | min replicas 0, max 1, 0.25 vCPU / 0.5 GiB, external HTTPS ingress to port 8080 |
| Store images | Container Registry, Standard | admin user off; the API pulls with its identity (`AcrPull`) |
| Identity of the API | User-assigned managed identity `id-bacprep-api` | created before the app, so its roles exist on first start |
| Database | Azure SQL Database, free offer, serverless | `useFreeLimit`, auto-pause when the free amount is used up, Microsoft Entra authentication only |
| Secrets (later) | Key Vault, RBAC mode | the API has `Key Vault Secrets User`; empty for now |
| Logs | Log Analytics | 30 days, daily cap 0.15 GB |

The API connects to SQL as its managed identity:
`Authentication=Active Directory Managed Identity;User Id=<client id>`. There is no SQL password anywhere.

Health probes: liveness = TCP on 8080 (process alive); readiness = HTTP `/health`
(database reachable). A paused free database delays readiness but never restarts the app in a loop.

## Alternatives considered
- **App Service (Linux, B1):** simple, but about 13 USD a month with no scale to zero.
- **AKS:** far more than one API needs; cluster cost and operations.
- **SQL authentication with a password in Key Vault:** simpler to set up, but a password to rotate
  and to keep out of logs. Entra-only is the current Azure default and a better interview story.
- **System-assigned identity:** created together with the app, so the `AcrPull` role does not exist
  yet when the first revision pulls its image. User-assigned avoids that race.
- **Private networking (VNet, private endpoints):** better isolation, but costs money while idle.
  For v1, SQL allows Azure services (`0.0.0.0` rule) and relies on Entra-only authentication.

## Consequences
- Positive: about 0 USD a month inside the free allowances; whole environment in one Bicep file.
- Positive: no secrets in the repo, the image, the app settings or (later) the pipeline.
- Negative: cold start. With 0 replicas the first request starts a container, and a paused database
  takes up to a minute to resume. Acceptable for a demo; set min replicas 1 before real users.
- Negative: the managed identity needs a database user, which Bicep cannot create. One T-SQL step
  per environment (below), later run by the pipeline.
- Negative: the `0.0.0.0` firewall rule lets any Azure-hosted client try to connect. Revisit with
  private endpoints when there are real users.

## One-time database setup (run as the SQL administrator)
```sql
CREATE USER [id-bacprep-api] FROM EXTERNAL PROVIDER;
ALTER ROLE db_datareader ADD MEMBER [id-bacprep-api];
ALTER ROLE db_datawriter ADD MEMBER [id-bacprep-api];
```
Migrations run as the administrator (now) or the pipeline identity (later), never as the API.
