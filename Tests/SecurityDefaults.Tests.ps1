# Security Defaults: the preflight finding, the promotion plan's DisableSecurityDefaults item
# (first, with every promotion depending on it), its run stages, and its undo.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0); $script:SecurityDefaultsRetryDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:tenantId = (Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json).TenantId
    . (Join-Path $PSScriptRoot 'Support\Get-AppliedDevTenant.ps1')

    function Get-DefaultsTenant {
        # The applied dev tenant with Security Defaults on. The adopted GEO-01 and BLOCK-01 are
        # put back in report-only, as they would have to be in a real tenant with it on.
        param([string]$Name)
        $tenant = Get-AppliedTenant $Name
        foreach ($policy in $tenant.Fake.Policies.Values) { if ($policy.state -eq 'enabled') { $policy.state = 'enabledForReportingButNotEnforced' } }
        $tenant.Fake.SecurityDefaults.isEnabled = $true
        $tenant
    }
}

AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null; $script:SecurityDefaultsRetryDelaySeconds = $null }
}

Describe 'Security Defaults' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'is reported by the preflight, and an inventory without the check says so' {
        $tenant = Get-DefaultsTenant 'sd-preflight'
        $findings = @(Test-NSPConditionalAccessTenant -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath)
        $finding = @($findings | Where-Object Rule -eq 'SecurityDefaultsEnabled')[0]
        $finding.Severity | Should -Be 'Warning'
        $finding.Message | Should -Match 'promotion plan turns Security Defaults off'
        $old = @(Test-NSPConditionalAccessTenant -Inventory $tenant.BaseInventory -TenantProfile $tenant.ProfilePath)
        @($old | Where-Object Rule -eq 'SecurityDefaultsUnverified')[0].Severity | Should -Be 'Info'
    }

    It 'is turned off first in a promotion plan, and every promotion depends on it' {
        $tenant = Get-DefaultsTenant 'sd-plan'
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root -MinimumSoakDays 0
        $plan.Items[0].ItemId | Should -Be 'securitydefaults'
        $plan.Items[0].Action | Should -Be 'DisableSecurityDefaults'
        $plan.Items[0].Decision | Should -Be 'Pending'
        ($plan.Items[0].Warnings -join ' ') | Should -Match 'blocks legacy authentication'
        foreach ($item in @($plan.Items | Where-Object Action -eq 'PromoteState')) { @($item.DependsOn) | Should -Contain 'securitydefaults' }
        @(Get-NSPConditionalAccessPlanSummary -Plan $plan)[0].Changes | Should -Be 'Security Defaults: enabled -> disabled'
    }

    It 'is not planned for a rollback, nor when it is already off' {
        $tenant = Get-DefaultsTenant 'sd-none'
        $rollback = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root -TargetState ReportOnly
        @($rollback.Items | Where-Object ItemId -eq 'securitydefaults').Count | Should -Be 0
        $tenant.Fake.SecurityDefaults.isEnabled = $false
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root
        @($plan.Items | Where-Object ItemId -eq 'securitydefaults').Count | Should -Be 0
    }

    It 'cannot be skipped when a promotion is approved' {
        $tenant = Get-DefaultsTenant 'sd-required'
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root -Save
        Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-ADMIN-MFA-01' -Decision Approve -Confirm:$false | Out-Null
        { New-NSPConditionalAccessDeploymentRun -Plan $plan.Path -ConfigRoot $tenant.Root } | Should -Throw '*depends on securitydefaults*'
    }

    It 'runs before the promotion, and its undo refuses while a policy is still On' {
        $tenant = Get-DefaultsTenant 'sd-run'
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root -Save
        $summary = Invoke-ApprovedItem $tenant $plan 'securitydefaults', 'NSP-ADMIN-MFA-01'
        @($summary | ForEach-Object Result) | Should -Be @('Succeeded', 'Succeeded')
        $adminId = Get-OwnedId $tenant 'NSP-ADMIN-MFA-01'
        @($tenant.Fake.Writes) | Should -Be @('PATCH securityDefaults', "PATCH policies/$adminId")
        $tenant.Fake.Bodies[0] | Should -Be '{"isEnabled":false}'
        $tenant.Fake.SecurityDefaults.isEnabled | Should -BeFalse

        $journal = @(Get-ChildItem (Join-Path $tenant.Root ".nsp-conditionalaccess\runs\$($script:tenantId)") -Filter '*.json' | Sort-Object LastWriteTime)[-1].FullName
        $undo = New-NSPConditionalAccessUndoPlan -Run $journal -Save -ConfigRoot $tenant.Root
        @($undo.Items | ForEach-Object Action) | Should -Be @('PromoteState', 'EnableSecurityDefaults') -Because 'the promotion is undone before Security Defaults comes back'

        # Only Security Defaults approved: the promotion is still On, so it refuses before writing.
        $tenant.Fake.Writes.Clear()
        Set-NSPConditionalAccessPlanDecision -Plan $undo.Path -ItemId 'undo:securitydefaults' -Decision Approve -Confirm:$false | Out-Null
        $run = New-NSPConditionalAccessDeploymentRun -Plan $undo.Path -ConfigRoot $tenant.Root
        { Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $tenant.Root } | Should -Throw '*while 1 Conditional Access policies are On*'
        $tenant.Fake.Writes.Count | Should -Be 0

        # Both approved: the rollback first, then Security Defaults.
        $undo = New-NSPConditionalAccessUndoPlan -Run $journal -Save -ConfigRoot $tenant.Root
        $summary = Invoke-ApprovedItem $tenant $undo 'undo:NSP-ADMIN-MFA-01', 'undo:securitydefaults'
        @($summary | ForEach-Object Result) | Should -Be @('Succeeded', 'Succeeded')
        $tenant.Fake.SecurityDefaults.isEnabled | Should -BeTrue
        $tenant.Fake.Policies[$adminId].state | Should -Be 'enabledForReportingButNotEnforced'
    }

    It 'waits for Security Defaults to reach the Conditional Access service before promoting (seen live)' {
        # Live: Security Defaults read back off, then the first PatchState still got 400 "Security
        # Defaults is enabled in the tenant". The promotion waits and retries on that error only.
        $tenant = Get-DefaultsTenant 'sd-lag'
        $tenant.Fake.SecurityDefaultsLag = 2
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root -Save
        $summary = Invoke-ApprovedItem $tenant $plan 'securitydefaults', 'NSP-ADMIN-MFA-01'
        @($summary | ForEach-Object Result) | Should -Be @('Succeeded', 'Succeeded')
        $tenant.Fake.Policies[(Get-OwnedId $tenant 'NSP-ADMIN-MFA-01')].state | Should -Be 'enabled'
        $runFile = @(Get-ChildItem (Join-Path $tenant.Root ".nsp-conditionalaccess\runs\$($script:tenantId)") -Filter '*.json' | Sort-Object LastWriteTime)[-1].FullName
        $journal = Get-Content -LiteralPath $runFile -Raw | ConvertFrom-Json
        $patch = @(@($journal.Items | Where-Object ItemId -eq 'NSP-ADMIN-MFA-01')[0].Stages | Where-Object Name -eq 'PatchState')[0]
        $patch.Message | Should -Match 'after 2 retries'
    }

    It 'stops with the message only, says the tenant is unprotected, and resumes later (seen live)' {
        $tenant = Get-DefaultsTenant 'sd-lag-stop'
        $tenant.Fake.SecurityDefaultsLag = 10
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root -Save
        Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'securitydefaults', 'NSP-ADMIN-MFA-01' -Decision Approve -Confirm:$false | Out-Null
        $run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root
        $failure = $null
        try { Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $tenant.Root | Out-Null } catch { $failure = "$_" }
        $failure | Should -Match 'Security Defaults is enabled in the tenant'
        $failure | Should -Match 'neither protection'
        $failure | Should -Match 'Resume this run'
        $failure | Should -Match 'undo this run'
        $failure | Should -Not -Match 'Transfer-Encoding|request-id|HTTP/1.1'
        $journal = Get-Content -LiteralPath $run.Path -Raw | ConvertFrom-Json
        $stage = @(@($journal.Items | Where-Object ItemId -eq 'NSP-ADMIN-MFA-01')[0].Stages | Where-Object Name -eq 'PatchState')[0]
        $stage.Status | Should -Be 'Failed'
        $stage.Message | Should -Not -Match 'Transfer-Encoding|request-id'
        $tenant.Fake.SecurityDefaults.isEnabled | Should -BeFalse

        $tenant.Fake.SecurityDefaultsLag = 0
        $summary = @(Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $tenant.Root)
        @($summary | ForEach-Object Result) | Should -Be @('Succeeded', 'Succeeded')
        $tenant.Fake.Policies[(Get-OwnedId $tenant 'NSP-ADMIN-MFA-01')].state | Should -Be 'enabled'
    }

    It 'does not retry other refusals' {
        $tenant = Get-DefaultsTenant 'sd-other'
        $tenant.Fake.SecurityDefaults.isEnabled = $false
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $tenant) -TenantProfile $tenant.ProfilePath -ConfigRoot $tenant.Root -Save -MinimumSoakDays 0
        $tenant.Fake.FailNext = @{ Method = 'PATCH'; Match = 'policies/'; Times = 1 }
        { Invoke-ApprovedItem $tenant $plan 'NSP-ADMIN-MFA-01' } | Should -Throw '*Injected failure*Fix the cause*'
    }
}
