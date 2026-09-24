$InformationPreference = 'Continue'


Write-Information "=========================================="
Write-Information "Connected to Microsoft Graph"
Write-Information "Tenant: $($context.TenantId)"
Write-Information "Account: $($context.Account)"
Write-Information "=========================================="
Write-Information ""

Function Prepare-AzureADConn {
    param([parameter(Mandatory=$false)]$Redo,
           [parameter(Mandatory=$false)]$ExistingConn )
    #if (!($Redo)) {Verify-Modules -ReqModules @("AzureADPreview")}
    #if ($ExistingConn) {$AzureConnection = Connect-AzureAD -AccountId $($ExistingConn.Account)} else {$AzureConnection = Connect-AzureAD}
    



    
# Check if connected to Microsoft Graph
$context = Get-MgContext | ?{$_.TenantID -eq $ExistingConn.TenantID}
if (-not $context) {
    Write-Error "Not connected to Microsoft Graph!"
    Write-Information ""
    . "$($ControlVars.BaseDir)\Connect-MSGraphForCA_ver.ps1"
    #Write-Information "Please run the connection script first:"
    #Write-Information "  .\\Connect-MSGraphForCA.ps1"
    #Write-Information ""
   # exit 1
}

# Verify we have required scopes
$requiredScopes = @(
    'Policy.Read.All',
    'Policy.ReadWrite.ConditionalAccess',
    'Application.Read.All',
    'User.Read.All',
    'Group.Read.All',
    'Directory.Read.All',
    'RoleManagement.Read.Directory'
)

$currentScopes = $context.Scopes
$missingScopes = $requiredScopes | Where-Object { $_ -notin $currentScopes }

if ($missingScopes) {
    Write-Error "Missing required scopes:"
    foreach ($scope in $missingScopes) {
        Write-Error "  - $scope"
    }
    Write-Information ""
    Write-Information "Please reconnect with all required scopes:"
    Write-Information "  .\\Connect-MSGraphForCA.ps1"
    Write-Information ""
    exit 1
}

return $context


}

Function Refresh-AzureConnection {
    param($inputControl)

    if ($inputControl.GraphConn) {
        Write-Information "Doing REFRESH GraphConn"
        #$inputControl.GraphConn = Prepare-AzureADConn -ExistingConn $($inputControl.GraphConn) -Redo $true
        $inputControl.GraphConn = Prepare-AzureADConn -ExistingConn $($inputControl.GraphConn) -Redo $true
    } else {
        Write-Information "Doing new GraphConn"
        $inputControl.GraphConn = Prepare-AzureADConn  
    }

    return $inputControl
}


Function Prepare-ControlVars {
    param($InputVars)

    if ($InputVars.GraphConn) {
            foreach ($Group in $InputVars.Groups) {
                $Group.Name = $null
            }
        $InputVars.NamedLocations = @(Get-MgIdentityConditionalAccessNamedLocation | Select-Object -Property *)
        $InputVars.ExistingRules = @(Get-MgIdentityConditionalAccessPolicy | Select-Object -Property *)
        $InputVars.AllGroups = @(get-mggroup)

        Foreach ($Group in $($InputVars.Groups)) {
            $Group.Name = Parse-AADGroup -ADGroups $($InputVars.AllGroups) -SearchString $($Group.SearchString)
        }
        
            $FoundBG = @(Get-MgUser -Search "DisplayName:BreakGlass" -ConsistencyLevel eventual)
        #$FoundBG = @(Get-MgUser -Search "$($InputVars.BreakGlass.SearchString)" -ConsistencyLevel eventual)
        if ($FoundBG.count -eq 1) {
            $InputVars.BreakGlass.Name = @("$($FoundBG.userprincipalname)")
        } else {

        }
    }

    return $InputVars
}

function Parse-AADGroup {
param($ADGroups, $SearchString)
    $Found = @($ADGroups | Where-Object -FilterScript {$_.DisplayName -like "*$($SearchString)*"})
    #write-host $Found | FL | out-string
    if ($Found.count -eq 1) {$Final = $($Found.DisplayName)}
    $Final
}


function Create-GeoLocation {
    param(
        [parameter(Mandatory = $true)]$GeoAbbrev, 
        [parameter(mandatory = $False)]$IncludeUnknown = $False
    )
    
    if (!($IncludeUnknown)) { $IncludeUnknown = $false }

    $RegionName = "$($GeoAbbrev) Region"
    
    # Create the named location using Microsoft Graph
    $params = @{
        "@odata.type" = "#microsoft.graph.countryNamedLocation"
        DisplayName = $RegionName
        CountriesAndRegions = @($GeoAbbrev)
        IncludeUnknownCountriesAndRegions = $IncludeUnknown
    }
    
    $NewGeo = New-MgIdentityConditionalAccessNamedLocation -BodyParameter $params
    return $NewGeo
}

function flatten-IP {
$NamedLocations[1].ipRanges[0].CidrAddress
[string]::Join(" | ",($NamedLocations.IPRanges.CidrAddress | %{$_}))
}

function Read-CARules {
    param($inputVars)

    $RuleDef_Filter = $inputVars.RepoFilter

    #Find the policy directory with all CA Rule Defs
        $PolicyDir = (Get-ChildItem -Path $($inputVars.BaseDir) -Filter "Policies" -Attributes D)[0]

    #Get the RuleDefs from folder, using filter defined above
        $RuleDef_Files = get-childitem -Path $($PolicyDir.FullName) -Filter $RuleDef_Filter

    #Prepare to read Rule Definitions into variable
        $RuleDefs = @()



        <#
        #For debugging purposes, step through one by one

        $i=0; $File = $RuleDef_Files[$i]
        $i++; $File = $RuleDef_Files[$i]


        $RuleDef_Files.count
        #>
        #Presettinga  few 'hardcoded things'
            $EnableMFA = ($InputVars.Groups.Where({$_.Internal -eq 'EnableMFA'})).name
            $RestrictExternal = ($InputVars.Groups.Where({$_.Internal -eq 'RestrictExternal'})).name
            $MFACatchall = ($InputVars.Groups.Where({$_.Internal -eq 'MFACatchAll'})).name
            $EnableExternalRegistration = ($InputVars.Groups.Where({$_.Internal -eq 'ExternalRegistration'})).name

            $BreakGlass = $InputVars.BreakGlass.Name

            #Don't change the stuff below unless you have a good reason
                $GroupInclude_BasePolicies = @("$($EnableMFA)","$($MFACatchall)")
                $GroupInclude_IntunePolicies = $GroupInclude_BasePolicies


    #Read each RuleDef into memory
    foreach ($File in $RuleDef_Files) {
        . "$($File.fullname)"
    }

    #Prepare each RuleDef (DOES NOT CREATE RULE!!! -> DOES Create GEO locations though if not already made) 
        $FinalCollection = Prepare-CARules -RuleDefs $RuleDefs

    return $FinalCollection
}

