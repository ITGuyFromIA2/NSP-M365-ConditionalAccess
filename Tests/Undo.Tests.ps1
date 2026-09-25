# Undo: a run reversed from its journal, as a reviewed plan, refusing anything changed since.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:tenantId = (Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json).TenantId
    . (Join-Path $PSScriptRoot 'Support\Get-AppliedDevTenant.ps1')
    function Get-LatestRun { param($Tenant) (Get-ChildItem (Join-Path $Tenant.Root '.nsp-conditionalaccess\runs') -Recurse -Filter '*.json' | Sort-Object LastWriteTimeUtc | Select-Object -Last 1).FullName }
    function Get-UndoPlan { param($Tenant) New-NSPConditionalAccessUndoPlan -Run (Get-LatestRun $Tenant) -Save -ConfigRoot $Tenant.Root }
}

AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
}

Describe 'Undoing the first run' {
    BeforeAll {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $script:t = Get-AppliedTenant 'undo-first-run'
        $script:before = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
        $script:undo = Get-UndoPlan $script:t
    }

    It 'plans the reverse, newest first, each pending review' {
        @($script:undo.Items | ForEach-Object { "$($_.ItemId)=$($_.Action)/$($_.Decision)" }) | Should -Be @(
            'undo:NSP-BASE-GEO-01=UndoAdopt/Pending', 'undo:NSP-BASE-BLOCK-01=UndoAdopt/Pending', 'undo:NSP-ADMIN-MFA-01=UndoCreatePolicy/Pending')
        $script:undo.PlanKind | Should -Be 'Undo'
    }

    It 'restores the adopted policies exactly, deletes the created one, and forgets ownership' {
        $adminId = Get-OwnedId $script:t 'NSP-ADMIN-MFA-01'
        $summary = Invoke-ApprovedItem $script:t $script:undo 'undo:*'
        @($summary | ForEach-Object Result | Sort-Object -Unique) | Should -Be @('Succeeded')
        $script:t.Fake.Policies.Contains($adminId) | Should -BeFalse
        foreach ($original in @($script:before.Policies | Where-Object { $_.displayName -in 'Only Allow Access from USA', 'Test - Internal ONLY Access Policy' })) {
            $restored = $script:t.Fake.Policies[$original.id]
            $restored.displayName | Should -Be $original.displayName
            (InModuleScope NSP.M365.ConditionalAccess -Parameters @{ A = $restored; B = $original } { param($A, $B)
                    (Get-NSPConditionalAccessPolicyHash -Canonical (ConvertTo-NSPConditionalAccessCanonicalPolicy -Policy $A)) -eq (Get-NSPConditionalAccessPolicyHash -Canonical (ConvertTo-NSPConditionalAccessCanonicalPolicy -Policy $B)) }) | Should -BeTrue
        }
        $ownership = Get-Content (Join-Path $script:t.Root ".nsp-conditionalaccess\ownership\$($script:tenantId).json") -Raw | ConvertFrom-Json
        @($ownership.Policies.PSObject.Properties).Count | Should -Be 0
    }

    It 'leaves the tenant where a fresh plan proposes the first run again' {
        $plan = Get-TenantPlan $script:t
        (Get-PlanItem $plan 'NSP-ADMIN-MFA-01').Action | Should -Be 'Create'
        (Get-PlanItem $plan 'NSP-BASE-GEO-01').Action | Should -Be 'AdoptOrReview'
        (Get-PlanItem $plan 'NSP-BASE-BLOCK-01').Action | Should -Be 'AdoptOrReview'
    }
}

Describe 'Undo safety and coverage' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'refuses to undo a policy someone changed after the run' {
        $t = Get-AppliedTenant ('undo-changed-' + [guid]::NewGuid())
        $undo = Get-UndoPlan $t
        $geo = $t.Fake.Policies[(Get-OwnedId $t 'NSP-BASE-GEO-01')]
        $geo.conditions.users.excludeUsers = @($geo.conditions.users.excludeUsers) + 'someone-new'
        { Invoke-ApprovedItem $t $undo 'undo:NSP-BASE-GEO-01' } | Should -Throw '*changed since the plan*'
    }

    It 'reverses a promotion, and deletes a created group only while nothing uses it' {
        $t = Get-AppliedTenant ('undo-promote-' + [guid]::NewGuid())
        $promotion = New-NSPConditionalAccessPromotionPlan -Inventory (Get-LiveInventory $t) -TenantProfile $t.ProfilePath -MinimumSoakDays 0 -ConfigRoot $t.Root -Save
        Invoke-ApprovedItem $t $promotion 'NSP-ADMIN-MFA-01' | Out-Null
        $adminId = Get-OwnedId $t 'NSP-ADMIN-MFA-01'
        $t.Fake.Policies[$adminId].state | Should -Be 'enabled'
        Invoke-ApprovedItem $t (Get-UndoPlan $t) 'undo:*' | Out-Null
        $t.Fake.Policies[$adminId].state | Should -Be 'enabledForReportingButNotEnforced'

        Invoke-ApprovedItem $t (Get-TenantPlan $t) 'group:MFACatchAll' | Out-Null
        $groupId = @((Get-Content $t.ProfilePath -Raw | ConvertFrom-Json).Groups.MFACatchAll.Ids)[0]
        $undoGroup = Get-UndoPlan $t
        (Get-PlanItem $undoGroup 'undo:group:MFACatchAll').Action | Should -Be 'UndoCreateGroup'
        $t.Fake.Policies[$adminId].conditions.users['excludeGroups'] = @($groupId)
        { Invoke-ApprovedItem $t $undoGroup 'undo:group:MFACatchAll' } | Should -Throw '*is used by*'
        $t.Fake.Policies[$adminId].conditions.users.Remove('excludeGroups')
        Invoke-ApprovedItem $t $undoGroup 'undo:group:MFACatchAll' | Out-Null
        $t.Fake.Groups.Contains($groupId) | Should -BeFalse
        (Get-Content $t.ProfilePath -Raw | ConvertFrom-Json).Groups.MFACatchAll.Missing | Should -BeTrue
    }

    It 'recreates a deleted named location from its recorded content' {
        $t = Get-AppliedTenant ('undo-location-' + [guid]::NewGuid())
        $item = @((Get-TenantPlan $t).Items | Where-Object Action -eq 'DeleteNamedLocation')[0]
        $original = $t.Fake.Locations[$item.DesiredBody.id]
        Invoke-ApprovedItem $t (Get-TenantPlan $t) $item.ItemId | Out-Null
        $idsBefore = @($t.Fake.Locations.Keys)
        Invoke-ApprovedItem $t (Get-UndoPlan $t) 'undo:*' | Out-Null
        $recreated = @($t.Fake.Locations.Values | Where-Object { $_.id -notin $idsBefore })
        $recreated[0].displayName | Should -Be $original.displayName
        $recreated.Count | Should -Be 1
        @($recreated[0].countriesAndRegions) | Should -Be @($original.countriesAndRegions)
    }

    It 'marks what cannot be undone, with the reason' {
        $t = Get-AppliedTenant ('undo-onprem-' + [guid]::NewGuid())
        Invoke-ApprovedItem $t (Get-TenantPlan $t) 'group-onprem:MFACatchAll' | Out-Null
        $item = @((Get-UndoPlan $t).Items)[0]
        $item.Action | Should -Be 'NotUndoable'
        $item.Decision | Should -Be 'NotActionable'
        $item.Reason | Should -Match 'on-premises'
    }
}
