function Get-NSPConditionalAccessGroupSlot {
    <#
    .SYNOPSIS
        The baseline group slots: how discovery recognizes each one, and the name used when it must be created.
    .DESCRIPTION
        Patterns come from the legacy wizard's search strings and the naming seen in client
        tenants (CONF_MFA, CONF_InternalOnlyUsers). A match is only a suggestion: the tenant
        profile binds each slot to object IDs after operator review.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param()
    @(
        [pscustomobject]@{ Slot = 'EnableMFA'; Patterns = @('*Enable*MFA*', '*[_-]MFA'); DefaultName = 'Group-EnableO365MFA' }
        [pscustomobject]@{ Slot = 'RestrictExternal'; Patterns = @('*RestrictExternal*', '*InternalOnly*'); DefaultName = 'Group-RestrictExternalAccess' }
        [pscustomobject]@{ Slot = 'MFACatchAll'; Patterns = @('*MFACatchAll*'); DefaultName = 'Group-MFACatchAll' }
        [pscustomobject]@{ Slot = 'ExternalRegistration'; Patterns = @('*ExternalRegistration*'); DefaultName = 'Group-EnableExternalRegistration' }
    )
}
