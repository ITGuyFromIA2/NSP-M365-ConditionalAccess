# Tenants set up before this tool: older naming, client group names, and the per-country travel
# model, as found in client tenants (names and countries invented), on top of the sanitized dev-tenant fixture.

BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:homeLocation = '00000000-0000-4000-8000-000000000008'

    function Get-TravelPolicyFixture {
        param([string]$Id, [string]$Name, [string]$Group, [string[]]$Locations, [string[]]$ExcludeUsers = @(), [string]$State = 'enabled')
        [pscustomobject]@{
            id = $Id; displayName = $Name; state = $State; templateId = $null
            conditions = [pscustomobject]@{
                clientAppTypes = @('all')
                applications = [pscustomobject]@{ includeApplications = @('All'); excludeApplications = @(); includeUserActions = @() }
                users = [pscustomobject]@{ includeUsers = @(); excludeUsers = $ExcludeUsers; includeGroups = @($Group); excludeGroups = @(); includeRoles = @(); excludeRoles = @() }
                locations = [pscustomobject]@{ includeLocations = @('All'); excludeLocations = $Locations }
            }
            grantControls = [pscustomobject]@{ operator = 'OR'; builtInControls = @('block') }
            sessionControls = $null
        }
    }
    function Get-LegacyTravelTenant {
        # Returns @{ Inventory; ProfilePath; Root } for a tenant with Japan and Peru travel policies,
        # a broken Norway one, an unused Kenya group, and a shared 7-day travel session policy.
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $profilePath = Join-Path $root 'profile.json'
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $profilePath
        $inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
        $inventory.Groups = @($inventory.Groups) + @(
            foreach ($pair in @(@('g-jp', 'CONF_AllowAccess_Japan'), @('g-pe', 'CONF_AllowAccess_Peru'), @('g-no', 'CONF_AllowAccess_Norway'), @('g-ke', 'CONF_AllowAccess_Kenya'))) {
                [pscustomobject]@{ id = $pair[0]; displayName = $pair[1]; onPremisesSyncEnabled = $true }
            })
        $inventory.NamedLocations = @($inventory.NamedLocations) + @(
            foreach ($iso in 'JP', 'PE', 'NO') { [pscustomobject]@{ '@odata.type' = '#microsoft.graph.countryNamedLocation'; id = "loc-$iso"; displayName = "GEO - $iso"; countriesAndRegions = @($iso) } })
        $session = Get-TravelPolicyFixture 'p-session' 'Allow Access - Travel MFA & 7-day Session Control' 'g-jp' @()
        $session.conditions.users.includeGroups = @('g-jp', 'g-pe')
        $session.conditions.locations = $null
        $session.grantControls.builtInControls = @('mfa')
        $session.sessionControls = [pscustomobject]@{ signInFrequency = [pscustomobject]@{ value = 7; type = 'days'; isEnabled = $true } }
        $inventory.Policies = @($inventory.Policies) + @(
            Get-TravelPolicyFixture 'p-jp' 'Allow Access - ONLY Japan & USA' 'g-jp' @($script:homeLocation, 'loc-JP')
            Get-TravelPolicyFixture 'p-pe' 'Allow Access - ONLY Peru & USA' 'g-pe' @('loc-PE', $script:homeLocation) -ExcludeUsers @('00000000-0000-4000-8000-000000000007')
            Get-TravelPolicyFixture 'p-no' 'Allow Access - ONLY Norway & USA' 'g-no' @()
            $session
        )
        # The home-country block excludes Japan and the broken Norway group, but not Peru.
        $geo = @($inventory.Policies | Where-Object displayName -eq 'Only Allow Access from USA')[0]
        $geo.conditions.users.excludeGroups = @('g-jp', 'g-no')
        @{ Inventory = $inventory; ProfilePath = $profilePath; Root = $root }
    }
    function Get-PlanRow { param($Plan, [string]$Id) @($Plan.Items | Where-Object ItemId -eq $Id)[0] }
}

Describe 'Policy name keys' {
    It 'reduces older naming variants to the legacy name' -ForEach @(
        @{ Name = 'NSP - Admin - MFA Policy (Exempt Admin)'; Key = 'admin mfa policy' }
        @{ Name = 'Pre - NSP - Intune - MFA for Join'; Key = 'intune mfa for join' }
        @{ Name = 'Intune - Android & iOS base req'; Key = 'intune android and ios base req' }
        @{ Name = 'Admin - MFA Policy'; Key = 'admin mfa policy' }
    ) {
        InModuleScope NSP.M365.ConditionalAccess -Parameters @{ Name = $Name } { param($Name) ConvertTo-NSPConditionalAccessNameKey $Name } | Should -Be $Key
    }

    It 'matches a renamed legacy policy by its name key instead of creating a duplicate' {
        $inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
        @($inventory.Policies | Where-Object displayName -eq 'Require MFA from non-trusted locations')[0].displayName = 'Pre - NSP - Require MFA from non-trusted locations (old)'
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $inventory -TenantProfile (Join-Path $script:fixtures 'TenantProfile.json') -ConfigRoot (Join-Path $TestDrive 'names')
        $item = Get-PlanRow $plan 'NSP-BASE-MFA-01'
        $item.Action | Should -Be 'AdoptOrReview'
        $item.Confidence | Should -Be 'LegacyName'
    }
}

