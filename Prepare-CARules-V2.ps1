#Uncomment this when done testing
    <#
    # Self-elevate the script if required
    if (-Not (`
        [Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] 'Administrator')) {
     if ([int](Get-CimInstance -Class Win32_OperatingSystem | Select-Object -ExpandProperty BuildNumber) -ge 6000) {
      $CommandLine = "-File `"" + $MyInvocation.MyCommand.Path + "`" " + $MyInvocation.UnboundArguments
      Start-Process -FilePath PowerShell.exe -Verb Runas -ArgumentList $CommandLine
      Exit
     }
    }
    #>
function Remove-NSPModule {
    param($ModuleName)
    $ModuleName = "AzureAD"
    $ModuleName = "AzureADPreview"

    $Current = get-module -ListAvailable -name $ModuleName

    $Current | %{ remove-module "$($_.name)" -Force; uninstall-module "$($_.name)" -Force}
   
   $Current | %{ remove-module "$($_)" -Force}
   $Current | %{ uninstall-module "$($_.Name)" -Force}
}



#ALL FUNCTIONS BETWEEN THESE LINES
Function Verify-Modules {
    param($ReqModules)

    $InformationPreference = 'Continue'
    Set-PSRepository PSGallery -InstallationPolicy Trusted

    #$Module = "AzureAD"
    foreach ($Module in $ReqModules) {
        $Loaded = get-module -name $Module

        #Find latest version in repository
            $LatestVer = find-module $Module

        #Check for installed module
        $Current = get-module -ListAvailable -name $Module | Sort-Object -Property Version -Descending | Select-Object -First 1

        #IF Installed
        if ($Current) {
            write-information "$($Module) already installed. Version: $($Current.version | Sort-Object -Descending | Select-Object -First 1)"
            #Check for updates
                if ($($LatestVer.Version) -gt ($($Current.Version))) {
                    write-information "$($Module) updating from Version: $($Current.version) to $($LatestVer.Version)"
                        if ($Loaded) {write-information "Unloading Module before update/install"}
                    try { 
                        update-module $Module -ErrorAction Stop
                     } catch {
                        
                        Install-Module $Module -Force
                     }
                    
                }
        } else {
            #Not installed
            write-information "$($Module) NOT installed. Installing Version: $($LatestVer.Version)"
            if ($Module -eq "AzureADPreview") {
                if (get-module -name "AzureAD") {remove-nspmo}
            }
            install-module $Module -Repository $($LatestVer.Repository)

        }

        <#
            #Uninstallation. Remove then uninstall
            remove-module $Module
            uninstall-module $Module
        #>
        import-module $Module
    }

    Write-information "Done installing / updating / importing modules"

}

Function Prepare-AzureADConn {
    param([parameter(Mandatory=$false)]$Redo,
           [parameter(Mandatory=$false)]$ExistingConn )
    if (!($Redo)) {Verify-Modules -ReqModules @("AzureADPreview")}
    if ($ExistingConn) {$AzureConnection = Connect-AzureAD -AccountId $($ExistingConn.Account)} else {$AzureConnection = Connect-AzureAD}
    return $AzureConnection
}

Function Refresh-AzureConnection {
    param($inputControl)

    if ($inputControl.AzureConn) {
        Write-Information "Doing REFRESH AzureConn"
        $inputControl.AzureConn = Prepare-AzureADConn -ExistingConn $($inputControl.AzureConn) -Redo $true
    } else {
        Write-Information "Doing new AzureConn"
        $inputControl.AzureConn = Prepare-AzureADConn  
    }

    return $inputControl
}

Function Prepare-ControlVars {
    param($InputVars)

    if ($InputVars.AzureConn) {
            foreach ($Group in $InputVars.Groups) {
                $Group.Name = $null
            }
        $InputVars.NamedLocations = @(get-azureadmsnamedlocationpolicy | Select-Object -Property *)
        $InputVars.ExistingRules = @(Get-AzureADMSConditionalAccessPolicy | Select-Object -Property *)
        $InputVars.AllGroups = @(get-AzureADGroup -all $True)

        Foreach ($Group in $($InputVars.Groups)) {
            $Group.Name = Parse-AADGroup -ADGroups $($InputVars.AllGroups) -SearchString $($Group.SearchString)
        }

           
        $FoundBG = @(get-AzureADUser -SearchString $($InputVars.BreakGlass.SearchString))
        if ($FoundBG.count -eq 1) {
            $InputVars.BreakGlass.Name = @("$($FoundBG.userprincipalname)")
        } else {

        }
    }

    return $InputVars
}

