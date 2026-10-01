BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop

    function Get-TestProfile {
        [pscustomobject]@{
            TenantId = 'tenant-1'
            Hybrid = $true
            BreakGlass = [pscustomobject]@{ Ids = @('u-bg'); Labels = @('breakglass01') }
            ServiceAccounts = [pscustomobject]@{ Ids = @('u-sync'); Labels = @('sync') }
            Groups = [pscustomobject]@{
                EnableMFA = [pscustomobject]@{ Ids = @('g-1'); Missing = $false; DefaultName = 'Group-EnableO365MFA' }
                MFACatchAll = [pscustomobject]@{ Ids = @(); Missing = $true; DefaultName = 'Group-MFACatchAll' }
            }
            NamedLocations = [pscustomobject]@{ Countries = [pscustomobject]@{ US = 'loc-us-2' }; Named = [pscustomobject]@{} }
            MissingCountries = @('FR')
        }
    }

    function Get-TestInventory {
        param([object[]]$Policies = @(), [object[]]$ReferencedUsers = @(), [bool]$BreakGlassEnabled = $true, [bool]$BreakGlassSynced = $false)
        [pscustomobject]@{
            TenantId = 'tenant-1'
            Policies = $Policies
            NamedLocations = @(
                @{ '@odata.type' = '#microsoft.graph.countryNamedLocation'; id = 'loc-us-1'; displayName = 'US Region'; countriesAndRegions = @('US') }
                @{ '@odata.type' = '#microsoft.graph.countryNamedLocation'; id = 'loc-us-2'; displayName = 'US Region'; countriesAndRegions = @('US') }
                @{ '@odata.type' = '#microsoft.graph.countryNamedLocation'; id = 'loc-ca'; displayName = 'Canada'; countriesAndRegions = @('CA') }
            )
            ReferencedUsers = $ReferencedUsers
            SyncAccounts = @([pscustomobject]@{ Id = 'u-sync'; Status = 'Found'; AccountEnabled = $true; Synced = $false })
            BreakGlassCandidates = @(@{ id = 'u-bg'; accountEnabled = $BreakGlassEnabled; onPremisesSyncEnabled = $(if ($BreakGlassSynced) { $true } else { $null }) })
            MissingApplications = @('Apple Business Manager')
            AmbiguousApplications = @()
        }
    }

    function Get-TestPolicy {
        param([string]$Name, [string]$State = 'enabled', [string[]]$Exclude = @(), [string[]]$Include = @('All'), [string[]]$Controls = @('mfa'), [string]$TemplateId,
            [string[]]$IncludeGroups = @(), [string[]]$ExcludeGroups = @(), [string[]]$IncludeRoles = @())
        @{
            displayName = $Name; state = $State; templateId = $TemplateId
            conditions = @{ users = @{ includeUsers = $Include; excludeUsers = $Exclude; includeGroups = $IncludeGroups; excludeGroups = $ExcludeGroups; includeRoles = $IncludeRoles } }
            grantControls = @{ operator = 'OR'; builtInControls = $Controls }
        }
    }

    function Get-Rule {
        param($Findings, [string]$Rule)
        @($Findings | Where-Object Rule -eq $Rule)
    }
}

