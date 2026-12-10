-- Additive catalog installation for explicitly trusted resource/item pairs.
-- Never changes an existing definition or grants player inventory.
ItemDefinitionAPI={}
function ItemDefinitionAPI.Ensure(request,resource)
    local policy=Config.TrustedItemDefinitionCallers and Config.TrustedItemDefinitionCallers[resource or '']
    if type(policy)~='table' then return Result.Err('denied','Item definition caller is not authorized.') end
    if type(request)~='table' or type(request.items)~='table' or #request.items<1 or #request.items>100 then
        return Result.Err('invalid_input','Provide between 1 and 100 item definitions.')
    end
    local seen={}
    for key in pairs(request.items) do
        if type(key)~='number' or key%1~=0 or key<1 or key>#request.items then
            return Result.Err('invalid_input','Item definitions must be a dense array.')
        end
    end
    local function integer(n,min,max) return type(n)=='number' and n%1==0 and n>=min and n<=max end
    for _,item in ipairs(request.items) do
        if type(item)~='table' or type(item.name)~='string' or not item.name:match('^[a-z0-9_]+$')
            or #item.name>100 or policy[item.name]~=true or seen[item.name]
            or type(item.displayName)~='string' or #item.displayName<1 or #item.displayName>100
            or type(item.description)~='string' or #item.description>1000
            or type(item.category)~='string' or #item.category<1 or #item.category>100
            or not integer(item.maxQuantity,1,100000) or not integer(item.maxStackSize,1,item.maxQuantity)
            or type(item.weight)~='number' or not (item.weight>=0 and item.weight<=100000)
            or type(item.usable)~='boolean' or (item.instanceMode~='stack' and item.instanceMode~='unique')
            or (item.instanceMode=='unique' and item.maxStackSize~=1) then
            return Result.Err('invalid_input','Invalid or unauthorized item definition.')
        end
        seen[item.name]=true
    end
    local failure,ids=nil,{}
    local ok,committed=pcall(DB.transaction,function(tx)
        local categories,values,params,marks={},{},{},{}
        for _,item in ipairs(request.items) do
            if not categories[item.category] then
                tx.exec('INSERT INTO categories(name) VALUES (?) ON DUPLICATE KEY UPDATE name=VALUES(name)',item.category)
                categories[item.category]=true
            end
            values[#values+1]="(?,?,?,?,?,?,?,(SELECT id FROM categories WHERE name=?),'item_item',?)"
            for _,v in ipairs({item.name,item.displayName,item.description,item.maxQuantity,item.maxStackSize,
                item.weight,item.usable and 1 or 0,item.category,item.instanceMode}) do params[#params+1]=v end
            marks[#marks+1]='?'
        end
        tx.exec([[INSERT INTO items(name,display_name,description,max_quantity,max_stack_size,weight,usable,category_id,type,instance_mode)
            VALUES ]]..table.concat(values,',')..' ON DUPLICATE KEY UPDATE name=VALUES(name)',table.unpack(params))
        local names={}; for _,item in ipairs(request.items) do names[#names+1]=item.name end
        local rows=tx.query('SELECT id,name,type,instance_mode,max_stack_size,archived_at FROM items WHERE name IN ('..table.concat(marks,',')..') FOR UPDATE',table.unpack(names))
        local existing={}; for _,row in ipairs(rows) do existing[row.name]=row end
        for _,item in ipairs(request.items) do
            local row=existing[item.name]
            if not row or row.type~='item_item' or row.instance_mode~=item.instanceMode or row.archived_at~=nil
                or (item.maxStackSize==1 and tonumber(row.max_stack_size)~=1) then
                failure=Result.Err('definition_incompatible','Existing item definition is incompatible.',{itemName=item.name})
                return false
            end
            ids[item.name]=row.id
        end
        return true
    end)
    if not ok then return Result.Err('database_unavailable','Item definition installation was not confirmed; retry is safe.') end
    if not committed then return failure or Result.Err('database_unavailable','Item definition installation rolled back.') end
    return Result.Ok({definitions=ids})
end
