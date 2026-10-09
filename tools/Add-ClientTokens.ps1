<#
.SYNOPSIS
    Adds the client identifiers in this repo's local inventories and profiles to your client
    token list (NSP.RepoTools), so Find-NSPClientReference can look for them.

.DESCRIPTION
    Reads the ignored .nsp-conditionalaccess\inventory\ and Config\Local\ folders: tenant IDs and
    domains, organization names, object IDs, user names, group, location, and policy names, app
    registration IDs, and every e-mail address. The tokens go to the per-user list outside the
    repository (Get-NSPClientTokenPath); nothing here is written to a tracked file.

    Skipped, because they appear in this repository on purpose or identify no one: NSP's own names
    (anything with NSP in it, Group-*, and every policy's Name and LegacyNames under Policies\), Microsoft-managed
    policies, built-in authentication strengths, Microsoft catalogs (role templates, licenses,
    first-party applications), generic words (admin, breakglass), and the built-in Active
    Directory and Exchange group names.

    Run it again after an inventory of a new tenant; tokens already in the list are not repeated.

.EXAMPLE
    .\tools\Add-ClientTokens.ps1
#>
[CmdletBinding(SupportsShouldProcess)]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not (Get-Command Add-NSPClientToken -ErrorAction SilentlyContinue)) {
    $sibling = Join-Path (Split-Path -Parent $repoRoot) 'NSP-RepoTools\NSP.RepoTools.psd1'
    if (Get-Module -ListAvailable -Name NSP.RepoTools) { Import-Module NSP.RepoTools }
    elseif (Test-Path -LiteralPath $sibling) { Import-Module $sibling }
    else { throw 'NSP.RepoTools is not installed, and there is no NSP-RepoTools folder beside this repository.' }
}

$property = @('id', 'Ids', 'TenantId', 'TenantDomain', 'ClientId', 'TapOnly', 'displayName', 'userPrincipalName', 'mail', 'name', 'cidrAddress', 'Label', 'Labels', 'onPremisesSamAccountName')
$excludeProperty = @('RoleTemplates', 'RoleTableCheck', 'Licenses', 'Directory', 'MissingApplications', 'AmbiguousApplications', 'GrantedScopes', 'SavedPath')
$excludePattern = @(
    '\bNSP\b'
    '^Group[-_]'
    '^Microsoft-managed:'
    '^Superseded\b'
    '^00000000-0000-0000-0000-'
    '^(admin|administrator|break ?glass|all_users|Employees|SSLVPN Users|Homer Simpson|Multifactor Authentication|US Region|NetSys( office)?|On-Premises Directory Synchronization Service Account)$'
    '^(All Users|Administrator Templates|ADSync\w+|DHCP (Administrators|Users)|DnsAdmins|DnsUpdateProxy|Domain Power Users|Exchange .+|ExchangeLegacyInterop|Fax Operators|Folder Operators|HelpServicesGroup|IIS_WPG|Internet Users|Mail Operators|Mobile Users|Organization Management|Power User Templates|Public Folder Management|Recipient Management|Records Management|Remote Operators|Remote Web Workplace Users|Server Management|SharePoint Administrators|STS_WPG|TelnetClients|UM Management|Usage Report Users|User Roles|View-Only Organization Management|WINS Users|WSS_\w+|Testing\d*|Intune Users)$'
)

# The names and older names of this repo's own policies: the wizard put them in every client.
foreach ($definition in Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Policies') -Filter '*.psd1') {
    $data = Import-PowerShellDataFile -LiteralPath $definition.FullName
    foreach ($name in @($data.Name) + @($data.LegacyNames)) { if ($name) { $excludePattern += '^' + [regex]::Escape($name) + '$' } }
}

$results = foreach ($tenant in Get-ChildItem -LiteralPath (Join-Path $repoRoot '.nsp-conditionalaccess\inventory') -Directory -ErrorAction SilentlyContinue) {
    $latest = Get-ChildItem -LiteralPath $tenant.FullName -File -Filter '*.json' | Sort-Object Name | Select-Object -Last 1
    if (-not $latest) { continue }
    $domain = (Get-Content -LiteralPath $latest.FullName -Raw | ConvertFrom-Json).TenantDomain
    $local = @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Config\Local') -Recurse -File -Filter "$($tenant.Name).json" -ErrorAction SilentlyContinue | ForEach-Object FullName)
    Add-NSPClientToken -FromJson (@($latest.FullName) + $local) -Property $property -ExcludeProperty $excludeProperty -ExcludePattern $excludePattern -Source "Conditional Access inventory: $domain"
}
$results | Format-Table Path, Added, Total -AutoSize
