# Connect-MSGraphForCA.ps1
# This script installs required modules and connects to Microsoft Graph
# with the necessary scopes for Conditional Access management
#
# USAGE EXAMPLES:
#   .\Connect-MSGraphForCA.ps1
#       Installs latest version or uses current installation
#
#   .\Connect-MSGraphForCA.ps1 -DesiredVersion "2.10.0"
#       Installs or switches to specific version 2.10.0
#
#   .\Connect-MSGraphForCA.ps1 -Force
#       Forces reinstallation of latest version
#
#   .\Connect-MSGraphForCA.ps1 -DesiredVersion "2.10.0" -Force
#       Forces installation of specific version 2.10.0
#
#   To see available versions:
#       Find-Module Microsoft.Graph -Repository PSGallery -AllVersions | Select-Object Version

param(
    [Parameter(Mandatory=$false, HelpMessage="Specific version of Microsoft.Graph to install (e.g., '2.10.0')")]
    [string]$DesiredVersion = $null,
    
    [Parameter(Mandatory=$false, HelpMessage="Force reinstallation even if already installed")]
    [switch]$Force
)

$InformationPreference = 'Continue'

Write-Information "=========================================="
Write-Information "Microsoft Graph Setup for Conditional Access"
if ($DesiredVersion) {
    Write-Information "Target Version: $DesiredVersion"
}
if ($Force) {
    Write-Information "Force Mode: Enabled (will reinstall)"
}
Write-Information "=========================================="
Write-Information ""

# Check if running as Administrator
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] 'Administrator')
if ($isAdmin) {
    Write-Information "Running as Administrator"
    $installScope = "AllUsers"
} else {
    Write-Information "Running as regular user (will install to CurrentUser scope)"
    $installScope = "CurrentUser"
}

Write-Information ""
Write-Information "Step 1: Checking for module conflicts..."

# Check for conflicting older versions
$conflictingModules = Get-InstalledModule Microsoft.Graph* -ErrorAction SilentlyContinue
if ($conflictingModules) {
    $multipleVersions = $conflictingModules | Group-Object Name | Where-Object { $_.Count -gt 1 }
    if ($multipleVersions) {
        Write-Warning "Multiple versions of Microsoft.Graph modules detected."
        Write-Warning "This can cause conflicts. Consider running:"
        Write-Warning "  Get-InstalledModule Microsoft.Graph* | Uninstall-Module -AllVersions -Force"
        Write-Warning ""
        $response = Read-Host "Would you like to clean up old versions now? (Y/N)"
        if ($response -eq 'Y') {
            Write-Information "Cleaning up old versions..."
            Get-InstalledModule Microsoft.Graph* -AllVersions | Where-Object { 
                $latestVersion = (Get-InstalledModule $_.Name | Sort-Object Version -Descending | Select-Object -First 1).Version
                $_.Version -ne $latestVersion 
            } | Uninstall-Module -Force -ErrorAction SilentlyContinue
            Write-Information "Cleanup complete."
        }
    }
}

Write-Information ""
Write-Information "Step 2: Installing/Updating Microsoft.Graph modules..."

# Check what version to install
if ($DesiredVersion) {
    Write-Information "Desired Version specified: $DesiredVersion"
    
    # Verify the desired version exists
    try {
        $availableVersion = Find-Module Microsoft.Graph -RequiredVersion $DesiredVersion -Repository PSGallery -ErrorAction Stop
        Write-Information "✓ Version $DesiredVersion is available in PSGallery"
    } catch {
        Write-Error "Version $DesiredVersion not found in PSGallery!"
        Write-Information ""
        Write-Information "Available versions:"
        Find-Module Microsoft.Graph -Repository PSGallery -AllVersions | Select-Object -First 10 Version | Format-Table -AutoSize
        exit 1
    }
    
    $targetVersion = $DesiredVersion
} else {
    Write-Information "No specific version requested, will use latest available"
    $targetVersion = $null
}

# Check current installation
$graphModule = Get-InstalledModule Microsoft.Graph -ErrorAction SilentlyContinue

if ($Force) {
    if ($graphModule) {
        Write-Information "Force mode enabled - Uninstalling current version $($graphModule.Version)..."
        Uninstall-Module Microsoft.Graph -AllVersions -Force -ErrorAction SilentlyContinue
        $graphModule = $null
    }
}