<#

Function Prepare-CARules() {
    param($RuleDefs)

    $FinalCollection = @()

    <#
    #These are for debugging / testing. 
    #Allows you to read-in definitions down below and manually step through this function

    $Rule = $RuleDefs[0]
    $Rule = $RuleDefs[2]
    #><#

    #Step through each Rule in RuleDefs
    foreach ($Rule in $RuleDefs) {

    #Create the temp object for this rule. 
        #Save the existing Definition
        #Make some empty spots for OIDs to be resolved to
        $TempObject = [pscustomobject]@{
            Definition = $Rule
            WIP = @{
                UserOIDs = @{Include = @(); Exclude = @()}
                GroupOIDs = @{Include = @(); Exclude = @()}
                RoleOIDs = @{Include = @(); Exclude = @()}
                AppOIDs = @{Include = @(); Exclude = @()}
                LocationOIDs = @{Include = @(); Exclude = @()}
            }
            DisplayName = $Rule.PolicyName
            Description = $Rule.Description

            #Blank Conditions / Controls / Session variables to configure as needed below
            Conditions = [Microsoft.Open.MSGraph.Model.ConditionalAccessConditionSet]::new()
            Controls = [Microsoft.Open.MSGraph.Model.ConditionalAccessGrantControls]::new()
            Session = [Microsoft.Open.MSGraph.Model.ConditionalAccessSessionControls]::new()
        }

        #Resolve the OIDs

            #INCLUDED usernames
                if ($($TempObject.Definition.Usernames.Include).count -gt 0) {
                    foreach ($user in $($TempObject.Definition.Usernames.Include)) {
                        if ($User -in @("All")) {
                            $TempObject.WIP.UserOIDs.Include += "All"
                        } elseif ($User -ne "") {
                            $TempObject.WIP.UserOIDs.Include += (Get-AzureADUser -ObjectId $user).objectID}
                        }
                }
            #EXCLUDED usernames
                foreach ($user in $($TempObject.Definition.Usernames.Exclude)) {
                    $TempObject.WIP.UserOIDs.Exclude += (Get-AzureADUser -ObjectId $user).objectID
                }

            #INCLUDED and EXCLUDED GroupNames
            foreach ($Group in $($TempObject.Definition.GroupNames.Include)) {
                $TempObject.WIP.GroupOIDs.Include += (Get-AzureADGroup -SearchString $group).objectID
            }
            foreach ($Group in $($TempObject.Definition.GroupNames.Exclude)) {
                $TempObject.WIP.GroupOIDs.Exclude += (Get-AzureADGroup -SearchString $group).objectID
            }

        #Straight ADD Role OIDs if defined
        #INCLUDED and EXCLUDED Role OIDs
            if ($TempObject.Definition.RoleOIDs.Include) {
                $TempObject.WIP.RoleOIDs.Include = $TempObject.Definition.RoleOIDs.Include
            }
            if ($TempObject.Definition.RoleOIDs.Exclude) {
                $TempObject.WIP.RoleOIDs.Exclude = $TempObject.Definition.RoleOIDs.Exclude
            }

        #Get all Pre-Existing GEO locations and store in variable
            $PreExistingLocations = Get-AzureADMSNamedLocationPolicy | Where-Object -FilterScript `
                                                                        {$_.OdataType -eq "#microsoft.graph.countryNamedLocation"}
        
        #Pre-Resolve GEO locations to named locations, creating if necessary
        #NOTE: Adding found or created object IDs straight to LocationOIDs.Include or LocationOIDs.Exclude as appropriate

        #This is currently using a "GeoRequired" switch to gatekeep this process. 
        #think about doing away with it and checking for existence instead
        if ($($TempObject.Definition.GeoRequired)) {

            #Loop through all defined required GEO locations

            #INCLUDED
            foreach ($Location in $($TempObject.Definition.GeoLocation.Include)) {
                #Filter for any matching locations
                    $Found = $PreExistingLocations | Where-Object -FilterScript {$Location -in $_.CountriesAndRegions}

                    if ($Found.count -gt 0) {
                        $TempObject.WIP.LocationOIDs.Include += $Found.ID
                    } else {
                        #Create new GEO
                            $New = Create-GeoLocation -GeoAbbrev $Location
                        #Add to Preexisting
                            $PreExistingLocations += $New
                        #Add to list of included OIDs
                            $TempObject.WIP.LocationOIDs.Include += $new.ID
                    }
            }
                
        
            #EXCLUDED
            foreach ($Location in $($TempObject.Definition.GeoLocation.Exclude)) {
                #Filter for any matching locations
                    $Found = $PreExistingLocations | Where-Object -FilterScript {$Location -in $_.CountriesAndRegions}

                    if ($Found.count -gt 0) {
                        $TempObject.WIP.LocationOIDs.Exclude += $Found.ID
                    } else {
                        #Create new GEO
                            $New = Create-GeoLocation -GeoAbbrev $Location
                        #Add to Preexisting
                            $PreExistingLocations += $New
                        #Add to list of included OIDs
                            $TempObject.WIP.LocationOIDs.Exclude += $new.ID
                    }
                    
            }
        } # END Of GeoRequired portion

    #Applications
        
        foreach ($App in $($TempObject.Definition.ApplicationNames.Include)) {
            if ($App -in @("All","AllTrusted")) {
                $TempObject.WIP.AppOIDs.Include += $App
            } else {
               $TempObject.WIP.AppOIDs.Include += ($AzureApps | where-object -FilterScript {$_.DisplayName -eq $App}).AppID
            }
        }

        foreach ($App in $($TempObject.Definition.ApplicationNames.Exclude)) {
            if ($App -in @("All","AllTrusted")) {
                $TempObject.WIP.AppOIDs.Exclude += $App
            } else {
                $TempObject.WIP.AppOIDs.Exclude += ($AzureApps | where-object -FilterScript {$_.DisplayName -eq $App}).AppID
            }
        }

        
        foreach ($Location in $($TempObject.Definition.LocationNames.Include)) {
            if ($Location -in @("All","AllTrusted")) {
                $TempObject.WIP.LocationOIDs.Include += $Location
            } else {
               $TempObject.WIP.LocationOIDs.Include += ($AllLocations | Where-Object -FilterScript {$_.DisplayName -eq $Location}).id
            }
    
        }

        foreach ($Location in $($TempObject.Definition.LocationNames.Exclude)) {
            if ($Location -in @("All","AllTrusted")) {
                $TempObject.WIP.LocationOIDs.Exclude += $Location
            } else {
               $TempObject.WIP.LocationOIDs.Exclude += ($AllLocations | Where-Object -FilterScript {$_.DisplayName -eq $Location}).id
            }
        }

    #Set up the Conditions
        #All of the following are required:
            #$($TempObject.WIP.UserOIDs.Include),$($TempObject.WIP.UserOIDs.Exclude)
            #$($TempObject.WIP.GroupOIDs.Include),$($TempObject.WIP.GroupOIDs.Exclude)
            #$($TempObject.WIP.RoleOIDs.Include), $($TempObject.WIP.RoleOIDs.Exclude)
    #Users
        $TempObject.Conditions.Users = [Microsoft.Open.MSGraph.Model.ConditionalAccessUserCondition]::new(`
            $($TempObject.WIP.UserOIDs.Include),$($TempObject.WIP.UserOIDs.Exclude),`
            $($TempObject.WIP.GroupOIDs.Include),$($TempObject.WIP.GroupOIDs.Exclude),`
            $($TempObject.WIP.RoleOIDs.Include), $($TempObject.WIP.RoleOIDs.Exclude)`
            )
    
    #UserActions (If Defined) 
        #$($TempObject.WIP.AppOIDs.Include),$($TempObject.WIP.AppOIDs.Exclude), $($TempObject.Definition.AppUserActions.Include)
    if ($TempObject.Definition.AppUserActions) {
        $TempObject.Conditions.Applications = [Microsoft.Open.MSGraph.Model.ConditionalAccessApplicationCondition]::new(`
            $($TempObject.WIP.AppOIDs.Include),$($TempObject.WIP.AppOIDs.Exclude),$($TempObject.Definition.AppUserActions.Include)
            )

    } else {
        #No AppUserActions defined... so 'normal'
            #$($TempObject.WIP.AppOIDs.Include),$($TempObject.WIP.AppOIDs.Exclude)
        $TempObject.Conditions.Applications = [Microsoft.Open.MSGraph.Model.ConditionalAccessApplicationCondition]::new(`
            $($TempObject.WIP.AppOIDs.Include),$($TempObject.WIP.AppOIDs.Exclude)
        )
    }

    #Locations -> IF Defined
        #$($TempObject.WIP.LocationOIDs.Include),$($TempObject.WIP.LocationOIDs.Exclude)
        if (($TempObject.WIP.LocationOIDs.Include) -or ($TempObject.WIP.LocationOIDs.Exclude)) {
            $TempObject.Conditions.Locations = [Microsoft.Open.MSGraph.Model.ConditionalAccessLocationCondition]::new(`
                $($TempObject.WIP.LocationOIDs.Include),$($TempObject.WIP.LocationOIDs.Exclude)
            )
        }
    
    #Device Platforms (IF DEFINED)
        if (($TempObject.Definition.DevicePlatforms.Include -ne $Null) `
                -or `
            ($TempObject.Definition.DevicePlatforms.Exclude -ne $Null)) {
            $TempObject.Conditions.Platforms = [Microsoft.Open.MSGraph.Model.ConditionalAccessPlatformCondition]::new(`
                $($TempObject.Definition.DevicePlatforms.Include),$($TempObject.Definition.DevicePlatforms.Exclude)
                )
        }

    #Potential areas needing fleshed out further
        #$TempObject.Conditions.SignInRiskLevels = "high"
        #$TempObject.Conditions.ClientAppTypes = "All"

    #Controls
        #$($TempObject.Definition.ControlSettings.Operator), $($TempObject.Definition.ControlSettings.BuiltInControls)
    $TempObject.Controls = [Microsoft.Open.MSGraph.Model.ConditionalAccessGrantControls]::new(`
        $($TempObject.Definition.ControlSettings.Operator), $($TempObject.Definition.ControlSettings.BuiltInControls)
    )

    #Session Controls
    if ($TempObject.Definition.SessionControls) {
        if (($($TempObject.Definition.SessionControls.SignInFreq.Amount)) -and ($($TempObject.Definition.SessionControls.SignInFreq.Units))) {
            $TempObject.Session.SignInFrequency = [Microsoft.Open.MSGraph.Model.ConditionalAccessSignInFrequency]::new(`
                $($TempObject.Definition.SessionControls.SignInFreq.Amount),$($TempObject.Definition.SessionControls.SignInFreq.Units),$True)
        } else {
            #$TempObject.Session.SignInFrequency = [Microsoft.Open.MSGraph.Model.ConditionalAccessSignInFrequency]::new()
        }
    } 

    #Done building this rule, add TempObject to running list "FinalCollection"
        $FinalCollection += $TempObject

    }

    #Done Building ALL rules, return FinalCollection
    return $FinalCollection
}
#>

Function Prepare-CARules() {
    param($RuleDefs)

    $FinalCollection = @()

    # Step through each Rule in RuleDefs
    foreach ($Rule in $RuleDefs) {

        # Create the temp object for this rule
        $TempObject = [pscustomobject]@{
            Definition = $Rule
            WIP = @{
                UserOIDs = @{Include = @(); Exclude = @() }
                GroupOIDs = @{Include = @(); Exclude = @() }
                RoleOIDs = @{Include = @(); Exclude = @() }
                AppOIDs = @{Include = @(); Exclude = @() }
                LocationOIDs = @{Include = @(); Exclude = @() }
            }
            DisplayName = $Rule.PolicyName
            Description = $Rule.Description

            # Create the conditions, controls, and session objects for Graph API
            Conditions = @{
                Users = @{}
                Applications = @{}
            }
            GrantControls = @{}
            SessionControls = @{}
        }

        # Resolve the OIDs

        # INCLUDED usernames
        if ($($TempObject.Definition.Usernames.Include).count -gt 0) {
            foreach ($user in $($TempObject.Definition.Usernames.Include)) {
                if ($User -in @("All")) {
                    $TempObject.WIP.UserOIDs.Include += "All"
                } elseif ($User -ne "" -and $null -ne $User) {
                    try {
                        $userObj = Get-MgUser -UserId $user -ErrorAction Stop
                        $TempObject.WIP.UserOIDs.Include += $userObj.Id
                    } catch {
                        Write-Warning "Could not find user: $user"
                    }
                }
            }
        }
        
        # EXCLUDED usernames
        if ($($TempObject.Definition.Usernames.Exclude).count -gt 0) {
            foreach ($user in $($TempObject.Definition.Usernames.Exclude)) {
                if ($user -ne "" -and $null -ne $user) {
                    try {
                        $userObj = Get-MgUser -UserId $user -ErrorAction Stop
                        $TempObject.WIP.UserOIDs.Exclude += $userObj.Id
                    } catch {
                        Write-Warning "Could not find user: $user"
                    }
                }
            }
        }
    
        # INCLUDED and EXCLUDED GroupNames
        foreach ($Group in $($TempObject.Definition.GroupNames.Include)) {
        
            if ($Group -in @("All", "GuestsOrExternalUsers")) {
                # These are special user identifiers, not group names
                # Add them to UserOIDs instead
                if ($Group -notin $TempObject.WIP.UserOIDs.Include) {
                    $TempObject.WIP.UserOIDs.Include += $Group
                }
            } elseif ($Group -ne "" -and $null -ne $Group) {
                try {
                    $groupObj = Get-MgGroup -search "displayName:$($Group)" -ConsistencyLevel eventual -ErrorAction Stop
                    if ($groupObj) {
                        # Handle if multiple groups returned
                        if ($groupObj -is [array]) {
                            $TempObject.WIP.GroupOIDs.Include += $groupObj[0].Id
                            if ($groupObj.Count -gt 1) {
                                Write-Warning "Multiple groups found with name '$Group', using first match"
                            }
                        } else {
                            $TempObject.WIP.GroupOIDs.Include += $groupObj.Id
                        }
                    } else {
                        Write-Warning "Could not find group: $Group"
                    }
                } catch {
                    Write-Warning "Error finding group '$Group': $_"
                }
            }
        }
        
        foreach ($Group in $($TempObject.Definition.GroupNames.Exclude)) {
        
            if ($Group -in @("All", "GuestsOrExternalUsers")) {
                # These are special user identifiers, not group names
                if ($Group -notin $TempObject.WIP.UserOIDs.Exclude) {
                    $TempObject.WIP.UserOIDs.Exclude += $Group
                }
            } elseif ($Group -ne "" -and $null -ne $Group) {
                try {
                    $groupObj = Get-MgGroup -search "displayName:$($Group)" -ConsistencyLevel eventual -ErrorAction Stop
                    if ($groupObj) {
                        # Handle if multiple groups returned
                        if ($groupObj -is [array]) {
                            $TempObject.WIP.GroupOIDs.Exclude += $groupObj[0].Id
                            if ($groupObj.Count -gt 1) {
                                Write-Warning "Multiple groups found with name '$Group', using first match"
                            }
                        } else {
                            $TempObject.WIP.GroupOIDs.Exclude += $groupObj.Id
                        }
                    } else {
                        Write-Warning "Could not find group: $Group"
                    }
                } catch {
                    Write-Warning "Error finding group '$Group': $_"
                }
            }
        }

        # INCLUDED and EXCLUDED Role OIDs
        if ($TempObject.Definition.RoleOIDs.Include) {
            $TempObject.WIP.RoleOIDs.Include = $TempObject.Definition.RoleOIDs.Include
        }
        if ($TempObject.Definition.RoleOIDs.Exclude) {
            $TempObject.WIP.RoleOIDs.Exclude = $TempObject.Definition.RoleOIDs.Exclude
        }

        # Get all Pre-Existing GEO locations
        $PreExistingLocations = Get-MgIdentityConditionalAccessNamedLocation -All | Where-Object -FilterScript { $_.Additionalproperties.'@odata.type' -eq "#microsoft.graph.countryNamedLocation" }
        
        # Pre-Resolve GEO locations to named locations, creating if necessary
        if ($($TempObject.Definition.GeoRequired)) {

            # INCLUDED
            foreach ($Location in $($TempObject.Definition.GeoLocation.Include)) {
                $Found = $PreExistingLocations | Where-Object -FilterScript { $Location -in $_.CountriesAndRegions }

                if ($Found.count -gt 0) {
                    $TempObject.WIP.LocationOIDs.Include += $Found.ID
                } else {
                    # Create new GEO
                    $New = Create-GeoLocation -GeoAbbrev $Location
                    # Add to Preexisting
                    $PreExistingLocations += $New
                    # Add to list of included OIDs
                    $TempObject.WIP.LocationOIDs.Include += $new.ID
                }
            }

            # EXCLUDED
            foreach ($Location in $($TempObject.Definition.GeoLocation.Exclude)) {
                $Found = $PreExistingLocations | Where-Object -FilterScript { $Location -in $_.CountriesAndRegions }

                if ($Found.count -gt 0) {
                    $TempObject.WIP.LocationOIDs.Exclude += $Found.ID
                } else {
                    # Create new GEO
                    $New = Create-GeoLocation -GeoAbbrev $Location
                    # Add to Preexisting
                    $PreExistingLocations += $New
                    # Add to list of included OIDs
                    $TempObject.WIP.LocationOIDs.Exclude += $new.ID
                }
            }
        }

        # Applications
        foreach ($App in $($TempObject.Definition.ApplicationNames.Include)) {
            if ($App -in @("All", "AllTrusted")) {
                $TempObject.WIP.AppOIDs.Include += $App
            } else {
                try {
                    $appObj = Get-MgServicePrincipal -Search "displayName:$App" -consistencylevel eventual -ErrorAction Stop
                    if ($appObj) {
                        $TempObject.WIP.AppOIDs.Include += $appObj.AppId
                    }
                } catch {
                    Write-Warning "Could not find application: $App"
                }
            }
        }

        foreach ($App in $($TempObject.Definition.ApplicationNames.Exclude)) {
            if ($App -in @("All", "AllTrusted")) {
                $TempObject.WIP.AppOIDs.Exclude += $App
            } else {
                try {
                    $appObj = Get-MgServicePrincipal -Search "displayName:$App" -consistencylevel eventual -ErrorAction Stop
                    if ($appObj) {
                        $TempObject.WIP.AppOIDs.Exclude += $appObj.AppId
                    }
                } catch {
                    Write-Warning "Could not find application: $App"
                }
            }
        }

        # Location Names
        foreach ($Location in $($TempObject.Definition.LocationNames.Include)) {
            if ($Location -in @("All", "AllTrusted")) {
                $TempObject.WIP.LocationOIDs.Include += $Location
            } else {
                $locationObj = Get-MgIdentityConditionalAccessNamedLocation -All | Where-Object -FilterScript { $_.DisplayName -eq $Location }
                if ($locationObj) {
                    $TempObject.WIP.LocationOIDs.Include += $locationObj.Id
                }
            }
        }

        foreach ($Location in $($TempObject.Definition.LocationNames.Exclude)) {
            if ($Location -in @("All", "AllTrusted")) {
                $TempObject.WIP.LocationOIDs.Exclude += $Location
            } else {
                $locationObj = Get-MgIdentityConditionalAccessNamedLocation -All | Where-Object -FilterScript { $_.DisplayName -eq $Location }
                if ($locationObj) {
                    $TempObject.WIP.LocationOIDs.Exclude += $locationObj.Id
                }
            }
        }

        # Build Conditions object for Microsoft Graph API
        
        # Users condition - only include non-empty arrays
        $usersCondition = @{}
        if ($TempObject.WIP.UserOIDs.Include.Count -gt 0) {
            $usersCondition['IncludeUsers'] = $TempObject.WIP.UserOIDs.Include
        }
        if ($TempObject.WIP.UserOIDs.Exclude.Count -gt 0) {
            $usersCondition['ExcludeUsers'] = $TempObject.WIP.UserOIDs.Exclude
        }
        if ($TempObject.WIP.GroupOIDs.Include.Count -gt 0) {
            $usersCondition['IncludeGroups'] = $TempObject.WIP.GroupOIDs.Include
        }
        if ($TempObject.WIP.GroupOIDs.Exclude.Count -gt 0) {
            $usersCondition['ExcludeGroups'] = $TempObject.WIP.GroupOIDs.Exclude
        }
        if ($TempObject.WIP.RoleOIDs.Include.Count -gt 0) {
            $usersCondition['IncludeRoles'] = $TempObject.WIP.RoleOIDs.Include
        }
        if ($TempObject.WIP.RoleOIDs.Exclude.Count -gt 0) {
            $usersCondition['ExcludeRoles'] = $TempObject.WIP.RoleOIDs.Exclude
        }
        
        $TempObject.Conditions.Users = $usersCondition

        # Applications condition
        $appsCondition = @{}
        
        # IMPORTANT: Cannot mix IncludeApplications with IncludeUserActions
        # If UserActions are specified, applications should be empty/excluded only
        if ($TempObject.Definition.AppUserActions -and $TempObject.Definition.AppUserActions.Include -and $TempObject.Definition.AppUserActions.Include.Count -gt 0) {
            # User Actions mode - do NOT include applications
            $appsCondition['IncludeUserActions'] = $TempObject.Definition.AppUserActions.Include
            
            # Can still exclude applications even with user actions
            if ($TempObject.WIP.AppOIDs.Exclude.Count -gt 0) {
                $appsCondition['ExcludeApplications'] = $TempObject.WIP.AppOIDs.Exclude
            }
        } else {
            # Normal application mode
            if ($TempObject.WIP.AppOIDs.Include.Count -gt 0) {
                $appsCondition['IncludeApplications'] = $TempObject.WIP.AppOIDs.Include
            }
            if ($TempObject.WIP.AppOIDs.Exclude.Count -gt 0) {
                $appsCondition['ExcludeApplications'] = $TempObject.WIP.AppOIDs.Exclude
            }
        }
        
        $TempObject.Conditions.Applications = $appsCondition

        # Locations condition (if defined)
        if (($TempObject.WIP.LocationOIDs.Include.Count -gt 0) -or ($TempObject.WIP.LocationOIDs.Exclude.Count -gt 0)) {
            $locationsCondition = @{}
            if ($TempObject.WIP.LocationOIDs.Include.Count -gt 0) {
                $locationsCondition['IncludeLocations'] = $TempObject.WIP.LocationOIDs.Include
            }
            if ($TempObject.WIP.LocationOIDs.Exclude.Count -gt 0) {
                $locationsCondition['ExcludeLocations'] = $TempObject.WIP.LocationOIDs.Exclude
            }
            $TempObject.Conditions.Locations = $locationsCondition
        }

        # Device Platforms (if defined)
        if (($TempObject.Definition.DevicePlatforms.Include -ne $Null -and $TempObject.Definition.DevicePlatforms.Include.Count -gt 0) -or 
            ($TempObject.Definition.DevicePlatforms.Exclude -ne $Null -and $TempObject.Definition.DevicePlatforms.Exclude.Count -gt 0)) {
            $platformsCondition = @{}
            if ($TempObject.Definition.DevicePlatforms.Include.Count -gt 0) {
                $platformsCondition['IncludePlatforms'] = $TempObject.Definition.DevicePlatforms.Include
            }
            if ($TempObject.Definition.DevicePlatforms.Exclude.Count -gt 0) {
                $platformsCondition['ExcludePlatforms'] = $TempObject.Definition.DevicePlatforms.Exclude
            }
            $TempObject.Conditions.Platforms = $platformsCondition
        }

        # Client App Types (if defined)
        if ($TempObject.Definition.ClientApps -and $TempObject.Definition.ClientApps.Include -and $TempObject.Definition.ClientApps.Include.Count -gt 0) {
            $TempObject.Conditions.ClientAppTypes = $TempObject.Definition.ClientApps.Include
        }

        # Sign In Risk Levels (if defined)
        if ($TempObject.Definition.SignInRisk -and $TempObject.Definition.SignInRisk.Count -gt 0) {
            $TempObject.Conditions.SignInRiskLevels = $TempObject.Definition.SignInRisk
        }

        # Grant Controls
        $TempObject.GrantControls = @{
            Operator = $TempObject.Definition.ControlSettings.Operator
            BuiltInControls = $TempObject.Definition.ControlSettings.BuiltInControls
        }

        # Session Controls
        if ($TempObject.Definition.SessionControls) {
            if (($TempObject.Definition.SessionControls.SignInFreq.Amount) -and ($TempObject.Definition.SessionControls.SignInFreq.Units)) {
                $TempObject.SessionControls = @{
                    SignInFrequency = @{
                        Value = $TempObject.Definition.SessionControls.SignInFreq.Amount
                        Type = $TempObject.Definition.SessionControls.SignInFreq.Units
                        IsEnabled = $true
                    }
                }
            }
        }

        # Done building this rule, add TempObject to running list "FinalCollection"
        $FinalCollection += $TempObject
        #pause
    }

    # Done Building ALL rules, return FinalCollection
    return $FinalCollection
}

function Build-NamedLocationString {
    param(
        [parameter(Mandatory=$true)]$NamedLocations,
        [parameter(Mandatory=$False)]$Indent
    )
    $strOut = ""
    #$NamedLocations=$ControlVars.NamedLocations

    $TypeDict = @(
        [pscustomobject]@{Odata="microsoft.graph.countryNamedLocation";Type="Geo"},
        [pscustomobject]@{Odata="microsoft.graph.ipNamedLocation";Type="IP"}<#,
        [pscustomobject]@{}#>
    )
    $CalcValues = @()

    #$entry = $NamedLocations[0]

    foreach ($entry in $Namedlocations) {
        $TempObj = [pscustomobject]@{
        Original = $entry
        OdataType = $entry.OdataType
        Id = $entry.Id
        DisplayName = $entry.DisplayName
        IpRanges = $entry.IpRanges
        IsTrusted = $entry.IsTrusted
        CountriesAndRegions = $entry.CountriesAndRegions
        IncludeUnknownCountriesAndRegions = if ($entry.IncludeUnknownCountriesAndRegions) {$true} else {$False}
        Info_Flat = $null
        Type = ($TypeDict | Where-Object -FilterScript {$($entry.OdataType) -match $_.Odata}).type
        }

        if ($entry.CountriesAndRegions) {
            $TempObj.Info_Flat = [string]::Join(" | ",($entry.CountriesAndRegions | %{$_}))
        }
        if ($entry.IpRanges) {
            $TempObj.Info_Flat = [string]::Join(" | ",($entry.IPRanges.cidraddress | %{$_}))
        }

        $CalcValues += $TempObj
    }

    
    #$TypeDict.Type
    $Max = @{
        L0 = 5
        L1 = ($CalcValues.DisplayName | Sort-Object -Property length -Descending | Select-Object -First 1).length + 2
        L2 = ($CalcValues.Type | Sort-Object -Property length -Descending | Select-Object -First 1).length + 2
        L3 = ($CalcValues.Info_Flat | Sort-Object -Property length -Descending | Select-Object -First 1).length + 2
        L4 = "Include?".Length + 2
        L5 = "Trusted".Length + 2
    }
    
    $Maxwidth = 0; $Max.GetEnumerator()  | %{$MaxWidth += $_.value}

    $LineSTR = "{0}{1,$(0-$Max.L0)}{2,$(0-$Max.L1)}{3,$(0-$Max.L2)}{4,$(0-$Max.L3)}{5,$(0-$Max.L4)}{6,$(0-$Max.L5)}"
    #if ($Indent) {
    #    $LineSTR = $SourceString
    #} else {
    #    $LineSTR = "``t" + $SourceString
    #}

if ($Indent) { 
    $Header= $LineSTR -f "    ","ID", "Name", "Type", "Data", "Include?", "Trusted"
} else {
    $Header= $LineSTR -f "", "ID", "Name", "Type", "Data", "Include?", "Trusted"
}
$strOut = $Header
$LineNum = 1
foreach ($Entry in $CalcValues) {
    if ($Indent) { 
        $TempString = "`n" + ($LineSTR -f "    ", $LineNum, $($Entry.DisplayName), $($entry.Type), `
                                          $($Entry.Info_Flat), $($entry.IncludeUnknownCountriesAndRegions), $($entry.IsTrusted))
    } else {
        $TempString = "`n" + ($LineSTR -f "", $LineNum, $($Entry.DisplayName), $($entry.Type), `
                                        $($Entry.Info_Flat), $($entry.IncludeUnknownCountriesAndRegions), $($entry.IsTrusted))
    }
    
    $LineNum++
    $strOut += $TempString
}
    return $strOut
}

function Build-CAPoliciesString {
    param($CAPolicies, [parameter(Mandatory=$false)]$LongVer, [parameter(Mandatory=$false)]$Indent)
    <#
    $CAPolicies = $ControlVars.ExistingRules
    $CAPolicies.Count

    #$Entry = $CAPolicies[0]
    #$Entry = $CAPolicies[1]
    #>

    #{,$(0-$max.)}
    $Abbrev_BaseString = "{0}{1,$(0-$max.ID)}{2,$(0-$max.displayName)}{3,$(0-$max.State)}"
    
    #$TypeDict.Type
    $Max = @{
        ID = 5
        displayName = ($CAPolicies.DisplayName | Sort-Object -Property length -Descending | Select-Object -First 1).length + 2
        State = ($CAPolicies.State | Sort-Object -Property length -Descending | Select-Object -First 1).length + 2
        #L3 = ($CAPolicies.Info_Flat | Sort-Object -Property length -Descending | Select-Object -First 1).length + 2
        #L4 = "Include?".Length + 2
        #L5 = "Trusted".Length + 2
    }

    if ($LongVer) {} else {
        if ($Indent) {
                $StrOut = $Abbrev_BaseString -f "    ", "ID","Policy Name","State"
            } else {
                $StrOut = $Abbrev_BaseString -f "", "ID","Policy Name","State"
            }
        }

    $Linenum = 1
    foreach ($entry in $CAPolicies) {
            if ($LongVer) {
            $entry.DisplayName
            $entry.State
            $entry.Conditions
            $entry.GrantControls
            $entry.SessionControls
            $entry.SessionControls.ApplicationEnforcedRestrictions
            $entry.SessionControls.CloudAppSecurity
            $entry.SessionControls.PersistentBrowser
            $entry.SessionControls.SignInFrequency

            $TempObj = [pscustomobject]@{
                DisplayName = $Entry.DisplayName
                state = $entry.State
                Conditions = @{
                    Applications = @{
                        Included = @()
                        Excluded = @()
                        UserActions = @()
                        ProtectionLevels = @()
                    }
                    Users = @{
                        IncludeUsers = @()
                        ExcludeUsers = @()
                        IncludeGroups = @()
                        ExcludeGroups = @()
                        IncludeRoles = @()
                        ExcludeRoles = @()
                    }
                    Platforms = @{
                        Include = @()
                        Exclude = @()
                    }
                    Locations = @{
                        Include = @()
                        Exclude = @()
                    }
                    SignInRisk = @()
                    ClientAppTypes = @()
                }
                GrantControls = @{
                    Operator = @()
                    Controls = @()
                    CustomAuth = @()
                    Terms = @()
                }
                SessionControls = @{
                    AppEnforced = @()
                    UseCAAppControl = @()
                    Frequency = @()
                    PersistSession = @()
                    CustomCAEval = @()
                    DisableResilience = @()
                    useGlobalSASecProf = @()
                    }
            
            }



        } else {
            if ($Indent) {
                $tmpString = "`n" + ($Abbrev_BaseString -f "    ", $($Linenum), $($entry.DisplayName), $($entry.State))
            } else {
                $tmpString = "`n" + ($Abbrev_BaseString -f "", $($Linenum), $($entry.DisplayName), $($entry.State))
            }
            $strOut += $tmpString
    }

    }

    return $strOut
}


