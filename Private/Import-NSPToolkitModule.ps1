function Import-NSPToolkitModule {
    <#
    .SYNOPSIS
        Loads a sibling NSP toolkit module on first use: an installed copy, else the checkout next to this repository.
    .DESCRIPTION
        These modules are not RequiredModules entries, so this module still imports on a bare host
        and its offline functions work without them.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$SiblingFolder
    )

    if (Get-Module -Name $Name) { return }
    $installed = Get-Module -ListAvailable -Name $Name | Sort-Object Version -Descending | Select-Object -First 1
    $sibling = Join-Path (Split-Path -Parent $script:ModuleRoot) "$SiblingFolder\$Name.psd1"
    $path = if ($installed) { $installed.Path } elseif (Test-Path -LiteralPath $sibling) { $sibling } else { $null }
    if (-not $path) {
        throw "$Name is required for this operation. Install it, or check out $SiblingFolder next to this repository."
    }
    Import-Module $path -Global -ErrorAction Stop
}
