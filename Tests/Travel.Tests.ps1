# TravelMFA: travel entries in the tenant profile, generated policies, and the ordering that keeps
# every traveler under a country restriction, from creation through retirement. Runs against the
# dev tenant after its first live run (hybrid, home country bound, no travel yet).

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:tenantId = (Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json).TenantId
    . (Join-Path $PSScriptRoot 'Support\Get-AppliedDevTenant.ps1')
    function Get-TravelProfile { param($Tenant) Get-Content $Tenant.ProfilePath -Raw | ConvertFrom-Json }
    function Get-GeoExcludedGroup {
        param($Tenant)
        @($Tenant.Fake.Policies[(Get-OwnedId $Tenant 'NSP-BASE-GEO-01')].conditions.users.excludeGroups | Where-Object { $_ })
    }
}

AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
}

Describe 'Travel entries in the tenant profile' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $script:profilePath = Join-Path $root 'profile.json'
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $script:profilePath
        $script:homeIso = (Get-Content $script:profilePath -Raw | ConvertFrom-Json).HomeCountry
    }

    It 'adds a country allowance and a numbered trip, and never reuses trip numbers' {
        (Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -Country 'fr' -Confirm:$false).PolicyId | Should -Be 'NSP-TRAVEL-FR-01'
        $trip = Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -TripName 'Sales Tokyo' -Country 'FR', 'JP', $script:homeIso -EndDate (Get-Date).AddDays(10) -Confirm:$false
        $trip.Key | Should -Be 'TRIP-01'
        $trip.Countries | Should -Be @('FR', 'JP')
        $trip.DefaultName | Should -Be 'Group-Travel-Trip-01'
        Remove-NSPConditionalAccessTravel -TenantProfile $script:profilePath -Key 'TRIP-01' -Confirm:$false | Out-Null
        (Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -TripName 'Again' -Country 'DE' -EndDate (Get-Date).AddDays(3) -Confirm:$false).Key | Should -Be 'TRIP-02'
        @(Get-NSPConditionalAccessTravel -TenantProfile $script:profilePath | ForEach-Object { "$($_.Key)=$($_.Status)" }) | Should -Be @('FR=Active', 'TRIP-01=RetireRequested', 'TRIP-02=Active')
    }

    It 'refuses the home country, a duplicate country, and a trip that already ended' {
        { Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -Country $script:homeIso -Confirm:$false } | Should -Throw '*home country*'
        Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -Country 'FR' -Confirm:$false | Out-Null
        { Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -Country 'FR' -Confirm:$false } | Should -Throw '*already exists*'
        { Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -TripName 'Late' -Country 'JP' -EndDate (Get-Date).AddDays(-1) -Confirm:$false } | Should -Throw '*already passed*'
    }
}

