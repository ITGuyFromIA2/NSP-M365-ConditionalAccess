# Executor tests: plan -> approve -> run journal -> execute against an in-memory tenant seeded from
# the dev-tenant fixture, through NSP.M365.Graph's Fake transport.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    # Read-back re-reads without waiting: three retries, zero seconds each.
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:tenantId = (Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json).TenantId

    function Get-Scenario {
        param([string]$Name, [string[]]$Approve)
        $root = Join-Path $TestDrive $Name
        $inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
        $profilePath = Join-Path $root "Config\Local\TenantProfiles\$($script:tenantId).json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $profilePath) -Force | Out-Null
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $profilePath
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $inventory -TenantProfile $profilePath -ConfigRoot $root -Save
        Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId $Approve -Decision Approve -Confirm:$false | Out-Null
        $run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path -ConfigRoot $root
        $fake = Get-FakeConditionalAccessTenant -Inventory $inventory
        Set-NSPGraphTransport -Name Fake -Responder $fake.Responder
        @{ Root = $root; Plan = $plan; Run = $run; Fake = $fake.State; ProfilePath = $profilePath; Inventory = $inventory }
    }
    function Invoke-Scenario {
        param($Scenario)
        Invoke-NSPConditionalAccessDeploymentRun -Run $Scenario.Run.Path -Execute -Confirm:$false -ConfigRoot $Scenario.Root
    }
    function Get-Journal { param($Scenario) Get-Content $Scenario.Run.Path -Raw | ConvertFrom-Json }
    function Get-PlanItem { param($Plan, [string]$Id) @($Plan.Items | Where-Object ItemId -eq $Id)[0] }
    function Get-LiveInventory {
        # The dev inventory with the fake tenant's current policies, groups, and locations.
        param($Scenario)
        $inventory = $Scenario.Inventory | ConvertTo-Json -Depth 32 | ConvertFrom-Json
        $inventory.Policies = @($Scenario.Fake.Policies.Values | ForEach-Object { $_ | ConvertTo-Json -Depth 32 | ConvertFrom-Json })
        $inventory.Groups = @($Scenario.Fake.Groups.Values | ForEach-Object { $_ | ConvertTo-Json -Depth 32 | ConvertFrom-Json })
        $inventory.NamedLocations = @($Scenario.Fake.Locations.Values | ForEach-Object { $_ | ConvertTo-Json -Depth 32 | ConvertFrom-Json })
        $inventory
    }
}

AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
}

Describe 'New-NSPConditionalAccessDeploymentRun' {
    It 'journals only approved items, in plan order, with their stages' {
        $s = Get-Scenario 'journal' -Approve 'NSP-BASE-GEO-01', 'group*'
        @($s.Run.Items | ForEach-Object ItemId) | Should -Be @('group-onprem:ExternalRegistration', 'group:ExternalRegistration', 'group-onprem:MFACatchAll', 'group:MFACatchAll', 'NSP-BASE-GEO-01')
        @((@($s.Run.Items)[-1]).Stages | ForEach-Object Name) | Should -Be @('VerifyTarget', 'PatchPolicy', 'ConfirmApplied', 'RecordOwnership')
        (Get-Journal $s).Status | Should -Be 'Pending'
    }

    It 'refuses a plan with nothing approved' {
        $root = Join-Path $TestDrive 'none'
        $inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $inventory -TenantProfile (Join-Path $script:fixtures 'TenantProfile.json') -ConfigRoot $root -Save
        { New-NSPConditionalAccessDeploymentRun -Plan $plan.Path -ConfigRoot $root -TenantProfile (Join-Path $script:fixtures 'TenantProfile.json') } | Should -Throw '*no approved items*'
    }
}

