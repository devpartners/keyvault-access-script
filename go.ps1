$keyVaultName = 'scripttestvault'
$secretName = 'test-secret'
$secretUri = "https://$keyVaultName.vault.azure.net/secrets/$secretName"
$functionApp = 'script-test-func'
$rg = 'script-test-rg'
$subscription = 'EffAz-Dev'

#set subscription
Set-AzContext -SubscriptionId $subscription

# Set-ExecutionPolicy is Windows-only, not needed on Linux/macOS
Import-Module Az.Accounts, Az.Functions, Az.KeyVault -Force
#Connect-AzAccount

# Enable Managed Identity for the Function App
Write-Host "Enabling managed identity for Function App: $functionApp"
$updateResult = Update-AzFunctionApp -ResourceGroupName $rg -Name $functionApp -IdentityType SystemAssigned
Write-Host "Managed identity enabled successfully"

# Update Function App Settings
Write-Host "Updating Function App settings..."
Update-AzFunctionAppSetting -Name $functionApp -ResourceGroupName $rg -AppSetting @{"Secret" = "@Microsoft.KeyVault(SecretUri=$secretUri)"}

# Retrieve the Managed Identity Object ID
Write-Host "Retrieving Function App details..."
$functionAppObj = Get-AzFunctionApp -ResourceGroupName $rg -Name $functionApp
Write-Host "Checking managed identity..."
if ($null -eq $functionAppObj.Identity -or $null -eq $functionAppObj.Identity.PrincipalId) {
    Write-Warning "Managed Identity property not found. Let's check what we have:"
    Write-Host "Function App Identity Type: $($functionAppObj.Identity.Type)"
    Write-Host "Function App Principal ID: $($functionAppObj.Identity.PrincipalId)"
    
    # Try alternative approach to get the identity
    $webApp = Get-AzWebApp -ResourceGroupName $rg -Name $functionApp
    if ($null -ne $webApp.Identity -and $null -ne $webApp.Identity.PrincipalId) {
        $managedIdentityObjectId = $webApp.Identity.PrincipalId
        Write-Host "Found managed identity using Get-AzWebApp: $managedIdentityObjectId"
    } else {
        $functionAppObj | Format-List *
        throw "Managed Identity not enabled or property missing. Please check the Function App and Azure PowerShell module version."
    }
} else {
    $managedIdentityObjectId = $functionAppObj.Identity.PrincipalId
    Write-Host "Found managed identity: $managedIdentityObjectId"
}

Write-Host "Setting Key Vault access policy..."
try {
    # Try modern RBAC approach first
    Write-Host "Attempting to assign Key Vault Secrets User role..."
    $keyVault = Get-AzKeyVault -VaultName $keyVaultName
    $scope = $keyVault.ResourceId
    New-AzRoleAssignment -ObjectId $managedIdentityObjectId -RoleDefinitionName "Key Vault Secrets User" -Scope $scope
    Write-Host "Successfully assigned Key Vault Secrets User role via RBAC"
}
catch {
    Write-Warning "RBAC assignment failed, trying legacy access policy method..."
    try {
        Set-AzKeyVaultAccessPolicy -VaultName $keyVaultName -ObjectId $managedIdentityObjectId -PermissionsToSecrets Get
        Write-Host "Successfully set Key Vault access policy"
    }
    catch {
        Write-Error "Both RBAC and access policy methods failed. Error: $($_.Exception.Message)"
        Write-Host "Manual steps required:"
        Write-Host "1. Go to Azure Portal > Key Vault: $keyVaultName"
        Write-Host "2. Go to Access Control (IAM) or Access Policies"
        Write-Host "3. Add the Function App managed identity: $managedIdentityObjectId"
        Write-Host "4. Grant 'Key Vault Secrets User' role or 'Get' permission on secrets"
        throw
    }
}

Write-Host "Verifying permissions..."
try {
    # Check RBAC assignments
    $rbacAssignments = Get-AzRoleAssignment -ObjectId $managedIdentityObjectId -Scope $scope
    if ($rbacAssignments) {
        Write-Host "RBAC Role Assignments found:"
        $rbacAssignments | ForEach-Object { Write-Host "  - $($_.RoleDefinitionName)" }
    }
    
    # Check access policies
    $vault = Get-AzKeyVault -VaultName $keyVaultName
    $accessPolicies = $vault.AccessPolicies | Where-Object { $_.ObjectId -eq $managedIdentityObjectId }
    if ($accessPolicies) {
        Write-Host "Access Policies found:"
        $accessPolicies | ForEach-Object { Write-Host "  - Secrets: $($_.PermissionsToSecrets -join ', ')" }
    }
    
    if (-not $rbacAssignments -and -not $accessPolicies) {
        Write-Warning "No permissions found for the managed identity. Manual intervention may be required."
    }
}
catch {
    Write-Warning "Could not verify permissions: $($_.Exception.Message)"
}

Write-Host "Script completed successfully!"
Write-Host "Managed Identity Object ID: $managedIdentityObjectId"
Write-Host "Key Vault: $keyVaultName"
Write-Host "Secret URI: $secretUri"
