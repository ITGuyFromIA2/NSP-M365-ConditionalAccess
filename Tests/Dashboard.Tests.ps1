# The dashboard: the main screen, tasks, keys (N, S, C, I, H, A), the proactive inventory, the plan
# review, and a guided two-pass deployment. Prompts are answered from a queue; output is captured
# as text. Uses a config root seeded from the dev-tenant fixtures.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; Import-NSPToolkitModule -Name 'NSP.Console' -MinimumVersion '0.1.1' }
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
    $script:tenantId = $script:inventory.TenantId
    # A stand-in to mock where the Graph SDK is not installed.
    if (-not (Get-Command Get-MgContext -ErrorAction SilentlyContinue)) { function global:Get-MgContext { } }

    function Initialize-ConfigRoot {
        param([switch]$NoInventory, [switch]$NoTenant)
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $profilePath = Join-Path $root "Config\Local\TenantProfiles\$($script:tenantId).json"
        if (-not $NoTenant) {
            $registration = Join-Path $root "Config\Local\AppRegistrations\$($script:tenantId).json"
            New-Item -ItemType Directory -Path (Split-Path -Parent $registration) -Force | Out-Null
            @{ TenantId = $script:tenantId; TenantDomain = $script:inventory.TenantDomain; ClientId = 'client-1' } | ConvertTo-Json | Set-Content $registration
            New-Item -ItemType Directory -Path (Split-Path -Parent $profilePath) -Force | Out-Null
            Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $profilePath
            if (-not $NoInventory) { Add-Inventory $root '20260925-000000' }
        }
        @{ Root = $root; ProfilePath = $profilePath }
    }
    function Add-Inventory {
        param([string]$Root, [string]$Name)
        $path = Join-Path $Root ".nsp-conditionalaccess\inventory\$($script:tenantId)\$Name.json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
        Copy-Item (Join-Path $script:fixtures 'Inventory.json') $path
        $path
    }
    function Use-Answers {
        # Every menu answers from this queue in order, with the chosen value; $null means Q.
        param([object[]]$Choice)
        Mock Out-Host { } -ModuleName NSP.M365.ConditionalAccess
        Mock Clear-NSPConsole { } -ModuleName NSP.M365.ConditionalAccess
        Mock Set-NSPConsoleMaximized { } -ModuleName NSP.M365.ConditionalAccess
        $script:answers = [System.Collections.Generic.Queue[object]]::new()
        foreach ($answer in $Choice) { $script:answers.Enqueue($answer) }
        $next = { if ($script:answers.Count) { $script:answers.Dequeue() } else { $null } }
        Mock Read-NSPMenu $next -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPChoice $next -ModuleName NSP.M365.ConditionalAccess
    }
    function Use-Output {
        # Captures what the dashboard writes, as plain text lines.
        $script:lines = [System.Collections.Generic.List[string]]::new()
        Mock Write-NSPConsoleLine { $script:lines.Add($Message) } -ModuleName NSP.M365.ConditionalAccess
        Mock Write-NSPConsoleHeader { $script:lines.Add("$Title | $Subtitle") } -ModuleName NSP.M365.ConditionalAccess
        Mock Write-NSPConsoleRule { $script:lines.Add("-- $Title") } -ModuleName NSP.M365.ConditionalAccess
        Mock Write-NSPConsoleSegment {
            $script:lines.Add((@($Segment | ForEach-Object {
                            if ($_ -is [string]) { $_ }
                            elseif ($_ -is [System.Collections.IList]) { if ($_.Count -gt 2) { ([string]$_[0]).PadRight([int]$_[2]) } else { [string]$_[0] } }
                            else { [string]$_.Text }
                        }) -join ''))
        } -ModuleName NSP.M365.ConditionalAccess
    }
    function Get-Screen { $script:lines -join "`n" }
    function Use-ToolSession {
        $tenantId = $script:tenantId
        Mock Get-MgContext { [pscustomobject]@{ TenantId = $tenantId; ClientId = 'client-1'; Account = 'admin@contoso.example' } } -ModuleName NSP.M365.ConditionalAccess
    }
}

Describe 'Dashboard definition' {
    It 'gives every task and every All tools item an Id, a label, a help line, and a handler' {
        $tasks = @(InModuleScope NSP.M365.ConditionalAccess { Get-NSPConditionalAccessDashboardTask })
        $menu = InModuleScope NSP.M365.ConditionalAccess { Get-NSPConditionalAccessDashboardMenu }
        $items = @($tasks) + @($menu.Values | ForEach-Object { $_.Items } | ForEach-Object { [pscustomobject]$_ })
        $tasks.Count | Should -Be 11
        @($tasks | ForEach-Object { $_.Id }) | Should -Contain 'HomeCountries'
        @($items | ForEach-Object { $_.Id } | Select-Object -Unique).Count | Should -Be $items.Count
        foreach ($item in $items) {
            $item.Label | Should -Not -BeNullOrEmpty
            $item.Help | Should -Not -BeNullOrEmpty -Because "$($item.Id) needs a help line"
            $item.Action | Should -BeOfType [scriptblock]
        }
        foreach ($category in $menu.Values) { $category.Help | Should -Not -BeNullOrEmpty }
    }
}

