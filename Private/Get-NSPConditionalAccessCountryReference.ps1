function Get-NSPConditionalAccessCountryReference {
    <#
    .SYNOPSIS
        The pinned reference for two-letter country codes, shown wherever the dashboard asks for them.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    'https://en.wikipedia.org/wiki/ISO_3166-1_alpha-2#Officially_assigned_code_elements'
}
