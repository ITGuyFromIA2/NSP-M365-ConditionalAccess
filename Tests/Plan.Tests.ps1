BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'

    function Get-Fixture {
        @{
            Inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
            Profile = Get-Content (Join-Path $script:fixtures 'TenantProfile.json') -Raw | ConvertFrom-Json
        }
    }
    function Get-Plan {
        param($Fixture = (Get-Fixture), [string]$ConfigRoot = (Join-Path $TestDrive 'empty'))
        New-NSPConditionalAccessDeploymentPlan -Inventory $Fixture.Inventory -TenantProfile $Fixture.Profile -ConfigRoot $ConfigRoot
    }
    function Get-PlanItem {
        param($Plan, [string]$Id)
        @($Plan.Items | Where-Object ItemId -eq $Id)[0]
    }
    function Copy-LivePolicy {
        param($Fixture, [string]$DisplayName, [string]$NewId, [string]$NewName)
        $copy = @($Fixture.Inventory.Policies | Where-Object displayName -eq $DisplayName)[0] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $copy.id = $NewId
        if ($NewName) { $copy.displayName = $NewName }
        $Fixture.Inventory.Policies = @($Fixture.Inventory.Policies) + $copy
        $copy
    }
    function Write-OwnershipFixture {
        param([string]$ConfigRoot, [hashtable]$Policies)
        $folder = Join-Path $ConfigRoot '.nsp-conditionalaccess\ownership'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $tenantId = (Get-Fixture).Inventory.TenantId
        @{ Policies = $Policies } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $folder "$tenantId.json")
    }
}

Describe 'New-NSPConditionalAccessDeploymentPlan on the dev tenant' {
    BeforeAll { $script:plan = Get-Plan }

    It 'plans prerequisites first, then one item per definition' {
        $expected = [ordered]@{
            'group-onprem:ExternalRegistration' = 'CreateOnPremGroup'
            'group:ExternalRegistration' = 'CreateGroup'
            'group-onprem:MFACatchAll' = 'CreateOnPremGroup'
            'group:MFACatchAll' = 'CreateGroup'
            'NSP-ADMIN-MFA-01' = 'Create'
            'NSP-ADMIN-SESSION-01' = 'Create'
            'NSP-BASE-BLOCK-01' = 'AdoptOrReview'
            'NSP-BASE-DEVREG-01' = 'Create'
            'NSP-BASE-FLOW-01' = 'Create'
            'NSP-BASE-GEO-01' = 'AdoptOrReview'
            'NSP-BASE-LEGACY-01' = 'Create'
            'NSP-BASE-MFA-01' = 'AdoptOrReview'
            'NSP-BASE-PORTAL-01' = 'Create'
            'NSP-BASE-REG-01' = 'PendingPrerequisite'
            'NSP-BASE-REG-04' = 'Create'
            'NSP-GUEST-MFA-01' = 'Create'
            'NSP-INTUNE-COMPLY-01' = 'BlockedPrerequisite'
            'NSP-INTUNE-COMPLY-02' = 'PendingPrerequisite'
            'NSP-INTUNE-ENROLL-01' = 'BlockedPrerequisite'
            'NSP-INTUNE-ENROLL-02' = 'PendingPrerequisite'
            'NSP-INTUNE-MFA-01' = 'PendingPrerequisite'
            'NSP-INTUNE-MFA-02' = 'BlockedPrerequisite'
            'NSP-INTUNE-MFA-03' = 'Create'
        }
        # Options at their defaults: no NSP-ADMIN-MFA-02, NSP-SVC-LOC-01, or NSP-RISK-* items.
        $cleanup = @($script:plan.Items | Where-Object Action -eq 'DeleteNamedLocation')
        @($script:plan.Items | Where-Object Action -ne 'DeleteNamedLocation' | ForEach-Object ItemId) | Should -Be @($expected.Keys)
        foreach ($id in $expected.Keys) { (Get-PlanItem $script:plan $id).Action | Should -Be $expected[$id] -Because $id }
        # The dev tenant's four unreferenced duplicates of the bound US location, offered last as optional cleanup.
        $cleanup.Count | Should -Be 4
        @($script:plan.Items)[-1].Action | Should -Be 'DeleteNamedLocation'
    }

    It 'finds the renamed legacy policy by content, and the others by legacy name' {
        $block = Get-PlanItem $script:plan 'NSP-BASE-BLOCK-01'
        $block.Confidence | Should -Be 'Similar'
        $block.LiveDisplayName | Should -Be 'policy-001'
        @($block.Differences | ForEach-Object Field) | Should -Be @('users.excludeUsers') -Because 'only the missing breakglass and service exclusions differ'
        (Get-PlanItem $script:plan 'NSP-BASE-GEO-01').Confidence | Should -Be 'LegacyName'
        (Get-PlanItem $script:plan 'NSP-BASE-GEO-01').LiveDisplayName | Should -Be 'Only Allow Access from USA'
        @((Get-PlanItem $script:plan 'NSP-BASE-MFA-01').Differences | ForEach-Object Field) | Should -Be @('session.signInFrequency', 'users.excludeUsers', 'users.includeGroups')
    }

    It 'keeps live state and applies the standard name when adopting; creates in report-only' {
        $adopt = Get-PlanItem $script:plan 'NSP-BASE-GEO-01'
        $adopt.DesiredBody.state | Should -Be 'enabled'
        $adopt.DesiredBody.displayName | Should -Be 'NSP-BASE-GEO-01 Block access from outside the home country'
        $adopt.Reason | Should -Match 'renames it'
        (Get-PlanItem $script:plan 'NSP-ADMIN-MFA-01').DesiredBody.state | Should -Be 'enabledForReportingButNotEnforced'
    }

    It 'reserves the legacy policy of a definition that waits on prerequisites' {
        $pending = Get-PlanItem $script:plan 'NSP-BASE-REG-01'
        $pending.DependsOn | Should -Be @('group:ExternalRegistration')
        $pending.LiveDisplayName | Should -Be 'Register Security Information - ONLY trusted locations'
        $pending.Decision | Should -Be 'NotActionable'
        @($script:plan.Unmanaged | ForEach-Object DisplayName) | Should -Be @('policy-002', 'policy-003')
        @($script:plan.TemplatePolicies).Count | Should -Be 2
        @($script:plan.PreflightErrors).Count | Should -Be 1 -Because 'only the All-users block reaches breakglass (see DevTenant.Tests)'
    }

    It 'makes only tenant-changing items decidable, all Pending' {
        foreach ($item in $script:plan.Items) {
            $expected = if ($item.Action -in 'Create', 'UpdateInPlace', 'AdoptOrReview', 'Drifted', 'CreateGroup', 'CreateOnPremGroup', 'CreateNamedLocation', 'DeleteNamedLocation') { 'Pending' } else { 'NotActionable' }
            $item.Decision | Should -Be $expected -Because $item.ItemId
        }
    }
}

