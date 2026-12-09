# Coverage: users in no coverage group, found on the cloud and AD sides, planned per user behind
# size rails, and added to MFACatchAll by the executor. Synthetic hybrid tenant; AD is replaced.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph }
    $script:tenantId = '00000000-0000-4000-8000-00000000c0de'

    function Get-TestProfilePath {
        param([string]$Root, [switch]$NoCloudCatchAll)
        $catchAll = if ($NoCloudCatchAll) { @('g-catch') } else { @('g-catch', 'g-catch-az') }
        $tenantProfile = [ordered]@{
            SchemaVersion = 1; TenantId = $script:tenantId; TenantDomain = 'contoso.example'; Hybrid = $true
            BreakGlass = @{ Ids = @('u-bg'); Labels = @('Breakglass') }
            ServiceAccounts = @{ Ids = @('u-svc'); Labels = @('Service') }
            Groups = [ordered]@{
                EnableMFA = @{ Ids = @('g-mfa'); Labels = @('Group-EnableO365MFA'); Missing = $false; DefaultName = 'Group-EnableO365MFA' }
                RestrictExternal = @{ Ids = @('g-res'); Labels = @('Group-RestrictExternalAccess'); Missing = $false; DefaultName = 'Group-RestrictExternalAccess' }
                MFACatchAll = @{ Ids = $catchAll; Labels = @('Group-MFACatchAll'); Missing = $false; DefaultName = 'Group-MFACatchAll' }
                ExternalRegistration = @{ Ids = @(); Labels = @(); Missing = $true; DefaultName = 'Group-EnableExternalRegistration' }
            }
            # A seven-user tenant: the percentage rail would hold every plan, so only the count rail applies here.
            Coverage = @{ MaxAddsPercent = 100 }
        }
        $path = Join-Path $Root "Config\Local\TenantProfiles\$($script:tenantId).json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
        $tenantProfile | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $path -Encoding UTF8
        $path
    }

    function Get-FakeDirectory {
        # Users and groups as Graph returns them, answering the handful of requests coverage makes.
        $state = @{
            Groups = @{
                'g-mfa' = @{ id = 'g-mfa'; displayName = 'Group-EnableO365MFA'; onPremisesSyncEnabled = $true; onPremisesSecurityIdentifier = 'S-1-5-21-1-1001'; onPremisesSamAccountName = 'Group-EnableO365MFA'; members = @('u-sync2') }
                'g-res' = @{ id = 'g-res'; displayName = 'Group-RestrictExternalAccess'; onPremisesSyncEnabled = $true; onPremisesSecurityIdentifier = 'S-1-5-21-1-1002'; onPremisesSamAccountName = 'Group-RestrictExternalAccess'; members = @('u-cloud2') }
                'g-catch' = @{ id = 'g-catch'; displayName = 'Group-MFACatchAll'; onPremisesSyncEnabled = $true; onPremisesSecurityIdentifier = 'S-1-5-21-1-1003'; onPremisesSamAccountName = 'Group-MFACatchAll'; members = @() }
                'g-catch-az' = @{ id = 'g-catch-az'; displayName = 'Group-MFACatchAll_azure'; onPremisesSyncEnabled = $null; members = @() }
                'g-roleadmins' = @{ id = 'g-roleadmins'; displayName = 'Group-HelpdeskAdmins'; onPremisesSyncEnabled = $null; members = @('u-admin2') }
            }
            Users = @(
                @{ id = 'u-bg'; userPrincipalName = 'breakglass@contoso.example'; displayName = 'Breakglass'; onPremisesSyncEnabled = $null; userType = 'Member'; accountEnabled = $true }
                @{ id = 'u-svc'; userPrincipalName = 'svc-scan@contoso.example'; displayName = 'Service'; onPremisesSyncEnabled = $null; userType = 'Member'; accountEnabled = $true }
                @{ id = 'u-cloud1'; userPrincipalName = 'cloud1@contoso.example'; displayName = 'Cloud One'; onPremisesSyncEnabled = $null; userType = 'Member'; accountEnabled = $true }
                @{ id = 'u-cloud2'; userPrincipalName = 'cloud2@contoso.example'; displayName = 'Cloud Two'; onPremisesSyncEnabled = $null; userType = 'Member'; accountEnabled = $true }
                @{ id = 'u-sync1'; userPrincipalName = 'jsmith@contoso.example'; displayName = 'J Smith'; onPremisesSyncEnabled = $true; onPremisesSamAccountName = 'jsmith'; userType = 'Member'; accountEnabled = $true }
                @{ id = 'u-sync2'; userPrincipalName = 'alice@contoso.example'; displayName = 'Alice'; onPremisesSyncEnabled = $true; onPremisesSamAccountName = 'alice'; userType = 'Member'; accountEnabled = $true }
                @{ id = 'u-syncacct'; userPrincipalName = 'Sync_DC01_abc@contoso.example'; displayName = 'On-Premises Directory Synchronization Service Account'; onPremisesSyncEnabled = $null; userType = 'Member'; accountEnabled = $true }
                @{ id = 'u-guest'; userPrincipalName = 'partner_ext#EXT#@contoso.example'; displayName = 'Partner'; onPremisesSyncEnabled = $null; userType = 'Guest'; accountEnabled = $true }
                @{ id = 'u-admin'; userPrincipalName = 'it-admin@contoso.example'; displayName = 'IT Admin'; onPremisesSyncEnabled = $null; userType = 'Member'; accountEnabled = $true }
                @{ id = 'u-admin2'; userPrincipalName = 'helpdesk-admin@contoso.example'; displayName = 'Helpdesk Admin'; onPremisesSyncEnabled = $null; userType = 'Member'; accountEnabled = $true }
            )
            Writes = [System.Collections.Generic.List[string]]::new()
            Mail = [System.Collections.Generic.List[object]]::new()
            FailMail = $false
            FailMembersOf = $null
            FailRoles = $false
            # Global Administrator: a cloud-only admin and a synced one (jsmith); Helpdesk Administrator through a role-assignable group.
            RoleAssignments = @{
                '62e90394-69f5-4237-9190-012177145e10' = @(
                    @{ principalId = 'u-admin'; directoryScopeId = '/'; principal = @{ '@odata.type' = '#microsoft.graph.user'; id = 'u-admin' } }
                    @{ principalId = 'u-sync1'; directoryScopeId = '/'; principal = @{ '@odata.type' = '#microsoft.graph.user'; id = 'u-sync1' } }
                    @{ principalId = 'u-cloud1'; directoryScopeId = '/administrativeUnits/au-1'; principal = @{ '@odata.type' = '#microsoft.graph.user'; id = 'u-cloud1' } }
                )
                '729827e3-9c14-49f7-bb1b-9608f156bbb8' = @(@{ principalId = 'g-roleadmins'; directoryScopeId = '/'; principal = @{ '@odata.type' = '#microsoft.graph.group'; id = 'g-roleadmins'; displayName = 'Group-HelpdeskAdmins' } })
            }
        }
        $responder = {
            param($Method, $Uri, $Body)
            $path = [uri]::UnescapeDataString($Uri) -replace '^v1\.0/', ''
            if ($Method -eq 'POST' -and $path -match '^groups/(?<g>[^/]+)/members/\$ref$') {
                $userId = ($Body['@odata.id'] -split '/')[-1]
                $state.Writes.Add("add $userId -> $($Matches.g)")
                if ($state.Groups[$Matches.g].members -contains $userId) { throw 'One or more added object references already exist for the following modified properties: members.' }
                $state.Groups[$Matches.g].members = @($state.Groups[$Matches.g].members) + $userId
                return $null
            }
            if ($Method -eq 'POST' -and $path -match '^users/(?<from>[^/]+)/sendMail$') {
                if ($state.FailMail) { throw 'ErrorAccessDenied: Access is denied.' }
                $state.Mail.Add(@{ From = $Matches.from; Message = $Body.message })
                return $null
            }
            if ($Method -eq 'DELETE' -and $path -match '^groups/(?<g>[^/]+)/members/(?<u>[^/]+)/\$ref$') {
                $state.Writes.Add("remove $($Matches.u) <- $($Matches.g)")
                $state.Groups[$Matches.g].members = @($state.Groups[$Matches.g].members | Where-Object { $_ -ne $Matches.u })
                return $null
            }
            if ($Method -eq 'POST' -and $path -match '^users/(?<u>[^/]+)/checkMemberGroups$') {
                return @{ value = @($Body.groupIds | Where-Object { $state.Groups[$_].members -contains $Matches.u }) }
            }
            if ($path -match "^roleManagement/directory/roleAssignments\?.*roleDefinitionId eq '(?<r>[^']+)'") {
                if ($state.FailRoles) { throw 'Authorization_RequestDenied: Insufficient privileges to complete the operation.' }
                return @{ value = @($state.RoleAssignments[$Matches.r] | Where-Object { $_ }) }
            }
            if ($path -match '^groups/(?<g>[^/?]+)/transitiveMembers/microsoft\.graph\.user') {
                if ($state.FailMembersOf -eq $Matches.g) { throw 'Request_ResourceNotFound' }
                return @{ value = @($state.Groups[$Matches.g].members | ForEach-Object { @{ id = $_ } }) }
            }
            if ($path -match '^groups/(?<g>[^/?]+)\?') { $group = $state.Groups[$Matches.g].Clone(); $group.Remove('members'); return $group }
            if ($path -match '^users/(?<u>[^/?]+)\?') {
                $user = @($state.Users | Where-Object { $_.id -eq $Matches.u })[0]
                if (-not $user) { throw 'Request_ResourceNotFound' }
                return $user
            }
            if ($path -match '^users\?') {
                $users = @($state.Users | Where-Object { $_.accountEnabled })
                if ($path -match "userType eq 'Member'") { $users = @($users | Where-Object { $_.userType -eq 'Member' }) }
                return @{ value = $users }
            }
            throw "Fake directory cannot handle $Method $path"
        }.GetNewClosure()
        Set-NSPGraphTransport -Name Fake -Responder $responder
        $state
    }

    function Get-AdData {
        # What Get-NSPConditionalAccessAdCoverageData returns for the synthetic domain.
        [pscustomobject]@{
            Users = @(
                [pscustomobject]@{ ObjectGuid = 'guid-jsmith'; SamAccountName = 'jsmith'; UserPrincipalName = 'jsmith@contoso.example'; DisplayName = 'J Smith' }
                [pscustomobject]@{ ObjectGuid = 'guid-alice'; SamAccountName = 'alice'; UserPrincipalName = 'alice@contoso.example'; DisplayName = 'Alice' }
                [pscustomobject]@{ ObjectGuid = 'guid-bob'; SamAccountName = 'bob'; UserPrincipalName = 'bob@contoso.example'; DisplayName = 'Bob' }
                [pscustomobject]@{ ObjectGuid = 'guid-kiosk'; SamAccountName = 'kiosk01'; UserPrincipalName = $null; DisplayName = 'Kiosk (not synced)' }
                [pscustomobject]@{ ObjectGuid = 'guid-msol'; SamAccountName = 'MSOL_0a1b2c'; UserPrincipalName = $null; DisplayName = 'Entra Connect' }
                [pscustomobject]@{ ObjectGuid = 'guid-svc'; SamAccountName = 'svc-scan'; UserPrincipalName = 'svc-scan@contoso.example'; DisplayName = 'Scanner' }
            )
            Groups = @{
                EnableMFA = [pscustomobject]@{ Identity = 'S-1-5-21-1-1001'; Name = 'Group-EnableO365MFA'; Members = @('guid-alice') }
                RestrictExternal = [pscustomobject]@{ Identity = 'S-1-5-21-1-1002'; Name = 'Group-RestrictExternalAccess'; Members = @() }
                MFACatchAll = [pscustomobject]@{ Identity = 'S-1-5-21-1-1003'; Name = 'Group-MFACatchAll'; Members = @() }
            }
            Exempt = @('guid-kiosk')
            Errors = @()
        }
    }
}

