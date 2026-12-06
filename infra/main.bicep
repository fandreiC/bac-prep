targetScope = 'resourceGroup'

@description('Azure region for all resources.')
param location string = resourceGroup().location

@description('Short app name used in resource names.')
param appName string = 'bacprep'

// Same input, same output: stable but unique per resource group
var suffix = uniqueString(resourceGroup().id)

resource registry 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: 'cr${appName}${suffix}'
  location: location
  sku: {
    name: 'Standard'
  }
  properties: {
    adminUserEnabled: false
  }
}

output registryName string = registry.name
output registryLoginServer string = registry.properties.loginServer
