# TAP-only security-information registration: the Registration tenant option, the TAP-only
# authentication strength as a planned prerequisite, the Temporary Access Pass preflight, and
# turning off the replaced policy. Runs against the dev tenant after its first live run.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:tenantId = (Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json).TenantId
    . (Join-Path $PSScriptRoot 'Support\Get-AppliedDevTenant.ps1')
    $script:tapCombinations = @('temporaryAccessPassOneTime', 'temporaryAccessPassMultiUse')

    function Get-TapState {
        param([string]$State = 'enabled', [bool]$IsUsableOnce = $false, [string[]]$Targets = @('all_users'))
        [pscustomobject]@{ Available = $true; State = $State; IsUsableOnce = $IsUsableOnce; DefaultLifetimeInMinutes = 60; IncludeTargets = @($Targets | ForEach-Object { [pscustomobject]@{ Id = $_; TargetType = 'group' } }) }
    }
    function Get-TapInventory {
        param($Tenant, $Tap = (Get-TapState))
        $inventory = Get-LiveInventory $Tenant
        $inventory | Add-Member -NotePropertyName TemporaryAccessPass -NotePropertyValue $Tap -Force
        $inventory
    }
    function Get-TapPlan {
        param($Tenant)
        New-NSPConditionalAccessDeploymentPlan -Inventory (Get-TapInventory $Tenant) -TenantProfile $Tenant.ProfilePath -ConfigRoot $Tenant.Root -Save
    }
    function Get-LatestRun { param($Tenant) (Get-ChildItem (Join-Path $Tenant.Root '.nsp-conditionalaccess\runs') -Recurse -Filter '*.json' | Sort-Object LastWriteTimeUtc | Select-Object -Last 1).FullName }
}

AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
}

Describe 'Definitions with an authentication strength or an option' {
    It 'ships both TAP registration variants without errors, each tied to a Registration value' {
        $definitions = @(Get-NSPConditionalAccessDefinition | Where-Object { $_['Id'] -like 'NSP-BASE-REG-*' })
        @($definitions | ForEach-Object { "$($_['Id'])=$($_['Option'])" }) | Should -Be @(
            'NSP-BASE-REG-01=Registration=TrustedLocations', 'NSP-BASE-REG-02=Registration=TapOutsideTrusted', 'NSP-BASE-REG-03=Registration=TapEverywhere',
            'NSP-BASE-REG-04=Registration=TrustedLocations,TapOutsideTrusted')
        @($definitions | Test-NSPConditionalAccessDefinition | Where-Object Severity -eq 'Error') | Should -BeNullOrEmpty
    }

    It 'rejects a strength combined with mfa, an unknown strength, and an unknown option' {
        $base = @{
            Id = 'NSP-TEST-TAP-01'; Name = 'Test'; Version = 1; DefaultState = 'reportOnly'
            Users = @{ IncludeUsers = @('All'); ExcludeUsers = @('{BreakGlass}') }
            Applications = @{ UserActions = @('urn:user:registersecurityinfo') }
        }
        $mixed = $base.Clone(); $mixed.Grant = @{ Operator = 'OR'; BuiltInControls = @('mfa'); AuthenticationStrength = '{Strength:TapOnly}' }
        (Test-NSPConditionalAccessDefinition -Definition $mixed).Message | Should -Match "cannot be combined with 'mfa'"
        $unknown = $base.Clone(); $unknown.Grant = @{ Operator = 'OR'; AuthenticationStrength = '{Strength:Fido}' }
        (Test-NSPConditionalAccessDefinition -Definition $unknown).Message | Should -Match "no strength 'Fido'"
        $option = $base.Clone(); $option.Grant = @{ Operator = 'OR'; BuiltInControls = @('mfa') }; $option.Option = 'Registration=Sometimes'
        (Test-NSPConditionalAccessDefinition -Definition $option).Rule | Should -Be 'Option'
    }

    It 'resolves the strength to its bound ID, with no built-in controls' {
        $tenantProfile = Get-Content (Join-Path $script:fixtures 'TenantProfile.json') -Raw | ConvertFrom-Json
        { Get-NSPConditionalAccessDefinition -Id 'NSP-BASE-REG-03' | Resolve-NSPConditionalAccessPolicy -TenantProfile $tenantProfile } | Should -Throw '*{Strength:TapOnly} has no authentication strength bound*'
        $tenantProfile | Add-Member -NotePropertyName AuthenticationStrengths -NotePropertyValue ([pscustomobject]@{ TapOnly = 'str-1' })
        $body = Get-NSPConditionalAccessDefinition -Id 'NSP-BASE-REG-03' | Resolve-NSPConditionalAccessPolicy -TenantProfile $tenantProfile
        $body.grantControls.authenticationStrength.id | Should -Be 'str-1'
        @($body.grantControls.builtInControls).Count | Should -Be 0
        $body.conditions.Contains('locations') | Should -BeFalse
    }
}

