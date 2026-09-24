function Import-NSPM365Graph {
    <#
    .SYNOPSIS
        Loads NSP.M365.Graph on first use. Only functions that talk to Graph call this.
    #>
    [CmdletBinding()]
    param()
    Import-NSPToolkitModule -Name 'NSP.M365.Graph' -SiblingFolder 'NSP-Graph'
}
