# The templates folded in from the common baselines (2026-10-09): options, the new definition
# fields as Graph bodies, a create-and-replan round trip, the plan's safety holds, and the
# license preflight for the risk policies.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
    $script:tenantId = $script:inventory.TenantId
    . (Join-Path $PSScriptRoot 'Support\Get-AppliedDevTenant.ps1')
    $script:directory = @{ Applications = $script:inventory.Directory.Applications; TravelGroups = @{ Active = @(); Enforced = @() } }
    function Get-Profile { Get-Content (Join-Path $script:fixtures 'TenantProfile.json') -Raw | ConvertFrom-Json }
    function Resolve-Template { param([string]$Id) Get-NSPConditionalAccessDefinition -Id $Id | Resolve-NSPConditionalAccessPolicy -TenantProfile (Get-Profile) -Directory $script:directory }
    function Get-Selected {
        param($TenantProfile)
        InModuleScope NSP.M365.ConditionalAccess -Parameters @{ p = $TenantProfile } {
            param($p) @(Get-NSPConditionalAccessDefinition | Where-Object { Test-NSPConditionalAccessDefinitionSelected -Definition $_ -TenantProfile $p } | ForEach-Object { $_['Id'] })
        }
    }
}

AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
}

Describe 'Tenant options' {
    It 'selects the defaults: MFA for admins, no service account or risk policies' {
        $selected = Get-Selected (Get-Profile)
        $selected | Should -Contain 'NSP-ADMIN-MFA-01'
        foreach ($id in 'NSP-ADMIN-MFA-02', 'NSP-SVC-LOC-01', 'NSP-RISK-SIGNIN-01', 'NSP-RISK-USER-01') { $selected | Should -Not -Contain $id }
    }

    It 'selects the variants an option asks for' {
        $path = Join-Path $TestDrive 'options.json'
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $path
        $result = Set-NSPConditionalAccessTenantOption -TenantProfile $path -AdminMfa PhishingResistant -ServiceAccountLocations TrustedOnly -RiskPolicies On -Confirm:$false
        $result.AdminMfa | Should -Be 'PhishingResistant'
        $result.Registration | Should -Be 'TrustedLocations'
        $selected = Get-Selected (Get-Content $path -Raw | ConvertFrom-Json)
        foreach ($id in 'NSP-ADMIN-MFA-02', 'NSP-SVC-LOC-01', 'NSP-RISK-SIGNIN-01', 'NSP-RISK-USER-01') { $selected | Should -Contain $id }
        $selected | Should -Not -Contain 'NSP-ADMIN-MFA-01'
    }
}

Describe 'Registration default and travel session length (2026-10-09)' {
    It 'defaults to TapOutsideTrusted: TAP off-site and MFA at the office, both registration policies asking for a fresh sign-in' {
        $tenantProfile = Get-Profile
        $tenantProfile.PSObject.Properties.Remove('Options')
        $selected = @(Get-Selected $tenantProfile | Where-Object { $_ -like 'NSP-BASE-REG-*' })
        $selected | Should -Be @('NSP-BASE-REG-02', 'NSP-BASE-REG-04')
        foreach ($id in 'NSP-BASE-REG-02', 'NSP-BASE-REG-03') {
            $definition = Get-NSPConditionalAccessDefinition -Id $id
            $definition['Version'] | Should -Be 2
            $definition['Session']['SignInFrequency']['EveryTime'] | Should -BeTrue
        }
    }

    It 'gives travelers a 3-day session by default, sent as days, and keeps an explicit length' {
        $tenantProfile = Get-Profile
        $tenantProfile | Add-Member -NotePropertyName Travel -NotePropertyValue ([pscustomobject]@{ Entries = [pscustomobject]@{ FR = [pscustomobject]@{ Kind = 'Country'; Name = 'France'; Countries = @('FR'); Ids = @('g-fr') } } }) -Force
        $session = InModuleScope NSP.M365.ConditionalAccess -Parameters @{ p = $tenantProfile } { param($p) @(Get-NSPConditionalAccessTravelDefinition -TenantProfile $p | Where-Object { $_['Id'] -eq 'NSP-TRAVEL-SESSION-01' })[0] }
        $session['Session']['SignInFrequency'].Value | Should -Be 3
        $session['Session']['SignInFrequency'].Type | Should -Be 'days'
        $session['Description'] | Should -Match 'every 3 days'
        $tenantProfile.Travel | Add-Member -NotePropertyName SessionHours -NotePropertyValue 12
        $session = InModuleScope NSP.M365.ConditionalAccess -Parameters @{ p = $tenantProfile } { param($p) @(Get-NSPConditionalAccessTravelDefinition -TenantProfile $p | Where-Object { $_['Id'] -eq 'NSP-TRAVEL-SESSION-01' })[0] }
        $session['Session']['SignInFrequency'].Value | Should -Be 12
        $session['Session']['SignInFrequency'].Type | Should -Be 'hours'
    }

    It 'no longer writes the default session length into a profile' {
        $path = Join-Path $TestDrive 'travel-default.json'
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $path
        Add-NSPConditionalAccessTravel -TenantProfile $path -Country 'FR' -Confirm:$false | Out-Null
        (Get-Content $path -Raw | ConvertFrom-Json).Travel.PSObject.Properties['SessionHours'] | Should -BeNullOrEmpty
    }
}