Describe 'The Registration option' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'plans REG-01 by default, and only the chosen TAP variant once set, with the office rule where it applies' {
        $t = Get-AppliedTenant 'option-default'
        $plan = Get-TapPlan $t
        @($plan.Items.ItemId | Where-Object { $_ -like 'NSP-BASE-REG-*' }) | Should -Be @('NSP-BASE-REG-01', 'NSP-BASE-REG-04')

        Set-NSPConditionalAccessTenantOption -TenantProfile $t.ProfilePath -Registration TapOutsideTrusted -Confirm:$false | Out-Null
        @((Get-TapPlan $t).Items.ItemId | Where-Object { $_ -like 'NSP-BASE-REG-*' }) | Should -Be @('NSP-BASE-REG-02', 'NSP-BASE-REG-04')
        $office = (Get-PlanItem (Get-TapPlan $t) 'NSP-BASE-REG-04').DesiredBody
        $office.conditions.locations.includeLocations | Should -Be @('AllTrusted')
        $office.grantControls.builtInControls | Should -Be @('mfa')

        (Set-NSPConditionalAccessTenantOption -TenantProfile $t.ProfilePath -Registration TapEverywhere -Confirm:$false).Registration | Should -Be 'TapEverywhere'
        $plan = Get-TapPlan $t
        @($plan.Items.ItemId | Where-Object { $_ -like 'NSP-BASE-REG-*' }) | Should -Be @('NSP-BASE-REG-03')
        (Get-PlanItem $plan 'NSP-BASE-REG-03').Action | Should -Be 'PendingPrerequisite'
        @((Get-PlanItem $plan 'NSP-BASE-REG-03').DependsOn) | Should -Be @('strength:TapOnly')
        Get-PlanItem $plan 'group:ExternalRegistration' | Should -BeNullOrEmpty -Because 'only REG-01 needs the ExternalRegistration group'
    }
}

