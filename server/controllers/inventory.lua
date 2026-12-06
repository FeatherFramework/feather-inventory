InventoryControllers = {}

local function CarriedLoad(query,inventory,lock,returning)
  local load=NativeThrowableUnitStorage and NativeThrowableUnitStorage.Accounting(query,tonumber(inventory),lock)
    or (not NativeThrowableUnitStorage and {weight=0,counts={},rows={}})
  if not load then return nil end
  if returning then
    local found={}
    for _,row in ipairs(load.rows) do
      if returning[tonumber(row.id)]==true then
        found[tonumber(row.id)]=true
        load.weight=load.weight-row.weight
        local key=tostring(row.item_id);load.counts[key]=load.counts[key]-1
      end
    end
    for id,value in pairs(returning) do if value~=true or not found[id] then return nil end end
  end
  return load
end

local function RunMoveTransaction(body,metrics,context,scope)
  -- The runtime service is mandatory at StartAPI readiness. Legacy-only unit
  -- fixtures load this controller independently of the service graph.
  if InventoryMoveRecovery then return InventoryMoveRecovery.Run(body,metrics,context,scope) end
  return RunLegacyStyleTransaction(body,metrics,context)
end
local function RecoveryFailure(value)
  local code=type(value)=='table' and value.code
  if code=='move_recovery_pending' then return code,'Inventory is checking this transfer automatically. Please wait before trying again.' end
  if code=='move_recovery_unavailable' then return code,'Inventory is reconnecting. Please wait a moment.' end
end

local function NormalizeLockedItem(row)
  local metadata = {}
  if row.metadata and row.metadata ~= '' then
    local decoded, value = pcall(json.decode, row.metadata)
    if decoded and type(value) == 'table' then metadata = value end
  end
  return {
    id = tonumber(row.id),
    inventoryId = tonumber(row.inventory_id),
    slot = row.slot_index ~= nil and tonumber(row.slot_index) or nil,
    metadata = metadata,
    revision = tonumber(row.row_revision) or 0,
    equipmentSnapshot = row._equipmentVerified and { equipped = row._equipmentEquipped } or nil,
    definition = {
      id = tonumber(row.item_id), name = row.name,
      displayName = row.display_name, weight = tonumber(row.weight),
      description = row.description, usable = Boolean[row.usable] == true, categoryId = tonumber(row.category_id),
      type = row.type, maxQuantity = tonumber(row.max_quantity),
      maxStackSize = tonumber(row.max_stack_size),
      instanceMode = row.instance_mode or 'stack',
    }
  }
end

-- Internal normalizer for transaction-locked destruction snapshots.
InventoryControllers.NormalizeLockedItemSnapshot = NormalizeLockedItem

local function MutationContext(context, reason)
  local copy = {}
  for key, value in pairs(context or {}) do copy[key] = value end
  copy.reason = reason or copy.reason
  copy.resource = copy.resource or GetInvokingResource() or 'feather-inventory'
  return copy
end

local function ContextCanAccess(context, inventoryId, action, query)
  if not context or not context.actorSource then return true end
  local decision = InventoryAPI.CanAccessInventory(context.actorSource, inventoryId, action, context, query)
  return Result.IsOk(decision)
end

