function Import-NSPToolkitModule {
    <#
    .SYNOPSIS
        Loads a sibling NSP toolkit module on first use: an installed copy, else the checkout next to this repository.
    .DESCRIPTION
        These modules are not RequiredModules entries, so this module still imports on a bare host
        and its offline functions work without them. With -MinimumVersion, an installed copy older
        than that is passed over for the sibling checkout, and a loaded older copy is replaced.
        -Reload imports it again even when loaded, so a long-lived session picks up changes in a
        checkout whose version number has not moved.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$SiblingFolder,
        [version]$MinimumVersion,
        [switch]$Reload
    )

    $loaded = Get-Module -Name $Name | Sort-Object Version -Descending | Select-Object -First 1
    if ($loaded -and -not $Reload -and (-not $MinimumVersion -or $loaded.Version -ge $MinimumVersion)) { return }
    $installed = Get-Module -ListAvailable -Name $Name | Where-Object { -not $MinimumVersion -or $_.Version -ge $MinimumVersion } |
        Sort-Object Version -Descending | Select-Object -First 1
    $sibling = Join-Path (Split-Path -Parent $script:ModuleRoot) "$SiblingFolder\$Name.psd1"
    $path = if ($installed) { $installed.Path } elseif (Test-Path -LiteralPath $sibling) { $sibling } else { $null }
    if ($path -and $MinimumVersion -and -not $installed) {
        $siblingVersion = (Import-PowerShellDataFile -LiteralPath $sibling).ModuleVersion
        if ([version]$siblingVersion -lt $MinimumVersion) { $path = $null }
    }
    if (-not $path) {
        $wanted = if ($MinimumVersion) { "$Name $MinimumVersion or later" } else { $Name }
        throw "$wanted is required for this operation. Install it, or check out $SiblingFolder next to this repository."
    }
    if ($loaded) { Remove-Module -Name $Name -Force }
    Import-Module $path -Global -ErrorAction Stop
}
