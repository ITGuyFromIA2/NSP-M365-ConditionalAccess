$RuleDefs += [pscustomobject]@{
    PolicyName = "Intune - MFA for Join"
    Description = "Requires MFA for Intune enrollment."
    #Status = "Disabled"
    Status = "Enabled"

    UserNames = @{
        Include = @("All")
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = $GroupInclude_IntunePolicies;
        Exclude = @()
    }

    #Get-AzureADServicePrincipal -All:$true | ? {$_.Tags -eq "WindowsAzureActiveDirectoryIntegratedApp"}
    ApplicationNames =  @{
        Include = @("Microsoft Intune Enrollment");
        Exclude = @()
    }
    #Conditions
        DevicePlatforms = @{Include = @("Android", "iOS"); Exclude = @("WindowsPhone","Windows","macOS")}

        #Get-AzureADMSNamedLocationPolicy
        LocationNames = @{Include = @(); Exclude = @()}
        SignInRisk = @()
        ClientApps = @{Include = @(); Exclude = @()}


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('MFA')}
    #SessionControls = @{SignInFreq = @{Amount = ""; Units = ""}}
}