function Parse-AADGroup {
param($ADGroups, $SearchString)
    $Found = @($ADGroups | Where-Object -FilterScript {$_.DisplayName -match $SearchString})
    if ($Found.count -eq 1) {$Final = $($Found.DisplayName)}
    $Final
}


function Create-GeoLocation {
    param(
        [parameter(Mandatory=$true)]$GeoAbbrev, 
        [parameter(mandatory=$False)]$IncludeUnknown=$False
        )
    if (!($IncludeUnknown)) {$IncludeUnknown = $false}

    #Likely need to handle multi vs single values

    $RegionName = "$($GeoAbbrev) Region"
    $NewGeo = New-AzureADMSNamedLocationPolicy -OdataType "#microsoft.graph.countryNamedLocation" -DisplayName "$($RegionName)" `
                                                -CountriesAndRegions @("$($GeoAbbrev)") -IncludeUnknownCountriesAndRegions $IncludeUnknown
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

Function Prepare-CARules() {
    param($RuleDefs)

    $FinalCollection = @()

    <#
    #These are for debugging / testing. 
    #Allows you to read-in definitions down below and manually step through this function

    $Rule = $RuleDefs[0]
    $Rule = $RuleDefs[2]
    #>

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
    Tenant: $($InputVars.AzureConn.TenantDomain)
    User:   $($InputVars.AzureConn.Account)

The following groups have been found and will be used:
    Enable MFA Group:             $(($InputVars.Groups.Where({$_.Internal -eq 'EnableMFA'})).name)
    Restrict External Group:      $(($InputVars.Groups.Where({$_.Internal -eq 'RestrictExternal'})).name)
    MFA CatchAll Group:           $(($InputVars.Groups.Where({$_.Internal -eq 'MFACatchAll'})).name)
    Enable External Registration: $(($InputVars.Groups.Where({$_.Internal -eq 'ExternalRegistration'})).name)

The following BreakGlass account has been found:
    $($InputVars.BreakGlass.name)

The following NamedLocations have been found:
{0}

The following Conditional Access Policies have been found in $($InputVars.AzureConn.TenantDomain)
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
            [pscustomobject]@{Internal = "EnableMFA"; SearchString = "365MFA"; Name = $null},
            [pscustomobject]@{Internal = "RestrictExternal"; SearchString = "RestrictExternal"; Name = $null},
            [pscustomobject]@{Internal = "MFACatchAll"; SearchString = "MFACatchAll"; Name = $null},
            [pscustomobject]@{Internal = "ExternalRegistration"; SearchString = "ExternalRegistration"; Name = $null}
        )
        NamedLocations = @()
        ExistingRules = @()
        BreakGlass = @{SearchString="BreakGlass"; Name=$null}
        AllGroups = @()
        AzureConn = $null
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

    $InputVars = $ControlVars
    The following groups have been found and will be used:
    Enable MFA Group:             $(($InputVars.Groups.Where({$_.Internal -eq 'EnableMFA'})).name)
    Restrict External Group:      $(($InputVars.Groups.Where({$_.Internal -eq 'RestrictExternal'})).name)
    MFA CatchAll Group:           $(($InputVars.Groups.Where({$_.Internal -eq 'MFACatchAll'})).name)
    Enable External Registration: $(($InputVars.Groups.Where({$_.Internal -eq 'ExternalRegistration'})).name)

The following BreakGlass account has been found:
    $($InputVars.BreakGlass.name)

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
                foreach ($Policy in $SelectedCollection) {
                write-output "Creating Policy: $($Policy.DisplayName)"
                New-AzureADMSConditionalAccessPolicy -DisplayName "$($Policy.DisplayName)" `
                                                    -State $($Policy.Definition.Status) `
                                                    -Conditions $($Policy.Conditions) `
                                                    -GrantControls $($Policy.Controls) `
                                                    -SessionControls $($Policy.Session)
                }
        }
        8 {$Continue = $False }
        9 {Export-CAData -InputVars $ControlVars}
        10 {$ControlVars = Import-CAData}
        Default {}
    }
} while ($Continue)

