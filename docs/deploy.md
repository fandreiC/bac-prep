# Deploying Bac Prep to Azure

The `Deploy` workflow (`.github/workflows/deploy.yml`) builds the image, pushes it to the
registry, applies the database migrations and deploys `infra/main.bicep` with the new image.
It signs in to Azure with **workload identity federation**: GitHub proves who it is with a
short-lived token, and no Azure password or secret is stored in GitHub.

## Quick path: deploy from your machine (current)

One script does the whole first deployment, and every later one, without GitHub Actions:

```powershell
cd C:\dev\bac-prep
az login
.\infra\deploy-from-machine.ps1
```

It deploys `infra/main.bicep`, pushes the image tagged with the git commit, applies the
migrations, asks you to run one SQL script in SSMS (the database user for the API identity),
then creates the Container App and waits for `/health`. Run it again to ship a new commit.

## Later: deploy from GitHub Actions

The steps below set up the `Deploy` workflow, so a merge to `main` ships by itself.
Run them once per environment, in PowerShell, signed in with `az login`.
Values in `<angle brackets>` are placeholders. If the quick path has already run,
step 1 and the `id-bacprep-api` user in step 3 are done.

## 1. First deployment from your machine (shared resources, no app yet)

```powershell
$env:BACPREP_SQL_ADMIN_LOGIN = az ad signed-in-user show --query userPrincipalName --output tsv
$env:BACPREP_SQL_ADMIN_OBJECT_ID = az ad signed-in-user show --query id --output tsv
$env:BACPREP_IMAGE_TAG = ''

az deployment group what-if --resource-group rg-bacprep-se --template-file infra/main.bicep --parameters infra/main.bicepparam
az deployment group create  --resource-group rg-bacprep-se --template-file infra/main.bicep --parameters infra/main.bicepparam
```

This creates the identity, logs, SQL server and database, Key Vault and the Container Apps
environment. The Container App itself comes with the first image.

## 2. An identity for GitHub Actions

```powershell
$appId = az ad app create --display-name github-bacprep --query appId --output tsv
az ad sp create --id $appId
$rgId = az group show --name rg-bacprep-se --query id --output tsv

# Deploy resources in the group, and create the role assignments that main.bicep declares
az role assignment create --assignee $appId --role Contributor --scope $rgId
az role assignment create --assignee $appId --role "Role Based Access Control Administrator" --scope $rgId
```

Trust GitHub for runs on the `main` branch of this repository. Save this as
`github-credential.json` (outside the repo, or delete it afterwards):

```json
{
  "name": "github-bac-prep-main",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "repo:fandreic/bac-prep:ref:refs/heads/main",
  "audiences": ["api://AzureADTokenExchange"]
}
```

```powershell
az ad app federated-credential create --id $appId --parameters github-credential.json
```

## 3. Database users (once, as the SQL administrator)

Bicep cannot create users inside a database. Open SSMS, connect to
`<sql server name>.database.windows.net`, database `bacprep`, with
**Microsoft Entra MFA** and your account, and run:

```sql
-- The API reads and writes data
CREATE USER [id-bacprep-api] FROM EXTERNAL PROVIDER;
ALTER ROLE db_datareader ADD MEMBER [id-bacprep-api];
ALTER ROLE db_datawriter ADD MEMBER [id-bacprep-api];

-- The pipeline applies migrations (creates and changes tables)
CREATE USER [github-bacprep] FROM EXTERNAL PROVIDER;
ALTER ROLE db_owner ADD MEMBER [github-bacprep];
```

SSMS needs your IP in the SQL firewall first:
`az sql server firewall-rule create --resource-group rg-bacprep-se --server <sql server name> --name my-ip --start-ip-address <your ip> --end-ip-address <your ip>`.
Delete the rule when you are done.

## 4. Repository variables in GitHub

GitHub → the repository → Settings → Secrets and variables → Actions → **Variables** tab.
These are IDs, not secrets.

| Variable | Value |
| --- | --- |
| `AZURE_CLIENT_ID` | `$appId` from step 2 |
| `AZURE_TENANT_ID` | `az account show --query tenantId --output tsv` |
| `AZURE_SUBSCRIPTION_ID` | `az account show --query id --output tsv` |
| `BACPREP_SQL_ADMIN_LOGIN` | the same value as in step 1 |
| `BACPREP_SQL_ADMIN_OBJECT_ID` | the same value as in step 1 |

## 5. Run it

GitHub → Actions → **Deploy** → **Run workflow** on `main`. The last step calls
`https://<app>/health` until it answers `Healthy`; the first call can take a few minutes
(scale from zero, and a paused free database resuming).

## When something fails

| Error | Likely cause |
| --- | --- |
| `AADSTS70021: No matching federated identity record found` | The `subject` in step 2 does not match the run (other branch, or the repository owner spelled differently) |
| `AuthorizationFailed ... roleAssignments/write` | The "Role Based Access Control Administrator" assignment from step 2 is missing |
| `Login failed for user '<token-identified principal>'` | The database user from step 3 is missing for that identity |
| `RequestDisallowedByAzure ... region` | The region does not accept this service for new customers: recreate the group in another region |
| Smoke test never `Healthy` | Read the logs: Azure portal → the Container App → Log stream, or Log Analytics |
