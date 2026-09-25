function Set-NSPConditionalAccessCoverageSetting {
    <#
    .SYNOPSIS
        Changes a tenant profile's coverage settings (exempt group, guests, and the size rails).
    .DESCRIPTION
        Only the parameters given are changed; the others keep their stored or default values
        (see Get-NSPConditionalAccessCoverage). The profile is rewritten atomically.
    .EXAMPLE
        Set-NSPConditionalAccessCoverageSetting -TenantProfile $profilePath -ExemptGroup 'Group-MFAExempt' -MaxAdds 40
    .EXAMPLE
        Set-NSPConditionalAccessCoverageSetting -TenantProfile $profilePath -ExemptGroup ''   # this tenant has no exempt group
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$TenantProfile,
        [AllowEmptyString()][string]$ExemptGroup,
        [bool]$IncludeGuests,
        [ValidateRange(1, 100000)][int]$MaxAdds,
        [ValidateRange(1, 100)][int]$MaxAddsPercent
    )

    $content = Get-Content -LiteralPath $TenantProfile -Raw | ConvertFrom-Json
    $current = Get-NSPConditionalAccessCoverageSetting -TenantProfile $content
    $coverage = [ordered]@{
        ExemptGroup = $current.ExemptGroup
        IncludeGuests = $current.IncludeGuests
        MaxAdds = $current.MaxAdds
        MaxAddsPercent = $current.MaxAddsPercent
        Scheduled = $current.Scheduled
    }
    foreach ($name in 'ExemptGroup', 'IncludeGuests', 'MaxAdds', 'MaxAddsPercent') {
        if ($PSBoundParameters.ContainsKey($name)) { $coverage[$name] = $PSBoundParameters[$name] }
    }
    $content | Add-Member -NotePropertyName Coverage -NotePropertyValue ([pscustomobject]$coverage) -Force
    if ($PSCmdlet.ShouldProcess($TenantProfile, 'Update coverage settings')) {
        Save-NSPConditionalAccessJson -InputObject $content -Path $TenantProfile
    }
    [pscustomobject]$coverage
}
