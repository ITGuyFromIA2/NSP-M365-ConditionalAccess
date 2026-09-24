BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop

    function Get-TestDefinition {
        param([hashtable]$Override = @{}, [string[]]$Remove = @())
        $definition = @{
            Id = 'NSP-TEST-MFA-01'
            Name = 'Test policy'
            Version = 1
            DefaultState = 'reportOnly'
            Users = @{ IncludeGroups = @('{Group:EnableMFA}'); ExcludeUsers = @('{BreakGlass}') }
            Applications = @{ Include = @('All') }
            Grant = @{ Operator = 'OR'; BuiltInControls = @('mfa') }
        }
        foreach ($key in $Override.Keys) { $definition[$key] = $Override[$key] }
        foreach ($key in $Remove) { $definition.Remove($key) }
        $definition
    }

    function Get-Rule {
        param([hashtable]$Definition)
        @(Test-NSPConditionalAccessDefinition -Definition $Definition | Where-Object Severity -eq 'Error' | Select-Object -ExpandProperty Rule)
    }
}

Describe 'Shipped definitions' {
    It 'all load and have no errors' {
        $definitions = @(Get-NSPConditionalAccessDefinition)
        $definitions.Count | Should -BeGreaterThan 0
        $errors = @($definitions | Test-NSPConditionalAccessDefinition | Where-Object Severity -eq 'Error')
        $errors | ForEach-Object { "$($_.Id) [$($_.Rule)] $($_.Message)" } | Should -BeNullOrEmpty
    }

    It 'warn only where a legacy quirk is deliberately kept' {
        $warnings = @(Get-NSPConditionalAccessDefinition | Test-NSPConditionalAccessDefinition | Where-Object Severity -eq 'Warning')
        @($warnings | Select-Object -ExpandProperty Id | Sort-Object) | Should -Be @('NSP-INTUNE-ENROLL-02', 'NSP-INTUNE-MFA-01')
        foreach ($id in $warnings.Id) {
            (Get-NSPConditionalAccessDefinition -Id $id)['Notes'] | Should -Match 'redundant' -Because "$id must document the quirk it keeps"
        }
    }

    It 'returns the requested Id only' {
        @(Get-NSPConditionalAccessDefinition -Id 'NSP-BASE-MFA-01').Count | Should -Be 1
    }
}

Describe 'Test-NSPConditionalAccessDefinition' {
    It 'passes a minimal valid definition' {
        Get-Rule (Get-TestDefinition) | Should -BeNullOrEmpty
    }

    It 'requires the breakglass exclusion by default' {
        Get-Rule (Get-TestDefinition -Override @{ Users = @{ IncludeGroups = @('{Group:EnableMFA}') } }) | Should -Contain 'BreakGlass'
    }

    It 'allows omitting breakglass only when explicitly opted out' {
        $definition = Get-TestDefinition -Override @{ Users = @{ IncludeGroups = @('{Group:EnableMFA}') }; RequireBreakGlassExclusion = $false }
        Get-Rule $definition | Should -Not -Contain 'BreakGlass'
    }

    It 'rejects an unknown top-level or section key' {
        Get-Rule (Get-TestDefinition -Override @{ Userz = @{} }) | Should -Contain 'UnknownKey'
        Get-Rule (Get-TestDefinition -Override @{ Applications = @{ Include = @('All'); Includ = @('x') } }) | Should -Contain 'UnknownKey'
    }

    It 'rejects a malformed Id' -ForEach @('NSP-TEST-01', 'nsp-test-mfa-01', 'NSP-TEST-MFA-1', 'XYZ-TEST-MFA-01') {
        Get-Rule (Get-TestDefinition -Override @{ Id = $_ }) | Should -Contain 'IdFormat'
    }

    It 'rejects a file name that does not match the Id' {
        Get-Rule (Get-TestDefinition -Override @{ SourcePath = 'C:\x\Other-Name.psd1' }) | Should -Contain 'FileName'
    }

    It 'rejects a reference in a field that cannot hold it' {
        Get-Rule (Get-TestDefinition -Override @{ Users = @{ IncludeUsers = @('{Group:EnableMFA}'); ExcludeUsers = @('{BreakGlass}') } }) | Should -Contain 'ReferencePlacement'
    }

    It 'rejects a bare name that is neither a reference nor a keyword' {
        Get-Rule (Get-TestDefinition -Override @{ Applications = @{ Include = @('Microsoft Intune') } }) | Should -Contain 'Reference'
    }

    It 'rejects a named reference without a name, and a named breakglass' {
        Get-Rule (Get-TestDefinition -Override @{ Users = @{ IncludeGroups = @('{Group}'); ExcludeUsers = @('{BreakGlass}') } }) | Should -Contain 'ReferenceFormat'
        Get-Rule (Get-TestDefinition -Override @{ Users = @{ IncludeGroups = @('{Group:A}'); ExcludeUsers = @('{BreakGlass:x}') } }) | Should -Contain 'ReferenceFormat'
    }

    It 'requires exact Graph values for closed sets' {
        Get-Rule (Get-TestDefinition -Override @{ Grant = @{ Operator = 'OR'; BuiltInControls = @('Block') } }) | Should -Contain 'GrantControls'
        Get-Rule (Get-TestDefinition -Override @{ Platforms = @{ Include = @('Android') } }) | Should -Contain 'Value'
        Get-Rule (Get-TestDefinition -Override @{ Grant = @{ Operator = 'or'; BuiltInControls = @('mfa') } }) | Should -Contain 'GrantOperator'
    }

    It 'rejects block combined with another control' {
        Get-Rule (Get-TestDefinition -Override @{ Grant = @{ Operator = 'OR'; BuiltInControls = @('block', 'mfa') } }) | Should -Contain 'GrantControls'
    }

    It 'rejects applications mixed with user actions, and a policy with neither' {
        Get-Rule (Get-TestDefinition -Override @{ Applications = @{ Include = @('All'); UserActions = @('urn:user:registersecurityinfo') } }) | Should -Contain 'ApplicationTarget'
        Get-Rule (Get-TestDefinition -Override @{ Applications = @{} }) | Should -Contain 'ApplicationTarget'
    }

    It 'requires a user target, and a grant or session control' {
        Get-Rule (Get-TestDefinition -Override @{ Users = @{ ExcludeUsers = @('{BreakGlass}') } }) | Should -Contain 'UserTarget'
        Get-Rule (Get-TestDefinition -Remove 'Grant') | Should -Contain 'Control'
    }

    It 'validates the sign-in frequency' {
        Get-Rule (Get-TestDefinition -Override @{ Session = @{ SignInFrequency = @{ Value = 0; Type = 'days' } } }) | Should -Contain 'SignInFrequency'
        Get-Rule (Get-TestDefinition -Override @{ Session = @{ SignInFrequency = @{ Value = 1; Type = 'Days' } } }) | Should -Contain 'SignInFrequency'
    }

    It 'reports duplicate Ids across piped definitions' {
        $rules = @(Get-TestDefinition), @(Get-TestDefinition) | ForEach-Object { $_ } |
            Test-NSPConditionalAccessDefinition | Select-Object -ExpandProperty Rule
        $rules | Should -Contain 'DuplicateId'
    }
}