Describe 'Start-NSPConditionalAccess' {
    BeforeEach {
        Mock Read-NSPConditionalAccessText { '' } -ModuleName NSP.M365.ConditionalAccess
        Use-Output
    }

    It 'records a permanent home country group through the dashboard without changing membership' {
        $config = Initialize-ConfigRoot
        Mock Read-NSPConditionalAccessText { 'Japan residents' } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPConditionalAccessCountry { @('US', 'JP') } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPConfirm { $false } -ModuleName NSP.M365.ConditionalAccess
        Mock Select-NSPConditionalAccessDirectoryObject { [pscustomobject]@{ Id = '00000000-0000-4000-8000-000000000101'; Label = 'Japan residents' } } -ModuleName NSP.M365.ConditionalAccess
        Mock Invoke-NSPConditionalAccessGuidedDeployment { } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('HomeCountries', 'Add', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        $entry = Get-NSPConditionalAccessHomeCountryGroup $config.ProfilePath
        $entry.Countries | Should -Be @('US', 'JP')
        $entry.Ids | Should -Be @('00000000-0000-4000-8000-000000000101')
        Should -Invoke Invoke-NSPConditionalAccessGuidedDeployment -Times 1 -Exactly -ModuleName NSP.M365.ConditionalAccess
    }
    It 'returns cleanly from change or retire when there are no home groups' {
        foreach ($action in 'Change', 'Retire') {
            $config = Initialize-ConfigRoot
            Use-Answers @('HomeCountries', $action, $null)
            Start-NSPConditionalAccess -ConfigRoot $config.Root
        }
        Should -Invoke Read-NSPMenu -Times 0 -Exactly -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Prompt -eq 'Home group' }
        Get-Screen | Should -Match 'No active home country groups'
    }
    It 'records a combined standing allowance from the travel task' {
        $config = Initialize-ConfigRoot
        Mock Read-NSPConditionalAccessText { 'Pacific travel' } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPConditionalAccessCountry { @('US', 'JP', 'CA') } -ModuleName NSP.M365.ConditionalAccess
        Mock Invoke-NSPConditionalAccessGuidedDeployment { } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('Travel', 'Allowance', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        $entry = Get-NSPConditionalAccessTravel $config.ProfilePath
        $entry.Kind | Should -Be Allowance
        $entry.PolicyId | Should -Be NSP-TRAVEL-SET-01
        $entry.Countries | Should -Be 'JP, CA'
    }
    It 'draws the dashboard: tenant, session, every policy''s status, and what needs attention; quits on Q' {
        $config = Initialize-ConfigRoot
        Use-Answers @($null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        $screen = Get-Screen
        $screen | Should -Match ([regex]::Escape($script:inventory.TenantDomain))
        $screen | Should -Match 'not signed in \(C to sign in\)'
        $screen | Should -Match 'built, hybrid'
        $screen | Should -Match 'BASE-GEO-01\s+Found, not adopted'
        $screen | Should -Match 'ADMIN-MFA-01\s+Not deployed'
        $screen | Should -Match 'LockoutRisk: Only Allow Access from USA'
        Should -Invoke Clear-NSPConsole -ModuleName NSP.M365.ConditionalAccess -Because 'the main screen is redrawn from a clear screen'
    }

    It 'does not count a session through another app as connected' {
        $config = Initialize-ConfigRoot
        $tenantId = $script:tenantId
        Mock Get-MgContext { [pscustomobject]@{ TenantId = $tenantId; ClientId = '14d82eec-204b-4c2f-b7e8-296a70dab67e'; Account = 'admin@contoso.example' } } -ModuleName NSP.M365.ConditionalAccess
        Mock Get-NSPConditionalAccessInventory { throw 'should not inventory through another app' } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @($null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Get-Screen | Should -Match 'signed in through another app \(C to fix\)'
    }

    It 'takes an inventory when it opens signed in, and again after a run changed the tenant' {
        $config = Initialize-ConfigRoot
        Use-ToolSession
        $root = $config.Root
        $tenantId = $script:tenantId
        Mock Get-NSPConditionalAccessInventory { [pscustomobject]@{ Policies = @(1, 2); NamedLocations = @(1) } } -ModuleName NSP.M365.ConditionalAccess
        # The health check stands in for any action that runs something: it writes a run journal.
        Mock Test-NSPConditionalAccessTenant {
            $folder = Join-Path $root ".nsp-conditionalaccess\runs\$tenantId"
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            @{ RunId = 'r1'; Status = 'Completed'; Items = @() } | ConvertTo-Json | Set-Content (Join-Path $folder 'r1.json')
        } -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Inventory -is [string] }
        Use-Answers @('Health', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Should -Invoke Get-NSPConditionalAccessInventory -Times 2 -Exactly -ModuleName NSP.M365.ConditionalAccess
        Should -Invoke Write-NSPConsoleHeader -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Title -eq 'Updating the inventory' } -Because 'a refresh says so on a cleared screen before the dashboard is redrawn'
    }

    It 'sets up a new tenant from N: registers, signs in as the tool''s app, inventories, and builds the profile' {
        $config = Initialize-ConfigRoot -NoTenant
        $root = $config.Root
        $tenantId = $script:tenantId
        $domain = $script:inventory.TenantDomain
        Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess
        Mock Register-NSPConditionalAccessAppRegistration {
            if ($Execute) {
                $record = Join-Path $root "Config\Local\AppRegistrations\$tenantId.json"
                New-Item -ItemType Directory -Path (Split-Path -Parent $record) -Force | Out-Null
                @{ TenantId = $tenantId; TenantDomain = $domain; ClientId = 'client-1' } | ConvertTo-Json | Set-Content $record
            }
            [pscustomobject]@{ Status = $(if ($Execute) { 'Registered' } else { 'PlanOnly' }); TenantId = $tenantId; TenantDomain = $domain; AppName = 'x'; ClientId = 'client-1'; Actions = @('CreateApp'); Message = '' }
        } -ModuleName NSP.M365.ConditionalAccess
        Mock Connect-NSPConditionalAccessGraph { } -ModuleName NSP.M365.ConditionalAccess
        Use-ToolSession
        $fixtures = $script:fixtures
        Mock Get-NSPConditionalAccessInventory {
            $path = Join-Path $root ".nsp-conditionalaccess\inventory\$tenantId\20261001-000000.json"
            New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
            Copy-Item (Join-Path $fixtures 'Inventory.json') $path
            [pscustomobject]@{ Policies = @(); NamedLocations = @() }
        } -ModuleName NSP.M365.ConditionalAccess
        Mock New-NSPConditionalAccessTenantProfile { [pscustomobject]@{ Path = 'profile.json' } } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('<new>', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root

        Should -Invoke Register-NSPConditionalAccessAppRegistration -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Execute }
        Should -Invoke Connect-NSPConditionalAccessGraph -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Tenant -eq $tenantId }
        Should -Invoke Get-NSPConditionalAccessInventory -Times 1 -Exactly -ModuleName NSP.M365.ConditionalAccess
        Should -Invoke New-NSPConditionalAccessTenantProfile -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Interactive -and $Inventory -like '*20261001-000000.json' }
    }

    It 'signs in as the tool''s app from N when the app is already registered (seen live)' {
        $config = Initialize-ConfigRoot -NoTenant
        $root = $config.Root
        $tenantId = $script:tenantId
        $domain = $script:inventory.TenantDomain
        $record = Join-Path $root "Config\Local\AppRegistrations\$tenantId.json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $record) -Force | Out-Null
        @{ TenantId = $tenantId; TenantDomain = $domain; ClientId = 'client-1' } | ConvertTo-Json | Set-Content $record
        Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess
        Mock Register-NSPConditionalAccessAppRegistration {
            [pscustomobject]@{ Status = 'AlreadyRegistered'; TenantId = $tenantId; TenantDomain = $domain; AppName = 'x'; ClientId = 'client-1'; Actions = @(); Message = '' }
        } -ModuleName NSP.M365.ConditionalAccess
        Mock Connect-NSPConditionalAccessGraph { } -ModuleName NSP.M365.ConditionalAccess
        Mock Get-NSPConditionalAccessInventory { [pscustomobject]@{ Policies = @(); NamedLocations = @() } } -ModuleName NSP.M365.ConditionalAccess
        Use-ToolSession
        Use-Answers @('<new>', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Should -Invoke Connect-NSPConditionalAccessGraph -Times 1 -Exactly -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Tenant -eq $tenantId }
        Should -Invoke Get-NSPConditionalAccessInventory -Times 1 -ModuleName NSP.M365.ConditionalAccess
    }

    It 'tries the sign-in once more when a new app is not ready, and says what to do next if it still fails' {
        $config = Initialize-ConfigRoot -NoTenant
        $tenantId = $script:tenantId
        $domain = $script:inventory.TenantDomain
        Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess
        Mock Start-Sleep { } -ModuleName NSP.M365.ConditionalAccess
        Mock Register-NSPConditionalAccessAppRegistration {
            [pscustomobject]@{ Status = $(if ($Execute) { 'Registered' } else { 'PlanOnly' }); TenantId = $tenantId; TenantDomain = $domain; AppName = 'x'; ClientId = 'client-1'; Actions = @('CreateApp'); Message = '' }
        } -ModuleName NSP.M365.ConditionalAccess
        Mock Connect-NSPConditionalAccessGraph { throw 'AADSTS700016: Application not found in the directory.' } -ModuleName NSP.M365.ConditionalAccess
        Mock Get-NSPConditionalAccessInventory { throw 'should not inventory without the tool''s app' } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('<new>', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Should -Invoke Connect-NSPConditionalAccessGraph -Times 2 -Exactly -ModuleName NSP.M365.ConditionalAccess
        Get-Screen | Should -Match 'trying once more'
        Get-Screen | Should -Match 'Next: press C'
    }

    It 'offers sign-in first in Connection for a registered tenant, and signs in again after a repair' {
        $config = Initialize-ConfigRoot
        $tenantId = $script:tenantId
        Mock Register-NSPConditionalAccessAppRegistration {
            [pscustomobject]@{ Status = $(if ($Execute) { 'Repaired' } else { 'PlanOnly' }); TenantId = $tenantId; TenantDomain = 'contoso.example'; AppName = 'x'; ClientId = 'client-1'; Actions = @('GrantConsent'); Message = '' }
        } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess
        Mock Connect-NSPConditionalAccessGraph { } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('<connection>', 'Register', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Should -Invoke Connect-NSPConditionalAccessGraph -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Tenant -eq $tenantId }
        Should -Invoke Read-NSPMenu -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Prompt -eq 'Connection' -and $Choices[0].Value -eq 'Connect' } -Because 'a registered tenant signs in first'
    }

    It 'runs a task with the latest inventory and the profile, explaining each finding' {
        $config = Initialize-ConfigRoot
        Mock Test-NSPConditionalAccessTenant { [pscustomobject]@{ Severity = 'Error'; Rule = 'LockoutRisk'; Subject = 'Y'; Message = 'Z' } } -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Inventory -is [string] }
        Use-Answers @('Health', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Should -Invoke Test-NSPConditionalAccessTenant -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter {
            $Inventory -like '*20260925-000000.json' -and $TenantProfile -eq $config.ProfilePath
        }
        Get-Screen | Should -Match 'What to do: An On block policy reaches a breakglass account'
    }

    It 'explains what is missing instead of failing' {
        $config = Initialize-ConfigRoot -NoInventory
        Use-Answers @('Deploy', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Get-Screen | Should -Match 'No saved inventory yet\. Sign in \(C\)'
    }

    It 'opens All tools by category and runs an item there' {
        $config = Initialize-ConfigRoot
        Mock Test-NSPConditionalAccessTenant { } -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Inventory -is [string] }
        Use-Answers @('<all>', '1', 'Preflight', $null, $null, $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Should -Invoke Test-NSPConditionalAccessTenant -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Inventory -is [string] }
    }

    It 'lays out the pieces and maps every policy in plain words' {
        $config = Initialize-ConfigRoot
        Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('<guide>', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        $screen = Get-Screen
        $screen | Should -Match '2\. Tenant profile'
        $screen | Should -Match 'NSP-BASE-MFA-01 Require MFA from non-trusted locations'
        $screen | Should -Match 'Where\s+anywhere except trusted locations \(the office\)'
        $screen | Should -Match 'Policies.NSP-BASE-MFA-01\.psd1'
    }
}

Describe 'Trusted locations task' {
    BeforeEach {
        Use-Output
        Mock Read-NSPConditionalAccessText { 'NetSys office' } -ModuleName NSP.M365.ConditionalAccess
        Mock Invoke-NSPConditionalAccessPlanReview { 0 } -ModuleName NSP.M365.ConditionalAccess
        Mock New-NSPConditionalAccessTrustedLocationPlan { [pscustomobject]@{ Path = 'plan.json' } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'offers this computer''s public IP, warns whose address it is, and plans it under the name given' {
        $config = Initialize-ConfigRoot
        Mock Get-NSPConditionalAccessPublicAddress { [pscustomobject]@{ IP = '203.0.113.50'; Source = 'https://api.ipify.org' } } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('TrustedLocations', '<here>', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Get-Screen | Should -Match 'This computer''s public IP: 203\.0\.113\.50'
        Should -Invoke Read-NSPMenu -ModuleName NSP.M365.ConditionalAccess -ParameterFilter {
            $Prompt -eq 'Which location?' -and @($Choices | Where-Object { $_.Value -eq '<here>' -and $_.Help -match 'NetSys''s address' }).Count
        }
        Should -Invoke New-NSPConditionalAccessTrustedLocationPlan -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Name -eq 'NetSys office' -and @($AddRange) -join ',' -eq '203.0.113.50' }
    }

    It 'does not offer it when the address is already in a location, or cannot be looked up' {
        $config = Initialize-ConfigRoot
        Mock Get-NSPConditionalAccessPublicAddress { [pscustomobject]@{ IP = '192.0.2.1'; Source = 'x' } } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('TrustedLocations', $null, $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Get-Screen | Should -Match 'already in: location-001, location-002'
        Should -Invoke Read-NSPMenu -ModuleName NSP.M365.ConditionalAccess -Times 0 -ParameterFilter { @($Choices | Where-Object { $_.Value -eq '<here>' }).Count }
        Mock Get-NSPConditionalAccessPublicAddress { $null } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('TrustedLocations', $null, $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Get-Screen | Should -Match 'could not be looked up'
    }

    It 'looks the address up from the next service when one fails, and returns nothing when all fail' {
        $script:asked = [System.Collections.Generic.List[string]]::new()
        Mock Invoke-RestMethod { $script:asked.Add($Uri); if ($Uri -like '*ipify*') { throw 'unreachable' } "198.51.100.9`n" } -ModuleName NSP.M365.ConditionalAccess
        $found = InModuleScope NSP.M365.ConditionalAccess { Get-NSPConditionalAccessPublicAddress -TimeoutSeconds 1 }
        $found.IP | Should -Be '198.51.100.9'
        $found.Source | Should -Be 'https://ifconfig.me/ip'
        Mock Invoke-RestMethod { 'not an address' } -ModuleName NSP.M365.ConditionalAccess
        InModuleScope NSP.M365.ConditionalAccess { Get-NSPConditionalAccessPublicAddress -TimeoutSeconds 1 } | Should -BeNullOrEmpty
    }
}

Describe 'Change who a policy applies to' {
    BeforeEach { Use-Output }

    It 'leaves a group out of one policy, records it in the profile, and plans only that policy' {
        $config = Initialize-ConfigRoot
        $group = @($script:inventory.Groups | Where-Object { $_.displayName } | Sort-Object displayName)[0]
        $script:typed = [System.Collections.Generic.Queue[string]]::new(); $group.displayName, '' | ForEach-Object { $script:typed.Enqueue($_) }
        Mock Read-NSPConditionalAccessText { if ($script:typed.Count) { $script:typed.Dequeue() } else { '' } } -ModuleName NSP.M365.ConditionalAccess
        Mock Invoke-NSPConditionalAccessPlanReview { $script:reviewed = @($Focus); 0 } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('Targets', 'NSP-BASE-GEO-01', 'ExcludeGroups', [pscustomobject]@{ Id = $group.id; Label = $group.displayName }, 'Plan', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root

        $added = @(Get-NSPConditionalAccessPolicyTarget -TenantProfile $config.ProfilePath -PolicyId 'NSP-BASE-GEO-01' | Where-Object Field -eq 'ExcludeGroups')
        $added.Id | Should -Be $group.id
        $script:reviewed | Should -Be @('NSP-BASE-GEO-01')
        Get-Screen | Should -Match "left out\s+$([regex]::Escape($group.displayName))"
    }
}

Describe 'Bulk add task' {
    BeforeEach {
        Use-Output
        $tenantId = $script:tenantId
        Mock Get-NSPConditionalAccessCoverage {
            $target = { param($id, $name) [pscustomobject]@{ TargetGroup = [pscustomobject]@{ Id = $id; DisplayName = $name }; TargetProblem = $null; OnPremTargetGroup = [pscustomobject]@{ Identity = "S-$name"; Name = $name } } }
            [pscustomobject]@{
                TenantId = $tenantId; TenantDomain = 'contoso.example'; CapturedAtUtc = (Get-Date).ToString('o'); TargetSlot = $TargetSlot
                Settings = [pscustomobject]@{ MaxAdds = 2; MaxAddsPercent = 10 }; Notes = @()
                ActiveDirectory = [pscustomobject]@{
                    Evaluated = $true; Errors = @(); UsersEvaluated = 3; TargetGroup = [pscustomobject]@{ Identity = 'S-1001'; Name = 'Group-EnableO365MFA' }
                    Targets = [pscustomobject]@{
                        EnableMFA = [pscustomobject]@{ Identity = 'S-1001'; Name = 'Group-EnableO365MFA' }
                        RestrictExternal = [pscustomobject]@{ Identity = 'S-1002'; Name = 'Group-RestrictExternalAccess' }
                        MFACatchAll = [pscustomobject]@{ Identity = 'S-1003'; Name = 'Group-MFACatchAll' }
                    }
                    Uncovered = @(
                        [pscustomobject]@{ ObjectGuid = 'g-dee'; SamAccountName = 'dee'; UserPrincipalName = 'dee@contoso.example'; DisplayName = 'Dee'; InEntra = $true }
                        [pscustomobject]@{ ObjectGuid = 'g-kiosk'; SamAccountName = 'kiosk01'; UserPrincipalName = $null; DisplayName = 'Kiosk'; InEntra = $false }
                    )
                }
                Cloud = [pscustomobject]@{
                    Evaluated = $true; Errors = @(); UsersEvaluated = 40; TargetProblem = $null; CoverageGroupIds = @('g1')
                    TargetGroup = [pscustomobject]@{ Id = 'g-mfa-az'; DisplayName = 'Group-EnableO365MFA_azure' }
                    OnPremTargetGroup = $null; SyncedUncovered = @()
                    Targets = [pscustomobject]@{
                        EnableMFA = & $target 'g-mfa-az' 'Group-EnableO365MFA_azure'
                        RestrictExternal = & $target 'g-res-az' 'Group-RestrictExternalAccess_azure'
                        MFACatchAll = & $target 'g-catch-az' 'Group-MFACatchAll_azure'
                    }
                    Admins = @([pscustomobject]@{ Id = 'u9'; UserPrincipalName = 'it-admin@contoso.example'; DisplayName = 'IT Admin'; Roles = @('GlobalAdministrator') })
                    Uncovered = @(
                        [pscustomobject]@{ Id = 'u1'; UserPrincipalName = 'ana@acquired.example'; DisplayName = 'Ana' }
                        [pscustomobject]@{ Id = 'u2'; UserPrincipalName = 'ben@acquired.example'; DisplayName = 'Ben' }
                        [pscustomobject]@{ Id = 'u3'; UserPrincipalName = 'cy@contoso.example'; DisplayName = 'Cy' }
                    )
                }
            }
        } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPConfirm { $Prompt -notlike 'Create it first*' } -ModuleName NSP.M365.ConditionalAccess
        Mock Invoke-NSPConditionalAccessDashboardRun { $script:ranPlan = $PlanPath; $script:ranConfirmed = [bool]$Confirmed; $true } -ModuleName NSP.M365.ConditionalAccess
        Mock Test-NSPConditionalAccessAdModule { $false } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'lists users by sign-in name with where they live, and sends each picked batch to its own group in one run' {
        $config = Initialize-ConfigRoot
        # Sorted list: 1 ana, 2 ben, 3 cy, 4 dee, 5 kiosk01. Batch one: ana and ben (ben picked,
        # unpicked, picked again) to EnableMFA. Batch two, from the three left: cy (now 1) to RestrictExternal.
        $script:typed = [System.Collections.Generic.Queue[string]]::new(); '1', '2', '2', '2', 'x', '', '1', '' | ForEach-Object { $script:typed.Enqueue($_) }
        Mock Read-NSPConditionalAccessText { if ($script:typed.Count) { $script:typed.Dequeue() } else { '' } } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPConfirm { if ($Prompt -like 'Pick some of them*') { $script:morePrompts++; $script:morePrompts -eq 1 } else { $Prompt -notlike 'Create it first*' } } -ModuleName NSP.M365.ConditionalAccess
        $script:morePrompts = 0
        Use-Answers @('BulkAdd', 'EnableMFA', 'RestrictExternal', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root

        $screen = Get-Screen
        $screen | Should -Match 'ana@acquired\.example\s+cloud-only\s+Ana'
        $screen | Should -Match 'dee@contoso\.example\s+synced\s+Dee'
        $screen | Should -Match 'kiosk01 \(no sign-in name\)\s+AD only\s+Kiosk\s+- no UPN in AD'
        $screen | Should -Match "'x' is not a number"
        $screen | Should -Not -Match 'by email domain'
        $screen | Should -Match '1 cloud-only admin\(s\) left out'
        $screen | Should -Match 'Next: "Find users without MFA coverage"'

        $script:ranConfirmed | Should -BeTrue -Because 'the one confirmation was the task''s own'
        $plan = Get-Content -LiteralPath $script:ranPlan -Raw | ConvertFrom-Json
        @($plan.Items | ForEach-Object { "$($_.ItemId)=$($_.DesiredBody.groupName)/$($_.Decision)" } | Sort-Object) | Should -Be @(
            'cloud:ana@acquired.example=Group-EnableO365MFA_azure/Approved'
            'cloud:ben@acquired.example=Group-EnableO365MFA_azure/Approved'
            'cloud:cy@contoso.example=Group-RestrictExternalAccess_azure/Approved')
        @($plan.Held).Count | Should -Be 0 -Because 'picked users lift the size rail (3 adds over a cap of 2)'
    }

    It 'adds AD users to the on-premises group of the chosen slot, and changes nothing when nothing is picked' {
        $config = Initialize-ConfigRoot
        $script:typed = [System.Collections.Generic.Queue[string]]::new(); '4', '5', '' | ForEach-Object { $script:typed.Enqueue($_) }
        Mock Read-NSPConditionalAccessText { if ($script:typed.Count) { $script:typed.Dequeue() } else { '' } } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('BulkAdd', 'MFACatchAll', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Get-Screen | Should -Match 'Next: run the Add-<group>-Members\.ps1 script'
        $plan = Get-Content -LiteralPath $script:ranPlan -Raw | ConvertFrom-Json
        @($plan.Items | ForEach-Object { "$($_.ItemId)=$($_.Action)/$($_.DesiredBody.groupIdentity)" } | Sort-Object) | Should -Be @(
            'onprem:dee=AddOnPremMember/S-1003', 'onprem:kiosk01=AddOnPremMember/S-1003')

        $script:ranPlan = $null
        Use-Answers @('BulkAdd', $null)
        Mock Read-NSPConditionalAccessText { '' } -ModuleName NSP.M365.ConditionalAccess
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        $script:ranPlan | Should -BeNullOrEmpty
        Get-Screen | Should -Match 'Nothing picked; nothing changes'
    }
}

Describe 'Bulk add to the exempt group' {
    BeforeEach { Use-Output }

    It 'offers to create the exempt group before listing anyone, and goes on without it when it is not created' {
        $config = Initialize-ConfigRoot
        $tenantId = $script:tenantId
        Mock Read-NSPConditionalAccessText { '' } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess
        Mock Invoke-NSPConditionalAccessGuidedDeployment { } -ModuleName NSP.M365.ConditionalAccess
        Mock Get-NSPConditionalAccessCoverage {
            [pscustomobject]@{ TenantId = $tenantId; TenantDomain = 'contoso.example'; Notes = @(); ActiveDirectory = $null
                Cloud = [pscustomobject]@{ Evaluated = $true; Errors = @(); UsersEvaluated = 4; Uncovered = @(); SyncedUncovered = @(); Admins = @(); Targets = $null } }
        } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('BulkAdd', $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root
        Should -Invoke Invoke-NSPConditionalAccessGuidedDeployment -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $PlanArguments.GroupSlot -eq 'MFAExempt' }
        Get-Screen | Should -Match 'MFAExempt is left out of this task'
        Get-Screen | Should -Match 'Everyone is already in an MFA group'
    }
}

Describe 'Picking from a list' {
    BeforeEach { Use-Output }

    It 'picks one number at a time, toggles, marks all suggested with A, clears with N, and ends on Enter' {
        $rows = @(
            [pscustomobject]@{ Value = 'a'; Text = 'Alpha'; Suggested = $true }
            [pscustomobject]@{ Value = 'b'; Text = 'Bravo'; Suggested = $false }
            [pscustomobject]@{ Value = 'c'; Text = 'Charlie'; Suggested = $true }
        )
        $script:typed = [System.Collections.Generic.Queue[string]]::new(); 'N', '2', 'A', '1', '9', '1,2', '' | ForEach-Object { $script:typed.Enqueue($_) }
        Mock Read-NSPConditionalAccessText { if ($script:typed.Count) { $script:typed.Dequeue() } else { '' } } -ModuleName NSP.M365.ConditionalAccess
        Mock Clear-NSPConsole { } -ModuleName NSP.M365.ConditionalAccess
        $picked = @(InModuleScope NSP.M365.ConditionalAccess -Parameters @{ Rows = $rows } { param($Rows) Read-NSPConditionalAccessPick -Rows $Rows -Title 'Test' })
        $picked | Should -Be @('b', 'c') -Because 'B picked, A adds the suggested A and C, then 1 unpicks Alpha'
        Get-Screen | Should -Match "'9' is not a number from 1 to 3"
        Get-Screen | Should -Match "'1,2' is not a number from 1 to 3\. One number at a time\."
    }
}

Describe 'Country codes' {
    BeforeEach { Use-Output; Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess }

    It 'links the reference list, names each country, and asks again for a bad code' {
        $script:typed = [System.Collections.Generic.Queue[string]]::new(); 'D1', 'de, mx' | ForEach-Object { $script:typed.Enqueue($_) }
        Mock Read-NSPConditionalAccessText { $script:typed.Dequeue() } -ModuleName NSP.M365.ConditionalAccess
        $codes = InModuleScope NSP.M365.ConditionalAccess { Read-NSPConditionalAccessCountry -Multiple }
        $codes | Should -Be @('DE', 'MX')
        $screen = Get-Screen
        $screen | Should -Match 'wikipedia\.org/wiki/ISO_3166-1_alpha-2'
        $screen | Should -Match 'Not a two-letter code: D1'
        $screen | Should -Match 'DE Germany'
    }
}

Describe 'Plan review' {
    BeforeEach {
        Mock Read-NSPConditionalAccessText { '' } -ModuleName NSP.M365.ConditionalAccess
        Use-Output
    }

    It 'records the decisions made item by item through the normal decision command, explaining the policy' {
        $config = Initialize-ConfigRoot
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $script:inventory -TenantProfile $config.ProfilePath -ConfigRoot $config.Root -Save
        Use-Answers @('NSP-BASE-GEO-01', 'Approve', 'NSP-BASE-MFA-01', 'Skip', '<done>')
        $approved = InModuleScope NSP.M365.ConditionalAccess -Parameters @{ Path = $plan.Path } { param($Path) Invoke-NSPConditionalAccessPlanReview -PlanPath $Path }
        $approved | Should -Be 1
        $saved = Get-Content $plan.Path -Raw | ConvertFrom-Json
        (@($saved.Items | Where-Object ItemId -eq 'NSP-BASE-GEO-01')[0]).Decision | Should -Be 'Approved'
        (@($saved.Items | Where-Object ItemId -eq 'NSP-BASE-MFA-01')[0]).Decision | Should -Be 'Skipped'
        Get-Screen | Should -Match 'Blocks every user except breakglass from signing in outside the tenant home country'
        Get-Screen | Should -Match 'Where\s+anywhere except the home country \(US\)'
    }

    It 'shows only the focused items, and approves all of them at once' {
        $config = Initialize-ConfigRoot
        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $script:inventory -TenantProfile $config.ProfilePath -ConfigRoot $config.Root -Save
        Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('<all>', '<done>')
        $approved = InModuleScope NSP.M365.ConditionalAccess -Parameters @{ Path = $plan.Path } { param($Path) Invoke-NSPConditionalAccessPlanReview -PlanPath $Path -Focus 'NSP-BASE-GEO-01', 'NSP-ADMIN-MFA-01' }
        $approved | Should -Be 2
        @((Get-Content $plan.Path -Raw | ConvertFrom-Json).Items | Where-Object Decision -eq 'Approved' | ForEach-Object ItemId) | Should -Be @('NSP-ADMIN-MFA-01', 'NSP-BASE-GEO-01')
        Get-Screen | Should -Match 'other item\(s\) in this plan belong to other tasks'
    }
}

Describe 'Guided deployment' {
    BeforeAll {
        InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
        . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
        . (Join-Path $PSScriptRoot 'Support\Get-AppliedDevTenant.ps1')
    }
    AfterAll {
        Set-NSPGraphTransport -Name MgGraphRequest
        InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
    }
    BeforeEach {
        Mock Read-NSPConditionalAccessText { '' } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        Use-Output
    }

    It 'creates the missing group first, re-inventories, then offers the policy that waited for it' {
        $tenant = Get-AppliedTenant 'guided'
        $tenantId = $script:tenantId
        $registration = Join-Path $tenant.Root "Config\Local\AppRegistrations\$tenantId.json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $registration) -Force | Out-Null
        @{ TenantId = $tenantId; TenantDomain = 'contoso.example'; ClientId = 'client-1' } | ConvertTo-Json | Set-Content $registration
        $live = Get-LiveInventory $tenant
        $first = Join-Path $tenant.Root ".nsp-conditionalaccess\inventory\$tenantId\20260925-000000.json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $first) -Force | Out-Null
        $live | ConvertTo-Json -Depth 32 | Set-Content $first
        Use-ToolSession
        $script:guidedTenant = $tenant
        Mock Get-NSPConditionalAccessInventory {
            $path = Join-Path $script:guidedTenant.Root ".nsp-conditionalaccess\inventory\$($script:tenantId)\20260926-000000.json"
            Get-LiveInventory $script:guidedTenant | ConvertTo-Json -Depth 32 | Set-Content $path
            [pscustomobject]@{ Policies = @(); NamedLocations = @() }
        } -ModuleName NSP.M365.ConditionalAccess

        # Pass 1 approves the group (and the on-premises script); pass 2 approves the policy.
        Use-Answers @('<all>', '<done>', '<all>', '<done>')
        InModuleScope NSP.M365.ConditionalAccess -Parameters @{ Root = $tenant.Root; TenantId = $tenantId } {
            param($Root, $TenantId)
            # The executor confirms each item; the console answers that prompt, the test host cannot.
            $ConfirmPreference = 'None'
            $s = @{ TenantId = $TenantId; ConfigRoot = $Root; Cache = @{}; InventoryWanted = $false }
            $s.State = Get-NSPConditionalAccessDashboardState -TenantId $TenantId -ConfigRoot $Root
            Invoke-NSPConditionalAccessGuidedDeployment -Session $s -Title 'Test' -Focus { param($item) $item.ItemId -eq 'NSP-INTUNE-MFA-01' }
        }

        @($tenant.Fake.Groups.Values | Where-Object { $_.displayName -like '*MFACatchAll*' }).Count | Should -Be 1
        $created = @($tenant.Fake.Policies.Values | Where-Object { $_.displayName -like 'NSP-INTUNE-MFA-01*' })
        $created.Count | Should -Be 1
        $created[0].state | Should -Be 'enabledForReportingButNotEnforced'
        Should -Invoke Get-NSPConditionalAccessInventory -Times 1 -Exactly -ModuleName NSP.M365.ConditionalAccess
        Get-Screen | Should -Match 'were waiting for what just ran: NSP-INTUNE-MFA-01'
    }
}

Describe 'Coverage app repair' {
    BeforeEach { Use-Output }

    It 'flags a coverage app missing a permission, and repairs it from All tools, then signs in as the tool again' {
        $config = Initialize-ConfigRoot
        $record = Join-Path $config.Root "Config\Local\AppRegistrations\Coverage\$($script:tenantId).json"
        New-Item -ItemType Directory -Path (Split-Path -Parent $record) -Force | Out-Null
        @{ TenantId = $script:tenantId; ClientId = 'coverage-client'; ApplicationPermissions = @('User.Read.All', 'GroupMember.ReadWrite.All'); CertificateNotAfter = (Get-Date).AddYears(1).ToUniversalTime().ToString('o') } |
            ConvertTo-Json | Set-Content $record
        Mock Read-NSPConfirm { $true } -ModuleName NSP.M365.ConditionalAccess
        Mock Connect-NSPConditionalAccessGraph { } -ModuleName NSP.M365.ConditionalAccess
        Mock Read-NSPConditionalAccessText { '' } -ModuleName NSP.M365.ConditionalAccess
        Mock Register-NSPConditionalAccessCoverageApp {
            if ($Execute) { [pscustomobject]@{ Status = 'Repaired'; CertificateNotAfter = '2027-10-02T00:00:00Z' } }
            else { [pscustomobject]@{ Status = 'PlanOnly'; Actions = @('UpdateRequiredPermissions', 'AssignAppRoles'); MissingPermissions = @('RoleManagement.Read.Directory') } }
        } -ModuleName NSP.M365.ConditionalAccess
        Use-Answers @('<all>', '6', 'RepairCoverageApp', $null, $null, $null)
        Start-NSPConditionalAccess -ConfigRoot $config.Root

        $screen = Get-Screen
        $screen | Should -Match 'The coverage app lacks RoleManagement\.Read\.Directory, so scheduled runs fail'
        $screen | Should -Match 'Grant admin consent: RoleManagement\.Read\.Directory'
        $screen | Should -Match 'Repaired\. Certificate good until'
        Should -Invoke Register-NSPConditionalAccessCoverageApp -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Execute }
        Should -Invoke Connect-NSPConditionalAccessGraph -Times 1 -ModuleName NSP.M365.ConditionalAccess -ParameterFilter { $Tenant -eq $script:tenantId }
    }
}
