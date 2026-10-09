# The generated script that creates a group in Active Directory, run with the real NSP.Bootstrap,
# NSP.Toolkit, and NSP.ActiveDirectory (sibling checkouts, else installed copies) and stand-ins for
# the ActiveDirectory cmdlets and Read-Host. No elevation (NSP_NO_ELEVATE=1), no Gallery
# (NSP_NO_AUTOINSTALL=1).
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'The generated script runs in its own scope; its stand-in AD cmdlets and their state must be global.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Stand-ins accept the real cmdlets'' parameters.')]
param()

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    $script:path = Join-Path $TestDrive 'New-GroupTravelCroatia.ps1'
    InModuleScope NSP.M365.ConditionalAccess -Parameters @{ Path = $script:path } {
        param($Path)
        Get-NSPConditionalAccessOnPremGroupScript -Name 'Group-Travel-Croatia' | Set-Content -LiteralPath $Path -Encoding UTF8
    }
    $script:saved = @{ NSP_NO_ELEVATE = $env:NSP_NO_ELEVATE; NSP_NO_AUTOINSTALL = $env:NSP_NO_AUTOINSTALL }
    $env:NSP_NO_ELEVATE = '1'
    $env:NSP_NO_AUTOINSTALL = '1'

    # The public modules the script uses: the checkouts next to this repository, else installed.
    $toolkits = Split-Path -Parent $repoRoot
    $script:modulesFound = $true
    foreach ($module in @(
            , @('NSP.Bootstrap', (Join-Path (Split-Path -Parent $toolkits) 'NSP-Bootstrap\NSP.Bootstrap.psd1'))
            , @('NSP.Toolkit', (Join-Path $toolkits 'NSP-Toolkit\NSP.Toolkit.psd1'))
            , @('NSP.ActiveDirectory', (Join-Path $toolkits 'NSP-ActiveDirectory\NSP.ActiveDirectory.psd1'))
        )) {
        $source = if (Test-Path -LiteralPath $module[1]) { $module[1] } else { (Get-Module -ListAvailable $module[0] | Sort-Object Version -Descending | Select-Object -First 1).Path }
        if ($source) { Import-Module $source -Global -Force -ErrorAction Stop } else { $script:modulesFound = $false }
    }

    function global:Get-ADDomain { param($Server, [System.Management.Automation.PSCredential]$Credential, $ErrorAction) [pscustomobject]@{ DistinguishedName = 'DC=contoso,DC=example' } }
    function global:Get-ADOrganizationalUnit {
        param($SearchBase, $SearchScope, $Filter, $Identity, $Server, [System.Management.Automation.PSCredential]$Credential, $ErrorAction)
        if ($Identity) { if ($Identity -notin $global:TestOus) { throw "No OU $Identity" }; return [pscustomobject]@{ DistinguishedName = $Identity } }
        @($global:TestOus | Where-Object { $_ -match "^OU=[^,]+,$([regex]::Escape($SearchBase))$" } | ForEach-Object { [pscustomobject]@{ Name = ($_ -replace '^OU=([^,]+),.*$', '$1'); DistinguishedName = $_ } })
    }
    function global:Get-ADGroup {
        param($LDAPFilter, $ErrorAction)
        @($global:TestGroups | Where-Object { $LDAPFilter -eq "(sAMAccountName=$_)" } | ForEach-Object { [pscustomobject]@{ DistinguishedName = "CN=$_,OU=Groups,DC=contoso,DC=example" } })
    }
    function global:New-ADGroup {
        param($Name, $SamAccountName, $GroupScope, $GroupCategory, $Path, $Description, [switch]$PassThru)
        $global:TestCreated.Add([pscustomobject]@{ Name = $Name; Sam = $SamAccountName; Path = $Path; Scope = $GroupScope; Description = $Description })
        [pscustomobject]@{ DistinguishedName = "CN=$Name,$Path" }
    }
    function global:Read-Host { param($Prompt) if ($global:TestAnswers.Count) { $global:TestAnswers.Dequeue() } else { '' } }
}