Describe 'TAP-only registration end to end' {
    BeforeAll {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $script:t = Get-AppliedTenant 'tap-everywhere'
        Set-NSPConditionalAccessTenantOption -TenantProfile $script:t.ProfilePath -Registration TapEverywhere -Confirm:$false | Out-Null
    }

    It '1. creates the TAP-only strength and binds it into the profile' {
        $plan = Get-TapPlan $script:t
        (Get-PlanItem $plan 'strength:TapOnly').Action | Should -Be 'CreateAuthenticationStrength'
        @(Invoke-ApprovedItem $script:t $plan 'strength:TapOnly')[0].Result | Should -Be 'Succeeded'
        $strength = @($script:t.Fake.Strengths.Values)[0]
        @($strength.allowedCombinations) | Should -Be $script:tapCombinations
        (Get-Content $script:t.ProfilePath -Raw | ConvertFrom-Json).AuthenticationStrengths.TapOnly | Should -Be $strength.id
        $script:strengthId = $strength.id
        $script:strengthRun = Get-LatestRun $script:t
    }

    It '2. creates NSP-BASE-REG-03 in report-only, requiring the strength, sent as Graph expects' {
        $plan = Get-TapPlan $script:t
        (Get-PlanItem $plan 'NSP-BASE-REG-03').Action | Should -Be 'Create'
        $script:t.Fake.Bodies.Clear()
        @(Invoke-ApprovedItem $script:t $plan 'NSP-BASE-REG-03')[0].Result | Should -Be 'Succeeded'
        $sent = $script:t.Fake.Bodies[0] | ConvertFrom-Json -AsHashtable
        $sent.grantControls.authenticationStrength.id | Should -Be $script:strengthId
        , $sent.grantControls.builtInControls | Should -BeOfType [object[]] -Because 'an empty list must stay a JSON array'
        $sent.state | Should -Be 'enabledForReportingButNotEnforced'
        (Get-PlanItem (Get-TapPlan $script:t) 'NSP-BASE-REG-03').Action | Should -Be 'NoChange'
    }

    It '3. will not undo the strength while a policy uses it' {
        $undo = New-NSPConditionalAccessUndoPlan -Run $script:strengthRun -Save -ConfigRoot $script:t.Root
        (Get-PlanItem $undo 'undo:strength:TapOnly').Action | Should -Be 'UndoCreateAuthenticationStrength'
        { Invoke-ApprovedItem $script:t $undo 'undo:strength:TapOnly' } | Should -Throw '*is used by: NSP-BASE-REG-03*Nothing was deleted*'
        $script:t.Fake.Strengths.Contains($script:strengthId) | Should -BeTrue
    }

    It '4. blocks promotion while the Temporary Access Pass method is off, and warns about one-time-only passes' {
        $off = New-NSPConditionalAccessPromotionPlan -Inventory (Get-TapInventory $script:t (Get-TapState -State 'disabled')) -TenantProfile $script:t.ProfilePath -DefinitionId 'NSP-BASE-REG-03' -MinimumSoakDays 0 -ConfigRoot $script:t.Root
        $off.Items[0].Action | Should -Be 'PromotionBlocked'
        $off.Items[0].Reason | Should -Match 'TapMethodDisabled'
        $once = New-NSPConditionalAccessPromotionPlan -Inventory (Get-TapInventory $script:t (Get-TapState -IsUsableOnce $true)) -TenantProfile $script:t.ProfilePath -DefinitionId 'NSP-BASE-REG-03' -MinimumSoakDays 0 -ConfigRoot $script:t.Root
        $once.Items[0].Action | Should -Be 'PromoteState'
        @($once.Items[0].Warnings) -join ' ' | Should -Match 'TapOneTimeOnly'
    }
}

Describe 'Binding an existing TAP-only strength' {
    It 'binds a custom strength with exactly the TAP combinations instead of creating one, and undo only unbinds it' {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $t = Get-AppliedTenant 'tap-bind'
        $t.Fake.Strengths['str-existing'] = @{ id = 'str-existing'; displayName = 'Helpdesk TAP'; policyType = 'custom'; allowedCombinations = @('temporaryAccessPassMultiUse', 'temporaryAccessPassOneTime') }
        Set-NSPConditionalAccessTenantOption -TenantProfile $t.ProfilePath -Registration TapOutsideTrusted -Confirm:$false | Out-Null
        $plan = Get-TapPlan $t
        (Get-PlanItem $plan 'bindstrength:TapOnly').Action | Should -Be 'BindAuthenticationStrength'
        Get-PlanItem $plan 'strength:TapOnly' | Should -BeNullOrEmpty
        @(Invoke-ApprovedItem $t $plan 'bindstrength:TapOnly')[0].Result | Should -Be 'Succeeded'
        (Get-Content $t.ProfilePath -Raw | ConvertFrom-Json).AuthenticationStrengths.TapOnly | Should -Be 'str-existing'

        $undo = New-NSPConditionalAccessUndoPlan -Run (Get-LatestRun $t) -Save -ConfigRoot $t.Root
        (Get-PlanItem $undo 'undo:bindstrength:TapOnly').Action | Should -Be 'UndoBind'
        @(Invoke-ApprovedItem $t $undo 'undo:*')[0].Result | Should -Be 'Succeeded'
        $t.Fake.Strengths.Contains('str-existing') | Should -BeTrue
        (Get-Content $t.ProfilePath -Raw | ConvertFrom-Json).AuthenticationStrengths.PSObject.Properties['TapOnly'] | Should -BeNullOrEmpty
    }
}

