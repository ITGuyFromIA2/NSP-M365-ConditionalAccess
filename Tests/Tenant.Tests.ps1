# Tenant-facing functions, run offline through NSP.M365.Graph's Fake transport.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph }
    $script:allScopes = InModuleScope NSP.M365.ConditionalAccess { Get-NSPConditionalAccessGraphScopes }
    $script:roleTable = InModuleScope NSP.M365.ConditionalAccess { Get-NSPConditionalAccessRoleTable }

    function Get-FakeInventoryResponder {
        param([string]$OrganizationId = 'tenant-1')
        $orgId = $OrganizationId
        $templates = foreach ($entry in $script:roleTable.GetEnumerator()) {
            $name = ($entry.Key -creplace '([a-z])([A-Z])', '$1 $2') -replace 'Share Point', 'SharePoint'
            if ($entry.Key -eq 'HelpdeskAdministrator') { $name = 'Help Desk Operator' }
            if ($entry.Key -ne 'BillingAdministrator') { @{ id = $entry.Value; displayName = $name } }
        }
        $apps = @{
            'Microsoft Intune' = @(@{ id = 'sp-1'; appId = 'appid-intune'; displayName = 'Microsoft Intune' })
            'Microsoft Intune Enrollment' = @(@{ id = 'sp-2'; appId = 'appid-a' }, @{ id = 'sp-3'; appId = 'appid-b' })
        }
        $admin = '11111111-1111-1111-1111-111111111111'
        $sync = '22222222-2222-2222-2222-222222222222'
        $deleted = '33333333-3333-3333-3333-333333333333'
        $people = @{
            $admin = @{ id = $admin; displayName = 'admin'; userPrincipalName = 'admin-upn'; accountEnabled = $true; onPremisesSyncEnabled = $null }
            $sync = @{ id = $sync; displayName = 'Sync account'; userPrincipalName = 'sync-upn'; accountEnabled = $true; onPremisesSyncEnabled = $null }
        }
        $policies = @(
            @{ id = 'pol-1'; displayName = 'Legacy policy'; conditions = @{ users = @{ includeUsers = @('All'); excludeUsers = @($admin, $sync, $deleted) } } }
            @{ id = 'pol-2'; displayName = 'Other policy'; conditions = @{ users = @{ includeUsers = @(); excludeUsers = @($admin) } } }
        )
        {
            param($Method, $Uri)
            if ($Method -ne 'GET') { throw "Inventory must not write: $Method $Uri" }
            $decoded = [uri]::UnescapeDataString($Uri) -replace '^v1\.0/', ''
            $path = $decoded -replace '\?.*$', ''
            if ($path -match '^users/([^/]+)/transitiveMemberOf$') {
                if ($Matches[1] -ne 'u-1') { return @{ value = @() } }
                return @{ value = @(
                        @{ '@odata.type' = '#microsoft.graph.group'; id = 'g-1' }
                        @{ '@odata.type' = '#microsoft.graph.directoryRole'; id = 'role-instance'; roleTemplateId = '62e90394-69f5-4237-9190-012177145e10' }
                    ) }
            }
            if ($path -match '^users/(.+)$') {
                if ($people.ContainsKey($Matches[1])) { return $people[$Matches[1]] }
                throw "Request_ResourceNotFound: Resource '$($Matches[1])' does not exist"
            }
            if ($path -eq 'roleManagement/directory/roleAssignments') {
                if ($decoded -match 'd29b2b05-8046-44ba-8758-1e26182fcf32') { return @{ value = @(@{ principalId = $sync }) } }
                if ($decoded -match '62e90394-69f5-4237-9190-012177145e10') { return @{ value = @(@{ principalId = $admin; directoryScopeId = '/'; principal = @{ '@odata.type' = '#microsoft.graph.user'; id = $admin } }) } }
                return @{ value = @() }
            }
            switch ($path) {
                'policies/authenticationStrengthPolicies' { return @{ value = @(
                            @{ id = '00000000-0000-0000-0000-000000000002'; displayName = 'Multifactor authentication'; policyType = 'builtIn'; allowedCombinations = @('password,sms') }
                            @{ id = 'str-tap'; displayName = 'TAP'; policyType = 'custom'; allowedCombinations = @('temporaryAccessPassOneTime', 'temporaryAccessPassMultiUse') }
                        ) } }
                'policies/authenticationMethodsPolicy/authenticationMethodConfigurations/TemporaryAccessPass' {
                    return @{ id = 'TemporaryAccessPass'; state = 'enabled'; isUsableOnce = $false; defaultLifetimeInMinutes = 60; includeTargets = @(@{ id = 'all_users'; targetType = 'group' }) }
                }
                'organization' { return @{ value = @(@{ id = $orgId; onPremisesSyncEnabled = $true; verifiedDomains = @(@{ name = 'fixture.onmicrosoft.com'; isDefault = $true }) }) } }
                'policies/identitySecurityDefaultsEnforcementPolicy' { return @{ id = '00000000-0000-0000-0000-000000000005'; isEnabled = $true } }
                'identity/conditionalAccess/policies' { return @{ value = $policies } }
                'identity/conditionalAccess/namedLocations' { return @{ value = @(@{ id = 'loc-1'; displayName = 'US Region' }) } }
                'groups' { return @{ value = @(@{ id = 'g-1'; displayName = 'Group-EnableO365MFA'; onPremisesSyncEnabled = $true }, @{ id = 'g-2'; displayName = 'Group-EnableO365MFA'; onPremisesSyncEnabled = $null }) } }
                'users' { return @{ value = @(@{ id = 'u-1'; userPrincipalName = 'breakglass-upn' }) } }
                'directoryRoleTemplates' { return @{ value = @($templates) } }
                'servicePrincipals' {
                    $null = $decoded -match "displayName eq '(.+?)'"
                    return @{ value = @($apps[$Matches[1]]) }
                }
            }
            throw "Unexpected request: $Uri"
        }.GetNewClosure()
    }
}

