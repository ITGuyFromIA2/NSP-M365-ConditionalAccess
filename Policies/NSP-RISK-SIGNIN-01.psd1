@{
    Id = 'NSP-RISK-SIGNIN-01'
    Name = 'Require MFA for a risky sign-in'
    Version = 1
    Description = 'A sign-in Entra ID Protection rates medium or high risk must complete MFA, every time.'
    Notes = 'New with the module (2026-10-09), from the common baselines. Needs Entra ID P2; used in tenants with RiskPolicies = On, which the preflight checks against the licenses.'
    LegacyNames = @('Require multifactor authentication for risky sign-ins')
    Option = 'RiskPolicies=On'
    DefaultState = 'reportOnly'

    Users = @{
        IncludeUsers = @('All')
        ExcludeUsers = @('{BreakGlass}', '{ServiceAccounts}')
    }
    Applications = @{
        Include = @('All')
    }
    SignInRiskLevels = @('high', 'medium')

    Grant = @{
        Operator = 'OR'
        BuiltInControls = @('mfa')
    }
    Session = @{
        SignInFrequency = @{ EveryTime = $true }
    }
}
