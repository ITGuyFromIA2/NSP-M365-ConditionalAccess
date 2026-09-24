<#
.SYNOPSIS
    Captures the Graph request bodies the legacy wizard builds, as golden files for the parity tests.
.DESCRIPTION
    Runs the legacy MGGraph2 Prepare-CARules function (extracted through the parser, so none of
    the script's top-level code runs) over Legacy\Policies\*.ps1. Every Graph lookup is answered
    by an offline mock whose object IDs match Tests\Fixtures\TenantProfile.json and
    Directory.json. The body assembly repeats the legacy policy-creation loop unchanged.

    A legacy warning (unresolved user, group, or app) stops the capture, so a golden file can
    never silently miss an assignment. Output is written raw, in the legacy shape and casing,
    with keys sorted for stable diffs; normalization happens in the tests.

    Rerun only if Legacy\ changes, which it should not.
.EXAMPLE
    .\tools\Export-LegacyParityBodies.ps1
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'The legacy policy files dot-sourced below read these variables.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Offline stub of a Graph cmdlet that throws if called.')]
[CmdletBinding()]
param(
    [string]$OutputPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'Tests\Fixtures\LegacyParity')
)

$ErrorActionPreference = 'Stop'
$WarningPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$legacyScript = Join-Path $repoRoot 'Legacy\Prepare-CARules-MGGraph2.ps1'

# Extract the legacy functions without running the script.
$ast = [System.Management.Automation.Language.Parser]::ParseFile($legacyScript, [ref]$null, [ref]$null)
foreach ($name in 'Prepare-CARules', 'Create-GeoLocation') {
    $definition = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
    if (-not $definition) { throw "Legacy function $name was not found." }
    . ([scriptblock]::Create($definition.Extent.Text))
}

# Offline directory. IDs match Tests\Fixtures\TenantProfile.json and Directory.json.
$fixtureGroups = @{
    'Group-EnableO365MFA' = 'id-group-EnableMFA'
    'Group-RestrictExternalAccess' = 'id-group-RestrictExternal'
    'Group-MFACatchAll' = 'id-group-MFACatchAll'
    'Group-EnableExternalRegistration' = 'id-group-ExternalRegistration'
}
$fixtureApps = @{
    'Apple Business Manager' = 'appid-apple-business-manager'
    'Microsoft Intune' = 'appid-microsoft-intune'
    'Microsoft Intune Enrollment' = 'appid-microsoft-intune-enrollment'
}

function Get-MgUser {
    param($UserId)
    if ($UserId -eq 'breakglass-upn') { return [pscustomobject]@{ Id = 'id-user-breakglass' } }
    throw "Unknown fixture user $UserId"
}
function Get-MgGroup {
    param($Filter)
    if ($Filter -match "displayName eq '(.+)'" -and $fixtureGroups.ContainsKey($Matches[1])) {
        return [pscustomobject]@{ Id = $fixtureGroups[$Matches[1]] }
    }
}
function Get-MgServicePrincipal {
    param($Filter)
    if ($Filter -match "displayName eq '(.+)'" -and $fixtureApps.ContainsKey($Matches[1])) {
        return [pscustomobject]@{ AppId = $fixtureApps[$Matches[1]] }
    }
}
function Get-MgIdentityConditionalAccessNamedLocation {
    [pscustomobject]@{
        '@odata.type' = '#microsoft.graph.countryNamedLocation'
        Id = 'id-location-US'
        DisplayName = 'US Region'
        CountriesAndRegions = @('US')
    }
}
function New-MgIdentityConditionalAccessNamedLocation { throw 'The capture must not create named locations.' }

function ConvertTo-SortedObject {
    param($Value)
    if ($Value -is [System.Collections.IDictionary]) {
        $sorted = [ordered]@{}
        foreach ($key in @($Value.Keys) | Sort-Object) { $sorted[$key] = ConvertTo-SortedObject $Value[$key] }
        return $sorted
    }
    if ($Value -is [string]) { return $Value }
    if ($Value -is [System.Collections.IEnumerable]) { return , @($Value | ForEach-Object { ConvertTo-SortedObject $_ }) }
    $Value
}

# Variables the legacy policy files read from their caller.
$BreakGlass = @('breakglass-upn')
$EnableMFA = 'Group-EnableO365MFA'
$RestrictExternal = 'Group-RestrictExternalAccess'
$MFACatchall = 'Group-MFACatchAll'
$EnableExternalRegistration = 'Group-EnableExternalRegistration'
$GroupInclude_BasePolicies = @($EnableMFA, $MFACatchall)
$GroupInclude_IntunePolicies = $GroupInclude_BasePolicies

New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null
foreach ($file in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Legacy\Policies') -Filter '*.ps1' | Sort-Object Name) {
    $RuleDefs = @()
    . $file.FullName
    $Policy = @(Prepare-CARules -RuleDefs $RuleDefs)[0]

    # Unchanged from the legacy creation loop.
    $policyParams = @{
        DisplayName = "$($Policy.DisplayName)"
        State = $Policy.Definition.Status.ToLower()
    }
    if ($Policy.Conditions.Count -gt 0) {
        $cleanConditions = @{}
        foreach ($key in $Policy.Conditions.Keys) {
            $value = $Policy.Conditions[$key]
            if ($value -is [hashtable] -and $value.Count -gt 0) {
                $cleanConditions[$key] = $value
            } elseif ($value -isnot [hashtable]) {
                $cleanConditions[$key] = $value
            }
        }
        if ($cleanConditions.Count -gt 0) {
            $policyParams['Conditions'] = $cleanConditions
        }
    }
    if ($Policy.GrantControls.Count -gt 0) {
        $policyParams['GrantControls'] = $Policy.GrantControls
    }
    if ($Policy.SessionControls.Count -gt 0) {
        $policyParams['SessionControls'] = $Policy.SessionControls
    }

    $record = [ordered]@{
        LegacyFile = $file.Name
        Body = ConvertTo-SortedObject $policyParams
    }
    $target = Join-Path $OutputPath ($file.BaseName + '.json')
    ConvertTo-Json -InputObject $record -Depth 20 | Set-Content -LiteralPath $target -Encoding UTF8
    "Captured $($file.Name)"
}
