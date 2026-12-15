-- Register configurable bindings at resource start. Gate use on the character
-- lifecycle, and defer the legacy polling listener until it is needed.
local mapped = type(RegisterKeyMapping) == 'function' and type(Config.hotkey) == 'string' and Config.hotkey ~= ''
local function MenuInputCaptured()
  if GetResourceState('feather-menu-v2') ~= 'started' then return false end
  local ok, captured = pcall(function()
    return exports['feather-menu-v2']:IsInputCaptured()
  end)
  return ok and captured == true
end

InventoryCharacterActive = Config.DevMode == true
local inventoryKeyListener

local function EnsureInventoryKeyListener()
  if inventoryKeyListener then return end
  local function openFromKey()
    if not InventoryCharacterActive or MenuInputCaptured() then return end
    if IsNuiFocused and IsNuiFocused() then return end
    InventoryAction.Open(nil, 'player')
  end
  if mapped then
    RegisterCommand('feather_inventory_open', openFromKey, false)
    RegisterKeyMapping('feather_inventory_open', 'Open Feather inventory', 'keyboard', Config.hotkey)
    inventoryKeyListener = true
  else
    inventoryKeyListener = Feather.Keys:RegisterListener(Config.hotkey, openFromKey)
  end
end

if mapped or Config.DevMode then
  EnsureInventoryKeyListener()
end
-- DevMode may register the key early, but must never bypass lifecycle cleanup.
RegisterNetEvent("Feather:Character:Spawned", function()
  InventoryCharacterActive = true
  EnsureInventoryKeyListener()
end)
-- A connected player's Character resource does not replay Spawned when only
-- Inventory restarts. Read its supported world-context export; never invent a
-- spawn event or enable controls while Character is still in selection.
AddEventHandler('onClientResourceStart', function(resourceName)
  if resourceName ~= GetCurrentResourceName() or GetResourceState('feather-character') ~= 'started' then return end
  local ok, context = pcall(function() return exports['feather-character']:GetMedicalContext() end)
  if ok and type(context) == 'table' and type(context.characterId) == 'string' and context.characterId ~= ''
      and type(context.sessionId) == 'string' and context.sessionId ~= '' then
    InventoryCharacterActive = true
    EnsureInventoryKeyListener()
  end
end)
AddEventHandler('Feather:Character:Logout', function()
  InventoryCharacterActive = false
  InventoryAction.Close(true)
end)
AddEventHandler('feather-medical:client:condition-changed.v1', function(condition)
  if type(condition)=='table' and (condition.lifeState=='dead' or condition.lifeState=='incapacitated') then
    InventoryAction.Close(true)
  end
end)
AddEventHandler('onResourceStop', function(resourceName)
  if resourceName == GetCurrentResourceName() or resourceName == 'feather-character' then
    InventoryCharacterActive = false
    -- Clear focus/UI immediately; do not make an RPC through a stopping owner
    -- or imply that pending server economic work was rolled back.
    InventoryAction.Close(true, true)
  elseif resourceName == 'feather-weapons' then
    -- Other Inventory actions remain usable; only the provider-owned ammo
    -- panel and its pending presentation responses are invalidated.
    SendNUIMessage({ type = 'ammoPanelInvalidated' })
  end
end)


RegisterCommand('open_inventory', function()
  if InventoryCharacterActive then InventoryAction.Open(nil, "player") end
end, false)

RegisterCommand('close_inventory', function()
  InventoryAction.Close()
end, false)

if Config.DevMode then
  RegisterCommand('open_storage', function()
    InventoryAction.Open('dde04bd6-34cc-11ef-a92d-107c61489014')
  end, false)
end

-- RegisterCommand('toggle_hotbar', function()
--   if CanOpenInventory() then
--     ToggleHotbar()
--   end
-- end, false)
