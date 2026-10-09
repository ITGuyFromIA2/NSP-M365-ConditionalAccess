# Users and groups added to one policy's includes or excludes, and service accounts, kept in the
# tenant profile and resolved into the policy like the template's own targets.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:tenantId = (Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json).TenantId
    . (Join-Path $PSScriptRoot 'Support\Get-AppliedDevTenant.ps1')
    $script:user = 'aaaaaaaa-0000-4000-8000-000000000001'
    $script:group = 'bbbbbbbb-0000-4000-8000-000000000002'
    function Get-LivePolicy { param($Tenant, [string]$DefinitionId) $Tenant.Fake.Policies[(Get-OwnedId $Tenant $DefinitionId)] }
}

AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
}

Describe 'Policy targets in the tenant profile' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $script:profilePath = Join-Path $root 'profile.json'
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $script:profilePath
        $script:breakGlass = @((Get-Content $script:profilePath -Raw | ConvertFrom-Json).BreakGlass.Ids)[0]
    }

    It 'adds, lists, and removes additions per policy and field' {
        Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-BASE-GEO-01' -Field ExcludeUsers -Id $script:user -Label 'traveler@contoso.example' -Confirm:$false | Out-Null
        Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-ADMIN-MFA-01' -Field IncludeGroups -Id $script:group -Label 'Contractor admins' -Confirm:$false | Out-Null
        $rows = @(Get-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath | Where-Object Field -ne 'ServiceAccounts')
        @($rows | ForEach-Object { "$($_.PolicyId)/$($_.Field)/$($_.Label)" }) | Should -Be @('NSP-ADMIN-MFA-01/IncludeGroups/Contractor admins', 'NSP-BASE-GEO-01/ExcludeUsers/traveler@contoso.example')

        Remove-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-BASE-GEO-01' -Field ExcludeUsers -Id $script:user -Confirm:$false
        @(Get-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-BASE-GEO-01' | Where-Object Field -ne 'ServiceAccounts') | Should -BeNullOrEmpty
        (Get-Content $script:profilePath -Raw | ConvertFrom-Json).PolicyTargets.PSObject.Properties.Name | Should -Be @('NSP-ADMIN-MFA-01')
    }

    It 'refuses what would not mean anything, or is already there' {
        { Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-BASE-GEO-01' -Field IncludeUsers -Id $script:user -Label 'u' -Confirm:$false } | Should -Throw '*already applies to every user*'
        { Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-NOPE-01' -Field ExcludeUsers -Id $script:user -Label 'u' -Confirm:$false } | Should -Throw '*No policy definition*'
        { Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-BASE-GEO-01' -Field ExcludeUsers -Id $script:breakGlass -Label 'bg' -Confirm:$false } | Should -Throw '*breakglass*'
        Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-ADMIN-MFA-01' -Field IncludeUsers -Id $script:user -Label 'u' -Confirm:$false | Out-Null
        { Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-ADMIN-MFA-01' -Field ExcludeUsers -Id $script:user -Label 'u' -Confirm:$false } | Should -Throw '*already added*IncludeUsers*'
        { Remove-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-BASE-GEO-01' -Field ExcludeGroups -Id $script:group -Confirm:$false } | Should -Throw '*not added*'
    }

    It 'adds and removes service accounts' {
        $before = @((Get-Content $script:profilePath -Raw | ConvertFrom-Json).ServiceAccounts.Ids)
        Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -ServiceAccount -Id $script:user -Label 'scanner@contoso.example' -Confirm:$false | Out-Null
        { Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -ServiceAccount -Id $script:user -Label 'again' -Confirm:$false } | Should -Throw '*already a service account*'
        $service = (Get-Content $script:profilePath -Raw | ConvertFrom-Json).ServiceAccounts
        @($service.Ids) | Should -Be (@($before) + $script:user)
        @($service.Labels)[-1] | Should -Be 'scanner@contoso.example'
        Remove-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -ServiceAccount -Id $script:user -Confirm:$false
        @((Get-Content $script:profilePath -Raw | ConvertFrom-Json).ServiceAccounts.Ids) | Should -Be @($before)
    }

    It 'resolves additions into the policy body after the template''s own targets' {
        Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-BASE-GEO-01' -Field ExcludeGroups -Id $script:group -Label 'g' -Confirm:$false | Out-Null
        Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:profilePath -PolicyId 'NSP-ADMIN-MFA-01' -Field IncludeUsers -Id $script:user -Label 'u' -Confirm:$false | Out-Null
        $content = Get-Content $script:profilePath -Raw | ConvertFrom-Json
        $directory = @{ TravelGroups = @{ Active = @(); Enforced = @() } }
        $geo = Resolve-NSPConditionalAccessPolicy -Definition (Get-NSPConditionalAccessDefinition -Id 'NSP-BASE-GEO-01') -TenantProfile $content -Directory $directory
        @($geo.conditions.users.excludeGroups) | Should -Be @($script:group)
        $geo.conditions.users.excludeUsers | Should -Contain $script:breakGlass
        $admin = Resolve-NSPConditionalAccessPolicy -Definition (Get-NSPConditionalAccessDefinition -Id 'NSP-ADMIN-MFA-01') -TenantProfile $content -Directory $directory
        @($admin.conditions.users.includeUsers) | Should -Be @($script:user)
        @($admin.conditions.users.includeRoles).Count | Should -BeGreaterThan 10
    }

    It 'refuses to resolve a hand-edited include on a policy for every user' {
        $content = Get-Content $script:profilePath -Raw | ConvertFrom-Json
        $content | Add-Member -NotePropertyName PolicyTargets -NotePropertyValue ([pscustomobject]@{ 'NSP-BASE-GEO-01' = [pscustomobject]@{ IncludeUsers = @([pscustomobject]@{ Id = $script:user; Label = 'u' }) } })
        { Resolve-NSPConditionalAccessPolicy -Definition (Get-NSPConditionalAccessDefinition -Id 'NSP-BASE-GEO-01') -TenantProfile $content -Directory @{ TravelGroups = @{ Active = @(); Enforced = @() } } } | Should -Throw '*already includes every user*'
    }
}

Describe 'Policy targets through a plan and a run' {
    BeforeAll {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $script:t = Get-AppliedTenant 'policy-targets'
    }

    It 'updates only the policy that gained a user, and the run applies it' {
        Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:t.ProfilePath -PolicyId 'NSP-BASE-GEO-01' -Field ExcludeUsers -Id $script:user -Label 'traveler@contoso.example' -Confirm:$false | Out-Null
        $plan = Get-TenantPlan $script:t
        $geo = Get-PlanItem $plan 'NSP-BASE-GEO-01'
        $geo.Action | Should -Be 'UpdateInPlace'
        @($geo.Differences | ForEach-Object Field) | Should -Be @('users.excludeUsers')
        (Get-PlanItem $plan 'NSP-BASE-BLOCK-01').Action | Should -Be 'NoChange'
        Invoke-ApprovedItem $script:t $plan 'NSP-BASE-GEO-01' | Out-Null
        (Get-LivePolicy $script:t 'NSP-BASE-GEO-01').conditions.users.excludeUsers | Should -Contain $script:user
        (Get-PlanItem (Get-TenantPlan $script:t) 'NSP-BASE-GEO-01').Action | Should -Be 'NoChange'
    }

    It 'names the user a removal blocks again' {
        Remove-NSPConditionalAccessPolicyTarget -TenantProfile $script:t.ProfilePath -PolicyId 'NSP-BASE-GEO-01' -Field ExcludeUsers -Id $script:user -Confirm:$false
        $geo = Get-PlanItem (Get-TenantPlan $script:t) 'NSP-BASE-GEO-01'
        $geo.Action | Should -Be 'UpdateInPlace'
        $geo.Reason | Should -Match "removes these exclusions from a block policy.*user $script:user"
    }

    It 'keeps additions through a forced profile rebuild' {
        Add-NSPConditionalAccessPolicyTarget -TenantProfile $script:t.ProfilePath -PolicyId 'NSP-BASE-GEO-01' -Field ExcludeGroups -Id $script:group -Label 'g' -Confirm:$false | Out-Null
        $content = Get-Content $script:t.ProfilePath -Raw | ConvertFrom-Json
        New-NSPConditionalAccessTenantProfile -Inventory (Get-LiveInventory $script:t) -BreakGlassId @($content.BreakGlass.Ids) -ServiceAccountId @($content.ServiceAccounts.Ids) -AcceptProposals -Force -ConfigRoot $script:t.Root | Out-Null
        @(Get-NSPConditionalAccessPolicyTarget -TenantProfile $script:t.ProfilePath -PolicyId 'NSP-BASE-GEO-01' | Where-Object Field -eq 'ExcludeGroups' | ForEach-Object Id) | Should -Be @($script:group)
    }
}
