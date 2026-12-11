# Feather Inventory

Version **0.23.0** tracks Volatile Dynamite and Volatile Fire Bottle quantities
in the character ammunition ledger. Pair it with Weapons **0.29.0** and Shops
**0.6.1**.

Version **0.22.0** adds scoped startup item definition installation for trusted
gameplay resources, with Stables configured by default.

Version **0.21.0** adds atomic character stack exchanges with durable receipts
for BCC Craft. Pair this release with Weapons **0.28.1** and Shops **0.6.1**.
See the [0.20.0 release notes](docs/release-0.20.0.md) for basket checkout
and utility integration.

The existing type-separated Regular-arrow recovery remains available.
Regular-arrow support defaults on: funded shot debits create arrow allowances
atomically; native recovery consumes them once within180seconds/50metres and the
same routing bucket. Arrow and Tomahawk allowances cannot fund each other.
Existing schema, item names and historical receipts are retained. Loaded arrows
use the character ledger, capped at40; recovery does not issue an owned bow.
Keep the feature enabled while using this saved pool. An explicit replicated
`setr feather_regular_arrows 0` disables it; no enable line is required.

Default-on regular Tomahawk quantities (with the matching Weapons update)
use the existing stack ammunition item and ledger,
with capacity three. The per-player localized Ammunition footer remains available
even when Inventory is empty. Paid throw debits create bounded shared recovery
allowances in the same transaction; native collection consumes them once without
transferring serialized item metadata. No schema migration or historical item
conversion is required. Quantity equipment snapshots also support death sealing
and orderly restart cleanup. Keep the mode enabled while quantities are loaded.

Boxed shop offers use the immutable Shops order's `pack_size` (default 1 for
historical orders). Inventory atomically delivers `quantity * pack_size` existing
items and stages the unchanged whole-order Economy payment. Package size and
delivered quantity are bounded to 100 items and included in new bundle receipt
validation; historical single-item receipt fingerprints remain unchanged. This
requires the matching Shops package-order upgrade. No ammunition is loaded into
a character's carried pool by purchasing loose rounds.

## Automated development checks

Pull requests and pushes to main run the full Lua regression runner and runtime
syntax checks, Python collection/equipment tests, UI contract tests, lint/build,
and install archive verification. Tests use Lupa 2.8 (Lua 5.4), Node 22 and pnpm
9.15.0. Pull requests and main pushes never publish. Use GitHub's **Publish release**
page to publish the version already merged into main. The release workflow checks
that the tag matches both version files, verifies main ancestry, reruns the full
checks and attaches the installer ZIP/checksum to that release. Tag pushes alone
do not publish. Existing assets are never overwritten. These checks need no
running game server and do not replace native in-game acceptance.
See [the release process](docs/release-process.md) for developer instructions.

Current version: **0.16.0**. Adds native melee equipment and opt-in bounded Tomahawk quantity recovery. Deploy with Feather Shops **0.4.1** and Feather Weapons **0.24.0**. Native character
ammunition is enabled by default; development commands remain disabled.
Existing saddlebag storage, Stables reviver policy and per-container Access
integration remain available.

## Weapons startup integration

Version 0.12.0 pairs with Weapons 0.19.0 for normal native equipment operations
with DevMode disabled. Trusted runtime startup initializes eligible fresh
characters with a revision-zero, zero-ammunition ledger and an initialization
receipt in one transaction. Existing balances are preserved. Existing weapon,
ammunition, equipment or operation history requiring migration is refused rather
than converted automatically. Ordinary read-only snapshots never initialize data.

Live checks confirmed Jane/John loadout, ammunition and wear preservation, plus a
fresh character's automatic first login and reconnect with zero balances. Deploy
the paired resource updates together; broader migration/scale/clean-install
acceptance remains separate. Diagnostic and fault-injection tools remain gated.

## Access-backed storage delegation (alpha)

Config.Access.NativeDelegation=true enables the native adapter; existing containers
remain on legacy shares until console cutover. Start feather-access with its exact
Inventory provider/trust config and Admin service-policy grants. InventoryAccessStatus
reports schema/provider readiness and pending cutovers. Access is optional at startup;
native delegated operations fail closed during outage, while ownership/public/
temporary paths retain their rules. Keep DevMode=true for this alpha.

InventoryAccessMigrate <containerUUID> <validUntilEpochMilliseconds> imports up to
100 existing character shares as independent read/insert/remove grants. Choose
expiry explicitly; legacy shares were indefinite. It retains legacy rows and switches
one authority only after reconciliation. Retry interrupted preparation with identical
terms; writers freeze while preparing. InventoryAccessRollback <containerUUID>
restores the unchanged legacy authority only if ownership/archive/native grants have
not changed. General rollback after new native changes is refused. An edited legacy
archive after rollback needs separate reconciliation, not silent import rewriting.

Inventory.GrantInventoryCapability(source, inventoryId, request) accepts exact Access
grant terms; server supplies target/epoch/actor. RevokeInventoryCapability(source,
request) accepts grantId, expectedRevision, requestId and reasonCode.
ListInventoryCapabilities(source, inventoryId, limit?, cursor?) is owner/admin scoped.
Native capabilities are inventory.read, inventory.insert and inventory.remove;
manage remains owner/admin. Old GrantInventoryAccess/RevokeInventoryAccess/
ListInventoryAccess reject native containers. Existing container UUIDs are target
identities; changed owners advance the delegation epoch and invalidate old grants.

Native checks prepare outside SQL and validate again through Inventory transaction
guards. Access serializes normal grant writes against guarded native mutations.
Consumer stop while holding that fence requires Access restart; AccessStatus exposes
inventoryFenceHeld/inventoryFenceStopped. No cross-domain SQL in Inventory's transaction.
Membership facts remain point-in-time reads, not a distributed domain transaction.

The sibling feather-inventory-access-tests provides solo InventoryAccessSmokeTest,
InventoryAccessMigrationTest, InventoryAccessOutageTest and InventoryAccessRestartTest.
Optional InventoryAccessUiTest/UiRevoke/UiRestore use a distinct fixture container
for actual item movement checks. Full deployment/acceptance and implementation
decisions live in feather-framework-docs/feather-access/ACCESS_INVENTORY_ACCEPTANCE.md.

Feather Inventory gives each character a weight- and slot-based inventory presented as an immersive ledger. It also supports persistent hotbar bindings, custom storage, ground drops, usable items, item condition, access sharing, unique item instances, and safe server-side transactions.

