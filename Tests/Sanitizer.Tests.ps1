BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop

    $script:adminId = 'aaaaaaaa-1111-2222-3333-444444444444'
    $script:policyId = 'bbbbbbbb-1111-2222-3333-444444444444'
    $script:locationId = 'cccccccc-1111-2222-3333-444444444444'
    $script:intuneAppId = '0000000a-0000-0000-c000-000000000000'
    $script:globalAdminTemplate = '62e90394-69f5-4237-9190-012177145e10'

    # Addresses are assembled at runtime so this source never contains a literal one.
    $at = '@'
    function Get-TestInventory {
        [pscustomobject]@{
            TenantId = 'dddddddd-1111-2222-3333-444444444444'
            TenantDomain = 'contoso.onmicrosoft.com'
            SavedPath = 'C:\somewhere\dddddddd-1111-2222-3333-444444444444\x.json'
            Organization = @{ id = 'dddddddd-1111-2222-3333-444444444444'; displayName = 'Contoso Ltd'; verifiedDomains = @(@{ name = 'contoso.onmicrosoft.com'; isDefault = $true }, @{ name = 'contoso.com' }) }
            Policies = @(
                @{ id = $script:policyId; displayName = 'Contoso block policy'; conditions = @{ users = @{ excludeUsers = @($script:adminId) }; applications = @{ includeApplications = @($script:intuneAppId) }; locations = @{ excludeLocations = @($script:locationId) } } }
                @{ id = 'eeeeeeee-1111-2222-3333-444444444444'; displayName = 'Only Allow Access from USA'; conditions = @{} }
                @{ id = 'ffffffff-1111-2222-3333-444444444444'; displayName = 'Microsoft-managed: Block legacy authentication'; templateId = '4200930c-0da2-4e33-ca01-000000000009'; conditions = @{} }
            )
            NamedLocations = @(
                @{ id = $script:locationId; displayName = 'US Region'; '@odata.type' = '#microsoft.graph.countryNamedLocation'; countriesAndRegions = @('US') }
                @{ id = '11111111-aaaa-2222-3333-444444444444'; displayName = 'Contoso HQ'; '@odata.type' = '#microsoft.graph.ipNamedLocation'; ipRanges = @(@{ cidrAddress = '203.0.113.77/32' }, @{ cidrAddress = '2600:1234::/48' }) }
            )
            Groups = @(
                @{ id = '22222222-aaaa-2222-3333-444444444444'; displayName = 'Group-EnableO365MFA' }
                @{ id = '33333333-aaaa-2222-3333-444444444444'; displayName = 'Group-EnableO365MFA_azure' }
                @{ id = '44444444-aaaa-2222-3333-444444444444'; displayName = 'Contoso Finance' }
            )
            ReferencedUsers = @([pscustomobject]@{ Id = $script:adminId; Status = 'Found'; DisplayName = 'admin'; UserPrincipalName = "admin$($at)contoso.com"; ExcludedBy = @('Contoso block policy'); IncludedBy = @() })
            BreakGlassCandidates = @(@{ id = '55555555-aaaa-2222-3333-444444444444'; displayName = 'Break Glass 01'; userPrincipalName = "bg01$($at)contoso.onmicrosoft.com" })
            RoleTemplates = @(@{ id = $script:globalAdminTemplate; displayName = 'Global Administrator' })
            Notes = "Contact jane.doe$($at)contoso.com"
            Annotated = @{ 'authenticationStrength@odata.context' = 'https://graph.microsoft.com/v1.0/$metadata#x' }
        }
    }
    $script:result = ConvertTo-NSPConditionalAccessSanitizedInventory -Inventory (Get-TestInventory)
    $script:text = ConvertTo-Json -InputObject $script:result -Depth 32
}