Describe 'TravelMFA lifecycle' {
    BeforeAll {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $script:t = Get-AppliedTenant 'travel-lifecycle'
        Add-NSPConditionalAccessTravel -TenantProfile $script:t.ProfilePath -Country 'FR' -Confirm:$false | Out-Null
        $script:plan1 = Get-TenantPlan $script:t
    }

    It '1. plans the travel group (on-premises plus _azure), named after the country, the location, and holds both travel policies' {
        (Get-PlanItem $script:plan1 'travelgroup-onprem:FR').Action | Should -Be 'CreateOnPremGroup'
        (Get-PlanItem $script:plan1 'travelgroup-onprem:FR').DisplayName | Should -Be 'Group-Travel-France'
        (Get-PlanItem $script:plan1 'travelgroup:FR').DisplayName | Should -Be 'Group-Travel-France_azure'
        (Get-PlanItem $script:plan1 'location:FR').Action | Should -Be 'CreateNamedLocation'
        (Get-PlanItem $script:plan1 'NSP-TRAVEL-FR-01').Action | Should -Be 'PendingPrerequisite'
        (Get-PlanItem $script:plan1 'NSP-TRAVEL-FR-01').DisplayName | Should -Be 'NSP-TRAVEL-FR-01 Travel: allow France'
        @((Get-PlanItem $script:plan1 'NSP-TRAVEL-FR-01').DependsOn) | Should -Be @('travelgroup:FR', 'location:FR')
        @((Get-PlanItem $script:plan1 'NSP-TRAVEL-SESSION-01').DependsOn) | Should -Be @('travelgroup:FR')
        (Get-PlanItem $script:plan1 'NSP-BASE-GEO-01').Action | Should -Be 'NoChange'
    }

    It '2. creates the prerequisites and binds them into the travel entry' {
        $summary = Invoke-ApprovedItem $script:t $script:plan1 'travelgroup*', 'location:FR'
        @($summary | ForEach-Object Result) | Should -Be @('OperatorActionRequired', 'Succeeded', 'Succeeded')
        $entry = (Get-TravelProfile $script:t).Travel.Entries.FR
        $entry.Missing | Should -BeFalse
        $entry.Labels | Should -Be @('Group-Travel-France_azure')
        (Get-TravelProfile $script:t).NamedLocations.Countries.FR | Should -Not -BeNullOrEmpty
    }

    It '3. with GEO-01 On, plans the travel policies On and the GEO-01 exclusion after them, and will not run the exclusion alone' {
        $script:plan3 = Get-TenantPlan $script:t
        $travel = Get-PlanItem $script:plan3 'NSP-TRAVEL-FR-01'
        $travel.Action | Should -Be 'Create'
        $travel.DesiredBody.state | Should -Be 'enabled'
        (Get-PlanItem $script:plan3 'NSP-TRAVEL-SESSION-01').DesiredBody.state | Should -Be 'enabled'
        $geo = Get-PlanItem $script:plan3 'NSP-BASE-GEO-01'
        $geo.Action | Should -Be 'UpdateInPlace'
        @($geo.DependsOn) | Should -Be @('NSP-TRAVEL-FR-01')
        @($geo.Differences | ForEach-Object Field) | Should -Be @('users.excludeGroups')
        $ids = @($script:plan3.Items | ForEach-Object ItemId)
        [array]::IndexOf($ids, 'NSP-TRAVEL-FR-01') | Should -BeLessThan ([array]::IndexOf($ids, 'NSP-BASE-GEO-01'))
        Set-NSPConditionalAccessPlanDecision -Plan $script:plan3.Path -ItemId 'NSP-BASE-GEO-01' -Decision Approve -Confirm:$false | Out-Null
        { New-NSPConditionalAccessDeploymentRun -Plan $script:plan3.Path -TenantProfile $script:t.ProfilePath -ConfigRoot $script:t.Root } | Should -Throw '*depends on NSP-TRAVEL-FR-01*'
    }

    It '4. creates the travel policy On before GEO-01 excludes its group, in one run' {
        $summary = Invoke-ApprovedItem $script:t $script:plan3 'NSP-TRAVEL-*', 'NSP-BASE-GEO-01'
        @($summary | ForEach-Object ItemId) | Should -Be @('NSP-TRAVEL-FR-01', 'NSP-BASE-GEO-01', 'NSP-TRAVEL-SESSION-01')
        @($summary | ForEach-Object Result | Sort-Object -Unique) | Should -Be @('Succeeded')

        $travelProfile = Get-TravelProfile $script:t
        $travel = $script:t.Fake.Policies[(Get-OwnedId $script:t 'NSP-TRAVEL-FR-01')]
        $travel.state | Should -Be 'enabled'
        $travel.conditions.users.includeGroups | Should -Be @($travelProfile.Travel.Entries.FR.Ids)
        $travel.conditions.locations.excludeLocations | Should -Contain $travelProfile.NamedLocations.Countries.FR
        $travel.conditions.locations.excludeLocations | Should -Contain $travelProfile.NamedLocations.Countries.($travelProfile.HomeCountry)
        $travel.grantControls.builtInControls | Should -Be @('block')
        $session = $script:t.Fake.Policies[(Get-OwnedId $script:t 'NSP-TRAVEL-SESSION-01')]
        $session.state | Should -Be 'enabled'
        $session.sessionControls.signInFrequency.value | Should -Be 12
        $session.sessionControls.signInFrequency.type | Should -Be 'hours'
        Get-GeoExcludedGroup $script:t | Should -Be @($travelProfile.Travel.Entries.FR.Ids)
    }

    It '5. has nothing left to do afterwards' {
        $plan = Get-TenantPlan $script:t
        foreach ($id in 'NSP-TRAVEL-FR-01', 'NSP-TRAVEL-SESSION-01', 'NSP-BASE-GEO-01') { (Get-PlanItem $plan $id).Action | Should -Be 'NoChange' }
    }

    It '6. on retirement, first drops the GEO-01 exclusion and holds the travel policy deletion' {
        Remove-NSPConditionalAccessTravel -TenantProfile $script:t.ProfilePath -Key 'FR' -Confirm:$false | Out-Null
        $plan = Get-TenantPlan $script:t
        (Get-PlanItem $plan 'NSP-BASE-GEO-01').Action | Should -Be 'UpdateInPlace'
        $retire = Get-PlanItem $plan 'retire:NSP-TRAVEL-FR-01'
        $retire.Action | Should -Be 'RetirePending'
        $retire.Decision | Should -Be 'NotActionable'
        @($retire.DependsOn) | Should -Be @('NSP-BASE-GEO-01')
        (Get-PlanItem $plan 'NSP-TRAVEL-FR-01') | Should -BeNullOrEmpty -Because 'no definition is generated for a retiring entry'
        (Get-PlanItem $plan 'retire:NSP-TRAVEL-SESSION-01').Action | Should -Be 'Retire'
        Invoke-ApprovedItem $script:t $plan 'NSP-BASE-GEO-01' | Out-Null
        Get-GeoExcludedGroup $script:t | Should -BeNullOrEmpty
    }

    It '7. refuses at run time to delete while any policy still excludes the group' {
        $plan = Get-TenantPlan $script:t
        (Get-PlanItem $plan 'retire:NSP-TRAVEL-FR-01').Action | Should -Be 'Retire'
        $geo = $script:t.Fake.Policies[(Get-OwnedId $script:t 'NSP-BASE-GEO-01')]
        $geo.conditions.users['excludeGroups'] = @((Get-TravelProfile $script:t).Travel.Entries.FR.Ids)
        $travelId = Get-OwnedId $script:t 'NSP-TRAVEL-FR-01'
        { Invoke-ApprovedItem $script:t $plan 'retire:NSP-TRAVEL-FR-01' } | Should -Throw '*still excluded by*'
        $script:t.Fake.Policies.Contains($travelId) | Should -BeTrue
        $geo.conditions.users.Remove('excludeGroups')
    }

    It '8. then deletes the travel and session policies and forgets the entry' {
        $travelId = Get-OwnedId $script:t 'NSP-TRAVEL-FR-01'
        $sessionId = Get-OwnedId $script:t 'NSP-TRAVEL-SESSION-01'
        $summary = Invoke-ApprovedItem $script:t (Get-TenantPlan $script:t) 'retire:*'
        @($summary | ForEach-Object Result | Sort-Object -Unique) | Should -Be @('Succeeded')
        $script:t.Fake.Policies.Contains($travelId) | Should -BeFalse
        $script:t.Fake.Policies.Contains($sessionId) | Should -BeFalse
        Get-OwnedId $script:t 'NSP-TRAVEL-FR-01' | Should -BeNullOrEmpty
        (Get-TravelProfile $script:t).Travel.Entries.PSObject.Properties['FR'] | Should -BeNullOrEmpty
        $after = Get-TenantPlan $script:t
        @($after.Items | Where-Object { $_.ItemId -like '*TRAVEL*' }) | Should -BeNullOrEmpty
        (Get-PlanItem $after 'NSP-BASE-GEO-01').Action | Should -Be 'NoChange'
    }
}

