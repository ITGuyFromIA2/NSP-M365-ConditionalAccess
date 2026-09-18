$RuleDefs += [pscustomobject]@{
    PolicyName = "Require MFA from non-trusted locations"
    Description = "Requires users to complete MFA challenge if member of group '$($EnableMFA)' and outside trusted network.  EXCLUDES '$($BreakGlass)'"
    Status = "Disabled"
    #Status = "Enabled"

    UserNames = @{
        Include = @()
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = @("$($EnableMFA)");
        Exclude = @()
    }

    #Get-AzureADServicePrincipal -All:$true | ? {$_.Tags -eq "WindowsAzureActiveDirectoryIntegratedApp"}
    ApplicationNames =  @{
        Include = @("All");
        Exclude = @()
    }
    #AppUserActions = @{Include = "urn:user:registersecurityinfo"}
    #Conditions
        #DevicePlatforms = @{Include = @("Android", "iOS");Exclude = @("WindowsPhone","Windows","macOS")}
        #Get-AzureADMSNamedLocationPolicy
        LocationNames = @{Include = @("All"); Exclude = @("AllTrusted")}
        SignInRisk = @()
        ClientApps = @{Include = @("all"); Exclude = @()}


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('mfa')}
    #SessionControls = @{SignInFreq = @{Amount = 1; Units = "Hours"}}
    #SessionControls = @{SignInFreq = @{}}
}