Describe 'Planning variations' {
    It 'creates one cloud group per missing slot in a cloud-only tenant' {
        $fixture = Get-Fixture; $fixture.Profile.Hybrid = $false
        $plan = Get-Plan $fixture
        @($plan.Items | Where-Object Kind -eq 'Prerequisite' | ForEach-Object { "$($_.Action):$($_.DisplayName)" }) |
            Should -Be @('CreateGroup:Group-EnableExternalRegistration', 'CreateGroup:Group-MFACatchAll')
    }

    It 'creates the exempt group only when asked (-GroupSlot), in the cloud and, in a hybrid tenant, on-premises too' {
        $fixture = Get-Fixture; $fixture.Profile.Hybrid = $false
        @((Get-Plan $fixture).Items | Where-Object ItemId -like '*MFAExempt*').Count | Should -Be 0 -Because 'no policy needs it'
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $fixture.Inventory -TenantProfile $fixture.Profile -GroupSlot MFAExempt -ConfigRoot (Join-Path $TestDrive 'empty')
        (Get-PlanItem $plan 'group:MFAExempt').DisplayName | Should -Be 'Group-MFAExempt'

        $fixture = Get-Fixture
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $fixture.Inventory -TenantProfile $fixture.Profile -GroupSlot MFAExempt -ConfigRoot (Join-Path $TestDrive 'empty')
        (Get-PlanItem $plan 'group-onprem:MFAExempt').Action | Should -Be 'CreateOnPremGroup'
        (Get-PlanItem $plan 'group:MFAExempt').DisplayName | Should -Be 'Group-MFAExempt_azure'
    }

    It 'adds a cloud-only companion to an exempt slot that holds only its synced group' {
        $fixture = Get-Fixture
        $synced = @($fixture.Inventory.Groups | Where-Object { $_.onPremisesSyncEnabled })[0]
        $fixture.Profile.Groups | Add-Member -NotePropertyName MFAExempt -NotePropertyValue ([pscustomobject]@{ Ids = @($synced.id); Labels = @('Group-MFAExempt'); Missing = $false; DefaultName = 'Group-MFAExempt' })
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $fixture.Inventory -TenantProfile $fixture.Profile -GroupSlot MFAExempt -ConfigRoot (Join-Path $TestDrive 'empty')
        $item = Get-PlanItem $plan 'group:MFAExempt'
        $item.Action | Should -Be 'CreateGroup'
        $item.DisplayName | Should -Be 'Group-MFAExempt_azure'
        (Get-PlanItem $plan 'group-onprem:MFAExempt') | Should -BeNullOrEmpty
    }

    It 'plans a named location for a missing country and holds the policy that needs it' {
        $fixture = Get-Fixture; $fixture.Profile.NamedLocations.Countries = [pscustomobject]@{}
        $plan = Get-Plan $fixture
        (Get-PlanItem $plan 'location:US').Action | Should -Be 'CreateNamedLocation'
        (Get-PlanItem $plan 'location:US').DesiredBody.countriesAndRegions | Should -Be @('US')
        $geo = Get-PlanItem $plan 'NSP-BASE-GEO-01'
        $geo.Action | Should -Be 'PendingPrerequisite'
        $geo.LiveDisplayName | Should -Be 'Only Allow Access from USA'
    }

    It 'adopts an exact content match with no differences' {
        $fixture = Get-Fixture
        $body = (Get-PlanItem (Get-Plan $fixture) 'NSP-ADMIN-MFA-01').DesiredBody
        $twin = $body | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $twin | Add-Member id 'live-admin'; $twin.displayName = 'Admins need MFA'; $twin.state = 'enabled'
        $fixture.Inventory.Policies = @($fixture.Inventory.Policies) + $twin
        $item = Get-PlanItem (Get-Plan $fixture) 'NSP-ADMIN-MFA-01'
        $item.Action | Should -Be 'AdoptOrReview'
        $item.Confidence | Should -Be 'Exact'
        @($item.Differences).Count | Should -Be 0
    }

    It 'reports a conflict when several live policies share a legacy name' {
        $fixture = Get-Fixture
        Copy-LivePolicy $fixture 'Only Allow Access from USA' 'dup-usa' | Out-Null
        $item = Get-PlanItem (Get-Plan $fixture) 'NSP-BASE-GEO-01'
        $item.Action | Should -Be 'Conflict'
        $item.Decision | Should -Be 'NotActionable'
    }

    It 'reports a conflict when two similar policies are too close to call' {
        $fixture = Get-Fixture
        Copy-LivePolicy $fixture 'policy-001' 'dup-internal' 'Another internal-only copy' | Out-Null
        $item = Get-PlanItem (Get-Plan $fixture) 'NSP-BASE-BLOCK-01'
        $item.Action | Should -Be 'Conflict'
        $item.Reason | Should -Match 'too close to call'
    }

    It 'never matches a template-based policy, even by legacy name' {
        $fixture = Get-Fixture
        $template = Copy-LivePolicy $fixture 'Only Allow Access from USA' 'tmpl' 'Admin - MFA Policy'
        $template.templateId = 'some-template'
        (Get-PlanItem (Get-Plan $fixture) 'NSP-ADMIN-MFA-01').Action | Should -Be 'Create'
    }
}

