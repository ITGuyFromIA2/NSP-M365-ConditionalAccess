# Writing a policy definition

One policy per file: `Policies/<Id>.psd1`. The file name must equal the Id. Run
`Get-NSPConditionalAccessDefinition | Test-NSPConditionalAccessDefinition` after any change.
No output means it passed.

```powershell
@{
    Id = 'NSP-BASE-MFA-01'            # NSP-{Part2}-{Part3}-NN, uppercase
    Name = 'Require MFA from non-trusted locations'   # display name becomes '<Id> <Name>'
    Version = 1                       # bump on any behavior change
    Description = 'What it does, in plain words.'
    Notes = 'Origin, known quirks, review notes.'     # optional
    LegacyNames = @('Old display name')   # optional: names existing tenants use for this policy (adoption matching, by name key)
    Option = 'Registration=TrustedLocations'   # optional: deployed only in tenants whose profile chooses this value
    DefaultState = 'reportOnly'       # reportOnly | disabled | enabled
    # RequireBreakGlassExclusion = $false   # only as a deliberate, reviewed exception

    Users = @{ IncludeUsers = @(); ExcludeUsers = @('{BreakGlass}')
               IncludeGroups = @(); ExcludeGroups = @(); IncludeRoles = @(); ExcludeRoles = @()
               IncludeGuestsOrExternalUsers = @(); ExcludeGuestsOrExternalUsers = @() }
    Applications = @{ Include = @('All'); Exclude = @(); UserActions = @() }  # Include XOR UserActions
    Platforms = @{ Include = @(); Exclude = @() }
    Locations = @{ Include = @(); Exclude = @() }
    ClientAppTypes = @()
    SignInRiskLevels = @()
    UserRiskLevels = @()
    AuthenticationFlows = @()          # deviceCodeFlow, authenticationTransfer

    Grant = @{ Operator = 'OR'; BuiltInControls = @('mfa') }   # or AuthenticationStrength = '{Strength:TapOnly}'
    Session = @{ SignInFrequency = @{ Value = 30; Type = 'days' }    # or @{ EveryTime = $true }
                PersistentBrowser = 'never' }                  # always | never
}
```

Omit anything you don't use. Every value is either a **reference**, resolved per tenant, or a
**Graph keyword or value** spelled exactly as Graph spells it.

| Field | References | Keywords / values |
|---|---|---|
| `Users.IncludeUsers` | `{BreakGlass}`, `{ServiceAccounts}` (the plan holds the policy while there are none) | `All`, `None`, `GuestsOrExternalUsers` |
| `Users.ExcludeUsers` | `{BreakGlass}`, `{ServiceAccounts}` | `GuestsOrExternalUsers` |
| `Users.Include/ExcludeGuestsOrExternalUsers` | — | `internalGuest`, `b2bCollaborationGuest`, `b2bCollaborationMember`, `b2bDirectConnectUser`, `otherExternalUser`, `serviceProvider` (GDAP partners). Sent as Graph's object for all external tenants. |
| `Users.Include/ExcludeGroups` | `{Group:<Slot>}`, `{TravelGroup:<Key>}`, `{TravelGroups:Active\|Enforced}` | — |
| `Users.Include/ExcludeRoles` | `{Role:<Name>}` (see `Get-NSPConditionalAccessRoleTable`) | — |
| `Applications.Include/Exclude` | `{App:<Service principal display name>}` | `All`, `None`, `Office365`, `MicrosoftAdminPortals` |
| `Applications.UserActions` | — | `urn:user:registersecurityinfo`, `urn:user:registerdevice` |
| `Platforms.Include/Exclude` | — | `all`, `android`, `iOS`, `windows`, `windowsPhone`, `macOS`, `linux` |
| `Locations.Include/Exclude` | `{Location:<Name>}`, `{Country:<ISO>}`, `{Country:Home}` | `All`, `AllTrusted` |
| `ClientAppTypes` | — | `all`, `browser`, `mobileAppsAndDesktopClients`, `exchangeActiveSync`, `easSupported`, `other` |
| `SignInRiskLevels` | — | `low`, `medium`, `high`, `hidden`, `none` |
| `UserRiskLevels` | — | the same values |
| `AuthenticationFlows` | — | `deviceCodeFlow`, `authenticationTransfer` (sent as one comma-separated string) |
| `Session.SignInFrequency` | — | `@{ Value = <n>; Type = 'hours' }` (or `'days'`), or only `@{ EveryTime = $true }` |
| `Session.PersistentBrowser` | — | `always`, `never` |
| `Grant.BuiltInControls` | — | `block` (alone), `mfa`, `compliantDevice`, `domainJoinedDevice`, `approvedApplication`, `compliantApplication`, `passwordChange` |
| `Grant.AuthenticationStrength` | `{Strength:<Name>}` (see `Get-NSPConditionalAccessStrengthCatalog`: built-in `Mfa`, `PasswordlessMfa`, `PhishingResistant`; custom `TapOnly`) | Not with `mfa` or `block`. `BuiltInControls` may then be empty. |