This page starts with server setup. The [API reference](#api-reference) is for resource developers.

The opt-in [shared-ammo and native equipment alpha](docs/native-weapons-alpha.md)
adds coordinated Weapons integration; it is disabled by default and is not a
general production cutover or automatic legacy ammo migration.

The 0.6.0 alpha checkpoint adds native wear/repair/attachment/evidence transaction
support and guard hardening. See [checkpoint scope and deployment](docs/PR_PREPARATION_0.6.0.md)
for checks, dependencies, exact files and known limits. Existing development mode
remains enabled by default for testing; native ammo mode remains disabled.

## Server owner setup

### Requirements

- A RedM server using a current Cfx.re artifact
- MariaDB/MySQL with `feather-mysql`
- `feather-core`
- `feather-notify` for client notifications
- `feather-settings` if players should control hotbar visibility and opacity

Download a packaged release from [GitHub Releases](https://github.com/FeatherFramework/feather-inventory/releases). It already contains the built inventory interface; server owners do not need Node.js, pnpm, or Vite.

### Installation

1. Stop the server and back up its database.
2. Extract the release into the resources directory. Keep the folder name `feather-inventory`.
3. Install the required resources listed above.
4. Add the resources to `server.cfg` in this order:

   ```cfg
   ensure feather-mysql
   ensure feather-core
   ensure feather-notify
   ensure feather-settings
   ensure feather-inventory
   ```

   `feather-settings` is optional. Without it, Inventory still works, but players cannot change their hotbar presentation settings.

5. Review `feather-inventory/config.lua` before starting the server.
6. Start the server and check the server console for Lua or SQL errors.

The manifest loads `ui/index.html`. Releases contain the compiled interface directly in `ui/`.

### Building and testing from source

UI source, item images and build configuration live in `web/`. The generated `ui/` directory is ignored by Git and contains only the latest local production build. A source checkout requires a build before running Inventory.

Use Node.js 22 and pnpm 9.15.0:

```sh
cd web
pnpm install --frozen-lockfile
pnpm check
cd ..
python scripts/package_release.py
python scripts/verify_release.py .artifacts/feather-inventory.zip
```

After each UI change, run `pnpm build` from `web/`. It replaces `ui/` with the current compiled files. For in-game testing, replace the deployed resource's entire `ui/` directory with this local `ui/`; merging can leave old bundles behind. Keep `fxmanifest.lua` pointing at `ui/index.html` and refresh/restart `feather-inventory` before testing.

Pull requests and pushes to `main` validate and package without publishing. Publishing a GitHub release runs the tagged checks and attaches `feather-inventory.zip` plus its SHA-256 checksum to that release. The archive contains runtime Lua, configuration, translations, database SQL, documentation/license and built `ui/` files directly at its root; it excludes `web/`, build dependencies, standalone tests and saved diagnostic reports. Guarded developer diagnostic handlers remain in runtime Lua. Versions in `web/package.json` and `fxmanifest.lua` must match. Existing version-tag naming is retained.

Inventory updates default to `Config.UpdateBatchSize = 100`; no convars are required. Set `Config.MutationTiming = true` in `config.lua` and restart Inventory to enable diagnostic timings. Leave it false for normal operation.

### Database setup and upgrades

For a new Feather installation, use the current schema supplied by `feather-recipe`. Inventory also creates the compatible columns and tables it owns when it starts.

The current Character contract uses UUIDs. Numeric legacy character IDs are rejected. Feather UUIDs are stored as `CHAR(36)` for compatibility with MariaDB versions that do not provide a native UUID type.

For an existing development database, rebuilding from the current recipe is recommended. If you must retain it:

1. Stop the server and make a verified backup.
2. Apply `database/character_uuid_cutover.sql` for the Character UUID conversion.
3. Apply `database/inventory_uuid_char36.sql` only when converting an existing native `inventory.uuid` column without the full Character cutover.
4. Perform a full server restart.
5. Verify the upgrade using the [framework test checklist](https://github.com/DavFount/feather-framework-docs/blob/main/feather-inventory/FEATHER-INVENTORY-TEST-CHECKLIST.md).

Never run migration or lifecycle tests against a database containing property you cannot afford to lose.

### Configuration

All common settings are in `config.lua`. The defaults are playable, but review every section before opening the server to players.

| Setting | What it controls | Production guidance |
|---|---|---|
| `Config.DevMode` | Development and item-spawn test commands | Defaults to `false`. Ordinary native Weapons gameplay does not require development mode or per-character enrollment. Enable only for explicitly requested guarded diagnostics. |
| `Config.Debug` | Extra access and ground-resolution logging | Leave `false`; enable temporarily while diagnosing |
| `Config.hotkey` | Opens the player's inventory | Default: `I` |
| `Config.maxItemSlots` | Default number of compartments | Default: `40`; custom inventories may override it |
| `Config.maxWeight` | Default carrying limit in pounds | Default: `125`; item weights are whole pounds |
| `Config.Hotbar` | Quick-slot behavior | Default chord: `Shift+1` through `Shift+6` |
| `Config.Dropped` | Ground grouping, draw distance, pickup, and cleanup | Keep `LoadDistance` above `PromptViewDistance` |
| `Config.Condition` | Condition key, maximum, and display labels | Gameplay resources decide when condition changes |
| `Config.Access` | Give, robbery, and temporary-access distances | Keep distances small enough to require nearby interaction |

`Config.Hotbar.Visibility` may be `Temporary`, `Always`, or `UserDefined`. In `UserDefined` mode, players choose through `feather-settings`. Players drag usable items onto hotbar slots while the ledger is open and right-click a slot to clear it. The server verifies ownership again on every use.

Ground piles are temporary world state. With `Config.Dropped.ClearOnStart = true`, items left on the ground are destroyed through the audited mutation API whenever Inventory starts. Player and custom inventories persist; ground piles do not.

### Production checklist

- For ordinary production Inventory, set `Config.DevMode = false`. The current native Weapons alpha instead requires developer gates and explicit enrollment; do not treat this checklist as approval to enable it for all players.
- Confirm dependencies and Inventory start without errors.
- Confirm a player can open the ledger, move and use an item, and reconnect without losing it.
- Confirm the inventory key and hotbar chord do not conflict with other resources.
- Confirm the database backup and restore process works.
- Run the release smoke and integrity checks in staging before an upgrade.

## Move recovery and health

Ordinary item moves use durable outcome receipts and queued provenance delivery.
Inventory checks uncertain outcomes automatically without replaying gameplay
writes. Players should wait when a transfer is pending rather than repeat it.
Server owners can run `InvMoveHealth` in the server console: healthy means no
action is needed, waiting means recovery is in progress, and attention or
unavailable reports should be retained for support.

Completed Inventory outcome/delivery records are eligible for automatic cleanup
after at least 30 days, in bounded batches. Pending moves, unacknowledged
deliveries, active reservations and required Weapons deduplication/provenance
remain protected. Recovery tables and compatible columns initialize on startup;
the database account needs the normal schema creation/alter permissions. Do not
clear receipt tables or diagnostic reports to bypass an unresolved operation.

Deploy matching Inventory and Weapons changes together using the prepared
shutdown procedure in the Weapons guide. Mixing the old observer with the new
outbox producer can create duplicate provenance during a later upgrade. The
current native host remains scoped alpha software; ordinary Inventory storage
and the native Weapons enrollment gates are separate concerns.

Player labels and messages follow the language selected through feather-settings
and Core's account-locale contract. Missing resource translations fall back to
English. No resource-wide `Config.locale` selection is required.

## Features

### Hotbar

The inventory hotbar provides persistent per-character quick-slot bindings and
uses `Shift+1` through `Shift+6` by default so it does not collide with RedM's
built-in plain-number weapon wheel. Stackable items bind by definition and
continue to work as individual instances are consumed/replenished; unique items
bind to their exact instance.

```lua
Config.Hotbar = {
    Enabled = true,
    Visibility = 'UserDefined', -- Temporary | Always | UserDefined
    DefaultVisibility = 'Temporary',
    DefaultOpacity = 90,        -- 50..100 until the player saves a preference
    TemporaryDuration = 4000,
    Modifier = 'SHIFT',
    Slots = 6,
}
```

`Enabled=false` disables assignment, input, rendering, and server use requests.
`Temporary` and `Always` are forced operator policies. `UserDefined` exposes a
Temporary/Always choice through `feather-settings`; the presentation preference
is stored locally by Inventory and survives resource/game restarts. Existing
bindings/preferences are preserved while the feature or player choice is
disabled.

When Settings is available, visibility uses Feather Menu's compact arrow
selector and opacity uses a 50â€“100 percent slider. Slot borders and available
item icons remain fully opaque while the parchment and labels follow the preference. Both apply immediately and
persist in Inventory-owned client KVPs.

While the ledger is open, drag a usable item from the player's book directly
onto a hotbar slot to assign or replace it. Right-click a hotbar slot to clear
its binding. Every use re-resolves current ownership on the server; the client
never supplies the item instance to use.

1. **Player inventory**: Provides players with an inventory
2. **Secondary/Custom inventory**: Developers can utilize the API provided by the script to register custom inventories for various entities within the game. This feature allows for expanded gameplay possibilities, such as creating unique loot systems or interactive objects.
3. **Ground inventory**: A global ground inventory for when players drop items
4. **Usable Items**: The inventory system supports registering usable items, such as consumables or items that trigger specific actions when used.
5. **Custom Inventory API**: Developers can easily register custom inventories for different entities within the game, expanding the functionality of the script to cater to specific gameplay scenarios.
6. **Trusted grant API**: Server resources can list item definitions and atomically grant validated catalog items to an inventory.
7. **Item instances & versioned metadata**: Definitions are `stack` or `unique`; each owned row carries a versioned JSON metadata document with compare-and-set.
8. **Transactions**: Multi-item mutations commit atomically or not at all, with real `SELECT ... FOR UPDATE` row locking â€” concurrent callers queue rather than racing.
9. **Movement guards & post-commit events**: Other resources can veto a move before it happens and observe every mutation after it commits.
10. **Persisted equipment slots**: A generic `character Ã— slot â†’ instance` store that survives a reconnect or a restart, with no idea what a weapon is.
11. **Canonical character UUID support**: Character ownership, access grants, equipment, and transactional issuance preserve Contract 1 UUIDs end to end.

# API Reference

Hosted documentation: [featherframework.net/api/Inventory](https://featherframework.net/api/Inventory) â€” note that it may lag behind this file, which is written against the current source.

```lua
-- server
local Inventory = exports['feather-inventory'].initiate()
-- client
local Inventory = exports['feather-inventory'].initiate()
```

The server export exposes:

| Key | What it covers |
|---|---|
| `Inventory` | Containers, capacity, open/close, access control |
| `Items` | Definitions, grants, removal, use, drop, condition |
| `Categories` | Ledger category tabs |
| `Instances` | Item identity, `stack`/`unique` mode, versioned metadata |
| `Transaction` / `MutateItem` / `CreateInstance` | Atomic, row-locked multi-item mutations |
| `DestroyInstances` / `UseItemAction` | Exact audited destruction and declarative atomic use |
| `Guards` | Veto a move or destroy before it happens |
| `Equipment` | Persisted `character Ã— slot â†’ instance` |
| `Diagnostics` | Transaction counters and read-only integrity scans |

Provider functions are also aliased at the **top level**: `GetCapabilities`,
`GetItemForCharacter`, `GetEquippedForCharacter`,
`SetEquippedForCharacter`, and `GetCharacterInventory`.

### Supported server surface index

This is the supported `initiate()` contract. Functions present on the Lua
tables but omitted hereâ€”`Internal*`, `RegisterInternalUseGuard`, locked-snapshot
guard helpers, and `Emit*`â€”are resource-private implementation details.

| Surface | Supported methods |
|---|---|
| Top level | `Transaction`, `MutateItem`, `CreateInstance`, `DestroyInstances`, `UseItemAction`, `GetCapabilities`, `GetItemForCharacter`, `GetEquippedForCharacter`, `SetEquippedForCharacter`, `GetCharacterInventory` |
| `Inventory` | `RegisterForeignKey`, `RegisterInventory`, `GetInventory`, `GetCustomInventory`, `GetCharacterInventory`, `GetInventoryItems`, `InventoryCanHold`, `InventoryCanHoldById`, `EvaluateSlotMove`, `OpenInventory`, `CloseInventory`, `CanAccessInventory`, `IsInventoryAccessibleBySrc`, `GetInventoryOwner`, `GetInventoryOwnerResult`, `GetInventoryOwnerAndVisibility`, `GrantInventoryAccess`, `RevokeInventoryAccess`, `ListInventoryAccess`, `HasInventoryAccessGrant`, `SetInventoryPublic`, `GrantTemporaryAccess`, `RevokeTemporaryAccess`, `HasTemporaryAccess`, `GetContainerLifecycle`, `DeleteContainerIfEmpty`, `RecoverContainerContents` |
| `Items` | `GetDefinitions`, `ItemExists`, `GetItem`, `GetItemCount`, `InventoryHasItems`, `GrantItem`, `AddItem`, `RemoveItemByName`, `RemoveItemById`, `DropItemsOnGround`, `RegisterUsableItem`, `RegisterUsableAction`, `UseItem`, `GetCondition`, `SetCondition`, `AdjustCondition` |
| `Instances` | `GetCapabilities`, `GetInstance`, `GetItemForCharacter`, `FindInstances`, `IsUniqueDefinition`, `SetInstanceMode`, `SetDefinitionArchived`, `GetDefinitionMigrationPreflight`, `MigrateDefinitionInstances`, `ReadMetadata`, `WriteMetadata`, `MergeMetadata` |
| `Equipment` | `GetEquippedForCharacter`, `SetEquippedForCharacter`, `ClearEquippedInstance`, `IsInstanceEquipped` |
| `Guards` | `RegisterMoveGuard`, `UnregisterMoveGuard`, `RegisterDestroyGuard`, `UnregisterDestroyGuard`, `CanMoveInstance`, `CanDestroyInstance` |
| `Diagnostics` | `GetTransactionMetrics`, `RunIntegrityDiagnostics` |
| `Categories` | `GetCategories` |

Direct Cfx exports are `initiate`, `GetCharacterInventory`,
`RemoveCharacterInventoryInstance`, and `GrantCharacterItem`. The latter three
are trusted server-only UUID Character adapters documented below.

The client export exposes only `Action`.

## Result shapes

**Every export returns a result envelope.** There is one convention, not two.

```lua
{ ok = true,  value = <result>, correlationId = <id?> }
{ ok = false, error = { code = 'stable_code', message = '...', details = {} }, correlationId = <id?> }
```

The API contract version is `4`. Read it from `GetCapabilities().value.contractVersion` and refuse to start against anything lower â€” a key-existence check cannot detect a changed return shape.

`code` is stable and machine-readable; `message` is developer-facing English. Player-facing text is resolved separately from `translations/` via the matching `err_<code>` key.

> Test envelopes with `Result.IsOk(result)` or `result.ok == true`, never `if result then` â€” a failure envelope is itself a truthy table, so a bare truthiness test treats every error as success.

Stable codes: `invalid_input`, `not_found`, `denied`, `conflict`, `unsupported`, `limit_exceeded`, `dependency_missing`, `internal`.

---

## `Inventory` â€” containers, capacity, access

### Registration

Two calls, in this order. `RegisterForeignKey` runs once per resource at startup and adds a `<tablename>_id` column to `inventory`; `RegisterInventory` runs once per entity and hands you back the UUID to store on your own row.

**Signatures**

```lua
Inventory.Inventory.RegisterForeignKey(tableName, foreignKeyType, primaryKeyName) -> Result
Inventory.Inventory.RegisterInventory(tableName, id, displayName?, ignoreItemLimits?, maxWeight?, restrictedItems?, ownerCharacterId?, isPublic?, maxSlots?) -> Result<{ uuid, id }>
```

**Example**

```lua
local Inventory = exports['feather-inventory'].initiate()

AddEventHandler('onResourceStart', function(resource)
  if resource ~= GetCurrentResourceName() then return end
  -- `wagons` is your table; `id` is its primary key.
  Inventory.Inventory.RegisterForeignKey('wagons', 'BIGINT UNSIGNED', 'id')
end)

-- Later, when a wagon is spawned or first opened:
local registered = Inventory.Inventory.RegisterInventory(
  'wagons',            -- tableName, must match the foreign key you registered
  wagon.id,            -- id, the row in your table
  'Wagon Bed',         -- displayName, shown on the ledger page
  false,               -- ignoreItemLimits
  400.0,               -- maxWeight in pounds (nil = Config.maxWeight, 0 = unlimited)
  { 'consumable_moonshine' }, -- restrictedItems, blacklisted by name
  wagon.ownerCharacterId,     -- ownerCharacterId, may grant/revoke access
  false,               -- isPublic
  60                   -- maxSlots (nil = Config.maxItemSlots)
)

if not registered.ok then
  print(registered.error.code, registered.error.message)
  return
end

MySQL.update.await('UPDATE wagons SET inventory_uuid = ? WHERE id = ?',
  { registered.value.uuid, wagon.id })
```

`RegisterInventory` returns `Ok({ uuid, id })` â€” the **UUID** is what you store and pass to most `Items` functions; the numeric **id** is what the `Instances`, `Transaction` and access functions take. Positional multi-returns became named tables in contract 2; `GetInventory` and `GetCustomInventory` used to return their fields in different orders.

Notes that catch people out:

- `maxWeight` â€” `nil` uses `Config.maxWeight`; **`0` means no weight limit** (ground piles register this way, since a heap on the floor has nothing doing the carrying). Slot and per-item quantity limits still apply at `0`.
- `maxSlots` â€” `nil` uses `Config.maxItemSlots`. Capacity is per-inventory and the ledger grid scrolls, so it is not bounded by what fits on one visible page.
- `ownerCharacterId` / `isPublic` / `maxSlots` / `maxWeight` are written **only when explicitly passed**. Omitting one on a re-register never resets a stored setting â€” so calling `RegisterInventory('wagons', id)` on every spawn is safe.

Before deleting an entity that owns a container, its resource can inspect and
close the Inventory side safely:

**Lifecycle signatures**

```lua
Inventory.Inventory.GetContainerLifecycle(inventoryId) -> Result
Inventory.Inventory.DeleteContainerIfEmpty(inventoryId, expectedLocation, reason) -> Result
Inventory.Inventory.RecoverContainerContents(inventoryId, targetInventoryId, expectedLocation, reason) -> Result
```

**Lifecycle example**

```lua
local state = Inventory.Inventory.GetContainerLifecycle(inventoryId)
if state.ok and state.value.itemCount == 0 then
  local deleted = Inventory.Inventory.DeleteContainerIfEmpty(
    inventoryId, 'wagons', 'wagon permanently deleted')
end
```

Deletion locks the container and its item rows, rechecks the owner domain, and
fails with `conflict` if anything remains. Character and Ground containers are
protected from this consumer API. Deleting the owning wagon/property row before
this succeeds is a consumer bug: its foreign-key cascade is cleanup machinery,
not permission to destroy player property.

To retain property while deleting its owner, recover and delete atomically:

```lua
local recovered = Inventory.Inventory.RecoverContainerContents(
  wagonInventoryId, characterInventoryId, 'wagons', 'wagon permanently deleted')
```

Every instance is locked, guard-checked, capacity-checked, moved to the named
recovery inventory, and announced through normal post-commit movement facts.
The source container is deleted in that same transaction only if no unlisted or
concurrently-added item remains. The consumer may delete its owning entity only
after this call succeeds.
- `tableName` and `primaryKeyName` must be valid SQL identifiers; they are concatenated into DDL and are rejected otherwise.

### Reads

**Signatures**

```lua
Inventory.Inventory.GetInventory(inventoryUuidOrId) -> Result<Inventory>
Inventory.Inventory.GetCustomInventory(tableName, ownerId) -> Result<Inventory>
Inventory.Inventory.GetCharacterInventory(characterUuid) -> Result<Inventory>
Inventory.Inventory.GetInventoryItems(inventoryId) -> Result<Item[]>

exports['feather-inventory']:GetCharacterInventory(characterUuid) -> Result<Inventory>
exports['feather-inventory']:RemoveCharacterInventoryInstance(characterUuid, instanceId, reason?) -> Result
exports['feather-inventory']:GrantCharacterItem(characterUuid, itemName, quantity, reason?) -> Result
```

**Example**

```lua
-- By UUID or by raw id -- GetInventoryById handles both.
local found = Inventory.Inventory.GetInventory(uuid)
if found.ok then
  print(found.value.id, found.value.maxWeight, found.value.ignoreItemLimit, found.value.name)
end

-- Custom inventory, resolved through your own foreign key column.
local wagonInv = Inventory.Inventory.GetCustomInventory('wagons', wagon.id)
-- wagonInv.value = { id, uuid, maxWeight, ignoreItemLimit }

-- Everything in a container, as rows the ledger renders.
local contents = Inventory.Inventory.GetInventoryItems(id)
for _, item in ipairs(contents.value) do
  print(item.name, item.slot_index, item.metadata and item.metadata.condition)
end
```

Consumer resources can resolve a UUID Character's own container without
querying Inventory's tables directly:

```lua
local characterInventory = exports['feather-inventory']:GetCharacterInventory(characterId)
if characterInventory.ok then
  print(characterInventory.value.id, characterInventory.value.maxWeight)
end
```

Trusted server resources that need to remove a selected instance can use the
locked, ownership-scoped path below. It rejects stale/moved instance IDs and
runs every registered destroy guard before committing:

```lua
local removed = exports['feather-inventory']:RemoveCharacterInventoryInstance(
  characterId, instanceId, 'admin_remove')
```

Stackable catalog items can be granted atomically to an online or offline
UUID Character. Unique definitions are rejected and must use their owner:

```lua
local granted = exports['feather-inventory']:GrantCharacterItem(
  characterId, 'ammo_revolver_regular', 24, 'admin_ammo_grant')
```

### Capacity

**Signatures**

```lua
Inventory.Inventory.InventoryCanHold(items, playerSourceOrInventoryUuid) -> Result<Acceptance>
Inventory.Inventory.InventoryCanHoldById(items, inventoryId) -> Result<Acceptance>
Inventory.Inventory.EvaluateInventoryAcceptance(inventoryId, maxWeight, ignoreItemLimit, items) -> Result<Acceptance>
Inventory.Inventory.EvaluateSlotMove(fromInventoryId, fromSlot, toInventoryId, toSlot) -> Result<Acceptance>
```

**Example**

```lua
local items = { { item = 'consumable_apple', quantity = 5 }, { item = 'matches', quantity = 10 } }

-- Player source or inventory UUID:
local check = Inventory.Inventory.InventoryCanHold(items, source)
if not check.ok then
  return  -- the evaluation itself failed
end
if check.value.accepted == false then
  print(check.value.code, check.value.message)  --> 'weight_limit', 'Max Weight Exceeded.'
  return
end

-- Raw inventory.id:
local check = Inventory.Inventory.InventoryCanHoldById(items, inventoryId)

-- Already resolved the inventory and its limits yourself:
local check = Inventory.Inventory.EvaluateInventoryAcceptance(
  inventoryId, maxWeight, ignoreItemLimit, items)

-- Would this drag-and-drop fit, in both directions?
local move = Inventory.Inventory.EvaluateSlotMove(fromInventoryId, 3, toInventoryId, 7)
```

All four return `Ok({ accepted = boolean, code = string?, message = string })`.

> **A refusal is a success.** "This inventory cannot hold that" is a question that was answered, so it comes back as `ok = true` with `accepted = false`. `ok = false` means the evaluation itself failed â€” a missing inventory, a database error. Keeping them apart is the point: a dead connection and a full backpack must not take the same branch.

`EvaluateInventoryAcceptance` is the single definition of "can this inventory accept N of these" â€” quantity cap, slot capacity accounting for stacking, weight, and blacklist. The two `InventoryCanHold*` functions are thin wrappers over it that differ only in how they resolve the inventory.

- `InventoryCanHold` takes a **player source or inventory UUID**; `InventoryCanHoldById` takes a **raw `inventory.id`**. Passing a raw id to the former is misread as a source â€” use the `ById` variant for ids.
- `EvaluateSlotMove` uses net-delta math (`current âˆ’ leaving + arriving`) on **both** inventories, so a swap at the weight limit trading equal weights is correctly allowed, and a swap whose *return leg* would overload the source is correctly rejected.

### Open / close

**Signatures**

```lua
Inventory.Inventory.OpenInventory(source, otherInventoryUuid?, target?) -> Result
Inventory.Inventory.CloseInventory(source) -> Result
```

**Example**

```lua
-- Open the player's own book:
Inventory.Inventory.OpenInventory(source)

-- Open it paired with a container, by UUID:
Inventory.Inventory.OpenInventory(source, wagonUuid, 'storage')

Inventory.Inventory.CloseInventory(source)
```

`OpenInventory`/`CloseInventory` are the client-facing pair â€” they trigger the ledger UI. `InternalOpenInventory(src, otherInventoryId)` returns the item payload directly without touching the UI, and `InternalCloseInventory(src)` releases the open-inventory lock (called for you on disconnect).

### Access control

**Signatures**

```lua
Inventory.Inventory.CanAccessInventory(source, inventoryId, action, context?) -> Result
Inventory.Inventory.GrantInventoryAccess(source, inventoryId, characterUuid) -> Result
Inventory.Inventory.RevokeInventoryAccess(source, inventoryId, characterUuid) -> Result
Inventory.Inventory.SetInventoryPublic(source, inventoryId, isPublic) -> Result
Inventory.Inventory.ListInventoryAccess(source, inventoryId) -> Result
Inventory.Inventory.HasInventoryAccessGrant(characterUuid, inventoryId) -> Result<boolean>
Inventory.Inventory.GrantTemporaryAccess(source, inventoryId, ttlSeconds?) -> Result
Inventory.Inventory.RevokeTemporaryAccess(source, inventoryId) -> Result
Inventory.Inventory.HasTemporaryAccess(source, inventoryId) -> Result<boolean>
```

**Example**

```lua
local modes = Inventory.Inventory.AccessModes  -- READ | INSERT | REMOVE | MANAGE

local decision = Inventory.Inventory.CanAccessInventory(source, inventoryId, modes.REMOVE, {
  reason = 'weapons_reload',
  correlationId = correlationId,
})
if decision.ok ~= true then
  print(decision.error.code, decision.error.message)  --> 'denied', 'You are too far away.'
  return
end
```

Sharing a container with another character:

```lua
-- `source` must own the inventory (or be an admin) for these to succeed.
Inventory.Inventory.GrantInventoryAccess(source, inventoryId, partnerCharacterId)
Inventory.Inventory.RevokeInventoryAccess(source, inventoryId, partnerCharacterId)
Inventory.Inventory.SetInventoryPublic(source, inventoryId, true)

for _, grant in ipairs(Inventory.Inventory.ListInventoryAccess(source, inventoryId) or {}) do
  print(grant.character_id)
end

-- Direct queries, no `src` involved:
local ownerCharacterId          = Inventory.Inventory.GetInventoryOwner(inventoryId)
local ownerCharacterId, isPublic = Inventory.Inventory.GetInventoryOwnerAndVisibility(inventoryId)
local hasGrant = Inventory.Inventory.HasInventoryAccessGrant(characterId, inventoryId)
```

Short-lived access, for a world interaction that should not outlive the moment:

```lua
Inventory.Inventory.GrantTemporaryAccess(source, inventoryId, 30)  -- seconds
Inventory.Inventory.HasTemporaryAccess(source, inventoryId)        --> boolean
Inventory.Inventory.RevokeTemporaryAccess(source, inventoryId)
```

`IsInventoryAccessibleBySrc(src, inventoryId)` is the blunt boolean underneath all of it â€” prefer `CanAccessInventory`, which asks the real question.

Only `MANAGE` currently resolves differently: it is owner/admin only and is never granted by proximity or public visibility. A ground pile is readable and lootable by anyone near it, and manageable by nobody â€” modelling that honestly beats inventing four permission bits that all resolve identically.

Access is re-checked on every call rather than cached, so a mutation arriving late cannot ride an authorization that was true a minute ago.

---

## `Items` â€” grants, removal, use, condition

Throughout this table, `inventoryId` follows the framework's dual convention: **numeric = player source**, **string = inventory UUID**.

### Definitions and counts

**Signatures**

```lua
Inventory.Items.GetDefinitions() -> Result<Definition[]>
Inventory.Items.ItemExists(itemName) -> Result<boolean>
Inventory.Items.GetItem(instanceId) -> Result<Item>
Inventory.Items.GetItemCount(itemName, playerSourceOrInventoryUuid) -> Result<number>
Inventory.Items.InventoryHasItems(items, playerSourceOrInventoryUuid) -> Result<boolean>
```

**Example**

```lua
local defs = Inventory.Items.GetDefinitions()
for _, def in ipairs(defs.value) do
  -- Skip unique definitions in a generic grant browser -- they carry
  -- per-instance state and GrantItem refuses them (unique_requires_issuer).
  if def.instance_mode ~= 'unique' then
    print(def.name, def.display_name, def.weight, def.max_stack_size, def.category)
  end
end

Inventory.Items.ItemExists('consumable_apple')          --> Ok(boolean)
Inventory.Items.GetItem(instanceId)                     --> Ok(row) | Err(not_found)
Inventory.Items.GetItemCount('consumable_apple', source)--> Ok(number)

Inventory.Items.InventoryHasItems({
  { name = 'wood', quantity = 4 },
  { name = 'nails', quantity = 12 },
}, source)                                              --> Ok(boolean)
```

> **Predicates return `Ok(boolean)`.** `Result.IsOk()` is true for a successful `false`, so read `.value` â€” and fail closed when `ok` is false. A failure envelope is itself truthy, so testing the envelope rather than its value grants access on a database error.

> `InventoryHasItems` takes `name`, while the capacity functions take `item`. They are different shapes; worth double-checking when you copy a table between them.

### Granting

`GrantItem` is the **trusted** path â€” admin tools, rewards, scripted payouts. It validates quantity, catalog membership, slot capacity, weight, per-item quantity cap and the blacklist atomically, and returns stable codes.

**Signatures**

```lua
Inventory.Items.GrantItem(itemName, quantity, playerSourceOrInventoryUuid) -> Result
Inventory.Items.AddItem(itemName, quantity, metadata?, playerSourceOrInventoryUuid) -> Result
Inventory.Instances.GetDefinitionMigrationPreflight(sourceDefinitionId, targetDefinitionId) -> Result
Inventory.Instances.SetDefinitionArchived(definitionId, archived, reason?) -> Result
Inventory.Instances.MigrateDefinitionInstances(sourceDefinitionId, targetDefinitionId, reason) -> Result
```

> **`GrantItem` refuses `unique` definitions** with `unique_requires_issuer`. It creates rows through a batched `INSERT` with no metadata, so granting a weapon this way would produce an instance with an empty document â€” present and equippable, with nothing for its owning resource to read. Unique items are issued by whichever resource models them, which creates the instance and its complete document in one transaction. Filter them out of any generic grant UI using `instance_mode` from `GetDefinitions`.

**Example**

```lua
local result = Inventory.Items.GrantItem('consumable_apple', 10, source)
if not result.ok then
  -- 'invalid_item' | 'invalid_quantity' | 'invalid_inventory' | 'inventory_full'
  -- 'weight_limit' | 'item_restricted' | 'database_error' | 'unique_requires_issuer'
  print(result.error.code, result.error.message)
  return
end

print(result.value.displayName, result.value.quantity)
for _, instanceId in ipairs(result.value.instanceIds) do
  -- Real inventory_items ids, so you can immediately attach metadata.
  Inventory.Instances.MergeMetadata(instanceId, { source = 'daily_reward' })
end
```

`AddItem` is the older compatibility path. It accepts initial metadata and now
delegates to the same row-locked transaction used by newer grants, so capacity,
placement, creation, and post-commit facts are atomic. Success reports
`granted`/`requested` plus the created instance ids; failure grants nothing.

```lua
local result = Inventory.Items.AddItem('consumable_apple', 10, { picked = true }, source)

if not result.ok then
  print(result.error.code, result.error.message)
end
```

Definitions may be retired without deleting player property:

```lua
local archived = Inventory.Instances.SetDefinitionArchived(definitionId, true,
  'Replaced by the revised medical item catalog')

local migrated = Inventory.Instances.MigrateDefinitionInstances(
  oldDefinitionId, replacementDefinitionId, 'Catalog replacement')
```

Use `GetDefinitionMigrationPreflight(oldDefinitionId, replacementDefinitionId)`
for advisory counts and compatibility before presenting confirmation; the
committing call repeats authoritative validation under locks.

Archived definitions disappear from the grant catalog and every transactional
creation path rejects them. Existing instances remain readable, movable,
usable, and removable. Passing `false` restores the definition. Changing a
definition between `stack` and `unique` is rejected while any owned instances
exist; that change requires an explicit migration.

`MigrateDefinitionInstances` preserves every owned instance id, inventory,
slot, and metadata document while atomically reassigning it and archiving the
source. It rejects incompatible weight, quantity-limit, stack-size, or
instance-mode semantics and revalidates affected stacks before commit.

Stackable units share a compartment only when their decoded metadata documents
are semantically equal. JSON key order does not matter, but different quality,
condition, stolen state, batch, label, or spoilage data prevents joining. The
unit receives a separate compartment instead; Inventory never chooses one
unit's metadata as representative for a heterogeneous stack.

### Removing and dropping

**Signatures**

```lua
Inventory.Items.RemoveItemByName(itemName, quantity, playerSourceOrInventoryUuid?) -> Result
Inventory.Items.RemoveItemById(instanceId) -> Result
Inventory.Items.DropItemsOnGround(inventoryId, items, x, y, z, context?) -> Result
```

**Example**

```lua
-- Any n units of a definition, no particular order.
local removed = Inventory.Items.RemoveItemByName('wood', 4, source)
if removed.ok then
  print(removed.value.removed, table.concat(removed.value.instanceIds, ','))
end

-- One specific instance.
local gone = Inventory.Items.RemoveItemById(instanceId)

-- Onto the ground, joining a nearby pile if one is within Config.Dropped.GroupingRadius.
local dropped = Inventory.Items.DropItemsOnGround(inventoryId, { { id = instanceId } }, x, y, z)
```

Both removal helpers run inside the row-locked transaction pipeline, consult
the **destroy guards**, and refuse with `code = 'denied'` if any guard vetoes.
`RemoveItemByName` is all-or-nothing: a partial removal because one unit was
vetoed would be worse than refusing the request. Ground dropping is movement,
so it consults move guards and preserves the item instances.

### Usable items

**Signatures**

```lua
Inventory.Items.RegisterUsableItem(itemName, callback, ownerResource?) -> Result
Inventory.Items.RegisterUsableAction(itemName, action, afterCommit?, ownerResource?) -> Result
Inventory.Items.UseItem(instanceId, source, context?) -> Result
```

**Example**

```lua
-- Register once at startup:
Inventory.Items.RegisterUsableItem('consumable_apple', function(item, src, refresh)
  Feather.Character.AdjustHunger(src, 10)
  local removed = Inventory.Items.RemoveItemById(item.id)
  if not removed.ok then return removed end
  refresh()  -- repaints the ledger if that player already has it open
  return { ok = true }
end)

-- Called for you when a player uses the item from the ledger; also callable directly.
Inventory.Items.UseItem(instanceId, source)
```

For inventory-owned effects, prefer the atomic data-only contract:

```lua
Inventory.Items.RegisterUsableAction('consumable_apple', {
  consume = true,
}, function(committed, item, src, refresh)
  TriggerEvent('my-health:apple-eaten', src)
  refresh()
end)
```

An action uses either `consume = true` or `metadata = { ... }` (whole-document
replacement), never both. Ownership, live access, revision, guards, mutation,
and audit events share one transaction. The optional callback is explicitly
post-commit; if it fails, the error reports `mutationCommitted = true` because
arbitrary gameplay effects cannot roll back a committed database mutation.

Only one usable callback may run for a given instance at a time. While it is
running, Inventory's internal guards prevent that instance from being moved or
destroyed by another operation. Callback errors become an `internal` failure, and a callback may
return a failed Result to propagate a domain rejection. Legacy callbacks that
return nothing retain their successful behavior. Consumers that consume or
mutate the item should use Inventory's transactional APIs inside the callback;
arbitrary cross-resource gameplay callbacks are not held inside a database
transaction.

The callback receives the joined item row, the player source, and a `refresh`
callback. The owning resource may replace its own registration; another
resource receives a conflict and cannot take it over. `UseItem` re-derives
ownership from the item's own `inventory_id` â€” a client cannot use an item it
does not hold.

### Metadata

Per-instance metadata lives on `Instances` â€” see [that section](#instances--item-identity-and-versioned-metadata). There is no `Items.SetMetadata`; it was a passthrough that discarded the envelope and the correlation id.

**Signature**

```lua
Inventory.Instances.MergeMetadata(instanceId, patch, correlationId?) -> Result
```

**Example**

```lua
Inventory.Instances.MergeMetadata(instanceId, { ammo = 5, chambered = true })
```

### Condition / durability

A generic per-instance `0..Config.Condition.Max` wear value stored in the metadata document. This resource owns the **convention** â€” key, range, clamping, display â€” and none of the **policy**: when an item wears and by how much belongs to whichever resource models that behaviour.

**Signatures**

```lua
Inventory.Items.GetCondition(instanceId) -> Result<number|nil>
Inventory.Items.SetCondition(instanceId, value) -> Result
Inventory.Items.AdjustCondition(instanceId, delta) -> Result
```

**Example**

```lua
local condition = Inventory.Items.GetCondition(instanceId)  --> Ok(number|nil)

-- Absolute, clamped into range:
Inventory.Items.SetCondition(instanceId, 80)

-- Relative -- the common case. An instance with no condition recorded is treated as full,
-- so you can wear an item that was never explicitly initialised.
local worn = Inventory.Items.AdjustCondition(instanceId, -5)
if not worn.ok then
  print(worn.error.code)  --> 'condition_not_supported' on a stackable definition
else
  print(worn.value.condition, worn.value.revision)
end
```

> `SetCondition` **refuses stackable definitions**. New joins are metadata-safe,
> but changing one row already inside a multi-unit compartment would make that
> existing stack heterogeneous unless the mutation also split it. Set
> `instance_mode = 'unique'` on definitions carrying independently mutable state.

---

## `Instances` â€” item identity and versioned metadata

`instanceId` is the `inventory_items` row id. It is **preserved across movement** â€” rows are updated, never deleted and recreated â€” so a transferred item keeps its identity, its metadata and its revision.

### Reading

**Signatures**

```lua
Inventory.Instances.GetInstance(instanceId) -> Result<Instance>
Inventory.Instances.GetItemForCharacter(characterUuid, instanceId) -> Result<Instance>
Inventory.Instances.FindInstances(inventoryId, definitionName?) -> Result<Instance[]>
```

**Example**

```lua
local result = Inventory.Instances.GetInstance(instanceId)
if result.ok then
  local it = result.value
  print(it.id, it.inventoryId, it.slot)
  print(it.revision)
  print(it.metadata.ammo)
  print(it.definition.name, it.definition.weight, it.definition.instanceMode)
end

-- Ownership-asserting read: NOT_FOUND if that character does not actually hold it.
local mine = Inventory.Instances.GetItemForCharacter(characterId, instanceId)

-- Every instance of a definition inside ONE inventory. Scoped deliberately --
-- a global search would leak inventories the caller cannot access.
local rounds = Inventory.Instances.FindInstances(inventoryId, 'ammo_revolver')
if rounds.ok then print(#rounds.value) end
```

**One revision, and it covers movement.** `revision` is `row_revision`, and it moves for *any* change to the row â€” a metadata write, a move to another inventory, a slot change. That is what compare-and-set compares: a caller that read ammunition and had it moved to someone else's inventory before writing must conflict rather than consume it from its new owner. A separate document-only counter used to sit beside it; it was removed, because nothing asked the narrower question and two counters made every new compare-and-set a guess about which one to pass.

### Stack vs unique

**Signatures**

```lua
Inventory.Instances.IsUniqueDefinition(definitionId) -> boolean
Inventory.Instances.SetInstanceMode(definitionId, mode) -> Result
```

**Example**

```lua
Inventory.Instances.IsUniqueDefinition(definitionId)          --> boolean
Inventory.Instances.SetInstanceMode(definitionId, 'unique')   --> Result
```

A `unique` definition never joins an existing compartment. Transactional
creation and movement enforce that rule alongside metadata compatibility.
Changing mode is rejected while owned instances exist, because silently
reinterpreting existing stacks would change their identity semantics.

### Metadata document

**Signatures**

```lua
Inventory.Instances.ReadMetadata(instanceId) -> Result<{ document, revision }>
Inventory.Instances.WriteMetadata(instanceId, document, expectedRevision?, correlationId?) -> Result
Inventory.Instances.MergeMetadata(instanceId, patch, correlationId?) -> Result
```

**Example**

```lua
local current = Inventory.Instances.ReadMetadata(instanceId)
-- current.value = { document = { ... }, revision = 4 }
-- An instance with no document reads as an empty table, never nil.

-- Compare-and-set: only lands if the revision still matches.
local written = Inventory.Instances.WriteMetadata(instanceId, { ammo = 5 }, current.value.revision)
if not written.ok and written.error.code == 'conflict' then
  print(written.error.details.expected, written.error.details.actual)
end

-- Read-modify-write of a subset of keys, retrying once on conflict. nil removes a key.
Inventory.Instances.MergeMetadata(instanceId, { chambered = true, jammed = nil }, correlationId)
```

- `WriteMetadata` **replaces** the whole document; `MergeMetadata` patches it. Omitting `expectedRevision` on `WriteMetadata` is deliberate last-writer-wins for callers that genuinely do not care.
- Metadata writes are transactional. A row sharing a compartment with other units may only be written to the same semantic document as its peers; independently mutable state belongs on a `unique` definition.
- Documents are capped at **4096 bytes** (`limit_exceeded`, with `details.size` and `details.limit`).
- A row whose JSON will not parse warns and reads as an empty document rather than stranding the instance.

### Capabilities

**Signatures**

```lua
Inventory.GetCapabilities() -> Result<Capabilities>
Inventory.Instances.GetCapabilities() -> Result<Capabilities>
```

**Example**

```lua
local caps = Inventory.GetCapabilities()   -- also Inventory.Instances.GetCapabilities()
if not caps.ok or (tonumber(caps.value.contractVersion) or 0) < 2 then
  error('feather-inventory contract 2 or newer is required')
end
if not caps.value.features.rowLocking then
  error('feather-inventory is too old: this resource needs row locking')
end
```

Check `contractVersion` **before** registering anything against the API. It is a plain integer, deliberately separate from the human-readable semver `version` â€” a consumer compares it numerically, and `tonumber('2.0.0')` is `nil`. A key-existence check cannot detect a changed return shape, so this is the gate that turns a version mismatch into a clear startup failure rather than a silently misread result. Current flags include `instanceMode`, `metadataDocument`, `instanceRevision`, `instanceReadModel`, `resultEnvelope`, `transactions`, `movementGuards`, `postCommitEvents`, `accessModes`, `metadataSizeLimit`, `transactionMetrics`, `rowLocking`, `equippedState`, `atomicCreation`, `definitionMigration`, `auditedDestruction`, `atomicUseActions`, and `integrityDiagnostics`.

---

## `Transaction` â€” atomic, row-locked multi-item mutations

Everything inside the body either commits together or not at all. Rows read with `GetItemForUpdate` are **locked** for the rest of the transaction, so a concurrent caller queues rather than racing you.

**Signature**

```lua
Inventory.Transaction(context, transactionBody) -> Result
```

**Example**

```lua
local result = Inventory.Transaction({
  actorSource = source,
  actorCharacterId = characterId,
  reason = 'weapon_reload',
  correlationId = correlationId,
  idempotencyKey = ('reload:%s:%s'):format(instanceId, requestId),
  resource = GetCurrentResourceName(),
}, function(tx)
  local locked = tx:GetItemForUpdate(weaponInstanceId)
  if not locked.ok then return locked end
  local weapon = locked.value

  local needed = 6 - (weapon.metadata.ammo or 0)
  if needed < 1 then
    return Result.Err(Result.Codes.INVALID_INPUT, 'Already loaded.')
  end

  local consumed = tx:RemoveQuantity(weapon.inventoryId, ammoDefinitionId, needed)
  if not consumed.ok then return consumed end

  local written = tx:SetMetadata(weapon.id, { ammo = 6 }, weapon.revision)
  if not written.ok then return written end

  return { loaded = needed, revision = written.value.revision }
end)

if result.ok then
  print(result.value.loaded)
else
  print(result.error.code, result.error.message)
end
```

Returning a **failure envelope** from the body is a deliberate rejection: everything rolls back and your reason is preserved. Raising an error rolls back too and comes back as `internal`.

`context` improves auditability and **never grants authority**. When it names an `actorSource`, every mutating operation on the handle asserts that actor's *live* access to the inventory it touches â€” per operation, not once per transaction, because a transaction can touch several inventories and access to one is not access to another. A context with no `actorSource` is a trusted server-side operation and is not gated.

### Handle methods

**Signatures**

```lua
tx:GetItemForUpdate(instanceId) -> Result<Instance>
tx:GetQuantity(inventoryId, definitionId) -> Result<number>
tx:AddQuantity(inventoryId, definitionId, quantity, metadata?) -> Result
tx:CreateInstance(inventoryId, definitionId, metadata) -> Result
tx:RemoveQuantity(inventoryId, definitionId, quantity) -> Result
tx:RemoveInstances(inventoryId, definitionId, instanceIds) -> Result
tx:SetMetadata(instanceId, document, expectedRevision?) -> Result
tx:MoveInstance(instanceId, toInventoryId, toSlot) -> Result
tx:AssertAccess(source, inventoryId, action) -> Result
```

| Method | Effect |
|---|---|
| `tx:GetItemForUpdate(instanceId)` | Read **and lock** one instance. `Result<instance>` in the same shape `GetInstance` returns. |
| `tx:GetQuantity(inventoryId, definitionId)` | Count, taken inside the transaction so it cannot drift before the decision based on it commits. |
| `tx:AddQuantity(inventoryId, definitionId, quantity, metadata?)` | Create instances, placed by the usual join-or-claim rule. Metadata goes in with the `INSERT`. `Result<{instanceId,...}>` |
| `tx:CreateInstance(inventoryId, definitionId, metadata)` | One **unique** instance with its complete initial document. Refuses a `stack` definition (`unsupported`). `Result<{instanceId, revision}>` |
| `tx:RemoveQuantity(inventoryId, definitionId, quantity)` | Consume n units; rows are locked before deletion so a concurrent transaction cannot consume the same ammunition. |
| `tx:RemoveInstances(inventoryId, definitionId, { ids })` | Remove **exactly** the instances you named, so you commit the ones your preflight actually calculated against. A row that moved or vanished yields `conflict`. |
| `tx:SetMetadata(instanceId, document, expectedRevision?)` | Replace the document. `expectedRevision` is compared against `row_revision`. |
| `tx:MoveInstance(instanceId, toInventoryId, toSlot)` | Relocate, preserving identity and metadata. Asks the move guards first. |
| `tx:AssertAccess(src, inventoryId, action)` | Re-check access *inside* the transaction â€” an inventory having been opened earlier is not authority at commit time. |

### Crossing a resource boundary

A Lua handle carrying methods cannot cross a Cfx export; only data can. These two take a specification and run the locked mutation entirely inside `feather-inventory`:

**Signatures**

```lua
Inventory.MutateItem(context, spec) -> Result
Inventory.CreateInstance(context, spec) -> Result
Inventory.DestroyInstances(context, spec) -> Result
Inventory.UseItemAction(context, spec) -> Result
```

**Example**

```lua
-- Consume 6 rounds and update the weapon's document, atomically:
local result = Inventory.MutateItem({ reason = 'reload', actorSource = source }, {
  itemInstanceId = weaponInstanceId,
  expectedRevision = knownRevision,       -- optional; conflicts if the row moved on
  removals = {
    { definitionId = ammoDefinitionId, quantity = 6 },
    -- or name the exact rows your preflight used:
    -- { definitionId = ammoDefinitionId, instanceIds = { 41, 42, 43 } },
  },
  additions = { { definitionId = casingDefinitionId, quantity = 6 } },
  metadata = { ammo = 6 },
})
--> Result< { itemInstanceId, inventoryId, revision } >

-- Create one unique instance in a character's own inventory:
local created = Inventory.CreateInstance({ reason = 'weapon_purchase' }, {
  characterId = characterId,
  definitionId = revolverDefinitionId,
  metadata = { serial = 'CM-4471', ammo = 0 },
})
--> Result< { instanceId, revision, inventoryId, characterId } >
```

Explicit destruction names exact property and its expected owner domain:

```lua
Inventory.DestroyInstances({
  reason = 'approved evidence disposal',
  resource = GetCurrentResourceName(),
}, {
  inventoryId = evidenceInventoryId,
  expectedLocation = 'evidence',
  instanceIds = { instanceA, instanceB },
})
```

Moved/missing rows or a mismatched domain abort the whole operation. Destroy
guards evaluate locked snapshots and successful deletion emits one committed
fact per instance.

### Idempotency

An `idempotencyKey` in the context makes a repeated call return the first call's cached result instead of executing again.

> **The cache is in-memory and does not survive a restart.** A request retried across a resource or server restart finds no record and **will execute again**. That is fine for a reload or a repair. For anything **economic** â€” a purchase, a payout, anything a player is charged for â€” keep your own persisted idempotency record keyed on your own domain. The cache is bounded at 500 entries / 60s, because an unbounded cache keyed by caller-supplied strings is a memory-exhaustion vector.

### Diagnostics

**Signatures**

```lua
Inventory.Diagnostics.GetTransactionMetrics() -> TransactionMetrics
Inventory.Diagnostics.RunIntegrityDiagnostics(options?) -> Result<IntegrityReport>
```

**Example**

```lua
local m = Inventory.Diagnostics.GetTransactionMetrics()
--> { started, committed, rolledBack, conflicts, bodyErrors, idempotentHits }

local scan = Inventory.Diagnostics.RunIntegrityDiagnostics({ sampleLimit = 50 })
-- scan.value = {
--   dryRun = true,
--   ok = true, -- no error/critical findings; informational findings may exist
--   summary = { totalFindings, byCode, bySeverity },
--   findings = { { code, severity, details }, ... },
--   truncatedByCode = {},
-- }
```

Returned as a copy, so a caller cannot reset the counters by mutating what it was handed. With real row locking, contending callers queue rather than retry â€” so `conflicts` is a genuine signal (a cross-request compare-and-set losing) rather than expected background noise, and `rolledBack` is the number to watch.

Development plans and test procedures are maintained in [feather-framework-docs](https://github.com/DavFount/feather-framework-docs/tree/main/feather-inventory).

`RunIntegrityDiagnostics` performs SELECTs only. It reports orphaned ownership
references and grants, missing/archived definitions, malformed metadata,
invalid or excessive slots, mixed/oversized/metadata-incompatible stacks,
stacked unique items, dangling or wrongly-owned equipment, overweight
inventories, and definition quantity violations. Samples are capped per code
from 1â€“500 while summary counts always include every finding. In DevMode,
`/InvIntegrityCheck [sampleLimit]` prints the same report to the server console.
There is deliberately no repair flag.

---

## `Guards` â€” vetoing movement, observing mutations

**Signatures**

```lua
Inventory.Guards.RegisterMoveGuard(name, callback) -> Result
Inventory.Guards.RegisterDestroyGuard(name, callback) -> Result
Inventory.Guards.UnregisterMoveGuard(name)
Inventory.Guards.UnregisterDestroyGuard(name)
Inventory.Guards.CanMoveInstance(instanceId, context?) -> boolean, reason?
Inventory.Guards.CanDestroyInstance(instanceId, context?) -> boolean, reason?
```

**Example**

```lua
local Inventory = exports['feather-inventory'].initiate()

Inventory.Guards.RegisterMoveGuard('feather-weapons:equipped', function(instance, context)
  if EquippedInstances[instance.id] then
    return false, 'Holster that before putting it away.'
  end
  return true
end)

Inventory.Guards.RegisterDestroyGuard('feather-weapons:equipped', function(instance, context)
  if EquippedInstances[instance.id] then
    ForceUnequip(instance.id)   -- or return false to refuse outright
  end
  return true
end)

Inventory.Guards.UnregisterMoveGuard('feather-weapons:equipped')
Inventory.Guards.UnregisterDestroyGuard('feather-weapons:equipped')
```

The guard receives the **normalized instance** (same shape as `GetInstance().value`) and the mutation context.

**Guard contract:**

- Guards are **synchronous**. Do not yield â€” no `Wait`, no `CallAsync`, no MySQL await. There is no way to enforce that in Lua, so it is stated rather than checked: a yielding guard stalls every mutation behind it.
- Return `true` to allow, or `false, reason` to veto.
- **A guard that errors is treated as a veto, not an allow.** A broken guard must not silently become permission.
- Guards hold no state, so a crashed consumer cannot wedge the inventory â€” there is nothing to release.
- Re-registering the same `name` replaces it, so a resource restart cannot accumulate duplicate guards.

Guards run at the chokepoints every route funnels through â€” bulk transfer and
give and ground drop and take-all (`MoveInventoryItems`), drag and swap
(`MoveSlotItems`), grants (`CreateInventoryItem`), and the legacy
`RemoveItemByName`/`RemoveItemById`. The two legacy removal helpers now delegate
to the transaction pipeline, so their veto aborts before any delete and their
destruction facts emit only after commit.

You can also ask the question directly, which is useful for greying out an action before the player attempts it:

```lua
local allowed, reason = Inventory.Guards.CanMoveInstance(instanceId, { reason = 'ui_preview' })
local allowed, reason = Inventory.Guards.CanDestroyInstance(instanceId, { reason = 'ui_preview' })
```

The `Emit*` functions on `Guards` are internal â€” this resource calls them after committing. Consumers listen for the events below rather than emitting them.

### Events

All are **internal** `TriggerEvent` and deliberately *not* network-registered â€” a networked mutation event would be spoofable by any client. Each payload is a single table.

```lua
AddEventHandler('Feather:Inventory:ItemMoved', function(payload)
  print(payload.instanceId, payload.fromInventoryId, payload.toInventoryId,
        payload.definitionId, payload.revision, payload.correlationId)
end)
```

| Event | Payload keys |
|---|---|
| `Feather:Inventory:ItemCreated` | Common audit keys plus `instanceId, definitionId, inventoryId, destination` |
| `Feather:Inventory:ItemMoved` | Common audit keys plus `instanceId, definitionId, revision, fromInventoryId, toInventoryId, origin, destination` |
| `Feather:Inventory:ItemMetadataChanged` | Common audit keys plus `instanceId, definitionId, inventoryId, revision, origin, destination` |
| `Feather:Inventory:ItemDestroyed` | Common audit keys plus `instanceId, definitionId, inventoryId, origin` |
| `Feather:Inventory:DefinitionMigrated` | Common audit keys plus `sourceDefinitionId, targetDefinitionId` |
| `Feather:Inventory:TransactionCommitted` | Common audit keys plus `summary = { created, moved, destroyed }` |

Common audit keys are `operation, outcome, quantity, actorSource,
actorCharacterId, resource, correlationId, reason, occurredAt`. Events are
emitted only **after** commit, so `outcome` is always `committed`; rejected
attempt storage belongs to an external audit consumer at the API boundary.

These five are the only mutation signals. The old `feather-inventory:ItemAdded` / `feather-inventory:ItemRemoved` pair was removed â€” every one of its fire sites already sat beside a structured emit carrying strictly more (correlation id, actor, definition id, revision), and its own first argument had meant a *definition* id on one path and an *instance* id on another. Listen for the events above instead.

---

## `Equipment` â€” persisted equipment slots

Generic `character Ã— slot â†’ instance` storage. `slot` is an arbitrary string **you** choose â€” `'primary'`, `'sidearm'`, `'holster'`, `'hat'`. Inventory stores and constrains it; you decide what the names mean, so a clothing resource can use the same table without inventory learning about clothing.

This exists because equipped state cannot live only in a consumer's memory: it has to survive a reconnect and a resource or server restart.

**Signatures**

```lua
Inventory.Equipment.GetEquippedForCharacter(characterUuid, slot?) -> Result
Inventory.Equipment.SetEquippedForCharacter(characterUuid, slot, instanceId?) -> Result
Inventory.SetEquipmentBatchForCharacter(characterUuid, changes) -> Result
Inventory.Equipment.ClearEquippedInstance(instanceId) -> Result
Inventory.Equipment.IsInstanceEquipped(instanceId) -> Result<boolean>
```

`GetEquippedForCharacter` and `SetEquippedForCharacter` are also available at the top level.

`SetEquipmentBatchForCharacter` is additive (also under `Equipment`). Pass 1-16
unique slot changes `{slot='...', expected=oldIdOrZero, instanceId=newIdOrZero}`.
Zero means empty. Declare every source and destination, including parking slots.
It locks item ownership and equipment, compares every expected slot, runs existing
instance-change guards, then deletes/inserts the whole batch in one transaction.
It refuses foreign items, duplicate destinations, undeclared sources and stale state;
any failure rolls back the entire batch. It changes neither items nor metadata.
After a lost reply, read assignments before issuing a new operation. Existing
single-slot methods retain their signatures and behavior. This does not extend
character ownership to dedicated storage; use the scoped collection exports below.


**Private character collections**

Optional `Config.TrustedCharacterCollections[resource][collectionKey]` declares
allowed unique ordinary item names, an optional metadata marker and maxItems (1-500).
The Stables default is stables.tack.v1 and four horse tack definitions. Collections
are separate private Inventory containers, not carried inventory and not generic
player-openable storage. Scope is resource + purpose + character, shared across
locations. Inventory creates the mapping table during startup.

Data-only exports, using the actual invoking resource for authorization:

```lua
exports['feather-inventory']:GetCharacterCollection({characterId=uuid,collectionKey=key,adopt=true})
exports['feather-inventory']:GetCharacterCollectionItem({characterId=uuid,collectionKey=key,instanceId=id})
exports['feather-inventory']:SetCharacterCollectionEquipment({characterId=uuid,collectionKey=key,changes=changes})
```

Get returns `{id,maxItems}`. adopt transfers only matching marked carried unique
items in bounded batches under one transaction, retaining metadata, item IDs and
equipment; custody moves increment row_revision once and emit post-commit movement
events. Repeated reads leave revisions unchanged. Collection slots/weight are
independent of carried capacity. Items that do not match the policy remain carried.
Item returns the normalized instance for the exact scoped collection. Equipment
uses the batch contract above, with collection ownership checked under locks.
Existing carried-only reads and equipment APIs are unchanged. After a lost reply,
read the same collection/receipt; never recreate an item as compensation.

GrantCharacterUniqueItemOnce optionally accepts collectionKey. The configured
collection/item policy and original unique-grant trust must both permit it. New
collection grants use the existing durable receipt namespace and bind collectionKey
into the fingerprint; omitting it retains the original carried grant fingerprint
and behavior. Historical receipts remain historical after adoption. Inventory adds no sale/trade/withdrawal UI; the owning resource authorizes it.

`RetireCharacterCollectionItemsOnce` accepts `{characterId,collectionKey,operationId,
items={{instanceId,revision},...},equipment={slot=expectedItemId,emptyAnchor=0}}`.
It uses actual caller/purpose trust, locks exact instances and revisions, compares
all assignments of those instances plus declared anchor slots, then removes the
pieces and stores a durable receipt in one transaction. Consumer-owned guards still
apply. Up to16 instances/32 expected slots are bounded. A lost reply is retried with
identical terms; a historical receipt succeeds even after deletion, while changing
the payload under the same key refuses. It never pays money or creates replacements.
The existing Inventory startup creates the receipt table. Use a durable gameplay
intent and idempotent payout after retirement; recovery remains the consumer's job.
This destructive surrender API must not be used to implement identity-preserving
player trading.

**Example**

```lua
-- Equip. Rejects an instance the character does not actually hold --
-- ownership is re-derived from the item's own row, not taken on your word.
local set = Inventory.SetEquippedForCharacter(characterId, 'sidearm', instanceId)
if not set.ok then print(set.error.code) end  --> 'denied' if they don't hold it

-- Unequip that slot:
Inventory.SetEquippedForCharacter(characterId, 'sidearm', nil)

-- Read one slot, or every slot:
local one = Inventory.GetEquippedForCharacter(characterId, 'sidearm')  --> Result<instanceId|nil>
local all = Inventory.GetEquippedForCharacter(characterId)             --> Result<{ [slot] = instanceId }>

-- Unequip an instance wherever it happens to be slotted -- what a move guard
-- calls when it decides to force an unequip rather than veto:
Inventory.Equipment.ClearEquippedInstance(instanceId)

-- Cheap enough for a guard to call on every move:
local equipped = Inventory.Equipment.IsInstanceEquipped(instanceId)
if equipped.ok and equipped.value then print('equipped') end
```

An instance can only occupy one slot at a time (enforced by a unique key), and destroying the item unequips it (`ON DELETE CASCADE`) rather than leaving a row pointing at nothing â€” so "consumed while equipped" is self-healing instead of a dangling reference.

---

## `Categories`

**Signature**

```lua
Inventory.Categories.GetCategories() -> Result<Category[]>
```

**Example**

```lua
local categories = Inventory.Categories.GetCategories()
for _, category in ipairs(categories.value) do
  print(category.name, category.display_name)
end
```

These are the ledger's category tabs. Items land in a tab via `items.category_id`.

---

## Client

**Signatures**

```lua
Inventory.Action.Open(otherInventoryUuid?, target?)
Inventory.Action.Close()
```

**Example**

```lua
local Inventory = exports['feather-inventory'].initiate()

Inventory.Action.Open()                          -- the player's own book
Inventory.Action.Open(wagonUuid, 'storage')      -- paired with a container
Inventory.Action.Close()
```

The client export is deliberately thin â€” every mutation is server-authoritative, including which compartment an item sits in. There is no client-side API for changing inventory contents.

---

## Removed (breaking) â€” contract 2

The framework is alpha and does not carry backwards compatibility. **The result envelope is now the only convention**; see [Result shapes](#result-shapes). Alongside that, these surfaces existed only to avoid breaking consumers and have been removed:

| Removed | Use instead |
|---|---|
| `feather-inventory:ItemAdded` / `ItemRemoved` events | The `Feather:Inventory:*` events above |
| `Items.SetMetadata(id, patch)` | `Instances.MergeMetadata(id, patch)` |
| `inventory_items.metadata_revision` column | `row_revision`, which also moves on a move |
| `metadataRevision` field on instance reads and `SetCondition` | `revision` |
| `metadataRevision` capability flag | `instanceRevision` |
| `GetItemCount` returning `-1` on failure | Returns `nil` |
| `item_metadata` payload key on ledger item rows | `metadata` |
| `{ error = true/false }` returns on `Items`, `Inventory`, `Categories` | `{ ok, value }` / `{ ok, error }` |
| Positional multi-returns (`RegisterInventory`, `GetInventory`, â€¦) | named tables inside `.value` |
| Generic `GrantItem` on a `unique` definition | issue it through the resource that owns it |

> **Rebuild your database for this release.** These are schema changes with no in-place migration path, by design â€” the framework is alpha and servers are rebuilt rather than upgraded. `metadata_revision` is simply no longer created; on a database that already has it the column is left behind, unread and unwritten. The flat `item_metadata` table is likewise removed at its source, by `feather-recipe` no longer creating it.

This resource issues no `DROP TABLE` or `DROP COLUMN` at all. It creates the columns it owns and stops creating the ones it no longer needs.

Both consumers were checked against every one of these before removal â€” `feather-weapons` and `feather-admin` call none of them.

## Troubleshooting

If you encounter any issues or have questions, post in our discords bugs and support channel. You may also open an issue on the issue tracker tab of GitHub.

## Contributing

Contributions to the RedM inventory script are welcome! If you have improvements or bug fixes, feel free to submit a pull request.

## License

This inventory script is licensed under GPL3 License. Refer to the LICENSE file for more information.

## Credits

Huge inspiration to RDO's inventory system with many QOL improvements.

## To-Do

The full tracked backlog â€” including decisions deferred or declined, with reasons â€” is maintained by the team outside this repository. Section references in the code comments below (`Â§6.1`, `Â§10.4`, â€¦) point into it.

- **Hotbar** â€” implemented and live-tested, including the RedM `Shift+1â€“6` control-suppression matrix.
- **Looting** â€” built server-side but deliberately inert: it stays fail-closed until `feather-status`/`feather-health` provides authoritative restraint/incapacitation state. Law-enforcement and criminal resources may both consume the capability.
- **Perishables** â€” blocked on unique-instance support for definitions that must stack.
- **Search/filter within a book** â€” shipped as a themed category dropdown and search field in a two-column filter row.
- **Sound/haptic feedback** â€” none exists today; wants a period-fit sound-set decision first.
- **In-game item-definition editor** â€” ownership settled: `feather-inventory`
  owns validated preflight/write and identity-migration contracts;
  `feather-admin` owns permissioned operator UX, confirmations, and audit
  presentation. Safe catalog edits precede identity-changing migration tools.

Known gaps in the API surface above, tracked in `MASTER_PLAN.md` Â§6.1:

- `RunGuards` re-reads the instance on a separate connection instead of being handed the row the transaction already locked.
## Server API readiness

Server exports are registered before receipt-table initialization yields to the
database. `AwaitReady(timeoutMs)` returns an Inventory Result envelope and waits
at most 0â€“60000 milliseconds (default 30000). `GetHealth()` reports starting,
ready, or failed. Readiness completes only after receipt setup and API startup
registration finish. Initialization failures are logged and reported, not treated
as readiness. Durable grant/cancellation exports fail closed until ready.
Resource dependency order alone does not guarantee database initialization has
completed; consumers should await readiness before acquiring `initiate()`.

## Durable non-weapon unique fulfillment

Separate top-level server exports support tack and other non-weapon unique
items. Existing weapon issuance and ordinary stack grants retain their contracts.
ContractVersion remains 4; require both boolean capability flags
`durableUniqueCharacterGrants` and `durableUniqueGrantCancellation` before use.
Config.TrustedUniqueGrantCallers admits bcc-stables independently of stack grants.
Readiness and GetInvokingResource-derived authority are checked at the exports.
These are trusted server operations by character UUID, so recovery does not
require the original client to remain online. Gameplay owns purchase authority.

```lua
local request = {
    grantId = savedOperationId,
    characterId = originalBuyerCharacterId,
    definitionId = existingTackDefinitionId,
    itemName = existingTackItemName,
    metadata = { version = 1, durability = 100 }
}
local delivered = exports['feather-inventory']:GrantCharacterUniqueItemOnce(request)
-- Only after the domain has durably chosen compensation instead of fulfillment:
local cancelled = exports['feather-inventory']:CancelCharacterUniqueItemGrant(request)
```

Exactly one instance is created. No quantity or caller/resource override field is
accepted. The definition must exist, match its supplied ID/name, be active and
unique, and have a non-weapon type/name. This API creates no item definitions or
renames. Metadata is issuer-defined JSON-compatible data, at most 4096 encoded
bytes, depth 6 and 128 value nodes; objects or contiguous arrays are accepted,
with finite numbers, no cycles or mixed array/object keys. Object key order does
not affect the exact payload fingerprint. Weapon/ammunition/equipment ownership
remains with existing services; this method cannot issue weapon definitions.

A new Inventory-owned inventory_unique_grant_receipts table stores the exact
bounded canonical request and result. Startup creates it idempotently beside the
existing stack receipt schema. The item and receipt commit in one normal
Inventory transaction, preserving capacity and post-commit behavior. It uses the
current 0.6.2 delegation-aware transaction runner. No process-local idempotency
cache is used for delivery. Transaction callbacks also accept CFX callable tables.

A successful delivery result contains grantId, characterId, definitionId,
itemName, inventoryId, instanceId, revision, delivered=true, cancelled=false and
replayed. Revision is the original issuance revision, not a current item read.
A replay returns historical identity even after transfer/destruction; it never
replenishes the item. Same key with changed payload returns idempotency_conflict.
A cancellation shares the receipt row lock: if it wins, a durable cancelled=true/
delivered=false receipt blocks late grants with grant_cancelled; if delivery won,
cancellation returns grant_already_delivered even if the item is no longer held.
Corrupt receipts and save failures fail closed. Consumers must not infer no
historical delivery from item absence or refund after an unknown delivery result.

Server-console InventoryUniqueFulfillmentContractSmokeTest checks 4 read-only
admission/payload/schema conditions. It grants/cancels nothing and needs no
DevMode change. Tests/run_lua.py includes ten new mocked-SQL scenarios for atomic
receipt behavior, historical replay after reload, both cancellation orderings,
metadata binding, capacity/failure rollback, weapon exclusion, CFX callables and
export readiness/caller isolation. Full current Inventory suite, including Access
delegation and Weapons regressions, passes locally with the sibling feather-access
repo present. Live SQL concurrency/restart/capacity acceptance remains pending.

Deploy config.lua, server/services/api.lua, server/services/grants_once.lua,
server/services/instances.lua and server/services/transactions.lua together. Merge
config additions while retaining server settings. No manifest/new script change
is introduced here. If upgrading to upstream 0.6.2 at the same time, deploy that
complete release and matching Access integration first and run refresh for its
new scripts. Restart Inventory and its consumers in dependency order, or restart
the server once after both framework updates. Keep the new receipt table and its
history on rollback; never delete a receipt to retry delivery. Bcc-stables purchase
and tack gameplay are not enabled by these framework contracts alone.

### Durable consumption receipts (server only)

Tool wear is additive to the same receipt service: `WearCharacterItemOnce`,
`InspectCharacterItemWear` and `CancelCharacterItemWear`; `GetConsumptionContract`
advertises `durableWear=1` when ready. Requests contain the consumption binding
fields plus integer `wear` (0..maximumDurability) and `maximumDurability` (1..1000000).
Use a separate caller purpose such as `stables.brush.v1` in the existing trusted
consumption allowlist. A terminal `used` receipt atomically records metadata wear
or final-use removal; `cancelled` prevents future wear on that exact operation.
Inspect/cancel/replay cannot wear again, even after breakage. Wear uses the existing `Config.Condition.Key` (default `condition`) and
`Config.Condition.Max`; unrelated metadata is preserved. The capability reports
`conditionKey` and `conditionMaximum`. Existing condition APIs are unchanged. Ordinary item tools may be stack/unique definitions; independently
worn stack units need separate slots (`max_stack_size=1` for new horse brushes).
Existing food consumption behavior and schema remain unchanged. Full local Lua
suite passes. Controlled live Stables brushing accepted cancellation, normal wear,
mounted use and a final-use worn-out result with one saved benefit. Separate
item-removal inspection and live wear concurrency/restart/lost-reply fault
injection remain unverified; those failure paths have automated simulation coverage.

Additive exports `GetConsumptionContract`, `ConsumeCharacterItemOnce`, `InspectCharacterConsumption` and `CancelCharacterConsumption` bind one exact ordinary item instance to a durable source/operation receipt. Consumption/cancellation serialize on that same receipt; callers must inspect returned `state` (`consumed` or `cancelled`), including on replay. `outcome_unknown` requires inspection/retry of the identical operation, never a replacement ID or refund inferred from absence. No client event or care effect is provided.

`Config.TrustedConsumptionCallers` defaults to `{}`; enablement is per resource/purpose/established item name and requires a consumer recovery policy. See [authoritative contract and test gates](../feather-framework-docs/feather-inventory/FEATHER-INVENTORY-CONSUMPTION-RECEIPTS.md). Local Lua suite and controlled MariaDB concurrent/restart receipt proofs passed. Production feeding remains disabled. New service script requires server-console `refresh` before `restart feather-inventory` when deployed. Do not overwrite server-specific config during upload.

Development receipt proof: server-console `InvConsumptionProof run`, then after `restart feather-inventory`, `InvConsumptionProof verify <printedRunId>`. Uses synthetic items and private receipt scope; tests real MariaDB receipt transactions without player inventory. Controlled live race/rollback/lost-reply/resource-restart replay and exact cleanup passed; full scope/limitations are in the authoritative contract.

`InvConsumptionItemProof run` exercises receipt consumption through real Inventory item/transaction/removal-guard methods using isolated generated fixture inventories/units, then exact cleanup. Controlled live real-item/ownership/revision/removal-guard/replay/cancellation and cleanup acceptance passed. Requires the new consumption_item_proof.lua script (`refresh` before restart); keep the production consumption allowlist empty. See authoritative contract for scope and failure handling.

Development-only StablesCareProofFixture supports the fixed cross-resource care receipt fixture, requiring bcc-stables/DevMode/readiness. Ordinary inspection delegates only exact active-manifest proof requests; production consumption authorization remains unchanged. See [care bridge proof](../gameplay-resource-docs/bcc-stables/HORSE_CARE_BRIDGE_PROOF.md). New service requires refresh before Inventory restart.


### 0.8.0 validation checkpoint â€” 2026-10-25

The full Lua suite passes, including eleven receipt cases, fixture authorization gates and existing regression suites (79 production Lua files parse). Live MariaDB evidence covers separate-connection consume/cancel races, rollback, lost commit replies, replay across Inventory resource restart, real guarded item removal and exact disposable fixture cleanup. Stables' live cross-resource proof recovered a real disposable item's receipt, applied one local benefit and recovered cancellation; production allowlist remained unchanged. These are controlled development proofs, not production feeding, full-process crash or every session-interruption acceptance. Existing transaction, item-use and grant APIs remain unchanged. The version bump synchronizes manifest and web package metadata; pnpm lock has no project-version field. No UI source/build changes are introduced.

Development grant metadata: the existing ACE-restricted, DevMode-only AddItems command accepts an optional JSON object, for example: AddItems horsebrush 1 {"condition":1,"display":"Last use"}. Invalid JSON is refused before granting. This creates a separate last-use brush for manual breakage acceptance; it does not change existing instances.

### 0.9.0 validation checkpoint â€” 2026-10-27

Adds server-only, receipt-backed ordinary-tool wear without changing the existing
food-consumption contract or condition APIs. Wear, guarded final-use removal and
the terminal receipt share one transaction. Existing `Config.Condition.Key/Max`
controls the metadata field/range; unrelated metadata is preserved. Trusted
callers remain opt-in through the existing resource/purpose/item allowlist.
No new schema, migration, runtime file or UI behavior is introduced. The existing
development `AddItems` command now parses optional bounded JSON-object metadata.

Validation: full Lua regression suite, 79 runtime-file syntax checks and 20
receipt cases pass. Controlled live brushing confirmed cancellation, mounted use,
condition reduction and a final-use worn-out result; live concurrent-wear and
restart/lost-reply fault injection remain pending. Manifest, web package and this
README report 0.9.0; the pnpm lock contains no project-version field. No UI source
changes require a rebuild for this server-only update.

### Identity-preserving collection handover

`TransferCharacterCollectionItemsOnce` is an additive trusted-resource export for
an existing `TrustedCharacterCollections` scope. Request: characterId,
recipientCharacterId, collectionKey, operationId, exact items [{instanceId,revision}]
and expected equipment map (0 means an empty anchor). It atomically preserves IDs,
metadata and assembly slots while moving custody to the recipient, incrementing
item revisions once. Exact historical replay succeeds without moving again;
changed terms, guards, stale revisions/equipment or full recipient storage refuse.
The owning resource must authorize both characters and player consent; this API
has no client event, price or payment logic. Table inventory_collection_transfers
is auto-created at startup.30 transaction tests plus existing Lua suite pass;
Stables free/paid live handover acceptance is pending. Version unchanged.

### Item-attached collection storage

RegisterCollectionStorage registers a trusted collection item type, capacity and live access predicate. GetCollectionStorage lazily creates/inspects a normal container bound to the exact unique instance; OpenCollectionStorage uses the existing UI and rechecks current character custody and live access on reads/mutations. Configure storageItems={horse_saddlebag=true} under the Stables collection policy. Provider startup adds inventory_collection_storage; no manual SQL. Collection retirement refuses nonempty attached storage; transfer preserves the original mapping and contents. No per-character container ownership is copied during transfer. Offline tests pass. Stables live acceptance confirmed opening, capacity, persistence across recall, moving bags between horses, filled-bag trading and nonempty sale refusal. Live fault injection remains pending.


### Automatic shared-ammunition schema

With `CharacterAmmunitionEnabled=true` (the default), Inventory loads its packaged
`database/character_ammunition.sql` after database readiness and before economic
services/gameplay readiness. Missing ledger/operation tables are created empty;
existing rows are preserved. InnoDB, required columns/defaults and primary keys
are verified before startup succeeds. Invalid schema or database errors fail
startup rather than trigger automatic data repair. No developer smoke test or
manual SQL import is needed. Feather Recipe imports the same packaged SQL for
fresh installs. Version 0.14.3 introduces this startup contract.

Same-inventory moves and swaps now run the same ownership/equipment guards as transfers before advancing item revisions. Unequip native-owned weapons before rearranging their inventory squares. Both source and destination occupants are checked; ordinary unbound rearrangement remains supported. This prevents later wear/logout revision mismatches; it does not silently rebase stale native copies.

Paired melee support defaults on for all five existing melee slots. Generic equipment writes remain fenced; normal equip/unequip uses the Weapons release/commit/restore coordinator. The Equipment panel presents translated Equip/Unequip labels without numbered internal slots. Deploy with the matching Weapons melee update.

Native firearm and melee definitions are not generic-use items. Inventory startup sets usable=false on the exact24 canonical firearm names and5 melee names (unique item_weapon definitions only), without touching instance data or revisions. Melee Equip/Unequip is available directly in the context menu after fresh server-authorized options load, using the existing scoped equipment transaction and busy feedback. Firearms retain their Equipment submenu for placement, customization and cleaning.


Staged throwable recovery: the inactive shared-claim primitive also accepts
version3 durable prompt bindings without projectile/network IDs. Exact paid
item metadata, placement identity, collector ledger and receipt commit together;
readback is mutation-free. The primitive now loads for a guarded released-authority commit export. Public
recovery admission and world placement remain unactivated. Live shared pickup
acceptance remains pending.


### Generic startup item definitions

`EnsureItemDefinitions({items={...}})` installs missing ordinary stack/unique item
catalog definitions for trusted server resources. Await Inventory readiness first.
`Config.TrustedItemDefinitionCallers[resourceName]` maps exact permitted item names
to `true`; future resources use the same export with their own allowlist.
Each item supplies `name`, `displayName`, `description`, `category`, `maxQuantity`,
`maxStackSize`, `weight`, `usable` (boolean) and `instanceMode` (`stack` or `unique`).
Batches contain 1-100 definitions. Unique definitions require stack size 1.
The result uses the normal Inventory envelope, with `value.definitions[name]=id`.
The calling resource is derived from GetInvokingResource, never request data.
Categories are created as needed, then one batched insert and locked read validate
all definitions in a transaction. Existing definitions are preserved; archived,
wrong-type/mode or incompatible single-slot definitions refuse the whole batch.
No inventory instances, grants, equipment or contents are changed. Lost replies
can be retried safely. This API does not synchronize/rewrite catalog defaults.
Stables uses it for its 20 definitions during automatic clean-install startup.
