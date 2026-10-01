function Start-NSPConditionalAccess {
    <#
    .SYNOPSIS
        Opens the guided Conditional Access dashboard for one tenant.
    .DESCRIPTION
        A two-level menu over the module's commands: Discover, Tenant profile, Deploy policies,
        Enforce, Travel, and Coverage, plus Connection for signing in and app registration. The
        header shows the tenant, the session, the latest inventory, pending decisions, runs that
        need attention, and scheduled coverage, from local files only.

        The dashboard adds no write path: every change is a plan reviewed item by item, then a
        run that confirms again per item, exactly as from the command line. One tenant at a time;
        switch from Connection.
    .EXAMPLE
        Start-NSPConditionalAccess
    .EXAMPLE
        Start-NSPConditionalAccess -Tenant 'contoso.onmicrosoft.com'
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Interactive dashboard. It writes only through commands that confirm themselves.')]
    [CmdletBinding()]
    param(
        [string]$Tenant,
        [string]$ConfigRoot
    )

    Import-NSPToolkitModule -Name 'NSP.Console' -SiblingFolder 'NSP-Console' -MinimumVersion '0.1.1'
    Import-NSPM365Graph
    function Get-KnownTenant {
        $folder = Get-NSPConditionalAccessLocalPath -Kind AppRegistrations -ConfigRoot $ConfigRoot
        if (-not (Test-Path -LiteralPath $folder)) { return }
        Get-ChildItem -LiteralPath $folder -Filter '*.json' -File | ForEach-Object {
            $record = Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
            [pscustomobject]@{ TenantId = $record.TenantId; TenantDomain = $record.TenantDomain }
        }
    }
    function Select-Tenant {
        param([string]$Wanted)
        $known = @(Get-KnownTenant)
        if ($Wanted) {
            $match = @($known | Where-Object { $_.TenantId -eq $Wanted -or $_.TenantDomain -eq $Wanted })
            if ($match.Count -ne 1) { throw "No single registered tenant matches '$Wanted'. Register the app there first (Connection > Register)." }
            return $match[0].TenantId
        }
        if ($known.Count -eq 1) { return $known[0].TenantId }
        if ($known.Count -gt 1) {
            return Read-NSPChoice -Prompt 'Tenant' -Choices @($known | Sort-Object TenantDomain | ForEach-Object { [pscustomobject]@{ Label = "$($_.TenantDomain) ($($_.TenantId))"; Value = $_.TenantId } })
        }
        $null
    }
    function Wait-Operator { Read-NSPConditionalAccessText -Prompt 'Press Enter to continue' | Out-Null }

    $session = @{ TenantId = Select-Tenant $Tenant; ConfigRoot = $ConfigRoot; State = $null }
    $menu = Get-NSPConditionalAccessDashboardMenu

    while ($true) {
        $session.State = Get-NSPConditionalAccessDashboardState -TenantId $session.TenantId -ConfigRoot $ConfigRoot
        $state = $session.State
        Write-NSPConsoleLine ''
        Write-NSPConsoleLine 'NSP Conditional Access' -Role Heading
        Write-NSPConsoleLine "  Tenant: $(if ($state.TenantId) { "$($state.TenantDomain) ($($state.TenantId))" } else { 'none registered yet - use Connection > Register' })"
        $sessionText = if ($state.Connected) { "signed in as $($state.Context.Account)" }
        elseif ($state.OtherApp) { "signed in as $($state.Context.Account) through another app ($($state.Context.ClientId)) - use Connection > Connect" }
        else { 'not connected to this tenant' }
        Write-NSPConsoleLine "  Session: $sessionText" -Role $(if ($state.Connected) { 'Success' } else { 'Warning' })
        Write-NSPConsoleLine "  Inventory: $(if ($state.Inventory) { "saved $($state.Inventory.LastWriteTime)" } else { 'none yet' }) | Profile: $(if ($state.ProfilePath) { 'yes' } else { 'none yet' })"
        Write-NSPConsoleLine "  Pending decisions in the latest plan: $($state.PendingDecisions) | Runs needing attention: $(@($state.RunsNeedingAttention).Count)"
        if ($state.Profile) {
            $scheduled = (Get-NSPConditionalAccessCoverageSetting -TenantProfile $state.Profile).Scheduled
            $job = $state.LastCoverageJob
            Write-NSPConsoleLine "  Scheduled coverage: $(if ($scheduled -and $scheduled.Enabled) { 'ON' } else { 'off' })$(if ($job) { " | last run: $($job.Status)" })" -Role $(if ($job -and $job.Status -in 'Held', 'Failed') { 'Warning' } else { 'Muted' })
        }
        Write-NSPConsoleLine '  Every change is planned, reviewed per item, and confirmed again when it runs.' -Role Muted

        $choices = @([pscustomobject]@{ Label = 'Connection, app registration, and tenant'; Value = '0' }) +
        @($menu.Keys | ForEach-Object { [pscustomobject]@{ Label = $menu[$_].Title; Value = $_ } })
        $category = Read-NSPChoice -Prompt 'Choose (Q to quit)' -Choices $choices
        if ($null -eq $category) { break }

        if ($category -eq '0') {
            $action = Read-NSPChoice -Prompt 'Connection' -Choices @(
                [pscustomobject]@{ Label = 'Connect to this tenant as the tool''s app'; Value = 'Connect' }
                [pscustomobject]@{ Label = 'Register or repair the tool''s app in a tenant (plan first)'; Value = 'Register' }
                [pscustomobject]@{ Label = 'Switch tenant'; Value = 'Switch' }
                [pscustomobject]@{ Label = 'Disconnect'; Value = 'Disconnect' }
            )
            try {
                switch ($action) {
                    'Connect' {
                        if (-not $session.TenantId) { throw 'No registered tenant. Register the app first.' }
                        $deviceCode = Read-NSPConfirm -Prompt 'Use a device code instead of the sign-in window?'
                        Connect-NSPConditionalAccessGraph -Tenant $session.TenantId -UseDeviceCode:$deviceCode -ConfigRoot $ConfigRoot | Out-Null
                        Write-NSPConsoleLine 'Connected.' -Role Success
                    }
                    'Register' {
                        $planned = Register-NSPConditionalAccessAppRegistration -ConfigRoot $ConfigRoot
                        $planned | Format-List Status, TenantDomain, AppName, ClientId, Actions, Message | Out-Host
                        if ($planned.Status -eq 'PlanOnly' -and (Read-NSPConfirm -Prompt 'Apply these actions?')) {
                            $done = Register-NSPConditionalAccessAppRegistration -TenantId $planned.TenantId -Execute -ConfigRoot $ConfigRoot
                            Write-NSPConsoleLine "$($done.Status)." -Role Success
                            # Registration left the session on Microsoft Graph PowerShell's app; nothing
                            # else in the dashboard works until it is the tool's app again.
                            Write-NSPConsoleLine 'Signing in again as the tool''s app...' -Role Muted
                            try {
                                Connect-NSPConditionalAccessGraph -Tenant $planned.TenantId -ConfigRoot $ConfigRoot | Out-Null
                                Write-NSPConsoleLine 'Connected.' -Role Success
                            } catch { Write-NSPConsoleLine "Sign-in as the tool's app did not complete: $_ Use Connection > Connect." -Role Warning }
                        }
                        if ($planned.TenantId) { $session.TenantId = $planned.TenantId }
                    }
                    'Switch' { $session.TenantId = Select-Tenant }
                    'Disconnect' { if (Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue) { Disconnect-MgGraph | Out-Null }; Write-NSPConsoleLine 'Disconnected.' -Role Muted }
                }
            } catch { Write-NSPConsoleLine "$_" -Role Error }
            if ($action) { Wait-Operator }
            continue
        }

        $items = $menu[$category].Items
        while ($true) {
            $picked = Read-NSPChoice -Prompt "$($menu[$category].Title) (Q to go back)" -Choices @($items | ForEach-Object { [pscustomobject]@{ Label = $_.Label; Value = $_.Id } })
            if ($null -eq $picked) { break }
            $item = @($items | Where-Object { $_.Id -eq $picked })[0]
            try { & $item.Action $session } catch { Write-NSPConsoleLine "$_" -Role Error }
            Wait-Operator
            $session.State = Get-NSPConditionalAccessDashboardState -TenantId $session.TenantId -ConfigRoot $ConfigRoot
        }
    }
}
