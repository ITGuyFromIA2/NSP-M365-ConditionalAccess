$RuleDefs += [pscustomobject]@{
    PolicyName = "Internal ONLY Access Policy"
    Description = "Restricts users in Group '$($RestrictExternal)' to ONLY being able to login from 'Trusted Locations'.  PREVENTS prompting for MFA registration"
    Status = "Disabled"
    #Status = "Enabled"

    UserNames = @{
        Include = @()
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = @("$($RestrictExternal)");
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
        LocationNames = @{Include = @("All"); Exclude = @("AllTrusted")}
        SignInRisk = @()
        ClientApps = @{Include = @(); Exclude = @()}


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('Block')}
    #SessionControls = @{SignInFreq = @{Amount = 1; Units = "Hours"}}
    #SessionControls = @{SignInFreq = @{}}
}