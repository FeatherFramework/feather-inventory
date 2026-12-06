CharacterStackExchange = {}

local ready = false
local version = 1
local roles = { 'inputs', 'outputs', 'required' }
local ordinaryAmmo = { ammo_revolver_regular=true, ammo_revolver_split_point=true }
local fields = { operationId=true, characterId=true, source=true, sessionId=true,
    inputs=true, outputs=true, required=true }

local function Integer(value, minimum, maximum)
    return type(value) == 'number' and value % 1 == 0 and value >= minimum and value <= maximum
end

local function Identifier(value, maximum)
    return type(value) == 'string' and #value <= maximum and value:match('^[%w_.-]+$') ~= nil
end

local function Normalize(request)
    if type(request) ~= 'table' or not Identifier(request.operationId, 96)
        or not Integer(request.source, 1, 2147483647) then return end
    local characterId = InventoryIdentity.NormalizeCharacterId(request.characterId)
    local sessionId = InventoryIdentity.NormalizeCharacterId(request.sessionId)
    if not characterId or not sessionId then return end
    for key in pairs(request) do if not fields[key] then return end end

    local normalized = { characterId=characterId, sessionId=sessionId,
        operationId=request.operationId, source=request.source }
    local identity = { 'v1', characterId, sessionId, ('%d'):format(request.source) }
    local seen = {}
    for _, role in ipairs(roles) do
        local entries = request[role]
        if entries == nil and role == 'required' then entries = {} end
        if type(entries) ~= 'table' then return end
        local clean, total = {}, 0
        for index, entry in pairs(entries) do
            if not Integer(index, 1, 8) or type(entry) ~= 'table'
                or not Identifier(entry.itemName, 100) or seen[entry.itemName:lower()]
                or not Integer(entry.quantity, 1, 100) then return end
            for key in pairs(entry) do
                if key ~= 'itemName' and key ~= 'quantity' then return end
            end
            seen[entry.itemName:lower()] = true
            clean[#clean + 1] = { itemName=entry.itemName, quantity=entry.quantity }
            total = total + entry.quantity
        end
        for index = 1, #clean do if entries[index] == nil then return end end
        if total > 200 or (#clean == 0 and role ~= 'required') then return end
        table.sort(clean, function(a, b) return a.itemName < b.itemName end)
        normalized[role] = clean
        identity[#identity + 1] = role
        for _, entry in ipairs(clean) do
            identity[#identity + 1] = ('%s:%d'):format(entry.itemName, entry.quantity)
        end
    end
    normalized.binding = table.concat(identity, '|')
    return normalized
end

function CharacterStackExchange.Start()
    ready = false
    DB.exec([[CREATE TABLE IF NOT EXISTS inventory_stack_exchange_receipts (
        source_resource VARBINARY(64) NOT NULL,
        operation_id VARBINARY(96) NOT NULL,
        request_binding VARBINARY(4096) NOT NULL,
        state VARBINARY(16) NOT NULL,
        PRIMARY KEY (source_resource, operation_id)
    ) ENGINE=InnoDB]])
    local expected = { source_resource='varbinary(64)', operation_id='varbinary(96)',
        request_binding='varbinary(4096)', state='varbinary(16)' }
    local columns = DB.query('SHOW FULL COLUMNS FROM inventory_stack_exchange_receipts')
    for _, column in ipairs(columns or {}) do
        assert(expected[column.Field] and expected[column.Field] == column.Type and column.Null == 'NO',
            'Invalid stack exchange column')
        expected[column.Field] = nil
    end
    assert(next(expected) == nil, 'Missing stack exchange column')
    local indexes = DB.query('SHOW INDEX FROM inventory_stack_exchange_receipts')
    local primary = {}
    for _, index in ipairs(indexes or {}) do
        if index.Key_name == 'PRIMARY' then
            assert(index.Sub_part == nil, 'Invalid stack exchange key prefix')
            primary[tonumber(index.Seq_in_index)] = index.Column_name
        end
    end
    assert(#primary == 2 and primary[1] == 'source_resource' and primary[2] == 'operation_id',
        'Invalid stack exchange primary key')
    local tables = DB.query([[SELECT ENGINE FROM information_schema.TABLES
        WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='inventory_stack_exchange_receipts']])
    assert(tables and tables[1] and tables[1].ENGINE == 'InnoDB', 'Stack exchange requires InnoDB')
    ready = true
end

function CharacterStackExchange.Contract()
    return Result.Ok({ contractVersion=version, ready=ready and InventoryReadiness.state == 'ready' })
end

local function SessionCurrent(request)
    return exports['feather-core']:IsSessionCurrent(request.source, request.sessionId, request.characterId) == true
end

local function StaleSession()
    return Result.Err('stale_session', 'The original Character session is no longer active.')
end

local function Timing()
    if type(GetConvarInt) ~= 'function' or GetConvarInt('feather_inventory_stack_exchange_timing', 0) ~= 1 then return end
    return {}
end

local function Mark(timing, stage)
    if not timing then return end
    local now = GetGameTimer()
    if timing.last then timing[stage] = (now - timing.last) & 0xffffffff end
    timing.last = now
end

local function Apply(tx, request, timing)
    if not Result.IsOk(exports['feather-core']:AwaitReady(0)) then
        return Result.Err('not_ready', 'Core is not ready to authorize this exchange.')
    end
    if not SessionCurrent(request) then return StaleSession() end
    Mark(timing, 'sessionMs')
    local inventories = tx.query([[SELECT id FROM inventory WHERE character_id=?
        ORDER BY id LIMIT 2 FOR UPDATE]], { request.characterId })
    local inventoryId = inventories and #inventories == 1 and tonumber(inventories[1].id)
    Mark(timing, 'inventoryLockMs')
    if not inventoryId then return Result.Err('not_found', 'A unique Character inventory is required.') end
    local denied = tx:RequireAccess(inventoryId, InventoryAPI.AccessModes.REMOVE)
        or tx:RequireAccess(inventoryId, InventoryAPI.AccessModes.INSERT)
    Mark(timing, 'accessMs')
    if denied then return denied end

    local items = {}
    for _, role in ipairs(roles) do
        for _, entry in ipairs(request[role]) do
            items[#items + 1] = { role=role, itemName=entry.itemName, quantity=entry.quantity }
        end
    end
    table.sort(items, function(a, b) return a.itemName < b.itemName end)
    for _, entry in ipairs(items) do
        local definitions = tx.query([[SELECT id, name, type, instance_mode, archived_at,
            display_name, weight, max_quantity, max_stack_size
            FROM items WHERE name=? LOCK IN SHARE MODE]], { entry.itemName })
        local definition = definitions and #definitions == 1 and definitions[1]
        if not definition or definition.name ~= entry.itemName or definition.archived_at ~= nil
            or definition.instance_mode ~= 'stack'
            or (definition.type ~= 'item_item'
                and not (definition.type == 'item_ammo' and ordinaryAmmo[definition.name])) then
            return Result.Err('item_unavailable', 'The item is unavailable for a plain stack exchange.',
                { itemName=entry.itemName })
        end
        entry.definitionId = tonumber(definition.id)
        entry.definition = definition
        if entry.role ~= 'outputs' then
            local rows = tx.query([[SELECT ii.id, ii.inventory_id, ii.slot_index, ii.item_id,
                ii.metadata, ii.row_revision FROM inventory_items ii
                WHERE ii.inventory_id=? AND ii.item_id=?
                  AND (ii.metadata IS NULL OR TRIM(ii.metadata)='{}')
                  AND NOT EXISTS (SELECT 1 FROM character_equipment ce
                      WHERE ce.inventory_items_id=ii.id FOR UPDATE)
                ORDER BY ii.id LIMIT ]] .. entry.quantity .. ' FOR UPDATE', { inventoryId, entry.definitionId })
            if not rows or #rows ~= entry.quantity then
                local code = entry.role == 'required' and 'missing_required_item' or 'insufficient_inputs'
                return Result.Err(code, 'Not enough eligible units for the exchange.',
                    { itemName=entry.itemName, quantity=entry.quantity })
            end
            if entry.role == 'inputs' then
                for _, row in ipairs(rows) do
                    row.name, row.display_name, row.weight = definition.name, definition.display_name, definition.weight
                    row.type, row.instance_mode = definition.type, definition.instance_mode
                    row.max_quantity, row.max_stack_size = definition.max_quantity, definition.max_stack_size
                end
                entry.rows = rows
            end
        end
    end
    Mark(timing, 'definitionAndInputLocksMs')
    for _, entry in ipairs(items) do
        if entry.role == 'inputs' then
            local removed = TransactionAPI.DebitLockedExchangeInputs(tx, inventoryId, entry.definitionId, entry.rows)
            if not removed.ok then return removed end
        end
    end
    Mark(timing, 'debitMs')
    for _, entry in ipairs(items) do
        if entry.role == 'outputs' then
            local added = TransactionAPI.CreditLockedExchangeOutput(tx, inventoryId, entry.definition, entry.quantity)
            if not added.ok then return added end
        end
    end
    Mark(timing, 'capacityAndCreditMs')
    return Result.Ok()
end

local function Receipt(request, state, replayed)
    return Result.Ok({ contractVersion=version, operationId=request.operationId,
        characterId=request.characterId, state=state, replayed=replayed }, request.operationId)
end

local function Run(mode, input, resource, captureConnection)
    if not ready then return Result.Err('not_ready', 'Stack exchange receipts are unavailable.') end
    local request = Normalize(input)
    if not request then return Result.Err('invalid_input', 'Invalid stack exchange request.') end
    local isApply = mode == 'apply'
    local timing = isApply and Timing()
    local context = { resource=resource, correlationId=request.operationId, reason='character_stack_exchange_' .. mode }
    context.stackExchangeTiming = timing or nil
    Mark(timing)
    local started = timing and timing.last
    if isApply then
        context.actorSource, context.actorCharacterId, context.sessionId =
            request.source, request.characterId, request.sessionId
    end
    local called, result = pcall(TransactionAPI.Transaction, context, function(tx)
        Mark(timing, 'entryMs')
        local args = { resource, request.operationId }
        local inserted = false
        if mode ~= 'inspect' then
            local write = tx.query([[INSERT IGNORE INTO inventory_stack_exchange_receipts
                (source_resource, operation_id, request_binding, state) VALUES (?, ?, ?, 'pending')]],
                { resource, request.operationId, request.binding })
            inserted = tonumber(write and (write.affectedRows or write.affected_rows)) == 1
        end
        local rows = tx.query([[SELECT CONVERT(request_binding USING ascii) AS request_binding,
            CONVERT(state USING ascii) AS state FROM inventory_stack_exchange_receipts
            WHERE source_resource=? AND operation_id=? FOR UPDATE]], args)
        local receipt = rows and rows[1]
        Mark(timing, 'receiptReadMs')
        if not receipt then
            if mode ~= 'inspect' then return Result.Err('internal', 'Exchange receipt could not be locked.') end
            return Result.Err('receipt_unresolved', 'No terminal exchange receipt was found.')
        end
        if receipt.request_binding ~= request.binding then
            return Result.Err('receipt_conflict', 'Operation is bound to a different exchange.')
        end
        if receipt.state == 'committed' or receipt.state == 'closed' then
            return Receipt(request, receipt.state, true)
        end
        if not inserted or receipt.state ~= 'pending' then
            return Result.Err('receipt_invalid', 'Invalid stored exchange receipt.')
        end
        local state = 'closed'
        if isApply then
            local applied = Apply(tx, request, timing)
            if not applied.ok then return applied end
            state = 'committed'
        end
        local saved = tx.query([[UPDATE inventory_stack_exchange_receipts SET state=?
            WHERE source_resource=? AND operation_id=? AND state='pending']],
            { state, resource, request.operationId })
        Mark(timing, 'receiptWriteMs')
        if tonumber(saved and (saved.affectedRows or saved.affected_rows)) ~= 1 then
            return Result.Err('internal', 'Exchange receipt could not be saved.')
        end
        if isApply and not SessionCurrent(request) then return StaleSession() end
        return Receipt(request, state, false)
    end, captureConnection)
    if timing then
        timing.last = nil
        timing.totalMs = (GetGameTimer() - started) & 0xffffffff
        timing.result = called and type(result) == 'table'
            and (result.ok and result.value.state or (result.error and result.error.code)) or 'unknown'
        print(('[InvStackExchangeTiming] operation=%s caller=%s %s'):format(request.operationId, resource, json.encode(timing)))
    end
    if not called or type(result) ~= 'table' or (result.error and result.error.code == 'internal') then
        return Result.Err('transaction_outcome_unknown', 'Inspect or close this exchange using its original request.',
            { retrySafe=false }, request.operationId)
    end
    return result
end

function CharacterStackExchange.Run(mode, input, resource)
    if resource ~= 'bcc-craft' then return Result.Err('authorization_denied', 'Exchange caller is not authorized.') end
    return Run(mode, input, resource)
end

local probeRunning = false
local probeScope = 'feather-inventory-stack-exchange-probe'
local inputName, outputName = 'ammo_revolver_regular', 'ammo_revolver_split_point'
local function ProbeCounts(inventoryId, input, output)
    local counts = {}
    for _, row in ipairs(DB.query([[SELECT i.name, COUNT(*) AS quantity FROM inventory_items ii
        JOIN items i ON i.id=ii.item_id WHERE ii.inventory_id=? AND i.name IN (?, ?) GROUP BY i.name]],
        inventoryId, input, output)) do counts[row.name] = tonumber(row.quantity) end
    return counts[input] or 0, counts[output] or 0
end

local function StashProbeTarget(source, character, inventoryId)
    local target
    for _, row in ipairs(DB.query([[SELECT id, max_slots FROM inventory
        WHERE location='bcc_stashes' AND owner_character_id=?]], character)) do
        if InventoryAPI.Accessible(source, row.id, nil, InventoryAPI.AccessModes.INSERT) then
            assert(not target, 'Open only one owned BCC stash for this test')
            target = row
        end
    end
    assert(target, 'Open an owned BCC stash and leave its Inventory panel open')
    local item = DB.one([[SELECT ii.id, ii.slot_index, ii.row_revision FROM inventory_items ii
        JOIN items i ON i.id=ii.item_id WHERE ii.inventory_id=? AND i.name=?
        AND (ii.metadata IS NULL OR TRIM(ii.metadata)='{}')]], inventoryId, 'consumable_herb_wild_mint')
    assert(item and item.slot_index ~= nil, 'The Wild Mint must be a plain unit assigned to a slot')
    target.slot = InventoryControllers.GetFreeSlot(target.id, tonumber(target.max_slots) or Config.maxItemSlots)
    assert(target.slot ~= nil, 'The open stash needs a free slot')
    return target, item
end

local function Probe(source, stashMode)
    local core = exports['feather-core']
    assert(core:AwaitReady(0).ok, 'Core is not ready')
    local session = core:GetSessionContext(source)
    assert(session.ok, 'Target must have an active test character')
    local character = session.value.characterId
    local inventoryId = InventoryControllers.GetInventoryByCharacter(character)
    assert(inventoryId, 'Test character has no inventory')
    local input = stashMode and 'consumable_herb_wild_mint' or inputName
    local output = stashMode and 'consumable_prime_beef_wild_mint_cooked' or outputName
    local beef = 'provision_meat_prime_beef'
    local beforeInput, beforeOutput = ProbeCounts(inventoryId, input, output)
    assert(beforeInput == 1, 'Test character must hold exactly one ' .. input)
    local target, item, beforeBeef, beforeStash
    if stashMode then
        beforeBeef = ProbeCounts(inventoryId, beef, output)
        assert(beforeBeef >= 1, 'Test character needs at least one Prime Beef')
        target, item = StashProbeTarget(source, character, inventoryId)
        beforeStash = ProbeCounts(target.id, input, output)
    end
    local requests, results, connections = {}, {}, {}
    for index = 1, stashMode and 1 or 2 do
        local id = DB.value('SELECT UUID()')
        assert(type(id) == 'string' and #id == 36, 'Could not allocate a test operation ID')
        requests[index] = { operationId=id, characterId=character, sessionId=session.value.sessionId, source=source,
            inputs={{itemName=input, quantity=1}}, outputs={{itemName=output, quantity=1}} }
        if stashMode then requests[index].inputs[2] = {itemName=beef, quantity=1} end
    end
    print(('[InvStackExchangeContention] operations=%s,%s'):format(
        requests[1].operationId, stashMode and 'stash_move' or requests[2].operationId))

    local waitSql = [[WITH RECURSIVE wait_chain (trx_id) AS (
        SELECT trx_id FROM information_schema.INNODB_TRX WHERE trx_mysql_thread_id=CONNECTION_ID()
        UNION DISTINCT
        SELECT w.requesting_trx_id FROM information_schema.INNODB_LOCK_WAITS w
        JOIN wait_chain c ON c.trx_id=w.blocking_trx_id
    )
    SELECT COUNT(DISTINCT t.trx_mysql_thread_id)
    FROM wait_chain c JOIN information_schema.INNODB_TRX t ON t.trx_id=c.trx_id
    WHERE t.trx_mysql_thread_id IN (?, ?)]]
    local waiters = 0
    local exchangeStarted = false
    local function StartExchanges()
        exchangeStarted = true
        for index, request in ipairs(requests) do
            CreateThread(function()
                local called, result = pcall(Run, 'apply', request, probeScope, function(connectionId)
                    connections[index] = connectionId
                end)
                results[index] = called and result or Result.Err('probe_error', 'Exchange call failed.')
            end)
        end
    end
    DB.transaction(function(tx)
        tx.value(waitSql, 0, 0) -- Refuse before starting any writes if lock telemetry is unavailable.
        if stashMode then
            -- Holding the header can block the move's preliminary receipt
            -- reservation before its actual slot transaction starts.
            assert(tx.value('SELECT id FROM inventory_items WHERE id=? AND inventory_id=? FOR UPDATE', item.id, inventoryId),
                'Wild Mint moved before lock acquisition')
        else
            assert(tx.value('SELECT id FROM inventory WHERE id=? AND character_id=? FOR UPDATE', inventoryId, character),
                'Inventory changed before lock acquisition')
        end
        if not stashMode then StartExchanges() end
        if stashMode then
            CreateThread(function()
                local request = requests[1]
                local called, moved, code, _, ids = pcall(InventoryControllers.MoveSlotItems,
                    inventoryId, item.slot_index, target.id, target.slot, {
                        actorSource=source, actorCharacterId=character, expectedItemId=item.id,
                        autoMerge=false, reason='slot_move', resource='feather-inventory'
                    }, {
                        captureConnection=function(id) connections[2] = id end,
                        current=function() return SessionCurrent(request) end
                    })
                results[2] = { ok=called and moved == true, code=called and code or 'probe_error', ids=ids }
            end)
        end
        local started = GetGameTimer()
        repeat
            Wait(100)
            if stashMode and not exchangeStarted and connections[2]
                and tonumber(tx.value(waitSql, 0, connections[2])) == 1 then
                StartExchanges()
            end
            if connections[1] and connections[2] then
                waiters = tonumber(tx.value(waitSql, connections[1], connections[2])) or 0
            end
        until waiters >= 2 or ((GetGameTimer() - started) & 0xffffffff) >= (stashMode and 4000 or 2500)
        return false -- Release the observation lock without database writes.
    end)

    local started = GetGameTimer()
    while not (results[2] and (results[1] or not exchangeStarted))
        and ((GetGameTimer() - started) & 0xffffffff) < 15000 do Wait(100) end
    assert(exchangeStarted, 'Inconclusive: stash move did not reach the held row; exchange was not launched')
    assert(results[1] and results[2], 'Exchange results did not both arrive. Inspect the logged operation IDs before retrying.')
    local committed, insufficient = 0, 0
    for index in ipairs(requests) do
        local result = results[index]
        local receipt = Run('inspect', requests[index], probeScope)
        if result.ok and result.value.state == 'committed' and receipt.ok and receipt.value.state == 'committed' then
            committed = committed + 1
        elseif result.error and result.error.code == 'insufficient_inputs'
            and receipt.error and receipt.error.code == 'receipt_unresolved' then
            insufficient = insufficient + 1
        end
        print(('[InvStackExchangeContention] attempt=%d result=%s receipt=%s'):format(index,
            result.ok and result.value.state or result.error.code,
            receipt.ok and receipt.value.state or receipt.error.code))
    end
    local afterInput, afterOutput = ProbeCounts(inventoryId, input, output)
    if stashMode then
        local move = results[2]
        local afterBeef = ProbeCounts(inventoryId, beef, output)
        local afterStash = ProbeCounts(target.id, input, output)
        local movedItem = DB.one('SELECT inventory_id, slot_index, row_revision FROM inventory_items WHERE id=?', item.id)
        local craftWon = committed == 1 and not move.ok and move.code == 'conflict'
            and afterOutput == beforeOutput + 1 and afterBeef == beforeBeef - 1
            and afterStash == beforeStash and not movedItem
        local stashWon = insufficient == 1 and move.ok and type(move.ids) == 'table'
            and #move.ids == 1 and tonumber(move.ids[1]) == tonumber(item.id)
            and afterOutput == beforeOutput and afterBeef == beforeBeef and afterStash == beforeStash + 1
            and movedItem and tonumber(movedItem.inventory_id) == tonumber(target.id)
            and tonumber(movedItem.slot_index) == target.slot
            and tonumber(movedItem.row_revision) == tonumber(item.row_revision) + 1
        print(('[InvStackExchangeContention] stash=%s waiters=%d mint=%d->%d stashMint=%d->%d beef=%d->%d output=%d->%d'):format(
            move.ok and 'committed' or tostring(move.code), waiters, beforeInput, afterInput,
            beforeStash, afterStash, beforeBeef, afterBeef, beforeOutput, afterOutput))
        assert(afterInput == 0 and (craftWon or stashWon), 'Expected one winner with exact item and receipt conservation')
        assert(waiters >= 2, ('Inconclusive: ingredient wait chain incomplete (exchange connection=%s, move connection=%s)')
            :format(tostring(connections[1]), tostring(connections[2])))
        assert(stashWon, 'Expected the staged stash move to win')
        print('[InvStackExchangeContention] PASS exchange and stash move overlapped; winner=' .. (craftWon and 'craft' or 'stash'))
        return
    end
    print(('[InvStackExchangeContention] waiters=%d commits=%d insufficient=%d regular=%d->%d split=%d->%d'):format(
        waiters, committed, insufficient, beforeInput, afterInput, beforeOutput, afterOutput))
    assert(committed == 1 and insufficient == 1 and afterInput == 0 and afterOutput == beforeOutput + 1,
        'Expected one exchange and one insufficient-input refusal with exact inventory deltas')
    assert(waiters >= 2, 'Inconclusive: telemetry did not show both probe connections in the held row wait chain')
    print('[InvStackExchangeContention] PASS both exchanges overlapped; exactly one committed')
end

if RegisterCommand then
    RegisterCommand('InvStackExchangeContention', function(caller, args)
        if caller ~= 0 then return end
        local source = tonumber(args[1])
        if not ready or InventoryReadiness.state ~= 'ready' or probeRunning
            or GetConvarInt('feather_inventory_stack_exchange_probe', 0) ~= 1
            or (#args ~= 1 and not (#args == 2 and args[2] == 'stash')) or not Integer(source, 1, 2147483647) then
            print('[InvStackExchangeContention] refused: enable the probe and use InvStackExchangeContention <serverId> [stash]')
            return
        end
        probeRunning = true
        CreateThread(function()
            local ok, failure = pcall(Probe, source, args[2] == 'stash')
            probeRunning = false
            if not ok then print('[InvStackExchangeContention] ' .. tostring(failure)) end
        end)
    end, true)
end