AfterAll { Set-NSPGraphTransport -Name MgGraphRequest }

Describe 'Get-NSPConditionalAccessCoverage' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        Mock Get-NSPConditionalAccessAdCoverageData { Get-AdData } -ModuleName NSP.M365.ConditionalAccess
        Mock Test-NSPConditionalAccessAdModule { $true } -ModuleName NSP.M365.ConditionalAccess
        $script:directory = Get-FakeDirectory
        $script:profilePath = Get-TestProfilePath (Join-Path $TestDrive ([guid]::NewGuid()))
    }

    It 'finds uncovered cloud-only users, skipping breakglass, service, sync accounts, and guests' {
        $cloud = (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud).Cloud
        $cloud.Evaluated | Should -BeTrue
        @($cloud.Uncovered | ForEach-Object UserPrincipalName) | Should -Be @('cloud1@contoso.example')
        @($cloud.SyncedUncovered | ForEach-Object SamAccountName) | Should -Be @('jsmith')
        $cloud.TargetGroup.Id | Should -Be 'g-catch-az'
        $cloud.OnPremTargetGroup.Identity | Should -Be 'S-1-5-21-1-1003'
        @($cloud.CoverageGroupIds) | Should -Be @('g-mfa', 'g-res', 'g-catch', 'g-catch-az')
    }

    It 'leaves cloud-only admins out (covered by their role, directly or through a group), but not synced ones or AU-scoped ones' {
        $cloud = (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud).Cloud
        @($cloud.Admins | ForEach-Object UserPrincipalName | Sort-Object) | Should -Be @('helpdesk-admin@contoso.example', 'it-admin@contoso.example')
        ($cloud.Admins | Where-Object Id -eq 'u-admin2').Roles | Should -Be @('HelpdeskAdministrator via Group-HelpdeskAdmins')
        @($cloud.Uncovered | ForEach-Object UserPrincipalName) | Should -Be @('cloud1@contoso.example') -Because 'an administrative-unit role is not one Conditional Access targets'
        @($cloud.SyncedUncovered | ForEach-Object SamAccountName) | Should -Be @('jsmith') -Because 'a synced admin is covered like any synced user'
    }

    It 'does not evaluate the cloud side when role assignments cannot be read' {
        $script:directory.FailRoles = $true
        $cloud = (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud).Cloud
        $cloud.Evaluated | Should -BeFalse
        $cloud.Errors | Should -Match 'Admin role holders could not be read'
        (New-NSPConditionalAccessCoveragePlan -Coverage (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud)).Items | ForEach-Object { $_.Action | Should -Be 'CoverageHeld' }
    }

    It 'includes guests only when the profile says so' {
        Set-NSPConditionalAccessCoverageSetting -TenantProfile $script:profilePath -IncludeGuests $true -Confirm:$false | Out-Null
        @((Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud).Cloud.Uncovered | ForEach-Object UserPrincipalName) |
            Should -Be @('cloud1@contoso.example', 'partner_ext#EXT#@contoso.example')
    }

    It 'treats an unreadable coverage group as an error, never as empty' {
        $script:directory.FailMembersOf = 'g-res'
        $cloud = (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud).Cloud
        $cloud.Evaluated | Should -BeFalse
        $cloud.Errors | Should -Match 'Group-RestrictExternalAccess'
    }

    It 'checks AD users against the on-premises groups by SID, honoring the exempt group and skipping sync and excluded accounts' {
        $ad = (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath).ActiveDirectory
        $ad.Evaluated | Should -BeTrue
        @($ad.Uncovered | ForEach-Object SamAccountName) | Should -Be @('jsmith', 'bob')
        $ad.SkippedSyncAccounts | Should -Be @('MSOL_0a1b2c')
        $ad.TargetGroup.Identity | Should -Be 'S-1-5-21-1-1003'
        Should -Invoke Get-NSPConditionalAccessAdCoverageData -ModuleName NSP.M365.ConditionalAccess -ParameterFilter {
            $CoverageGroups['EnableMFA'] -eq 'S-1-5-21-1-1001' -and $CoverageGroups['MFACatchAll'] -eq 'S-1-5-21-1-1003' -and $ExemptGroup -eq 'Group-MFAExempt'
        }
    }

    It 'runs the AD side without a Graph session, using the profile group names' {
        Mock Assert-NSPConditionalAccessSession { throw 'No Graph session.' } -ModuleName NSP.M365.ConditionalAccess
        $coverage = Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side ActiveDirectory
        $coverage.Cloud | Should -BeNullOrEmpty
        $coverage.ActiveDirectory.Evaluated | Should -BeTrue
        Should -Invoke Get-NSPConditionalAccessAdCoverageData -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $CoverageGroups['MFACatchAll'] -eq 'Group-MFACatchAll' }
    }

    It 'reports an AD side that cannot run instead of throwing' {
        Mock Get-NSPConditionalAccessAdCoverageData { throw 'The ActiveDirectory module is not available on this host.' } -ModuleName NSP.M365.ConditionalAccess
        $ad = (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath).ActiveDirectory
        $ad.Evaluated | Should -BeFalse
        $ad.Errors | Should -Match 'not available'
    }

    It 'falls back to the Entra view in a hybrid tenant when this host has no ActiveDirectory module (seen live)' {
        # Live: the dashboard ran both sides on a tech PC without RSAT, so the AD side failed and
        # held the whole plan, cloud users included.
        Mock Test-NSPConditionalAccessAdModule { $false } -ModuleName NSP.M365.ConditionalAccess
        Mock Get-NSPConditionalAccessAdCoverageData { throw 'The ActiveDirectory module is not available on this host.' } -ModuleName NSP.M365.ConditionalAccess
        $coverage = Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath
        @($coverage.Sides) | Should -Be @('Cloud')
        $coverage.ActiveDirectory | Should -BeNullOrEmpty
        ($coverage.Notes -join ' ') | Should -Match 'not synced to Entra were not checked'
        Should -Invoke Get-NSPConditionalAccessAdCoverageData -Times 0 -ModuleName NSP.M365.ConditionalAccess
        $plan = New-NSPConditionalAccessCoveragePlan -Coverage $coverage
        @($plan.Held).Count | Should -Be 0
        @($plan.Items | ForEach-Object { "$($_.ItemId)=$($_.Action)/$($_.Decision)" }) | Should -Be @(
            'cloud:cloud1@contoso.example=AddCloudMember/Pending', 'onprem:jsmith=AddOnPremMember/Pending')
        ($plan.Notes -join ' ') | Should -Match 'domain controller'
    }

    It 'still runs a side that was asked for explicitly' {
        Mock Test-NSPConditionalAccessAdModule { $false } -ModuleName NSP.M365.ConditionalAccess
        $coverage = Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud, ActiveDirectory
        @($coverage.Sides) | Should -Be @('Cloud', 'ActiveDirectory')
        @($coverage.Notes).Count | Should -Be 0
    }
}

