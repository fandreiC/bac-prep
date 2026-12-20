<#
.SYNOPSIS
    Deploys Bac Prep to Azure from this machine, in one run, without GitHub Actions.

.DESCRIPTION
    1. Shared resources from infra/main.bicep (registry, identity, logs, SQL, Key Vault, Container Apps environment)
    2. Builds the API image and pushes it to the registry, tagged with the git commit
    3. Opens the SQL firewall for this machine (closed again at the end, even on failure)
    4. Applies the EF Core migrations (creates the tables and the seed data)
    5. Creates the database user for the API's managed identity (SSMS, once)
    6. Creates or updates the Container App with the new image, then waits for /health

    Every step can be repeated: running the script again redeploys the current commit.
    Needs: Azure CLI (signed in with az login), Docker Desktop running, .NET 10 SDK, SSMS.

.EXAMPLE
    cd C:\dev\bac-prep
    az login
    .\infra\deploy-from-machine.ps1
#>
[CmdletBinding()]
param(
    # Poland Central refused new Azure SQL servers (Dec 2026), so the app lives in Sweden Central.
    # If a region refuses a service, pick another EU region and a new group name, e.g.
    #   .\infra\deploy-from-machine.ps1 -ResourceGroup rg-bacprep-de -Location germanywestcentral
    [string]$ResourceGroup = 'rg-bacprep-se',
    [string]$Location = 'swedencentral'
)

$ErrorActionPreference = 'Stop'

function Write-Step([string]$Text) { Write-Host "`n==> $Text" -ForegroundColor Cyan }

# Runs a native command (az, docker, dotnet, git) and stops the script if it fails.
function Invoke-Native([scriptblock]$Command) {
    & $Command
    if ($LASTEXITCODE -ne 0) { throw "Command failed (exit code $LASTEXITCODE): $Command" }
}

Set-Location (Split-Path $PSScriptRoot -Parent)

Write-Step 'Checking tools and the Azure sign-in'
foreach ($tool in 'az', 'docker', 'dotnet', 'git') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "'$tool' was not found on PATH." }
}
docker info --format '{{.ServerVersion}}' *> $null
if ($LASTEXITCODE -ne 0) { throw 'Docker is not running. Start Docker Desktop and run the script again.' }

$account = Invoke-Native { az account show --output json } | ConvertFrom-Json
Write-Host "Subscription: $($account.name) ($($account.id))"
$env:BACPREP_SQL_ADMIN_LOGIN = Invoke-Native { az ad signed-in-user show --query userPrincipalName --output tsv }
$env:BACPREP_SQL_ADMIN_OBJECT_ID = Invoke-Native { az ad signed-in-user show --query id --output tsv }
Write-Host "SQL administrator: $env:BACPREP_SQL_ADMIN_LOGIN"

if ((Invoke-Native { az group exists --name $ResourceGroup }) -eq 'false') {
    Invoke-Native { az group create --name $ResourceGroup --location $Location --output none }
}
# All resources take the group's region (main.bicep: location = resourceGroup().location)
$groupLocation = (Invoke-Native { az group show --name $ResourceGroup --query location --output tsv }).Trim()
if ($groupLocation -ne $Location) {
    throw "Resource group '$ResourceGroup' is in '$groupLocation', not '$Location'. Use another -ResourceGroup name."
}
Write-Host "Resource group: $ResourceGroup ($groupLocation)"

# ---------------------------------------------------------------------------
Write-Step '1/6 Shared resources (takes 3-6 minutes the first time)'
$env:BACPREP_IMAGE_TAG = ''
$stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$outputs = Invoke-Native {
    az deployment group create --resource-group $ResourceGroup --name "shared-$stamp" `
        --template-file infra/main.bicep --parameters infra/main.bicepparam `
        --query properties.outputs --output json
} | ConvertFrom-Json