-- Update only the IDs validated under this transaction's locks. A chunk is
-- a SQL statement, never an independent commit. Any mismatch rolls all back.
local function UpdateLockedSlotRows(query, rows, fromInventory, fromSlot, toInventory, toSlot, metrics, scopeSourceSlot)
  local size = math.max(1, math.min(200,
    tonumber(Config.UpdateBatchSize) or 100))
  local seen = {}
  for _, row in ipairs(rows) do
    local id = tonumber(row.id)
    if not id or seen[id] then return false end
    seen[id] = true
  end
  if metrics then
    metrics.batchSize = size
    metrics.plannedRows = metrics.plannedRows + #rows
  end
  for first = 1, #rows, size do
    local last = math.min(first + size - 1, #rows)
    local placeholders, params = {}, { toInventory, toSlot, fromInventory }
    local sourcePredicate = ' WHERE `inventory_id`=?'
    if scopeSourceSlot ~= false then
      params[#params + 1] = fromSlot
      sourcePredicate = sourcePredicate .. ' AND `slot_index`=?'
    end
    for index = first, last do
      placeholders[#placeholders + 1] = '?'
      params[#params + 1] = tonumber(rows[index].id)
    end
    local changed = query(
      'UPDATE `inventory_items` SET `inventory_id`=?, `slot_index`=?, `row_revision`=`row_revision`+1' ..
      sourcePredicate .. ' AND `id` IN (' .. table.concat(placeholders, ',') .. ');', params)
    local affected = tonumber(changed and (changed.affectedRows or changed.affected_rows)) or 0
    if affected ~= last - first + 1 then return false end
  end
  return true
end

local function LockSlotPolicies(query, fromInventory, fromSlot, toInventory, toSlot)
  local firstInventory = math.min(tonumber(fromInventory), tonumber(toInventory))
  local secondInventory = math.max(tonumber(fromInventory), tonumber(toInventory))
  local sameInventory = firstInventory == secondInventory
  local inventoryRows = query(sameInventory
    and [[SELECT `id`, `max_weight`, `ignore_item_limit`, `max_slots`
      FROM `inventory` WHERE `id`=? FOR UPDATE;]]
    or [[SELECT `id`, `max_weight`, `ignore_item_limit`, `max_slots`
      FROM `inventory` WHERE `id` IN (?, ?) ORDER BY `id` FOR UPDATE;]],
    sameInventory and { firstInventory } or { firstInventory, secondInventory })
  if not inventoryRows or #inventoryRows ~= (sameInventory and 1 or 2) then
    return false, 'invalid_inventory', 'Inventory does not exist.'
  end

  local policies = {}
  for _, row in ipairs(inventoryRows) do policies[tonumber(row.id)] = row end
  for _, location in ipairs({ { fromInventory, fromSlot }, { toInventory, toSlot } }) do
    local capacity = tonumber(policies[tonumber(location[1])].max_slots) or tonumber(Config.maxItemSlots) or 0
    local slot = tonumber(location[2])
    if not slot or slot % 1 ~= 0 or slot < 0 or slot >= capacity then
      return false, 'invalid_slot', 'Invalid inventory compartment.'
    end
  end
  return policies
end

local function SlotMoveAcceptanceInTransaction(query, fromInventory, fromSlot, toInventory, toSlot, context)
  context = context or {}
  local policies, code, message = LockSlotPolicies(query, fromInventory, fromSlot, toInventory, toSlot)
  if not policies then return false, code, message end
  local allRows = query([[SELECT ii.`id`, ii.`inventory_id`, ii.`slot_index`, ii.`item_id`,
      ii.`metadata`, ii.`row_revision`, i.`name`, i.`display_name`, i.`weight`,
      i.`type`, i.`max_quantity`, i.`max_stack_size`, i.`instance_mode`
    FROM `inventory_items` ii INNER JOIN `items` i ON i.`id`=ii.`item_id`
    WHERE ii.`inventory_id` IN (?, ?) ORDER BY ii.`inventory_id`, ii.`id` FOR UPDATE;]],
    { math.min(tonumber(fromInventory), tonumber(toInventory)), math.max(tonumber(fromInventory), tonumber(toInventory)) })
  if type(allRows) ~= 'table' then return false, 'internal', 'Inventory state could not be read.' end
  local moving, occupant, foundExpected = {}, {}, context.expectedItemId == nil
  for _, row in ipairs(allRows) do
    if tostring(row.inventory_id) == tostring(fromInventory) and tonumber(row.slot_index) == tonumber(fromSlot) then
      moving[#moving + 1] = row
      if tonumber(row.id) == tonumber(context.expectedItemId) then foundExpected = true end
    elseif tostring(row.inventory_id) == tostring(toInventory) and tonumber(row.slot_index) == tonumber(toSlot) then
      occupant[#occupant + 1] = row
    end
  end
  if #moving == 0 or not foundExpected then return false, 'conflict', 'The source compartment changed.' end
  local merge = false
  if (context.autoMerge or context.mergeOnly) and #occupant > 0 then
    local sameDefinition = moving[1].instance_mode ~= 'unique'
    for _, row in ipairs(moving) do sameDefinition = sameDefinition and tostring(row.item_id) == tostring(moving[1].item_id) end
    for _, row in ipairs(occupant) do sameDefinition = sameDefinition and tostring(row.item_id) == tostring(moving[1].item_id) end
    local room = math.max(tonumber(occupant[1].max_stack_size) or 1, 1) - #occupant
    local amount = math.min(#moving, room, tonumber(context.mergeQuantity) or #moving)
    if sameDefinition and amount > 0 then
      local selected, compatibility = {}, {}
      for _, row in ipairs(occupant) do compatibility[#compatibility + 1] = row end
      for index = 1, amount do selected[index] = moving[index]; compatibility[#compatibility + 1] = moving[index] end
      if InventoryMetadata.RowsCompatible(compatibility) then moving, merge = selected, true end
    end
  end
  if context.mergeOnly and not merge then return false, 'conflict', 'The stacks cannot be merged.' end
  local crossInventory = tostring(fromInventory) ~= tostring(toInventory)
  if crossInventory then
    local function validate(inventoryId, arriving, leaving)
      if #arriving == 0 then return true end
      local excluded, remaining = {}, {}
      for _, row in ipairs(leaving) do excluded[tonumber(row.id)] = true end
      for _, row in ipairs(allRows) do
        if tostring(row.inventory_id) == tostring(inventoryId) and not excluded[tonumber(row.id)] then
          remaining[#remaining + 1] = row
        end
      end
      local carried=CarriedLoad(query,inventoryId,true)
      if not carried then return false,'internal','Carried equipment could not be read.' end
      for _,row in ipairs(carried.rows) do remaining[#remaining+1]=row end
      local restrictionRows = query('SELECT `item_id` FROM `inventory_blacklist` WHERE `inventory_id`=? ORDER BY `item_id` FOR UPDATE;', { inventoryId })
      if type(restrictionRows) ~= 'table' then return false, 'internal', 'Inventory restrictions could not be read.' end
      local restricted = {}
      for _, row in ipairs(restrictionRows) do restricted[tostring(row.item_id)] = true end
      return InventoryMutationMetrics.Measure(context._timing, 'planningMs',
        InventoryMovePlanner.ValidateArrivals, policies[tonumber(inventoryId)], remaining, arriving, restricted)
    end
    local accepted
    accepted, code, message = validate(toInventory, moving, merge and {} or occupant)
    if not accepted then return false, code, message end
    if not merge then
      accepted, code, message = validate(fromInventory, occupant, moving)
      if not accepted then return false, code, message end
    end
  end
  return true, nil, nil, moving, merge and {} or occupant, merge
end

function InventoryControllers.GetInventoryById(inventoryId, type)
  if type == nil then
    type = 'uuid'
  end

  local query = ''

  if type == 'id' then
    query = 'SELECT `id`, `uuid`, `max_weight`, `ignore_item_limit`, `name` FROM `inventory` WHERE `id` = ? LIMIT 1;'
  else
    query = 'SELECT `id`, `uuid`, `max_weight`, `ignore_item_limit`, `name` FROM `inventory` WHERE `uuid` = ? LIMIT 1;'
  end


  local result = DB.query(
    query, inventoryId)[1]
  if not result then
    return false, false, false, nil
  end
  return result.id, result.max_weight, result.ignore_item_limit, result.name
end

function InventoryControllers.GetInventoryLocationById(id, query)
  query = query or DefaultQuery
  local result = query(
    'SELECT `location` FROM `inventory` WHERE `id` = ? LIMIT 1;', { id })[1]
  if not result then
    return nil
  end
  return result.location
end

-- (§10.4 per-inventory capacity) How many compartments this inventory has.
-- `max_slots` is nullable and means "unset" rather than "zero", so a NULL
-- falls back to the Config default -- that's what keeps every pre-existing
-- inventory behaving exactly as before without a data migration.
--
-- Everything that allocates or bounds-checks a slot must resolve capacity
-- through here rather than reading Config.maxItemSlots directly, or a
-- larger container silently gets the default size at one call site and its
-- real size at another.
function InventoryControllers.GetInventoryCapacity(inventory)
  local result = DB.query('SELECT `max_slots` FROM `inventory` WHERE `id`=? LIMIT 1;', inventory)[1]
  local configured = result and tonumber(result.max_slots)
  return configured or tonumber(Config.maxItemSlots) or 0
end

-- (Carrying-line fix) This inventory's weight limit, NULL falling back to the
-- Config default -- same shape as GetInventoryCapacity above. Needed by the
-- client payload because the ledger's carrying line was rendering
-- "<weight> / <capacity> lb.", comparing total weight against the SLOT count.
--
-- A stored value of 0 means NO WEIGHT LIMIT, and is returned as-is. NULL
-- cannot carry that meaning because it already means "use the Config
-- default". Ground piles register as 0: nothing is doing the carrying, so
-- weight is meaningless for a heap on the floor, while slot and per-item
-- quantity limits still apply to it.
function InventoryControllers.GetInventoryWeightLimit(inventory)
  local result = DB.query('SELECT `max_weight` FROM `inventory` WHERE `id`=? LIMIT 1;', inventory)[1]
  local configured = result and tonumber(result.max_weight)
  return configured or tonumber(Config.maxWeight) or 0
end

function InventoryControllers.GetCustomInventoryById(key, id)
  local field = key..'_id'
  local result = DB.query('SELECT `id`, `uuid`, `max_weight`, `ignore_item_limit` FROM `inventory` WHERE `'..field..'` = ? LIMIT 1;', id)[1]

  if result == nil then
    return false, false, false
  end
  
  return result.id, result.uuid, result.max_weight, result.ignore_item_limit
end

function InventoryControllers.GetInventoryByCharacter(character, query)
  query = query or DefaultQuery
  local result = query(
        'SELECT `id`, `max_weight`, `ignore_item_limit`, `name` FROM `inventory` WHERE `character_id` = ? LIMIT 1;',
        { character })
      [1]
  if not result then
    return false, false, false, nil
  end
  return result.id, result.max_weight, result.ignore_item_limit, result.name
end

function InventoryControllers.InventoryItemCount(inventory, itemId)
  local result = DB.query('SELECT COUNT(id) FROM `inventory_items` WHERE `inventory_id`=? AND `item_id`=?',
    inventory, itemId)

  return result[1]["COUNT(id)"]
end

function InventoryControllers.GetInventoryItemById(id)
  local result = DB.query('SELECT `inventory_items`.`id`, `inventory_items`.`item_id`, `inventory_items`.`row_revision`, `inventory_items`.`updated_at`, `inventory_items`.`slot_index`, `items`.`display_name`, `items`.`name`, `items`.`description`, `items`.`usable`, `items`.`weight`, `items`.`category_id`, `items`.`max_quantity`, `items`.`max_stack_size`, `inventory_items`.`metadata` AS `metadata`, `inventory_items`.`inventory_id` FROM `inventory_items` INNER JOIN `items` ON `inventory_items`.`item_id` = `items`.`id` WHERE `inventory_items`.`id`=? GROUP BY `inventory_items`.`metadata`, `inventory_items`.`id`, `inventory_items`.`item_id`, `inventory_items`.`row_revision`, `inventory_items`.`slot_index`, `items`.`display_name`, `items`.`name`, `items`.`description`, `items`.`usable`, `items`.`weight`, `items`.`category_id`, `items`.`max_quantity`, `items`.`max_stack_size` LIMIT 1;', id)[1]

  if result == nil then
    return false
  end

  if result["metadata"] and result["metadata"] ~= nil then
    result["metadata"] = json.decode(result["metadata"])
  end

  return result
end

-- (INV-15-pattern) Same bug as InventoryItemCounts had: the unaliased
-- SUM(...) expression's actual returned column key is the full expression
-- text "SUM(`items`.`weight`)", not the bare "`items`.`weight`" this used
-- to index -- so this always fell through to `return 0`, silently making
-- InventoryCanHold's weight-limit check (INV-14) a no-op: it only ever saw
-- the new items' weight, never what the inventory already held. Explicit
-- `AS weight` fixes the mismatch.
function InventoryControllers.GetInventoryTotalWeight(inventory)
  local result = DB.query(
    'SELECT SUM(`items`.`weight`) AS `weight` FROM `items` INNER JOIN `inventory_items` ON `items`.`id`=`inventory_items`.`item_id` WHERE `inventory_items`.`inventory_id`=?',
    inventory)
  local carried=CarriedLoad(function(sql,params) return DB.query(sql,table.unpack(params)) end,inventory,false)
  if not carried then error('Carried equipment weight is unavailable.') end

  -- tonumber because a DECIMAL column can arrive as a STRING depending on the
  -- driver -- the same reason every read of characters.x/y/z is wrapped. Lua
  -- coerces strings in arithmetic but NOT in comparison, so an unguarded
  -- `weight > limit` would error rather than misbehave quietly.
  return (tonumber(result[1] and result[1].weight) or 0)+carried.weight
end

function InventoryControllers.GetInventoryItems(inventory)
  local items = DB.query( 'SELECT `inventory_items`.`id`, `inventory_items`.`row_revision`, `inventory_items`.`updated_at`, `inventory_items`.`slot_index`, `items`.`display_name`, `items`.`name`, `items`.`description`, `items`.`usable`, `items`.`weight`, `items`.`category_id`, `items`.`max_quantity`, `items`.`max_stack_size`, `inventory_items`.`metadata` AS `metadata` FROM `inventory_items` INNER JOIN `items` ON `inventory_items`.`item_id` = `items`.`id` WHERE `inventory_items`.`inventory_id` = ? GROUP BY `inventory_items`.`metadata`, `inventory_items`.`id`, `inventory_items`.`row_revision`, `inventory_items`.`slot_index`, `items`.`display_name`, `items`.`name`, `items`.`description`, `items`.`usable`, `items`.`weight`, `items`.`category_id`, `items`.`max_quantity`, `items`.`max_stack_size`;', inventory)
  for key, value in pairs(items) do
    if value["metadata"] and value["metadata"] ~= nil then
      items[key]["metadata"] = json.decode(value["metadata"])
    end
  end

  return items
end

-- Read both authoritative response inventories in one SQL request.
function InventoryControllers.GetInventoryItemsPair(sourceInventory, targetInventory)
  local rows = DB.query([[SELECT ii.`inventory_id`, ii.`id`, ii.`updated_at`, ii.`slot_index`,
      i.`display_name`, i.`name`, i.`description`, i.`usable`, i.`weight`, i.`category_id`,
      i.`max_quantity`, i.`max_stack_size`, ii.`metadata`
    FROM `inventory_items` ii INNER JOIN `items` i ON ii.`item_id`=i.`id`
    WHERE ii.`inventory_id` IN (?, ?) ORDER BY ii.`inventory_id`, ii.`id`;]], sourceInventory, targetInventory)
  local pair = { sourceItems = {}, targetItems = {} }
  for _, row in ipairs(rows) do
    local inventoryId = row.inventory_id
    row.inventory_id = nil
    if row.metadata ~= nil then row.metadata = json.decode(row.metadata) end
    if tostring(inventoryId) == tostring(sourceInventory) then pair.sourceItems[#pair.sourceItems + 1] = row end
    if tostring(inventoryId) == tostring(targetInventory) then pair.targetItems[#pair.targetItems + 1] = row end
  end
  return pair
end

function InventoryControllers.InventoryItemCounts(inventory)
  -- (INV-15) Explicit `AS count` -- the unaliased COUNT(...) expression's
  -- returned column key doesn't match the bracket-string ItemsAPI.
  -- InventoryHasItems used to index it by, so every lookup read nil.
  return DB.query(
    'SELECT `items`.`name`, COUNT(`items`.`name`) AS `count` FROM `inventory_items` INNER JOIN `items` ON `inventory_items`.`item_id`=`items`.`id` WHERE `inventory_items`.`inventory_id`=? GROUP BY `items`.`name`;',
    inventory)
end

function InventoryControllers.GetInventoryTotalItemCounts(inventory)
  return DB.query(
    'SELECT COUNT(`id`) AS `count` FROM `inventory_items` WHERE `inventory_id`=?;',
    inventory)
end


-- Set of compartment indices currently holding anything, as { [index] = true }.
--
-- Exposed separately from GetFreeSlot because a caller that places several
-- units before writing any of them (GrantItem batches one INSERT for the
-- whole grant) cannot re-query per unit -- the database still shows the
-- pre-grant state, so every lookup would hand back the same free slot. Such
-- a caller takes this set once and marks its own claims as it goes.
function InventoryControllers.GetOccupiedSlotSet(inventory)
  local used = DB.query(
    'SELECT DISTINCT `slot_index` FROM `inventory_items` WHERE `inventory_id`=? AND `slot_index` IS NOT NULL;',
    inventory)
  local occupied = {}
  for _, row in pairs(used) do
    occupied[tonumber(row.slot_index)] = true
  end
  return occupied
end

-- First compartment index in [0, capacity) not occupied by any item at all.
-- Safe only for callers that write each placement before asking again.
function InventoryControllers.GetFreeSlot(inventory, capacity)
  local occupied = InventoryControllers.GetOccupiedSlotSet(inventory)
  for i = 0, capacity - 1 do
    if not occupied[i] then
      return i
    end
  end
  return nil
end

-- One advisory read for SplitStack; the controller still revalidates under locks.
function InventoryControllers.GetSplitPreflight(inventory, sourceSlot)
  local rows = DB.query([[SELECT i.`max_slots`, ii.`slot_index`, COUNT(ii.`id`) AS quantity
    FROM `inventory` i LEFT JOIN `inventory_items` ii ON ii.`inventory_id`=i.`id`
    WHERE i.`id`=? GROUP BY i.`id`, i.`max_slots`, ii.`slot_index`;]], inventory)
  if not rows or #rows == 0 then return nil end
  local capacity = tonumber(rows[1].max_slots) or tonumber(Config.maxItemSlots) or 0
  local occupied, stackSize = {}, 0
  for _, row in ipairs(rows) do
    local slot = tonumber(row.slot_index)
    if slot then
      occupied[slot] = true
      if slot == tonumber(sourceSlot) then stackSize = tonumber(row.quantity) or 0 end
    end
  end
  local freeSlot
  for slot = 0, capacity - 1 do
    if not occupied[slot] then freeSlot = slot; break end
  end
  return {stackSize = stackSize, freeSlot = freeSlot}
end

-- Every row sharing an (inventory, slot) pair -- a whole compartment's stack,
-- since a slot can hold more than one unit of the same item.
function InventoryControllers.GetItemsInSlot(inventory, slot)
  return DB.query('SELECT `id` FROM `inventory_items` WHERE `inventory_id`=? AND `slot_index`=?;',
    inventory, slot)
end

function InventoryControllers.AreSlotsStackCompatible(fromInventory, fromSlot, toInventory, toSlot)
  local rows = DB.query([[SELECT `metadata` FROM `inventory_items`
    WHERE (`inventory_id`=? AND `slot_index`=?) OR (`inventory_id`=? AND `slot_index`=? )
    ORDER BY `inventory_id`, `slot_index`, `id`;]],
    fromInventory, fromSlot, toInventory, toSlot)
  return InventoryMetadata.RowsCompatible(rows or {})
end

-- (Capacity model) How many units of `itemId` sit in each compartment that
-- already holds it. This is a coarse capacity count; authoritative placement
-- separately applies metadata compatibility and may therefore require a new
-- compartment even when an incompatible stack has numeric room.
function InventoryControllers.GetItemStackCounts(inventory, itemId)
  return DB.query(
    'SELECT `slot_index`, COUNT(*) AS `count` FROM `inventory_items` WHERE `inventory_id`=? AND `item_id`=? AND `slot_index` IS NOT NULL GROUP BY `slot_index`;',
    inventory, itemId)
end

-- (Swap capacity math) What one compartment actually holds, grouped by item
-- definition: name, unit count, and the per-unit weight/quantity limit needed
-- to reason about moving the whole compartment somewhere else. GetItemsInSlot
-- returns bare row ids, which is enough to *move* a stack but not enough to
-- decide whether the destination can afford it.
--
-- Grouped rather than assumed single-item: authoritative placement only joins
-- matching definitions and metadata-compatible rows, but
-- nothing in the schema enforces that, and a mixed slot should be costed
-- correctly rather than silently mis-costed off its first row.
function InventoryControllers.GetSlotItemBreakdown(inventory, slot)
  return DB.query([[
    SELECT `items`.`id` AS `item_id`, `items`.`name`, `items`.`weight`,
           `items`.`max_quantity`, `items`.`max_stack_size`, COUNT(*) AS `count`
    FROM `inventory_items`
    INNER JOIN `items` ON `items`.`id` = `inventory_items`.`item_id`
    WHERE `inventory_items`.`inventory_id`=? AND `inventory_items`.`slot_index`=?
    GROUP BY `items`.`id`, `items`.`name`, `items`.`weight`, `items`.`max_quantity`,
             `items`.`max_stack_size`;
  ]], inventory, slot)
end

-- (Stack merge) Moves `quantity` rows from one compartment into another,
-- across inventories if needed, leaving the remainder behind. MoveSlotItems
-- relocates a whole compartment and SplitSlotItems is same-inventory only;
-- this is the general partial move both of those are special cases of.
--
-- Rows are re-read from the source slot rather than taken from a caller's
-- list, and each UPDATE is scoped by the source inventory_id, so a row that
-- isn't actually there can't be pulled in by naming its id.
-- Returns the count moved and the instance ids that moved. The ids matter:
-- this is the stack-merge path, and it is the caller's only way to announce
-- what happened -- see the ItemMoved emit in the MoveItem RPC.
function InventoryControllers.MoveSlotItemsPartial(fromInventory, fromSlot, toInventory, toSlot, quantity, context)
  local wanted = math.floor(tonumber(quantity) or 0)
  if wanted < 1 then return 0, {} end
  context = MutationContext(context, 'slot_merge')
  context.mergeOnly, context.mergeQuantity = true, wanted
  local moved, code, _, ids = InventoryControllers.MoveSlotItems(fromInventory, fromSlot, toInventory, toSlot, context)
  return moved and #ids or 0, moved and ids or {}, not moved and code or nil
end

-- (Capacity model) Number of distinct compartments in use, regardless of what
-- or how much is in them. Note this counts *slots*, not units -- an inventory
-- holding 20 apples in one compartment occupies 1 slot, not 20. Conflating
-- those two is what made GrantItem reject grants into a nearly-empty book.
function InventoryControllers.GetOccupiedSlotCount(inventory)
  local result = DB.query(
    'SELECT COUNT(DISTINCT `slot_index`) AS `count` FROM `inventory_items` WHERE `inventory_id`=? AND `slot_index` IS NOT NULL;',
    inventory)
  if not result[1] or not result[1].count then
    return 0
  end
  return tonumber(result[1].count) or 0
end

-- Steampunk ledger drag-and-drop: moves every row in (fromInventory, fromSlot)
-- to (toInventory, toSlot). If toSlot is already occupied, swaps -- the
-- occupant's rows move to (fromInventory, fromSlot) instead of being
-- displaced silently. Matches the design's "drop on empty moves, drop on
-- occupied swaps," and moves the whole compartment's stack at once.
--
-- Dragging is always all-or-nothing; peeling part of a stack off is the
-- explicit Split action instead (SplitSlotItems below, driven by the
-- context menu's quantity prompt).
-- Steampunk ledger drag-and-drop: moves every row in (fromInventory, fromSlot)
-- to (toInventory, toSlot). If toSlot is already occupied, swaps -- the
-- occupant's rows move to (fromInventory, fromSlot) instead of being
-- displaced silently.
--
-- (Weapons review #7) Now ATOMIC. This used to issue N independent UPDATEs:
-- first relocating the occupant to the source slot, then the moving stack to
-- the target. A failure between those two loops left the occupant already
-- moved and the moving stack not -- BOTH stacks in the source compartment and
-- the target empty. Nothing is lost, but the placement is corrupt and no
-- retry repairs it. One transaction makes it all-or-nothing, and the rows are
-- locked so a concurrent move cannot interleave with the swap.
--
-- Guards receive the locked row snapshot, so they run inside the transaction
-- without re-querying the locked item through another connection.
function InventoryControllers.MoveSlotItems(fromInventory, fromSlot, toInventory, toSlot, context, probe)
  local crossInventory = tostring(fromInventory) ~= tostring(toInventory)
  context = MutationContext(context, context and context.reason or 'slot_move')
  if probe then context._moveProbeConnection = probe.captureConnection end
  local movedRows, occupantRows = {}, {}
  local movedFacts, occupantFacts = {}, {}
  local failureCode, failureMessage

  local executed, committed = RunMoveTransaction(function(query)
    if not ContextCanAccess(context, fromInventory, InventoryAPI.AccessModes.REMOVE, query)
      or (crossInventory and not ContextCanAccess(context, toInventory, InventoryAPI.AccessModes.INSERT, query)) then
      return false
    end
    -- Lock policy rows first, then all item rows in inventory/id order. This
    -- matches the capacity pipeline and prevents lock-order inversion between
    -- swaps and grants/transfers.
    local accepted, code, message, moving, occupant, merge = SlotMoveAcceptanceInTransaction(
      query, fromInventory, fromSlot, toInventory, toSlot, context)
    if not accepted then
      failureCode, failureMessage = code, message
      return false
    end
    if probe and not probe.current() then
      failureCode, failureMessage = 'stale_session', 'The probe character session changed.'
      return false
    end
    if probe and (#moving ~= 1 or #occupant ~= 0) then
      failureCode, failureMessage = 'conflict', 'The probe requires one source item and an empty destination slot.'
      return false
    end

    if merge then context.reason = 'slot_merge' end

    -- A same-inventory rearrangement also advances row_revision. Native-owned
    -- and equipped instances need the same guards as a cross-inventory move,
    -- including the destination occupant of a swap, before either row changes.
    do
      local guardedRows = {}
      for _, row in ipairs(moving) do guardedRows[#guardedRows + 1] = row end
      for _, row in ipairs(occupant or {}) do guardedRows[#guardedRows + 1] = row end
      if not InventoryMutationMetrics.Measure(context._timing, 'guardSnapshotMs',
        GuardsAPI.PrepareMoveSnapshots, query, guardedRows) then return false end
    end

    for _, row in ipairs(moving) do
      do
        local allowed = InventoryMutationMetrics.Measure(context._timing, 'guardMs',
          GuardsAPI.CanMoveInstanceSnapshot, NormalizeLockedItem(row), context)
        if not allowed then return false end
      end
      movedFacts[tonumber(row.id)] = {
        definitionId = tonumber(row.item_id), revision = (tonumber(row.row_revision) or 0) + 1, metadata=row.metadata,
        fromSlot = tonumber(fromSlot), toSlot = tonumber(toSlot) }
    end
    local swapContext = MutationContext(context, 'slot_swap')
    for _, row in ipairs(occupant or {}) do
      do
        local allowed = InventoryMutationMetrics.Measure(context._timing, 'guardMs',
          GuardsAPI.CanMoveInstanceSnapshot, NormalizeLockedItem(row), swapContext)
        if not allowed then return false end
      end
      occupantFacts[tonumber(row.id)] = {
        definitionId = tonumber(row.item_id), revision = (tonumber(row.row_revision) or 0) + 1, metadata=row.metadata,
        fromSlot = tonumber(toSlot), toSlot = tonumber(fromSlot) }
    end

    if not UpdateLockedSlotRows(query, occupant or {}, toInventory, toSlot, fromInventory, fromSlot, context._timing)
      or not UpdateLockedSlotRows(query, moving, fromInventory, fromSlot, toInventory, toSlot, context._timing) then
      failureCode, failureMessage = 'conflict', 'The inventory changed; try again.'
      return false
    end
    for _, row in ipairs(occupant or {}) do
      occupantRows[#occupantRows + 1] = tonumber(row.id)
    end

    for _, row in ipairs(moving) do
      movedRows[#movedRows + 1] = tonumber(row.id)
    end

    return true
  end, context._timing, context,{sourceInventory=fromInventory,targetInventory=toInventory,result=function()
    return {kind='slot_move',movedIds=movedRows,swappedIds=occupantRows,facts=movedFacts,swapFacts=occupantFacts}
  end})

  if not executed or committed ~= true then
    local code,message=RecoveryFailure(committed)
    if code then return false,code,message end
    if not executed and TransactionAPI.IsUnknownProviderFailure(committed) then
      return false,'transaction_outcome_unknown','Transfer outcome is unknown; do not retry until independently verified.'
    end
    return false, failureCode or 'conflict', failureMessage or 'The inventory changed; try again.'
  end

  local eventStarted = context._timing and GetGameTimer()
  for _, id in ipairs(movedRows) do
    GuardsAPI.EmitItemMoved(id, fromInventory, toInventory, context, movedFacts[id])
  end
  local swapContext = MutationContext(context, 'slot_swap')
  for _, id in ipairs(occupantRows) do
    GuardsAPI.EmitItemMoved(id, toInventory, fromInventory, swapContext, occupantFacts[id])
  end
  if eventStarted then context._timing.eventEmissionMs = InventoryMutationMetrics.Elapsed(eventStarted) end

  return #movedRows > 0, nil, nil, movedRows
end

-- (§10.1 split stack) The partial form of MoveSlotItems: peels `quantity`
-- units out of (inventory, fromSlot) into (inventory, toSlot) and leaves the
-- remainder where it was. Same-inventory only -- splitting across inventories
-- would be a capacity-affecting transfer and belongs on the MoveItem path
-- (EvaluateSlotMove), not here.
--
-- Rows are re-read from the slot rather than taken from a client-supplied
-- list, and the UPDATE is scoped by `inventory_id` as well as `id`, so a row
-- that isn't actually in this inventory can't be dragged in by naming its id.
function InventoryControllers.SplitSlotItems(inventory, fromSlot, toSlot, quantity, context)
  local wanted = math.floor(tonumber(quantity) or 0)
  if wanted < 1 then return 0 end
  context = MutationContext(context, 'slot_split')
  local moved = 0
  local movedFacts = {}

  local executed, committed = RunMoveTransaction(function(query)
    if not ContextCanAccess(context, inventory, InventoryAPI.AccessModes.REMOVE, query) then return false end
    if not LockSlotPolicies(query, inventory, fromSlot, inventory, toSlot) then return false end
    local source = query(
      'SELECT `id`, `item_id`, `row_revision` FROM `inventory_items` WHERE `inventory_id`=? AND `slot_index`=? ORDER BY `id` FOR UPDATE;',
      { inventory, fromSlot })
    local target = query(
      'SELECT `id` FROM `inventory_items` WHERE `inventory_id`=? AND `slot_index`=? ORDER BY `id` FOR UPDATE;',
      { inventory, toSlot })

    -- Revalidate the UI preflight at commit time: the source must still have
    -- a remainder and the destination compartment must still be free.
    if not source or wanted >= #source or (target and #target > 0) then
      return false
    end

    local selected = {}
    for index = 1, wanted do selected[index] = source[index] end
    if not UpdateLockedSlotRows(query, selected, inventory, fromSlot, inventory, toSlot, context._timing) then
      return false
    end
    for index = 1, wanted do
      moved = moved + 1
      movedFacts[#movedFacts + 1] = {
        instanceId = tonumber(source[index].id),
        definitionId = tonumber(source[index].item_id),
        revision = (tonumber(source[index].row_revision) or 0) + 1,
        fromSlot = tonumber(fromSlot), toSlot = tonumber(toSlot),
      }
    end
    return true
  end, context._timing, context,{sourceInventory=inventory,targetInventory=inventory,result=function()
    return {kind='slot_split',movedCount=moved,facts=movedFacts}
  end})

  if not executed or committed ~= true then
    local code=RecoveryFailure(committed)
    if code then return 0,code end
    if not executed and TransactionAPI.IsUnknownProviderFailure(committed) then return 0,'transaction_outcome_unknown' end
    return 0
  end
  local eventStarted = context._timing and GetGameTimer()
  for _, fact in ipairs(movedFacts) do
    GuardsAPI.EmitItemMoved(fact.instanceId, inventory, inventory, context, fact)
  end
  if eventStarted then context._timing.eventEmissionMs = InventoryMutationMetrics.Elapsed(eventStarted) end
  return moved
end

-- Metadata lives entirely on `inventory_items.metadata` -- a versioned JSON
-- document with compare-and-set on `row_revision`. The old flat key/value
-- table is neither read nor written here, and this resource no longer uses
-- its name anywhere: the payload field the ledger reads is `metadata`, not
-- the `item_metadata` alias it carried while both existed.
--
-- The table itself is being removed at its source -- `feather-recipe` stops
-- creating it -- rather than dropped from here. See MASTER_PLAN §6.2.

-- (Drop bugfix) inventory_blacklist has no `id` column at all -- its
-- primary key is the composite (inventory_id, item_id) -- so this query
-- always errored outright ("Unknown column 'id' in 'SELECT'"). Masked until
-- now because every caller reached this through InventoryCanHold, which
-- always rejected one step earlier for an unrelated reason (see
-- InventoryCanHoldById's comment) and never actually got this far.
function InventoryControllers.IsItemRestricted(inventory, itemId)
  local result = DB.query("SELECT `inventory_id` FROM `inventory_blacklist` WHERE `inventory_id`=? AND `item_id`=?",
    inventory, itemId)
  if not result[1] then
    return false
  end
  return true
end

function InventoryControllers.UpdateRestrictedItems(inventory, items)
  local restrictedNames = {}
  for _, itemName in pairs(items or {}) do
    restrictedNames[tostring(itemName)] = true
  end

  local result = DB.query(
    "SELECT `inventory_blacklist`.`inventory_id`, `inventory_blacklist`.`item_id`, `items`.`name` FROM `inventory_blacklist` INNER JOIN `items` ON `items`.`id`=`inventory_blacklist`.`item_id` WHERE `inventory_blacklist`.`inventory_id`=?;",
    inventory)

  -- Add Restricted Items
  for _, item in pairs(items or {}) do
    local itemId = ItemControllers.GetItemByName(item)
    if itemId then
      DB.exec('INSERT IGNORE INTO `inventory_blacklist` (`inventory_id`, `item_id`) VALUES (?,?);',
        inventory, itemId)
    else
      warn(('Cannot blacklist unknown item definition %s for inventory %s.')
        :format(tostring(item), tostring(inventory)))
    end
  end

  -- Remove no longer restricted items. The registration input is an array,
  -- while TableContains expects a key-indexed table. Use the explicit name
  -- set above so an existing restriction survives idempotent re-registration.
  for _, item in pairs(result or {}) do
    if not restrictedNames[tostring(item.name)] then
      DB.exec('DELETE FROM `inventory_blacklist` WHERE `inventory_id`=? AND `item_id`=?',
        item.inventory_id, item.item_id)
    end
  end
end


------------------------------------------------------------------
-- In-transaction capacity evaluation (Weapons review #7)
------------------------------------------------------------------
--
-- EvaluateInventoryAcceptance and friends use DB.query, which runs
-- on a DIFFERENT connection from an open transaction. Calling one while
-- holding row locks blocks on those locks forever -- the transaction would be
-- waiting on itself. So an in-transaction capacity check has to be expressed
-- against the transaction's own `query` function, which is what this is.
--
-- Same rules as EvaluateInventoryAcceptance: blacklist, per-item quantity
-- cap, slot capacity accounting for stacking, and weight. Kept deliberately
-- close to it in shape so the two stay comparable when either changes.
--
-- @param query The transaction-bound query function
-- @param inventory Raw inventory.id
-- @param checkItems { { item = name, quantity = n }, ... }
-- @param lockedDefinition Optional complete item definition locked in this transaction
-- @return true, nil, nil, slot capacity and locked occupied rows on success;
-- false, code, message on refusal
--
function InventoryControllers.AcceptanceInTransaction(query, inventory, checkItems, returningCarriedIds, lockedDefinition)
  local invRows = query(
    'SELECT `max_weight`, `ignore_item_limit`, `max_slots` FROM `inventory` WHERE `id`=? FOR UPDATE;',
    { inventory })
  local inv = invRows and invRows[1]
  if not inv then
    return false, 'invalid_inventory', 'Inventory does not exist.'
  end

  local ignoreLimits = Boolean[inv.ignore_item_limit] == true
  local capacity = tonumber(inv.max_slots) or tonumber(Config.maxItemSlots) or 0
  local weightLimit = tonumber(inv.max_weight) or tonumber(Config.maxWeight) or 0

  -- Lock every occupied compartment so a concurrent transfer cannot claim the
  -- same free slots between this read and our writes. This lock is the entire
  -- reason two concurrent transfers can no longer both pass the pre-check.
  local occupiedRows = query([[
    SELECT `slot_index`, `item_id`, `metadata`
    FROM `inventory_items`
    WHERE `inventory_id`=? AND `slot_index` IS NOT NULL
    ORDER BY `slot_index`, `id` FOR UPDATE;
  ]], { inventory }) or {}

  local occupied, stackRoom = {}, {}
  for _, row in ipairs(occupiedRows) do
    local slot = tonumber(row.slot_index)
    occupied[slot] = true
    local key = tostring(row.item_id)
    stackRoom[key] = stackRoom[key] or {}
    stackRoom[key][slot] = (stackRoom[key][slot] or 0) + 1
  end

  local freeSlots = 0
  for index = 0, capacity - 1 do
    if not occupied[index] then
      freeSlots = freeSlots + 1
    end
  end

  local totalWeightRows = query(
    'SELECT COALESCE(SUM(i.`weight`), 0) AS `weight` FROM `inventory_items` ii INNER JOIN `items` i ON i.`id`=ii.`item_id` WHERE ii.`inventory_id`=?;',
    { inventory })
  local currentWeight = tonumber(totalWeightRows and totalWeightRows[1] and totalWeightRows[1].weight) or 0
  -- Internal return composition excludes exactly the returning private rows
  -- before adding them below. This prevents charging carried weight twice.
  local carried=CarriedLoad(query,inventory,true,returningCarriedIds)
  if not carried then return false,'internal','Carried equipment could not be read.' end
  currentWeight=currentWeight+carried.weight
  local addedWeight = 0

  for _, entry in ipairs(checkItems) do
    local def = lockedDefinition and lockedDefinition.name == entry.item and lockedDefinition
    if not def then
      local defRows = query(
        'SELECT `id`, `max_quantity`, `max_stack_size`, `weight`, `instance_mode` FROM `items` WHERE `name`=? LIMIT 1;',
        { entry.item })
      def = defRows and defRows[1]
    end
    if not def then
      return false, 'invalid_item', 'Item does not exist.'
    end

    local restricted = query(
      'SELECT `inventory_id` FROM `inventory_blacklist` WHERE `inventory_id`=? AND `item_id`=? LIMIT 1;',
      { inventory, def.id })
    if restricted and restricted[1] then
      return false, 'item_restricted', 'Item is restricted.'
    end

    local quantity = tonumber(entry.quantity) or 0

    if not ignoreLimits then
      local heldRows = query(
        'SELECT COUNT(`id`) AS `count` FROM `inventory_items` WHERE `inventory_id`=? AND `item_id`=?;',
        { inventory, def.id })
      local held = tonumber(heldRows and heldRows[1] and heldRows[1].count) or 0
      held=held+(carried.counts[tostring(def.id)] or 0)
      if (held + quantity) > (tonumber(def.max_quantity) or 0) then
        return false, 'item_limit', 'Max Quantity Exceeded.'
      end
    end

    local stackSize = math.max(tonumber(def.max_stack_size) or 1, 1)
    local room = 0
    if def.instance_mode ~= 'unique' then
      for _, used in pairs(stackRoom[tostring(def.id)] or {}) do
        if used < stackSize then
          room = room + (stackSize - used)
        end
      end
    end

    local overflow = quantity - room
    if overflow > 0 then
      local needed = math.ceil(overflow / stackSize)
      if needed > freeSlots then
        return false, 'inventory_full', 'Inventory has no available slots.'
      end
      freeSlots = freeSlots - needed
    end

    addedWeight = addedWeight + ((tonumber(def.weight) or 0) * quantity)
  end

  if weightLimit > 0 and (currentWeight + addedWeight) > weightLimit then
    return false, 'weight_limit', 'Max Weight Exceeded.'
  end

  return true, nil, nil, capacity, occupiedRows
end

-- (INV-01 root cause / INV-09) Previously moved every item by raw id with
-- no check that it actually belonged to sourceInventory -- a caller could
-- name any inventory_items.id and pull it out of wherever it actually
-- lived, regardless of sourceInventory. Membership is now verified here so
-- every caller (RPC handlers, GiveItem, any future resource) gets this for
-- free, not just the one call site that happened to get patched. This also
-- fixes the nested-loop bug that fired ItemRemoved/ItemAdded #items^2
-- times instead of once per moved item.
-- (INV-01 root cause / INV-09) Verifies every item actually belongs to
-- sourceInventory before moving it, so a caller cannot name an arbitrary
-- inventory_items.id and pull it out of wherever it really lives.
--
-- (Weapons review #7) Now ATOMIC, with capacity evaluated INSIDE the
-- transaction against locked rows. Previously the capacity check ran before
-- the loop and outside any transaction, so two concurrent transfers could
-- both pass the same pre-check and together overfill the destination. The
-- per-item UPDATEs were also independent, so a failure partway left some
-- items moved and some not.
--
function InventoryControllers.NormalizeMoveItemIds(items)
  if type(items) ~= 'table' then return nil end
  local requested = {}
  local seen = {}
  for _, item in pairs(items) do
    local id = tonumber(type(item) == 'table' and item.id or item)
    if not id or id < 1 or id % 1 ~= 0 or seen[id] then return nil end
    seen[id] = true
    requested[#requested + 1] = id
  end
  if #requested == 0 then return nil end
  table.sort(requested)
  return requested
end

function InventoryControllers.MoveInventoryItems(sourceInventory, targetInventory, items, context)
  context = MutationContext(context, context and context.reason or 'move')
  local metrics = context._timing
  local ownsMetrics = not metrics
  metrics = metrics or InventoryMutationMetrics.Begin('move_items', context.traceId)
  context._timing = metrics
  if metrics then
    metrics.reason = context.reason
    if ownsMetrics then metrics.scope = 'controller' end
  end
  local function respond(payload)
    if ownsMetrics then return InventoryMutationMetrics.Finish(metrics, payload) end
    return payload
  end
  local function readPair()
    -- Take All performs one fresh, access-checked pair read at its RPC boundary.
    if context.deferResponseReads then return {} end
    return InventoryMutationMetrics.Measure(metrics, 'responseReadMs', function()
      return InventoryControllers.GetInventoryItemsPair(sourceInventory, targetInventory)
    end)
  end
  local requested = InventoryControllers.NormalizeMoveItemIds(items)
  if not requested then
    return respond({ error = true, code = 'invalid_input', message = 'Unique valid item references are required.' })
  end

  local failureCode, failureMessage
  local moved = {}
  local acceptedIds, skippedCount = {}, 0
  local skippedMessage
  local deletedContainer

  local executed, committed = RunMoveTransaction(function(query)
    -- Match slot moves' policy-before-item lock order, including both sides.
    -- Grants into either inventory cannot reserve capacity while this move
    -- is planning/writing its groups.
    local policyRows = query(
      'SELECT `id`, `max_weight`, `ignore_item_limit`, `max_slots` FROM `inventory` WHERE `id` IN (?, ?) ORDER BY `id` FOR UPDATE;',
      { sourceInventory, targetInventory })
    local expectedPolicies = tostring(sourceInventory) == tostring(targetInventory) and 1 or 2
    if not policyRows or #policyRows ~= expectedPolicies then
      failureCode, failureMessage = 'invalid_inventory', 'Inventory does not exist.'
      return false
    end
    if context.deleteSource then
      local lifecycleRows = query(
        'SELECT `id`, `uuid`, `location` FROM `inventory` WHERE `id`=? FOR UPDATE;', { sourceInventory })
      local lifecycle = lifecycleRows and lifecycleRows[1]
      if not lifecycle or lifecycle.location ~= context.deleteSource.expectedLocation
        or lifecycle.location == 'character' or lifecycle.location == 'ground' then
        failureCode, failureMessage = 'denied', 'Source container owner domain does not match.'
        return false
      end
      deletedContainer = lifecycle
    end
    if not ContextCanAccess(context, sourceInventory, InventoryAPI.AccessModes.REMOVE, query)
      or (not context.allowTargetInsert
        and not ContextCanAccess(context, targetInventory, InventoryAPI.AccessModes.INSERT, query)) then
      failureCode, failureMessage = 'denied', 'Inventory access changed before the move committed.'
      return false
    end
    -- Lock the rows being moved and confirm membership under that lock, so a
    -- concurrent transfer cannot move them out from under this one between
    -- the check and the write. Batched into one IN (...) query instead of one
    -- SELECT per item: for a 20-item move this alone removes ~19 round trips,
    -- each of which costs real wall-clock time while the transaction holds
    -- row locks -- that's what turned small moves into multi-second commits.
    local lockPlaceholders = {}
    for i = 1, #requested do lockPlaceholders[i] = '?' end
    local lockedRows = query([[
      SELECT ii.`id`, ii.`inventory_id`, ii.`slot_index`, ii.`item_id`,
             ii.`metadata`, ii.`row_revision`, i.`name`, i.`display_name`,
             i.`weight`, i.`type`, i.`max_quantity`, i.`max_stack_size`,
             i.`instance_mode`
      FROM `inventory_items` ii INNER JOIN `items` i ON i.`id` = ii.`item_id`
      WHERE ii.`id` IN (]] .. table.concat(lockPlaceholders, ',') .. [[) ORDER BY ii.`id` FOR UPDATE;
    ]], requested)
    local rowsById = {}
    for _, row in ipairs(lockedRows or {}) do
      rowsById[tonumber(row.id)] = row
    end

    for _, id in ipairs(requested) do
      local row = rowsById[id]
      if not row or tostring(row.inventory_id) ~= tostring(sourceInventory) then
        failureCode, failureMessage = 'not_found', 'One or more items are not in the source inventory.'
        return false
      end
    end
    if not InventoryMutationMetrics.Measure(metrics, 'guardSnapshotMs',
      GuardsAPI.PrepareMoveSnapshots, query, lockedRows) then
      failureCode, failureMessage = 'denied', 'Equipment state could not be verified.'
      return false
    end

    local candidates = {}
    for _, id in ipairs(requested) do
      local row = rowsById[id]
      local allowed, reason = InventoryMutationMetrics.Measure(metrics, 'guardMs',
        GuardsAPI.CanMoveInstanceSnapshot, NormalizeLockedItem(row), context)
      if not allowed then
        if not context.takeWhatFits then
          failureCode, failureMessage = 'denied', reason or 'That item cannot be moved right now.'
          return false
        end
        skippedCount = skippedCount + 1
        skippedMessage = skippedMessage or reason or 'That item cannot be moved right now.'
      else
        candidates[#candidates + 1] = row
      end
    end

    local targetPolicy
    for _, policy in ipairs(policyRows) do
      if tostring(policy.id) == tostring(targetInventory) then targetPolicy = policy end
    end
    -- One current locking read supplies weight, quantity, occupancy and stack
    -- metadata. Include unplaced rows in weight and quantity totals.
    local targetRows = query([[
      SELECT ii.`id`, ii.`slot_index`, ii.`item_id`, ii.`metadata`, i.`weight`
      FROM `inventory_items` ii INNER JOIN `items` i ON i.`id`=ii.`item_id`
      WHERE ii.`inventory_id`=? ORDER BY ii.`id` FOR UPDATE;
    ]], { targetInventory })
    local restrictionRows = query(
      'SELECT `item_id` FROM `inventory_blacklist` WHERE `inventory_id`=? ORDER BY `item_id` FOR UPDATE;',
      { targetInventory })
    if type(targetRows) ~= 'table' or type(restrictionRows) ~= 'table' then
      failureCode, failureMessage = 'internal', 'Inventory state could not be read.'
      return false
    end
    local carried=CarriedLoad(query,targetInventory,true)
    if not carried then failureCode,failureMessage='internal','Carried equipment could not be read.';return false end
    for _,row in ipairs(carried.rows) do targetRows[#targetRows+1]=row end
    local restricted = {}
    for _, row in ipairs(restrictionRows) do restricted[tostring(row.item_id)] = true end
    local plan, code, message = InventoryMutationMetrics.Measure(metrics, 'planningMs',
      InventoryMovePlanner.Plan, targetPolicy, targetRows, candidates, restricted, context.takeWhatFits)
    if not plan then failureCode, failureMessage = code, message; return false end
    if skippedCount > 0 then plan.skipReasons.denied = skippedCount end
    acceptedIds, skippedCount = plan.ids, skippedCount + plan.skipped
    local writeGroups = plan.groups
    if metrics then metrics.skippedRows = skippedCount; metrics.skipReasons = plan.skipReasons end
    for _, id in ipairs(acceptedIds) do
      local row = rowsById[id]
      moved[id] = { definitionId = tonumber(row.item_id), revision = (tonumber(row.row_revision) or 0) + 1, metadata=row.metadata }
    end

    local plannedSlots = {}
    for slot in pairs(writeGroups) do plannedSlots[#plannedSlots + 1] = slot end
    if metrics then metrics.destinationGroups = #plannedSlots end
    table.sort(plannedSlots)
    if context.reason == 'give' and context.targetSource then
      local recipient = InventoryIdentity.GetCharacter(context.targetSource)
      if not recipient or not recipient.char or recipient.char.id ~= context.targetCharacterId
          or not IsWithinGiveDistance(context.actorSource, context.targetSource) then
        failureCode, failureMessage = 'denied', 'Recipient is no longer available nearby.'
        return false
      end
    end
    for _, slot in ipairs(plannedSlots) do
      -- IDs were locked and checked against sourceInventory above. Source
      -- rows may be unplaced, so these groups intentionally do not require
      -- a common original slot. Membership remains scoped on every UPDATE.
      if not UpdateLockedSlotRows(query, writeGroups[slot], sourceInventory, nil,
        targetInventory, slot, metrics, false) then
        failureCode, failureMessage = 'conflict', 'The inventory changed; try again.'
        return false
      end
    end

    if context.deleteSource then
      local remaining = query(
        'SELECT `id` FROM `inventory_items` WHERE `inventory_id`=? ORDER BY `id` FOR UPDATE;', { sourceInventory })
      if remaining and #remaining > 0 then
        failureCode, failureMessage = 'conflict', 'Source container changed during recovery.'
        return false
      end
      local deleted = query('DELETE FROM `inventory` WHERE `id`=? AND `location`=?;',
        { sourceInventory, context.deleteSource.expectedLocation })
      local affected = tonumber(deleted and (deleted.affectedRows or deleted.affected_rows)) or 0
      if affected ~= 1 then
        failureCode, failureMessage = 'conflict', 'Source container changed during recovery.'
        return false
      end
    end

    return true
  end, metrics, context,{sourceInventory=sourceInventory,targetInventory=targetInventory,result=function()
    return {kind='item_move',movedIds=acceptedIds,facts=moved,skippedCount=skippedCount,
      sourceDeleted=context.deleteSource~=nil,deletedContainer=deletedContainer,deleteReason=context.deleteSource and context.deleteSource.reason,reason=context.reason}
  end})

  if not executed or committed ~= true then
    local code,message=RecoveryFailure(committed)
    if code then return respond({error=true,code=code,outcome=committed.outcome,retrySafe=false,message=message}) end
    if not executed and TransactionAPI.IsUnknownProviderFailure(committed) then
      return respond({error=true,code='transaction_outcome_unknown',outcome='unknown',retrySafe=false,
        message='Transfer outcome is unknown; do not retry until independently verified.'})
    end
    local payload = readPair()
    payload.error, payload.code = true, failureCode or 'internal'
    payload.message = failureMessage or 'Items could not be moved.'
    return respond(payload)
  end

  local eventStarted = metrics and GetGameTimer()
  for _, id in ipairs(acceptedIds) do
    local entry = moved[id] or {}
    GuardsAPI.EmitItemMoved(id, sourceInventory, targetInventory, context, entry)
  end

  if context.deleteSource and deletedContainer then
    TriggerEvent('Feather:Inventory:ContainerDeleted', {
      inventoryId = tonumber(sourceInventory),
      uuid = deletedContainer.uuid,
      location = deletedContainer.location,
      reason = context.deleteSource.reason,
      resource = context.resource,
      recoveredToInventoryId = tonumber(targetInventory),
    })
  end
  if eventStarted then metrics.eventEmissionMs = (metrics.eventEmissionMs or 0) + InventoryMutationMetrics.Elapsed(eventStarted) end

  local payload = readPair()
  payload.movedCount, payload.skippedCount = #acceptedIds, skippedCount
  if skippedCount > 0 then
    payload.skipReason=skippedMessage
    -- Greedy moves may commit zero rows without being transaction errors.
    -- Preserve the guard's actionable reason instead of presenting silent success.
    payload.message = ('Moved %d; skipped %d. %s'):format(#acceptedIds, skippedCount,
      skippedMessage or 'Some items could not be moved because of inventory restrictions or capacity.')
  end
  return respond(payload)
end