AfterAll {
    $env:NSP_NO_ELEVATE = $script:saved.NSP_NO_ELEVATE
    $env:NSP_NO_AUTOINSTALL = $script:saved.NSP_NO_AUTOINSTALL
    if (Get-Command Set-NSPDryRun -ErrorAction SilentlyContinue) { Set-NSPDryRun -Enabled $true }
    foreach ($name in 'Get-ADDomain', 'Get-ADOrganizationalUnit', 'Get-ADGroup', 'New-ADGroup', 'Read-Host') { Remove-Item "function:global:$name" -ErrorAction SilentlyContinue }
    Remove-Variable TestOus, TestGroups, TestCreated, TestAnswers -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Generated on-premises group script' {
    BeforeEach {
        $global:TestOus = @('OU=Groups,DC=contoso,DC=example', 'OU=Security,OU=Groups,DC=contoso,DC=example', 'OU=Users,DC=contoso,DC=example')
        $global:TestGroups = @()
        $global:TestCreated = [System.Collections.Generic.List[object]]::new()
        $global:TestAnswers = [System.Collections.Generic.Queue[string]]::new()
        if (-not $script:modulesFound) { Set-ItResult -Skipped -Because 'NSP.Bootstrap, NSP.Toolkit, or NSP.ActiveDirectory is neither checked out nor installed' }
    }

    It 'parses, and uses the public modules for elevation, the OU browser, and the group' {
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($script:path, [ref]$null, [ref]$errors) | Out-Null
        $errors | Should -BeNullOrEmpty
        $text = Get-Content -LiteralPath $script:path -Raw
        foreach ($command in 'Invoke-NSPElevated', 'Install-NSPModule', 'Select-NSPADOrganizationalUnit', 'New-NSPADGroup', 'Set-NSPDryRun') { $text | Should -Match $command }
        $text | Should -Not -Match 'Verb RunAs' -Because 'elevation comes from NSP.Bootstrap'
        $text | Should -Match "groupName = 'Group-Travel-Croatia'"
    }

    It 'creates the group in the OU it is given' {
        & $script:path -OrganizationalUnit 'OU=Groups,DC=contoso,DC=example' 6>$null | Out-Null
        $global:TestCreated.Count | Should -Be 1
        $global:TestCreated[0].Name | Should -Be 'Group-Travel-Croatia'
        $global:TestCreated[0].Sam | Should -Be 'Group-Travel-Croatia'
        $global:TestCreated[0].Path | Should -Be 'OU=Groups,DC=contoso,DC=example'
        "$($global:TestCreated[0].Scope)" | Should -Be 'Global'
    }

    It 'lets the operator browse to an OU when none is given, and confirms first' {
        foreach ($answer in '1', '1', 'S', 'y') { $global:TestAnswers.Enqueue($answer) }   # Groups, Security, use it, yes
        & $script:path 6>$null | Out-Null
        $global:TestCreated.Count | Should -Be 1
        $global:TestCreated[0].Path | Should -Be 'OU=Security,OU=Groups,DC=contoso,DC=example'
    }

    It 'creates nothing when the operator cancels the browser or declines' {
        $global:TestAnswers.Enqueue('Q')
        & $script:path 6>$null | Out-Null
        foreach ($answer in 'S', 'n') { $global:TestAnswers.Enqueue($answer) }
        & $script:path 6>$null | Out-Null
        $global:TestCreated.Count | Should -Be 0
    }

    It 'does nothing when the group exists, or with -WhatIf' {
        $global:TestGroups = @('Group-Travel-Croatia')
        & $script:path -OrganizationalUnit 'OU=Groups,DC=contoso,DC=example' 6>$null | Out-Null
        $global:TestGroups = @()
        & $script:path -OrganizationalUnit 'OU=Groups,DC=contoso,DC=example' -WhatIf 6>$null | Out-Null
        $global:TestCreated.Count | Should -Be 0
    }

    It 'refuses an OU that does not exist' {
        & $script:path -OrganizationalUnit 'OU=Missing,DC=contoso,DC=example' 6>$null | Out-Null
        $global:TestCreated.Count | Should -Be 0
    }
}