function Prepare-InitMenu {
    param($InputVars)

$BeginningString=@"
You are connected to AzureAD.
    Tenant: $($InputVars.GraphConn.TenantID)
    User:   $($InputVars.GraphConn.Account)

The following groups have been found and will be used:
    Enable MFA Group:             $(($InputVars.Groups.Where({$_.Internal -eq 'EnableMFA'})).name)
    Restrict External Group:      $(($InputVars.Groups.Where({$_.Internal -eq 'RestrictExternal'})).name)
    MFA CatchAll Group:           $(($InputVars.Groups.Where({$_.Internal -eq 'MFACatchAll'})).name)
    Enable External Registration: $(($InputVars.Groups.Where({$_.Internal -eq 'ExternalRegistration'})).name)

The following BreakGlass account has been found:
    $($InputVars.BreakGlass.name)

The following NamedLocations have been found:
{0}

The following Conditional Access Policies have been found in $($InputVars.GraphConn.TenantID)
{1}

Choose an option to proceed:
    1: ALL options are correct
    2: Connect to different tenant
    3: Adjust 'Search Strings' for dynamic searches
    4: MANUALLY adjust final Group/BreakGlass names
    5: Add/Remove Named Locations
    6: Inspect Current CA Rules (Detailed)
    7: Add CA Rules from pre-defined list
    8: Exit
    9: Export Built-Information / Connection Info
    10: Import a previous Export from #9

"@


$strNamedLocs = Build-NamedLocationString -NamedLocations $($InputVars.NamedLocations) -Indent $True
$strCARules = Build-CAPoliciesString -CAPolicies $($InputVars.ExistingRules) -Indent $True

$FinalString = ($BeginningString -f $strNamedLocs, $strCARules)
    return $FinalString
}

