$RuleDefs += [pscustomobject]@{
    PolicyName = "Admin - MFA Policy"
    Description = "Requires Admin-roles (as defined by Role OIDs) to perform MFA when signing in"
    Status = "Disabled"
    #Status = "Enabled"

    UserNames = @{
        Include = @()
        Exclude = $BreakGlass
    }
    GroupNames = @{
        Include = @();
        Exclude = @()
    }

    RoleOIDs = @{
        Include = @("9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3", "c4e39bd9-1100-46d3-8c65-fb160da0071f", "0526716b-113d-4c15-b2c8-68e3c22b9f80", "b0f54661-2d74-4c50-afa3-1ec803f12efe", "158c047a-c907-4556-b7ef-446551a6b5f7", "b1be1c3e-b65d-4f19-8427-f6fa0d97feb9", "29232cdf-9323-42fd-ade2-1d097af3e4de", "729827e3-9c14-49f7-bb1b-9608f156bbb8", "966707d0-3269-4727-9be2-8c3a10f19b9d", "7be44c8a-adaf-4e2a-84d6-ab2649e08a13", "e8611ab8-c189-46e8-94e1-60213ab1f814", "194ae4cb-b126-40b2-bd5b-6091b380977d", "f28a1f50-f6e7-4571-818b-6a12f2af6b6c", "69091246-20e8-4a56-aa4d-066075b2a7a8", "fe930be7-5e62-47db-91af-98c3a49a38b1", "62e90394-69f5-4237-9190-012177145e10")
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
        LocationNames = @{Include = @(); Exclude = @()}
        SignInRisk = @()
        ClientApps = @{Include = @(); Exclude = @()}


    ControlSettings = @{Operator = "OR"; BuiltInControls = @('MFA')}
    #SessionControls = @{SignInFreq = @{Amount = 1; Units = "Hours"}}
    #SessionControls = @{SignInFreq = @{}}
}