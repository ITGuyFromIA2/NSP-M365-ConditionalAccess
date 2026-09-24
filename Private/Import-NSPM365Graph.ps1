function Import-NSPM365Graph {
    <#
    .SYNOPSIS
        Loads NSP.M365.Graph on first use: an installed copy, else the sibling NSP-Graph checkout.
    .DESCRIPTION
        Not a RequiredModules entry, so this module still imports on a bare host and offline
        functions work without it. Only functions that talk to Graph call this.
    #>
    [CmdletBinding()]
    param()

    if (Get-Module -Name 'NSP.M365.Graph') { return }
    $installed = Get-Module -ListAvailable -Name 'NSP.M365.Graph' | Sort-Object Version -Descending | Select-Object -First 1
    $sibling = Join-Path (Split-Path -Parent $script:ModuleRoot) 'NSP-Graph\NSP.M365.Graph.psd1'
    $path = if ($installed) { $installed.Path } elseif (Test-Path -LiteralPath $sibling) { $sibling } else { $null }
    if (-not $path) {
        throw 'NSP.M365.Graph is required for tenant operations. Install it, or check out NSP-Graph next to this repository.'
    }
    Import-Module $path -Global -ErrorAction Stop
}
