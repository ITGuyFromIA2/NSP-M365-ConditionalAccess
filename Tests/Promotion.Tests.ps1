# PromoteState: offline promotion planning on top of an applied first run, the state-only
# executor stages, and the report-only impact reader.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:tenantId = (Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json).TenantId

    function Get-AppliedTenant {
        # The dev tenant after the first live run: ADMIN-MFA-01 created in report-only,
        # BLOCK-01 and GEO-01 adopted (enabled). Returns the fake tenant, a fresh inventory of it, and paths.
        param([string]$Name)
        $root = Join-Path $TestDrive $Name
        $inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
        $profilePath = Join-Path $root "Config\Local\TenantProfiles\$($script:tenantId).json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $profilePath) -Force | Out-Null
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $profilePath
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $inventory -TenantProfile $profilePath -ConfigRoot $root -Save
        Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-ADMIN-MFA-01', 'NSP-BASE-BLOCK-01', 'NSP-BASE-GEO-01' -Decision Approve -Confirm:$false | Out-Null
        $run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path -ConfigRoot $root
        $fake = Get-FakeConditionalAccessTenant -Inventory $inventory
        Set-NSPGraphTransport -Name Fake -Responder $fake.Responder
        Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $root | Out-Null
        $fake.State.Writes.Clear(); $fake.State.Bodies.Clear()
        @{ Root = $root; Fake = $fake.State; ProfilePath = $profilePath; BaseInventory = $inventory }
    }
    function Get-LiveInventory {
        param($Tenant)
        $inventory = $Tenant.BaseInventory | ConvertTo-Json -Depth 32 | ConvertFrom-Json
        $inventory.Policies = @($Tenant.Fake.Policies.Values | ForEach-Object { $_ | ConvertTo-Json -Depth 32 | ConvertFrom-Json })
        $inventory.Groups = @($Tenant.Fake.Groups.Values | ForEach-Object { $_ | ConvertTo-Json -Depth 32 | ConvertFrom-Json })
        $inventory.NamedLocations = @($Tenant.Fake.Locations.Values | ForEach-Object { $_ | ConvertTo-Json -Depth 32 | ConvertFrom-Json })
        $inventory
    }
    function Get-OwnedId {
        param($Tenant, [string]$DefinitionId)
        (Get-Content (Join-Path $Tenant.Root ".nsp-conditionalaccess\ownership\$($script:tenantId).json") -Raw | ConvertFrom-Json).Policies.$DefinitionId.ObjectId
    }
    function Get-PlanItem { param($Plan, [string]$Id) @($Plan.Items | Where-Object ItemId -eq $Id)[0] }
    function Get-TestImpact {
        param([hashtable[]]$Policies, [bool]$Available = $true)
        [pscustomobject]@{
            TenantId = $script:tenantId; CapturedAtUtc = (Get-Date).ToUniversalTime().ToString('o'); Days = 7
            Available = $Available; Reason = if ($Available) { $null } else { 'Sign-in logs need Entra ID P1 in this tenant.' }
            SignInsRead = 50; Truncated = $false
            Policies = @($Policies | ForEach-Object { [pscustomobject]$_ })
        }
    }
}

AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
}

