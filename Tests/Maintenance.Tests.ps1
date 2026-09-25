# Upkeep the planner proposes on its own: binding a synced on-premises group once it appears, and
# deleting unreferenced duplicate named locations. Runs against the applied dev tenant.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:tenantId = (Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json).TenantId
    . (Join-Path $PSScriptRoot 'Support\Get-AppliedDevTenant.ps1')
    function Add-SyncedGroup {
        param($Tenant, [string]$Name)
        $id = "synced-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
        $Tenant.Fake.Groups[$id] = @{ id = $id; displayName = $Name; onPremisesSyncEnabled = $true; securityEnabled = $true; mailEnabled = $false }
        $id
    }
}

AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
}

Describe 'Binding the synced on-premises group' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'binds the synced group next to the cloud-only companion once it has synced, then stops proposing it' {
        $t = Get-AppliedTenant ('bind-' + [guid]::NewGuid())
        Invoke-ApprovedItem $t (Get-TenantPlan $t) 'group:MFACatchAll' | Out-Null
        (Get-PlanItem (Get-TenantPlan $t) 'bindgroup:MFACatchAll') | Should -BeNullOrEmpty -Because 'nothing has synced yet'

        $syncedId = Add-SyncedGroup $t 'Group-MFACatchAll'
        $plan = Get-TenantPlan $t
        $bind = Get-PlanItem $plan 'bindgroup:MFACatchAll'
        $bind.Action | Should -Be 'BindSyncedGroup'
        $bind.Decision | Should -Be 'Pending'
        @(Invoke-ApprovedItem $t $plan 'bindgroup:MFACatchAll')[0].Result | Should -Be 'Succeeded'

        $slot = (Get-Content $t.ProfilePath -Raw | ConvertFrom-Json).Groups.MFACatchAll
        $slot.Ids | Should -Contain $syncedId
        $slot.Ids.Count | Should -Be 2
        (Get-PlanItem (Get-TenantPlan $t) 'bindgroup:MFACatchAll') | Should -BeNullOrEmpty
    }

    It 'binds an existing synced group for an empty slot instead of creating groups' {
        $t = Get-AppliedTenant ('bind-empty-' + [guid]::NewGuid())
        Add-SyncedGroup $t 'Group-EnableExternalRegistration' | Out-Null
        $plan = Get-TenantPlan $t
        (Get-PlanItem $plan 'bindgroup:ExternalRegistration').Action | Should -Be 'BindSyncedGroup'
        (Get-PlanItem $plan 'group:ExternalRegistration') | Should -BeNullOrEmpty
        (Get-PlanItem $plan 'group-onprem:ExternalRegistration') | Should -BeNullOrEmpty
        @((Get-PlanItem $plan 'NSP-BASE-REG-01').DependsOn) | Should -Be @('bindgroup:ExternalRegistration')
    }

    It 'refuses at run time if the group stopped being synced' {
        $t = Get-AppliedTenant ('bind-gone-' + [guid]::NewGuid())
        Invoke-ApprovedItem $t (Get-TenantPlan $t) 'group:MFACatchAll' | Out-Null
        $syncedId = Add-SyncedGroup $t 'Group-MFACatchAll'
        $plan = Get-TenantPlan $t
        $t.Fake.Groups[$syncedId].onPremisesSyncEnabled = $null
        { Invoke-ApprovedItem $t $plan 'bindgroup:MFACatchAll' } | Should -Throw '*not synced*'
    }
}

Describe 'Deleting orphan named locations' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'offers each unreferenced duplicate as optional cleanup and deletes only what was approved' {
        $t = Get-AppliedTenant ('orphans-' + [guid]::NewGuid())
        $plan = Get-TenantPlan $t
        $cleanup = @($plan.Items | Where-Object Action -eq 'DeleteNamedLocation')
        $cleanup.Count | Should -Be 4
        $target = $cleanup[0].DesiredBody.id
        @(Invoke-ApprovedItem $t $plan $cleanup[0].ItemId)[0].Result | Should -Be 'Succeeded'
        $t.Fake.Locations.Contains($target) | Should -BeFalse
        @((Get-TenantPlan $t).Items | Where-Object Action -eq 'DeleteNamedLocation').Count | Should -Be 3
    }

    It 'refuses when a policy started using the location after the plan' {
        $t = Get-AppliedTenant ('orphans-used-' + [guid]::NewGuid())
        $plan = Get-TenantPlan $t
        $item = @($plan.Items | Where-Object Action -eq 'DeleteNamedLocation')[0]
        $admin = $t.Fake.Policies[(Get-OwnedId $t 'NSP-ADMIN-MFA-01')]
        $admin.conditions['locations'] = @{ includeLocations = @($item.DesiredBody.id); excludeLocations = @() }
        { Invoke-ApprovedItem $t $plan $item.ItemId } | Should -Throw '*is used by*'
        $t.Fake.Locations.Contains($item.DesiredBody.id) | Should -BeTrue
    }
}
