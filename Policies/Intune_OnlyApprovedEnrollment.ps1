$RuleDefs += [pscustomobject]@{
    PolicyName = "Intune - Only Approved Enrollment"
    Description = "Other half at attempt for only pre-approved enrollment users"
    Status = "Disabled"
    #Status = "Enabled"

    UserNames = @{
        Include = @("All")
        #Exclude = @("breakglass@tenant.example")
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = $GroupInclude_IntunePolicies;
        Exclude = @()
    }

    #Get-AzureADServicePrincipal -All:$true | ? {$_.Tags -eq "WindowsAzureActiveDirectoryIntegratedApp"}
    ApplicationNames =  @{
        Include = @("Microsoft Intune Enrollment","Microsoft Intune");
        Exclude = @()
    }
    #Conditions
        #DevicePlatforms = @{Include = @("Android", "iOS"); Exclude = @("WindowsPhone","Windows","macOS")}

        #Get-AzureADMSNamedLocationPolicy
        LocationNames = @{Include = @(); Exclude = @()}
        SignInRisk = @()
        ClientApps = @{Include = @(); Exclude = @()}


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('Block')}
    #SessionControls = @{SignInFreq = @{Amount = ""; Units = ""}}
}