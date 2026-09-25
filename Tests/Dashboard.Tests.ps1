# The dashboard: menu wiring, scripted navigation (prompts answered from a queue), the header,
# and the plan review loop. Uses a config root seeded from the dev-tenant fixtures.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; Import-NSPToolkitModule -Name 'NSP.Console' -SiblingFolder 'NSP-Console' }
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
    $script:tenantId = $script:inventory.TenantId

    function Initialize-ConfigRoot {
        param([switch]$NoInventory)
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        $registration = Join-Path $root "Config\Local\AppRegistrations\$($script:tenantId).json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $registration) -Force | Out-Null
        @{ TenantId = $script:tenantId; TenantDomain = $script:inventory.TenantDomain; ClientId = 'client-1' } | ConvertTo-Json | Set-Content $registration
        $profilePath = Join-Path $root "Config\Local\TenantProfiles\$($script:tenantId).json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $profilePath) -Force | Out-Null
        Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $profilePath
        if (-not $NoInventory) {
            $inventoryPath = Join-Path $root ".nsp-conditionalaccess\inventory\$($script:tenantId)\20260925-000000.json"
            New-Item -ItemType Directory -Path (Split-Path -Parent $inventoryPath) -Force | Out-Null
            Copy-Item (Join-Path $script:fixtures 'Inventory.json') $inventoryPath
        }
        @{ Root = $root; ProfilePath = $profilePath }
    }
    function Use-Answers {
        # Every Read-NSPChoice answers from this queue in order; $null means Q (back or quit).
        # Tables the dashboard prints are silenced.
        param([object[]]$Choice)
        Mock Out-Host { } -ModuleName NSP.M365.ConditionalAccess
        $script:answers = [System.Collections.Generic.Queue[object]]::new()
        foreach ($answer in $Choice) { $script:answers.Enqueue($answer) }
        Mock Read-NSPChoice { if ($script:answers.Count) { $script:answers.Dequeue() } else { $null } } -ModuleName NSP.M365.ConditionalAccess
    }
}

Describe 'Dashboard menu' {
    It 'gives every action a unique Id, a label, and a handler' {
        $menu = InModuleScope NSP.M365.ConditionalAccess { Get-NSPConditionalAccessDashboardMenu }
        $items = @($menu.Values | ForEach-Object { $_.Items })
        $items.Count | Should -BeGreaterThan 10
        @($items | ForEach-Object { $_.Id } | Select-Object -Unique).Count | Should -Be $items.Count
        foreach ($item in $items) {
            $item.Label | Should -Not -BeNullOrEmpty
            $item.Action | Should -BeOfType [scriptblock]
        }
    }
}

Describe 'Start-NSPConditionalAccess' {
    BeforeEach {
        Mock Read-NSPConditionalAccessText { '' } -ModuleName NSP.M365.ConditionalAccess
        $script:lines = [System.Collections.Generic.List[string]]::new()
        Mock Write-NSPConsoleLine { $script:lines.Add($Message) } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'shows the tenant and its state, and quits on Q' {
        $config = Initialize-ConfigRoot
        Use-Answers @($null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        ($script:lines -join "`n") | Should -Match ([regex]::Escape($script:tenantId))
        ($script:lines -join "`n") | Should -Match 'Profile: yes'
        ($script:lines -join "`n") | Should -Match 'not connected to this tenant'
    }

    It 'runs the chosen action with the latest inventory and the profile, then goes back' {
        $config = Initialize-ConfigRoot
        Mock Test-NSPConditionalAccessTenant { [pscustomobject]@{ Severity = 'Info'; Rule = 'X'; Subject = 'Y'; Message = 'Z' } } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('1', 'Preflight', $null, $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Should -Invoke Test-NSPConditionalAccessTenant -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter {
            $Inventory -like '*20260925-000000.json' -and $TenantProfile -eq $config.ProfilePath
        }
    }

    It 'explains what is missing instead of failing' {
        $config = Initialize-ConfigRoot -NoInventory
        Use-Answers @('3', 'Plan', $null, $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        ($script:lines -join "`n") | Should -Match 'No saved inventory yet'
    }
}

Describe 'Plan review' {
    BeforeEach {
        Mock Read-NSPConditionalAccessText { '' } -ModuleName NSP.M365.ConditionalAccess
        Mock Write-NSPConsoleLine { } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'records the decisions made item by item through the normal decision command' {
        $config = Initialize-ConfigRoot
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $script:inventory -TenantProfile $config.ProfilePath -ConfigRoot $config.Root -Save
        Use-Answers @('NSP-BASE-GEO-01', 'Approve', 'NSP-BASE-MFA-01', 'Skip', '<done>')
        $approved = InModuleScope NSP.M365.ConditionalAccess -Parameters @{ Path = $plan.Path } { param($Path) Invoke-NSPConditionalAccessPlanReview -PlanPath $Path }
        $approved | Should -Be 1
        $saved = Get-Content $plan.Path -Raw | ConvertFrom-Json
        (@($saved.Items | Where-Object ItemId -eq 'NSP-BASE-GEO-01')[0]).Decision | Should -Be 'Approved'
        (@($saved.Items | Where-Object ItemId -eq 'NSP-BASE-MFA-01')[0]).Decision | Should -Be 'Skipped'
    }
}
