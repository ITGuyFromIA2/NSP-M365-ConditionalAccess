function Get-NSPConditionalAccessProfileProposal {
    <#
    .SYNOPSIS
        Offline: turns an inventory into tenant-profile suggestions. Suggests; never decides.
    .DESCRIPTION
        Accepts the live inventory object or one reloaded from its saved JSON.

        Accounts: every user excluded by an existing policy, every sync-role member, and every
        breakglass-named user, each with a suggested category. Sync-role members are
        ServiceAccount. Names like breakglass or emergency are BreakGlass. Anything else is Review.

        Groups: per slot, candidates matching the slot pattern (excluding _azure companions), a
        proposal only when exactly one matches, and the '<name>_azure' companion when present.

        Countries: for the home country and every {Country:<ISO>} in the definitions, the
        single-country named locations. The proposal is the one policies reference. If none is
        referenced, the only candidate. Otherwise there is no proposal.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Inventory,
        [object[]]$Definition = @(Get-NSPConditionalAccessDefinition)
    )

    function Get-Value { param($Object, [string]$Key) Get-NSPConditionalAccessMapValue $Object $Key }
    function Get-List { param($Object, [string]$Key) @(Get-NSPConditionalAccessMapValue $Object $Key | Where-Object { $null -ne $_ }) }

    $organization = Get-Value $Inventory 'Organization'
    $homeCountry = Get-Value $organization 'countryLetterCode'

    # Accounts
    $accounts = [ordered]@{}
    function Add-Account {
        param([string]$Id, [string]$DisplayName, [string]$UserPrincipalName, $Synced, $Enabled, [int]$ExcludedByCount, [bool]$IsSync)
        if ($accounts.Contains($Id)) {
            if ($IsSync) { $accounts[$Id].SuggestedCategory = 'ServiceAccount' }
            return
        }
        $category = if ($IsSync) { 'ServiceAccount' }
        elseif ("$DisplayName $UserPrincipalName" -match '(?i)break.?glass|emergency') { 'BreakGlass' }
        else { 'Review' }
        $accounts[$Id] = [pscustomobject]@{
            Id = $Id
            DisplayName = $DisplayName
            UserPrincipalName = $UserPrincipalName
            Synced = $Synced
            AccountEnabled = $Enabled
            ExcludedByCount = $ExcludedByCount
            SuggestedCategory = $category
        }
    }
    $stale = [System.Collections.Generic.List[object]]::new()
    foreach ($user in Get-List $Inventory 'ReferencedUsers') {
        if ((Get-Value $user 'Status') -ne 'Found') { $stale.Add($user); continue }
        $excludedBy = @(Get-List $user 'ExcludedBy').Count
        if ($excludedBy -eq 0) { continue }
        Add-Account (Get-Value $user 'Id') (Get-Value $user 'DisplayName') (Get-Value $user 'UserPrincipalName') (Get-Value $user 'Synced') (Get-Value $user 'AccountEnabled') $excludedBy ([bool](Get-Value $user 'IsSyncAccount'))
    }
    foreach ($user in Get-List $Inventory 'SyncAccounts') {
        if ((Get-Value $user 'Status') -ne 'Found') { continue }
        Add-Account (Get-Value $user 'Id') (Get-Value $user 'DisplayName') (Get-Value $user 'UserPrincipalName') (Get-Value $user 'Synced') (Get-Value $user 'AccountEnabled') 0 $true
    }
    foreach ($user in Get-List $Inventory 'BreakGlassCandidates') {
        Add-Account (Get-Value $user 'id') (Get-Value $user 'displayName') (Get-Value $user 'userPrincipalName') ([bool](Get-Value $user 'onPremisesSyncEnabled')) (Get-Value $user 'accountEnabled') 0 $false
    }

    # Groups
    $groups = @(Get-List $Inventory 'Groups')
    $slots = foreach ($slot in Get-NSPConditionalAccessGroupSlot) {
        $matched = @($groups | Where-Object { (Get-Value $_ 'displayName') -like $slot.Pattern -and (Get-Value $_ 'displayName') -notlike '*_azure' })
        $candidates = @($matched | ForEach-Object {
                $name = Get-Value $_ 'displayName'
                $companions = @($groups | Where-Object { (Get-Value $_ 'displayName') -eq "$($name)_azure" })
                [pscustomobject]@{
                    Id = Get-Value $_ 'id'
                    DisplayName = $name
                    Synced = [bool](Get-Value $_ 'onPremisesSyncEnabled')
                    Companion = if ($companions.Count -eq 1) {
                        [pscustomobject]@{ Id = Get-Value $companions[0] 'id'; DisplayName = Get-Value $companions[0] 'displayName' }
                    } else { $null }
                }
            })
        [pscustomobject]@{
            Slot = $slot.Slot
            DefaultName = $slot.DefaultName
            Candidates = $candidates
            Proposal = if ($candidates.Count -eq 1) { $candidates[0] } else { $null }
            Status = switch ($candidates.Count) { 0 { 'Missing' } 1 { 'Proposed' } default { 'Ambiguous' } }
        }
    }

    # Countries
    $locationUse = @{}
    foreach ($policy in Get-List $Inventory 'Policies') {
        $locations = Get-Value (Get-Value $policy 'conditions') 'locations'
        foreach ($key in 'includeLocations', 'excludeLocations') {
            foreach ($id in Get-List $locations $key) { $locationUse[$id] = 1 + [int]$locationUse[$id] }
        }
    }
    $needed = @(@($homeCountry) + @($Definition | ForEach-Object {
                $locations = $_['Locations']
                if ($locations -is [System.Collections.IDictionary]) { @($locations['Include']) + @($locations['Exclude']) }
            } | Where-Object { $_ -match '^\{Country:([A-Z]{2})\}$' } | ForEach-Object { $Matches[1] }) |
            Where-Object { $_ } | Sort-Object -Unique)
    $countryLocations = @(Get-List $Inventory 'NamedLocations' | Where-Object { (Get-Value $_ '@odata.type') -eq '#microsoft.graph.countryNamedLocation' })
    $countries = foreach ($iso in $needed) {
        $candidates = @($countryLocations | Where-Object {
                $codes = @(Get-List $_ 'countriesAndRegions')
                $codes.Count -eq 1 -and $codes[0] -eq $iso
            } | ForEach-Object {
                $id = Get-Value $_ 'id'
                [pscustomobject]@{
                    Id = $id
                    DisplayName = Get-Value $_ 'displayName'
                    ReferencedBy = [int]$locationUse[$id]
                    Created = Get-Value $_ 'createdDateTime'
                }
            } | Sort-Object { - $_.ReferencedBy }, Created)
        $referenced = @($candidates | Where-Object ReferencedBy -gt 0)
        $proposal = if ($referenced.Count -eq 1) { $referenced[0] } elseif ($referenced.Count -eq 0 -and $candidates.Count -eq 1) { $candidates[0] } else { $null }
        [pscustomobject]@{
            Country = $iso
            Candidates = $candidates
            Proposal = $proposal
            Status = if ($candidates.Count -eq 0) { 'Missing' } elseif ($proposal) { 'Proposed' } else { 'Ambiguous' }
        }
    }

    [pscustomobject]@{
        TenantId = Get-Value $Inventory 'TenantId'
        TenantDomain = Get-Value $Inventory 'TenantDomain'
        Hybrid = [bool](Get-Value $Inventory 'Hybrid')
        HomeCountry = $homeCountry
        InventoryCapturedAtUtc = Get-Value $Inventory 'CapturedAtUtc'
        Accounts = @($accounts.Values | Sort-Object { - $_.ExcludedByCount }, DisplayName)
        StaleExclusions = $stale.ToArray()
        GroupSlots = @($slots)
        Countries = @($countries)
    }
}
