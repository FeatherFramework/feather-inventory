local root = arg[1]
dofile(root .. '/server/helpers/result.lua')
dofile(root .. '/server/helpers/character_identity.lua')

local character = '11111111-1111-1111-1111-111111111111'
local session = '22222222-2222-2222-2222-222222222222'
local state, fault, live, checks, writes
local schemaGood = true
InventoryReadiness = { state='ready' }
InventoryAPI = { AccessModes={ REMOVE='remove', INSERT='insert' } }
exports = { ['feather-core']={ AwaitReady=function(_, timeout)
    assert(timeout == 0)
    return fault == 'core_unready' and Result.Err('not_ready') or Result.Ok()
end, IsSessionCurrent=function(_, source, sid, cid)
    checks = checks + 1
    return live and source == 7 and sid == session and cid == character
        and (fault ~= 'session_lost' or checks < 2)
end } }

local function Copy(value)
    if type(value) ~= 'table' then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = Copy(v) end
    return copy
end

DB = { exec=function(sql) assert(sql:find('ENGINE=InnoDB', 1, true)) end, query=function(sql)
    if sql:find('FULL COLUMNS', 1, true) then
        if not schemaGood then return {} end
        return {
            { Field='source_resource', Type='varbinary(64)', Null='NO' },
            { Field='operation_id', Type='varbinary(96)', Null='NO' },
            { Field='request_binding', Type='varbinary(4096)', Null='NO' },
            { Field='state', Type='varbinary(16)', Null='NO' },
        }
    end
    if sql:find('SHOW INDEX', 1, true) then
        return {
            { Key_name='PRIMARY', Seq_in_index=1, Column_name='source_resource' },
            { Key_name='PRIMARY', Seq_in_index=2, Column_name='operation_id' },
        }
    end
    return { { ENGINE='InnoDB' } }
end }

local definitions = {
    flour={ id=1, name='flour', type='item_item', instance_mode='stack' },
    bread={ id=2, name='bread', type='item_item', instance_mode='stack' },
    pan={ id=3, name='pan', type='item_item', instance_mode='stack' },
    water={ id=4, name='water', type='item_item', instance_mode='stack' },
    ammo_tomahawk_regular={ id=5, name='ammo_tomahawk_regular', type='item_ammo', instance_mode='stack' },
}

TransactionAPI = { Transaction=function(context, body)
    assert(context.resource == 'bcc-craft' and context.idempotencyKey == nil)
    local work = Copy(state)
    local tx = {}
    function tx.query(sql, params)
        if sql:find('INSERT IGNORE', 1, true) then
            assert(params[1] == 'bcc-craft')
            if work.receipts[params[2]] then return { affectedRows=0 } end
            work.receipts[params[2]] = { request_binding=params[3], state='pending' }
            return { affectedRows=1 }
        end
        if sql:find('SELECT CONVERT', 1, true) then
            assert(sql:find('FOR UPDATE', 1, true))
            return { work.receipts[params[2]] }
        end
        if sql:find('UPDATE inventory_stack_exchange_receipts', 1, true) then
            if fault == 'receipt_write' then return { affectedRows=0 } end
            work.receipts[params[3]].state = params[1]
            return { affectedRows=1 }
        end
        if sql:find('FROM inventory WHERE', 1, true) then
            assert(params[1] == character and sql:find('FOR UPDATE', 1, true))
            return { { id=40 } }
        end
        if sql:find('FROM items WHERE', 1, true) then return { definitions[params[1]] } end
        assert(sql:find('FROM inventory_items', 1, true) and sql:find('FOR UPDATE', 1, true))
        assert(sql:find('ii.metadata IS NULL', 1, true) and sql:find('character_equipment', 1, true))
        local rows = {}
        local count = tonumber(sql:match('LIMIT (%d+)'))
        for index = 1, math.min(count, work.quantities[params[2]] or 0) do rows[index] = { id=index } end
        return rows
    end
    function tx:RequireAccess(id, action)
        assert(id == 40 and (action == 'insert' or action == 'remove'))
        assert(context.actorSource == 7 and context.actorCharacterId == character and context.sessionId == session)
    end
    function TransactionAPI.DebitLockedExchangeInputs(_, _, definition, rows)
        assert(rows[1].name and rows[1].instance_mode == 'stack')
        writes = writes + 1
        work.quantities[definition] = work.quantities[definition] - #rows
        return Result.Ok(rows)
    end
    function TransactionAPI.CreditLockedExchangeOutput(_, _, lockedDefinition, count)
        assert(definitions[lockedDefinition.name] == lockedDefinition)
        local definition = lockedDefinition.id
        assert(work.quantities[1] == 1, 'capacity must be checked after deductions')
        if fault == 'capacity' then return Result.Err('limit_exceeded') end
        writes = writes + 1
        work.quantities[definition] = (work.quantities[definition] or 0) + count
        return Result.Ok()
    end
    local result = body(tx)
    if result.ok then
        state = work
        if fault == 'ack_lost' then return Result.Err('transaction_outcome_unknown') end
    end
    return result
end }

