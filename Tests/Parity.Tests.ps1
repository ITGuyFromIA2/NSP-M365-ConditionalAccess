# Converted definitions must resolve to the same Graph body the legacy wizard built.
# Golden files: Tests\Fixtures\LegacyParity, captured by tools\Export-LegacyParityBodies.ps1.

BeforeDiscovery {
    $fixtureRoot = Join-Path $PSScriptRoot 'Fixtures\LegacyParity'
    $map = Import-PowerShellDataFile -Path (Join-Path $fixtureRoot 'LegacyMap.psd1')
    $script:cases = foreach ($legacyName in $map.Keys | Sort-Object) {
        @{ LegacyName = $legacyName; Id = $map[$legacyName] }
    }
}

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    . (Join-Path $PSScriptRoot 'Support\ConvertTo-ParityShape.ps1')
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    $script:fixtureRoot = Join-Path $PSScriptRoot 'Fixtures'
    $script:tenantProfile = Get-Content (Join-Path $script:fixtureRoot 'TenantProfile.json') -Raw | ConvertFrom-Json
    $script:directory = Get-Content (Join-Path $script:fixtureRoot 'Directory.json') -Raw | ConvertFrom-Json
    # The legacy wizard had no travel groups: NSP-BASE-GEO-01's {TravelGroups:Enforced} resolves to nothing.
    $script:directory | Add-Member -NotePropertyName TravelGroups -NotePropertyValue @{ Active = @(); Enforced = @() }
}

Describe 'Legacy parity' {
    It 'maps every legacy golden file and every shipped definition exactly once' {
        $map = Import-PowerShellDataFile -Path (Join-Path $script:fixtureRoot 'LegacyParity\LegacyMap.psd1')
        $golden = @(Get-ChildItem (Join-Path $script:fixtureRoot 'LegacyParity') -Filter '*.json' | Select-Object -ExpandProperty BaseName)
        # Definitions new with the module (no legacy wizard file) say so in Notes.
        $shipped = @(Get-NSPConditionalAccessDefinition | Where-Object { $_['Notes'] -notlike 'New with the module*' } | ForEach-Object { $_['Id'] })

        @(Compare-Object $golden @($map.Keys)).Count | Should -Be 0
        @(Compare-Object $shipped @($map.Values)).Count | Should -Be 0
    }

    It '<Id> resolves to the same body as legacy <LegacyName>' -ForEach $cases {
        $legacy = Get-Content (Join-Path $script:fixtureRoot "LegacyParity\$LegacyName.json") -Raw | ConvertFrom-Json
        # Recorded, deliberate departures (Divergences.psd1) replace the legacy value first.
        $divergence = (Import-PowerShellDataFile -Path (Join-Path $script:fixtureRoot 'LegacyParity\Divergences.psd1'))[$Id]
        if ($divergence) {
            foreach ($path in $divergence.Set.Keys) {
                $parts = $path -split '\.'
                $node = $legacy.Body
                foreach ($part in $parts[0..($parts.Count - 2)]) { $node = $node.$part }
                $node.($parts[-1]) = $divergence.Set[$path]
            }
        }
        $resolved = Get-NSPConditionalAccessDefinition -Id $Id |
            Resolve-NSPConditionalAccessPolicy -TenantProfile $script:tenantProfile -Directory $script:directory

        Get-ParityJson $resolved | Should -BeExactly (Get-ParityJson $legacy.Body)
    }

    It '<Id> is named by the standard and created in report-only' -ForEach $cases {
        $resolved = Get-NSPConditionalAccessDefinition -Id $Id |
            Resolve-NSPConditionalAccessPolicy -TenantProfile $script:tenantProfile -Directory $script:directory

        $resolved.displayName | Should -BeLike "$Id *"
        $resolved.state | Should -Be 'enabledForReportingButNotEnforced'
    }
}

Describe 'Parity normalizer' {
    It 'still detects a real difference' {
        $a = @{ Conditions = @{ Users = @{ ExcludeUsers = @('id-user-breakglass') } } }
        $b = @{ conditions = @{ users = @{ excludeUsers = @() } } }
        Get-ParityJson $a | Should -Not -Be (Get-ParityJson $b)
    }

    It 'treats casing, one-item scalars, and order as equal' {
        $a = @{ GrantControls = @{ BuiltInControls = @('CompliantDevice', 'mfa') }; Conditions = @{ Applications = @{ IncludeUserActions = 'urn:user:registersecurityinfo' } } }
        $b = @{ grantControls = @{ builtInControls = @('mfa', 'compliantDevice') }; conditions = @{ applications = @{ includeUserActions = @('urn:user:registersecurityinfo') } } }
        Get-ParityJson $a | Should -BeExactly (Get-ParityJson $b)
    }
}
