# Trusted locations: planning an office's public IP ranges (create or update a trusted IP named
# location), the run's re-check and read-back, and undo. Uses the applied dev tenant, whose two
# trusted locations hold documentation addresses (192.0.2.0/24).

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph; $script:ConfirmAppliedDelaySeconds = @(0, 0, 0) }
    . (Join-Path $PSScriptRoot 'Support\Get-FakeConditionalAccessTenant.ps1')
    $script:fixtures = Join-Path $PSScriptRoot 'Fixtures\DevTenant'
    $script:tenantId = (Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json).TenantId
    . (Join-Path $PSScriptRoot 'Support\Get-AppliedDevTenant.ps1')
    function Get-LatestRun { param($Tenant) @(Get-ChildItem (Join-Path $Tenant.Root ".nsp-conditionalaccess\runs\$($script:tenantId)") -Filter '*.json' | Sort-Object LastWriteTime)[-1].FullName }
}

AfterAll {
    Set-NSPGraphTransport -Name MgGraphRequest
    InModuleScope NSP.M365.ConditionalAccess { $script:ConfirmAppliedDelaySeconds = $null }
}

Describe 'New-NSPConditionalAccessTrustedLocationPlan' {
    BeforeAll {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
        $script:tenant = Get-AppliedTenant 'tl-plan'
        $script:inventory = Get-LiveInventory $script:tenant
    }

    It 'creates a new trusted location, naming the policies that use trusted locations' {
        $plan = New-NSPConditionalAccessTrustedLocationPlan -Inventory $script:inventory -Name 'Branch office' -AddRange '203.0.113.10'
        $item = $plan.Items[0]
        $item.Action | Should -Be 'CreateTrustedLocation'
        $item.Decision | Should -Be 'Pending'
        $item.DesiredBody.isTrusted | Should -BeTrue
        @($item.DesiredBody.ipRanges | ForEach-Object { $_.cidrAddress }) | Should -Be @('203.0.113.10/32') -Because 'a bare address becomes a single-address range'
        $item.Reason | Should -Match 'Policies that use trusted locations: .*NSP-BASE-BLOCK-01'
    }

    It 'adds to and removes from an existing location, and shows the difference' {
        $plan = New-NSPConditionalAccessTrustedLocationPlan -Inventory $script:inventory -Name 'location-002' -AddRange '198.51.100.0/29' -RemoveRange '192.0.2.2'
        $item = $plan.Items[0]
        $item.Action | Should -Be 'UpdateTrustedLocation'
        $item.LiveObjectId | Should -Be '00000000-0000-4000-8000-000000000019'
        @($item.Differences[0].Desired) | Should -Be @('192.0.2.1/32', '198.51.100.0/29')
        @(Get-NSPConditionalAccessPlanSummary -Plan $plan)[0].Changes | Should -Be 'ipRanges'
    }

    It 'warns about private and very broad ranges, and about untrusting the last trusted location' {
        $item = (New-NSPConditionalAccessTrustedLocationPlan -Inventory $script:inventory -Name 'Branch office' -AddRange '192.168.1.0/24', '198.0.0.0/8').Items[0]
        ($item.Warnings -join ' ') | Should -Match 'private or reserved'
        ($item.Warnings -join ' ') | Should -Match 'very broad'
        $inventory = $script:inventory | ConvertTo-Json -Depth 32 | ConvertFrom-Json
        $inventory.NamedLocations = @($inventory.NamedLocations | Where-Object displayName -ne 'location-001')
        ((New-NSPConditionalAccessTrustedLocationPlan -Inventory $inventory -Name 'location-002' -Untrust).Items[0].Warnings -join ' ') | Should -Match 'last trusted location'
    }

    It 'refuses bad input instead of guessing' {
        { New-NSPConditionalAccessTrustedLocationPlan -Inventory $script:inventory -Name 'x' -AddRange 'not-an-ip' } | Should -Throw '*not an IP address*'
        { New-NSPConditionalAccessTrustedLocationPlan -Inventory $script:inventory -Name 'x' -AddRange '203.0.113.0/33' } | Should -Throw '*prefix length*'
        { New-NSPConditionalAccessTrustedLocationPlan -Inventory $script:inventory -Name 'location-001' -RemoveRange '192.0.2.1/32' } | Should -Throw '*no ranges left*'
        { New-NSPConditionalAccessTrustedLocationPlan -Inventory $script:inventory -Name 'location-001' -RemoveRange '203.0.113.1' } | Should -Throw '*is not in*'
        $country = @($script:inventory.NamedLocations | Where-Object { $_.'@odata.type' -eq '#microsoft.graph.countryNamedLocation' })[0].displayName
        { New-NSPConditionalAccessTrustedLocationPlan -Inventory $script:inventory -Name $country -AddRange '203.0.113.1' } | Should -Throw '*country location*'
    }

    It 'says NoChange when the ranges are already there' {
        (New-NSPConditionalAccessTrustedLocationPlan -Inventory $script:inventory -Name 'location-001' -AddRange '192.0.2.1').Items[0].Action | Should -Be 'NoChange'
    }
}

