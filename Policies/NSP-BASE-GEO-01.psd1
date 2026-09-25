@{
    Id = 'NSP-BASE-GEO-01'
    Name = 'Block access from outside the home country'
    Version = 1
    Description = 'Blocks every user except breakglass from signing in outside the tenant home country. TravelMFA groups will be excluded here once that family exists.'
    Notes = 'Converted from Legacy/Policies/BASE_OnlyAllowAccessFromUSA.ps1. The legacy file hard-coded US; the home country now comes from the tenant profile.'
    LegacyNames = @('Only Allow Access from USA')
    DefaultState = 'reportOnly'

    Users = @{
        IncludeUsers = @('All')
        ExcludeUsers = @('{BreakGlass}', '{ServiceAccounts}')
    }
    Applications = @{
        Include = @('All')
    }
    Locations = @{
        Include = @('All')
        Exclude = @('{Country:Home}')
    }

    Grant = @{
        Operator = 'OR'
        BuiltInControls = @('block')
    }
}
