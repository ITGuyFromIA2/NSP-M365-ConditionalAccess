function Test-NSPConditionalAccessTenant {
    <#
    .SYNOPSIS
        Offline preflight of a tenant's live Conditional Access state against its tenant profile. Returns findings, errors first.
    .DESCRIPTION
        Reads an inventory and a tenant profile (objects, or paths to their saved JSON). No Graph calls.

        Error:
          - ProfileTenantMismatch: the profile and inventory are from different tenants.
          - LockoutRisk: an enabled policy with a block control does not exclude every breakglass account.
          - BreakGlassDisabled: a breakglass account is disabled.
        Warning:
          - BreakGlassNotExcluded: an enabled non-block policy does not exclude every breakglass account.
          - BreakGlassUnverified / BreakGlassSynced: a breakglass account is absent from the
            inventory, or synced from on-premises (breakglass should be cloud-only).
          - ServiceAccountNotExcluded: an enabled policy that includes All users does not exclude a service account.
          - StaleExclusion: a policy excludes a user that no longer exists.
          - MissingApplication / AmbiguousApplication: an application named by a definition is not resolvable.
        Info:
          - OrphanNamedLocation: an unreferenced duplicate of a bound country location (cleanup candidate).
          - MissingGroupSlot / MissingCountry: the planner will propose creating it.
          - TemplatePolicy: Microsoft-managed or template-based; excluded from adoption and drift.

        Exclusions made through groups (a breakglass account in an excluded group) are not
        evaluated. Only direct user exclusions count.
    .EXAMPLE
        Test-NSPConditionalAccessTenant -Inventory $inventory -TenantProfile .\Config\Local\TenantProfiles\<tenant>.json
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Inventory,
        [Parameter(Mandatory)]$TenantProfile
    )

    if ($Inventory -is [string]) { $Inventory = Get-Content -LiteralPath $Inventory -Raw | ConvertFrom-Json }
    if ($TenantProfile -is [string]) { $TenantProfile = Get-Content -LiteralPath $TenantProfile -Raw | ConvertFrom-Json }
    function Get-Value { param($Object, [string]$Key) Get-NSPConditionalAccessMapValue $Object $Key }
    function Get-List { param($Object, [string]$Key) @(Get-NSPConditionalAccessMapValue $Object $Key | Where-Object { $null -ne $_ }) }

    $findings = [System.Collections.Generic.List[object]]::new()
    function Add-Finding {
        param([string]$Severity, [string]$Rule, [string]$Subject, [string]$Message)
        $findings.Add([pscustomobject]@{ Severity = $Severity; Rule = $Rule; Subject = $Subject; Message = $Message })
    }

    if ((Get-Value $Inventory 'TenantId') -ne (Get-Value $TenantProfile 'TenantId')) {
        Add-Finding Error ProfileTenantMismatch (Get-Value $TenantProfile 'TenantId') "The profile is for tenant $(Get-Value $TenantProfile 'TenantId') but the inventory is from $(Get-Value $Inventory 'TenantId')."
        return $findings.ToArray()
    }

    $breakGlassIds = @(Get-List (Get-Value $TenantProfile 'BreakGlass') 'Ids')
    $serviceIds = @(Get-List (Get-Value $TenantProfile 'ServiceAccounts') 'Ids')
    $labels = @{}
    foreach ($kind in 'BreakGlass', 'ServiceAccounts') {
        $entry = Get-Value $TenantProfile $kind
        $ids = @(Get-List $entry 'Ids')
        $names = @(Get-List $entry 'Labels')
        for ($i = 0; $i -lt $ids.Count; $i++) { if ($i -lt $names.Count -and $names[$i]) { $labels[$ids[$i]] = $names[$i] } }
    }
    function Get-Label { param([string]$Id) if ($labels.ContainsKey($Id)) { $labels[$Id] } else { $Id } }

    # Known user facts from every user list in the inventory.
    $known = @{}
    foreach ($user in @(Get-List $Inventory 'ReferencedUsers') + @(Get-List $Inventory 'SyncAccounts')) {
        if ((Get-Value $user 'Status') -eq 'Found') {
            $known[(Get-Value $user 'Id')] = @{ Enabled = Get-Value $user 'AccountEnabled'; Synced = Get-Value $user 'Synced' }
        }
    }
    foreach ($user in Get-List $Inventory 'BreakGlassCandidates') {
        $known[(Get-Value $user 'id')] = @{ Enabled = Get-Value $user 'accountEnabled'; Synced = [bool](Get-Value $user 'onPremisesSyncEnabled') }
    }
    for ($i = 0; $i -lt $breakGlassIds.Count; $i++) {
        $id = $breakGlassIds[$i]
        $label = Get-Label $id
        if (-not $known.ContainsKey($id)) {
            Add-Finding Warning BreakGlassUnverified $label 'Breakglass account does not appear in the inventory; its state could not be checked.'
        } else {
            if ($known[$id].Enabled -eq $false) { Add-Finding Error BreakGlassDisabled $label 'Breakglass account is disabled.' }
            if ($known[$id].Synced) { Add-Finding Warning BreakGlassSynced $label 'Breakglass account is synced from on-premises; emergency access should not depend on AD or sync.' }
        }
    }

    foreach ($policy in Get-List $Inventory 'Policies') {
        $name = Get-Value $policy 'displayName'
        if (Get-Value $policy 'templateId') {
            Add-Finding Info TemplatePolicy $name 'Microsoft-managed or template-based policy; excluded from adoption and drift matching.'
            continue
        }
        if ((Get-Value $policy 'state') -ne 'enabled') { continue }
        $users = Get-Value (Get-Value $policy 'conditions') 'users'
        $excluded = @(Get-List $users 'excludeUsers')
        $missingBreakGlass = @($breakGlassIds | Where-Object { $_ -notin $excluded })
        if ($missingBreakGlass.Count) {
            $controls = @(Get-List (Get-Value $policy 'grantControls') 'builtInControls')
            $who = ($missingBreakGlass | ForEach-Object { Get-Label $_ }) -join ', '
            if ($controls -contains 'block') {
                Add-Finding Error LockoutRisk $name "Enabled block policy does not exclude breakglass: $who."
            } else {
                Add-Finding Warning BreakGlassNotExcluded $name "Enabled policy does not exclude breakglass: $who."
            }
        }
        if (@(Get-List $users 'includeUsers') -contains 'All') {
            $missingService = @($serviceIds | Where-Object { $_ -notin $excluded })
            if ($missingService.Count) {
                Add-Finding Warning ServiceAccountNotExcluded $name "Policy applies to All users but does not exclude service account(s): $(($missingService | ForEach-Object { Get-Label $_ }) -join ', ')."
            }
        }
    }

    foreach ($user in Get-List $Inventory 'ReferencedUsers') {
        if ((Get-Value $user 'Status') -eq 'NotFound' -and @(Get-List $user 'ExcludedBy').Count) {
            Add-Finding Warning StaleExclusion (Get-Value $user 'Id') "Excluded user no longer exists; still referenced by: $(@(Get-List $user 'ExcludedBy') -join ', ')."
        }
    }

    $applicationUsers = @{}
    foreach ($definition in Get-NSPConditionalAccessDefinition) {
        foreach ($section in 'Include', 'Exclude') {
            if ($definition['Applications'] -isnot [System.Collections.IDictionary]) { continue }
            foreach ($item in @($definition['Applications'][$section])) {
                if ($item -match '^\{App:(.+)\}$') {
                    if (-not $applicationUsers.ContainsKey($Matches[1])) { $applicationUsers[$Matches[1]] = [System.Collections.Generic.List[string]]::new() }
                    $applicationUsers[$Matches[1]].Add($definition['Id'])
                }
            }
        }
    }
    foreach ($app in Get-List $Inventory 'MissingApplications') {
        Add-Finding Warning MissingApplication $app "Not found in the tenant; these definitions cannot be planned: $(@($applicationUsers[$app] | Sort-Object -Unique) -join ', ')."
    }
    foreach ($app in Get-List $Inventory 'AmbiguousApplications') {
        Add-Finding Warning AmbiguousApplication (Get-Value $app 'Name') "Several service principals share this name: $(@(Get-List $app 'AppIds') -join ', ')."
    }

    $countryMap = Get-Value (Get-Value $TenantProfile 'NamedLocations') 'Countries'
    $bound = if ($countryMap -is [System.Collections.IDictionary]) { @($countryMap.Values) }
    elseif ($countryMap) { @($countryMap.PSObject.Properties | ForEach-Object { $_.Value }) }
    else { @() }
    $referenced = @{}
    foreach ($policy in Get-List $Inventory 'Policies') {
        $locations = Get-Value (Get-Value $policy 'conditions') 'locations'
        foreach ($key in 'includeLocations', 'excludeLocations') { foreach ($id in Get-List $locations $key) { $referenced[$id] = $true } }
    }
    $countryLocations = @(Get-List $Inventory 'NamedLocations' | Where-Object { (Get-Value $_ '@odata.type') -eq '#microsoft.graph.countryNamedLocation' })
    foreach ($boundId in $bound) {
        $boundLocation = @($countryLocations | Where-Object { (Get-Value $_ 'id') -eq $boundId })[0]
        if (-not $boundLocation) { continue }
        $signature = (@(Get-List $boundLocation 'countriesAndRegions') | Sort-Object) -join ','
        foreach ($location in $countryLocations) {
            $id = Get-Value $location 'id'
            if ($id -eq $boundId -or $referenced.ContainsKey($id)) { continue }
            if (((@(Get-List $location 'countriesAndRegions') | Sort-Object) -join ',') -eq $signature) {
                Add-Finding Info OrphanNamedLocation "$(Get-Value $location 'displayName') [$id]" "Unreferenced duplicate of the bound location for $signature; candidate for an approved cleanup."
            }
        }
    }

    $groups = Get-Value $TenantProfile 'Groups'
    $slotNames = if ($groups -is [System.Collections.IDictionary]) { @($groups.Keys) } else { @($groups.PSObject.Properties.Name) }
    foreach ($slot in $slotNames) {
        $entry = Get-Value $groups $slot
        if (Get-Value $entry 'Missing') {
            $how = if (Get-Value $TenantProfile 'Hybrid') { 'on-premises (synced), with a cloud-only _azure companion to ship policies before sync' } else { 'in the cloud' }
            Add-Finding Info MissingGroupSlot $slot "No group bound; the planner will propose creating $(Get-Value $entry 'DefaultName') $how."
        }
    }
    foreach ($iso in Get-List $TenantProfile 'MissingCountries') {
        Add-Finding Info MissingCountry $iso 'No named location bound; the planner will propose creating one.'
    }

    $order = @{ Error = 0; Warning = 1; Info = 2 }
    $findings | Sort-Object { $order[$_.Severity] }, Rule, Subject
}
