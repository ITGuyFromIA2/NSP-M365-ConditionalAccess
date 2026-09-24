$RuleDefs += [pscustomobject]@{
    PolicyName = "Intune - Default BLOCK Enrollment"
    Description = "Attempt at setting default of block for all users except pre-defined ones."
    Status = "Disabled"
    #Status = "Enabled"

    UserNames = @{
        Include = @("All")
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = @();
        Exclude = $GroupInclude_IntunePolicies
    }

    #Get-AzureADServicePrincipal -All:$true | ? {$_.Tags -eq "WindowsAzureActiveDirectoryIntegratedApp"}
    ApplicationNames =  @{
        Include = @("Apple Business Manager","Microsoft Intune Enrollment");
        Exclude = @()
    }
    #Conditions
        #DevicePlatforms = @{Include = @("Android", "iOS"); Exclude = @("WindowsPhone","Windows","macOS")}

        #Get-AzureADMSNamedLocationPolicy
        LocationNames = @{Include = @(); Exclude = @()}
        SignInRisk = @()
        ClientApps = @{Include = @(); Exclude = @()}


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('Block')}
    #SessionControls = @{SignInFreq = @{Amount = 1; Units = "Hours"}}
}