Describe 'Invoke-NSPConditionalAccessDeploymentRun' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'previews without -Execute and writes nothing' {
        $s = Get-Scenario 'preview' -Approve 'NSP-BASE-GEO-01'
        $preview = @(Invoke-NSPConditionalAccessDeploymentRun -Run $s.Run.Path)
        $preview[0].NextStage | Should -Be 'VerifyTarget'
        $s.Fake.Writes.Count | Should -Be 0
        Should -Invoke Assert-NSPConditionalAccessSession -Times 0 -ModuleName NSP.M365.ConditionalAccess
    }

    Context 'the dev-tenant first run: fix the lockout risks, create the admin policy and a group' {
        BeforeAll {
            Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
            $script:s = Get-Scenario 'first-run' -Approve 'group:MFACatchAll', 'group-onprem:MFACatchAll', 'NSP-ADMIN-MFA-01', 'NSP-BASE-BLOCK-01', 'NSP-BASE-GEO-01'
            $script:summary = @(Invoke-Scenario $script:s)
            $script:journal = Get-Journal $script:s
            $script:tenantProfile = Get-Content $script:s.ProfilePath -Raw | ConvertFrom-Json
        }

        It 'completes, pending only the on-premises step' {
            $script:journal.Status | Should -Be 'OperatorActionRequired'
            @($script:journal.Items | ForEach-Object { "$($_.ItemId)=$($_.Result)" }) | Should -Be @(
                'group-onprem:MFACatchAll=OperatorActionRequired', 'group:MFACatchAll=Succeeded',
                'NSP-ADMIN-MFA-01=Succeeded', 'NSP-BASE-BLOCK-01=Succeeded', 'NSP-BASE-GEO-01=Succeeded')
        }

        It 'writes exactly what was approved, in order' {
            $geoId = (Get-PlanItem $script:s.Plan 'NSP-BASE-GEO-01').LiveObjectId
            $blockId = (Get-PlanItem $script:s.Plan 'NSP-BASE-BLOCK-01').LiveObjectId
            @($script:s.Fake.Writes) | Should -Be @('POST groups', 'POST policies', "PATCH policies/$blockId", "PATCH policies/$geoId")
        }

        It 'adopts the legacy policy: renamed, breakglass and service accounts excluded, state untouched' {
            $geo = $script:s.Fake.Policies[(Get-PlanItem $script:s.Plan 'NSP-BASE-GEO-01').LiveObjectId]
            $geo.displayName | Should -Be 'NSP-BASE-GEO-01 Block access from outside the home country'
            $geo.state | Should -Be 'enabled'
            foreach ($id in @($script:tenantProfile.BreakGlass.Ids) + @($script:tenantProfile.ServiceAccounts.Ids)) { $geo.conditions.users.excludeUsers | Should -Contain $id }
        }

        It 'creates the new policy in report-only with explicit defaults' {
            $admin = $script:s.Fake.Policies[(@($script:journal.Items | Where-Object ItemId -eq 'NSP-ADMIN-MFA-01')[0]).ObjectId]
            $admin.state | Should -Be 'enabledForReportingButNotEnforced'
            $admin.conditions.clientAppTypes | Should -Be @('all')
        }

        It 'sends every list field as a JSON array, never a bare string or null' {
            # Graph rejects "includeApplications":"All" and "excludeGroups":null with error 1007.
            $listFields = 'includeUsers|excludeUsers|includeGroups|excludeGroups|includeRoles|excludeRoles|includeApplications|excludeApplications|includeUserActions|includePlatforms|excludePlatforms|includeLocations|excludeLocations|clientAppTypes|signInRiskLevels|builtInControls'
            $policyBodies = @(for ($i = 0; $i -lt $script:s.Fake.Writes.Count; $i++) { if ($script:s.Fake.Writes[$i] -match 'policies') { $script:s.Fake.Bodies[$i] } })
            $policyBodies.Count | Should -Be 3
            foreach ($body in $policyBodies) {
                [regex]::Matches($body, "`"($listFields)`":\[").Count | Should -BeGreaterThan 0
                $body | Should -Not -Match "`"($listFields)`":[^\[]"
            }
        }

        It 'records ownership with the hash Graph stored, and binds the new group into the profile' {
            $ownership = Get-Content (Join-Path $script:s.Root ".nsp-conditionalaccess\ownership\$($script:tenantId).json") -Raw | ConvertFrom-Json
            @($ownership.Policies.PSObject.Properties.Name | Sort-Object) | Should -Be @('NSP-ADMIN-MFA-01', 'NSP-BASE-BLOCK-01', 'NSP-BASE-GEO-01')
            $ownership.Policies.'NSP-BASE-GEO-01'.AppliedHash | Should -Be (Get-PlanItem $script:s.Plan 'NSP-BASE-GEO-01').DesiredHash
            $ownership.Policies.'NSP-BASE-GEO-01'.AppliedVersion | Should -Be (Get-NSPConditionalAccessDefinition -Id 'NSP-BASE-GEO-01')['Version']
            $slot = $script:tenantProfile.Groups.MFACatchAll
            $slot.Missing | Should -BeFalse
            $slot.Labels | Should -Be @('Group-MFACatchAll_azure')
            $script:s.Fake.Groups[$slot.Ids[0]].displayName | Should -Be 'Group-MFACatchAll_azure'
        }

        It 'writes the on-premises script for the operator' {
            $script = Get-ChildItem (Split-Path -Parent $script:s.Run.Path) -Recurse -Filter 'New-Group-MFACatchAll.ps1'
            $script | Should -Not -BeNullOrEmpty
            Get-Content $script.FullName -Raw | Should -Match ([regex]::Escape('$groupName = ''Group-MFACatchAll'''))
        }

        It 're-plans to NoChange for everything it applied, and unblocks what waited on the group' {
            $plan = New-NSPConditionalAccessDeploymentPlan -Inventory (Get-LiveInventory $script:s) -TenantProfile $script:s.ProfilePath -ConfigRoot $script:s.Root
            foreach ($id in 'NSP-ADMIN-MFA-01', 'NSP-BASE-BLOCK-01', 'NSP-BASE-GEO-01') { (Get-PlanItem $plan $id).Action | Should -Be 'NoChange' -Because $id }
            (Get-PlanItem $plan 'NSP-INTUNE-MFA-01').Action | Should -Be 'Create'
            (Get-PlanItem $plan 'NSP-BASE-REG-01').Action | Should -Be 'PendingPrerequisite' -Because 'ExternalRegistration was not approved'
            @(Get-PlanItem $plan 'group:MFACatchAll').Count | Should -Be 1
            (Get-PlanItem $plan 'group:MFACatchAll') | Should -BeNullOrEmpty
        }

        It 'clears both lockout risks' {
            $findings = Test-NSPConditionalAccessTenant -Inventory (Get-LiveInventory $script:s) -TenantProfile $script:s.ProfilePath
            @($findings | Where-Object Rule -eq 'LockoutRisk') | Should -BeNullOrEmpty
        }
    }

    It 'refuses to write over a policy changed since the plan, then resumes once it is back' {
        $s = Get-Scenario 'drift' -Approve 'NSP-BASE-GEO-01'
        $geoId = (Get-PlanItem $s.Plan 'NSP-BASE-GEO-01').LiveObjectId
        $original = $s.Fake.Policies[$geoId].conditions.users.excludeUsers
        $s.Fake.Policies[$geoId].conditions.users.excludeUsers = @($original) + 'someone-new'

        { Invoke-Scenario $s } | Should -Throw '*changed since the plan*'
        $s.Fake.Writes.Count | Should -Be 0
        $journal = Get-Journal $s
        $journal.Status | Should -Be 'Failed'
        (@($journal.Items)[0].Stages | Where-Object Name -eq 'VerifyTarget').Status | Should -Be 'Failed'

        $s.Fake.Policies[$geoId].conditions.users.excludeUsers = $original
        Invoke-Scenario $s | Out-Null
        (Get-Journal $s).Status | Should -Be 'Completed'
        @($s.Fake.Writes) | Should -Be @("PATCH policies/$geoId")
    }

    It 'resumes after a failure without creating a duplicate' {
        $s = Get-Scenario 'resume' -Approve 'NSP-ADMIN-MFA-01'
        $s.Fake.FailNext = @{ Method = 'GET'; Match = 'policies/'; Times = 1 }
        { Invoke-Scenario $s } | Should -Throw '*failed at ConfirmApplied*'
        Invoke-Scenario $s | Out-Null
        (Get-Journal $s).Status | Should -Be 'Completed'
        @($s.Fake.Writes | Where-Object { $_ -eq 'POST policies' }).Count | Should -Be 1
    }

    It 'records a policy an interrupted attempt already created instead of creating it again' {
        $s = Get-Scenario 'already' -Approve 'NSP-ADMIN-MFA-01'
        $body = (Get-PlanItem $s.Plan 'NSP-ADMIN-MFA-01').DesiredBody | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable
        $body.id = 'pre-existing'; $s.Fake.Policies['pre-existing'] = $body
        Invoke-Scenario $s | Out-Null
        $s.Fake.Writes.Count | Should -Be 0
        (@((Get-Journal $s).Items)[0]).ObjectId | Should -Be 'pre-existing'
    }

    It 'binds a single existing cloud group of the same name instead of creating another' {
        $s = Get-Scenario 'group-reuse' -Approve 'group:MFACatchAll'
        $s.Fake.Groups['existing-azure'] = @{ id = 'existing-azure'; displayName = 'Group-MFACatchAll_azure'; onPremisesSyncEnabled = $null }
        Invoke-Scenario $s | Out-Null
        $s.Fake.Writes.Count | Should -Be 0
        (Get-Content $s.ProfilePath -Raw | ConvertFrom-Json).Groups.MFACatchAll.Ids | Should -Be @('existing-azure')
    }

    It 'marks NeedsReview and records the stored hash when Graph keeps something else' {
        $s = Get-Scenario 'review' -Approve 'NSP-BASE-GEO-01'
        $s.Fake.AfterWrite = { param($collection, $item) if ($collection -eq 'policies') { $item.conditions.clientAppTypes = @('browser') } }
        $summary = @(Invoke-Scenario $s)
        $summary[0].Result | Should -Be 'NeedsReview'
        $summary[0].Notes | Should -Match 'clientAppTypes'
        (Get-Journal $s).Status | Should -Be 'CompletedWithReview'
        $ownership = Get-Content (Join-Path $s.Root ".nsp-conditionalaccess\ownership\$($script:tenantId).json") -Raw | ConvertFrom-Json
        $ownership.Policies.'NSP-BASE-GEO-01'.AppliedHash | Should -Not -Be (Get-PlanItem $s.Plan 'NSP-BASE-GEO-01').DesiredHash
    }

    It 'waits out propagation lag instead of recording the pre-update policy' {
        $s = Get-Scenario 'lag' -Approve 'NSP-BASE-GEO-01'
        $s.Fake.StaleReads = 2
        $summary = @(Invoke-Scenario $s)
        $summary[0].Result | Should -Be 'Succeeded'
        (@((Get-Journal $s).Items)[0].Stages | Where-Object Name -eq 'ConfirmApplied').Message | Should -Match 'after 2 re-read'
        $ownership = Get-Content (Join-Path $s.Root ".nsp-conditionalaccess\ownership\$($script:tenantId).json") -Raw | ConvertFrom-Json
        $ownership.Policies.'NSP-BASE-GEO-01'.AppliedHash | Should -Be (Get-PlanItem $s.Plan 'NSP-BASE-GEO-01').DesiredHash
    }

    It 'says so when the policy still reads exactly as before the update' {
        $s = Get-Scenario 'never-visible' -Approve 'NSP-BASE-GEO-01'
        $s.Fake.StaleReads = 99
        $summary = @(Invoke-Scenario $s)
        $summary[0].Result | Should -Be 'NeedsReview'
        $summary[0].Notes | Should -Match 'still reads exactly as before'
    }

    It 'refuses a session for another tenant before touching anything' {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = 'another-tenant' } } -ModuleName NSP.M365.ConditionalAccess
        $s = Get-Scenario 'wrong-tenant' -Approve 'NSP-BASE-GEO-01'
        { Invoke-Scenario $s } | Should -Throw '*but this run is for*'
        $s.Fake.Writes.Count | Should -Be 0
    }

    It 'removes a session control the definition does not have when the adoption is approved' {
        $s = Get-Scenario 'remove-session' -Approve 'NSP-BASE-MFA-01'
        $id = (Get-PlanItem $s.Plan 'NSP-BASE-MFA-01').LiveObjectId
        $s.Fake.Policies[$id].Contains('sessionControls') | Should -BeTrue
        Invoke-Scenario $s | Out-Null
        $s.Fake.Policies[$id].Contains('sessionControls') | Should -BeFalse
        (Get-Journal $s).Status | Should -Be 'Completed'
    }
}
