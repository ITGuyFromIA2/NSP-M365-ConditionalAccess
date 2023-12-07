$RuleDefs += [pscustomobject]@{
    PolicyName = "Register Security Information - ONLY trusted locations"
    Description = "Forces all users EXCEPT members of group '$($EnableExternalRegistration)' to: 1) Perform initial registration from within trusted network & 2) Perform MFA on subsequent changes"
    Status = "Disabled"
    #Status = "Enabled"
    GeoRequired = $True

    UserNames = @{
        Include = @()
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = @("All");
        Exclude = @("$($EnableExternalRegistration)")
    }

    #Get-AzureADServicePrincipal -All:$true | ? {$_.Tags -eq "WindowsAzureActiveDirectoryIntegratedApp"}
    ApplicationNames =  @{
        Include = @("All");
        Exclude = @()
    }
    AppUserActions = @{
        Include = "urn:user:registersecurityinfo"}
    #Conditions
        #DevicePlatforms = @{Include = @("Android", "iOS");Exclude = @("WindowsPhone","Windows","macOS")}
        #Get-AzureADMSNamedLocationPolicy
        #LocationNames = @{Include = @("All"); Exclude = @("$($US)")}
        LocationNames = @{Include = @("All"); Exclude = @()}
        GeoLocation = @{Include = @(); Exclude = @("US");}

        SignInRisk = @()
        ClientApps = @{Include = @(); Exclude = @()}


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('Block')}
    #SessionControls = @{SignInFreq = @{Amount = 1; Units = "Hours"}}
    #SessionControls = @{SignInFreq = @{}}
}