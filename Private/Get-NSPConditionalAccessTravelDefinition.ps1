function Get-NSPConditionalAccessTravelDefinition {
    <#
    .SYNOPSIS
        Generates the TravelMFA policy definitions for a tenant profile's active travel entries.
    .DESCRIPTION
        Conditional Access cannot say "block unless in group X and in country Y" in one policy, so:
          - NSP-TRAVEL-<ISO>-01 / NSP-TRAVEL-TRIP-<NN>: the entry's travel group is blocked everywhere
            except the home country and the entry's countries (every stop, for a trip).
          - NSP-TRAVEL-SESSION-01: every active travel group must use MFA, with a sign-in frequency
            of Travel.SessionHours (default 12).
        NSP-BASE-GEO-01 excludes a travel group only once its travel policy is On
        ({TravelGroups:Enforced}), so there is never a window without a country restriction.
        Definitions are generated in the file format and validated like shipped ones.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$TenantProfile,
        [datetime]$Today = (Get-Date).Date
    )

    $active = @(Get-NSPConditionalAccessTravelEntry -TenantProfile $TenantProfile -Today $Today | Where-Object Status -eq 'Active')
    foreach ($entry in $active) {
        $where = if ($entry.Kind -eq 'Trip') { "every stop of the trip ($($entry.Countries -join ', '))" } else { $entry.Countries -join ', ' }
        @{
            Id = $entry.PolicyId
            Name = if ($entry.Kind -eq 'Trip') { "Trip: $($entry.Name)" } else { "Travel: allow $($entry.Countries -join ', ')" }
            Version = 1
            Description = "Members of the travel group are blocked everywhere except the home country and $where."
            DefaultState = 'reportOnly'
            Users = @{
                IncludeGroups = @("{TravelGroup:$($entry.Key)}")
                ExcludeUsers = @('{BreakGlass}', '{ServiceAccounts}')
            }
            Applications = @{ Include = @('All') }
            Locations = @{
                Include = @('All')
                Exclude = @(@('{Country:Home}') + @($entry.Countries | ForEach-Object { "{Country:$_}" }))
            }
            Grant = @{ Operator = 'OR'; BuiltInControls = @('block') }
        }
    }
    if ($active.Count) {
        $hours = Get-NSPConditionalAccessMapValue (Get-NSPConditionalAccessMapValue $TenantProfile 'Travel') 'SessionHours'
        if (-not $hours) { $hours = 12 }
        @{
            Id = 'NSP-TRAVEL-SESSION-01'
            Name = 'Travel: MFA and session length for travelers'
            Version = 1
            Description = "Every active travel group must use MFA and sign in again every $hours hour(s)."
            DefaultState = 'reportOnly'
            Users = @{
                IncludeGroups = @('{TravelGroups:Active}')
                ExcludeUsers = @('{BreakGlass}', '{ServiceAccounts}')
            }
            Applications = @{ Include = @('All') }
            Grant = @{ Operator = 'OR'; BuiltInControls = @('mfa') }
            Session = @{ SignInFrequency = @{ Value = [int]$hours; Type = 'hours' } }
        }
    }
}