AfterAll {
    Remove-Module NSP.M365.ConditionalAccess -Force -ErrorAction SilentlyContinue
}

Describe 'Get-NSPConditionalAccessInventory' {
    BeforeEach {
        $recordDirectory = Join-Path $TestDrive 'Config\Local\AppRegistrations'
        New-Item -ItemType Directory -Path $recordDirectory -Force | Out-Null
        @{ TenantId = 'tenant-1'; TenantDomain = 'fixture.onmicrosoft.com'; ClientId = 'client-1' } | ConvertTo-Json | Set-Content (Join-Path $recordDirectory 'tenant-1.json')
        Mock Connect-NSPGraph { [pscustomobject]@{ TenantId = 'tenant-1'; ClientId = 'client-1'; Scopes = $script:allScopes } } -ModuleName NSP.M365.ConditionalAccess
        Set-NSPGraphTransport -Name Fake -Responder (Get-FakeInventoryResponder)
    }

    AfterEach {
        Set-NSPGraphTransport -Name MgGraphRequest
    }

    It 'reads only, and captures tenant identity and hybrid state' {
        Mock Write-Progress { } -ModuleName NSP.M365.ConditionalAccess
        $inventory = Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive
        Should -Invoke Write-Progress -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Activity -like 'Updating the inventory*' -and $Status -like 'Conditional Access policies*' -and $PercentComplete -gt 0 } -Because 'each step shows on a progress bar'
        Should -Invoke Write-Progress -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Activity -like 'Updating the inventory*' -and $Completed } -Because 'the bar is removed when done'
        $inventory.TenantId | Should -Be 'tenant-1'
        $inventory.TenantDomain | Should -Be 'fixture.onmicrosoft.com'
        $inventory.Hybrid | Should -BeTrue
        @($inventory.Policies).Count | Should -Be 2
        @($inventory.Groups).Count | Should -Be 2 -Because 'duplicate group names are kept for review, not collapsed'
        @($inventory.BreakGlassCandidates).Count | Should -Be 1
        @($inventory.AuthenticationStrengths | ForEach-Object { $_.id }) | Should -Be @('str-tap') -Because 'only custom strengths are kept'
        $inventory.TemporaryAccessPass.State | Should -Be 'enabled'
        $inventory.TemporaryAccessPass.IsUsableOnce | Should -BeFalse
        $inventory.SecurityDefaults.IsEnabled | Should -BeTrue
        $inventory.Memberships['u-1'].Groups | Should -Be @('g-1')
        $inventory.Memberships['u-1'].Roles | Should -Be @('62e90394-69f5-4237-9190-012177145e10')
        @($inventory.Memberships['11111111-1111-1111-1111-111111111111'].Groups).Count | Should -Be 0
        $inventory.Memberships.Contains('33333333-3333-3333-3333-333333333333') | Should -BeFalse -Because 'a deleted user has no memberships to read'
        @((Get-NSPGraphTransport).CallLog | Where-Object Method -ne 'GET').Count | Should -Be 0
    }

    It 'resolves users referenced by policies, most-excluded first, keeping deleted ones as NotFound' {
        $users = @((Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive).ReferencedUsers)
        $users.Count | Should -Be 3
        $users[0].DisplayName | Should -Be 'admin'
        $users[0].ExcludedBy | Should -Be @('Legacy policy', 'Other policy')
        $users[0].IsSyncAccount | Should -BeFalse
        ($users | Where-Object DisplayName -eq 'Sync account').IsSyncAccount | Should -BeTrue
        $gone = $users | Where-Object Id -eq '33333333-3333-3333-3333-333333333333'
        $gone.Status | Should -Be 'NotFound'
        $gone.ExcludedBy | Should -Be @('Legacy policy')
    }

    It 'detects directory sync accounts from the sync roles' {
        $sync = @((Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive).SyncAccounts)
        $sync.Count | Should -Be 1
        $sync[0].DisplayName | Should -Be 'Sync account'
        $sync[0].SyncRole | Should -Be 'Directory Synchronization Accounts'
    }

    It 'records admin role holders with their memberships, for the admin MFA check' {
        $inventory = Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive
        $inventory.AdminRoles.Available | Should -BeTrue
        @($inventory.AdminRoles.Users).Count | Should -Be 1
        $inventory.AdminRoles.Users[0].UserPrincipalName | Should -Be 'admin-upn'
        $inventory.AdminRoles.Users[0].Roles | Should -Be @('GlobalAdministrator')
        $inventory.Memberships.Contains('11111111-1111-1111-1111-111111111111') | Should -BeTrue
    }

    It 'includes only unambiguous applications in the Directory lookup' {
        $inventory = Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive
        $inventory.Directory.Applications.Keys | Should -Be @('Microsoft Intune')
        $inventory.Directory.Applications['Microsoft Intune'] | Should -Be 'appid-intune'
        $inventory.MissingApplications | Should -Be @('Apple Business Manager')
        $inventory.AmbiguousApplications[0].Name | Should -Be 'Microsoft Intune Enrollment'
        $inventory.AmbiguousApplications[0].AppIds | Should -Be @('appid-a', 'appid-b')
    }

    It 'checks the role table against the tenant role templates' {
        $check = @((Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive).RoleTableCheck)
        $check.Count | Should -Be $script:roleTable.Count
        ($check | Where-Object Name -eq 'GlobalAdministrator').Status | Should -Be 'Match'
        ($check | Where-Object Name -eq 'SharePointAdministrator').Status | Should -Be 'Match'
        ($check | Where-Object Name -eq 'HelpdeskAdministrator').Status | Should -Be 'NameDiffers'
        ($check | Where-Object Name -eq 'BillingAdministrator').Status | Should -Be 'Missing'
    }

    It 'saves the snapshot under the ignored inventory folder' {
        $inventory = Get-NSPConditionalAccessInventory -Save -ConfigRoot $TestDrive
        $inventory.SavedPath | Should -BeLike (Join-Path $TestDrive '.nsp-conditionalaccess\inventory\tenant-1\*.json')
        (Get-Content $inventory.SavedPath -Raw | ConvertFrom-Json).TenantId | Should -Be 'tenant-1'
    }

    It 'refuses when the organization does not match the session tenant' {
        Set-NSPGraphTransport -Name Fake -Responder (Get-FakeInventoryResponder -OrganizationId 'tenant-other')
        { Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive } | Should -Throw '*does not match the session tenant*'
    }

    It 'refuses a session from another app even when it has every scope' {
        Mock Connect-NSPGraph { [pscustomobject]@{ TenantId = 'tenant-1'; ClientId = 'sdk-default-app'; Scopes = $script:allScopes } } -ModuleName NSP.M365.ConditionalAccess
        { Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive } | Should -Throw "*signed in as app sdk-default-app*-Tenant 'fixture.onmicrosoft.com'*"
        @((Get-NSPGraphTransport).CallLog).Count | Should -Be 0 -Because 'nothing is read before the session is accepted'
    }

    It 'refuses a tenant without a recorded registration' {
        Mock Connect-NSPGraph { [pscustomobject]@{ TenantId = 'tenant-9'; ClientId = 'client-1'; Scopes = $script:allScopes } } -ModuleName NSP.M365.ConditionalAccess
        { Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive } | Should -Throw '*has no recorded NSP-M365-ConditionalAccess registration*'
    }

    It 'refuses without a session that has every scope' {
        Mock Connect-NSPGraph { [pscustomobject]@{ TenantId = 'tenant-1'; ClientId = 'client-1'; Scopes = @('Policy.Read.All') } } -ModuleName NSP.M365.ConditionalAccess
        { Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive } | Should -Throw '*lacks*'
        Mock Connect-NSPGraph { $null } -ModuleName NSP.M365.ConditionalAccess
        { Get-NSPConditionalAccessInventory -ConfigRoot $TestDrive } | Should -Throw '*No Graph session*'
    }
}