Describe 'New-NSPConditionalAccessCoveragePlan' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        Mock Get-NSPConditionalAccessAdCoverageData { Get-AdData } -ModuleName NSP.M365.ConditionalAccess
        Mock Test-NSPConditionalAccessAdModule { $true } -ModuleName NSP.M365.ConditionalAccess
        $script:directory = Get-FakeDirectory
        $script:root = Join-Path $TestDrive ([guid]::NewGuid())
        $script:profilePath = Get-TestProfilePath $script:root
    }

    It 'shows held items as held, with the user and never a blank group name (seen live)' {
        $path = Get-TestProfilePath (Join-Path $TestDrive ([guid]::NewGuid())) -NoCloudCatchAll
        $plan = New-NSPConditionalAccessCoveragePlan -Coverage (Get-NSPConditionalAccessCoverage -TenantProfile $path -Side Cloud)
        @($plan.Held).Count | Should -BeGreaterThan 0
        $cloud1 = @($plan.Items | Where-Object ItemId -eq 'cloud:cloud1@contoso.example')[0]
        $cloud1.Action | Should -Be 'CoverageHeld'
        $cloud1.Reason | Should -Match '^Held, not added: cloud1@contoso\.example'
        $cloud1.DisplayName | Should -Match 'no cloud-only MFACatchAll group'
        foreach ($item in $plan.Items) { "$($item.DisplayName) $($item.Reason)" | Should -Not -Match '-> \s*$|Adding to :' }
    }

    It 'proposes one pending add per user: cloud-only to the _azure group, AD users on-premises' {
        $plan = New-NSPConditionalAccessCoveragePlan -Coverage (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath)
        $plan.PlanKind | Should -Be 'Coverage'
        @($plan.Items | ForEach-Object { "$($_.ItemId)=$($_.Action)/$($_.Decision)" }) | Should -Be @(
            'cloud:cloud1@contoso.example=AddCloudMember/Pending', 'onprem:jsmith=AddOnPremMember/Pending', 'onprem:bob=AddOnPremMember/Pending')
        $plan.Items[1].DesiredBody.groupIdentity | Should -Be 'S-1-5-21-1-1003'
    }

    It 'targets EnableMFA for a bulk add, listing cloud-only users it cannot take instead of holding everyone' {
        $coverage = Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -TargetSlot EnableMFA
        $coverage.TargetSlot | Should -Be 'EnableMFA'
        $coverage.ActiveDirectory.TargetGroup.Name | Should -Be 'Group-EnableO365MFA'
        $coverage.Cloud.TargetProblem | Should -Match 'EnableMFA slot has no cloud-only group'
        $plan = New-NSPConditionalAccessCoveragePlan -Coverage $coverage
        $plan.TargetSlot | Should -Be 'EnableMFA'
        @($plan.Held).Count | Should -Be 0
        @($plan.Items | ForEach-Object { "$($_.ItemId)=$($_.Action)/$($_.Decision)" }) | Should -Be @(
            'cloud:cloud1@contoso.example=CoverageSkipped/NotActionable', 'onprem:jsmith=AddOnPremMember/Pending', 'onprem:bob=AddOnPremMember/Pending')
        $jsmith = @($plan.Items | Where-Object ItemId -eq 'onprem:jsmith')[0]
        $jsmith.DesiredBody.groupIdentity | Should -Be 'S-1-5-21-1-1001'
        $jsmith.DesiredBody.userPrincipalName | Should -Be 'jsmith@contoso.example'
        $jsmith.Reason | Should -Match 'MFA when signing in away from the office'
    }

    It 'treats members of a bound exempt group as covered, and can bulk-add to it' {
        $tenantProfile = Get-Content $script:profilePath -Raw | ConvertFrom-Json
        $tenantProfile.Groups | Add-Member -NotePropertyName MFAExempt -NotePropertyValue ([pscustomobject]@{ Ids = @('g-exempt-az'); Labels = @('Group-MFAExempt'); Missing = $false; DefaultName = 'Group-MFAExempt' })
        $tenantProfile | ConvertTo-Json -Depth 10 | Set-Content $script:profilePath
        $script:directory.Groups['g-exempt-az'] = @{ id = 'g-exempt-az'; displayName = 'Group-MFAExempt'; onPremisesSyncEnabled = $null; members = @('u-cloud1') }

        $coverage = Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud
        @($coverage.Cloud.Uncovered | ForEach-Object { $_.Id }) | Should -Not -Contain 'u-cloud1' -Because 'an exempt user is left alone'
        @($coverage.Cloud.CoverageGroupIds) | Should -Contain 'g-exempt-az'

        $script:directory.Groups['g-exempt-az'].members = @()
        $coverage = Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud -TargetSlot MFAExempt
        $coverage.Cloud.TargetGroup.DisplayName | Should -Be 'Group-MFAExempt'
        $plan = New-NSPConditionalAccessCoveragePlan -Coverage $coverage -AllowLargeChange
        $cloud1 = @($plan.Items | Where-Object ItemId -eq 'cloud:cloud1@contoso.example')[0]
        $cloud1.Action | Should -Be 'AddCloudMember'
        $cloud1.Reason | Should -Match 'No MFA policy applies to them'
    }

    It 'covers synced users from the cloud view when the AD side was not run' {
        $plan = New-NSPConditionalAccessCoveragePlan -Coverage (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud)
        $onPrem = @($plan.Items | Where-Object Action -eq 'AddOnPremMember')
        @($onPrem | ForEach-Object ItemId) | Should -Be @('onprem:jsmith')
        $onPrem[0].DesiredBody.groupIdentity | Should -Be 'S-1-5-21-1-1003'
    }

    It 'holds every item when adds exceed the size rail, unless -AllowLargeChange' {
        Set-NSPConditionalAccessCoverageSetting -TenantProfile $script:profilePath -MaxAdds 2 -Confirm:$false | Out-Null
        $coverage = Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath
        $held = New-NSPConditionalAccessCoveragePlan -Coverage $coverage
        @($held.Items | Where-Object Decision -eq 'Pending').Count | Should -Be 0
        @($held.Items | ForEach-Object Action | Sort-Object -Unique) | Should -Be @('CoverageHeld')
        $held.Held | Should -Match 'over the rail'
        (Get-NSPConditionalAccessPlanSummary -Plan $held)[0].Notes | Should -Match 'over the rail'
        @((New-NSPConditionalAccessCoveragePlan -Coverage $coverage -AllowLargeChange).Items | Where-Object Decision -eq 'Pending').Count | Should -Be 3
    }

    It 'holds everything when a side could not be evaluated, even with -AllowLargeChange' {
        $script:directory.FailMembersOf = 'g-mfa'
        $plan = New-NSPConditionalAccessCoveragePlan -Coverage (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath) -AllowLargeChange
        @($plan.Items | Where-Object Decision -eq 'Pending').Count | Should -Be 0
        $plan.Held | Should -Match 'Cloud side could not be evaluated'
    }

    It 'holds cloud adds when MFACatchAll has no cloud-only group' {
        $path = Get-TestProfilePath (Join-Path $TestDrive ([guid]::NewGuid())) -NoCloudCatchAll
        $plan = New-NSPConditionalAccessCoveragePlan -Coverage (Get-NSPConditionalAccessCoverage -TenantProfile $path -Side Cloud)
        $plan.Held | Should -Match '_azure companion'
    }
}

