$RuleDefs += [pscustomobject]@{
    PolicyName = "Only Allow Access from USA"
    Description = "Restricts ALL users except '$($BreakGlass)' from being logged into from outside the USA"
    Status = "Disabled"
    #Status = "Enabled"
    GeoRequired = $True



    UserNames = @{
        Include = @()
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = @("All");
        Exclude = @()
    }

    #Get-AzureADServicePrincipal -All:$true | ? {$_.Tags -eq "WindowsAzureActiveDirectoryIntegratedApp"}
    ApplicationNames =  @{
        Include = @("All");
        Exclude = @()
    }
    #Conditions
        #DevicePlatforms = @{Include = @("Android", "iOS");Exclude = @("WindowsPhone","Windows","macOS")}
        #Get-AzureADMSNamedLocationPolicy
        LocationNames = @{Include = @("All"); Exclude = @()}
        #List of countries and/or regions in two-letter format specified by ISO 3166-2. Required.
        #List of countries ISO 3166-2 codes: https://en.wikipedia.org/wiki/ISO_3166-2
            GeoLocation = @{Include = @(); Exclude = @("US");}

        SignInRisk = @()
        ClientApps = @{Include = @(); Exclude = @()}


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('Block')}
    #SessionControls = @{SignInFreq = @{Amount = 1; Units = "Hours"}}
    #SessionControls = @{SignInFreq = @{}}
}