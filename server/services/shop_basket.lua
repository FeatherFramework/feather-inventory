-- Additive basket participant. The existing Inventory checkout receipt and
-- readback fence own the whole basket, never separate payments for its lines.
ShopBasketAPI={}
local function Integer(v,minimum,maximum)
    return type(v)=='number' and v%1==0 and v>=minimum and v<=maximum
end
local function Callable(v)
    return type(v)=='function' or (type(v)=='table' and type(rawget(v,'__cfx_functionReference'))=='string')
end
local function Refuse() return Result.Err('shop_checkout_refused','Canonical basket required.') end
function ShopBasketAPI.Parse(order)
    if type(order)~='table' or order.source_resource~='feather-shops'
        or order.catalog_revision~='basket-v1' or order.quantity~=1 or order.pack_size~=1
        or order.unit_price~=order.total_amount or not Integer(order.total_amount,1,1000000000000)
        or type(order.basket_json)~='string' or #order.basket_json>32768 then return nil end
    local called,lines=pcall(json.decode,order.basket_json)
    if not called or type(lines)~='table' or #lines<1 or #lines>20 then return nil end
    local total,count,seen=0,0,{}
    local entries=0
    for key in pairs(lines) do if not Integer(key,1,#lines) then return nil end;entries=entries+1 end
    if entries~=#lines then return nil end
    for _,line in ipairs(lines) do
        if type(line)~='table' or type(line.offerId)~='string' or #line.offerId~=36 or seen[line.offerId]
            or type(line.itemName)~='string' or #line.itemName<1 or #line.itemName>100
            or not Integer(line.definitionId,1,9007199254740991) or not Integer(line.quantity,1,100)
            or not Integer(line.packSize,1,100) or line.itemQuantity~=line.quantity*line.packSize
            or not Integer(line.unitPrice,1,1000000000000) or line.total~=line.quantity*line.unitPrice
            or type(line.catalogRevision)~='string' or #line.catalogRevision>64 then return nil end
        seen[line.offerId]=true;total=total+line.total;count=count+line.itemQuantity
    end
    if total~=order.total_amount or count>100 then return nil end
    return lines
end
function ShopBasketAPI.ValidateReceipt(order,value)
    local lines=ShopBasketAPI.Parse(order)
    if not lines or type(value.lines)~='table' or #lines~=#value.lines then return false end
    local count=0
    for i,line in ipairs(lines) do
        local receipt=value.lines[i]
        if type(receipt)~='table' or receipt.offerId~=line.offerId or receipt.quantity~=line.quantity
            or receipt.itemQuantity~=line.itemQuantity or type(receipt.itemInstanceIds)~='table'
            or #receipt.itemInstanceIds~=line.itemQuantity then return false end
        for _,id in ipairs(receipt.itemInstanceIds) do
            count=count+1;if id~=value.itemInstanceIds[count] then return false end
        end
    end
    return value.itemQuantity==count
end
function ShopBasketAPI.Execute(context,order,participants,fingerprintOf,settled)
    local lines=ShopBasketAPI.Parse(order)
    if not lines or type(context)~='table' or context.resource~='feather-shops'
        or not InventoryIdentity.NormalizeCharacterId(order.buyer_character_id)
        or type(participants)~='table' or not Callable(participants.current) or not Callable(participants.payment)
        or type(participants.lines)~='table' or #participants.lines~=#lines then return Refuse() end
    local fingerprint=fingerprintOf(order)
    return TransactionAPI.Transaction({resource='feather-shops',reason='shop_basket_checkout',correlationId=order.order_id},function(tx)
        local rows=tx.query('SELECT * FROM shop_orders WHERE order_id=? FOR UPDATE',{order.order_id})
        if not rows or not rows[1] or fingerprintOf(rows[1])~=fingerprint or participants.current()~=true then return Refuse() end
        tx.query('INSERT IGNORE INTO inventory_shop_checkout_receipts (order_id,request_fingerprint) VALUES (?,?)',{order.order_id,fingerprint})
        rows=tx.query('SELECT request_fingerprint,result_json FROM inventory_shop_checkout_receipts WHERE order_id=? FOR UPDATE',{order.order_id})
        if not rows or not rows[1] or rows[1].request_fingerprint~=fingerprint then return Refuse() end
        local prior=settled(rows[1],order,fingerprint);if prior then return prior end
        rows=tx.query('SELECT id FROM inventory WHERE character_id=? LIMIT 1 FOR UPDATE',{order.buyer_character_id})
        local inventoryId=rows and rows[1] and tonumber(rows[1].id)
        if not inventoryId then return Refuse() end
        local hasWeapon=false;for _,participant in ipairs(participants.lines) do if participant.weapon then hasWeapon=true end end
        if hasWeapon then
            rows=tx.query('SELECT revision FROM feather_character_ammunition WHERE character_id=? FOR UPDATE',{order.buyer_character_id})
            if not rows or not rows[1] then return Refuse() end
        end
        local value={orderId=order.order_id,characterId=order.buyer_character_id,state='fulfilled',inventoryId=inventoryId,
            itemInstanceIds={},lines={},quantity=1,itemQuantity=0,currency=order.currency_code,total=order.total_amount,replayed=false}
        for index,line in ipairs(lines) do
            local participant=participants.lines[index]
            local weapon=participant.weapon
            if weapon and (line.itemQuantity~=1 or not Callable(participant.provenance)) then return Refuse() end
            local delivered=tx:AddQuantity(inventoryId,line.definitionId,line.itemQuantity,weapon and weapon.metadata or {},{name=line.itemName,weapon=weapon~=nil})
            if not delivered or delivered.ok~=true then
                local failure=delivered or Refuse()
                local error=failure.error or failure;error.details={line=index};return failure
            end
            if weapon then
                local provenance=participant.provenance(tx.query,inventoryId,delivered.value[1])
                if not provenance or provenance.ok~=true then
                    local failure=provenance or Refuse();local error=failure.error or failure;error.details={line=index};return failure
                end
            end
            value.lines[index]={offerId=line.offerId,quantity=line.quantity,itemQuantity=line.itemQuantity,itemInstanceIds=delivered.value}
            for _,id in ipairs(delivered.value) do value.itemInstanceIds[#value.itemInstanceIds+1]=id end
            value.itemQuantity=value.itemQuantity+line.itemQuantity
        end
        if participants.current()~=true then return Refuse() end
        local payment=participants.payment(tx.query,order)
        if not payment or payment.ok~=true then return payment or Refuse() end
        if type(payment.value)~='table' or type(payment.value.transactionId)~='string'
            or payment.value.amount~=order.total_amount or payment.value.currency~=order.currency_code
            or type(payment.meta)~='table' or payment.meta.pendingCommit~=true then return Refuse() end
        value.transactionId=payment.value.transactionId
        local updated=tx.query('UPDATE inventory_shop_checkout_receipts SET result_json=? WHERE order_id=?',{json.encode(value),order.order_id})
        if not updated or tonumber(updated.affectedRows or updated.affected_rows)~=1 or participants.current()~=true then return Refuse() end
        return Result.Ok(value)
    end)
end
function ShopBasketAPI.Checkout(order,source,permitId)
    local lines=ShopBasketAPI.Parse(order);if not lines then return Refuse() end
    local participants={};local tickets={}
    local function Current()
        if exports['feather-shops']:ValidateCheckoutPermit(permitId,order)~=true then return false end
        for _,ticket in ipairs(tickets) do
            if exports['feather-weapons']:IsShopCheckoutWeaponCurrent(ticket.id,ticket.order)~=true then return false end
        end
        return true
    end
    local called,result=pcall(function()
        if not Current() then return Refuse() end
        for index,line in ipairs(lines) do
            local definition=DB.one('SELECT name,type,instance_mode FROM items WHERE id=? AND archived_at IS NULL',line.definitionId)
            if not definition or definition.name~=line.itemName then return Result.Err('item_unavailable','Item unavailable.',{line=index}) end
            local participant={};participants[index]=participant
            if definition.type=='weapon' or definition.type=='item_weapon' then
                if line.itemQuantity~=1 then return Refuse() end
                local itemOrder={}
                for k,v in pairs(order) do itemOrder[k]=v end
                itemOrder.basket_json=nil;itemOrder.item_name=line.itemName;itemOrder.definition_id=line.definitionId
                itemOrder.offer_id=line.offerId;itemOrder.quantity=1;itemOrder.pack_size=1
                itemOrder.unit_price=line.unitPrice;itemOrder.total_amount=line.total;itemOrder.catalog_revision=line.catalogRevision
                local prepared=exports['feather-weapons']:PrepareShopCheckoutWeapon(source,itemOrder)
                if not prepared or not prepared.ok then return Result.Err('item_unavailable','Weapon unavailable.',{line=index}) end
                local ticket={id=prepared.value.ticket,order=itemOrder};tickets[#tickets+1]=ticket
                participant.weapon=prepared.value.weapon
                participant.provenance=function(query,inventoryId,itemId)
                    return exports['feather-weapons']:StageShopCheckoutProvenance(query,ticket.id,itemOrder,inventoryId,itemId)
                end
            elseif definition.instance_mode~='stack' then return Result.Err('item_unavailable','Item unavailable.',{line=index}) end
        end
        return ShopCheckoutAPI.Execute({resource='feather-shops'},order,{lines=participants,current=Current,
            payment=function(query) return exports['feather-economy']:StageShopCheckoutPayment(query,order.order_id) end})
    end)
    for _,ticket in ipairs(tickets) do pcall(function() exports['feather-weapons']:ReleaseShopCheckoutWeapon(ticket.id) end) end
    if not called then return Result.Err('transaction_outcome_unknown','Basket requires readback.') end
    return result
end