Describe 'Running a coverage plan' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        Mock Get-NSPConditionalAccessAdCoverageData { Get-AdData } -ModuleName NSP.M365.ConditionalAccess
        Mock Test-NSPConditionalAccessAdModule { $false } -ModuleName NSP.M365.ConditionalAccess
        $script:directory = Get-FakeDirectory
        $script:root = Join-Path $TestDrive ([guid]::NewGuid())
        $script:profilePath = Get-TestProfilePath $script:root
        function Get-ApprovedCoverageRun {
            $plan = New-NSPConditionalAccessCoveragePlan -Coverage (Get-NSPConditionalAccessCoverage -TenantProfile $script:profilePath -Side Cloud, ActiveDirectory -ConfigRoot $script:root) -Save -ConfigRoot $script:root
            Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'cloud:*', 'onprem:*' -Decision Approve -Confirm:$false | Out-Null
            New-NSPConditionalAccessDeploymentRun -Plan $plan.Path -TenantProfile $script:profilePath -ConfigRoot $script:root
        }
    }

    It 'adds cloud users through Graph and collects on-premises adds in one script when AD is not on this host' {
        $run = Get-ApprovedCoverageRun
        $summary = @(Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $script:root)
        @($summary | ForEach-Object { "$($_.ItemId)=$($_.Result)" }) | Should -Be @(
            'cloud:cloud1@contoso.example=Succeeded', 'onprem:jsmith=OperatorActionRequired', 'onprem:bob=OperatorActionRequired')
        @($script:directory.Writes) | Should -Be @('add u-cloud1 -> g-catch-az')
        $script = Get-ChildItem -Path (Split-Path -Parent $run.Path) -Recurse -Filter 'Add-*-Members.ps1'
        @(Get-Content $script.FullName | Where-Object { $_ -like 'Add-ADGroupMember*' }) | Should -Be @(
            "Add-ADGroupMember -Identity 'S-1-5-21-1-1003' -Members 'guid-jsmith'   # jsmith",
            "Add-ADGroupMember -Identity 'S-1-5-21-1-1003' -Members 'guid-bob'   # bob")
    }

    It 'adds on-premises users directly when this host has the ActiveDirectory module' {
        Mock Test-NSPConditionalAccessAdModule { $true } -ModuleName NSP.M365.ConditionalAccess
        Mock Add-NSPConditionalAccessAdGroupMember { 'Added' } -ModuleName NSP.M365.ConditionalAccess
        $run = Get-ApprovedCoverageRun
        $summary = @(Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $script:root)
        @($summary | Where-Object Result -ne 'Succeeded').Count | Should -Be 0
        Should -Invoke Add-NSPConditionalAccessAdGroupMember -Times 2 -Exactly -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $GroupIdentity -eq 'S-1-5-21-1-1003' }
    }

    It 'undoes only the adds this run made: cloud through Graph, on-premises through a script' {
        $script:directory.Groups['g-catch-az'].members = @()
        $run = Get-ApprovedCoverageRun
        Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $script:root | Out-Null
        $undo = New-NSPConditionalAccessUndoPlan -Run $run.Path -Save -ConfigRoot $script:root
        @($undo.Items | ForEach-Object { "$($_.ItemId)=$($_.Action)" }) | Should -Be @(
            'undo:onprem:bob=NotUndoable', 'undo:onprem:jsmith=NotUndoable', 'undo:cloud:cloud1@contoso.example=UndoAddMember')
        Set-NSPConditionalAccessPlanDecision -Plan $undo.Path -ItemId 'undo:*' -Decision Approve -Confirm:$false | Out-Null
        $undoRun = New-NSPConditionalAccessDeploymentRun -Plan $undo.Path -TenantProfile $script:profilePath -ConfigRoot $script:root
        Invoke-NSPConditionalAccessDeploymentRun -Run $undoRun.Path -Execute -Confirm:$false -ConfigRoot $script:root | Out-Null
        @($script:directory.Writes)[-1] | Should -Be 'remove u-cloud1 <- g-catch-az'
        $script:directory.Groups['g-catch-az'].members | Should -Not -Contain 'u-cloud1'
    }

    It 'skips a user who was disabled or covered after the plan was made' {
        $run = Get-ApprovedCoverageRun
        ($script:directory.Users | Where-Object id -eq 'u-cloud1').accountEnabled = $false
        @(Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $script:root)[0].Result | Should -Be 'Skipped'
        $script:directory.Writes.Count | Should -Be 0

        ($script:directory.Users | Where-Object id -eq 'u-cloud1').accountEnabled = $true
        $run = Get-ApprovedCoverageRun
        $script:directory.Groups['g-res'].members = @('u-cloud2', 'u-cloud1')
        @(Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $script:root)[0].Result | Should -Be 'Skipped'
    }
}

