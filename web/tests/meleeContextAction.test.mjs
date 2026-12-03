import assert from 'node:assert/strict';
import {equipmentBusyMessage,equipmentFailureMessage} from '../src/equipmentPresentation.js';
import {canUseInventoryItem,isNativeFirearm,isNativeMelee,isNativeLasso,directUtilitySlot,loadMeleeContextAction} from '../src/meleeContextAction.js';
for (const [name,slot] of [['weapon_kit_camera_advanced','weapon_utility_quinary'],['weapon_kit_binoculars_improved','weapon_utility_senary'],
 ['weapon_kit_camera','weapon_utility_quaternary'],['weapon_kit_binoculars','weapon_utility_tertiary'],
 ['weapon_kit_metal_detector','weapon_utility_septenary'],['weapon_fishingrod','weapon_utility_octonary']]) {
 assert.equal(directUtilitySlot({name}),slot);
 for (const action of ['equip','unequip']) {
  const menu={};await loadMeleeContextAction(menu,42,async()=>({data:{ok:true,value:{identity:{epoch:'e'},options:[{action,slot}]}}}),()=>true,false,false,slot);
  assert.equal(menu.equipmentAction.option.action,action);
 }
 const menu={};await loadMeleeContextAction(menu,42,async()=>({data:{ok:true,value:{identity:{epoch:'e'},options:[{action:'equip',slot:'weapon'}]}}}),()=>true,false,false,slot);
 assert.equal(menu.equipmentAction,null,'utility shortcut cannot select an unrelated slot');
}
{
 const slots=directUtilitySlot({name:'weapon_melee_davy_lantern'});
 assert.deepEqual(slots,['weapon_utility','weapon_utility_secondary']);
 const menu={};const options=slots.map(slot=>({action:'equip',slot}));
 await loadMeleeContextAction(menu,42,async()=>({data:{ok:true,value:{identity:{epoch:'e'},options}}}),()=>true,false,false,slots);
 assert.equal(menu.equipmentAction.option,options[0],'Davy chooses only a server-authorized empty slot');
 const mixed={};await loadMeleeContextAction(mixed,42,async()=>({data:{ok:true,value:{identity:{epoch:'e'},options:[options[0],{action:'unequip',slot:slots[1]}]}}}),()=>true,false,false,slots);
 assert.equal(mixed.equipmentAction,null,'mixed Davy intents remain ambiguous');
}
assert(isNativeLasso({name:'weapon_lasso'}));assert(isNativeLasso({name:'weapon_lasso_reinforced'}));
assert(!isNativeLasso({name:'weapon_kit_binoculars'}));
{
 const menu={};const option={action:'equip',slot:'weapon_utility',replacing:true};
 await loadMeleeContextAction(menu,42,async()=>({data:{ok:true,value:{identity:{epoch:'e'},options:[option]}}}),()=>true,false,true);
 assert.equal(menu.equipmentAction.option.action,'equip','replacement remains one canonical equip request');
 assert.equal(menu.equipmentAction.option.replacing,true);
}
{
 const menu={};const options=[{action:'equip',slot:'weapon_utility'},{action:'equip',slot:'weapon_utility_secondary'}];
 await loadMeleeContextAction(menu,42,async()=>({data:{ok:true,value:{identity:{epoch:'e'},options}}}),()=>true,false,true);
 assert.equal(menu.equipmentAction.option,options[0],'two authorized empty Lasso slots expose one direct Equip');
}
for (const action of ['equip','unequip']) {
 for (const slot of ['weapon_utility','weapon_utility_secondary']) {
  const menu={};await loadMeleeContextAction(menu,42,async()=>({data:{ok:true,value:{identity:{epoch:'e'},options:[{action,slot}]}}}),()=>true,false,true);
  assert.equal(menu.equipmentAction.option.action,action);
 }
}
for (const options of [[],[{action:'equip',slot:'weapon'}],[{action:'equip',slot:'weapon_utility'},{action:'unequip',slot:'weapon_utility_secondary'}]]) {
 const menu={};await loadMeleeContextAction(menu,42,async()=>({data:{ok:true,value:{identity:{epoch:'e'},options}}}),()=>true,false,true);
 assert.equal(menu.equipmentAction,null,'unavailable/ambiguous Lasso options cannot mutate');
}
for (const name of ['weapon_bow', 'weapon_kit_binoculars', 'weapon_thrown_throwing_knives', 'weapon_revolver_cattleman', 'ammo_arrow_poison', 'ammo_throwing_knives_regular']) {
 assert.equal(canUseInventoryItem({name,usable:1}),false,'dedicated controls override stale usable flag: '+name);
}
assert.equal(canUseInventoryItem({name:'consumable_apple',usable:1}),true);
assert.equal(canUseInventoryItem({name:'consumable_apple',usable:0}),false);
assert.equal(canUseInventoryItem(),false);
for(const name of ['knife','machete','hammer','cleaver','hatchet']) assert(isNativeMelee({name:'weapon_melee_'+name}));
for(const name of ['weapon_melee_davy_lantern','weapon_revolver_cattleman','consumable_apple']) assert(!isNativeMelee({name}));
for(const action of ['equip','unequip']) {
 const menu={};let writes=0;
 await loadMeleeContextAction(menu,42,async(route,payload)=>{
  assert.equal(route,'Feather:Inventory:NativeEquipmentOptions');assert.equal(payload.itemId,42);writes++;
  return {data:{ok:true,value:{options:[{action,slot:'weapon_melee_secondary'}],identity:{epoch:'e'}}}};
 },()=>true);
 assert.equal(menu.equipmentAction.option.action,action);assert.equal(menu.equipmentAction.itemId,42);assert.equal(menu.equipmentLoading,false);assert.equal(writes,1);
}
for(const options of [[],[{action:'repair',slot:'weapon_melee'}],[{action:'equip',slot:'weapon'}],[{action:'equip',slot:'weapon_melee'},{action:'unequip',slot:'weapon_melee'}]]) {
 const menu={};await loadMeleeContextAction(menu,42,async()=>({data:{ok:true,value:{options,identity:{epoch:'e'}}}}),()=>true);assert.equal(menu.equipmentAction,null);
}
let resolve;let current=true;const menu={};
const pending=loadMeleeContextAction(menu,42,()=>new Promise(r=>{resolve=r}),()=>current);
assert(menu.equipmentLoading);current=false;
resolve({data:{ok:true,value:{options:[{action:'equip',slot:'weapon_melee'}],identity:{epoch:'old'}}}});await pending;
assert.equal(menu.equipmentAction,null,'closed/replaced context must not receive late action');
const failed={};await loadMeleeContextAction(failed,42,async()=>{throw Error('offline')},()=>true);assert.equal(failed.equipmentAction,null);assert.equal(failed.equipmentLoading,false);
console.log('PASS melee context: authoritative action, read-only fetch, late context refusal and failure without retry');