Describe 'ConvertTo-NSPConditionalAccessSanitizedInventory' {
    It 'removes every tenant identifier' {
        foreach ($needle in 'contoso', 'Contoso', 'jane.doe', 'dddddddd-', 'aaaaaaaa-', 'bbbbbbbb-', 'cccccccc-', '203.0.113.77', '2600:1234', 'somewhere') {
            $script:text | Should -Not -Match ([regex]::Escape($needle)) -Because "$needle must not survive"
        }
        $script:result.TenantDomain | Should -Be 'fixture.onmicrosoft.com'
        $script:result.Organization.displayName | Should -Be 'Fixture Tenant'
        $script:result.SavedPath | Should -BeNullOrEmpty
    }

    It 'keeps references consistent after replacement' {
        $policy = $script:result.Policies[0]
        $user = $script:result.ReferencedUsers[0]
        $policy.conditions.users.excludeUsers[0] | Should -Be $user.Id
        $user.ExcludedBy | Should -Be @($policy.displayName)
        $policy.conditions.locations.excludeLocations[0] | Should -Be $script:result.NamedLocations[0].id
        $user.UserPrincipalName | Should -Be "$($user.DisplayName)@fixture"
    }

    It 'keeps global Microsoft constants and standard names' {
        $script:result.RoleTemplates[0].id | Should -Be $script:globalAdminTemplate
        $script:result.Policies[0].conditions.applications.includeApplications[0] | Should -Be $script:intuneAppId
        $script:result.Policies[2].templateId | Should -Be '4200930c-0da2-4e33-ca01-000000000009'
        @($script:result.Policies | ForEach-Object displayName) | Should -Be @('policy-001', 'Only Allow Access from USA', 'Microsoft-managed: Block legacy authentication')
        @($script:result.Groups | ForEach-Object displayName) | Should -Be @('Group-EnableO365MFA', 'Group-EnableO365MFA_azure', 'group-001')
        $script:result.NamedLocations[0].displayName | Should -Be 'US Region'
    }

    It 'keeps the breakglass hint and replaces IP ranges with documentation ranges' {
        $script:result.BreakGlassCandidates[0].displayName | Should -BeLike 'breakglass-*'
        @($script:result.NamedLocations[1].ipRanges | ForEach-Object cidrAddress) | Should -Be @('192.0.2.1/32', '2001:db8::2/48')
    }

    It 'does not mistake a replaced short name for a leak inside a longer kept value' {
        $script:result.RoleTemplates[0].displayName | Should -Be 'Global Administrator' -Because "user 'admin' was replaced; 'Administrator' is not a leak"
    }

    It 'sanitizes a tenant profile in the same pass, so its IDs and labels still match the inventory' {
        $tenantProfile = [pscustomobject]@{
            TenantId = 'dddddddd-1111-2222-3333-444444444444'
            TenantDomain = 'contoso.onmicrosoft.com'
            ClientId = '99999999-aaaa-2222-3333-444444444444'
            BreakGlass = [pscustomobject]@{ Ids = @('55555555-aaaa-2222-3333-444444444444'); Labels = @("bg01$($at)contoso.onmicrosoft.com") }
            ServiceAccounts = [pscustomobject]@{ Ids = @($script:adminId); Labels = @("admin$($at)contoso.com") }
            Groups = [pscustomobject]@{ EnableMFA = [pscustomobject]@{ Ids = @('22222222-aaaa-2222-3333-444444444444', '44444444-aaaa-2222-3333-444444444444'); Labels = @('Group-EnableO365MFA', 'Contoso Finance') } }
            NamedLocations = [pscustomobject]@{ Countries = [pscustomobject]@{ US = $script:locationId } }
        }
        $both = ConvertTo-NSPConditionalAccessSanitizedInventory -Inventory (Get-TestInventory) -TenantProfile $tenantProfile
        $inventory = $both.Inventory
        $sanitizedProfile = $both.TenantProfile

        $sanitizedProfile.TenantId | Should -Be $inventory.TenantId
        $sanitizedProfile.BreakGlass.Ids[0] | Should -Be $inventory.BreakGlassCandidates[0].id
        $sanitizedProfile.BreakGlass.Labels[0] | Should -Be $inventory.BreakGlassCandidates[0].userPrincipalName
        $sanitizedProfile.ServiceAccounts.Labels[0] | Should -Be $inventory.ReferencedUsers[0].UserPrincipalName
        $sanitizedProfile.Groups.EnableMFA.Labels | Should -Be @('Group-EnableO365MFA', $inventory.Groups[2].displayName)
        $sanitizedProfile.NamedLocations.Countries.US | Should -Be $inventory.NamedLocations[0].id
        $sanitizedProfile.ClientId | Should -Match '^00000000-0000-4000-8000-'
        (ConvertTo-Json -InputObject $both -Depth 32) | Should -Not -Match 'contoso'
    }

    It 'rewrites the labels of users and groups added to policies' {
        $tenantProfile = [pscustomobject]@{
            TenantId = 'dddddddd-1111-2222-3333-444444444444'
            BreakGlass = [pscustomobject]@{ Ids = @('55555555-aaaa-2222-3333-444444444444'); Labels = @("bg01$($at)contoso.onmicrosoft.com") }
            PolicyTargets = [pscustomobject]@{ 'NSP-BASE-GEO-01' = [pscustomobject]@{
                    ExcludeUsers = @([pscustomobject]@{ Id = $script:adminId; Label = "admin$($at)contoso.com" })
                    ExcludeGroups = @([pscustomobject]@{ Id = '44444444-aaaa-2222-3333-444444444444'; Label = 'Contoso Finance' }, [pscustomobject]@{ Id = '77777777-aaaa-2222-3333-444444444444'; Label = 'Contoso Board' })
                } }
        }
        $both = ConvertTo-NSPConditionalAccessSanitizedInventory -Inventory (Get-TestInventory) -TenantProfile $tenantProfile
        $targets = $both.TenantProfile.PolicyTargets.'NSP-BASE-GEO-01'
        $targets.ExcludeUsers[0].Label | Should -Be $both.Inventory.ReferencedUsers[0].UserPrincipalName
        $targets.ExcludeGroups[0].Label | Should -Be $both.Inventory.Groups[2].displayName
        $targets.ExcludeGroups[1].Label | Should -Match '^group-\d{3}$'
        (ConvertTo-Json -InputObject $both -Depth 32) | Should -Not -Match 'contoso'
    }

    It 'leaves Graph annotation keys alone' {
        $script:result.Annotated.PSObject.Properties.Name | Should -Be @('authenticationStrength@odata.context')
    }

    It 'passes the repository client-data gate' {
        $gate = '(?i)\\\\[a-z0-9._-]+\\[a-z0-9$._-]+|[a-z0-9._%+-]+@(?!odata\.)[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}'
        $script:text | Should -Not -Match $gate
    }
}