Describe 'Scheduled coverage' {
    BeforeEach {
        Mock Get-NSPConditionalAccessAdCoverageData { Get-AdData } -ModuleName NSP.M365.ConditionalAccess
        Mock Test-NSPConditionalAccessAdModule { $false } -ModuleName NSP.M365.ConditionalAccess
        Mock Connect-NSPGraphAppOnly { } -ModuleName NSP.M365.ConditionalAccess
        Mock Connect-NSPGraph { [pscustomobject]@{ AuthType = 'AppOnly'; ClientId = 'coverage-client'; TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        Mock Register-NSPConditionalAccessScheduledTask { } -ModuleName NSP.M365.ConditionalAccess
        $script:directory = Get-FakeDirectory
        $script:root = Join-Path $TestDrive ([guid]::NewGuid())
        $script:profilePath = Get-TestProfilePath $script:root
        function Write-TestCoverageAppRecord {
            param([int]$CertificateDays = 300)
            $path = Join-Path $script:root "Config\Local\AppRegistrations\Coverage\$($script:tenantId).json"
            New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
            @{ TenantId = $script:tenantId; ClientId = 'coverage-client'; CertificateThumbprint = 'ABC123'; CertificateNotAfter = (Get-Date).AddDays($CertificateDays).ToUniversalTime().ToString('o') } |
                ConvertTo-Json | Set-Content -LiteralPath $path -Encoding UTF8
        }
        function Invoke-Job { Invoke-NSPConditionalAccessCoverageJob -TenantProfile $script:profilePath -ConfigRoot $script:root }
    }

    It 'does nothing until the tenant opts in, and still writes a report' {
        $report = Invoke-Job
        $report.Status | Should -Be 'Disabled'
        Test-Path $report.Path | Should -BeTrue
        Should -Invoke Connect-NSPGraphAppOnly -Times 0 -ModuleName NSP.M365.ConditionalAccess
        $script:directory.Writes.Count | Should -Be 0
    }

    It 'installs only when the coverage app is registered, plan-only unless -Execute, and never above MaxAdds' {
        (Install-NSPConditionalAccessCoverageTask -TenantProfile $script:profilePath -ConfigRoot $script:root).Status | Should -Be 'NotReady'
        Write-TestCoverageAppRecord
        $plan = Install-NSPConditionalAccessCoverageTask -TenantProfile $script:profilePath -ConfigRoot $script:root
        $plan.Status | Should -Be 'PlanOnly'
        $plan.Command | Should -Match 'Invoke-NSPConditionalAccessCoverageJob'
        $plan.Command | Should -Match ([regex]::Escape("-ConfigRoot '$($script:root -replace "'", "''")'"))
        $plan.Notes | Should -Match 'no ActiveDirectory module'
        Should -Invoke Register-NSPConditionalAccessScheduledTask -Times 0 -ModuleName NSP.M365.ConditionalAccess
        { Install-NSPConditionalAccessCoverageTask -TenantProfile $script:profilePath -ConfigRoot $script:root -MaxAdds 500 } | Should -Throw '*cannot exceed*'

        (Install-NSPConditionalAccessCoverageTask -TenantProfile $script:profilePath -ConfigRoot $script:root -Execute -Confirm:$false).Status | Should -Be 'Installed'
        Should -Invoke Register-NSPConditionalAccessScheduledTask -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $RunAs -eq 'SYSTEM' -and $Arguments -match 'Invoke-NSPConditionalAccessCoverageJob' }
        $scheduled = (Get-Content $script:profilePath -Raw | ConvertFrom-Json).Coverage.Scheduled
        $scheduled.Enabled | Should -BeTrue
        $scheduled.MaxAdds | Should -Be 10
    }

    It 'runs unattended: adds within the cap as the coverage app, and records who approved' {
        Write-TestCoverageAppRecord
        Install-NSPConditionalAccessCoverageTask -TenantProfile $script:profilePath -ConfigRoot $script:root -Execute -Confirm:$false | Out-Null
        $report = Invoke-Job
        $report.Status | Should -Be 'OperatorActionRequired'
        @($script:directory.Writes) | Should -Be @('add u-cloud1 -> g-catch-az')
        @($report.Results | ForEach-Object { "$($_.ItemId)=$($_.Result)" }) | Should -Be @(
            'cloud:cloud1@contoso.example=Succeeded', 'onprem:jsmith=OperatorActionRequired', 'onprem:bob=OperatorActionRequired')
        Should -Invoke Connect-NSPGraphAppOnly -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $ClientId -eq 'coverage-client' -and $CertificateThumbprint -eq 'ABC123' }
        (Get-Content $report.PlanPath -Raw | ConvertFrom-Json).Items[0].DecisionRecord.Note | Should -Match 'scheduled coverage job'
        InModuleScope NSP.M365.ConditionalAccess { $script:UnattendedCoverage } | Should -BeNullOrEmpty
    }

    It 'holds everything above the scheduled cap, and stops when switched off' {
        Write-TestCoverageAppRecord
        Install-NSPConditionalAccessCoverageTask -TenantProfile $script:profilePath -ConfigRoot $script:root -MaxAdds 2 -Execute -Confirm:$false | Out-Null
        $report = Invoke-Job
        $report.Status | Should -Be 'Held'
        $report.Messages | Should -Match 'over the rail \(2 adds'
        $script:directory.Writes.Count | Should -Be 0

        Set-NSPConditionalAccessCoverageSetting -TenantProfile $script:profilePath -ScheduledEnabled $false -Confirm:$false | Out-Null
        (Invoke-Job).Status | Should -Be 'Disabled'
    }

    It 'fails without writing when the session is not the coverage app, and warns before the certificate expires' {
        Write-TestCoverageAppRecord -CertificateDays 10
        Install-NSPConditionalAccessCoverageTask -TenantProfile $script:profilePath -ConfigRoot $script:root -Execute -Confirm:$false | Out-Null
        Mock Connect-NSPGraph { [pscustomobject]@{ AuthType = 'Delegated'; ClientId = 'someone-else'; TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $report = Invoke-Job
        $report.Status | Should -Be 'Failed'
        $report.Messages | Should -Match 'not the coverage app'
        $report.Warnings | Should -Match 'certificate expires'
        $script:directory.Writes.Count | Should -Be 0
    }

    It 'e-mails the report per MailWhen, and turns a failed send into a warning' {
        Write-TestCoverageAppRecord
        Install-NSPConditionalAccessCoverageTask -TenantProfile $script:profilePath -ConfigRoot $script:root -Side Cloud -Execute -Confirm:$false | Out-Null
        Set-NSPConditionalAccessCoverageSetting -TenantProfile $script:profilePath -MailFrom 'alerts@contoso.example' -MailTo 'it@contoso.example' -Confirm:$false | Out-Null
        $script:directory.Groups['g-mfa'].members = @('u-sync2', 'u-sync1')   # only the cloud-only add is left
        $report = Invoke-Job
        $report.Status | Should -Be 'Completed'
        $report.Mailed | Should -BeFalse -Because 'Problems is the default and this run had none'
        $script:directory.Mail.Count | Should -Be 0

        Set-NSPConditionalAccessCoverageSetting -TenantProfile $script:profilePath -MailWhen Always -Confirm:$false | Out-Null
        (Invoke-Job).Mailed | Should -BeTrue
        $script:directory.Mail[0].From | Should -Be 'alerts@contoso.example'
        $script:directory.Mail[0].Message.subject | Should -Match 'Conditional Access coverage: NothingToDo'

        $script:directory.FailMail = $true
        $failed = Invoke-Job
        $failed.Status | Should -Be 'NothingToDo'
        $failed.Warnings | Should -Match 'could not be e-mailed'
        (Get-Content $failed.Path -Raw | ConvertFrom-Json).Warnings | Should -Match 'could not be e-mailed'
    }

    It 'mails a held run under the default, listing why' {
        Write-TestCoverageAppRecord
        Install-NSPConditionalAccessCoverageTask -TenantProfile $script:profilePath -ConfigRoot $script:root -MaxAdds 2 -Execute -Confirm:$false | Out-Null
        Set-NSPConditionalAccessCoverageSetting -TenantProfile $script:profilePath -MailFrom 'alerts@contoso.example' -MailTo 'it@contoso.example', 'boss@contoso.example' -Confirm:$false | Out-Null
        (Invoke-Job).Status | Should -Be 'Held'
        $message = $script:directory.Mail[0].Message
        @($message.toRecipients | ForEach-Object { $_.emailAddress.address }) | Should -Be @('it@contoso.example', 'boss@contoso.example')
        $message.body.content | Should -Match 'over the rail'
    }

    It 'prints scoped Exchange commands instead of granting tenant-wide Mail.Send' {
        Write-TestCoverageAppRecord
        $setup = Get-NSPConditionalAccessCoverageMailSetup -TenantProfile $script:profilePath -From 'alerts@contoso.example' -ConfigRoot $script:root
        ($setup.Commands -join ' ') | Should -Match "New-ManagementRoleAssignment -App 'coverage-client' -Role 'Application Mail.Send' -CustomResourceScope"
        ($setup.Commands -join ' ') | Should -Match "PrimarySmtpAddress -eq 'alerts@contoso.example'"
        InModuleScope NSP.M365.ConditionalAccess { Get-NSPConditionalAccessGraphScopes -Purpose Coverage } | Should -Not -Contain 'Mail.Send'
    }

    It 'refuses to run anything but coverage items in an unattended session' {
        $journal = Join-Path $script:root 'run.json'
        @{ RunId = 'r1'; TenantId = $script:tenantId; Path = $null; Items = @(@{ ItemId = 'NSP-BASE-GEO-01'; Kind = 'Policy'; Result = 'Pending'; Stages = @() }) } | ConvertTo-Json -Depth 5 | Set-Content $journal
        InModuleScope NSP.M365.ConditionalAccess { $script:UnattendedCoverage = @{ ClientId = 'coverage-client'; TenantId = 'x' } }
        try {
            { Invoke-NSPConditionalAccessDeploymentRun -Run $journal -Execute -Confirm:$false } | Should -Throw '*coverage items only*'
        } finally {
            InModuleScope NSP.M365.ConditionalAccess { $script:UnattendedCoverage = $null }
        }
    }
}