if (-not $graphModule) {
    Write-Information "Installing Microsoft.Graph module..."
    if ($targetVersion) {
        Write-Information "Installing version: $targetVersion"
        Install-Module Microsoft.Graph -RequiredVersion $targetVersion -Scope $installScope -Force -AllowClobber -Repository PSGallery
    } else {
        Write-Information "Installing latest version"
        Install-Module Microsoft.Graph -Scope $installScope -Force -AllowClobber -Repository PSGallery
    }
    $graphModule = Get-InstalledModule Microsoft.Graph
    Write-Information "✓ Microsoft.Graph module installed successfully (Version: $($graphModule.Version))"
} else {
    Write-Information "Microsoft.Graph module already installed (Version: $($graphModule.Version))"
    
    if ($targetVersion) {
        # Check if installed version matches desired version
        if ($graphModule.Version -ne $targetVersion) {
            Write-Information "Current version ($($graphModule.Version)) does not match desired version ($targetVersion)"
            $response = Read-Host "Would you like to install version $targetVersion? (Y/N)"
            if ($response -eq 'Y') {
                Write-Information "Uninstalling current version..."
                Uninstall-Module Microsoft.Graph -AllVersions -Force
                Write-Information "Installing version $targetVersion..."
                Install-Module Microsoft.Graph -RequiredVersion $targetVersion -Scope $installScope -Force -AllowClobber -Repository PSGallery
                $graphModule = Get-InstalledModule Microsoft.Graph
                Write-Information "✓ Microsoft.Graph module version $($graphModule.Version) installed"
            } else {
                Write-Warning "Proceeding with current version $($graphModule.Version)"
            }
        } else {
            Write-Information "✓ Current version matches desired version"
        }
    } else {
        # Check for updates to latest
        $latestVersion = Find-Module Microsoft.Graph -Repository PSGallery -ErrorAction SilentlyContinue
        if ($latestVersion -and $latestVersion.Version -gt $graphModule.Version) {
            Write-Information "Newer version available: $($latestVersion.Version) (current: $($graphModule.Version))"
            $response = Read-Host "Would you like to update to the latest version? (Y/N)"
            if ($response -eq 'Y') {
                Write-Information "Updating Microsoft.Graph module..."
                Update-Module Microsoft.Graph -Force
                $graphModule = Get-InstalledModule Microsoft.Graph
                Write-Information "✓ Update complete (Version: $($graphModule.Version))"
            }
        } else {
            Write-Information "✓ You have the latest version"
        }
    }
}

Write-Information ""
Write-Information "Step 3: Importing required modules..."

# Remove any currently loaded Graph modules to ensure clean state
Get-Module Microsoft.Graph* | Remove-Module -Force -ErrorAction SilentlyContinue

# Import required modules
$requiredModules = @(
    'Microsoft.Graph.Authentication',
    'Microsoft.Graph.Identity.SignIns',
    'Microsoft.Graph.Users',
    'Microsoft.Graph.Groups',
    'Microsoft.Graph.Applications'
)

foreach ($module in $requiredModules) {
    try {
        Import-Module -Name $module -Force -ErrorAction Stop
        Write-Information "✓ Imported $module"
    } catch {
        Write-Error "Failed to import $($module): $_"
        exit 1
    }
}

Write-Information ""
Write-Information "Step 4: Connecting to Microsoft Graph..."
Write-Information ""

# Define required scopes for Conditional Access management
$requiredScopes = @(
    'Policy.Read.All',
    'Policy.ReadWrite.ConditionalAccess',
    'Application.Read.All',
    'User.Read.All',
    'Group.Read.All',
    'Directory.Read.All',
    'RoleManagement.Read.Directory'
)

Write-Information "Required Scopes:"
foreach ($scope in $requiredScopes) {
    Write-Information "  - $scope"
}
Write-Information ""

# Check if already connected
$context = Get-MgContext
if ($context) {
    Write-Information "Already connected to Microsoft Graph"
    Write-Information "Tenant: $($context.TenantId)"
    Write-Information "Account: $($context.Account)"
    Write-Information ""
    
    # Check if we have all required scopes
    $currentScopes = $context.Scopes
    $missingScopes = $requiredScopes | Where-Object { $_ -notin $currentScopes }
    
    if ($missingScopes) {
        Write-Warning "Missing required scopes:"
        foreach ($scope in $missingScopes) {
            Write-Warning "  - $scope"
        }
        Write-Information ""
        $response = Read-Host "Reconnect with all required scopes? (Y/N)"
        if ($response -eq 'Y') {
            Write-Information "Disconnecting..."
            Disconnect-MgGraph
            $context = $null
        } else {
            Write-Warning "Proceeding with current connection. Some operations may fail."
        }
    } else {
        Write-Information "✓ All required scopes are present."
        Write-Information ""
        Write-Information "=========================================="
        Write-Information "Setup Complete! You can now run the main script."
        Write-Information "=========================================="
        exit 0
    }
}