local function Load()
    dofile(root .. '/server/services/stack_exchange.lua')
    CharacterStackExchange.Start()
end
local function Reset()
    state, fault, live, checks, writes = { receipts={}, quantities={ 3, 0, 1, 1 } }, nil, true, 0, 0
    Load()
end
local function Request()
    return { operationId='test-1', characterId=character, sessionId=session, source=7,
        inputs={ { itemName='flour', quantity=2 }, { itemName='water', quantity=1 } },
        outputs={ { itemName='bread', quantity=2 } },
        required={ { itemName='pan', quantity=1 } } }
end
local function Run(mode, request, caller)
    return CharacterStackExchange.Run(mode, request or Request(), caller or 'bcc-craft')
end
local function Code(result, code)
    assert(not result.ok and result.error.code == code, result.error and result.error.code)
end

Reset()
assert(CharacterStackExchange.Contract().value.ready)
Code(Run('apply', nil, 'another-resource'), 'authorization_denied')
Code(Run('inspect'), 'receipt_unresolved')
local result = Run('apply')
assert(result.ok and result.value.state == 'committed' and not result.value.replayed)
assert(state.quantities[1] == 1 and state.quantities[2] == 2 and state.quantities[3] == 1 and state.quantities[4] == 0)
local request = Request()
request.inputs[1], request.inputs[2] = request.inputs[2], request.inputs[1]
assert(Run('apply', request).value.replayed and writes == 3)
request.outputs[1].quantity = 3
Code(Run('apply', request), 'receipt_conflict')
live = false
assert(Run('close').value.state == 'committed' and writes == 3)

for faultName, code in pairs({ capacity='limit_exceeded', session_lost='stale_session', core_unready='not_ready',
    receipt_write='transaction_outcome_unknown' }) do
    Reset()
    fault = faultName
    Code(Run('apply'), code)
    assert(state.quantities[1] == 3 and state.quantities[2] == 0 and not next(state.receipts))
end

Reset()
fault = 'ack_lost'
Code(Run('apply'), 'transaction_outcome_unknown')
fault, live = nil, false
Load()
assert(Run('inspect').value.state == 'committed')
assert(Run('apply').value.replayed and writes == 3)
request = Request()
request.outputs[1].quantity = 3
Code(Run('apply', request), 'receipt_conflict')
assert(Run('close').value.state == 'committed' and writes == 3)
state.receipts['test-1'].state = 'pending'
Code(Run('inspect'), 'receipt_invalid')

Reset()
assert(Run('close').value.state == 'closed')
assert(Run('apply').value.state == 'closed' and writes == 0)
Reset()
state.quantities[3] = 0
Code(Run('apply'), 'missing_required_item')
assert(writes == 0)

request = Request()
request.outputs[1].itemName = 'ammo_tomahawk_regular'
Code(Run('apply', request), 'item_unavailable')
request.outputs[1].itemName = 'flour'
Code(Run('apply', request), 'invalid_input')
request = Request()
request.inputs[4] = request.inputs[2]
request.inputs[2] = nil
Code(Run('apply', request), 'invalid_input')
schemaGood = false
assert(not pcall(CharacterStackExchange.Start) and not CharacterStackExchange.Contract().value.ready)
Code(Run('apply'), 'not_ready')
print('PASS stack exchange receipt replay, closure, rollback, capacity, session, authorization and readiness')
