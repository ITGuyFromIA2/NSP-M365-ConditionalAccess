BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop

    function Get-Canonical {
        param($Policy)
        InModuleScope NSP.M365.ConditionalAccess -Parameters @{ policy = $Policy } { param($policy) ConvertTo-NSPConditionalAccessCanonicalPolicy -Policy $policy }
    }
    function Get-Hash {
        param($Policy)
        $canonical = Get-Canonical $Policy
        InModuleScope NSP.M365.ConditionalAccess -Parameters @{ canonical = $canonical } { param($canonical) Get-NSPConditionalAccessPolicyHash -Canonical $canonical }
    }

    # A live policy as Graph returns it: nulls, empty lists, annotations, defaults spelled out.
    $script:live = @{
        id = 'p-1'; displayName = 'Anything'; state = 'enabled'; createdDateTime = '2021-01-01'
        conditions = @{
            users = @{ includeUsers = @(); excludeUsers = @('u-2', 'u-1'); includeGroups = @('g-1'); excludeGroups = @(); includeRoles = @(); excludeRoles = @(); includeGuestsOrExternalUsers = $null }
            applications = @{ includeApplications = @('All'); excludeApplications = @(); includeUserActions = @(); applicationFilter = $null; includeAuthenticationContextClassReferences = @() }
            locations = @{ includeLocations = @('All'); excludeLocations = @('AllTrusted') }
            platforms = $null; devices = $null; clientAppTypes = @('all'); signInRiskLevels = @(); userRiskLevels = @()
        }
        grantControls = @{ operator = 'OR'; builtInControls = @('mfa'); customAuthenticationFactors = @(); termsOfUse = @(); authenticationStrength = $null; 'authenticationStrength@odata.context' = 'https://graph.microsoft.com/v1.0/$metadata#x' }
        sessionControls = @{ signInFrequency = @{ value = 30; type = 'days'; isEnabled = $true; frequencyInterval = 'timeBased'; authenticationType = 'primaryAndSecondaryAuthentication' }; persistentBrowser = $null }
    }
    # The same policy as a resolved definition body.
    $script:resolved = [ordered]@{
        displayName = 'NSP-TEST-MFA-01 Test'; state = 'enabledForReportingButNotEnforced'
        conditions = [ordered]@{
            users = [ordered]@{ excludeUsers = @('u-1', 'u-2'); includeGroups = @('g-1') }
            applications = [ordered]@{ includeApplications = @('All') }
            locations = [ordered]@{ includeLocations = @('All'); excludeLocations = @('AllTrusted') }
        }
        grantControls = [ordered]@{ operator = 'OR'; builtInControls = @('mfa') }
        sessionControls = [ordered]@{ signInFrequency = [ordered]@{ value = 30; type = 'days'; isEnabled = $true } }
    }
}

