# The generated script that creates a group in Active Directory: run with stand-ins for the
# ActiveDirectory cmdlets and Read-Host, without elevating (NSP_NO_ELEVATE=1).
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'The generated script runs in its own scope; its stand-in AD cmdlets and their state must be global.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Stand-ins accept the real cmdlets'' parameters.')]
param()

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    $script:path = Join-Path $TestDrive 'New-GroupTravelCroatia.ps1'
    InModuleScope NSP.M365.ConditionalAccess -Parameters @{ Path = $script:path } {
        param($Path)
        Get-NSPConditionalAccessOnPremGroupScript -Name "Group-Travel-Croatia" | Set-Content -LiteralPath $Path -Encoding UTF8
    }
    $script:noElevate = $env:NSP_NO_ELEVATE
    $env:NSP_NO_ELEVATE = '1'

    function global:Get-ADDomain { [pscustomobject]@{ DistinguishedName = 'DC=contoso,DC=example' } }
    function global:Get-ADOrganizationalUnit {
        param($SearchBase, $SearchScope, $Filter, $Identity)
        if ($Identity) { if ($Identity -notin $global:TestOus) { throw "No OU $Identity" }; return [pscustomobject]@{ DistinguishedName = $Identity } }
        @($global:TestOus | Where-Object { $_ -match "^OU=[^,]+,$([regex]::Escape($SearchBase))$" } | ForEach-Object { [pscustomobject]@{ Name = ($_ -replace '^OU=([^,]+),.*$', '$1'); DistinguishedName = $_ } })
    }
    function global:Get-ADGroup { param($Filter) @($global:TestGroups | Where-Object { $Filter -match [regex]::Escape("'$_'") } | ForEach-Object { [pscustomobject]@{ DistinguishedName = "CN=$_,DC=contoso,DC=example" } }) }
    function global:New-ADGroup { param($Name, $SamAccountName, $GroupScope, $GroupCategory, $Path, $Description) $global:TestCreated.Add([pscustomobject]@{ Name = $Name; Sam = $SamAccountName; Path = $Path; Scope = $GroupScope }) }
    function global:Read-Host { param($Prompt) if ($global:TestAnswers.Count) { $global:TestAnswers.Dequeue() } else { '' } }
}

AfterAll {
    $env:NSP_NO_ELEVATE = $script:noElevate
    foreach ($name in 'Get-ADDomain', 'Get-ADOrganizationalUnit', 'Get-ADGroup', 'New-ADGroup', 'Read-Host') { Remove-Item "function:global:$name" -ErrorAction SilentlyContinue }
    Remove-Variable TestOus, TestGroups, TestCreated, TestAnswers -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Generated on-premises group script' {
    BeforeEach {
        $global:TestOus = @('OU=Groups,DC=contoso,DC=example', 'OU=Security,OU=Groups,DC=contoso,DC=example', 'OU=Users,DC=contoso,DC=example')
        $global:TestGroups = @()
        $global:TestCreated = [System.Collections.Generic.List[object]]::new()
        $global:TestAnswers = [System.Collections.Generic.Queue[string]]::new()
    }

    It 'parses, and carries its own elevation and OU browser' {
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($script:path, [ref]$null, [ref]$errors) | Out-Null
        $errors | Should -BeNullOrEmpty
        $text = Get-Content -LiteralPath $script:path -Raw
        $text | Should -Match '-Verb RunAs'
        $text | Should -Match 'NSP_NO_ELEVATE'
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
