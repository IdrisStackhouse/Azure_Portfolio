# audit-network.ps1
# Quick exposure and tagging audit for the current Azure subscription.
# Requires: Azure CLI (az) signed in with `az login`, run from PowerShell.
# Read-only: it lists things and changes nothing.

Write-Host "Subscription:" (az account show --query name -o tsv)
Write-Host ""

# 1. Public IP address resources
Write-Host "== 1. Public IP address resources =="
$publicIps = az network public-ip list `
    --query "[].{Name:name, ResourceGroup:resourceGroup, Address:ipAddress}" `
    -o json | ConvertFrom-Json
if ($publicIps) { $publicIps | Format-Table -AutoSize } else { Write-Host "None found" }
Write-Host ""

# 2. Broad inbound NSG rules (Inbound + Allow + source open to everyone)
Write-Host "== 2. Broad inbound NSG rules =="
$openSources = @('*', 'Internet', '0.0.0.0/0')
$nsgs = az network nsg list -o json | ConvertFrom-Json
$broad = foreach ($nsg in $nsgs) {
    foreach ($rule in $nsg.securityRules) {
        if ($rule.direction -eq 'Inbound' -and
            $rule.access -eq 'Allow' -and
            $openSources -contains $rule.sourceAddressPrefix) {
            [pscustomobject]@{
                NSG      = $nsg.name
                Rule     = $rule.name
                Priority = $rule.priority
                Port     = $rule.destinationPortRange
                Source   = $rule.sourceAddressPrefix
            }
        }
    }
}
if ($broad) { $broad | Format-Table -AutoSize } else { Write-Host "None found" }
Write-Host ""

# 3. Resources with no tags
Write-Host "== 3. Resources with no tags =="
$untagged = az resource list `
    --query "[?tags==null].{Name:name, Type:type, ResourceGroup:resourceGroup}" `
    -o json | ConvertFrom-Json
if ($untagged) { $untagged | Format-Table -AutoSize } else { Write-Host "None found" }