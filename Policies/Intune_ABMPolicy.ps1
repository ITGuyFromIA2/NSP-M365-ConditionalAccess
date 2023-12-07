$RuleDefs += [pscustomobject]@{
    PolicyName = "Intune - ABM Policy"
    Description = "Configures MFA requirements for members of group '$($GroupInclude_IntunePolicies)' when logging into ABM.   NEEDS to have app already present in Azure"
    #Status = "Disabled"
    Status = "Enabled"
    UserNames = @{
        Include = @()
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = $GroupInclude_IntunePolicies
        Exclude = @()
    }

    #Get-AzureADServicePrincipal -All:$true | ? {$_.Tags -eq "WindowsAzureActiveDirectoryIntegratedApp"}
    ApplicationNames =  @{
        Include = @("Apple Business Manager")
        Exclude = @()
    }
    
    #Get-AzureADMSNamedLocationPolicy
    LocationNames = @{
        Include = @()
        Exclude = @()
    }
    ControlSettings = @{
        Operator = "OR"
        BuiltInControls = @('MFA')
    }
    SessionControls = @{
        SignInFreq = @{
            Amount = 30
            Units = "Days"
        }
    }
}