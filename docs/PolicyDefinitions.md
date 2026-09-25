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
    LegacyNames = @('Old display name')   # optional: names existing tenants use for this policy (adoption matching)
    DefaultState = 'reportOnly'       # reportOnly | disabled | enabled
    # RequireBreakGlassExclusion = $false   # only as a deliberate, reviewed exception

    Users = @{ IncludeUsers = @(); ExcludeUsers = @('{BreakGlass}')
               IncludeGroups = @(); ExcludeGroups = @(); IncludeRoles = @(); ExcludeRoles = @() }
    Applications = @{ Include = @('All'); Exclude = @(); UserActions = @() }  # Include XOR UserActions
    Platforms = @{ Include = @(); Exclude = @() }
    Locations = @{ Include = @(); Exclude = @() }
    ClientAppTypes = @()
    SignInRiskLevels = @()

    Grant = @{ Operator = 'OR'; BuiltInControls = @('mfa') }
    Session = @{ SignInFrequency = @{ Value = 30; Type = 'days' } }
}
```

Omit anything you don't use. Every value is either a **reference**, resolved per tenant, or a
**Graph keyword or value** spelled exactly as Graph spells it.

| Field | References | Keywords / values |
|---|---|---|
| `Users.IncludeUsers` | `{BreakGlass}` | `All`, `None`, `GuestsOrExternalUsers` |
| `Users.ExcludeUsers` | `{BreakGlass}`, `{ServiceAccounts}` | `GuestsOrExternalUsers` |
| `Users.Include/ExcludeGroups` | `{Group:<Slot>}` | — |
| `Users.Include/ExcludeRoles` | `{Role:<Name>}` (see `Get-NSPConditionalAccessRoleTable`) | — |
| `Applications.Include/Exclude` | `{App:<Service principal display name>}` | `All`, `None`, `Office365`, `MicrosoftAdminPortals` |
| `Applications.UserActions` | — | `urn:user:registersecurityinfo`, `urn:user:registerdevice` |
| `Platforms.Include/Exclude` | — | `all`, `android`, `iOS`, `windows`, `windowsPhone`, `macOS`, `linux` |
| `Locations.Include/Exclude` | `{Location:<Name>}`, `{Country:<ISO>}`, `{Country:Home}` | `All`, `AllTrusted` |
| `ClientAppTypes` | — | `all`, `browser`, `mobileAppsAndDesktopClients`, `exchangeActiveSync`, `easSupported`, `other` |
| `SignInRiskLevels` | — | `low`, `medium`, `high`, `hidden`, `none` |
| `Grant.BuiltInControls` | — | `block` (alone), `mfa`, `compliantDevice`, `domainJoinedDevice`, `approvedApplication`, `compliantApplication`, `passwordChange` |

Group slots in use: `EnableMFA`, `RestrictExternal`, `MFACatchAll`, `ExternalRegistration`. A
slot binds to one or more object IDs in the tenant profile: the synced group, plus the
`_azure` companion if there is one.

`{BreakGlass}` must bind at least one account. `{ServiceAccounts}` holds accounts that must stay
excluded without being breakglass, such as the directory sync account. A profile may record it as
reviewed and empty (`Ids: []`), but a profile that lacks it entirely has not been reviewed and
stops resolution. Every shipped definition excludes both.

A reference that cannot be resolved for a tenant stops resolution with an error. It is never
dropped.
