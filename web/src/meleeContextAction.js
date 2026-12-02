export const isNativeFirearm = (item) => /^weapon_(revolver|pistol|repeater|rifle|sniperrifle|shotgun)_/.test(item?.name || '');
export const isNativeMelee = (item) => /^weapon_melee_(knife|machete|hammer|cleaver|hatchet)$/.test(item?.name || '');
export const isNativeThrowable = (item) => item?.name === 'weapon_thrown_tomahawk';
export const isNativeLasso = (item) => ['weapon_lasso', 'weapon_lasso_reinforced'].includes(item?.name);
export const directUtilitySlot = (item) => ({weapon_kit_camera_advanced:'weapon_utility_quinary',
  weapon_kit_binoculars_improved:'weapon_utility_senary',weapon_kit_binoculars:'weapon_utility_tertiary',
  weapon_kit_camera:'weapon_utility_quaternary',weapon_kit_metal_detector:'weapon_utility_septenary',
  weapon_fishingrod:'weapon_utility_octonary',weapon_melee_davy_lantern:['weapon_utility','weapon_utility_secondary']})[item?.name] || null;
// Weapons and loose ammunition use their dedicated controls, even when an old
// catalog row still advertises generic use.
export const canUseInventoryItem = (item) => !!item?.usable && !/^(weapon_|ammo_)/.test(item?.name || '');

export function carriedThrowableUnits(value) {
  if (!Array.isArray(value) || value.length > 3) return [];
  const ids = new Set();
  for (const row of value) {
    if (!Number.isSafeInteger(row?.id) || row.id < 1 || ids.has(row.id)) return [];
    ids.add(row.id);
  }
  return value.map(({id}) => ({id})).sort((a, b) => a.id - b.id);
}

// Options are server-authorized. Never infer equipped state from an icon or cache.
export async function loadMeleeContextAction(menu, itemId, post, current, throwable = false, lasso = false, utilitySlot = null) {
  menu.equipmentLoading = true;
  menu.equipmentAction = null;
  try {
    const { data } = await post('Feather:Inventory:NativeEquipmentOptions', { itemId });
    if (!current()) return;
    const options = data?.ok && Array.isArray(data.value?.options) ? data.value.options : [];
    const acceptsSlot = slot => utilitySlot ? (Array.isArray(utilitySlot) ? utilitySlot.includes(slot) : slot === utilitySlot)
      : throwable ? slot === 'weapon_throwable' : lasso ? /^weapon_utility(?:_secondary)?$/.test(slot)
      : /^weapon_melee(?:_(secondary|tertiary|quaternary|quinary))?$/.test(slot);
    const compatibleEquip = (lasso || Array.isArray(utilitySlot)) && options.length > 0 && options.every(option => !option.kind
      && option.action === 'equip' && acceptsSlot(option.slot));
    const option = options.length === 1 || compatibleEquip ? options[0] : null;
    if (option && !option.kind && ['equip', 'unequip'].includes(option.action)
        && acceptsSlot(option.slot)
        && data.value.identity) {
      menu.equipmentAction = { option, scope: data.value.identity, itemId };
    }
  } catch { /* Failed readback leaves a disabled action; no automatic replay. */ }
  finally { if (current()) menu.equipmentLoading = false; }
}
