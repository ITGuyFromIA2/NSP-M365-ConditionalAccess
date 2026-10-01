function Get-NSPConditionalAccessOption {
    <#
    .SYNOPSIS
        The per-tenant options that choose between alternative definitions, and their defaults.
    .DESCRIPTION
        A definition with Option = '<Name>=<Value>' is deployed only in tenants whose profile sets
        Options.<Name> to that value (or leaves it at the default). Set with
        Set-NSPConditionalAccessTenantOption.

        Registration: how security-information registration is protected.
          - TrustedLocations (default): NSP-BASE-REG-01, MFA outside trusted locations unless in
            the ExternalRegistration group.
          - TapOutsideTrusted: NSP-BASE-REG-02, a Temporary Access Pass outside trusted locations.
          - TapEverywhere: NSP-BASE-REG-03, a Temporary Access Pass everywhere (offices without a
            static IP address).
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()
    @{
        Registration = @{ Default = 'TrustedLocations'; Values = @('TrustedLocations', 'TapOutsideTrusted', 'TapEverywhere') }
    }
}
