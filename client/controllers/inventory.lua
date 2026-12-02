local isInvOpen = false
local openOtherInventoryId = nil
local openTarget = nil
local presentationGeneration = 0
-- local isHBOpen = false

InventoryAction = {}

-- (§10.2 locale migration) Every label the ledger UI renders, resolved in the
-- player's language here and handed to the NUI as a plain key->string bundle.
--
-- Deliberately resolved Lua-side rather than shipping a second locale system
-- into JavaScript: translations/ stays the single source of truth for every
-- user-facing string in this resource, and the Vue layer just renders what
-- it's given. Templates containing %s (ui_how_many, ui_use_all) are passed
-- through unformatted -- the UI substitutes them, since only it knows the
-- runtime value.
local UI_STRING_KEYS = {
  'ui_personal_effects', 'ui_storage', 'ui_carrying', 'ui_stored', 'ui_all', 'ui_search',
  'ui_use', 'ui_give', 'ui_drop', 'ui_split', 'ui_cancel', 'ui_confirm',
  'ui_quantity', 'ui_weight', 'ui_how_many', 'ui_use_all', 'ui_invalid_amount',
  'ui_no_entry',
  'ui_ammunition', 'ui_ammo_help', 'ui_ammo_type', 'ui_ammo_loose', 'ui_ammo_carried',
  'ui_ammo_full', 'ui_ammo_space', 'ui_ammo_not_enough', 'ui_ammo_quantity_invalid',
  'ui_ammo_waiting', 'ui_ammo_load', 'ui_ammo_unload', 'ui_ammo_hint',
  'ui_ammo_unavailable', 'ui_ammo_none', 'ui_ammo_uncertain', 'ui_ammo_loaded', 'ui_ammo_unloaded',
  'ui_take_all',
  'ui_taking_all',
  'ui_using_item',
  'ui_dropping_items',
  'ui_giving_items',
  'ui_working',
  'ui_condition', 'ui_condition_pristine', 'ui_condition_worn',
  'ui_condition_damaged', 'ui_condition_ruined',
  'ui_paired_hint',
  'ui_equipment_title',
  'ui_equipment_carry', 'ui_equipment_attachments',
  'ui_equipment_changed', 'ui_equipment_wait',
  'ui_equipment_help',
  'ui_equipment_slots',
  'ui_equipment_selected',
  'ui_equipment_occupied',
  'ui_equipment_open',
  'ui_equipment_item',
  'ui_equipment_hint',
  'ui_equipment_attachment_hint',
  'ui_equipment_repair_hint',
  'ui_equipment_equip',
  'ui_equipment_replace',
  'ui_equipment_replace_lasso',
  'ui_equipment_swap',
  'ui_equipment_promote_hint',
  'ui_equipment_primary_needed',
  'ui_equipment_unequip',
  'ui_equipment_install',
  'ui_equipment_remove',
  'ui_equipment_repair',
  'ui_equipment_close',
  'ui_equipment_primary',
  'ui_equipment_offhand',
  'ui_equipment_shoulder',
  'ui_equipment_back',
  'ui_equipment_melee',
  'ui_equipment_melee_number',
  'ui_equipment_throwable',
  'ui_equipment_utility',
  'ui_equipment_utility_number',
  'ui_equipment_equipping',
  'ui_throwables_carried',
  'ui_throwable_unequip_one',
  'ui_equipment_unequipping',
  'ui_equipment_checking',
  'ui_equipment_none',
  'ui_equipment_unavailable',
  'ui_equipment_updated',
  'ui_equipment_uncertain',
}

-- (§10.3) Condition wear stages, thresholds from Config and labels resolved
-- through the locale like every other UI string. Sent once per open rather
-- than per item -- the UI picks the matching stage from an item's condition
-- value itself, so this doesn't grow with inventory size.
local function BuildConditionStages()
  local stages = {}
  for _, stage in ipairs((Config.Condition and Config.Condition.Stages) or {}) do
    stages[#stages + 1] = {
      at = tonumber(stage.at) or 0,
      label = Translate(stage.label, nil)
    }
  end
  return stages
end

local function BuildUIStrings()
  local strings = {}
  for _, key in ipairs(UI_STRING_KEYS) do
    -- No fallback text here on purpose: the Vue side carries its own English
    -- defaults, so a key missing from translations/ degrades to the UI's
    -- literal rather than to an empty label.
    strings[key] = Translate(key, nil)
  end
  return strings
end

-- Core is the supported locale cache used by feather-settings. Refresh labels
-- only: do not reopen the ledger or invalidate its scoped equipment operation.
AddEventHandler('feather-core:locale:changed', function()
  SendNUIMessage({type='localeStrings', strings=BuildUIStrings()})
end)

function CanOpenInventory()
  if InventoryCharacterActive ~= true then return false end
  if IsEntityDead(PlayerPedId()) then return false end
  if IsPauseMenuActive() then return false end
  -- TODO: Add check for different states where inventory can't open like Handcuffed/HogTied/KnockedOut
  return true
end

