local sync,caller,catalog,fail,queries
FeatherMySQL={}
dofile(arg[1]..'/../feather-mysql/server/validation.lua')
Result={Ok=function(value) return {ok=true,value=value} end,
    Err=function(code,message) return {ok=false,error={code=code,message=message}} end}
InventoryReadiness={state='ready'}
exports=function(name,fn) assert(name=='SynchronizeWeaponCatalog');sync=fn end
GetInvokingResource=function() return caller end
LoadResourceFile=function(resource,path)
    assert(resource=='feather-weapons' and path=='data/item_catalog.json')
    return 'catalog'
end
json={decode=function() return catalog end}
DB={transaction=function(fn)
    return fn({exec=function(sql,...)
        local parameters={...}
        queries=queries+1
        assert(sql:find('ON DUPLICATE KEY UPDATE',1,true))
        assert(not sql:find('`id`=',1,true) and not sql:find('inventory_items',1,true))
        assert(#parameters==#catalog.items*10)
        local request,reason=FeatherMySQL.validate('exec',sql,parameters)
        assert(request,reason)
        assert(request.count==#catalog.items*10)
        assert(type(parameters[1])=='string','DB.* accepts scalar varargs, not a parameter table')
        if fail then error('injected SQL failure') end
        -- feather-mysql/server/results.lua returns a numeric affected count for
        -- exec, including zero for a repeat. No row-query method is provided.
        return 0
    end})
end}
dofile(arg[1]..'/server/services/weapon_catalog_sync.lua')
local function reset()
    caller='feather-weapons';fail=false;queries=0
    catalog={version=1,items={{name='weapon_bow',display_name='Bow',description='Bow',
        max_quantity=20,max_stack_size=1,weight=2,usable=0,category_id=3,type='item_weapon',instance_mode='unique'}}}
end
reset();assert(sync().ok and queries==1)
assert(sync().ok and queries==2,'unchanged rows remain a valid idempotent upsert')
reset()
for index=2,130 do
    local row={}
    for key,value in pairs(catalog.items[1]) do row[key]=value end
    row.name='weapon_test_'..index
    catalog.items[index]=row
end
assert(sync().ok and queries==1,'full catalog must accept 1300 scalar parameters')
reset();caller='untrusted';assert(not sync().ok and queries==0)
reset();catalog.items[1].usable=2;assert(not sync().ok and queries==0)
reset();catalog.items[1].name="bad' SQL";assert(not sync().ok and queries==0)
reset();catalog.items[2]=catalog.items[1];assert(not sync().ok and queries==0)
reset();catalog.version=2;assert(not sync().ok and queries==0)
reset();InventoryReadiness.state='starting';assert(not sync().ok and queries==0);InventoryReadiness.state='ready'
reset();fail=true;assert(not sync().ok and queries==1,'persistence failure cannot retry automatically')
print('PASS Inventory catalog synchronization: trusted caller, ready gate, strict definitions, one parameterized transaction, stable IDs, idempotence and failure without retry')
