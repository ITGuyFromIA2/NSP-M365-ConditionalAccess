function Invoke-NSPConditionalAccessPlanReview {
    <#
    .SYNOPSIS
        Dashboard: walks the operator through a saved plan's decisions, one item at a time.
    .DESCRIPTION
        Shows the summary, then offers each decidable item: its reason, field differences, and
        warnings, then Approve, Skip, or Back. Decisions go through Set-NSPConditionalAccessPlanDecision,
        exactly as from the command line. Returns the number of approved items.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][string]$PlanPath
    )

    while ($true) {
        $plan = Get-Content -LiteralPath $PlanPath -Raw | ConvertFrom-Json
        Get-NSPConditionalAccessPlanSummary -Plan $plan | Format-Table ItemId, Action, Decision, Changes, Notes -Wrap | Out-Host
        $decidable = @($plan.Items | Where-Object Decision -ne 'NotActionable')
        if (-not $decidable.Count) {
            Write-NSPConsoleLine 'Nothing in this plan needs a decision.' -Role Muted
            return 0
        }
        $choices = @($decidable | ForEach-Object { [pscustomobject]@{ Label = "[$($_.Decision)] $($_.ItemId): $($_.Action)"; Value = $_.ItemId } }) +
        [pscustomobject]@{ Label = 'Done reviewing'; Value = '<done>' }
        $picked = Read-NSPChoice -Prompt 'Review an item' -Choices $choices
        if ($null -eq $picked -or $picked -eq '<done>') { break }

        $item = @($plan.Items | Where-Object ItemId -eq $picked)[0]
        Write-NSPConsoleLine "$($item.ItemId): $($item.Action)" -Role Heading
        Write-NSPConsoleLine $item.Reason
        foreach ($difference in @($item.Differences)) {
            if ($difference) { Write-NSPConsoleLine "  $($difference.Field): live $(@($difference.Live) -join ', ') -> planned $(@($difference.Desired) -join ', ')" -Role Muted }
        }
        foreach ($warning in @($item.Warnings)) { if ($warning) { Write-NSPConsoleLine "  Warning: $warning" -Role Warning } }
        if ($item.Impact) { Write-NSPConsoleLine "  $($item.Impact)" -Role Muted }
        $decision = Read-NSPChoice -Prompt 'Decision' -Choices @(
            [pscustomobject]@{ Label = 'Approve'; Value = 'Approve' }
            [pscustomobject]@{ Label = 'Skip'; Value = 'Skip' }
            [pscustomobject]@{ Label = 'Back'; Value = 'Back' }
        )
        if ($decision -in 'Approve', 'Skip') {
            $note = if ($decision -eq 'Skip') { Read-NSPConditionalAccessText -Prompt 'Note (optional)' } else { $null }
            Set-NSPConditionalAccessPlanDecision -Plan $PlanPath -ItemId $item.ItemId -Decision $decision -Note $note -Confirm:$false | Out-Null
        }
    }
    @((Get-Content -LiteralPath $PlanPath -Raw | ConvertFrom-Json).Items | Where-Object Decision -eq 'Approved').Count
}
