function Set-NSPConditionalAccessTenantOption {
    <#
    .SYNOPSIS
        Chooses between alternative policy definitions for a tenant, such as how security-information registration is protected.
    .DESCRIPTION
        Offline; changes only the tenant profile (Options). The next deployment plan includes the
        definitions the options select. A policy this tool already owns for a definition no
        longer selected shows as Deselected; turn it off with a Disabled promotion once its
        replacement is On, so there is no gap.

        -Registration:
          - TrustedLocations (default): NSP-BASE-REG-01. MFA to register outside trusted
            locations, unless in the ExternalRegistration group.
          - TapOutsideTrusted: NSP-BASE-REG-02. A Temporary Access Pass to register outside
            trusted locations.
          - TapEverywhere: NSP-BASE-REG-03. A Temporary Access Pass to register anywhere, for
            offices without a static IP address. Users who already have MFA need one too, to add
            or change a method.
        Both TAP options use the TAP-only authentication strength (one-time or multi-use), which
        the plan creates or binds, and need the Temporary Access Pass method enabled (preflight).
    .EXAMPLE
        Set-NSPConditionalAccessTenantOption -TenantProfile $profilePath -Registration TapEverywhere
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$TenantProfile,
        [ValidateSet('TrustedLocations', 'TapOutsideTrusted', 'TapEverywhere')][string]$Registration
    )

    $content = Get-Content -LiteralPath $TenantProfile -Raw | ConvertFrom-Json
    if (-not $content.PSObject.Properties['Options'] -or -not $content.Options) {
        $content | Add-Member -NotePropertyName Options -NotePropertyValue ([pscustomobject]@{}) -Force
    }
    $table = Get-NSPConditionalAccessOption
    foreach ($name in @($table.Keys)) {
        if ($PSBoundParameters.ContainsKey($name)) { $content.Options | Add-Member -NotePropertyName $name -NotePropertyValue $PSBoundParameters[$name] -Force }
    }
    if ($PSCmdlet.ShouldProcess($TenantProfile, 'Update tenant options')) {
        Save-NSPConditionalAccessJson -InputObject $content -Path $TenantProfile
    }
    $result = [ordered]@{}
    foreach ($name in @($table.Keys | Sort-Object)) {
        $value = if ($content.Options.PSObject.Properties[$name]) { $content.Options.$name } else { $table[$name].Default }
        $result[$name] = $value
    }
    [pscustomobject]$result
}
