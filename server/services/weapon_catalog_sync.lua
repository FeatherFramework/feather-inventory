-- Inventory owns item definition writes. Only the Weapons server can request
-- synchronization, using the catalog shipped with that installed resource.
local columns={'name','display_name','description','max_quantity','max_stack_size',
    'weight','usable','category_id','type','instance_mode'}
local function integer(value,minimum,maximum)
    return type(value)=='number' and value%1==0 and value>=minimum and value<=maximum
end
local function valid(row)
    if type(row)~='table' then return false end
    for _,field in ipairs({'name','display_name','description'}) do
        if type(row[field])~='string' or #row[field]>255 or row[field]:find('%z') then return false end
    end
    return row.name:match('^[a-z0-9_]+$') and #row.name<=64
        and integer(row.max_quantity,1,1000000) and integer(row.max_stack_size,1,1000000)
        and type(row.weight)=='number' and row.weight>=0 and row.weight<=1000000
        and integer(row.usable,0,1) and integer(row.category_id,1,2147483647)
        and (row.type=='item_weapon' and row.instance_mode=='unique'
            or row.type=='item_ammo' and row.instance_mode=='stack'
            or row.type=='item_item' and row.instance_mode=='stack')
end
exports('SynchronizeWeaponCatalog',function()
    if GetInvokingResource()~='feather-weapons' or InventoryReadiness.state~='ready' then
        return Result.Err('denied','Ready Inventory and Weapons caller required.')
    end
    local raw=LoadResourceFile('feather-weapons','data/item_catalog.json')
    local decoded,catalog=pcall(json.decode,raw or '')
    if not decoded or type(catalog)~='table' or catalog.version~=1
        or type(catalog.items)~='table' or #catalog.items<1 or #catalog.items>512 then
        return Result.Err('invalid_catalog','Weapons item catalog is invalid.')
    end
    local values,parameters,seen={},{},{}
    for key in pairs(catalog.items) do
        if not integer(key,1,#catalog.items) then return Result.Err('invalid_catalog','Weapons catalog must be an array.') end
    end
    for _,row in ipairs(catalog.items) do
        if not valid(row) or seen[row.name] then return Result.Err('invalid_catalog','Weapons item definition is invalid or duplicated.') end
        seen[row.name]=true
        values[#values+1]='(?,?,?,?,?,?,?,?,?,?)'
        for _,column in ipairs(columns) do parameters[#parameters+1]=row[column] end
    end
    local updates={}
    for index=2,#columns do
        local column=columns[index]
        updates[#updates+1]='`'..column..'`=VALUES(`'..column..'`)'
    end
    local sql='INSERT INTO items (`'..table.concat(columns,'`,`')..'`) VALUES '
        ..table.concat(values,',')..' ON DUPLICATE KEY UPDATE '..table.concat(updates,',')
    local called,committed=pcall(DB.transaction,function(tx)
        -- Category FK and unique-name constraints are validated by the database.
        local affected=tx.exec(sql,table.unpack(parameters))
        return type(affected)=='number' and affected>=0
    end)
    if not called or committed~=true then
        local failure=type(committed)=='table' and committed or {}
        return Result.Err('catalog_sync_failed','Weapons catalog synchronization failed.',
            {code=failure.code,method=failure.method,driverCode=failure.driverCode,outcome=failure.outcome})
    end
    return Result.Ok({definitions=#catalog.items})
end)
