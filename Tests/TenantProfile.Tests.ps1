BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop

    function Get-TestInventory {
        $user = {
            param($Id, $Name, [int]$Excluded, [bool]$Sync, $Status = 'Found')
            [pscustomobject]@{
                Id = $Id; Status = $Status; DisplayName = $Name; UserPrincipalName = if ($Name) { "$Name-upn" } else { $null }
                AccountEnabled = $true; Synced = $false; IsSyncAccount = $Sync
                ExcludedBy = @(1..$Excluded | Where-Object { $Excluded } | ForEach-Object { "policy-$_" }); IncludedBy = @()
            }
        }
        [pscustomobject]@{
            TenantId = 'tenant-1'
            TenantDomain = 'fixture.onmicrosoft.com'
            Hybrid = $true
            CapturedAtUtc = '2026-09-24T00:00:00Z'
            Organization = @{ countryLetterCode = 'US' }
            Policies = @(
                @{ displayName = 'p1'; conditions = @{ locations = @{ includeLocations = @('All'); excludeLocations = @('loc-us-2') } } }
                @{ displayName = 'p2'; conditions = @{ users = @{} } }
            )
            NamedLocations = @(
                @{ '@odata.type' = '#microsoft.graph.countryNamedLocation'; id = 'loc-us-1'; displayName = 'US Region'; countriesAndRegions = @('US'); createdDateTime = '2021-01-01' }
                @{ '@odata.type' = '#microsoft.graph.countryNamedLocation'; id = 'loc-us-2'; displayName = 'US Region'; countriesAndRegions = @('US'); createdDateTime = '2021-01-02' }
                @{ '@odata.type' = '#microsoft.graph.countryNamedLocation'; id = 'loc-multi'; displayName = 'North America'; countriesAndRegions = @('US', 'CA') }
                @{ '@odata.type' = '#microsoft.graph.ipNamedLocation'; id = 'loc-ip'; displayName = 'Office' }
            )
            Groups = @(
                @{ id = 'g-mfa'; displayName = 'Group-EnableO365MFA'; onPremisesSyncEnabled = $true }
                @{ id = 'g-mfa-azure'; displayName = 'Group-EnableO365MFA_azure'; onPremisesSyncEnabled = $null }
                @{ id = 'g-rx-1'; displayName = 'Group-RestrictExternalAccess'; onPremisesSyncEnabled = $true }
                @{ id = 'g-rx-2'; displayName = 'Old-RestrictExternal'; onPremisesSyncEnabled = $null }
                @{ id = 'g-other'; displayName = 'Group-RadiusSSLVPN'; onPremisesSyncEnabled = $true }
            )
            ReferencedUsers = @(
                & $user 'u-admin' 'admin' 3 $false
                & $user 'u-sync' 'sync' 3 $true
                & $user 'u-gone' $null 1 $false 'NotFound'
                & $user 'u-included' 'included-only' 0 $false
            )
            SyncAccounts = @([pscustomobject]@{ Id = 'u-sync'; Status = 'Found'; DisplayName = 'sync'; UserPrincipalName = 'sync-upn'; Synced = $false; AccountEnabled = $true })
            BreakGlassCandidates = @(@{ id = 'u-bg'; displayName = 'breakglass01'; userPrincipalName = 'breakglass01-upn'; accountEnabled = $true; onPremisesSyncEnabled = $null })
        }
    }

    function Invoke-Build {
        param([hashtable]$Extra = @{})
        $buildArgs = @{ Inventory = (Get-TestInventory); ConfigRoot = $TestDrive; Force = $true } + $Extra
        New-NSPConditionalAccessTenantProfile @buildArgs
    }
}

