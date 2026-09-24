<#
# Self-elevate the script if required
if (-Not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] 'Administrator')) {
    if ([int](Get-CimInstance -Class Win32_OperatingSystem | Select-Object -ExpandProperty BuildNumber) -ge 6000) {
        $CommandLine = "-File `"" + $MyInvocation.MyCommand.Path + "`" " + $MyInvocation.UnboundArguments
        Start-Process -FilePath PowerShell.exe -Verb Runas -ArgumentList $CommandLine
        Exit
    }
}
#>
$InformationPreference = 'Continue'

# Check if connected to Microsoft Graph
$context = Get-MgContext
if (-not $context) {
    Write-Error "Not connected to Microsoft Graph!"
    Write-Information ""
    Write-Information "Please run the connection script first:"
    Write-Information "  .\\Connect-MSGraphForCA.ps1"
    Write-Information ""
    exit 1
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

Write-Information "=========================================="
Write-Information "Connected to Microsoft Graph"
Write-Information "Tenant: $($context.TenantId)"
Write-Information "Account: $($context.Account)"
Write-Information "=========================================="
Write-Information ""

cls

function PromptWhichOnes_TwoDataColumns {
    param($InputArray)

    $InformationPreference = 'Continue'

    # Array to store final selected indexes
    $FinalIndexes = @()

    # Set up parameters based on source
    $0pad = 5
    $Max1 = ($InputArray.displayname | Sort-Object -Property length -Descending | Select-Object -First 1).length + 2
    $Max2 = ($InputArray.definition.description | Sort-Object -Property length -Descending | Select-Object -First 1).length

    # Determining full width of max columns
    $FullWidth = $0pad + $Max1 + $Max2

    # Set our SourceString for the headers and each entry
    $SrcString = "{0,$(0-$0pad)}{1,$(0-$Max1)}{2}"

    # Set our header
    $Header = $SrcString -f "#", "Name", "Description"

    # Set output window size to be wider
    if ($Host -and $Host.UI -and $Host.UI.RawUI) {
        $rawUI = $Host.UI.RawUI
        $oldSize = $rawUI.BufferSize
        $typeName = $oldSize.GetType().FullName
        $newSize = New-Object $typeName (500, $oldSize.Height)
        $rawUI.BufferSize = $newSize
    }

    # Regex for matching with numbers
    $inputRegex = [regex]"[0-9]{1,3}"

    # Set PreExit to $False
    $PreExit = $false

    # DO LOOP
    do {
        # Clear the screen at the top, every time
        cls

        # If you've selected to enter, show the confirmation page
        if ($PreExit) {
            Write-Information "You've selected the following policies to be added:`n`n$($Header)"

            foreach ($Entry in $InputArray) {
                $CurrIndex = $InputArray.IndexOf($Entry)
                if ($CurrIndex -in $FinalIndexes) {
                    $LineNum = $CurrIndex + 1
                    $StrOut = $SrcString -f $LineNum, $($Entry.displayname.PadRight($Max1, [char]184)), $Entry.Definition.Description
                    Write-Information $StrOut
                }
            }
            Write-Information "`n`n You will NOT be adding the following:`n"
        }

        # Write our NORMAL header line
        Write-Information $Header
        
        # Loop through ALL of our Entries, and only write the ones that HAVEN'T been selected
        foreach ($Entry in $InputArray) {
            $CurrIndex = $InputArray.IndexOf($Entry)
            if ($CurrIndex -notin $FinalIndexes) {
                $LineNum = $InputArray.IndexOf($Entry) + 1
                $StrOut = $SrcString -f $LineNum, $($Entry.displayname.PadRight($Max1, [char]184)), $Entry.Definition.Description
                Write-Information $StrOut
            }
        }

        # Sets the prompt based on PreExit Status
        if (!($PreExit)) {
            $Prompt = "Select which # to add (Empty Response Ends Selection)"
        } else {
            $Prompt = "If this is correct, respond with 'Y' (Default: N)"
        }

        # Get input from user
        $RawInput = Read-Host -Prompt $Prompt

        # Handle the RawInput
        if ((!($PreExit)) -and $RawInput -in @("", "N")) {
            $PreExit = $true
        } elseif ($PreExit -and $RawInput -in @("Y")) {
            $Exit = $True
        } else {
            $PreExit = $false
            $Exit = $false
        }

        # If it's a number
        if ($RawInput -match $inputRegex) {
            $SelIndex = $RawInput - 1

            # Check to see if valid selection and NOT already selected
            if (($InputArray[$SelIndex]) -and ($SelIndex -notin $FinalIndexes)) {
                $FinalIndexes += @([string]$SelIndex)
            }
        }

    } while (!($exit))

    # Create FinalReturn and build selected items
    $FinalReturn = @()
    for ($i = 0; $i -lt $InputArray.Count; $i++) {
        if ($i -in $FinalIndexes) {
            $FinalReturn += $InputArray[$i]
        }
    }

    return $FinalReturn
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
                    $groupObj = Get-MgGroup -Filter "displayName eq '$Group'" -ErrorAction Stop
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
                    $groupObj = Get-MgGroup -Filter "displayName eq '$Group'" -ErrorAction Stop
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
        $PreExistingLocations = Get-MgIdentityConditionalAccessNamedLocation -All | Where-Object -FilterScript { $_.'@odata.type' -eq "#microsoft.graph.countryNamedLocation" }
        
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
                    $appObj = Get-MgServicePrincipal -Filter "displayName eq '$App'" -ErrorAction Stop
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
                    $appObj = Get-MgServicePrincipal -Filter "displayName eq '$App'" -ErrorAction Stop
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
    }

    # Done Building ALL rules, return FinalCollection
    return $FinalCollection
}