Describe 'Temporary Access Pass preflight' {
    BeforeAll {
        $script:inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
        $script:profileFor = {
            param([string]$Registration)
            $p = Get-Content (Join-Path $script:fixtures 'TenantProfile.json') -Raw | ConvertFrom-Json
            if ($Registration) { $p | Add-Member -NotePropertyName Options -NotePropertyValue ([pscustomobject]@{ Registration = $Registration }) -Force }
            $p
        }
        function Get-TapFinding {
            param($Tap, [string]$Registration)
            $inventory = $script:inventory | ConvertTo-Json -Depth 32 | ConvertFrom-Json
            if ($Tap) { $inventory | Add-Member -NotePropertyName TemporaryAccessPass -NotePropertyValue $Tap }
            @(Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile (& $script:profileFor $Registration) | Where-Object { $_.Subject -eq 'Temporary Access Pass' -or $_.Rule -like '*Strength*' })
        }
    }

    It 'says nothing about TAP while registration uses trusted locations' {
        Get-TapFinding (Get-TapState -State 'disabled') | Should -BeNullOrEmpty
    }

    It 'reports a disabled method as an error, and one-time-only or partial targeting as warnings' {
        (Get-TapFinding (Get-TapState -State 'disabled') 'TapEverywhere' | Where-Object Rule -eq 'TapMethodDisabled').Severity | Should -Be 'Error'
        @(Get-TapFinding (Get-TapState -IsUsableOnce $true -Targets 'g-helpdesk') 'TapOutsideTrusted' | ForEach-Object Rule | Sort-Object) |
            Should -Be @('MissingStrength', 'TapNotForAllUsers', 'TapOneTimeOnly')
        (Get-TapFinding $null 'TapEverywhere' | Where-Object Rule -eq 'TapMethodUnverified').Severity | Should -Be 'Warning'
    }
}

Describe 'Turning off a replaced policy' {
    It 'lists the owned REG-01 as Deselected, and a Disabled promotion turns it off' {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $t = Get-AppliedTenant 'tap-deselect'
        $legacy = @($t.Fake.Policies.Values | Where-Object displayName -eq 'Register Security Information - ONLY trusted locations')[0]
        $hash = InModuleScope NSP.M365.ConditionalAccess -Parameters @{ P = $legacy } { param($P) Get-NSPConditionalAccessPolicyHash -Canonical (ConvertTo-NSPConditionalAccessCanonicalPolicy -Policy $P) }
        InModuleScope NSP.M365.ConditionalAccess -Parameters @{ Id = $legacy.id; Hash = $hash; Root = $t.Root; Tenant = $script:tenantId } {
            param($Id, $Hash, $Root, $Tenant)
            Write-NSPConditionalAccessOwnership -TenantId $Tenant -DefinitionId 'NSP-BASE-REG-01' -ObjectId $Id -AppliedHash $Hash -AppliedVersion 1 -RunId 'manual' -ConfigRoot $Root
        }
        Set-NSPConditionalAccessTenantOption -TenantProfile $t.ProfilePath -Registration TapEverywhere -Confirm:$false | Out-Null
        $item = Get-PlanItem (Get-TapPlan $t) 'NSP-BASE-REG-01'
        $item.Action | Should -Be 'Deselected'
        $item.Decision | Should -Be 'NotActionable'
        $item.Reason | Should -Match 'Registration = TapEverywhere.*-TargetState Disabled'

        $off = New-NSPConditionalAccessPromotionPlan -Inventory (Get-TapInventory $t) -TenantProfile $t.ProfilePath -TargetState Disabled -DefinitionId 'NSP-BASE-REG-01' -ConfigRoot $t.Root -Save
        $off.Items[0].Action | Should -Be 'PromoteState'
        $off.Items[0].DesiredBody.state | Should -Be 'disabled'
        @(Invoke-ApprovedItem $t $off 'NSP-BASE-REG-01')[0].Result | Should -Be 'Succeeded'
        $t.Fake.Policies[$legacy.id].state | Should -Be 'disabled'
    }
}