Describe 'New-NSPConditionalAccessPromotionPlan' {
    BeforeAll {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $script:tenant = Get-AppliedTenant 'promote-plan'
        $script:inventory = Get-LiveInventory $script:tenant
        $script:adminId = Get-OwnedId $script:tenant 'NSP-ADMIN-MFA-01'
    }

    It 'offers only owned policies: the report-only one to promote, the enabled ones as NoChange' {
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory $script:inventory -TenantProfile $script:tenant.ProfilePath -ConfigRoot $script:tenant.Root
        $plan.PlanKind | Should -Be 'Promotion'
        @($plan.Items | ForEach-Object { "$($_.ItemId)=$($_.Action)" }) | Should -Be @('NSP-ADMIN-MFA-01=PromoteState', 'NSP-BASE-BLOCK-01=NoChange', 'NSP-BASE-GEO-01=NoChange')
        (Get-PlanItem $plan 'NSP-ADMIN-MFA-01').Decision | Should -Be 'Pending'
        (Get-PlanItem $plan 'NSP-ADMIN-MFA-01').DesiredBody.state | Should -Be 'enabled'
    }

    It 'warns about a short soak and missing impact data, without blocking' {
        $item = Get-PlanItem (New-NSPConditionalAccessPromotionPlan -Inventory $script:inventory -TenantProfile $script:tenant.ProfilePath -ConfigRoot $script:tenant.Root) 'NSP-ADMIN-MFA-01'
        ($item.Warnings -join ' ') | Should -Match 'In report-only for 0 day\(s\)'
        ($item.Warnings -join ' ') | Should -Match 'No report-only sign-in results'
        $item.Action | Should -Be 'PromoteState'
        (New-NSPConditionalAccessPromotionPlan -Inventory $script:inventory -TenantProfile $script:tenant.ProfilePath -ConfigRoot $script:tenant.Root -MinimumSoakDays 0 |
            ForEach-Object { Get-PlanItem $_ 'NSP-ADMIN-MFA-01' }).Warnings -join ' ' | Should -Not -Match 'report-only for'
    }

    It 'summarizes the sign-in impact and warns when the policy would have blocked sign-ins' {
        $impact = Get-TestImpact @(@{ PolicyId = $script:adminId; DisplayName = 'x'; WouldBlock = 3; WouldInterrupt = 12; Satisfied = 40; NotApplied = 0; UsersAffected = 4 })
        $item = Get-PlanItem (New-NSPConditionalAccessPromotionPlan -Inventory $script:inventory -TenantProfile $script:tenant.ProfilePath -ConfigRoot $script:tenant.Root -Impact $impact) 'NSP-ADMIN-MFA-01'
        $item.Impact | Should -Be 'Last 7 day(s): would block 3, would prompt 12, already satisfied 40; 4 user(s) affected.'
        ($item.Warnings -join ' ') | Should -Match 'Would have blocked 3 sign-in'
        $item.Action | Should -Be 'PromoteState'
    }

    It 'passes on unavailable impact data as a warning, and refuses impact data from another tenant' {
        $item = Get-PlanItem (New-NSPConditionalAccessPromotionPlan -Inventory $script:inventory -TenantProfile $script:tenant.ProfilePath -ConfigRoot $script:tenant.Root -Impact (Get-TestImpact @() -Available $false)) 'NSP-ADMIN-MFA-01'
        ($item.Warnings -join ' ') | Should -Match 'unavailable: Sign-in logs need Entra ID P1'
        $other = Get-TestImpact @(); $other.TenantId = 'another-tenant'
        { New-NSPConditionalAccessPromotionPlan -Inventory $script:inventory -TenantProfile $script:tenant.ProfilePath -ConfigRoot $script:tenant.Root -Impact $other } | Should -Throw '*another-tenant*'
    }

    It 'blocks when a breakglass account is disabled' {
        $inventory = $script:inventory | ConvertTo-Json -Depth 32 | ConvertFrom-Json
        foreach ($candidate in $inventory.BreakGlassCandidates) { $candidate.accountEnabled = $false }
        $item = Get-PlanItem (New-NSPConditionalAccessPromotionPlan -Inventory $inventory -TenantProfile $script:tenant.ProfilePath -ConfigRoot $script:tenant.Root) 'NSP-ADMIN-MFA-01'
        $item.Action | Should -Be 'PromotionBlocked'
        $item.Decision | Should -Be 'NotActionable'
        $item.Reason | Should -Match 'BreakGlassDisabled'
    }

    It 'blocks a policy that no longer matches its definition, and one this tool does not own' {
        $inventory = $script:inventory | ConvertTo-Json -Depth 32 | ConvertFrom-Json
        $admin = @($inventory.Policies | Where-Object id -eq $script:adminId)[0]
        $admin.conditions.users.excludeUsers = @($admin.conditions.users.excludeUsers) + '99999999-0000-4000-8000-000000000001'
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory $inventory -TenantProfile $script:tenant.ProfilePath -ConfigRoot $script:tenant.Root -DefinitionId 'NSP-ADMIN-MFA-01', 'NSP-BASE-REG-01'
        (Get-PlanItem $plan 'NSP-ADMIN-MFA-01').Reason | Should -Match 'does not match its definition \(deployment plan: Drifted\)'
        (Get-PlanItem $plan 'NSP-BASE-REG-01').Reason | Should -Match 'Not owned'
        @($plan.Items | Where-Object Decision -eq 'Pending').Count | Should -Be 0
    }

    It 'plans a rollback to report-only without gates' {
        $item = Get-PlanItem (New-NSPConditionalAccessPromotionPlan -Inventory $script:inventory -TenantProfile $script:tenant.ProfilePath -ConfigRoot $script:tenant.Root -TargetState ReportOnly) 'NSP-BASE-GEO-01'
        $item.Action | Should -Be 'PromoteState'
        $item.DesiredBody.state | Should -Be 'enabledForReportingButNotEnforced'
        @($item.Warnings).Count | Should -Be 0
    }

    It 'shows the state change and the warnings in the plan summary' {
        $row = @(Get-NSPConditionalAccessPlanSummary -Plan (New-NSPConditionalAccessPromotionPlan -Inventory $script:inventory -TenantProfile $script:tenant.ProfilePath -ConfigRoot $script:tenant.Root) | Where-Object ItemId -eq 'NSP-ADMIN-MFA-01')[0]
        $row.Changes | Should -Be 'state: enabledForReportingButNotEnforced -> enabled'
        $row.Notes | Should -Match 'No report-only sign-in results'
    }
}

