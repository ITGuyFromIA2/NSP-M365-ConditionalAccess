function Get-NSPConditionalAccessGeneratedDefinition {
    <#
    .SYNOPSIS
        Composes the profile's permanent home and travel definitions for planning and display.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$TenantProfile)
    Get-NSPConditionalAccessHomeCountryDefinition -TenantProfile $TenantProfile
    Get-NSPConditionalAccessTravelDefinition -TenantProfile $TenantProfile
}