-- Opens the inventory NUI: fetches the player's own items plus, if
-- `otherInventoryId` is given, a second inventory (ground pile, storage
-- box, another player) side-by-side -- both come back from a single
-- GetInventoryItems RPC round-trip (server/services/callbacks.lua), which
-- is also where the "other" inventory gets locked to this player via
-- OpenInventories so nobody else can open it concurrently.
InventoryAction.Open = function(otherInventoryId, target)
  if target == nil then
    target = "storage"
  end

  print('Opening Inventory', otherInventoryId or 'character')
  -- OpenInventory is also the post-use refresh signal. Refetch while the UI
  -- is already open so consumed items and changed quantities repaint.
  if CanOpenInventory() then
    presentationGeneration = presentationGeneration + 1
    local generation = presentationGeneration
    local results = Feather.RPC.CallAsync('Feather:Inventory:GetInventoryItems', { otherInventoryId = otherInventoryId })
    if generation ~= presentationGeneration or not CanOpenInventory() then return end
    if type(results) ~= 'table' then
      Feather.Notify.RightNotify(Translate('err_invalid_inventory', 'That inventory is unavailable.'), 3000)
      return
    end
    if results.error ~= nil then
      -- Localized off the server's stable errorCode, falling back to the
      -- English `error` string it has always sent (§10.2).
      Feather.Notify.RightNotify(Translate('err_' .. tostring(results.errorCode or ''), results.error), 3000)
      return
    end

    local player_display = Feather.RPC.CallAsync('Feather:Inventory:GetCharacterInfoForDisplay')
    if generation ~= presentationGeneration or not CanOpenInventory() then return end
    local categories = Feather.RPC.CallAsync('Feather:Inventory:GetCategories', {})
    if generation ~= presentationGeneration or not CanOpenInventory() then return end
    isInvOpen = true
    openOtherInventoryId = otherInventoryId
    openTarget = target
    
    SendNUIMessage({
      type = "toggleInventory",
      target = target,
      visible = true,
      playerInventory = results.inventory,
      playerItems = results.inventoryItems,
      carriedThrowables = results.carriedThrowables or {},
      carriedWeight = results.carriedWeight or 0,
      playerIgnoreLimits = results.inventoryIgnoreLimits or 0,
      otherInventory = results.otherInventory,
      otherItems = results.otherInventoryItems,
      otherIgnoreLimits = results.otherInventoryIgnoreLimits,
      otherName = results.otherName,
      maxWeight = Config.maxWeight,
      -- (§10.4) Per-book capacity, resolved server-side from each inventory's
      -- own max_slots (falling back to Config.maxItemSlots when unset). This
      -- was one global Config value for both books, which meant a large
      -- storage container rendered at the player book's size. `maxSlots` is
      -- kept as a fallback for the player book so an older server that
      -- doesn't send the new field still renders something sane.
      maxSlots = Config.maxItemSlots,
      playerMaxSlots = results.inventoryMaxSlots,
      otherMaxSlots = results.otherInventoryMaxSlots,
      playerMaxWeight = results.inventoryMaxWeight,
      otherMaxWeight = results.otherInventoryMaxWeight,
      strings = BuildUIStrings(),
      nativeAmmunition = Config.CharacterAmmunitionEnabled == true and GetResourceState('feather-weapons') == 'started',
      -- (§10.3) Wear stages resolved here rather than duplicated in JS --
      -- thresholds come from Config, labels through the same locale path as
      -- every other UI string.
      conditionStages = BuildConditionStages(),
      conditionMax = (Config.Condition and Config.Condition.Max) or 100,
      categories = categories,
      player = {
        dollars = player_display.dollars,
        gold = player_display.gold,
        tokens = player_display.tokens,
        id = player_display.id,
        characterName = ((player_display.firstName or '') .. ' ' .. (player_display.lastName or '')):gsub('^%s+', ''):gsub('%s+$', '')
      }
    })
    SetNuiFocus(true, true)
  end
end

InventoryAction.Close = function(skipHotbarRefresh, localOnly)
  presentationGeneration = presentationGeneration + 1
  local wasOpen = isInvOpen
  -- Always clear presentation and focus. Logout may arrive after another
  -- path partially closed the ledger while its NUI state is still visible.
  SendNUIMessage({ type = 'closeInventory' })
  SetNuiFocus(false, false)
  isInvOpen = false
  openOtherInventoryId = nil
  openTarget = nil
  if wasOpen and localOnly ~= true then
    Feather.RPC.CallAsync('Feather:Inventory:Server:CloseInventory', {})
    -- Give/drop/move operations may have changed quantities while the ledger
    -- hid the hotbar. Reconcile from the server before an Always-visible bar
    -- reappears (Temporary stays hidden until its next chord/action).
    if skipHotbarRefresh ~= true then
      TriggerEvent('Feather:Inventory:HotbarRefreshAfterInventory')
    end
  end
end

-- A usable-item consumer may request a ledger repaint after committing a
-- mutation. Refresh only an inventory the player already has open; hotbar use
-- must never turn a background reconciliation into an unsolicited ledger.
-- Preserve the paired inventory and target so using an item while a ground or
-- storage book is open does not collapse the UI back to the player-only view.
InventoryAction.Refresh = function()
  if not isInvOpen then return end
  InventoryAction.Open(openOtherInventoryId, openTarget)
end

RegisterNetEvent('Feather:Inventory:OpenInventory', function(otherInventoryId, target)
  InventoryAction.Open(otherInventoryId, target)
end)

RegisterNetEvent('Feather:Inventory:RefreshInventory', function()
  InventoryAction.Refresh()
end)

RegisterNetEvent('Feather:Inventory:CloseInventory', function()
  InventoryAction.Close()
end)

-- function IsHotbarOpen()
--   return isHBOpen
-- end

-- function ToggleHotbar()
--   isHBOpen = not isHBOpen
--   ToggleHotbarDisplay(isHBOpen)
-- end
