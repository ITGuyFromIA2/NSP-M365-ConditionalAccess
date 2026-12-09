function New-NSPConditionalAccessCoveragePlan {
    <#
    .SYNOPSIS
        Offline: turns a coverage result into one reviewable item per user to add to its target group (MFACatchAll, or EnableMFA at onboarding).
    .DESCRIPTION
        Adding a user to MFACatchAll or EnableMFA restricts their access, so each add is its own
        item. The target is the coverage result's TargetSlot:
          - AddCloudMember: a cloud-only user, added to the target slot's cloud-only group.
          - AddOnPremMember: an AD user (from the ActiveDirectory side), or a synced user the Cloud
            side found uncovered when the ActiveDirectory side was not run. Added to the
            target slot's on-premises group: directly when the run host has the ActiveDirectory module,
            otherwise through a generated script.

        Rails. The whole plan is held (every item CoverageHeld, nothing decidable) when:
          - a side could not be evaluated (a group or the user list could not be read), or
          - the number of adds exceeds the profile's MaxAdds, or MaxAddsPercent of evaluated users.
        A sudden large number of "uncovered" users usually means a failed group read or a missing
        group, not a real change. -AllowLargeChange lifts only the size rail, for a first run in a
        tenant after the numbers were checked. It is never used by the scheduled job.
    .EXAMPLE
        $coverage = Get-NSPConditionalAccessCoverage -TenantProfile $profilePath -Save
        $plan = New-NSPConditionalAccessCoveragePlan -Coverage $coverage -Save
        Get-NSPConditionalAccessPlanSummary -Plan $plan.Path | Format-Table -Wrap
        Set-NSPConditionalAccessPlanDecision -Plan $plan.Path -ItemId 'cloud:*', 'onprem:*' -Decision Approve
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]$Coverage,
        [switch]$AllowLargeChange,
        # Lowers the profile's MaxAdds for this plan (the scheduled job's stricter cap); never raises it.
        [ValidateRange(1, 100000)][int]$MaxAdds,
        # Sends the adds to this slot's groups instead of the coverage result's TargetSlot (the
        # dashboard's bulk add: the users are picked first, then the group). Needs a coverage
        # result that lists the slot's targets.
        [ValidateSet('MFACatchAll', 'EnableMFA', 'RestrictExternal', 'MFAExempt')][string]$TargetSlot,
        # Plans only these users (item IDs such as cloud:<sign-in name> or onprem:<account name>).
        [string[]]$Only,
        # Several groups in one plan: slot name -> the item IDs going there (the dashboard's bulk
        # add, where each batch of picked users gets its own group). Each user in one slot only.
        [hashtable]$Assignment,
        [switch]$Save,
        [string]$ConfigRoot
    )

    if ($Coverage -is [string]) { $Coverage = Get-Content -LiteralPath $Coverage -Raw | ConvertFrom-Json }
    if ($Assignment) {
        $seen = @{}
        $parts = @(foreach ($slot in @($Assignment.Keys | Sort-Object)) {
                foreach ($id in @($Assignment[$slot])) {
                    if ($seen.ContainsKey($id)) { throw "$id is assigned to both $($seen[$id]) and $slot. Pick one group per user." }
                    $seen[$id] = $slot
                }
                $partArgs = @{ Coverage = $Coverage; TargetSlot = $slot; Only = @($Assignment[$slot]); AllowLargeChange = $AllowLargeChange }
                if ($PSBoundParameters.ContainsKey('MaxAdds')) { $partArgs.MaxAdds = $MaxAdds }
                New-NSPConditionalAccessCoveragePlan @partArgs
            })
        $held = @($parts | ForEach-Object { @($_.Held) } | Where-Object { $_ } | Select-Object -Unique)
        $merged = @($parts | ForEach-Object { @($_.Items) })
        if ($held.Count) {
            foreach ($item in $merged) {
                if ($item.Decision -eq 'Pending') { $item.Action = 'CoverageHeld'; $item.Decision = 'NotActionable'; $item.Warnings = @($held); $item.Reason = "Held, not added: $($item.DisplayName -replace ' -> .*$', '') is in no coverage group, but this plan is held (see why above)." }
            }
        }
        $plan = [pscustomobject][ordered]@{
            SchemaVersion = 1; PlanKind = 'Coverage'; PlanId = [guid]::NewGuid().ToString()
            CreatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
            TenantId = $Coverage.TenantId; TenantDomain = $Coverage.TenantDomain; CoverageCapturedAtUtc = $Coverage.CapturedAtUtc
            TargetSlot = (@($Assignment.Keys | Sort-Object) -join ', ')
            Held = $held
            Notes = @(if ($Coverage.PSObject.Properties['Notes']) { @($Coverage.Notes) | Where-Object { $_ } })
            Items = $merged
            Path = $null
        }
        if ($Save -and $PSCmdlet.ShouldProcess($plan.TenantId, 'Save coverage plan')) {
            $plan.Path = Join-Path (Join-Path (Get-NSPConditionalAccessLocalPath -Kind Plans -ConfigRoot $ConfigRoot) $plan.TenantId) ('coverage-' + (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss') + '.json')
            Save-NSPConditionalAccessJson -InputObject $plan -Path $plan.Path
        }
        return $plan
    }
    $settings = $Coverage.Settings
    $planSlot = if ($Coverage.PSObject.Properties['TargetSlot'] -and $Coverage.TargetSlot) { [string]$Coverage.TargetSlot } else { 'MFACatchAll' }
    $cloud = $Coverage.Cloud
    $ad = $Coverage.ActiveDirectory
    if ($TargetSlot -and $TargetSlot -ne $planSlot) {
        $planSlot = $TargetSlot
        if ($cloud) {
            $slotTarget = if ($cloud.PSObject.Properties['Targets']) { Get-NSPConditionalAccessMapValue $cloud.Targets $planSlot } else { $null }
            if (-not $slotTarget) { throw "The coverage result has no $planSlot group. Take the coverage again with a version that lists every slot's groups." }
            $cloud = $cloud.PSObject.Copy()
            $cloud.TargetGroup = $slotTarget.TargetGroup
            $cloud.TargetProblem = $slotTarget.TargetProblem
            $cloud.OnPremTargetGroup = $slotTarget.OnPremTargetGroup
        }
        if ($ad) {
            $ad = $ad.PSObject.Copy()
            $ad.TargetGroup = if ($ad.PSObject.Properties['Targets']) { Get-NSPConditionalAccessMapValue $ad.Targets $planSlot } else { $null }
        }
    }
    # What being in the target group means for the user, for each item's reason.
    $effect = switch ($planSlot) {
        'EnableMFA' { 'They must use MFA when signing in away from the office (NSP-BASE-MFA-01).' }
        'RestrictExternal' { 'Office only: their sign-ins away from the trusted locations are blocked (NSP-BASE-BLOCK-01).' }
        'MFAExempt' { 'No MFA policy applies to them, and coverage stops reporting them. Only for accounts that cannot do MFA (kiosks, scanners, shared devices).' }
        default { 'MFA on mobile devices and for Intune (the INTUNE policies).' }
    }
    $items = [System.Collections.Generic.List[object]]::new()
    $held = [System.Collections.Generic.List[string]]::new()
    function Add-PlanItem {
        param([string]$ItemId, [string]$Action, [string]$DisplayName, $Body, [string]$Reason)
        $items.Add([pscustomobject][ordered]@{
                ItemId = $ItemId; Kind = 'Coverage'; Action = $Action; Decision = 'Pending'
                DefinitionId = $null; DisplayName = $DisplayName; Confidence = $null; Score = $null
                LiveObjectId = $null; LiveDisplayName = $null; LiveState = $null; DependsOn = @()
                Reason = $Reason; Differences = @(); Warnings = @(); DesiredBody = $Body; DesiredHash = $null; LiveHash = $null
            })
    }

    $evaluated = 0
    if ($cloud) {
        if (-not $cloud.Evaluated) { $held.Add("The Cloud side could not be evaluated: $(@($cloud.Errors) -join ' ')") }
        $evaluated = [math]::Max($evaluated, [int]$cloud.UsersEvaluated)
        $cloudUsers = @($cloud.Uncovered)
        if ($cloudUsers.Count -and -not $cloud.TargetGroup) {
            if ($planSlot -eq 'MFACatchAll') { $held.Add("Cloud-only users are uncovered, but: $($cloud.TargetProblem)") }
            else {
                # A bulk add to an on-premises EnableMFA cannot take cloud-only users; list them
                # instead of holding everyone else.
                foreach ($user in $cloudUsers) {
                    $items.Add([pscustomobject][ordered]@{
                            ItemId = "cloud:$($user.UserPrincipalName)"; Kind = 'Coverage'; Action = 'CoverageSkipped'; Decision = 'NotActionable'
                            DefinitionId = $null; DisplayName = $user.UserPrincipalName; Confidence = $null; Score = $null
                            LiveObjectId = $null; LiveDisplayName = $null; LiveState = $null; DependsOn = @()
                            Reason = "Cloud-only user '$($user.DisplayName)' was not added: $($cloud.TargetProblem) Add them by hand, or to MFACatchAll."
                            Differences = @(); Warnings = @(); DesiredBody = [ordered]@{ userPrincipalName = $user.UserPrincipalName }; DesiredHash = $null; LiveHash = $null
                        })
                }
                $cloudUsers = @()
            }
        }
        # No cloud-only target group holds the plan (above); the items still name the user, never a blank group.
        $cloudGroupName = if ($cloud.TargetGroup) { [string]$cloud.TargetGroup.DisplayName } else { "(no cloud-only $planSlot group)" }
        foreach ($user in $cloudUsers) {
            Add-PlanItem "cloud:$($user.UserPrincipalName)" 'AddCloudMember' "$($user.UserPrincipalName) -> $cloudGroupName" ([ordered]@{
                    groupId = $(if ($cloud.TargetGroup) { $cloud.TargetGroup.Id }); groupName = $(if ($cloud.TargetGroup) { $cloud.TargetGroup.DisplayName }); userId = $user.Id; userPrincipalName = $user.UserPrincipalName
                    coverageGroupIds = @($cloud.CoverageGroupIds)
                }) "Cloud-only user '$($user.DisplayName)' is in no coverage group. Adding to $($cloudGroupName): $effect"
        }
    }
    if ($ad) {
        if (-not $ad.Evaluated) { $held.Add("The ActiveDirectory side could not be evaluated: $(@($ad.Errors) -join ' ')") }
        $evaluated = [math]::Max($evaluated, [int]$ad.UsersEvaluated)
        $adUsers = @($ad.Uncovered)
        if ($adUsers.Count -and -not $ad.TargetGroup) {
            if ($planSlot -eq 'MFACatchAll') { $held.Add("AD users are uncovered, but the on-premises $planSlot group could not be found.") }
            else {
                foreach ($user in $adUsers) {
                    $items.Add([pscustomobject][ordered]@{
                            ItemId = "onprem:$($user.SamAccountName)"; Kind = 'Coverage'; Action = 'CoverageSkipped'; Decision = 'NotActionable'
                            DefinitionId = $null; DisplayName = $user.SamAccountName; Confidence = $null; Score = $null
                            LiveObjectId = $null; LiveDisplayName = $null; LiveState = $null; DependsOn = @()
                            Reason = "AD user '$($user.DisplayName)' was not added: there is no on-premises $planSlot group. Create it in AD (and bind it in the tenant profile), or set the exempt group with Set-NSPConditionalAccessCoverageSetting -ExemptGroup."
                            Differences = @(); Warnings = @(); DesiredBody = [ordered]@{ userPrincipalName = $user.UserPrincipalName }; DesiredHash = $null; LiveHash = $null
                        })
                }
                $adUsers = @()
            }
        }
        foreach ($user in $adUsers) {
            Add-PlanItem "onprem:$($user.SamAccountName)" 'AddOnPremMember' "$($user.SamAccountName) -> $($ad.TargetGroup.Name) (on-premises)" ([ordered]@{
                    groupIdentity = $ad.TargetGroup.Identity; groupName = $ad.TargetGroup.Name; samAccountName = $user.SamAccountName; objectGuid = $user.ObjectGuid; userPrincipalName = $user.UserPrincipalName
                }) "AD user '$($user.DisplayName)' is in no coverage group and not exempt. Adding to $($ad.TargetGroup.Name) (once synced): $effect"
        }
    } elseif ($cloud -and @($cloud.SyncedUncovered).Count) {
        foreach ($user in @($cloud.SyncedUncovered)) {
            Add-PlanItem "onprem:$($user.SamAccountName)" 'AddOnPremMember' "$($user.SamAccountName) -> $($cloud.OnPremTargetGroup.Name) (on-premises)" ([ordered]@{
                    groupIdentity = $cloud.OnPremTargetGroup.Identity; groupName = $cloud.OnPremTargetGroup.Name; samAccountName = $user.SamAccountName; objectGuid = $null; userPrincipalName = $user.UserPrincipalName
                }) "Synced user '$($user.DisplayName)' is in no coverage group (seen from the cloud; the ActiveDirectory side was not run). Their membership comes from AD."
        }
    }

    if ($PSBoundParameters.ContainsKey('Only')) {
        $kept = @($items | Where-Object { $_.ItemId -in $Only })
        $items.Clear()
        foreach ($item in $kept) { $items.Add($item) }
    }
    $count = @($items | Where-Object { $_.Action -ne 'CoverageSkipped' }).Count
    $limit = [int]$settings.MaxAdds
    if ($PSBoundParameters.ContainsKey('MaxAdds') -and $MaxAdds -lt $limit) { $limit = $MaxAdds }
    $percent = if ($evaluated) { [math]::Round(100 * $count / $evaluated, 1) } else { 0 }
    if (-not $AllowLargeChange -and ($count -gt $limit -or $percent -gt $settings.MaxAddsPercent)) {
        $held.Add("$count add(s) is $percent% of $evaluated evaluated user(s), over the rail ($limit adds or $($settings.MaxAddsPercent)%). This usually means a group read failed or a group is missing. Check the coverage result; for a first run, re-plan with -AllowLargeChange.")
    }
    if ($held.Count) {
        foreach ($item in $items) {
            $item.Action = 'CoverageHeld'; $item.Decision = 'NotActionable'; $item.Warnings = @($held)
            $item.Reason = "Held, not added: $($item.DisplayName -replace ' -> .*$', '') is in no coverage group, but this plan is held (see why above)."
        }
    }

    $plan = [pscustomobject][ordered]@{
        SchemaVersion = 1
        PlanKind = 'Coverage'
        PlanId = [guid]::NewGuid().ToString()
        CreatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
        TenantId = $Coverage.TenantId
        TenantDomain = $Coverage.TenantDomain
        CoverageCapturedAtUtc = $Coverage.CapturedAtUtc
        TargetSlot = $planSlot
        Held = @($held)
        Notes = @(if ($Coverage.PSObject.Properties['Notes']) { @($Coverage.Notes) | Where-Object { $_ } })
        Items = $items.ToArray()
        Path = $null
    }
    if ($Save -and $PSCmdlet.ShouldProcess($plan.TenantId, 'Save coverage plan')) {
        $plan.Path = Join-Path (Join-Path (Get-NSPConditionalAccessLocalPath -Kind Plans -ConfigRoot $ConfigRoot) $plan.TenantId) ('coverage-' + (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss') + '.json')
        Save-NSPConditionalAccessJson -InputObject $plan -Path $plan.Path
    }
    $plan
}
