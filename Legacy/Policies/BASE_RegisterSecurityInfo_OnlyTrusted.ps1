$RuleDefs += [pscustomobject]@{
    PolicyName = "Register Security Information - ONLY trusted locations"
    Description = "Forces all users EXCEPT members of group '$($EnableExternalRegistration)' to: 1) Perform initial registration from within trusted network & 2) Perform MFA on subsequent changes"
    Status = "Disabled"
    #Status = "Enabled"
    GeoRequired = $False

    UserNames = @{
        Include = @("All")
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = @();
        Exclude = @("$($EnableExternalRegistration)")
    }

    #Get-AzureADServicePrincipal -All:$true | ? {$_.Tags -eq "WindowsAzureActiveDirectoryIntegratedApp"}
    ApplicationNames =  @{
        Include = @();
        Exclude = @()
    }
    AppUserActions = @{
        Include = "urn:user:registersecurityinfo"}
    #Conditions
        #DevicePlatforms = @{Include = @("Android", "iOS");Exclude = @("WindowsPhone","Windows","macOS")}
        #Get-AzureADMSNamedLocationPolicy
        #LocationNames = @{Include = @("All"); Exclude = @("$($US)")}
        LocationNames = @{Include = @("All"); Exclude = @("AllTrusted")}
        GeoLocation = @{Include = @(); Exclude = @();}

        SignInRisk = @()
        ClientApps = @{Include = @(); Exclude = @()}


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('mfa')}
    #SessionControls = @{SignInFreq = @{Amount = 1; Units = "Hours"}}
    #SessionControls = @{SignInFreq = @{}}
}