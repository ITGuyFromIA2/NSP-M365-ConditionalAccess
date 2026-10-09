@{
    # Settings for Find-NSPClientReference (NSP.RepoTools). Tracked: name what is accepted, never a client.
    ClientSweep = @{
        ExcludePath = @()
        Allow = @(
            # Invented tenants in tests and fixtures.
            'fixture.onmicrosoft.com'
            'other.onmicrosoft.com'
            # A test range, not anyone's address.
            '198.0.0.0'
            # Group naming the slot matcher recognizes (a pattern, not a tenant).
            'CONF_MFA'
            'CONF_MFAExempt'
            'CONF_InternalOnlyUsers'
        )
        AllowPattern = @()
    }
}