Describe 'Canonical policy form' {
    It 'hashes a live policy and its resolved equivalent identically' {
        Get-Hash $script:live | Should -Be (Get-Hash $script:resolved)
    }

    It 'ignores name, state, IDs, order, nulls, empties, annotations, and Graph defaults' {
        $canonical = Get-Canonical $script:live
        @($canonical.Keys) | Should -Be @('applications.includeApplications', 'clientAppTypes', 'grant.builtInControls', 'grant.operator', 'locations.excludeLocations', 'locations.includeLocations', 'session.signInFrequency', 'users.excludeUsers', 'users.includeGroups')
        $canonical['users.excludeUsers'] | Should -Be @('u-1', 'u-2')
        $canonical['session.signInFrequency'] | Should -Be '30 days'
        (Get-Canonical $script:resolved)['clientAppTypes'] | Should -Be @('all') -Because 'Graph stores an omitted clientAppTypes as all'
    }

    It 'surfaces features the definition format cannot express, so they always show as differences' {
        $withStrength = $script:live.Clone()
        $withStrength.grantControls = @{ operator = 'OR'; builtInControls = @('mfa'); authenticationStrength = @{ id = 'phishing-resistant' } }
        $withStrength.conditions = $script:live.conditions.Clone()
        $withStrength.conditions.devices = @{ deviceFilter = @{ mode = 'include'; rule = 'device.isCompliant -eq True' } }
        $canonical = Get-Canonical $withStrength
        $canonical['grant.authenticationStrength'] | Should -Be 'phishing-resistant'
        $canonical.Contains('unsupported.conditions.devices') | Should -BeTrue
        Get-Hash $withStrength | Should -Not -Be (Get-Hash $script:resolved)
    }

    It 'compares an authentication strength by ID, whether Graph returned the whole object or a body sent only the id' {
        $live = $script:live.Clone()
        $live.grantControls = @{ operator = 'OR'; builtInControls = @(); authenticationStrength = @{ id = 'tap-1'; displayName = 'TAP only'; allowedCombinations = @('temporaryAccessPassOneTime'); policyType = 'custom' } }
        $body = $script:live.Clone()
        $body.grantControls = [ordered]@{ operator = 'OR'; builtInControls = @(); authenticationStrength = [ordered]@{ id = 'tap-1' } }
        Get-Hash $live | Should -Be (Get-Hash $body)
        (Get-Canonical $body)['grant.operator'] | Should -Be 'OR'
    }

    It 'treats a disabled or non-default sign-in frequency correctly' {
        $off = $script:live.Clone(); $off.sessionControls = @{ signInFrequency = @{ value = 30; type = 'days'; isEnabled = $false } }
        (Get-Canonical $off).Contains('session.signInFrequency') | Should -BeFalse
        $everyTime = $script:live.Clone(); $everyTime.sessionControls = @{ signInFrequency = @{ isEnabled = $true; frequencyInterval = 'everyTime'; authenticationType = 'primaryAndSecondaryAuthentication' } }
        (Get-Canonical $everyTime)['session.signInFrequency'] | Should -Be 'everyTime'
        (Get-Canonical $everyTime).Keys | Should -Not -Contain 'unsupported.sessionControls.signInFrequency.frequencyInterval'
        $other = $script:live.Clone(); $other.sessionControls = @{ signInFrequency = @{ isEnabled = $true; value = 1; type = 'hours'; frequencyInterval = 'somethingNew' } }
        (Get-Canonical $other).Contains('unsupported.sessionControls.signInFrequency.frequencyInterval') | Should -BeTrue
    }

    It 'compares flag strings, guest types, user risk, and persistent browser as values, not as unsupported JSON' {
        $policy = $script:live.Clone(); $policy.conditions = $script:live.conditions.Clone()
        $policy.conditions.authenticationFlows = @{ transferMethods = 'authenticationTransfer,deviceCodeFlow' }
        $policy.conditions.userRiskLevels = @('high')
        $policy.conditions.users = @{
            includeUsers = @()
            includeGuestsOrExternalUsers = @{ guestOrExternalUserTypes = 'b2bCollaborationGuest,internalGuest'; externalTenants = @{ '@odata.type' = '#microsoft.graph.conditionalAccessAllExternalTenants'; membershipKind = 'all' } }
            excludeGuestsOrExternalUsers = $null
        }
        $policy.sessionControls = @{ persistentBrowser = @{ mode = 'never'; isEnabled = $true } }
        $canonical = Get-Canonical $policy
        $canonical['authenticationFlows.transferMethods'] | Should -Be @('authenticationTransfer', 'deviceCodeFlow')
        $canonical['userRiskLevels'] | Should -Be @('high')
        $canonical['users.includeGuestsOrExternalUsers'] | Should -Be @('b2bCollaborationGuest', 'internalGuest')
        $canonical['session.persistentBrowser'] | Should -Be 'never'
        @($canonical.Keys | Where-Object { $_ -like 'unsupported.*' }) | Should -BeNullOrEmpty
        $policy.conditions.users.includeGuestsOrExternalUsers.externalTenants = @{ '@odata.type' = '#microsoft.graph.conditionalAccessEnumeratedExternalTenants'; membershipKind = 'enumerated'; members = @('t-1') }
        (Get-Canonical $policy).Contains('unsupported.conditions.users.includeGuestsOrExternalUsers.externalTenants') | Should -BeTrue
    }

    It 'reports differing fields and a similarity score' {
        $other = $script:live.Clone(); $other.conditions = $script:live.conditions.Clone()
        $other.conditions.users = @{ excludeUsers = @('u-1'); includeGroups = @('g-1') }
        $result = InModuleScope NSP.M365.ConditionalAccess -Parameters @{ a = (Get-Canonical $other); b = (Get-Canonical $script:resolved) } {
            param($a, $b) Compare-NSPConditionalAccessCanonicalPolicy -Live $a -Desired $b
        }
        @($result.Differences | ForEach-Object Field) | Should -Be @('users.excludeUsers')
        $result.Score | Should -Be ([math]::Round(8 / 9, 3))
    }
}
