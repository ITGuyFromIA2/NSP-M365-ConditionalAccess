BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    $script:fixtureRoot = Join-Path $PSScriptRoot 'Fixtures'

    function Get-FixtureProfile {
        Get-Content (Join-Path $script:fixtureRoot 'TenantProfile.json') -Raw | ConvertFrom-Json
    }
    $script:directory = Get-Content (Join-Path $script:fixtureRoot 'Directory.json') -Raw | ConvertFrom-Json

    function Get-TestDefinition {
        param([hashtable]$Users, [hashtable]$Applications = @{ Include = @('All') }, [hashtable]$Locations)
        $definition = @{
            Id = 'NSP-TEST-MFA-01'
            Name = 'Test policy'
            Version = 1
            DefaultState = 'reportOnly'
            Users = if ($Users) { $Users } else { @{ IncludeGroups = @('{Group:EnableMFA}'); ExcludeUsers = @('{BreakGlass}') } }
            Applications = $Applications
            Grant = @{ Operator = 'OR'; BuiltInControls = @('mfa') }
        }
        if ($Locations) { $definition.Locations = $Locations }
        $definition
    }
}

Describe 'Resolve-NSPConditionalAccessPolicy refuses instead of dropping' {
    It 'throws when breakglass has no bound IDs' {
        $tenantProfile = Get-FixtureProfile
        $tenantProfile.BreakGlass.Ids = @()
        { Resolve-NSPConditionalAccessPolicy -Definition (Get-TestDefinition) -TenantProfile $tenantProfile } |
            Should -Throw '*{BreakGlass} has no object IDs*'
    }

    It 'throws when a group slot is missing from the profile' {
        $definition = Get-TestDefinition -Users @{ IncludeGroups = @('{Group:NoSuchSlot}'); ExcludeUsers = @('{BreakGlass}') }
        { Resolve-NSPConditionalAccessPolicy -Definition $definition -TenantProfile (Get-FixtureProfile) } |
            Should -Throw '*{Group:NoSuchSlot} has no object IDs*'
    }

    It 'throws when an application is not in the directory lookup' {
        $definition = Get-TestDefinition -Applications @{ Include = @('{App:Unknown App}') }
        { Resolve-NSPConditionalAccessPolicy -Definition $definition -TenantProfile (Get-FixtureProfile) -Directory $script:directory } |
            Should -Throw '*{App:Unknown App} was not found*'
    }

    It 'throws for an unknown role and an unbound country' {
        $role = Get-TestDefinition -Users @{ IncludeRoles = @('{Role:NotARole}'); ExcludeUsers = @('{BreakGlass}') }
        { Resolve-NSPConditionalAccessPolicy -Definition $role -TenantProfile (Get-FixtureProfile) } | Should -Throw '*not in the role table*'
        $country = Get-TestDefinition -Locations @{ Include = @('All'); Exclude = @('{Country:FR}') }
        { Resolve-NSPConditionalAccessPolicy -Definition $country -TenantProfile (Get-FixtureProfile) } | Should -Throw '*{Country:FR} (FR) has no country named location*'
    }

    It 'throws for an invalid definition before resolving anything' {
        $definition = Get-TestDefinition -Users @{ IncludeGroups = @('{Group:EnableMFA}') }
        { Resolve-NSPConditionalAccessPolicy -Definition $definition -TenantProfile (Get-FixtureProfile) } | Should -Throw '*is invalid*BreakGlass*'
    }
}

Describe 'Resolve-NSPConditionalAccessPolicy output' {
    It 'resolves the home country through HomeCountry' {
        $definition = Get-TestDefinition -Locations @{ Include = @('All'); Exclude = @('{Country:Home}') }
        $body = Resolve-NSPConditionalAccessPolicy -Definition $definition -TenantProfile (Get-FixtureProfile)
        $body.conditions.locations.excludeLocations | Should -Be @('id-location-US')
    }

    It 'expands a slot bound to a synced group and its _azure companion, without duplicates' {
        $tenantProfile = Get-FixtureProfile
        $tenantProfile.Groups.EnableMFA.Ids = @('id-synced', 'id-azure', 'id-synced')
        $body = Resolve-NSPConditionalAccessPolicy -Definition (Get-TestDefinition) -TenantProfile $tenantProfile
        $body.conditions.users.includeGroups | Should -Be @('id-synced', 'id-azure')
    }

    It 'passes keywords through and omits empty conditions' {
        $body = Resolve-NSPConditionalAccessPolicy -Definition (Get-TestDefinition) -TenantProfile (Get-FixtureProfile)
        $body.conditions.applications.includeApplications | Should -Be @('All')
        $body.conditions.Contains('platforms') | Should -BeFalse
        $body.Contains('sessionControls') | Should -BeFalse
    }

    It 'maps states, and -State overrides the default' {
        $tenantProfile = Get-FixtureProfile
        (Resolve-NSPConditionalAccessPolicy -Definition (Get-TestDefinition) -TenantProfile $tenantProfile).state | Should -Be 'enabledForReportingButNotEnforced'
        (Resolve-NSPConditionalAccessPolicy -Definition (Get-TestDefinition) -TenantProfile $tenantProfile -State enabled).state | Should -Be 'enabled'
    }

    It 'accepts the profile as a hashtable as well as parsed JSON' {
        $tenantProfile = @{ BreakGlass = @{ Ids = @('bg') }; Groups = @{ EnableMFA = @{ Ids = @('g') } } }
        $body = Resolve-NSPConditionalAccessPolicy -Definition (Get-TestDefinition) -TenantProfile $tenantProfile
        $body.conditions.users.excludeUsers | Should -Be @('bg')
    }

    It 'treats {ServiceAccounts} as reviewed-empty, bound, or unreviewed' {
        $definition = Get-TestDefinition -Users @{ IncludeGroups = @('{Group:EnableMFA}'); ExcludeUsers = @('{BreakGlass}', '{ServiceAccounts}') }

        $body = Resolve-NSPConditionalAccessPolicy -Definition $definition -TenantProfile (Get-FixtureProfile)
        $body.conditions.users.excludeUsers | Should -Be @('id-user-breakglass') -Because 'an explicit empty list adds nothing'

        $tenantProfile = Get-FixtureProfile
        $tenantProfile.ServiceAccounts.Ids = @('id-user-sync')
        $body = Resolve-NSPConditionalAccessPolicy -Definition $definition -TenantProfile $tenantProfile
        $body.conditions.users.excludeUsers | Should -Be @('id-user-breakglass', 'id-user-sync')

        $unreviewed = @{ BreakGlass = @{ Ids = @('bg') }; Groups = @{ EnableMFA = @{ Ids = @('g') } } }
        { Resolve-NSPConditionalAccessPolicy -Definition $definition -TenantProfile $unreviewed } | Should -Throw '*{ServiceAccounts} has not been reviewed*'
    }

    It 'resolves role names to template IDs' {
        $definition = Get-TestDefinition -Users @{ IncludeRoles = @('{Role:GlobalAdministrator}'); ExcludeUsers = @('{BreakGlass}') }
        $body = Resolve-NSPConditionalAccessPolicy -Definition $definition -TenantProfile (Get-FixtureProfile)
        $body.conditions.users.includeRoles | Should -Be @('62e90394-69f5-4237-9190-012177145e10')
    }
}
