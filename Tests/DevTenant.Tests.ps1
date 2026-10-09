# Regression tests on the sanitized dev-tenant run (2026-09-24): a real hybrid tenant with
# legacy-wizard policies (one renamed), duplicate country locations, Microsoft-managed policies,
# two missing group slots, and a new breakglass account not yet excluded anywhere.
# Fixtures: Tests\Fixtures\DevTenant, produced by ConvertTo-NSPConditionalAccessSanitizedInventory
# -TenantProfile, so the two files share placeholders.

BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    $fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:inventory = Get-Content (Join-Path $fixtures 'Inventory.json') -Raw | ConvertFrom-Json
    $script:tenantProfile = Get-Content (Join-Path $fixtures 'TenantProfile.json') -Raw | ConvertFrom-Json
}

Describe 'Dev tenant fixture' {
    It 'reproduces the live preflight findings' {
        $findings = @(Test-NSPConditionalAccessTenant -Inventory $script:inventory -TenantProfile $script:tenantProfile)
        $summary = @{}
        foreach ($group in $findings | Group-Object Rule) { $summary[$group.Name] = $group.Count }

        # The live run (before memberships were inventoried) also flagged the group-scoped
        # policies. The new breakglass account is in no group, so only the All-users block counts.
        $summary['LockoutRisk'] | Should -Be 1
        $summary['ServiceAccountNotExcluded'] | Should -Be 1
        $summary['MissingApplication'] | Should -Be 1
        $summary['MissingGroupSlot'] | Should -Be 2
        $summary['OrphanNamedLocation'] | Should -Be 4
        $summary['TemplatePolicy'] | Should -Be 2
        $summary['SecurityDefaultsUnverified'] | Should -Be 1 -Because 'the fixture predates the Security Defaults check'
        @($findings | Where-Object { $_.Rule -notin $summary.Keys }).Count | Should -Be 0
        $summary['AdminRolesUnverified'] | Should -Be 1 -Because 'the fixture predates the admin role check'
        @($summary.Keys).Count | Should -Be 8 -Because 'no other rule fires on this tenant'

        ($findings | Where-Object Rule -eq 'LockoutRisk').Subject | Should -Contain 'Only Allow Access from USA'
    }

    It 'proposes the same bindings the operator chose' {
        $proposal = InModuleScope NSP.M365.ConditionalAccess -Parameters @{ inventory = $script:inventory } {
            param($inventory) Get-NSPConditionalAccessProfileProposal -Inventory $inventory
        }
        ($proposal.Countries | Where-Object Country -eq 'US').Proposal.Id | Should -Be $script:tenantProfile.NamedLocations.Countries.US
        foreach ($slot in $proposal.GroupSlots) {
            $chosen = $script:tenantProfile.Groups.($slot.Slot)
            # A slot added after this profile was built (MFAExempt) must at least be proposed as missing.
            if ($null -eq $chosen) { $slot.Status | Should -Be 'Missing'; continue }
            if ($slot.Status -eq 'Missing') { $chosen.Missing | Should -BeTrue } else { $chosen.Ids[0] | Should -Be $slot.Proposal.Id }
        }
        ($proposal.Accounts | Where-Object SuggestedCategory -eq 'BreakGlass').Id | Should -Contain $script:tenantProfile.BreakGlass.Ids[0]
        @($proposal.Accounts | Where-Object SuggestedCategory -eq 'ServiceAccount').Count | Should -Be 1 -Because 'only the sync-role holder is detected; the other service account was the operator''s call'
    }

    It 'resolves every definition that has its prerequisites, and refuses the rest' {
        # No travel entries in this tenant: the planner would pass empty travel group sets.
        $directory = @{ Applications = $script:inventory.Directory.Applications; TravelGroups = @{ Active = @(); Enforced = @() } }
        $resolved =[System.Collections.Generic.List[string]]::new()
        $refused = [System.Collections.Generic.List[string]]::new()
        foreach ($definition in Get-NSPConditionalAccessDefinition) {
            try {
                Resolve-NSPConditionalAccessPolicy -Definition $definition -TenantProfile $script:tenantProfile -Directory $directory | Out-Null
                $resolved.Add($definition['Id'])
            } catch { $refused.Add($definition['Id']) }
        }
        @($resolved | Sort-Object) | Should -Be @('NSP-ADMIN-MFA-01', 'NSP-ADMIN-MFA-02', 'NSP-ADMIN-SESSION-01', 'NSP-BASE-BLOCK-01', 'NSP-BASE-DEVREG-01', 'NSP-BASE-FLOW-01', 'NSP-BASE-GEO-01', 'NSP-BASE-LEGACY-01', 'NSP-BASE-MFA-01', 'NSP-BASE-PORTAL-01', 'NSP-BASE-REG-04', 'NSP-GUEST-MFA-01', 'NSP-INTUNE-MFA-03', 'NSP-RISK-SIGNIN-01', 'NSP-RISK-USER-01', 'NSP-SVC-LOC-01')
        # Missing MFACatchAll / ExternalRegistration slots, Apple Business Manager, or the unbound
        # TAP-only strength (REG-02, REG-03) block the rest.
        $refused.Count | Should -Be 9
    }
}