Describe 'New definition fields as Graph bodies' {
    It 'sends authentication flows as one comma-separated string' {
        (Resolve-Template 'NSP-BASE-FLOW-01').conditions.authenticationFlows.transferMethods | Should -Be 'deviceCodeFlow,authenticationTransfer'
    }

    It 'targets guest types across all external tenants, leaving GDAP service providers out' {
        $guests = (Resolve-Template 'NSP-GUEST-MFA-01').conditions.users
        $guests.Contains('includeUsers') | Should -BeFalse
        $guests.includeGuestsOrExternalUsers.guestOrExternalUserTypes | Should -Not -Match 'serviceProvider'
        $guests.includeGuestsOrExternalUsers.externalTenants.membershipKind | Should -Be 'all'
        (Resolve-Template 'NSP-BASE-PORTAL-01').conditions.users.excludeGuestsOrExternalUsers.guestOrExternalUserTypes | Should -Be 'serviceProvider'
    }

    It 'exempts every listed admin role from the admin-portal block' {
        $roles = @((Resolve-Template 'NSP-BASE-PORTAL-01').conditions.users.excludeRoles)
        $roles.Count | Should -Be 25
        $roles | Should -Contain '62e90394-69f5-4237-9190-012177145e10' -Because 'Global Administrator'
        $roles | Should -Contain 'f2ef992c-3afb-46b9-b7cf-a126ee74c451' -Because 'Global Reader'
    }

    It 'sends a timed sign-in frequency with persistent browser off, and "every time" without a value' {
        $session = (Resolve-Template 'NSP-ADMIN-SESSION-01').sessionControls
        $session.signInFrequency.value | Should -Be 12
        $session.persistentBrowser.mode | Should -Be 'never'
        $session.persistentBrowser.isEnabled | Should -BeTrue
        $every = (Resolve-Template 'NSP-RISK-USER-01').sessionControls.signInFrequency
        $every.frequencyInterval | Should -Be 'everyTime'
        $every.authenticationType | Should -Be 'primaryAndSecondaryAuthentication'
        $every.Contains('value') | Should -BeFalse
        (Resolve-Template 'NSP-RISK-USER-01').conditions.userRiskLevels | Should -Be @('high')
    }

    It 'resolves a built-in authentication strength to its fixed ID, with no binding in the profile' {
        (Resolve-Template 'NSP-ADMIN-MFA-02').grantControls.authenticationStrength.id | Should -Be '00000000-0000-0000-0000-000000000004'
    }

    It 'makes NSP-BASE-REG-01 a block, recording the departure from the legacy wizard' {
        $definition = Get-NSPConditionalAccessDefinition -Id 'NSP-BASE-REG-01'
        $definition['Version'] | Should -Be 2
        $definition['Grant']['BuiltInControls'] | Should -Be @('block')
        (Import-PowerShellDataFile (Join-Path $PSScriptRoot 'Fixtures\LegacyParity\Divergences.psd1'))['NSP-BASE-REG-01'].Reason | Should -Match 'adversary-in-the-middle'
    }
}

Describe 'New templates through a plan and a run' {
    BeforeAll {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $script:t = Get-AppliedTenant 'templates'
        Set-NSPConditionalAccessTenantOption -TenantProfile $script:t.ProfilePath -AdminMfa PhishingResistant -Confirm:$false | Out-Null
        $script:new = 'NSP-ADMIN-MFA-02', 'NSP-ADMIN-SESSION-01', 'NSP-BASE-DEVREG-01', 'NSP-BASE-FLOW-01', 'NSP-BASE-LEGACY-01', 'NSP-BASE-PORTAL-01', 'NSP-GUEST-MFA-01', 'NSP-INTUNE-MFA-03'
    }

    It 'creates each new policy with no prerequisite, the built-in strength included' {
        $plan = Get-TenantPlan $script:t
        foreach ($id in $script:new) { (Get-PlanItem $plan $id).Action | Should -Be 'Create' -Because $id }
        @($plan.Items | Where-Object { $_.ItemId -like '*strength*' }) | Should -BeNullOrEmpty
        (Get-PlanItem $plan 'NSP-ADMIN-MFA-01').Action | Should -Be 'Deselected'
        $summary = Invoke-ApprovedItem $script:t $plan $script:new
        @($summary | ForEach-Object Result | Sort-Object -Unique) | Should -Be @('Succeeded')
    }

    It 're-plans to NoChange: the new fields compare cleanly after a round trip' {
        $plan = Get-TenantPlan $script:t
        foreach ($id in $script:new) { (Get-PlanItem $plan $id).Action | Should -Be 'NoChange' -Because $id }
    }

    It 'warns that an On policy whose template turns it into a block is enforced at once' {
        $v1 = Get-NSPConditionalAccessDefinition -Id 'NSP-BASE-DEVREG-01'
        $v1.Remove('SourcePath')
        $live = $script:t.Fake.Policies[(Get-OwnedId $script:t 'NSP-BASE-DEVREG-01')]
        $live.state = 'enabled'
        $v2 = $v1.Clone(); $v2['Version'] = 2; $v2['Grant'] = @{ Operator = 'OR'; BuiltInControls = @('block') }
        $item = Get-PlanItem (New-NSPConditionalAccessDeploymentPlan -Inventory (Get-LiveInventory $script:t) -TenantProfile $script:t.ProfilePath -ConfigRoot $script:t.Root -Definition @($v2)) 'NSP-BASE-DEVREG-01'
        $item.Action | Should -Be 'UpdateInPlace'
        $item.Reason | Should -Match 'makes it a block, enforced as soon as it runs'
        $live.state = 'enabledForReportingButNotEnforced'
    }
}

