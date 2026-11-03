# Where local state goes when no -ConfigRoot is given: never into an installed module's folder.

BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    $script:savedRoot = $env:NSP_CONDITIONALACCESS_ROOT
    $script:savedLocal = $env:LOCALAPPDATA

    function Get-StateRoot {
        param([string]$ModuleRoot)
        InModuleScope NSP.M365.ConditionalAccess -Parameters @{ moduleRoot = $ModuleRoot } {
            param($moduleRoot)
            $saved = $script:ModuleRoot
            try { $script:ModuleRoot = $moduleRoot; Get-NSPConditionalAccessStateRoot } finally { $script:ModuleRoot = $saved }
        }
    }
}

AfterAll {
    $env:NSP_CONDITIONALACCESS_ROOT = $script:savedRoot
    $env:LOCALAPPDATA = $script:savedLocal
}

Describe 'Default state root' {
    BeforeEach {
        $env:NSP_CONDITIONALACCESS_ROOT = $null
        $env:LOCALAPPDATA = Join-Path $TestDrive 'LocalAppData'
        $script:installed = Join-Path $TestDrive 'Modules\NSP.M365.ConditionalAccess\0.1.0'
        $script:checkout = Join-Path $TestDrive 'NSP-M365-ConditionalAccess'
        New-Item -ItemType Directory -Path $script:installed, (Join-Path $script:checkout '.git') -Force | Out-Null
    }

    It 'uses LOCALAPPDATA for an installed copy' {
        Get-StateRoot -ModuleRoot $script:installed | Should -Be (Join-Path $env:LOCALAPPDATA 'NSP\ConditionalAccess')
    }

    It 'keeps state in a Git checkout' {
        Get-StateRoot -ModuleRoot $script:checkout | Should -Be $script:checkout
    }

    It 'prefers NSP_CONDITIONALACCESS_ROOT over both' {
        $env:NSP_CONDITIONALACCESS_ROOT = Join-Path $TestDrive 'Override'
        Get-StateRoot -ModuleRoot $script:checkout | Should -Be $env:NSP_CONDITIONALACCESS_ROOT
        Get-StateRoot -ModuleRoot $script:installed | Should -Be $env:NSP_CONDITIONALACCESS_ROOT
    }

    It 'lets -ConfigRoot win' {
        $env:NSP_CONDITIONALACCESS_ROOT = Join-Path $TestDrive 'Override'
        $explicit = Join-Path $TestDrive 'Explicit'
        InModuleScope NSP.M365.ConditionalAccess -Parameters @{ explicit = $explicit } {
            param($explicit)
            Get-NSPConditionalAccessLocalPath -Kind Plans -ConfigRoot $explicit
        } | Should -Be (Join-Path $explicit '.nsp-conditionalaccess\plans')
    }
}