for (const name of ['revolver_cattleman','pistol_m1899','repeater_henry','rifle_boltaction','sniperrifle_carcano','shotgun_pump']) assert(isNativeFirearm({name:'weapon_'+name}));
assert(!isNativeFirearm({name:'weapon_kit_binoculars'}));

// Exercise the actual App handlers: one click submits only the equipment route.
const {readFileSync}=await import('node:fs');
const {runInNewContext}=await import('node:vm');
const app=readFileSync(new URL('../src/App.vue',import.meta.url),'utf8');
const pick=(from,to)=>app.slice(app.indexOf(from),app.indexOf(to,app.indexOf(from)));
for(const ok of [true,false]) {
 let complete,calls=0,generation=0,closed=0;
 const ref=(value)=>({value});
 const scope={characterId:'c',sessionId:'s',epoch:'e'};
 const ctx={equipmentBusyMessage,equipmentFailureMessage,equipmentBusy:ref(false),ammoBusy:ref(false),mutationBusy:ref(false),contextIsDirectEquipment:ref(true),
  contextMenu:ref({equipmentAction:{itemId:42,scope,option:{action:'equip',slot:'weapon_melee'}}}),
  contextStack:()=>({items:[{id:42}]}),equipmentScope:ref(null),equipmentItem:ref(null),
  equipmentPanel:ref(null),equipmentSlots:ref([]),equipmentMessage:ref(''),
  equipmentLifetime:{capture:()=>generation,current:(ticket)=>ticket===generation},
  withMutationBusy:async(_,fn)=>fn(),
  api:{post:(route,payload)=>{calls++;assert.equal(route,'Feather:Inventory:NativeEquipmentChange');assert.equal(payload.itemId,42);assert.equal(payload.scope.epoch,'e');return new Promise(r=>{complete=r});}},
 };
 ctx.closeAmmoPanel=()=>{generation++;ctx.equipmentScope.value=null;};
 ctx.closeEquipmentPanel=()=>{generation++;closed++;ctx.equipmentScope.value=null;};
 runInNewContext(pick('async function onContextDirectEquipment()', 'async function onContextEquipment()')+
  pick('async function changeEquipment(', 'async function onContextAmmo()')+';globalThis.activate=onContextDirectEquipment;',ctx);
 const operation=ctx.activate();await ctx.activate();assert.equal(calls,1,'duplicate click refused while request pending');
 complete({data:{ok}});await operation;assert.equal(calls,1,'no automatic mutation retry');
 assert.equal(closed,ok?1:0);if(!ok)assert.equal(ctx.equipmentMessage.value,'ui_equipment_uncertain');
}
