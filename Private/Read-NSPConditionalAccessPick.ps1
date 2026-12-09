function Read-NSPConditionalAccessPick {
    <#
    .SYNOPSIS
        Dashboard: lets the operator pick several rows of a numbered list, one number at a time.
    .DESCRIPTION
        Each answer is one number: it marks that row, or unmarks it if it was marked, and the list
        is shown again. Enter on its own finishes and returns the picked rows' Value, in list order.
        A marks every row (or, with -SuggestedOnly rows present, every suggested row); N clears.
        Each row is an object with Value, Text, and optionally Detail (muted, after the text) and
        Suggested.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Rows,
        [string]$Title = 'Pick',
        [string]$Help,
        [string]$AllLabel = 'A marks all',
        [object[]]$Selected = @()
    )

    if (-not $Rows.Count) { return @() }
    $marked = @{}
    foreach ($value in $Selected) { $marked[[string]$value] = $true }
    $width = (@($Rows | ForEach-Object { ([string]$_.Text).Length }) + 10 | Measure-Object -Maximum).Maximum + 2
    $message = $null
    while ($true) {
        Clear-NSPConsole
        Write-NSPConsoleRule -Title "$Title ($($marked.Count) of $($Rows.Count) picked)"
        if ($Help) { Write-NSPConsoleLine "  $Help" -Role Muted }
        $number = 0
        foreach ($row in $Rows) {
            $number++
            $isMarked = $marked.ContainsKey([string]$row.Value)
            $detail = if ($row.PSObject.Properties['Detail']) { [string]$row.Detail } else { '' }
            Write-NSPConsoleSegment -Segment @(
                @(('  {0,3}. ' -f $number), 'Key'),
                @($(if ($isMarked) { '[x] ' } else { '[ ] ' }), $(if ($isMarked) { 'Success' } else { 'Muted' })),
                @([string]$row.Text, $(if ($isMarked) { 'Strong' } else { 'Normal' }), $width),
                @($detail, 'Muted'))
        }
        Write-NSPConsoleLine ''
        if ($message) { Write-NSPConsoleLine "  $message" -Role Warning; $message = $null }
        $answer = Read-NSPConditionalAccessText -Prompt "Number to pick or unpick, $AllLabel, N clears, Enter when done"
        if (-not $answer) { break }
        if ($answer -ieq 'A') {
            $suggested = @($Rows | Where-Object { $_.PSObject.Properties['Suggested'] -and $_.Suggested })
            foreach ($row in $(if ($suggested.Count) { $suggested } else { $Rows })) { $marked[[string]$row.Value] = $true }
            continue
        }
        if ($answer -ieq 'N') { $marked.Clear(); continue }
        if ($answer -match '^\d+$' -and [int]$answer -ge 1 -and [int]$answer -le $Rows.Count) {
            $key = [string]$Rows[[int]$answer - 1].Value
            if ($marked.ContainsKey($key)) { $marked.Remove($key) } else { $marked[$key] = $true }
            continue
        }
        $message = "'$answer' is not a number from 1 to $($Rows.Count). One number at a time."
    }
    @($Rows | Where-Object { $marked.ContainsKey([string]$_.Value) } | ForEach-Object { $_.Value })
}