Describe 'Group slots named by the client' {
    It 'proposes the group the matching live policy uses, whatever its name' {
        $inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
        @($inventory.Groups | Where-Object displayName -eq 'Group-EnableO365MFA')[0].displayName = 'CONF_Office'
        # The fixture policy also includes a second group, whose _azure name the sanitizer replaced.
        $mfa = @($inventory.Policies | Where-Object displayName -eq 'Require MFA from non-trusted locations')[0]
        $mfa.conditions.users.includeGroups = @($mfa.conditions.users.includeGroups[0])
        $slot = InModuleScope NSP.M365.ConditionalAccess -Parameters @{ Inventory = $inventory } {
            param($Inventory) (Get-NSPConditionalAccessProfileProposal -Inventory $Inventory).GroupSlots | Where-Object Slot -eq 'EnableMFA'
        }
        $slot.Status | Should -Be 'Proposed'
        $slot.Proposal.DisplayName | Should -Be 'CONF_Office'
        $slot.Proposal.UsedBy | Should -Be 'Require MFA from non-trusted locations'
    }

    It 'recognizes the CONF_ naming by pattern' {
        $slots = InModuleScope NSP.M365.ConditionalAccess { Get-NSPConditionalAccessGroupSlot }
        $match = { param($Slot, $Name) [bool]@(($slots | Where-Object Slot -eq $Slot).Patterns | Where-Object { $Name -like $_ }).Count }
        & $match 'EnableMFA' 'CONF_MFA' | Should -BeTrue
        & $match 'EnableMFA' 'CONF_MFAExempt' | Should -BeFalse
        & $match 'RestrictExternal' 'CONF_InternalOnlyUsers' | Should -BeTrue
    }
}

Describe 'Import-NSPConditionalAccessTravel' {
    BeforeEach {
        $script:t = Get-LegacyTravelTenant
        $script:rows = @(Import-NSPConditionalAccessTravel -Inventory $script:t.Inventory -TenantProfile $script:t.ProfilePath -Confirm:$false)
        $script:saved = Get-Content $script:t.ProfilePath -Raw | ConvertFrom-Json
    }

    It 'imports each single-country policy as an entry bound to its group and location' {
        @($script:rows | Where-Object Result -eq 'Imported' | ForEach-Object Key | Sort-Object) | Should -Be @('JP', 'PE', 'SESSION')
        $jp = $script:saved.Travel.Entries.JP
        $jp.Ids | Should -Be @('g-jp')
        $jp.DefaultName | Should -Be 'CONF_AllowAccess_Japan'
        $jp.ImportedPolicyId | Should -Be 'p-jp'
        $script:saved.NamedLocations.Countries.JP | Should -Be 'loc-JP'
        $script:saved.Travel.ImportedSessionPolicyId | Should -Be 'p-session'
        $script:saved.Travel.SessionHours | Should -Be 168
    }

    It 'reports what it will not import, and why' {
        (@($script:rows | Where-Object Policy -eq 'Allow Access - ONLY Norway & USA')[0]).Notes | Should -Match 'excludes no location'
        @($script:rows | Where-Object Result -eq 'Unused' | ForEach-Object Group) | Should -Contain 'CONF_AllowAccess_Kenya'
        (@($script:rows | Where-Object Key -eq 'PE')[0]).Notes | Should -Match "does not exclude 'CONF_AllowAccess_Peru'"
        (@($script:rows | Where-Object Key -eq 'PE')[0]).Notes | Should -Match 'also excludes users or groups'
    }

    It 'changes nothing with -WhatIf, and skips entries it already has' {
        $other = Get-LegacyTravelTenant
        $before = Get-Content $other.ProfilePath -Raw
        Import-NSPConditionalAccessTravel -Inventory $other.Inventory -TenantProfile $other.ProfilePath -WhatIf | Out-Null
        Get-Content $other.ProfilePath -Raw | Should -Be $before
        $again = @(Import-NSPConditionalAccessTravel -Inventory $script:t.Inventory -TenantProfile $script:t.ProfilePath -Confirm:$false)
        @($again | Where-Object Result -eq 'Imported').Count | Should -Be 0
        (@($again | Where-Object Policy -eq 'Allow Access - ONLY Japan & USA')[0]).Notes | Should -Match 'already exists'
    }

    It 'plans adoption of the imported policies, and keeps their groups excluded from the home-country block' {
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $script:t.Inventory -TenantProfile $script:t.ProfilePath -ConfigRoot $script:t.Root
        foreach ($id in 'NSP-TRAVEL-JP-01', 'NSP-TRAVEL-PE-01', 'NSP-TRAVEL-SESSION-01') {
            (Get-PlanRow $plan $id).Action | Should -Be 'AdoptOrReview'
            (Get-PlanRow $plan $id).Confidence | Should -Be 'Imported'
        }
        (Get-PlanRow $plan 'NSP-TRAVEL-JP-01').LiveObjectId | Should -Be 'p-jp'
        $geo = Get-PlanRow $plan 'NSP-BASE-GEO-01'
        @($geo.DesiredBody.conditions.users.excludeGroups | Sort-Object) | Should -Be @('g-jp', 'g-pe') -Because 'enabled imported travel policies already restrict their groups'
        $geo.Reason | Should -Match "removes these exclusions from a block policy.*group 'CONF_AllowAccess_Norway'"
        @($plan.Unmanaged.DisplayName) | Should -Contain 'Allow Access - ONLY Norway & USA'
    }
}
