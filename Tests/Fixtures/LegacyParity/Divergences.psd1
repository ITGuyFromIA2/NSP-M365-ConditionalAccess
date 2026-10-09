@{
    # Deliberate departures from the legacy wizard, per converted definition. Tests\Parity.Tests.ps1
    # applies each Set (a dotted path in the legacy body -> its new value) before comparing, so the
    # rest of the body must still match exactly.
    'NSP-BASE-REG-01' = @{
        Since = '2026-10-09'
        Reason = 'Block instead of MFA: an adversary-in-the-middle session has already passed MFA and could register the attacker''s own method from anywhere.'
        Set = @{ 'grantControls.builtInControls' = @('block') }
    }
}
