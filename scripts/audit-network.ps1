# audit-network.ps1
# Quick exposure and tagging audit for the current Azure subscription.
# Requires: Azure CLI (az) signed in with `az login`, run from PowerShell.
# Read-only: it lists things and changes nothing.
#
# Note: each check lists resources one resource group at a time. The
# subscription-wide `az ... list` calls returned almost nothing in testing
# (`az resource list` reported 1 resource when about 20 existed), so an
# audit built on them reported "None found" even when a bad rule was present.

Write-Host "Subscription:" (az account show --query name -o tsv)
Write-Host ""

$groups = @(az group list --query "[].name" -o tsv)
if (-not $groups) { Write-Host "No resource groups found"; return }

# 1. Public IP address resources
Write-Host "== 1. Public IP address resources =="
$publicIps = foreach ($g in $groups) {
    az network public-ip list -g $g `
        --query "[].{Name:name, ResourceGroup:resourceGroup, Address:ipAddress}" `
        -o json | ConvertFrom-Json
}
if ($publicIps) { $publicIps | Format-Table -AutoSize } else { Write-Host "None found" }
Write-Host ""

# 2. Broad inbound NSG rules (Inbound + Allow + source open to everyone)
Write-Host "== 2. Broad inbound NSG rules =="
$openSources = @('*', 'Internet', '0.0.0.0/0')
$nsgs = foreach ($g in $groups) { az network nsg list -g $g -o json | ConvertFrom-Json }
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

# 3. Resources with no tags (no tags at all, or an empty tag set)
Write-Host "== 3. Resources with no tags =="
$untagged = foreach ($g in $groups) {
    az resource list -g $g `
        --query '[?tags==null || tags==`{}`].{Name:name, Type:type, ResourceGroup:resourceGroup}' `
        -o json | ConvertFrom-Json
}
if ($untagged) { $untagged | Format-Table -AutoSize } else { Write-Host "None found" }