Describe 'Travel while GEO-01 is report-only' {
    BeforeAll {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $script:r = Get-AppliedTenant 'travel-reportonly'
        $script:r.Fake.Policies[(Get-OwnedId $script:r 'NSP-BASE-GEO-01')].state = 'enabledForReportingButNotEnforced'
        Add-NSPConditionalAccessTravel -TenantProfile $script:r.ProfilePath -Country 'FR' -Confirm:$false | Out-Null
        Invoke-ApprovedItem $script:r (Get-TenantPlan $script:r) 'travelgroup*', 'location:FR' | Out-Null
    }

    It 'creates the travel policies in report-only and leaves GEO-01 alone' {
        $plan = Get-TenantPlan $script:r
        (Get-PlanItem $plan 'NSP-TRAVEL-FR-01').DesiredBody.state | Should -Be 'enabledForReportingButNotEnforced'
        (Get-PlanItem $plan 'NSP-BASE-GEO-01').Action | Should -Be 'NoChange'
        Invoke-ApprovedItem $script:r $plan 'NSP-TRAVEL-*' | Out-Null
        $script:r.Fake.Policies[(Get-OwnedId $script:r 'NSP-TRAVEL-FR-01')].state | Should -Be 'enabledForReportingButNotEnforced'
        (Get-PlanItem (Get-TenantPlan $script:r) 'NSP-BASE-GEO-01').Action | Should -Be 'NoChange'
        Get-GeoExcludedGroup $script:r | Should -BeNullOrEmpty
    }

    It 'excludes the group from GEO-01 once the travel policy is promoted to On' {
        $promotion = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $script:r) -TenantProfile $script:r.ProfilePath -DefinitionId 'NSP-TRAVEL-FR-01' -MinimumSoakDays 0 -ConfigRoot $script:r.Root -Save
        Invoke-ApprovedItem $script:r $promotion 'NSP-TRAVEL-FR-01' | Out-Null
        $plan = Get-TenantPlan $script:r
        $geo = Get-PlanItem $plan 'NSP-BASE-GEO-01'
        $geo.Action | Should -Be 'UpdateInPlace'
        @($geo.DependsOn | Where-Object { $_ }) | Should -BeNullOrEmpty
        Invoke-ApprovedItem $script:r $plan 'NSP-BASE-GEO-01' | Out-Null
        Get-GeoExcludedGroup $script:r | Should -Be @((Get-TravelProfile $script:r).Travel.Entries.FR.Ids)
    }
}