function PromptWhichOnes_TwoDataColumns {
    param($InputArray)

      $InformationPreference = 'Continue'

    #Array to store final selected indexes. 
        #Will be used to build object with final selections @ End
    $FinalIndexes = @()


    #Set up parameters based on source
        #These are to control column width
        $0pad = 5
        $Max1 = ($InputArray.displayname | Sort-Object -Property length -Descending | Select-Object -First 1).length + 2
        $Max2 = ($InputArray.definition.description | Sort-Object -Property length -Descending | Select-Object -First 1).length

    #Determining full width of max columns. SHOULD be used to set width of output
        $FullWidth = $0pad + $Max1 + $Max2

    #Set our SourceString for the headers and each entry. 
        #using $0pad, $Max1 to determine first 2 columns width
        $SrcString = "{0,$(0-$0pad)}{1,$(0-$Max1)}{2}"

    #Set our header
        #our first line will be : #     Name [...] Description
        $Header =  $SrcString -f "#", "Name", "Description"

    #Sout our output window size to be wider
        if( $Host -and $Host.UI -and $Host.UI.RawUI ) {
          $rawUI = $Host.UI.RawUI
          $oldSize = $rawUI.BufferSize
          $typeName = $oldSize.GetType( ).FullName
          $newSize = New-Object $typeName (500, $oldSize.Height)
          $rawUI.BufferSize = $newSize
        }

    #Regex for matching with numbers, for selecting which ones
        $inputRegex = [regex]"[0-9]{1,3}"

    #Set PreExit to $False
        $PreExit = $false

    #DO LOOP
    do{
        #Clear the screen at the top, every time
            cls;

        #If you've selected to enter, show the confirmation page
            #NOTE: Allows you to re-enter the loop if you accidentally input to leave
            if ($PreExit) {
                #Write header / intro text for "You've selected this, but not that"
                    Write-Information "You've selected the following policies to be added:`n`n$($Header)"

                #Show the policies you've selected
                    foreach ($Entry in $InputArray) {
                        #Current Index from InputArray for 'Entry'
                            #$CurrIndex = $FinalCollection.IndexOf($Entry)
                            $CurrIndex = $InputArray.IndexOf($Entry)
                        #If this index was stored as 'Selected'
                            if ($CurrIndex -in $FinalIndexes) {
                                #Number for outputting LineNumber
                                    $LineNum = $CurrIndex + 1
                                #Build this line's output and write it
                                    $StrOut = $SrcString -f $LineNum, $($Entry.displayname.PadRight($Max1,[char]184)), $Entry.Definition.Description
                                    Write-Information $StrOut
                            }
                    }
                #BEFORE we leave this 'IF' and display the regular "This is what's left to select from"
                #Output "These are NOT going to be added"
                    Write-Information "`n`n You will NOT be adding the following:`n"
            }



    #write our NORMAL header line
         Write-Information $Header
    #Loop through ALL of our Entries, and only write the ones that HAVEN'T been selected
    foreach ($Entry in $InputArray) {
        #Current Index from InputArray for 'Entry'
            $CurrIndex = $InputArray.IndexOf($Entry)

        #If this index was NOT stored as 'Selected'
        if ($CurrIndex -notin $FinalIndexes) {
            $LineNum = $InputArray.IndexOf($Entry) + 1
            $StrOut = $SrcString -f $LineNum, $($Entry.displayname.PadRight($Max1,[char]184)), $Entry.Definition.Description
            Write-Information $StrOut
        }
    }

    #Sets the prompt based on PreExit Status
        #NO PreExit: Select which # to add (Empty Response Ends Selection)
        #YES PreExit If this is correct, respond with 'Y' (Default: N)
    if (!($PreExit)) {$Prompt = "Select which # to add (Empty Response Ends Selection)"} `
        else {$Prompt = "If this is correct, respond with 'Y' (Default: N)"}

    #Get input from user using prompt set above
        $RawInput = read-host -Prompt $Prompt

    #Handle the RawInput
        #Make sure PreExit isn't selected
        #Check to see if user wants to leave
        if ((!($PreExit)) -and $RawInput -in @("","N")) {
            $PreExit = $true
        #IF PreExit ALREADY selected... and user confirms to leave
        } elseif ($PreExit -and $RawInput -in @("Y")) {
            $Exit = $True
        #OTHERWISE.... PreExit and Exit = False
        } else {
            $PreExit = $false
            $Exit = $false
        }

    #If it's a number basically
    if ($RawInput -match $inputRegex) {
        $SelIndex = $RawInput - 1

        #Check to see if valid selection and NOT already selected
        if (($InputArray[$SelIndex]) -and ($SelIndex -notin $FinalIndexes)) {
            #Add to FinalIndexes array
            $FinalIndexes += @([string]$SelIndex)
        }
    }
    #LAST CHANCE to do anything before EXIT check

    } while (!($exit))


    <#
    #Finding some symbols to use

    $Str = ""
    for($i=65;$i -lt 200; $i++) {

        $Str += "$($i):  $([char]$i)"
    }
    Write-Output $str

    #>

    #Create FinalReturn and build selected items
        $FinalReturn = @()
    #Loop through InputArray and select indexes that were in FinalIndexes
    for ($i=0; $i -lt $InputArray.Count; $i++) {
        if ($i -in $FinalIndexes) {
            $FinalReturn += $InputArray[$i]
        }
    }

    return $FinalReturn
}

function Do-InitialPrompt{
    param($inputVars)

    cls
    Write-Information (Prepare-InitMenu -InputVars $inputVars)
    $ReturnChoice = read-host -Prompt "Enter your selection (Default: 1)"

    return $ReturnChoice
}

Function New-ControlVars {
    $ControlVars = @{
        Groups = @(
            [pscustomobject]@{Internal = "EnableMFA"; SearchString = "Enable*MFA"; Name = $null},
            [pscustomobject]@{Internal = "RestrictExternal"; SearchString = "RestrictExternal"; Name = $null},
            [pscustomobject]@{Internal = "MFACatchAll"; SearchString = "MFACatchAll"; Name = $null},
            [pscustomobject]@{Internal = "ExternalRegistration"; SearchString = "ExternalRegistration"; Name = $null}
        )
        NamedLocations = @()
        ExistingRules = @()
        BreakGlass = @{SearchString="BreakGlass"; Name=$null}
        AllGroups = @()
        GraphConn = $null
        BaseDir = if ($psISE) {Split-Path -Path $psISE.CurrentFile.FullPath} else {$PSScriptRoot}
        RepoFilter = "*.ps1" 
        BuiltRules = @()
    }

    return $ControlVars
}

Function Export-CAData {
    param($InputVars, [parameter(Mandatory=$false)]$OutPath)

    $InputVars = $ControlVars
    if (!($OutPath)) {
        $OutPath = "$($InputVars.BaseDir)\CAExport.xml"
    }
    Export-Clixml -Path $OutPath -InputObject $InputVars -Force
}

Function Import-CAData {
    param($InputPath)

    $TempVars = new-controlvars

    if (!($InputPath)) {
        $InputPath = "$($TempVars.BaseDir)\CAExport.xml"
    }
    $FinalVars = Import-Clixml -Path $InputPath
    return $FinalVars
}

Function Reconfig-SearchStrings {
    param($InputVars)

    #$InputVars = $ControlVars
$StrOut = @"
    The following groups have been found and will be used:
    Enable MFA Group:             $(($InputVars.Groups.Where({$_.Internal -eq 'EnableMFA'})).name)
    Restrict External Group:      $(($InputVars.Groups.Where({$_.Internal -eq 'RestrictExternal'})).name)
    MFA CatchAll Group:           $(($InputVars.Groups.Where({$_.Internal -eq 'MFACatchAll'})).name)
    Enable External Registration: $(($InputVars.Groups.Where({$_.Internal -eq 'ExternalRegistration'})).name)

The following BreakGlass account has been found:
    $($InputVars.BreakGlass.name)
"@
    $Max = @{
        ID = 5
        Description = ($InputVars.Groups.Internal | Sort-Object -Descending | Select-Object -First 1).length + 2
        Search = ($InputVars.Groups.SearchString | Sort-Object -Property length -Descending | Select-Object -First 1).length + 2
        Name = ($InputVars.Groups.Name | Sort-Object -Descending | Select-Object -First 1).length + 2
    }


    $BaseSTR = "{0}{1,$(0-$Max.ID)}{2,$(0-$Max.Description)}{3,$(0-$Max.Search)}{4,$(0-$Max.Name)}"

    $StrOut = ($BaseSTR -f "", "ID","Description","Search String","Matched Group")
    $LineNum = 1
    foreach ($Group in $($InputVars.Groups)) {
        $TempString = "`n" + ($BaseSTR -f "", $LineNum, $($Group.Internal), $($Group.SearchString), $($Group.Name))
        $StrOut += $TempString
    }
    cls; Write-Output $StrOut
}