$registry     = $outputs.registryName.value
$loginServer  = $outputs.registryLoginServer.value
$sqlFqdn      = $outputs.sqlServerFqdn.value
$sqlServer    = $sqlFqdn.Split('.')[0]
$database     = $outputs.databaseName.value
$identityName = $outputs.apiIdentityName.value

# ---------------------------------------------------------------------------
Write-Step '2/6 API image: build and push'
$tag = (Invoke-Native { git rev-parse --short=12 HEAD }).Trim()
if (Invoke-Native { git status --porcelain }) { $tag = "$tag-dirty" }   # uncommitted changes show in the tag
$image = "$loginServer/bacprep-api:$tag"
Invoke-Native { docker build --tag $image . }
Invoke-Native { az acr login --name $registry }
Invoke-Native { docker push $image }

# ---------------------------------------------------------------------------
Write-Step '3/6 SQL firewall: allowing this machine'
$myIp = (Invoke-RestMethod -Uri 'https://api.ipify.org').Trim()
Invoke-Native {
    az sql server firewall-rule create --resource-group $ResourceGroup --server $sqlServer `
        --name deploy-from-machine --start-ip-address $myIp --end-ip-address $myIp --output none
}

try {
    # -----------------------------------------------------------------------
    Write-Step '4/6 Database migrations (a browser window asks you to sign in: use the same Azure account)'
    $connection = "Server=tcp:$sqlFqdn,1433;Database=$database;Authentication=Active Directory Interactive;Encrypt=True;Connect Timeout=120"
    Invoke-Native { dotnet tool restore }
    Invoke-Native {
        dotnet ef database update --project src/Modules/BacPrep.Modules.Content --startup-project src/BacPrep.Api `
            --context ContentDbContext --connection $connection
    }

    # -----------------------------------------------------------------------
    Write-Step '5/6 Database user for the API identity (in SSMS)'
    $sql = @"
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'$identityName')
    CREATE USER [$identityName] FROM EXTERNAL PROVIDER;
ALTER ROLE db_datareader ADD MEMBER [$identityName];
ALTER ROLE db_datawriter ADD MEMBER [$identityName];
"@
    Set-Clipboard -Value $sql
    Write-Host 'The SQL below is now on your clipboard. In SSMS:'
    Write-Host "  Server name:    $sqlFqdn"
    Write-Host '  Authentication: Microsoft Entra MFA, with your Azure account'
    Write-Host "  Options > Connection Properties > Connect to database: $database"
    Write-Host '  New Query, paste, F5.'
    Write-Host ''
    Write-Host $sql -ForegroundColor Yellow
    Write-Host '(Already done in an earlier run? Running it again is safe.)'
    Read-Host 'Press Enter when SSMS says "Commands completed successfully"' | Out-Null
}
finally {
    Write-Step 'SQL firewall: removing the rule for this machine'
    az sql server firewall-rule delete --resource-group $ResourceGroup --server $sqlServer `
        --name deploy-from-machine --output none
}

# ---------------------------------------------------------------------------
Write-Step "6/6 Container App with image $tag"
$env:BACPREP_IMAGE_TAG = $tag
$url = (Invoke-Native {
    az deployment group create --resource-group $ResourceGroup --name "app-$stamp" `
        --template-file infra/main.bicep --parameters infra/main.bicepparam `
        --query properties.outputs.apiUrl.value --output tsv
}).Trim()

Write-Step "Waiting for $url/health (scale from zero and a resuming database can take a few minutes)"
for ($attempt = 1; $attempt -le 20; $attempt++) {
    try { $status = Invoke-RestMethod -Uri "$url/health" -TimeoutSec 30 } catch { $status = 'not ready yet' }
    Write-Host "Attempt ${attempt}: $status"
    if ($status -eq 'Healthy') {
        Write-Host "`nBac Prep is live: $url" -ForegroundColor Green
        Start-Process $url
        return
    }
    Start-Sleep -Seconds 15
}
throw "The app did not report Healthy in 5 minutes. Azure portal > $ResourceGroup > ca-bacprep-api > Log stream shows why."
