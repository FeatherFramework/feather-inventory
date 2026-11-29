# Inventory 0.19.0

Pair with Weapons **0.27.0**. Shops **0.5.0** remains compatible.

- Add the server-only `SynchronizeWeaponCatalog` export, restricted to the ready
  Weapons caller. Validate its canonical item data and apply one transactional,
  parameterized upsert before Weapons startup completes.
- Preserve numeric item IDs and owned instances while synchronizing catalog
  labels, descriptions, limits, weights, categories and instance modes.
- Enable supported ammunition recovery policies by default when their convars
  are unset. Preserve explicit zero overrides, independent type pools, bounded
  once-only allowances and refusal of unconfirmed specialty recovery.
- Follow the organized Weapons source paths in preview services and integration
  fixtures. Exercise numeric `tx.exec` results and scalar varargs, including all
  1,300 parameters in the 130-item catalog.

Validation: complete Inventory Lua suite, 318 paired Weapons Lua specs, seven
Weapons JS contracts, 44 Shops modeled scenarios and seven recipe tests passed.
Live startup synchronized 130 definitions; default-on recovery, equipment changes
and orderly shutdown/restart passed within the recorded focused scope.
No schema migration, historical item conversion or automatic retry of uncertain
economic writes is included.

The resource and UI package versions both read 0.19.0. The release workflow builds
and verifies the install archive. Preserve operator settings and receipts; deploy
with the matching Weapons change. After both source pushes, update the reciprocal
immutable CI pins and obtain green paired CI before merge/publication.
Publish Inventory first, then Weapons, then Recipe 2.5.0. User handles all git,
PR and release actions; these notes do not claim publication.
