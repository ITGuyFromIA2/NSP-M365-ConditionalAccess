function Get-NSPConditionalAccessStrengthCatalog {
    <#
    .SYNOPSIS
        The custom authentication strengths definitions can reference as {Strength:<Name>}.
    .DESCRIPTION
        A strength is matched in the tenant by its allowed combinations, not its name: any custom
        strength with exactly these combinations is bound instead of creating another.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()
    @{
        TapOnly = @{
            DisplayName = 'NSP Temporary Access Pass only'
            Description = 'One-time or multi-use Temporary Access Pass. Managed by NSP.M365.ConditionalAccess.'
            AllowedCombinations = @('temporaryAccessPassOneTime', 'temporaryAccessPassMultiUse')
        }
    }
}