# Begin main logic

# Get current BaseDir
if ($psISE) {
    $BaseDir = Split-Path -Path $psISE.CurrentFile.FullPath
} else {
    $BaseDir = $PSScriptRoot
}

# Define some variables that WILL change between clients

$EnableMFA = "Group-EnableO365MFA"
$RestrictExternal = "Group-RestrictExternalAccess"
$MFACatchall = "Group-MFACatchAll"
$EnableExternalRegistration = "Group-EnableExternalRegistration"

# RegionNames
$US = "US Region"

# Accounts
$BreakGlass = @("breakglass@<tenant>.onmicrosoft.com")  # set per tenant before running

# Don't change the stuff below unless you have a good reason
$GroupInclude_BasePolicies = @("$($EnableMFA)", "$($MFACatchall)")
$GroupInclude_IntunePolicies = $GroupInclude_BasePolicies

# Filter for policy files
$RuleDef_Filter = "*.ps1"

# Find the policy directory with all CA Rule Defs
$PolicyDir = (Get-ChildItem -Path $BaseDir -Filter "Policies" -Attributes D)[0]

# Get the RuleDefs from folder
$RuleDef_Files = Get-ChildItem -Path $($PolicyDir.FullName) -Filter $RuleDef_Filter

# Prepare to read Rule Definitions into variable
$RuleDefs = @()

# Read each RuleDef into memory
foreach ($File in $RuleDef_Files) {
    . "$($File.fullname)"
}

# Get all applications for later reference
$AzureApps = Get-MgServicePrincipal -All

# Get all locations for later reference
$AllLocations = Get-MgIdentityConditionalAccessNamedLocation -All

# Prepare each RuleDef (DOES NOT CREATE RULE!!! -> DOES Create GEO locations though if not already made)
$FinalCollection = Prepare-CARules -RuleDefs $RuleDefs

# Prompt user to select which policies to create
$SelectedCollection = PromptWhichOnes_TwoDataColumns -InputArray $FinalCollection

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
        New-MgIdentityConditionalAccessPolicy -BodyParameter $policyParams
        Write-Information "Successfully created policy: $($Policy.DisplayName)"
    } catch {
        Write-Error "Failed to create policy $($Policy.DisplayName): $_"
    }
}