Describe 'Tenant profile proposal' {
    BeforeAll {
        $script:proposal = InModuleScope NSP.M365.ConditionalAccess -Parameters @{ inventory = (Get-TestInventory) } {
            param($inventory) Get-NSPConditionalAccessProfileProposal -Inventory $inventory
        }
    }

    It 'suggests categories: sync role -> service account, breakglass name -> breakglass, otherwise review' {
        $byId = @{}; foreach ($a in $script:proposal.Accounts) { $byId[$a.Id] = $a }
        $byId['u-sync'].SuggestedCategory | Should -Be 'ServiceAccount'
        $byId['u-bg'].SuggestedCategory | Should -Be 'BreakGlass'
        $byId['u-admin'].SuggestedCategory | Should -Be 'Review'
        $byId.ContainsKey('u-included') | Should -BeFalse -Because 'only excluded users are candidates'
        $script:proposal.Accounts[0].ExcludedByCount | Should -Be 3
        @($script:proposal.StaleExclusions | ForEach-Object Id) | Should -Be @('u-gone')
    }

    It 'proposes a single group match with its _azure companion, and never guesses between several' {
        $slots = @{}; foreach ($s in $script:proposal.GroupSlots) { $slots[$s.Slot] = $s }
        $slots['EnableMFA'].Status | Should -Be 'Proposed'
        $slots['EnableMFA'].Proposal.Id | Should -Be 'g-mfa'
        $slots['EnableMFA'].Proposal.Companion.Id | Should -Be 'g-mfa-azure'
        $slots['RestrictExternal'].Status | Should -Be 'Ambiguous'
        $slots['RestrictExternal'].Proposal | Should -BeNullOrEmpty
        $slots['MFACatchAll'].Status | Should -Be 'Missing'
    }

    It 'binds a country to the referenced location among duplicates, ignoring multi-country locations' {
        $us = $script:proposal.Countries | Where-Object Country -eq 'US'
        $us.Status | Should -Be 'Proposed'
        $us.Proposal.Id | Should -Be 'loc-us-2'
        @($us.Candidates | ForEach-Object Id) | Should -Be @('loc-us-2', 'loc-us-1')
    }
}

