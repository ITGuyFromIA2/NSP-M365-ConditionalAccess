BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'NSP.M365.ConditionalAccess.psd1') -Force -ErrorAction Stop
    InModuleScope NSP.M365.ConditionalAccess { Import-NSPM365Graph }

    $script:restPolicy = @{
        id = 'p-1'; displayName = 'One'; state = 'enabled'
        conditions = @{ users = @{ includeUsers = @('All'); excludeUsers = @('u-1') }; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all') }
        grantControls = @{ operator = 'OR'; builtInControls = @('mfa') }
    }
    # What a cmdlet object looks like: PascalCase properties, an AdditionalProperties bag, and ToJsonString().
    function Get-CmdletObject {
        param([string]$Id, [string[]]$Exclude, [switch]$NoSerializer)
        $object = [pscustomobject]@{
            Id = $Id; DisplayName = 'One'; State = 'enabled'; AdditionalProperties = @{}
            Conditions = [pscustomobject]@{
                Users = [pscustomobject]@{ IncludeUsers = @('All'); ExcludeUsers = $Exclude; AdditionalProperties = @{} }
                Applications = [pscustomobject]@{ IncludeApplications = @('All') }
                ClientAppTypes = @('all')
            }
            GrantControls = [pscustomobject]@{ Operator = 'OR'; BuiltInControls = @('mfa') }
        }
        if (-not $NoSerializer) {
            $json = @{ id = $Id; displayName = 'One'; state = 'enabled'
                conditions = @{ users = @{ includeUsers = @('All'); excludeUsers = $Exclude }; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all') }
                grantControls = @{ operator = 'OR'; builtInControls = @('mfa') } } | ConvertTo-Json -Depth 10
            $object | Add-Member -MemberType ScriptMethod -Name ToJsonString -Value ([scriptblock]::Create("'$($json -replace "'", "''")'"))
        }
        $object
    }
}

AfterAll { Set-NSPGraphTransport -Name MgGraphRequest }

Describe 'Test-NSPConditionalAccessBackendParity' {
    BeforeEach {
        Mock Assert-NSPConditionalAccessSession { [pscustomobject]@{ TenantId = 't' } } -ModuleName NSP.M365.ConditionalAccess
        Set-NSPGraphTransport -Name Fake -Responder { @{ value = @($script:restPolicy) } }
    }

    It 'matches when both transports describe the same policy (via ToJsonString)' {
        Mock Get-MgIdentityConditionalAccessPolicy { Get-CmdletObject 'p-1' @('u-1') } -ModuleName NSP.M365.ConditionalAccess
        $row = @(Test-NSPConditionalAccessBackendParity)
        $row.Count | Should -Be 1
        $row[0].Match | Should -BeTrue
    }

    It 'matches through the camelCase fallback when there is no serializer' {
        Mock Get-MgIdentityConditionalAccessPolicy { Get-CmdletObject 'p-1' @('u-1') -NoSerializer } -ModuleName NSP.M365.ConditionalAccess
        (Test-NSPConditionalAccessBackendParity)[0].Match | Should -BeTrue
    }

    It 'reports the differing fields and one-sided policies' {
        Mock Get-MgIdentityConditionalAccessPolicy { Get-CmdletObject 'p-1' @('u-2'); Get-CmdletObject 'p-2' @() } -ModuleName NSP.M365.ConditionalAccess
        $rows = @(Test-NSPConditionalAccessBackendParity)
        ($rows | Where-Object Id -eq 'p-1').Differences | Should -Be @('users.excludeUsers')
        ($rows | Where-Object Id -eq 'p-2').Differences | Should -Be @('missing from REST')
    }
}