Describe 'Plan holds' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $script:root = Join-Path $TestDrive ([guid]::NewGuid())
        $script:path = Join-Path $script:root "Config\Local\TenantProfiles\$($script:tenantId).json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $script:path) -Force | Out-Null
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $script:path
        Set-NSPConditionalAccessTenantOption -TenantProfile $script:path -ServiceAccountLocations TrustedOnly -Confirm:$false | Out-Null
    }

    It 'holds a policy for the service accounts while the profile has none' {
        $content = Get-Content $script:path -Raw | ConvertFrom-Json
        $content.ServiceAccounts.Ids = @(); $content.ServiceAccounts.Labels = @()
        $content | ConvertTo-Json -Depth 20 | Set-Content $script:path
        $item = Get-PlanItem (New-NSPConditionalAccessDeploymentPlan -Inventory $script:inventory -TenantProfile $script:path -ConfigRoot $script:root) 'NSP-SVC-LOC-01'
        $item.Action | Should -Be 'BlockedPrerequisite'
        $item.Reason | Should -Match 'tenant profile has none'
    }

    It 'holds a block-outside-trusted-locations policy while the tenant has no trusted location' {
        $untrusted = $script:inventory | ConvertTo-Json -Depth 32 | ConvertFrom-Json
        foreach ($location in $untrusted.NamedLocations) { if ($location.PSObject.Properties['isTrusted']) { $location.isTrusted = $false } }
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $untrusted -TenantProfile $script:path -ConfigRoot $script:root
        foreach ($id in 'NSP-SVC-LOC-01', 'NSP-BASE-BLOCK-01') {
            (Get-PlanItem $plan $id).Action | Should -Be 'BlockedPrerequisite' -Because $id
            (Get-PlanItem $plan $id).Reason | Should -Match 'would block everywhere'
        }
        (Get-PlanItem $plan 'NSP-BASE-MFA-01').Action | Should -Not -Be 'BlockedPrerequisite' -Because 'an MFA policy outside trusted locations is safe without one'
    }
}

Describe 'Risk policy license preflight' {
    BeforeAll {
        function Get-RiskFinding {
            param($Licenses, [switch]$Off)
            $tenantProfile = Get-Profile
            if (-not $Off) { $tenantProfile | Add-Member -NotePropertyName Options -NotePropertyValue ([pscustomobject]@{ RiskPolicies = 'On' }) -Force }
            $inventory = $script:inventory | ConvertTo-Json -Depth 32 | ConvertFrom-Json
            if ($null -ne $Licenses) { $inventory | Add-Member -NotePropertyName Licenses -NotePropertyValue $Licenses -Force }
            @(Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile $tenantProfile | Where-Object { $_.Rule -in 'RiskPoliciesUnlicensed', 'LicensesUnverified' })
        }
    }

    It 'is an error with RiskPolicies On and no Entra ID P2' {
        $finding = Get-RiskFinding ([pscustomobject]@{ Available = $true; Skus = @('SPB'); ServicePlans = @('AAD_PREMIUM', 'EXCHANGE_S_STANDARD') })
        $finding.Rule | Should -Be 'RiskPoliciesUnlicensed'
        $finding.Severity | Should -Be 'Error'
    }

    It 'is quiet with Entra ID P2, or with RiskPolicies Off' {
        Get-RiskFinding ([pscustomobject]@{ Available = $true; Skus = @('SPE_E5'); ServicePlans = @('AAD_PREMIUM', 'AAD_PREMIUM_P2') }) | Should -BeNullOrEmpty
        Get-RiskFinding ([pscustomobject]@{ Available = $true; Skus = @('SPB'); ServicePlans = @('AAD_PREMIUM') }) -Off | Should -BeNullOrEmpty
    }

    It 'says when the licenses could not be read, or the inventory predates the check' {
        (Get-RiskFinding ([pscustomobject]@{ Available = $false; Reason = 'Forbidden' })).Severity | Should -Be 'Warning'
        (Get-RiskFinding $null).Severity | Should -Be 'Info'
    }
}
