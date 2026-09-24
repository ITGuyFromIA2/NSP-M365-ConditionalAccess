BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    $script:manifestPath = Join-Path $script:repoRoot 'NSP.M365.ConditionalAccess.psd1'
    Import-Module $script:manifestPath -Force -ErrorAction Stop
}

AfterAll {
    Remove-Module NSP.M365.ConditionalAccess -Force -ErrorAction SilentlyContinue
}

Describe 'Module manifest' {
    It 'is a valid manifest for NSP.M365.ConditionalAccess' {
        $manifest = Test-ModuleManifest -Path $script:manifestPath -ErrorAction Stop
        $manifest.Name | Should -Be 'NSP.M365.ConditionalAccess'
        $manifest.PowerShellVersion | Should -Be ([version]'5.1')
    }

    It 'exports exactly the Public folder functions' {
        $publicPath = Join-Path $script:repoRoot 'Public'
        $expected = @(if (Test-Path -LiteralPath $publicPath) {
                Get-ChildItem -LiteralPath $publicPath -Filter '*.ps1' | Select-Object -ExpandProperty BaseName
            })
        $declared = @((Import-PowerShellDataFile -Path $script:manifestPath).FunctionsToExport)
        $exported = @(Get-Command -Module NSP.M365.ConditionalAccess | Select-Object -ExpandProperty Name)

        @(Compare-Object $expected $declared).Count | Should -Be 0 -Because 'FunctionsToExport must list every Public\*.ps1 file'
        @(Compare-Object $expected $exported).Count | Should -Be 0 -Because 'only Public functions may be exported'
    }

    It 'gives every exported function a synopsis and an example' {
        foreach ($command in Get-Command -Module NSP.M365.ConditionalAccess) {
            $help = Get-Help $command.Name -Full
            $help.Synopsis | Should -Not -BeNullOrEmpty -Because "$($command.Name) needs .SYNOPSIS"
            @($help.Examples.Example).Count | Should -BeGreaterThan 0 -Because "$($command.Name) needs .EXAMPLE"
        }
    }

    It 'never abbreviates Conditional Access as CA in function names' {
        # NSP-CAManager (on-prem Certification Authority) owns the *-CA* noun space.
        $sources = Get-ChildItem -LiteralPath $script:repoRoot -Recurse -Filter '*.ps1' |
            Where-Object { $_.FullName -notmatch '\\(Legacy|Tests|tools)\\' }
        foreach ($file in $sources) {
            $file.BaseName | Should -Not -Match '-(NSP)?CA[A-Z]' -Because "$($file.Name) must spell out ConditionalAccess"
        }
    }
}

Describe 'Get-NSPConditionalAccessGraphScopes' {
    It 'returns the single scope list, with policy write access' {
        $scopes = InModuleScope NSP.M365.ConditionalAccess { Get-NSPConditionalAccessGraphScopes }
        $scopes | Should -Contain 'Policy.ReadWrite.ConditionalAccess'
        $scopes | Should -Contain 'Policy.Read.All'
        $scopes | Should -Contain 'Group.ReadWrite.All'
        @($scopes | Select-Object -Unique).Count | Should -Be @($scopes).Count
    }
}
