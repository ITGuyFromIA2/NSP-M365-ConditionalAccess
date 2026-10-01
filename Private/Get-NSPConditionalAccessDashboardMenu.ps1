function Get-NSPConditionalAccessDashboardMenu {
    <#
    .SYNOPSIS
        The dashboard's categories and actions. Each action receives the dashboard session
        (TenantId, ConfigRoot, State) and only calls the module's public commands, so the dashboard
        adds no write path of its own.
    .DESCRIPTION
        Legacy V2 menu intents and where they went:
          2 Connect to a different tenant       -> Connection > Connect
          3/4 Search strings, group/breakglass  -> Tenant profile > Build or rebuild the profile
          5 Add/remove named locations          -> planned (CreateNamedLocation) and Travel
          6 Inspect current rules (detailed)    -> Discover > Inspect a live policy
          7 Add rules from the predefined list  -> Deploy > Plan, review, and run
          9/10 Export / import                  -> the saved inventory and tenant profile files
    #>
    [CmdletBinding()]
    param()

    [ordered]@{
        '1' = @{
            Title = 'Discover'
            Items = @(
                @{ Id = 'Inventory'; Label = 'Take an inventory (read-only snapshot, saved)'; Action = {
                        param($s)
                        $inventory = Get-NSPConditionalAccessInventory -Save -ConfigRoot $s.ConfigRoot
                        Write-NSPConsoleLine "Saved $($inventory.SavedPath): $(@($inventory.Policies).Count) policies, $(@($inventory.NamedLocations).Count) named locations." -Role Success
                        $mismatch = @($inventory.RoleTableCheck | Where-Object Status -ne 'Match')
                        if ($mismatch.Count) { $mismatch | Format-Table -Wrap | Out-Host }
                    }
                }
                @{ Id = 'Preflight'; Label = 'Preflight: lockout and breakglass checks'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -Inventory -TenantProfile
                        Test-NSPConditionalAccessTenant -Inventory $s.State.Inventory.FullName -TenantProfile $s.State.ProfilePath | Format-Table Severity, Rule, Subject, Message -Wrap | Out-Host
                    }
                }
                @{ Id = 'InspectPolicy'; Label = 'Inspect a live policy in detail'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -Inventory
                        $inventory = Get-Content -LiteralPath $s.State.Inventory.FullName -Raw | ConvertFrom-Json
                        $choices = @($inventory.Policies | Sort-Object displayName | ForEach-Object { [pscustomobject]@{ Label = "$($_.displayName) [$($_.state)]"; Value = $_ } })
                        if (-not $choices.Count) { Write-NSPConsoleLine 'The inventory has no policies.' -Role Muted; return }
                        $policy = Read-NSPChoice -Prompt 'Policy' -Choices $choices
                        if ($null -eq $policy) { return }
                        $canonical = ConvertTo-NSPConditionalAccessCanonicalPolicy -Policy $policy
                        Write-NSPConsoleLine "$($policy.displayName)  [$($policy.state)]  $($policy.id)" -Role Heading
                        foreach ($key in $canonical.Keys) { Write-NSPConsoleLine ("  {0,-40} {1}" -f $key, (@($canonical[$key]) -join ', ')) }
                    }
                }
                @{ Id = 'BackendParity'; Label = 'Check that REST and the Graph cmdlets see the same policies'; Action = {
                        param($s)
                        $rows = @(Test-NSPConditionalAccessBackendParity -ConfigRoot $s.ConfigRoot | Where-Object { -not $_.Match })
                        if ($rows.Count) { $rows | Format-Table -Wrap | Out-Host } else { Write-NSPConsoleLine 'Both backends agree on every policy.' -Role Success }
                    }
                }
            )
        }
        '2' = @{
            Title = 'Tenant profile'
            Items = @(
                @{ Id = 'BuildProfile'; Label = 'Build or rebuild the profile (breakglass, service accounts, groups, countries)'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -Inventory
                        $force = $false
                        if ($s.State.ProfilePath) {
                            if (-not (Read-NSPConfirm -Prompt 'A profile exists. Replace it with a new one built from the latest inventory?')) { return }
                            $force = $true
                        }
                        $built = New-NSPConditionalAccessTenantProfile -Inventory $s.State.Inventory.FullName -Interactive -Force:$force -ConfigRoot $s.ConfigRoot
                        Write-NSPConsoleLine "Saved $($built.Path)." -Role Success
                    }
                }
                @{ Id = 'ShowProfile'; Label = 'Show the profile bindings'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $p = $s.State.Profile
                        Write-NSPConsoleLine "Breakglass: $(@($p.BreakGlass.Labels) -join ', ')"
                        Write-NSPConsoleLine "Service accounts: $(@($p.ServiceAccounts.Labels) -join ', ')"
                        foreach ($slot in $p.Groups.PSObject.Properties) {
                            Write-NSPConsoleLine ("  {0,-22} {1}" -f $slot.Name, $(if ($slot.Value.Missing) { "missing (planned: $($slot.Value.DefaultName))" } else { @($slot.Value.Labels) -join ', ' }))
                        }
                        Write-NSPConsoleLine "Home country: $($p.HomeCountry); hybrid: $($p.Hybrid)"
                        $registration = if ($p.PSObject.Properties['Options'] -and $p.Options.Registration) { $p.Options.Registration } else { 'TrustedLocations (default)' }
                        Write-NSPConsoleLine "Registration protection: $registration"
                    }
                }
                @{ Id = 'Registration'; Label = 'Choose how security-info registration is protected (trusted locations or TAP)'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $mode = Read-NSPChoice -Prompt 'Registration' -Choices @(
                            [pscustomobject]@{ Label = 'TrustedLocations: MFA to register outside trusted locations (NSP-BASE-REG-01)'; Value = 'TrustedLocations' }
                            [pscustomobject]@{ Label = 'TapOutsideTrusted: a Temporary Access Pass to register outside trusted locations (NSP-BASE-REG-02)'; Value = 'TapOutsideTrusted' }
                            [pscustomobject]@{ Label = 'TapEverywhere: a Temporary Access Pass to register anywhere, no static office IP (NSP-BASE-REG-03)'; Value = 'TapEverywhere' }
                        )
                        if (-not $mode) { return }
                        Set-NSPConditionalAccessTenantOption -TenantProfile $s.State.ProfilePath -Registration $mode -Confirm:$false | Out-Null
                        Write-NSPConsoleLine "Registration = $mode. Next: Discover > Preflight (checks the Temporary Access Pass method), then Deploy policies > Plan." -Role Success
                    }
                }
            )
        }
        '3' = @{
            Title = 'Deploy policies'
            Items = @(
                @{ Id = 'Plan'; Label = 'Plan, review, and run (create, adopt, update)'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -Inventory -TenantProfile
                        $plan = New-NSPConditionalAccessDeploymentPlan -Inventory $s.State.Inventory.FullName -TenantProfile $s.State.ProfilePath -Save -ConfigRoot $s.ConfigRoot
                        if ((Invoke-NSPConditionalAccessPlanReview -PlanPath $plan.Path) -and (Read-NSPConfirm -Prompt 'Run the approved items now?')) {
                            Invoke-NSPConditionalAccessDashboardRun -PlanPath $plan.Path
                        }
                    }
                }
                @{ Id = 'Runs'; Label = 'Show run journals, and resume one'; Action = {
                        param($s)
                        if (-not @($s.State.Runs).Count) { Write-NSPConsoleLine 'No runs yet.' -Role Muted; return }
                        $s.State.Runs | Select-Object -First 15 | Format-Table RunId, Status, Items, Updated | Out-Host
                        $open = @($s.State.RunsNeedingAttention | Where-Object Status -in 'Failed', 'Paused', 'InProgress')
                        if (-not $open.Count) { return }
                        $run = Read-NSPChoice -Prompt 'Resume a run' -Choices @($open | ForEach-Object { [pscustomobject]@{ Label = "$($_.RunId) ($($_.Status))"; Value = $_.Path } })
                        if ($run) { Invoke-NSPConditionalAccessDashboardRun -RunPath $run }
                    }
                }
                @{ Id = 'Undo'; Label = 'Undo a run (reviewed like any plan)'; Color = 'Yellow'; Action = {
                        param($s)
                        if (-not @($s.State.Runs).Count) { Write-NSPConsoleLine 'No runs yet.' -Role Muted; return }
                        $run = Read-NSPChoice -Prompt 'Run to undo' -Choices @($s.State.Runs | Select-Object -First 15 | ForEach-Object { [pscustomobject]@{ Label = "$($_.RunId) ($($_.Status), $($_.Items) item(s))"; Value = $_.Path } })
                        if (-not $run) { return }
                        $plan = New-NSPConditionalAccessUndoPlan -Run $run -Save -ConfigRoot $s.ConfigRoot
                        if ((Invoke-NSPConditionalAccessPlanReview -PlanPath $plan.Path) -and (Read-NSPConfirm -Prompt 'Run the approved undo items now?')) {
                            Invoke-NSPConditionalAccessDashboardRun -PlanPath $plan.Path
                        }
                    }
                }
            )
        }
        '4' = @{
            Title = 'Enforce (report-only to On)'
            Items = @(
                @{ Id = 'Impact'; Label = 'Read report-only sign-in results (needs Entra ID P1)'; Action = {
                        param($s)
                        $days = [int](Read-NSPConditionalAccessText -Prompt 'Days of sign-ins to read' -Default '7')
                        $impact = Get-NSPConditionalAccessReportOnlyImpact -Days $days -Save -ConfigRoot $s.ConfigRoot
                        if (-not $impact.Available) { Write-NSPConsoleLine $impact.Reason -Role Warning; return }
                        $impact.Policies | Format-Table DisplayName, WouldBlock, WouldInterrupt, Satisfied, UsersAffected -Wrap | Out-Host
                        if ($impact.Truncated) { Write-NSPConsoleLine "Stopped after $($impact.SignInsRead) sign-ins; counts are partial." -Role Warning }
                    }
                }
                @{ Id = 'Promote'; Label = 'Plan and run promotions to On'; Color = 'Yellow'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -Inventory -TenantProfile
                        $promoteArgs = @{ Inventory = $s.State.Inventory.FullName; TenantProfile = $s.State.ProfilePath; Save = $true; ConfigRoot = $s.ConfigRoot }
                        if ($s.State.Impact) { $promoteArgs.Impact = $s.State.Impact.FullName } else { Write-NSPConsoleLine 'No sign-in results saved; the plan will warn. See Read report-only sign-in results.' -Role Warning }
                        $plan = New-NSPConditionalAccessPromotionPlan @promoteArgs
                        if ((Invoke-NSPConditionalAccessPlanReview -PlanPath $plan.Path) -and (Read-NSPConfirm -Prompt 'Run the approved promotions now?')) {
                            Invoke-NSPConditionalAccessDashboardRun -PlanPath $plan.Path
                        }
                    }
                }
                @{ Id = 'Rollback'; Label = 'Plan and run a rollback from On to report-only'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -Inventory -TenantProfile
                        $plan = New-NSPConditionalAccessPromotionPlan -Inventory $s.State.Inventory.FullName -TenantProfile $s.State.ProfilePath -TargetState ReportOnly -Save -ConfigRoot $s.ConfigRoot
                        if ((Invoke-NSPConditionalAccessPlanReview -PlanPath $plan.Path) -and (Read-NSPConfirm -Prompt 'Run the approved rollbacks now?')) {
                            Invoke-NSPConditionalAccessDashboardRun -PlanPath $plan.Path
                        }
                    }
                }
            )
        }
        '5' = @{
            Title = 'Travel'
            Items = @(
                @{ Id = 'ListTravel'; Label = 'List travel entries'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $entries = @(Get-NSPConditionalAccessTravel -TenantProfile $s.State.ProfilePath)
                        if ($entries.Count) { $entries | Format-Table -Wrap | Out-Host } else { Write-NSPConsoleLine 'No travel entries.' -Role Muted }
                    }
                }
                @{ Id = 'TravelOverlap'; Label = 'Check for travelers in more than one travel group'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $rows = @(Test-NSPConditionalAccessTravelOverlap -TenantProfile $s.State.ProfilePath -ConfigRoot $s.ConfigRoot)
                        if ($rows.Count) { $rows | Format-Table UserPrincipalName, Entries, Message -Wrap | Out-Host } else { Write-NSPConsoleLine 'No traveler is in more than one travel group.' -Role Success }
                    }
                }
                @{ Id = 'ImportTravel'; Label = 'Import existing per-country travel policies'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -Inventory -TenantProfile
                        # A -WhatIf pass shows what would be recorded; nothing is saved until confirmed.
                        $wanted = @(Import-NSPConditionalAccessTravel -Inventory $s.State.Inventory.FullName -TenantProfile $s.State.ProfilePath -WhatIf)
                        if (-not $wanted.Count) { Write-NSPConsoleLine 'No travel policies found to import.' -Role Muted; return }
                        $wanted | Format-Table Result, Policy, Key, Group, Notes -Wrap | Out-Host
                        if (@($wanted | Where-Object Result -eq 'Imported').Count -and (Read-NSPConfirm -Prompt 'Record the imported entries in the tenant profile?')) {
                            Import-NSPConditionalAccessTravel -Inventory $s.State.Inventory.FullName -TenantProfile $s.State.ProfilePath -Confirm:$false | Out-Null
                            Write-NSPConsoleLine 'Recorded. Next: Deploy policies > Plan, review, and run (the imported policies show as AdoptOrReview).' -Role Success
                        }
                    }
                }
                @{ Id = 'AddCountry'; Label = 'Allow a country (standing travel group)'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $iso = Read-NSPConditionalAccessText -Prompt 'Two-letter country code'
                        if ($iso) { Add-NSPConditionalAccessTravel -TenantProfile $s.State.ProfilePath -Country $iso -Confirm:$false | Format-Table Key, PolicyId, DefaultName | Out-Host }
                        Write-NSPConsoleLine 'Next: Deploy policies > Plan, review, and run.' -Role Muted
                    }
                }
                @{ Id = 'AddTrip'; Label = 'Add a trip (every stop, with an end date)'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $name = Read-NSPConditionalAccessText -Prompt 'Trip name'
                        $countries = @((Read-NSPConditionalAccessText -Prompt 'Country codes, comma separated (include layovers)') -split '[,\s]+' | Where-Object { $_ })
                        $end = [datetime](Read-NSPConditionalAccessText -Prompt 'End date (yyyy-MM-dd)')
                        Add-NSPConditionalAccessTravel -TenantProfile $s.State.ProfilePath -TripName $name -Country $countries -EndDate $end -Confirm:$false | Format-Table Key, PolicyId, DefaultName, EndDate | Out-Host
                        Write-NSPConsoleLine 'Next: Deploy policies > Plan, review, and run.' -Role Muted
                    }
                }
                @{ Id = 'RetireTravel'; Label = 'Retire a travel entry early'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $entries = @(Get-NSPConditionalAccessTravel -TenantProfile $s.State.ProfilePath | Where-Object Status -eq 'Active')
                        if (-not $entries.Count) { Write-NSPConsoleLine 'No active travel entries.' -Role Muted; return }
                        $key = Read-NSPChoice -Prompt 'Entry to retire' -Choices @($entries | ForEach-Object { [pscustomobject]@{ Label = "$($_.Key) $($_.Name) ($($_.Countries))"; Value = $_.Key } })
                        if ($key) { Remove-NSPConditionalAccessTravel -TenantProfile $s.State.ProfilePath -Key $key -Confirm:$false | Out-Null }
                        Write-NSPConsoleLine 'Retirement requested. Plan and run twice: GEO-01 first, then the deletion.' -Role Muted
                    }
                }
            )
        }
        '6' = @{
            Title = 'Coverage (MFACatchAll)'
            Items = @(
                @{ Id = 'Coverage'; Label = 'Find uncovered users, review, and add them'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $coverage = Get-NSPConditionalAccessCoverage -TenantProfile $s.State.ProfilePath -Save -ConfigRoot $s.ConfigRoot
                        foreach ($side in 'Cloud', 'ActiveDirectory') {
                            $result = $coverage.$side
                            if ($result) { Write-NSPConsoleLine "$($side): $($result.UsersEvaluated) evaluated, $(@($result.Uncovered).Count) uncovered$(if (-not $result.Evaluated) { " - NOT EVALUATED: $(@($result.Errors) -join ' ')" })" }
                        }
                        $plan = New-NSPConditionalAccessCoveragePlan -Coverage $coverage -Save -ConfigRoot $s.ConfigRoot
                        foreach ($reason in @($plan.Held)) { Write-NSPConsoleLine "Held: $reason" -Role Warning }
                        if ((Invoke-NSPConditionalAccessPlanReview -PlanPath $plan.Path) -and (Read-NSPConfirm -Prompt 'Add the approved users now? This restricts their access.')) {
                            Invoke-NSPConditionalAccessDashboardRun -PlanPath $plan.Path -TenantProfile $s.State.ProfilePath
                        }
                    }
                }
                @{ Id = 'ScheduledStatus'; Label = 'Scheduled coverage: status and last run'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        (Get-NSPConditionalAccessCoverageSetting -TenantProfile $s.State.Profile) | Format-List | Out-Host
                        $job = $s.State.LastCoverageJob
                        if ($job) { Write-NSPConsoleLine "Last run $($job.FinishedAtUtc): $($job.Status). $(@($job.Messages) -join ' ') $(@($job.Warnings) -join ' ')" }
                    }
                }
                @{ Id = 'InstallScheduled'; Label = 'Set up scheduled coverage (app, certificate, task)'; Color = 'Yellow'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $app = Register-NSPConditionalAccessCoverageApp -TenantId $s.TenantId -ConfigRoot $s.ConfigRoot
                        $app | Format-List Status, AppName, Actions, CertificateThumbprint, CertificateNotAfter | Out-Host
                        if ($app.Status -eq 'PlanOnly' -and (Read-NSPConfirm -Prompt 'Apply the coverage app registration?')) {
                            Register-NSPConditionalAccessCoverageApp -TenantId $s.TenantId -ConfigRoot $s.ConfigRoot -Execute | Format-List Status | Out-Host
                        }
                        $task = Install-NSPConditionalAccessCoverageTask -TenantProfile $s.State.ProfilePath -ConfigRoot $s.ConfigRoot
                        $task | Format-List Status, TaskName, RunAs, Sides, MaxAdds, FirstRun, EveryHours, Problems, Notes | Out-Host
                        if ($task.Status -eq 'PlanOnly' -and (Read-NSPConfirm -Prompt 'Install the task and enable scheduled coverage?')) {
                            Install-NSPConditionalAccessCoverageTask -TenantProfile $s.State.ProfilePath -ConfigRoot $s.ConfigRoot -Execute | Format-List Status | Out-Host
                        }
                    }
                }
                @{ Id = 'MailSetup'; Label = 'E-mail scheduled reports (scoped Exchange setup, then recipients)'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $from = Read-NSPConditionalAccessText -Prompt 'Sender mailbox (blank to turn e-mail off)'
                        if (-not $from) { Set-NSPConditionalAccessCoverageSetting -TenantProfile $s.State.ProfilePath -MailFrom '' -Confirm:$false | Out-Null; Write-NSPConsoleLine 'Report e-mail is off.' -Role Muted; return }
                        $setup = Get-NSPConditionalAccessCoverageMailSetup -TenantProfile $s.State.Profile -From $from -ConfigRoot $s.ConfigRoot
                        Write-NSPConsoleLine 'An Exchange administrator runs these once (the app can then send only as this mailbox):' -Role Heading
                        foreach ($command in $setup.Commands) { Write-NSPConsoleLine "  $command" }
                        $to = @((Read-NSPConditionalAccessText -Prompt 'Recipients, comma separated') -split '[,;\s]+' | Where-Object { $_ })
                        $when = Read-NSPChoice -Prompt 'Send when' -Choices @(
                            [pscustomobject]@{ Label = 'Problems only (held, failed, operator action, warnings)'; Value = 'Problems' }
                            [pscustomobject]@{ Label = 'Problems and any users added'; Value = 'Changes' }
                            [pscustomobject]@{ Label = 'Every run'; Value = 'Always' }
                        )
                        if ($to.Count -and $when) { Set-NSPConditionalAccessCoverageSetting -TenantProfile $s.State.ProfilePath -MailFrom $from -MailTo $to -MailWhen $when -Confirm:$false | Out-Null }
                    }
                }
                @{ Id = 'ToggleScheduled'; Label = 'Switch scheduled coverage on or off'; Action = {
                        param($s)
                        Assert-NSPConditionalAccessDashboardReady $s -TenantProfile
                        $enabled = [bool](Get-NSPConditionalAccessCoverageSetting -TenantProfile $s.State.Profile).Scheduled.Enabled
                        if (Read-NSPConfirm -Prompt "Scheduled coverage is $(if ($enabled) { 'ON' } else { 'OFF' }). Switch it $(if ($enabled) { 'off' } else { 'on' })?") {
                            Set-NSPConditionalAccessCoverageSetting -TenantProfile $s.State.ProfilePath -ScheduledEnabled (-not $enabled) -Confirm:$false | Out-Null
                        }
                    }
                }
            )
        }
    }
}
