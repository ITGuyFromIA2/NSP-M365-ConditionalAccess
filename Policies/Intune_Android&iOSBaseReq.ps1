$RuleDefs += [pscustomobject]@{
    PolicyName = "Intune - Android & iOS base req"
    Description = "Configures MFA requirements for members of group '$($GroupInclude_IntunePolicies)' when logging into ABM/Intune/Intune Enrollment.   NEEDS to have app already present in Azure"

    #Status = "Disabled"
    Status = "Enabled"

    UserNames = @{
        Include = @()
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = $GroupInclude_IntunePolicies;
        Exclude = @()
    }

    #Get-AzureADServicePrincipal -All:$true | ? {$_.Tags -eq "WindowsAzureActiveDirectoryIntegratedApp"}
    ApplicationNames =  @{
        Include = @("All");
        Exclude = @("Apple Business Manager","Microsoft Intune","Microsoft Intune Enrollment")
    }
    #Conditions
        DevicePlatforms = @{
            Include = @("Android", "iOS");
            Exclude = @("WindowsPhone","Windows","macOS")
        }
        #Get-AzureADMSNamedLocationPolicy
        LocationNames = @{Include = @(); Exclude = @()}
        SignInRisk = @()
        ClientApps = @{Include = @(); Exclude = @()}


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('MFA','CompliantApplication')}
    #SessionControls = @{SignInFreq = @{Amount = 30; Units = "Days"}}
}