Describe 'New-NSPConditionalAccessTenantProfile' {
    BeforeAll {
        $registrations = Join-Path $TestDrive 'Config\Local\AppRegistrations'
        New-Item -ItemType Directory -Path $registrations -Force | Out-Null
        @{ TenantId = 'tenant-1'; ClientId = 'client-1' } | ConvertTo-Json | Set-Content (Join-Path $registrations 'tenant-1.json')
    }

    It 'never picks breakglass automatically' {
        { Invoke-Build -Extra @{ AcceptProposals = $true } } | Should -Throw '*No breakglass account chosen*breakglass01-upn*'
    }

    It 'stops on an ambiguous slot even with -AcceptProposals' {
        { Invoke-Build -Extra @{ BreakGlassId = 'u-bg'; AcceptProposals = $true } } | Should -Throw '*RestrictExternal is Ambiguous*'
    }

    It 'requires a decision for an unambiguous proposal unless -AcceptProposals' {
        { Invoke-Build -Extra @{ BreakGlassId = 'u-bg'; GroupId = @{ RestrictExternal = 'g-rx-1' } } } | Should -Throw '*EnableMFA is Proposed*'
    }

    It 'saves a profile with bound, companion, and missing slots' {
        $result = Invoke-Build -Extra @{ BreakGlassId = 'u-bg'; AcceptProposals = $true; GroupId = @{ RestrictExternal = @('g-rx-1') } }
        $result.Path | Should -Be (Join-Path $TestDrive 'Config\Local\TenantProfiles\tenant-1.json')
        $saved = Get-Content $result.Path -Raw | ConvertFrom-Json

        $saved.ClientId | Should -Be 'client-1'
        $saved.BreakGlass.Ids | Should -Be @('u-bg')
        $saved.ServiceAccounts.Ids | Should -Be @('u-sync') -Because 'detected sync accounts are the default'
        $saved.Groups.EnableMFA.Ids | Should -Be @('g-mfa', 'g-mfa-azure')
        $saved.Groups.EnableMFA.Labels | Should -Be @('Group-EnableO365MFA', 'Group-EnableO365MFA_azure')
        $saved.Groups.RestrictExternal.Ids | Should -Be @('g-rx-1')
        $saved.Groups.MFACatchAll.Missing | Should -BeTrue
        $saved.Groups.MFACatchAll.DefaultName | Should -Be 'Group-MFACatchAll'
        $saved.NamedLocations.Countries.US | Should -Be 'loc-us-2'
        @($result.StaleExclusions | ForEach-Object Id) | Should -Be @('u-gone')
    }

    It 'records reviewed-none service accounts and refuses to overwrite without -Force' {
        $result = Invoke-Build -Extra @{ BreakGlassId = 'u-bg'; AcceptProposals = $true; GroupId = @{ RestrictExternal = 'g-rx-1' }; ServiceAccountId = @() }
        @((Get-Content $result.Path -Raw | ConvertFrom-Json).ServiceAccounts.Ids).Count | Should -Be 0
        { New-NSPConditionalAccessTenantProfile -Inventory (Get-TestInventory) -ConfigRoot $TestDrive -BreakGlassId 'u-bg' -AcceptProposals -GroupId @{ RestrictExternal = 'g-rx-1' } } |
            Should -Throw '*already exists*'
    }

    It 'keeps travel, coverage, options, strengths, and travel country bindings on a forced rebuild' {
        $result = Invoke-Build -Extra @{ BreakGlassId = 'u-bg'; AcceptProposals = $true; GroupId = @{ RestrictExternal = 'g-rx-1' } }
        Set-NSPConditionalAccessTenantOption -TenantProfile $result.Path -Registration TapEverywhere -Confirm:$false | Out-Null
        $saved = Get-Content $result.Path -Raw | ConvertFrom-Json
        $saved | Add-Member -NotePropertyName Travel -NotePropertyValue ([pscustomobject]@{ SessionHours = 12; Entries = [pscustomobject]@{ FR = [pscustomobject]@{ Kind = 'Country'; Countries = @('FR'); Ids = @('g-fr') } } })
        $saved | Add-Member -NotePropertyName AuthenticationStrengths -NotePropertyValue ([pscustomobject]@{ TapOnly = 'str-1' })
        $saved | Add-Member -NotePropertyName HomeCountryGroups -NotePropertyValue @{ '01' = @{ Name = 'Japan residents'; Countries = @('US', 'JP'); Ids = @('00000000-0000-4000-8000-000000000101') } }
        $saved.NamedLocations.Countries | Add-Member -NotePropertyName FR -NotePropertyValue 'loc-fr'
        $saved | ConvertTo-Json -Depth 10 | Set-Content $result.Path

        $rebuilt = New-NSPConditionalAccessTenantProfile -Inventory (Get-TestInventory) -ConfigRoot $TestDrive -BreakGlassId 'u-bg' -AcceptProposals -GroupId @{ RestrictExternal = 'g-rx-1' } -Force
        $after = Get-Content $rebuilt.Path -Raw | ConvertFrom-Json
        $after.Options.Registration | Should -Be 'TapEverywhere'
        $after.Travel.Entries.FR.Ids | Should -Be @('g-fr')
        $after.AuthenticationStrengths.TapOnly | Should -Be 'str-1'
        $after.NamedLocations.Countries.FR | Should -Be 'loc-fr'
        $after.HomeCountryGroups.'01'.Countries | Should -Be @('US', 'JP')
        $after.HomeCountryGroups.'01'.Ids | Should -Be @('00000000-0000-4000-8000-000000000101')
    }

    It 'produces a profile the resolver uses, and refuses policies that need a missing slot' {
        $result = Invoke-Build -Extra @{ BreakGlassId = 'u-bg'; AcceptProposals = $true; GroupId = @{ RestrictExternal = 'g-rx-1' } }
        $saved = Get-Content $result.Path -Raw | ConvertFrom-Json

        $body = Get-NSPConditionalAccessDefinition -Id 'NSP-BASE-MFA-01' | Resolve-NSPConditionalAccessPolicy -TenantProfile $saved
        $body.conditions.users.includeGroups | Should -Be @('g-mfa', 'g-mfa-azure')
        $body.conditions.users.excludeUsers | Should -Be @('u-bg', 'u-sync')
        { Get-NSPConditionalAccessDefinition -Id 'NSP-INTUNE-COMPLY-02' | Resolve-NSPConditionalAccessPolicy -TenantProfile $saved } |
            Should -Throw '*{Group:MFACatchAll} has no object IDs*'
    }

    It 'lets the operator sort accounts and choose groups and countries interactively' {
        Mock Write-NSPConsoleLine { } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPChoice { 'BreakGlass' } -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Prompt -eq 'Category for admin' }
        Mock Read-NSPChoice { 'ServiceAccount' } -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Prompt -eq 'Category for sync' }
        Mock Read-NSPChoice { 'Neither' } -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Prompt -eq 'Category for breakglass01' }
        Mock Read-NSPChoice { $Choices[-1].Value } -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Prompt -like 'Group for slot *' }
        Mock Read-NSPChoice { $Choices[0].Value } -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Prompt -like 'Named location*' }

        $result = Invoke-Build -Extra @{ Interactive = $true }
        $result.Profile.BreakGlass.Ids | Should -Be @('u-admin')
        $result.Profile.ServiceAccounts.Ids | Should -Be @('u-sync')
        $result.Profile.Groups.EnableMFA.Missing | Should -BeTrue -Because 'the operator chose None for every slot'
        $result.Profile.NamedLocations.Countries.US | Should -Be 'loc-us-2'
        Should -Invoke Read-NSPConfirm -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Prompt -like 'Save the tenant profile*' }
    }
}
