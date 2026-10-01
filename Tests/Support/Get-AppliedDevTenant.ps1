# The dev tenant after its first live run, as an in-memory fake tenant, plus helpers to plan and
# run against it. Dot-source inside BeforeAll after Get-FakeConditionalAccessTenant.ps1; expects
# $script:fixtures (Tests\Fixtures\DevTenant) and $script:tenantId.

function Get-AppliedTenant {
    # NSP-ADMIN-MFA-01 created in report-only; NSP-BASE-BLOCK-01 and NSP-BASE-GEO-01 adopted (enabled).
    param([string]$Name)
    $root = Join-Path $TestDrive $Name
    $inventory = Get-Content (Join-Path $script:fixtures 'Inventory.json') -Raw | ConvertFrom-Json
    $profilePath = Join-Path $root "Config\Local\TenantProfiles\$($script:tenantId).json"
    New-Item -ItemType Directory -Path (Split-Path -Parent $profilePath) -Force | Out-Null
    Copy-Item (Join-Path $script:fixtures 'TenantProfile.json') $profilePath
    $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $inventory -TenantProfile $profilePath -ConfigRoot $root -Save
    Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'NSP-ADMIN-MFA-01', 'NSP-BASE-BLOCK-01', 'NSP-BASE-GEO-01' -Decision Approve -Confirm:$false | Out-Null
    $run = New-NSPConditionalAccessDeploymentRun -Plan $plan.Path -ConfigRoot $root
    $fake = Get-FakeConditionalAccessTenant -Inventory $inventory
    Set-NSPGraphTransport -Name Fake -Responder $fake.Responder
    Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $root | Out-Null
    $fake.State.Writes.Clear(); $fake.State.Bodies.Clear()
    @{ Root = $root; Fake = $fake.State; ProfilePath = $profilePath; BaseInventory = $inventory }
}

function Get-LiveInventory {
    # The base inventory with the fake tenant's current policies, groups, named locations,
    # authentication strengths, and Security Defaults setting.
    param($Tenant)
    $inventory = $Tenant.BaseInventory | ConvertTo-Json -Depth 32 | ConvertFrom-Json
    $inventory.Policies = @($Tenant.Fake.Policies.Values | ForEach-Object { $_ | ConvertTo-Json -Depth 32 | ConvertFrom-Json })
    $inventory.Groups = @($Tenant.Fake.Groups.Values | ForEach-Object { $_ | ConvertTo-Json -Depth 32 | ConvertFrom-Json })
    $inventory.NamedLocations = @($Tenant.Fake.Locations.Values | ForEach-Object { $_ | ConvertTo-Json -Depth 32 | ConvertFrom-Json })
    $inventory | Add-Member -NotePropertyName AuthenticationStrengths -NotePropertyValue @($Tenant.Fake.Strengths.Values | ForEach-Object { $_ | ConvertTo-Json -Depth 32 | ConvertFrom-Json }) -Force
    $inventory | Add-Member -NotePropertyName SecurityDefaults -NotePropertyValue ([pscustomobject]@{ Available = $true; IsEnabled = [bool]$Tenant.Fake.SecurityDefaults.isEnabled }) -Force
    $inventory
}

function Get-OwnedId {
    param($Tenant, [string]$DefinitionId)
    (Get-Content (Join-Path $Tenant.Root ".nsp-conditionalaccess\ownership\$($script:tenantId).json") -Raw | ConvertFrom-Json).Policies.$DefinitionId.ObjectId
}

function Get-PlanItem { param($Plan, [string]$Id) @($Plan.Items | Where-Object ItemId -eq $Id)[0] }

function Get-TenantPlan {
    # A saved deployment plan of the fake tenant as it is now.
    param($Tenant)
    New-NSPConditionalAccessDeploymentPlan -Inventory (Get-LiveInventory $Tenant) -TenantProfile $Tenant.ProfilePath -ConfigRoot $Tenant.Root -Save
}

function Invoke-ApprovedItem {
    # Approves the given items of a saved plan and runs them; returns the run summary.
    param($Tenant, $Plan, [string[]]$ItemId)
    Set-NSPConditionalAccessPlanDecision -Plan $Plan.Path -ItemId $ItemId -Decision Approve -Confirm:$false | Out-Null
    $run = New-NSPConditionalAccessDeploymentRun -Plan $Plan.Path -TenantProfile $Tenant.ProfilePath -ConfigRoot $Tenant.Root
    @(Invoke-NSPConditionalAccessDeploymentRun -Run $run.Path -Execute -Confirm:$false -ConfigRoot $Tenant.Root)
}
