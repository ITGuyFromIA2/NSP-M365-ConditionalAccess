BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support/Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures/DevTenant'
    $script:tenantId = (Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json).TenantId
    . (Join-Path $PSScriptRoot 'Support/Get-AppliedDevTenant.ps1')
    $script:homeGroup = '00000000-0000-4000-8000-000000000101'
    function Get-Profile { param($t) Get-Content $t.ProfilePath -Raw | ConvertFrom-Json }
    function Test-CountryAllowed {
        param($t, [string[]]$Groups, [string]$Country)
        $p = Get-Profile $t
        $location = $p.NamedLocations.Countries.$Country
        foreach ($id in @('NSP-BASE-GEO-01', 'NSP-HOME-GEO-01', 'NSP-TRAVEL-SET-01')) {
            $owned = Get-OwnedId $t $id
            if (-not $owned) { continue }
            $policy = $t.Fake.Policies[$owned]
            if ($policy.state -ne 'enabled') { continue }
            $users = $policy.conditions.users
            $included = 'All' -in @($users.includeUsers) -or @($Groups | Where-Object { $_ -in @($users.includeGroups) }).Count -gt 0
            $excluded = @($Groups | Where-Object { $_ -in @($users.excludeGroups) }).Count -gt 0
            if ($included -and -not $excluded -and $location -notin @($policy.conditions.locations.excludeLocations)) { return $false }
        }
        $true
    }
}
AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
}

Describe 'Permanent home country configuration' {
    BeforeEach {
        $script:profilePath = Join-Path $TestDrive ([guid]::NewGuid().ToString() + '.json')
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $script:profilePath
    }
    It 'keeps the default home and travel untouched and supports WhatIf' {
        $before = Get-Content $script:profilePath -Raw
        Set-NSPConditionalAccessHomeCountryGroup -TenantProfile $script:profilePath -Key '01' -Name Residents -Country us,jp -GroupId $script:homeGroup -WhatIf | Out-Null
        (Get-Content $script:profilePath -Raw) | Should -Be $before
        $entry = Set-NSPConditionalAccessHomeCountryGroup -TenantProfile $script:profilePath -Key '01' -Name Residents -Country us,jp,JP -GroupId $script:homeGroup -Confirm:$false
        $entry.Countries | Should -Be @('US', 'JP')
        $entry.PolicyId | Should -Be 'NSP-HOME-GEO-01'
        (Get-Content $script:profilePath -Raw | ConvertFrom-Json).HomeCountry | Should -Be 'US'
        @(Get-NSPConditionalAccessTravel $script:profilePath).Count | Should -Be 0
    }
    It 'refuses empty group IDs, duplicate group bindings, and rebinding without retirement' {
        { Set-NSPConditionalAccessHomeCountryGroup -TenantProfile $script:profilePath -Key '01' -Name Residents -Country US,JP -GroupId ([guid]::Empty) -Confirm:$false } | Should -Throw '*empty group*'
        Set-NSPConditionalAccessHomeCountryGroup -TenantProfile $script:profilePath -Key '01' -Name Residents -Country US,JP -GroupId $script:homeGroup -Confirm:$false | Out-Null
        { Set-NSPConditionalAccessHomeCountryGroup -TenantProfile $script:profilePath -Key '02' -Name Other -Country US -GroupId $script:homeGroup -Confirm:$false } | Should -Throw '*more than one*'
        { Set-NSPConditionalAccessHomeCountryGroup -TenantProfile $script:profilePath -Key '01' -Name Residents -Country US,JP -GroupId '00000000-0000-4000-8000-000000000102' -Confirm:$false } | Should -Throw '*retirement first*'
        @(Get-NSPConditionalAccessHomeCountryGroup $script:profilePath).Count | Should -Be 1
    }
    It 'refuses to bind a travel group as a permanent home group' {
        Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -Country JP -Confirm:$false | Out-Null
        $tenantProfileData = Get-Content $script:profilePath -Raw | ConvertFrom-Json
        $tenantProfileData.Travel.Entries.JP.Ids = @($script:homeGroup)
        $tenantProfileData | ConvertTo-Json -Depth 32 | Set-Content $script:profilePath
        { Set-NSPConditionalAccessHomeCountryGroup -TenantProfile $script:profilePath -Key '01' -Name Residents -Country US,JP -GroupId $script:homeGroup -Confirm:$false } | Should -Throw '*separate directory groups*'
    }
    It 'creates one standing travel allowance for several countries, retaining old country behavior' {
        $entry = Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -AllowanceName Pacific -Country US,JP,CA -Confirm:$false
        $entry.PolicyId | Should -Be 'NSP-TRAVEL-SET-01'
        $entry.Countries | Should -Be @('JP', 'CA')
        $entry.Kind | Should -Be Allowance
        $entry.EndDate | Should -BeNullOrEmpty
        (Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -Country JP -Confirm:$false).PolicyId | Should -Be 'NSP-TRAVEL-JP-01'
        (Add-NSPConditionalAccessTravel -TenantProfile $script:profilePath -AllowanceName Another -Country CA -Confirm:$false).PolicyId | Should -Be 'NSP-TRAVEL-SET-02'
    }
}

