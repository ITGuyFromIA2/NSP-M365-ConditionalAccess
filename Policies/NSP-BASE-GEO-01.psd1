@{
    Id = 'NSP-BASE-GEO-01'
    Name = 'Block access from outside the home country'
    Version = 3
    Description = 'Blocks every user except breakglass from signing in outside the tenant home country. Travel groups are excluded once their travel policy is On (TravelGroups:Enforced). Optional permanent home groups are excluded only while their owned home policy is On (HomeGroups:Enforced).'
    Notes = 'Converted from Legacy/Policies/BASE_OnlyAllowAccessFromUSA.ps1. The legacy file hard-coded US; the home country now comes from the tenant profile.'
    LegacyNames = @('Only Allow Access from USA', 'Allow Access - ONLY USA')
    DefaultState = 'reportOnly'

    Users = @{
        IncludeUsers = @('All')
        ExcludeUsers = @('{BreakGlass}', '{ServiceAccounts}')
        ExcludeGroups = @('{TravelGroups:Enforced}', '{HomeGroups:Enforced}')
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
