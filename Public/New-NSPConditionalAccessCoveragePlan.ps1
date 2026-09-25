function New-NSPConditionalAccessCoveragePlan {
    <#
    .SYNOPSIS
        Offline: turns a coverage result into one reviewable item per user to add to MFACatchAll.
    .DESCRIPTION
        Adding a user to MFACatchAll restricts their access, so each add is its own item:
          - AddCloudMember: a cloud-only user, added to the MFACatchAll slot's cloud-only group.
          - AddOnPremMember: an AD user (from the ActiveDirectory side), or a synced user the Cloud
            side found uncovered when the ActiveDirectory side was not run. Added to the
            on-premises MFACatchAll: directly when the run host has the ActiveDirectory module,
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
        [switch]$Save,
        [string]$ConfigRoot
    )

    if ($Coverage -is [string]) { $Coverage = Get-Content -LiteralPath $Coverage -Raw | ConvertFrom-Json }
    $settings = $Coverage.Settings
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

    $cloud = $Coverage.Cloud
    $ad = $Coverage.ActiveDirectory
    $evaluated = 0
    if ($cloud) {
        if (-not $cloud.Evaluated) { $held.Add("The Cloud side could not be evaluated: $(@($cloud.Errors) -join ' ')") }
        $evaluated = [math]::Max($evaluated, [int]$cloud.UsersEvaluated)
        if (@($cloud.Uncovered).Count -and -not $cloud.TargetGroup) { $held.Add("Cloud-only users are uncovered, but: $($cloud.TargetProblem)") }
        foreach ($user in @($cloud.Uncovered)) {
            Add-PlanItem "cloud:$($user.UserPrincipalName)" 'AddCloudMember' "$($user.UserPrincipalName) -> $($cloud.TargetGroup.DisplayName)" ([ordered]@{
                    groupId = $cloud.TargetGroup.Id; groupName = $cloud.TargetGroup.DisplayName; userId = $user.Id; userPrincipalName = $user.UserPrincipalName
                    coverageGroupIds = @($cloud.CoverageGroupIds)
                }) "Cloud-only user '$($user.DisplayName)' is in no coverage group. Adding to $($cloud.TargetGroup.DisplayName) restricts their access."
        }
    }
    if ($ad) {
        if (-not $ad.Evaluated) { $held.Add("The ActiveDirectory side could not be evaluated: $(@($ad.Errors) -join ' ')") }
        $evaluated = [math]::Max($evaluated, [int]$ad.UsersEvaluated)
        foreach ($user in @($ad.Uncovered)) {
            Add-PlanItem "onprem:$($user.SamAccountName)" 'AddOnPremMember' "$($user.SamAccountName) -> $($ad.TargetGroup.Name) (on-premises)" ([ordered]@{
                    groupIdentity = $ad.TargetGroup.Identity; groupName = $ad.TargetGroup.Name; samAccountName = $user.SamAccountName; objectGuid = $user.ObjectGuid
                }) "AD user '$($user.DisplayName)' is in no coverage group and not exempt. Adding to $($ad.TargetGroup.Name) restricts their access once synced."
        }
    } elseif ($cloud -and @($cloud.SyncedUncovered).Count) {
        foreach ($user in @($cloud.SyncedUncovered)) {
            Add-PlanItem "onprem:$($user.SamAccountName)" 'AddOnPremMember' "$($user.SamAccountName) -> $($cloud.OnPremTargetGroup.Name) (on-premises)" ([ordered]@{
                    groupIdentity = $cloud.OnPremTargetGroup.Identity; groupName = $cloud.OnPremTargetGroup.Name; samAccountName = $user.SamAccountName; objectGuid = $null
                }) "Synced user '$($user.DisplayName)' is in no coverage group (seen from the cloud; the ActiveDirectory side was not run). Their membership comes from AD."
        }
    }

    $count = $items.Count
    $limit = [int]$settings.MaxAdds
    if ($PSBoundParameters.ContainsKey('MaxAdds') -and $MaxAdds -lt $limit) { $limit = $MaxAdds }
    $percent = if ($evaluated) { [math]::Round(100 * $count / $evaluated, 1) } else { 0 }
    if (-not $AllowLargeChange -and ($count -gt $limit -or $percent -gt $settings.MaxAddsPercent)) {
        $held.Add("$count add(s) is $percent% of $evaluated evaluated user(s), over the rail ($limit adds or $($settings.MaxAddsPercent)%). This usually means a group read failed or a group is missing. Check the coverage result; for a first run, re-plan with -AllowLargeChange.")
    }
    if ($held.Count) {
        foreach ($item in $items) { $item.Action = 'CoverageHeld'; $item.Decision = 'NotActionable'; $item.Warnings = @($held) }
    }

    $plan = [pscustomobject][ordered]@{
        SchemaVersion = 1
        PlanKind = 'Coverage'
        PlanId = [guid]::NewGuid().ToString()
        CreatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
        TenantId = $Coverage.TenantId
        TenantDomain = $Coverage.TenantDomain
        CoverageCapturedAtUtc = $Coverage.CapturedAtUtc
        Held = @($held)
        Items = $items.ToArray()
        Path = $null
    }
    if ($Save -and $PSCmdlet.ShouldProcess($plan.TenantId, 'Save coverage plan')) {
        $plan.Path = Join-Path (Join-Path (Get-NSPConditionalAccessLocalPath -Kind Plans -ConfigRoot $ConfigRoot) $plan.TenantId) ('coverage-' + (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss') + '.json')
        Save-NSPConditionalAccessJson -InputObject $plan -Path $plan.Path
    }
    $plan
}