Describe 'Running a trusted location plan' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = $script:tenantId } } -ModuleName NSP.M365.ConditionalAccess
    }

    It 'updates the ranges, and undo restores them' {
        $tenant = Get-AppliedTenant 'tl-update'
        $plan = New-NSPConditionalAccessTrustedLocationPlan -Inventory (Get-LiveInventory $tenant) -Name 'location-002' -AddRange '198.51.100.7' -Save -ConfigRoot $tenant.Root
        $summary = Invoke-ApprovedItem $tenant $plan $plan.Items[0].ItemId
        $summary[0].Result | Should -Be 'Succeeded'
        $id = '00000000-0000-4000-8000-000000000019'
        @($tenant.Fake.Writes) | Should -Be @("PATCH namedLocations/$id")
        $tenant.Fake.Bodies[0] | Should -Match '"@odata.type":"#microsoft.graph.ipNamedLocation"'
        @($tenant.Fake.Locations[$id].ipRanges | ForEach-Object { $_.cidrAddress }) | Should -Contain '198.51.100.7/32'

        $undo = New-NSPConditionalAccessUndoPlan -Run (Get-LatestRun $tenant) -Save -ConfigRoot $tenant.Root
        $undo.Items[0].Action | Should -Be 'UndoUpdateTrustedLocation'
        (Invoke-ApprovedItem $tenant $undo $undo.Items[0].ItemId)[0].Result | Should -Be 'Succeeded'
        @($tenant.Fake.Locations[$id].ipRanges | ForEach-Object { $_.cidrAddress }) | Should -Be @('192.0.2.1/32', '192.0.2.2/32')
    }

    It 'refuses when the location changed after the plan' {
        $tenant = Get-AppliedTenant 'tl-changed'
        $plan = New-NSPConditionalAccessTrustedLocationPlan -Inventory (Get-LiveInventory $tenant) -Name 'location-001' -AddRange '198.51.100.7' -Save -ConfigRoot $tenant.Root
        $tenant.Fake.Locations['00000000-0000-4000-8000-000000000018'].ipRanges += @{ '@odata.type' = '#microsoft.graph.iPv4CidrRange'; cidrAddress = '203.0.113.99/32' }
        { Invoke-ApprovedItem $tenant $plan $plan.Items[0].ItemId } | Should -Throw '*changed since the plan*'
        $tenant.Fake.Writes.Count | Should -Be 0
    }

    It 'creates a location once, and undo deletes it' {
        $tenant = Get-AppliedTenant 'tl-create'
        $plan = New-NSPConditionalAccessTrustedLocationPlan -Inventory (Get-LiveInventory $tenant) -Name 'Branch office' -AddRange '203.0.113.0/30' -Save -ConfigRoot $tenant.Root
        (Invoke-ApprovedItem $tenant $plan $plan.Items[0].ItemId)[0].Result | Should -Be 'Succeeded'
        $created = @($tenant.Fake.Locations.Values | Where-Object { $_.displayName -eq 'Branch office' })
        $created.Count | Should -Be 1
        $created[0].isTrusted | Should -BeTrue

        $undo = New-NSPConditionalAccessUndoPlan -Run (Get-LatestRun $tenant) -Save -ConfigRoot $tenant.Root
        $undo.Items[0].Action | Should -Be 'UndoCreateTrustedLocation'
        (Invoke-ApprovedItem $tenant $undo $undo.Items[0].ItemId)[0].Result | Should -Be 'Succeeded'
        @($tenant.Fake.Locations.Values | Where-Object { $_.displayName -eq 'Branch office' }).Count | Should -Be 0
    }
}
