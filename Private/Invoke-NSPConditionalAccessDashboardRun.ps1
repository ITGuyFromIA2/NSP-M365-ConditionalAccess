function Invoke-NSPConditionalAccessDashboardRun {
    <#
    .SYNOPSIS
        Dashboard: journals a plan's approved items, previews them, and runs them after confirmation.
    .DESCRIPTION
        The executor still confirms each item (answer A for all). Pass -RunPath to resume an
        existing journal instead of creating one.
    #>
    [CmdletBinding()]
    param(
        [string]$PlanPath,
        [string]$RunPath,
        [string]$TenantProfile
    )

    if (-not $RunPath) {
        $plan = Get-Content -LiteralPath $PlanPath -Raw | ConvertFrom-Json
        if (-not @($plan.Items | Where-Object Decision -eq 'Approved').Count) {
            Write-NSPConsoleLine 'No item is approved; nothing to run.' -Role Warning
            return
        }
        $runArgs = @{ Plan = $PlanPath }
        if ($TenantProfile) { $runArgs.TenantProfile = $TenantProfile }
        $RunPath = (New-NSPConditionalAccessDeploymentRun @runArgs).Path
    }
    Write-NSPConsoleLine 'Will run, in this order:' -Role Heading
    Invoke-NSPConditionalAccessDeploymentRun -Run $RunPath | Format-Table ItemId, Action, Target, NextStage -Wrap | Out-Host
    if (-not (Read-NSPConfirm -Prompt 'Run these against the tenant now?')) {
        Write-NSPConsoleLine "Not run. The journal is saved: $RunPath" -Role Muted
        return
    }
    try {
        Invoke-NSPConditionalAccessDeploymentRun -Run $RunPath -Execute | Format-Table ItemId, Result, Message, Notes -Wrap | Out-Host
    } catch {
        Write-NSPConsoleLine "$_" -Role Error
    }
}