Describe 'Home groups and combined travel lifecycle' {
    BeforeAll {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $script:t = Get-AppliedTenant 'home-country-lifecycle'
        $script:t.Fake.Groups[$script:homeGroup] = @{ id = $script:homeGroup; displayName = 'Japan residents'; securityEnabled = $true; onPremisesSyncEnabled = $true }
        Set-NSPConditionalAccessHomeCountryGroup -TenantProfile $script:t.ProfilePath -Key '01' -Name 'Japan residents' -Country US,JP -GroupId $script:homeGroup -Confirm:$false | Out-Null
    }
    It 'plans missing countries but never exempts an unprotected home group' {
        $plan = Get-TenantPlan $script:t
        (Get-PlanItem $plan 'location:JP').Action | Should -Be CreateNamedLocation
        (Get-PlanItem $plan 'NSP-HOME-GEO-01').Action | Should -Be PendingPrerequisite
        (Get-PlanItem $plan 'NSP-BASE-GEO-01').Action | Should -Be NoChange
        Invoke-ApprovedItem $script:t $plan 'location:JP' | Out-Null
        $plan = Get-TenantPlan $script:t
        (Get-PlanItem $plan 'NSP-HOME-GEO-01').DesiredBody.state | Should -Be enabledForReportingButNotEnforced
        Invoke-ApprovedItem $script:t $plan 'NSP-HOME-GEO-01' | Out-Null
        (Get-PlanItem (Get-TenantPlan $script:t) 'NSP-BASE-GEO-01').Action | Should -Be NoChange
    }
    It 'promotes home protection before exempting the group from the default baseline' {
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $script:t) -TenantProfile $script:t.ProfilePath -DefinitionId NSP-HOME-GEO-01 -MinimumSoakDays 0 -ConfigRoot $script:t.Root -Save
        Invoke-ApprovedItem $script:t $plan 'NSP-HOME-GEO-01' | Out-Null
        $script:exemptionPlan = Get-TenantPlan $script:t
        (Get-PlanItem $script:exemptionPlan 'NSP-BASE-GEO-01').Action | Should -Be UpdateInPlace
    }
    It 'rechecks home protection at execution and refuses a stale exemption plan' {
        $homeId = Get-OwnedId $script:t 'NSP-HOME-GEO-01'
        $script:t.Fake.Policies[$homeId].state = 'disabled'
        { Invoke-ApprovedItem $script:t $script:exemptionPlan 'NSP-BASE-GEO-01' } | Should -Throw '*no longer enforced*'
        $script:t.Fake.Policies[$homeId].state = 'enabled'
        Invoke-ApprovedItem $script:t (Get-TenantPlan $script:t) 'NSP-BASE-GEO-01' | Out-Null
        Test-CountryAllowed $script:t @() US | Should -BeTrue
        Test-CountryAllowed $script:t @() JP | Should -BeFalse
        Test-CountryAllowed $script:t @($script:homeGroup) US | Should -BeTrue
        Test-CountryAllowed $script:t @($script:homeGroup) JP | Should -BeTrue
    }
    It 'rejects drifted home protection in both planning and execution' {
        $homeId = Get-OwnedId $script:t 'NSP-HOME-GEO-01'
        $plan = Get-TenantPlan $script:t
        $policy = $script:t.Fake.Policies[$homeId]
        $policy.grantControls.builtInControls = @('mfa')
        $changed = Get-TenantPlan $script:t
        $baseline = Get-PlanItem $changed 'NSP-BASE-GEO-01'
        $baseline.Action | Should -Be UpdateInPlace
        @($baseline.DesiredBody.conditions.users.excludeGroups) | Should -Not -Contain $script:homeGroup
        # Even an otherwise harmless baseline patch must not preserve an unsafe exemption.
        $item = Get-PlanItem $plan 'NSP-BASE-GEO-01'
        InModuleScope NSP.M365.ConditionalAccess -Parameters @{ t = $script:t; body = $policy; item = $item } {
            param($t, $body, $item)
            $null = $t
            $null = $body
            $item.Kind = 'Policy'
            $item.Action = 'UpdateInPlace'
            $item.DesiredBody = @{ conditions = @{ users = @{ excludeGroups = @('00000000-0000-4000-8000-000000000101') } } }
            { Invoke-NSPConditionalAccessRunStage -Run ([pscustomobject]@{ ProfilePath = $t.ProfilePath; TenantId = '00000000-0000-4000-8000-000000000001' }) -Item $item -Stage PatchPolicy -ConfigRoot $t.Root } | Should -Throw '*no longer enforced*'
            $item.DesiredBody = @{ state = 'enabled' }
            { Invoke-NSPConditionalAccessRunStage -Run ([pscustomobject]@{ ProfilePath = $t.ProfilePath; TenantId = '00000000-0000-4000-8000-000000000001' }) -Item $item -Stage PatchState -ConfigRoot $t.Root } | Should -Throw '*no longer enforced*'
        }
        $policy.grantControls.builtInControls = @('block')
    }
    It 'refuses disabling a home policy while its group is exempted' {
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $script:t) -TenantProfile $script:t.ProfilePath -DefinitionId NSP-HOME-GEO-01 -TargetState ReportOnly -ConfigRoot $script:t.Root -Save
        { Invoke-ApprovedItem $script:t $plan 'NSP-HOME-GEO-01' } | Should -Throw '*still excluded*'
        $script:t.Fake.Policies[(Get-OwnedId $script:t 'NSP-HOME-GEO-01')].state | Should -Be enabled
    }
    It 'blocks home-policy deletion by undo while the baseline exemption remains' {
        $homeId = Get-OwnedId $script:t 'NSP-HOME-GEO-01'
        InModuleScope NSP.M365.ConditionalAccess -Parameters @{ t = $script:t; homeId = $homeId } {
            param($t, $homeId)
            $null = $t
            $item = [pscustomobject]@{ DefinitionId = 'NSP-HOME-GEO-01'; LiveObjectId = $homeId; Kind = 'Policy'; DesiredBody = @{} }
            { Invoke-NSPConditionalAccessRunStage -Run ([pscustomobject]@{ ProfilePath = $t.ProfilePath; TenantId = '00000000-0000-4000-8000-000000000001' }) -Item $item -Stage DeletePolicy -ConfigRoot $t.Root } | Should -Throw '*still excluded*'
        }
        $script:t.Fake.Policies.Contains($homeId) | Should -BeTrue
    }
    It 'plans a combined allowance report-only when permanent home groups exist' {
        Add-NSPConditionalAccessTravel -TenantProfile $script:t.ProfilePath -AllowanceName 'Pacific travel' -Country US,JP,CA -Confirm:$false | Out-Null
        Invoke-ApprovedItem $script:t (Get-TenantPlan $script:t) 'travelgroup*', 'location:CA' | Out-Null
        $plan = Get-TenantPlan $script:t
        $travel = Get-PlanItem $plan 'NSP-TRAVEL-SET-01'
        $travel.DesiredBody.state | Should -Be enabledForReportingButNotEnforced
        (Get-PlanItem $plan 'NSP-TRAVEL-SESSION-01').DesiredBody.state | Should -Be enabledForReportingButNotEnforced
        Invoke-ApprovedItem $script:t $plan 'NSP-TRAVEL-*' | Out-Null
        (Get-PlanItem (Get-TenantPlan $script:t) 'NSP-HOME-GEO-01').Action | Should -Be NoChange
    }
    It 'hands travelers from either home group to one combined restriction after promotion' {
        $plan = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $script:t) -TenantProfile $script:t.ProfilePath -DefinitionId NSP-TRAVEL-SET-01,NSP-TRAVEL-SESSION-01 -MinimumSoakDays 0 -ConfigRoot $script:t.Root -Save
        Invoke-ApprovedItem $script:t $plan 'NSP-TRAVEL-*' | Out-Null
        $handoff = Get-TenantPlan $script:t
        $travelId = Get-OwnedId $script:t 'NSP-TRAVEL-SET-01'
        $script:t.Fake.Policies[$travelId].state = 'disabled'
        { Invoke-ApprovedItem $script:t $handoff 'NSP-HOME-GEO-01' } | Should -Throw '*travel policy is no longer enforced*'
        $script:t.Fake.Policies[$travelId].state = 'enabled'
        Invoke-ApprovedItem $script:t (Get-TenantPlan $script:t) 'NSP-HOME-GEO-01', 'NSP-BASE-GEO-01' | Out-Null
        $script:travelGroups = @((Get-Profile $script:t).Travel.Entries.'SET-01'.Ids)
        foreach ($country in 'US', 'JP', 'CA') {
            Test-CountryAllowed $script:t $script:travelGroups $country | Should -BeTrue
            Test-CountryAllowed $script:t (@($script:homeGroup) + $script:travelGroups) $country | Should -BeTrue
        }
        Test-CountryAllowed $script:t @($script:homeGroup) CA | Should -BeFalse
        Test-CountryAllowed $script:t $script:travelGroups FR | Should -BeFalse
        foreach ($id in 'NSP-BASE-GEO-01', 'NSP-HOME-GEO-01', 'NSP-TRAVEL-SET-01') { (Get-PlanItem (Get-TenantPlan $script:t) $id).Action | Should -Be NoChange }
    }
    It 'restores home restrictions before retiring travel, retaining permanent group membership' {
        Remove-NSPConditionalAccessTravel -TenantProfile $script:t.ProfilePath -Key SET-01 -Confirm:$false | Out-Null
        $plan = Get-TenantPlan $script:t
        (Get-PlanItem $plan 'retire:NSP-TRAVEL-SET-01').Action | Should -Be RetirePending
        @((Get-PlanItem $plan 'retire:NSP-TRAVEL-SET-01').DependsOn) | Should -Contain NSP-HOME-GEO-01
        Invoke-ApprovedItem $script:t $plan 'NSP-HOME-GEO-01', 'NSP-BASE-GEO-01' | Out-Null
        Invoke-ApprovedItem $script:t (Get-TenantPlan $script:t) 'retire:*' | Out-Null
        Test-CountryAllowed $script:t @($script:homeGroup) JP | Should -BeTrue
        Test-CountryAllowed $script:t @($script:homeGroup) CA | Should -BeFalse
        @(Get-NSPConditionalAccessHomeCountryGroup $script:t.ProfilePath).Count | Should -Be 1
    }
    It 'retires home protection only after restoring the default baseline' {
        Remove-NSPConditionalAccessHomeCountryGroup -TenantProfile $script:t.ProfilePath -Key 01 -Confirm:$false | Out-Null
        $plan = Get-TenantPlan $script:t
        (Get-PlanItem $plan 'retire:NSP-HOME-GEO-01').Action | Should -Be RetirePending
        Invoke-ApprovedItem $script:t $plan 'NSP-BASE-GEO-01' | Out-Null
        Invoke-ApprovedItem $script:t (Get-TenantPlan $script:t) 'retire:NSP-HOME-GEO-01' | Out-Null
        @(Get-NSPConditionalAccessHomeCountryGroup $script:t.ProfilePath).Count | Should -Be 0
        $script:t.Fake.Groups.Contains($script:homeGroup) | Should -BeTrue
        Test-CountryAllowed $script:t @($script:homeGroup) JP | Should -BeFalse
        (Get-PlanItem (Get-TenantPlan $script:t) 'NSP-BASE-GEO-01').Action | Should -Be NoChange
    }
}