#ALL FUNCTIONS ABOVE THIS LINE
#This is IMPORTANT for the 'Write-Information' to work properly
    $InformationPreference = 'Continue'

#Pre-Setup BLANK ControlVars
    $ControlVars = new-controlvars

#Check for AzureAD Updates/Install/Import & Connect
$ControlVars = Refresh-AzureConnection -inputControl $ControlVars

#Prepare ControlVars with tenant info
    $ControlVars = Prepare-ControlVars -InputVars $ControlVars
    

#Read in Rules
    #Need to make this a function so it can be re-used
    $ControlVars.BuiltRules = Read-CARules -inputVars $ControlVars

$NumReg = [regex]"[0-9]{1,3}"

$Continue = $true
do {
    $MenuChoice = Do-InitialPrompt -inputVars $ControlVars

    switch($MenuChoice) {
        1 { <#Save this output to file#> }
        2 { <#Connect to different tenant#> 
            $ControlVars = new-controlvars
            $ControlVars = Refresh-AzureConnection -inputControl $ControlVars
            $ControlVars = Prepare-ControlVars -InputVars $ControlVars
            $ControlVars.BuiltRules = Read-CARules -inputVars $ControlVars
        }
        3 { <#Adjust 'Search Strings' for dynamic searches #>
            #Will need a function to 'adjust' search strings
                #Numbered list, select one from it
                #Take new input and store in ControlVars

                #ASK IF YOU HAVE ANY MORE!!! before leaving
            $ControlVars = Prepare-ControlVars -InputVars $ControlVars
            $ControlVars.BuiltRules = Read-CARules -inputVars $ControlVars
         }
        4 { <#MANUALLY adjust final Group/BreakGlass names #> 
            #Craft it in such a way that #3 uses #4 to do what it needs.
            #Slide in here manually and take input for 'Groupnames'

            #Attempt to refresh everything 'as-is'
            $ControlVars = Prepare-ControlVars -InputVars $ControlVars
            $ControlVars.BuiltRules = Read-CARules -inputVars $ControlVars
        }
        5 { <#Add/Remove Named Locations #> 
            #Show list of Named Locations and ask:
                #Add or Remove?
            #Need Fx to list and allow removal
            #Need Fx to take input and create new
            
            $ControlVars = Prepare-ControlVars -InputVars $ControlVars
            $ControlVars.BuiltRules = Read-CARules -inputVars $ControlVars
            
            }
        6 { <#Inspect Current CA Rules (Detailed) #> 
                #Brief list, allowing you to pick one to see in detail
                #IF You put in NOTHING (or maybe "A") it iterates through each one
          }
        7 {
            #Prompt user to choose between
            $SelectedCollection = PromptWhichOnes_TwoDataColumns -InputArray $($ControlVars.BuiltRules)
            pause
            #Loop through each prepared RuleDef and create it
                Write-Information ""
Write-Information "=========================================="
Write-Information "Starting Policy Creation Process"
Write-Information "=========================================="
Write-Information ""

# Track success and failures
$successCount = 0
$failureCount = 0
$createdPolicies = @()
$failedPolicies = @()

# Loop through each prepared RuleDef and create it
foreach ($Policy in $SelectedCollection) {
    Write-Output "Creating Policy: $($Policy.DisplayName)"
    
    # Build the parameters for the new conditional access policy
    $policyParams = @{
        DisplayName = "$($Policy.DisplayName)"
        State = $Policy.Definition.Status.ToLower()
    }
    
    # Only add Conditions if it has content
    if ($Policy.Conditions.Count -gt 0) {
        # Clean up any empty hashtables within conditions
        $cleanConditions = @{}
        foreach ($key in $Policy.Conditions.Keys) {
            $value = $Policy.Conditions[$key]
            # Only include if it's not an empty hashtable
            if ($value -is [hashtable] -and $value.Count -gt 0) {
                $cleanConditions[$key] = $value
            } elseif ($value -isnot [hashtable]) {
                $cleanConditions[$key] = $value
            }
        }
        
        if ($cleanConditions.Count -gt 0) {
            $policyParams['Conditions'] = $cleanConditions
        }
    }
    
    # Only add GrantControls if it has content
    if ($Policy.GrantControls.Count -gt 0) {
        $policyParams['GrantControls'] = $Policy.GrantControls
    }
    
    # Only add SessionControls if they exist and have content
    if ($Policy.SessionControls.Count -gt 0) {
        $policyParams['SessionControls'] = $Policy.SessionControls
    }
    
    try {
        New-MgIdentityConditionalAccessPolicy -BodyParameter $policyParams -debug
        Write-Information "Successfully created policy: $($Policy.DisplayName)"
    } catch {
        Write-Error "Failed to create policy $($Policy.DisplayName): $_"
    }
}
pause
        }
        8 {$Continue = $False }
        9 {Export-CAData -InputVars $ControlVars}
        10 {$ControlVars = Import-CAData}
        Default {}
    }
} while ($Continue)

