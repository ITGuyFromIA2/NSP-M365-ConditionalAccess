@{
    # Settings for NSP.RepoTools. Tracked: name what is accepted, never a client.
    Publish = @{
        # The pre-module wizard (history keeps it) and the editor workspace stay out of the package.
        Exclude = @('Legacy/*', '*.code-workspace')
    }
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