# Connect to Microsoft Graph
if (-not $context) {
    Write-Information "Preparing to connect to Microsoft Graph..."
    Write-Information ""
    
    try {
        # Disconnect any existing session first
        Write-Information "Clearing any existing Graph sessions..."
        Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
        
        # Clear token cache to force interactive authentication
        Write-Information "Clearing token cache to ensure fresh authentication..."
        $tokenCachePath = Join-Path $env:USERPROFILE ".graph"
        if (Test-Path $tokenCachePath) {
            try {
                Remove-Item -Path $tokenCachePath -Recurse -Force -ErrorAction SilentlyContinue
                Write-Information "✓ Token cache cleared"
            } catch {
                Write-Warning "Could not clear token cache at $tokenCachePath"
            }
        }
        
        Write-Information ""
        Write-Information "A browser window will open for authentication."
        Write-Information "Please sign in with an account that has Conditional Access Administrator rights."
        Write-Information ""
        Write-Host "Press Enter when you are ready to authenticate..." -ForegroundColor Yellow
        Read-Host
        
        Write-Information "Opening browser for authentication..."
        Write-Information "(Please complete the sign-in process in your browser)"
        Write-Information ""
        
        # Use device code flow as fallback option
        $useDeviceCode = $false
        
        if ($useDeviceCode) {
            Write-Information "Using device code authentication flow..."
            Connect-MgGraph -Scopes $requiredScopes -UseDeviceAuthentication -NoWelcome -ErrorAction Stop
        } else {
            # Standard interactive browser flow
            Connect-MgGraph -Scopes $requiredScopes -NoWelcome -ErrorAction Stop
        }
        
        Write-Information ""
        Write-Information "Authentication process completed. Verifying connection..."
        
        # Give the context time to populate
        Start-Sleep -Seconds 3
        
        # Verify connection with retries
        $maxRetries = 20
        $retryCount = 0
        $context = $null
        
        while ($retryCount -lt $maxRetries) {
            $context = Get-MgContext
            
            if ($context -and $context.Account -and $context.Scopes) {
                Write-Information "✓ Connection verified successfully"
                break
            }
            
            if ($retryCount -eq 0) {
                Write-Information "Waiting for connection context to populate..."
            }
            Start-Sleep -Seconds 2
            $retryCount++
            
            if ($retryCount -eq 10) {
                Write-Warning "Connection is taking longer than expected..."
            }
        }
        
        if ($context -and $context.Account) {
            Write-Information ""
            Write-Information "=========================================="
            Write-Information "✓ Successfully connected to Microsoft Graph!"
            Write-Information "=========================================="
            Write-Information ""
            Write-Information "Connection Details:"
            Write-Information "  Tenant ID: $($context.TenantId)"
            Write-Information "  Account: $($context.Account)"
            Write-Information "  Auth Type: $($context.AuthType)"
            Write-Information ""
            Write-Information "Granted Scopes:"
            
            # Verify we have all required scopes
            $grantedScopes = $context.Scopes
            $allScopesGranted = $true
            
            foreach ($scope in $requiredScopes) {
                if ($scope -in $grantedScopes) {
                    Write-Information "  ✓ $scope"
                } else {
                    Write-Warning "  ✗ $scope (MISSING)"
                    $allScopesGranted = $false
                }
            }
            
            # Show any additional scopes
            $additionalScopes = $grantedScopes | Where-Object { $_ -notin $requiredScopes }
            if ($additionalScopes) {
                Write-Information ""
                Write-Information "Additional granted scopes:"
                foreach ($scope in $additionalScopes | Sort-Object) {
                    Write-Information "  • $scope"
                }
            }
            
            Write-Information ""
            
            if (-not $allScopesGranted) {
                Write-Warning "=========================================="
                Write-Warning "Some required scopes were not granted!"
                Write-Warning "You may need to re-run this script or have an admin grant consent."
                Write-Warning "=========================================="
                Write-Information ""
                $response = Read-Host "Do you want to continue anyway? (Y/N)"
                if ($response -ne 'Y') {
                    Disconnect-MgGraph
                    exit 1
                }
            }
            
            Write-Information "=========================================="
            Write-Information "Setup Complete! You can now run:"
            Write-Information "  .\\Prepare-CARules-MSGraph.ps1"
            Write-Information "=========================================="
        } else {
            throw "Connection verification failed - no valid context found after $maxRetries attempts (timeout: $($maxRetries * 2) seconds)"
        }
    } catch {
        Write-Error "Failed to connect to Microsoft Graph: $_"
        Write-Information ""
        Write-Information "Troubleshooting tips:"
        Write-Information "1. Make sure you have internet connectivity"
        Write-Information "2. Check that you're signing in with the correct account"
        Write-Information "3. Verify you have Conditional Access Administrator role"
        Write-Information "4. If browser doesn't open, try adding -UseDeviceAuthentication parameter"
        Write-Information "5. Try running: Disconnect-MgGraph, then run this script again"
        Write-Information "6. If using PowerShell 5.1, try PowerShell 7+ instead"
        Write-Information "7. Try running PowerShell as Administrator"
        Write-Information "8. Check if a browser window is blocked by popup blocker"
        Write-Information ""
        
        # Offer device code as alternative
        $response = Read-Host "Would you like to try device code authentication instead? (Y/N)"
        if ($response -eq 'Y') {
            try {
                Write-Information ""
                Write-Information "Attempting device code authentication..."
                Connect-MgGraph -Scopes $requiredScopes -UseDeviceAuthentication -NoWelcome
                $context = Get-MgContext
                if ($context -and $context.Account) {
                    Write-Information "✓ Successfully connected using device code!"
                } else {
                    Write-Error "Device code authentication also failed."
                }
            } catch {
                Write-Error "Device code authentication failed: $_"
            }
        }
        
        exit 1
    }
}