Describe 'Trips and ownership' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'retires a trip after its end date without generating its policy' {
        $t = Get-AppliedTenant ('trip-' + [guid]::NewGuid())
        Add-NSPConditionalAccessTravel -TenantProfile $t.ProfilePath -TripName 'Lisbon' -Country 'PT' -EndDate (Get-Date).AddDays(5) -Confirm:$false | Out-Null
        $content = Get-TravelProfile $t
        $content.Travel.Entries.'TRIP-01'.EndDate = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd')
        $content | ConvertTo-Json -Depth 20 | Set-Content $t.ProfilePath -Encoding UTF8
        $plan = Get-TenantPlan $t
        (Get-PlanItem $plan 'NSP-TRAVEL-TRIP-01') | Should -BeNullOrEmpty
        (Get-PlanItem $plan 'retire:NSP-TRAVEL-TRIP-01').Reason | Should -Match 'The trip ended'
    }

    It 'never offers a policy this tool owns to another definition' {
        $t = Get-AppliedTenant ('owned-' + [guid]::NewGuid())
        $copy = Get-NSPConditionalAccessDefinition -Id 'NSP-ADMIN-MFA-01'
        $copy['Id'] = 'NSP-ADMIN-MFA-02'
        $copy.Remove('SourcePath')
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory (Get-LiveInventory $t) -TenantProfile $t.ProfilePath -ConfigRoot $t.Root -Definition @($copy)
        (Get-PlanItem $plan 'NSP-ADMIN-MFA-02').Action | Should -Be 'Create' -Because 'the identical live policy is owned by NSP-ADMIN-MFA-01'
    }
}

Describe 'Test-NSPConditionalAccessTravelOverlap' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $script:profilePath = Join-Path $root 'profile.json'
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $script:profilePath
        Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -Country 'FR' -Confirm:$false | Out-Null
        Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -TripName 'Asia' -Country 'JP', 'KR' -EndDate (Get-Date).AddDays(9) -Confirm:$false | Out-Null
        $content = Get-Content $script:profilePath -Raw | ConvertFrom-Json
        $content.Travel.Entries.FR.Ids = @('g-fr'); $content.Travel.Entries.'TRIP-01'.Ids = @('g-trip', 'g-trip-az')
        $content | ConvertTo-Json -Depth 20 | Set-Content $script:profilePath
        $script:members = @{ 'g-fr' = @('u-1', 'u-2'); 'g-trip' = @('u-3'); 'g-trip-az' = @('u-2') }
        Set-NSPGraphTransport -Name Fake -Responder {
            param($m, $u)
            $null = $m
            if ($u -match 'groups/(?<g>[^/]+)/transitiveMembers') {
                if ($Matches.g -eq 'g-broken') { throw 'Request_ResourceNotFound' }
                return @{ value = @($script:members[$Matches.g] | ForEach-Object { @{ id = $_; userPrincipalName = "$_@contoso.example"; displayName = $_ } }) }
            }
            throw "unexpected $u"
        }
    }

    It 'reports a user in two travel groups, through either of a trip''s groups' {
        $rows = @(Test-NSPConditionalAccessTravelOverlap -TenantProfile $script:profilePath)
        $rows.Count | Should -Be 1
        $rows[0].UserId | Should -Be 'u-2'
        $rows[0].Entries | Should -Be 'FR, TRIP-01'
        $rows[0].Message | Should -Match 'FR allows FR; TRIP-01 allows JP\+KR'
    }

    It 'throws rather than report a partial answer as clean' {
        $content = Get-Content $script:profilePath -Raw | ConvertFrom-Json
        $content.Travel.Entries.FR.Ids = @('g-broken')
        $content | ConvertTo-Json -Depth 20 | Set-Content $script:profilePath
        { Test-NSPConditionalAccessTravelOverlap -TenantProfile $script:profilePath } | Should -Throw
    }
}
