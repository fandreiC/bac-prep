using 'main.bicep'

// Values come from environment variables, so nothing personal is committed.
// In PowerShell, once per terminal:
//   $env:BACPREP_SQL_ADMIN_LOGIN = az ad signed-in-user show --query userPrincipalName --output tsv
//   $env:BACPREP_SQL_ADMIN_OBJECT_ID = az ad signed-in-user show --query id --output tsv
// In GitHub Actions they are set by the workflow.
param sqlAdminLogin = readEnvironmentVariable('BACPREP_SQL_ADMIN_LOGIN')
param sqlAdminObjectId = readEnvironmentVariable('BACPREP_SQL_ADMIN_OBJECT_ID')

// Empty = shared resources only (first deployment, before an image is pushed).
// Later: $env:BACPREP_IMAGE_TAG = '<tag>' and the Container App is created too.
param imageTag = readEnvironmentVariable('BACPREP_IMAGE_TAG', '')