Describe 'Register-NSPConditionalAccessAppRegistration' {
    It 'registers this tool''s app with exactly the module scope list' {
        Mock Register-NSPGraphAppRegistration { [pscustomobject]@{ Status = 'PlanOnly' } } -ModuleName NSP.M365.ConditionalAccess
        (Register-NSPConditionalAccessAppRegistration -ConfigRoot $TestDrive).Status | Should -Be 'PlanOnly'
        Should -Invoke Register-NSPGraphAppRegistration -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter {
            $AppName -eq 'NSP-M365-ConditionalAccess' -and
            (@(Compare-Object $DelegatedScopes $script:allScopes).Count -eq 0) -and
            $RecordDirectory -eq (Join-Path $TestDrive 'Config\Local\AppRegistrations') -and
            -not $Execute
        }
    }

    It 'passes -Execute and -TenantId through' {
        Mock Register-NSPGraphAppRegistration { } -ModuleName NSP.M365.ConditionalAccess
        Register-NSPConditionalAccessAppRegistration -ConfigRoot $TestDrive -TenantId 'tenant-1' -Execute
        Should -Invoke Register-NSPGraphAppRegistration -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Execute -and $TenantId -eq 'tenant-1' }
    }
}

Describe 'Connect-NSPConditionalAccessGraph' {
    BeforeAll {
        $recordDirectory = Join-Path $TestDrive 'Config\Local\AppRegistrations'
        New-Item -ItemType Directory -Path $recordDirectory -Force | Out-Null
        @{ TenantId = 'tenant-1'; TenantDomain = 'fixture.onmicrosoft.com'; ClientId = 'client-1' } |
            ConvertTo-Json | Set-Content (Join-Path $recordDirectory 'tenant-1.json')
    }

    It 'signs in as the recorded app, by tenant ID or domain' -ForEach @('tenant-1', 'fixture.onmicrosoft.com') {
        Mock Connect-NSPGraph { } -ModuleName NSP.M365.ConditionalAccess
        Connect-NSPConditionalAccessGraph -Tenant $_ -ConfigRoot $TestDrive
        Should -Invoke Connect-NSPGraph -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter {
            $ClientId -eq 'client-1' -and $TenantId -eq 'tenant-1' -and $Connect -and
            (@(Compare-Object $Scopes $script:allScopes).Count -eq 0)
        }
    }

    It 'refuses a tenant without a recorded registration' {
        { Connect-NSPConditionalAccessGraph -Tenant 'other.onmicrosoft.com' -ConfigRoot $TestDrive } | Should -Throw '*No app registration is recorded*'
    }
}