Group slots in use: `EnableMFA`, `RestrictExternal`, `MFACatchAll`, `ExternalRegistration`. A
slot binds to one or more object IDs in the tenant profile: the synced group, plus the
`_azure` companion if there is one.

`{BreakGlass}` must bind at least one account. `{ServiceAccounts}` holds accounts that must stay
excluded without being breakglass, such as the directory sync account. A profile may record it as
reviewed and empty (`Ids: []`), but a profile that lacks it entirely has not been reviewed and
stops resolution. Every shipped definition excludes both.

A reference that cannot be resolved for a tenant stops resolution with an error. It is never
dropped. The one deliberate exception is `{TravelGroups:...}`: it may resolve to nothing (a tenant
with no travel yet), in which case the field is left out. It must still have been computed by the
planner, or resolution throws.

## Name matching

`LegacyNames` compare by **name key**: lowercase, without leading `NSP -` or `Pre -`, without
parenthetical notes, and with `&` read as `and`. So `NSP - Admin - MFA Policy (Exempt Admin)`
matches the legacy name `Admin - MFA Policy`. Add an older NSP name when a client tenant shows one
the key does not cover (as with `Allow Access - ONLY USA` for `NSP-BASE-GEO-01`).

## Options and authentication strengths

A definition with `Option = '<Name>=<Value>'` is one of several alternatives. Only the one the
tenant profile chooses is planned (`Set-NSPConditionalAccessTenantOption`; the table and defaults
are in `Get-NSPConditionalAccessOption`). Today: `Registration` chooses between
`NSP-BASE-REG-01` (`TrustedLocations`, the default), `NSP-BASE-REG-02` (`TapOutsideTrusted`),
and `NSP-BASE-REG-03` (`TapEverywhere`); `AdminMfa` between `NSP-ADMIN-MFA-01` (`Mfa`) and
`NSP-ADMIN-MFA-02` (`PhishingResistant`). An option can also switch a policy on or off:
`ServiceAccountLocations=TrustedOnly` selects `NSP-SVC-LOC-01`, and `RiskPolicies=On` selects
`NSP-RISK-SIGNIN-01` and `NSP-RISK-USER-01`; their defaults (`Anywhere`, `Off`) select nothing. A definition can name several values, `Option = 'Registration=TrustedLocations,TapOutsideTrusted'`, and is selected by any of them (`NSP-BASE-REG-04`).

A built-in strength (`Mfa`, `PasswordlessMfa`, `PhishingResistant`) has the same ID in every
tenant and resolves to it directly, with nothing to bind. `{Strength:<Name>}` for a custom one binds
through the profile's
`AuthenticationStrengths`. The catalog defines its allowed combinations. The planner binds an
existing custom strength with exactly those combinations, or creates one. A definition new with
the module (no legacy file) starts its `Notes` with `New with the module`, which the parity
test reads.

## Travel references

Travel policies are not files. The planner generates them from the tenant profile's travel entries
(`Add-NSPConditionalAccessTravel`):
- `NSP-TRAVEL-<ISO>-01` for a country entry;
- `NSP-TRAVEL-TRIP-NN` for a trip;
- `NSP-TRAVEL-SESSION-01`, shared by all travelers.

Two references tie them in, and shipped definitions may use them:

- `{TravelGroup:<Key>}`: one entry's groups (the synced group plus its `_azure` companion).
- `{TravelGroups:Active}`: the groups of every current entry (the session policy uses this).
- `{TravelGroups:Enforced}`: only groups whose travel policy is owned and **On**.
  `NSP-BASE-GEO-01` excludes these, so a traveler's group joins the exclusion only once their travel
  policy is enforcing, and leaves it before that policy is deleted.

## Changing a definition

- Bump `Version` for any change in behavior. The ownership record notes the version it applied.
- The next plan shows owned policies as `UpdateInPlace`, with the field differences to review.
- Changing a live policy's content resets its soak time for promotion.
- Keep `DefaultState = 'reportOnly'`. Enforcement is a separate promotion plan.
- Parity with the legacy bodies is tested (`Tests\Parity.Tests.ps1`). An intentional change to a
  converted policy needs its legacy golden file and the map in `Tests\Fixtures\LegacyParity`
  reviewed, not just updated to pass.
