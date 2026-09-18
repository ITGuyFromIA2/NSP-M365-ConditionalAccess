$RuleDefs += [pscustomobject]@{
    PolicyName = "Intune - Compliant or MFA"
    Description = "Requires devices to be compliant or perform MFA every x hours (Default 1)"
    Status = "Disabled"
    #Status = "Enabled"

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
        Include = @("Microsoft Intune");
        Exclude = @()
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


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('mfa','CompliantDevice')}
    SessionControls = @{SignInFreq = @{Amount = 1; Units = "Hours"}}
}