Describe 'Owned policies' {
    BeforeAll {
        $script:usa = @((Get-Fixture).Inventory.Policies | Where-Object displayName -eq 'Only Allow Access from USA')[0]
        $script:liveHash = (Get-PlanItem (Get-Plan) 'NSP-BASE-GEO-01').LiveHash
    }

    It 'plans UpdateInPlace when the live policy is unchanged since it was applied' {
        $root = Join-Path $TestDrive 'owned-update'
        Write-OwnershipFixture $root @{ 'NSP-BASE-GEO-01' = @{ ObjectId = $script:usa.id; AppliedHash = $script:liveHash } }
        $item = Get-PlanItem (Get-Plan -ConfigRoot $root) 'NSP-BASE-GEO-01'
        $item.Action | Should -Be 'UpdateInPlace'
        $item.Confidence | Should -Be 'Owned'
    }

    It 'plans Drifted when the live policy changed outside the tool' {
        $root = Join-Path $TestDrive 'owned-drift'
        Write-OwnershipFixture $root @{ 'NSP-BASE-GEO-01' = @{ ObjectId = $script:usa.id; AppliedHash = 'something-else' } }
        (Get-PlanItem (Get-Plan -ConfigRoot $root) 'NSP-BASE-GEO-01').Action | Should -Be 'Drifted'
    }

    It 'plans NoChange when the owned policy matches and carries the standard name' {
        $fixture = Get-Fixture
        $body = (Get-PlanItem (Get-Plan $fixture) 'NSP-ADMIN-MFA-01').DesiredBody
        $live = $body | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $live | Add-Member id 'owned-admin'
        $fixture.Inventory.Policies = @($fixture.Inventory.Policies) + $live
        $root = Join-Path $TestDrive 'owned-nochange'
        Write-OwnershipFixture $root @{ 'NSP-ADMIN-MFA-01' = @{ ObjectId = 'owned-admin'; AppliedHash = 'x' } }
        $item = Get-PlanItem (Get-Plan $fixture $root) 'NSP-ADMIN-MFA-01'
        $item.Action | Should -Be 'NoChange'
        $item.Decision | Should -Be 'NotActionable'
    }

    It 'plans Create when the owned object no longer exists' {
        $root = Join-Path $TestDrive 'owned-gone'
        Write-OwnershipFixture $root @{ 'NSP-ADMIN-MFA-01' = @{ ObjectId = 'deleted-id'; AppliedHash = 'x' } }
        $item = Get-PlanItem (Get-Plan -ConfigRoot $root) 'NSP-ADMIN-MFA-01'
        $item.Action | Should -Be 'Create'
        $item.Reason | Should -Match 'no longer exists'
    }
}

