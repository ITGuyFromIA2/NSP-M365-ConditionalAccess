function Assert-NSPConditionalAccessDashboardReady {
    <#
    .SYNOPSIS
        Dashboard: stops an action that needs a tenant profile or a saved inventory, saying where to get it.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [switch]$Inventory,
        [switch]$TenantProfile
    )
    if ($TenantProfile -and -not $Session.State.ProfilePath) { throw 'No tenant profile yet. Use Tenant profile > Build or rebuild the profile.' }
    if ($Inventory -and -not $Session.State.Inventory) { throw 'No saved inventory yet. Use Discover > Take an inventory.' }
}
