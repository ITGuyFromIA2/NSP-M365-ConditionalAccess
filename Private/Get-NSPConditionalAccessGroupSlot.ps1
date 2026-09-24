function Get-NSPConditionalAccessGroupSlot {
    <#
    .SYNOPSIS
        The baseline group slots: how discovery recognizes each one, and the name used when it must be created.
    .DESCRIPTION
        Match patterns come from the legacy wizard's search strings. A match is only a suggestion:
        the tenant profile binds each slot to object IDs after operator review.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param()
    @(
        [pscustomobject]@{ Slot = 'EnableMFA'; Pattern = '*Enable*MFA*'; DefaultName = 'Group-EnableO365MFA' }
        [pscustomobject]@{ Slot = 'RestrictExternal'; Pattern = '*RestrictExternal*'; DefaultName = 'Group-RestrictExternalAccess' }
        [pscustomobject]@{ Slot = 'MFACatchAll'; Pattern = '*MFACatchAll*'; DefaultName = 'Group-MFACatchAll' }
        [pscustomobject]@{ Slot = 'ExternalRegistration'; Pattern = '*ExternalRegistration*'; DefaultName = 'Group-EnableExternalRegistration' }
    )
}