Describe 'Plan decisions' {
    BeforeAll {
        $fixture = Get-Fixture
        $script:saved = New-NSPConditionalAccessDeploymentPlan -Inventory $fixture.Inventory -TenantProfile $fixture.Profile -ConfigRoot $TestDrive -Save
    }

    It 'saves the plan under the ignored plans folder' {
        $script:saved.Path | Should -BeLike (Join-Path $TestDrive '.nsp-conditionalaccess\plans\*\*.json')
    }

    It 'approves by wildcard, passing over items with nothing to decide' {
        $changed = @(Set-NSPConditionalAccessPlanDecision -Plan $script:saved.Path -ItemId 'group*', 'NSP-BASE-*' -Decision Approve -Confirm:$false)
        @($changed | ForEach-Object ItemId) | Should -Be @('group-onprem:ExternalRegistration', 'group:ExternalRegistration', 'group-onprem:MFACatchAll', 'group:MFACatchAll', 'NSP-BASE-BLOCK-01', 'NSP-BASE-DEVREG-01', 'NSP-BASE-FLOW-01', 'NSP-BASE-GEO-01', 'NSP-BASE-LEGACY-01', 'NSP-BASE-MFA-01', 'NSP-BASE-PORTAL-01', 'NSP-BASE-REG-04')
        $reloaded = Get-Content $script:saved.Path -Raw | ConvertFrom-Json
        (Get-PlanItem $reloaded 'NSP-BASE-GEO-01').Decision | Should -Be 'Approved'
        (Get-PlanItem $reloaded 'NSP-BASE-GEO-01').DecisionRecord.By | Should -Be $env:USERNAME
        (Get-PlanItem $reloaded 'NSP-BASE-REG-01').Decision | Should -Be 'NotActionable'
    }

    It 'records a skip with its note' {
        Set-NSPConditionalAccessPlanDecision -Plan $script:saved.Path -ItemId 'NSP-BASE-MFA-01' -Decision Skip -Note 'keep portal session control' -Confirm:$false | Out-Null
        $item = Get-PlanItem (Get-Content $script:saved.Path -Raw | ConvertFrom-Json) 'NSP-BASE-MFA-01'
        $item.Decision | Should -Be 'Skipped'
        $item.DecisionRecord.Note | Should -Be 'keep portal session control'
    }

    It 'refuses an exact ID with nothing to decide, and an unknown ID' {
        { Set-NSPConditionalAccessPlanDecision -Plan $script:saved.Path -ItemId 'NSP-INTUNE-MFA-02' -Decision Approve -Confirm:$false } | Should -Throw '*BlockedPrerequisite; there is nothing to decide*'
        { Set-NSPConditionalAccessPlanDecision -Plan $script:saved.Path -ItemId 'NSP-NOPE-XX-01' -Decision Approve -Confirm:$false } | Should -Throw '*No plan item matches*'
    }

    It 'summarizes each item with its match and changed fields' {
        $row = Get-NSPConditionalAccessPlanSummary -Plan $script:saved.Path | Where-Object ItemId -eq 'NSP-BASE-BLOCK-01'
        $row.Match | Should -Be 'policy-001 [enabled] (Similar 0.875)'
        $row.Changes | Should -Be 'users.excludeUsers'
        $row.Decision | Should -Be 'Approved'
    }
}
