@{
    Id = 'NSP-BASE-REG-01'
    Name = 'Register security information from trusted locations only'
    Version = 1
    Description = 'Security-information registration requires MFA outside trusted locations, so first-time registration must happen on the trusted network. Members of the ExternalRegistration group are exempt.'
    Notes = 'Converted from Legacy/Policies/BASE_RegisterSecurityInfo_OnlyTrusted.ps1.'
    LegacyNames = @('Register Security Information - ONLY trusted locations')
    DefaultState = 'reportOnly'
    Option = 'Registration=TrustedLocations'

    Users = @{
        IncludeUsers = @('All')
        ExcludeUsers = @('{BreakGlass}', '{ServiceAccounts}')
        ExcludeGroups = @('{Group:ExternalRegistration}')
    }
    Applications = @{
        UserActions = @('urn:user:registersecurityinfo')
    }
    Locations = @{
        Include = @('All')
        Exclude = @('AllTrusted')
    }

    Grant = @{
        Operator = 'OR'
        BuiltInControls = @('mfa')
    }
}