Describe 'Test-NSPConditionalAccessTenant' {
    It 'flags an enabled block policy without breakglass as a lockout risk (Error), and lists errors first' {
        $inventory = Get-TestInventory -Policies @(
            Get-TestPolicy 'Internal only' -Controls 'block'
            Get-TestPolicy 'Require MFA' -Exclude 'u-bg', 'u-sync'
        )
        $findings = @(Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile (Get-TestProfile))
        $risk = Get-Rule $findings 'LockoutRisk'
        $risk.Count | Should -Be 1
        $risk[0].Severity | Should -Be 'Error'
        $risk[0].Subject | Should -Be 'Internal only'
        $risk[0].Message | Should -Match 'breakglass01'
        $findings[0].Severity | Should -Be 'Error'
    }

    It 'judges group- and role-scoped policies by breakglass memberships' {
        $inventory = Get-TestInventory -Policies @(
            Get-TestPolicy 'Travel FR' -Include @() -IncludeGroups 'g-travel' -Controls 'block'
            Get-TestPolicy 'Internal only' -Include @() -IncludeGroups 'g-internal' -Controls 'block'
            Get-TestPolicy 'Admins blocked' -Include @() -IncludeRoles 'role-ga' -Controls 'block'
            Get-TestPolicy 'Excluded by group' -Controls 'block' -ExcludeGroups 'g-emergency'
        )
        $inventory | Add-Member -NotePropertyName Memberships -NotePropertyValue @{ 'u-bg' = @{ Groups = @('g-internal', 'g-emergency'); Roles = @('role-ga') } }
        $findings = Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile (Get-TestProfile)
        @((Get-Rule $findings 'LockoutRisk').Subject | Sort-Object) | Should -Be @('Admins blocked', 'Internal only')
        @($findings | Where-Object Subject -eq 'Travel FR') | Should -BeNullOrEmpty -Because 'breakglass is not in the travel group'
        (Get-Rule $findings 'BreakGlassExcludedByGroup').Subject | Should -Be 'Excluded by group'
    }

    It 'says when group scopes cannot be checked for lack of memberships' {
        $inventory = Get-TestInventory -Policies @(Get-TestPolicy 'Travel FR' -Include @() -IncludeGroups 'g-travel' -Controls 'block')
        $findings = Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile (Get-TestProfile)
        Get-Rule $findings 'LockoutRisk' | Should -BeNullOrEmpty
        (Get-Rule $findings 'BreakGlassUnverified').Subject | Should -Be 'Travel FR'
    }

    It 'warns for non-block policies missing breakglass, and ignores disabled and report-only ones' {
        $inventory = Get-TestInventory -Policies @(
            Get-TestPolicy 'MFA no exclusions'
            Get-TestPolicy 'Disabled block' -State 'disabled' -Controls 'block'
            Get-TestPolicy 'Report-only block' -State 'enabledForReportingButNotEnforced' -Controls 'block'
        )
        $findings = Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile (Get-TestProfile)
        (Get-Rule $findings 'BreakGlassNotExcluded').Subject | Should -Be 'MFA no exclusions'
        Get-Rule $findings 'LockoutRisk' | Should -BeNullOrEmpty
    }

    It 'skips template-based policies and reports them as Info' {
        $inventory = Get-TestInventory -Policies @(Get-TestPolicy 'Microsoft-managed: Block legacy authentication' -Controls 'block' -TemplateId 'tmpl-1')
        $findings = Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile (Get-TestProfile)
        (Get-Rule $findings 'TemplatePolicy').Severity | Should -Be 'Info'
        Get-Rule $findings 'LockoutRisk' | Should -BeNullOrEmpty
    }

    It 'warns when an All-users policy does not exclude a service account' {
        $inventory = Get-TestInventory -Policies @(Get-TestPolicy 'All users MFA' -Exclude 'u-bg')
        (Get-Rule (Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile (Get-TestProfile)) 'ServiceAccountNotExcluded').Message | Should -Match 'service account\(s\): sync\.' -Because 'accounts are named by their profile label, not ID'
    }

    It 'checks the breakglass account state' {
        $findings = Test-NSPConditionalAccessTenant -Inventory (Get-TestInventory -BreakGlassEnabled $false -BreakGlassSynced $true) -TenantProfile (Get-TestProfile)
        (Get-Rule $findings 'BreakGlassDisabled').Severity | Should -Be 'Error'
        (Get-Rule $findings 'BreakGlassSynced').Severity | Should -Be 'Warning'

        $tenantProfile = Get-TestProfile
        $tenantProfile.BreakGlass.Ids = @('u-unknown')
        (Get-Rule (Test-NSPConditionalAccessTenant -Inventory (Get-TestInventory) -TenantProfile $tenantProfile) 'BreakGlassUnverified').Count | Should -Be 1
    }

    It 'reports stale exclusions, missing applications, orphan duplicate locations, and missing slots' {
        $stale = [pscustomobject]@{ Id = 'u-gone'; Status = 'NotFound'; ExcludedBy = @('Old policy') }
        $findings = Test-NSPConditionalAccessTenant -Inventory (Get-TestInventory -ReferencedUsers $stale) -TenantProfile (Get-TestProfile)

        (Get-Rule $findings 'StaleExclusion').Message | Should -Match 'Old policy'
        (Get-Rule $findings 'MissingApplication').Message | Should -Match 'NSP-INTUNE-MFA-02'
        $orphans = Get-Rule $findings 'OrphanNamedLocation'
        $orphans.Count | Should -Be 1
        $orphans[0].Subject | Should -Match 'loc-us-1'
        (Get-Rule $findings 'MissingGroupSlot').Subject | Should -Be 'MFACatchAll'
        (Get-Rule $findings 'MissingGroupSlot').Message | Should -Match 'on-premises'
        (Get-Rule $findings 'MissingCountry').Subject | Should -Be 'FR'
    }

    It 'stops at a tenant mismatch' {
        $tenantProfile = Get-TestProfile
        $tenantProfile.TenantId = 'tenant-2'
        $findings = @(Test-NSPConditionalAccessTenant -Inventory (Get-TestInventory) -TenantProfile $tenantProfile)
        $findings.Count | Should -Be 1
        $findings[0].Rule | Should -Be 'ProfileTenantMismatch'
    }

    It 'has no errors or warnings for a clean tenant' {
        $inventory = Get-TestInventory -Policies @(Get-TestPolicy 'Good block' -Controls 'block' -Exclude 'u-bg', 'u-sync')
        $inventory.MissingApplications = @()
        @(Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile (Get-TestProfile) | Where-Object Severity -ne 'Info') | Should -BeNullOrEmpty
    }
}