Describe 'Running a promotion plan' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'changes only the state, and a re-plan shows it done' {
        $tenant = Get-AppliedTenant 'promote-run'
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root -Save
        Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-ADMIN-MFA-01' -Decision Approve -Confirm:$false | Out-Null
        $run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path -ConfigRoot $tenant.Root
        @($run.Items[0].Stages | ForEach-Object Name) | Should -Be @('VerifyState', 'PatchState', 'ConfirmState')
        $summary = @(Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $tenant.Root)

        $summary[0].Result | Should -Be 'Succeeded'
        $adminId = Get-OwnedId $tenant 'NSP-ADMIN-MFA-01'
        @($tenant.Fake.Writes) | Should -Be @("PATCH policies/$adminId")
        @($tenant.Fake.Bodies) | Should -Be @('{"state":"enabled"}')
        $tenant.Fake.Policies[$adminId].state | Should -Be 'enabled'

        $after = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root
        (Get-PlanItem $after 'NSP-ADMIN-MFA-01').Action | Should -Be 'NoChange'
        $deploy = New-NSPConditionalAccessDeploymentPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root
        (Get-PlanItem $deploy 'NSP-ADMIN-MFA-01').Action | Should -Be 'NoChange'
    }

    It 'refuses when the policy content changed after the promotion plan' {
        $tenant = Get-AppliedTenant 'promote-changed'
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root -Save
        Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-ADMIN-MFA-01' -Decision Approve -Confirm:$false | Out-Null
        $run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path -ConfigRoot $tenant.Root
        $adminId = Get-OwnedId $tenant 'NSP-ADMIN-MFA-01'
        $tenant.Fake.Policies[$adminId].grantControls.builtInControls = @('mfa', 'compliantDevice')

        { Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $tenant.Root } | Should -Throw '*changed since the promotion plan*'
        $tenant.Fake.Writes.Count | Should -Be 0
        $tenant.Fake.Policies[$adminId].state | Should -Be 'enabledForReportingButNotEnforced'
    }

    It 'waits out propagation lag on the state read-back' {
        $tenant = Get-AppliedTenant 'promote-lag'
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root -Save
        Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-ADMIN-MFA-01' -Decision Approve -Confirm:$false | Out-Null
        $run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path -ConfigRoot $tenant.Root
        $tenant.Fake.StaleReads = 2
        @(Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $tenant.Root)[0].Result | Should -Be 'Succeeded'
    }
}

Describe 'Get-NSPConditionalAccessReportOnlyImpact' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'counts report-only results per policy and distinct affected users, following pages' {
        $script:pages = @(
            @{ value = @(
                    @{ userId = 'u1'; appliedConditionalAccessPolicies = @(@{ id = 'p1'; displayName = 'One'; result = 'reportOnlyFailure' }, @{ id = 'p2'; displayName = 'Two'; result = 'success' }) }
                    @{ userId = 'u2'; appliedConditionalAccessPolicies = @(@{ id = 'p1'; displayName = 'One'; result = 'reportOnlyInterrupted' }) }
                ); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/auditLogs/signIns?page=2' }
            @{ value = @(
                    @{ userId = 'u1'; appliedConditionalAccessPolicies = @(@{ id = 'p1'; displayName = 'One'; result = 'reportOnlySuccess' }) }
                ) }
        )
        $script:requests = [System.Collections.Generic.List[string]]::new()
        Set-NSPGraphTransport -Name Fake -Responder { param($method, $u) $null = $method; $script:requests.Add($u); if ($u -match 'page=2') { $script:pages[1] } else { $script:pages[0] } }
        $impact = Get-NSPConditionalAccessReportOnlyImpact -Days 7

        $impact.Available | Should -BeTrue
        $impact.SignInsRead | Should -Be 3
        $impact.Truncated | Should -BeFalse
        @($impact.Policies).Count | Should -Be 1
        $p1 = $impact.Policies[0]
        "$($p1.WouldBlock)/$($p1.WouldInterrupt)/$($p1.Satisfied)/$($p1.UsersAffected)" | Should -Be '1/1/1/2'
        [uri]::UnescapeDataString($script:requests[0]) | Should -Match 'createdDateTime ge \d{4}-\d\d-\d\dT'
    }

    It 'stops at -MaxSignIns and says the counts are partial' {
        $many = @{ value = @(1..150 | ForEach-Object { @{ userId = "u$_"; appliedConditionalAccessPolicies = @(@{ id = 'p1'; displayName = 'One'; result = 'reportOnlyFailure' }) } }); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/auditLogs/signIns?next' }
        Set-NSPGraphTransport -Name Fake -Responder { $many }.GetNewClosure()
        $impact = Get-NSPConditionalAccessReportOnlyImpact -MaxSignIns 100
        $impact.SignInsRead | Should -Be 100
        $impact.Truncated | Should -BeTrue
    }

    It 'reports unavailability instead of throwing when the tenant has no P1' {
        Set-NSPGraphTransport -Name Fake -Responder { throw 'Authentication_RequestFromNonPremiumTenantOrB2CTenant' }
        $impact = Get-NSPConditionalAccessReportOnlyImpact
        $impact.Available | Should -BeFalse
        $impact.Reason | Should -Match 'Entra ID P1'
    }
}
