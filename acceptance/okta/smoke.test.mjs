import test from 'node:test';
import assert from 'node:assert/strict';
import { boundedRestoreProfile, sameProfile, matchingEvents } from './smoke.mjs';

test('snapshot preserves bounded scalar attributes and omits nulls',()=>{
  assert.deepEqual(boundedRestoreProfile({givenName:'Alice',active:true,count:0,department:null}),{givenName:'Alice',active:true,count:0});
  assert.deepEqual(boundedRestoreProfile({}),{});
});
test('snapshot rejects secret-like keys, nested values and unsafe key syntax',()=>{
  for(const value of [null,[],{password:'fake'},{apiKey:'fake'},{accessToken:'fake'},JSON.parse('{"__proto__":"fake"}'),{constructor:'fake'},{'a b':'fake'},{nested:{a:1}},{members:[]},{value:'\u0000'},{value:'é'.repeat(1025)},{value:Infinity}]){
    assert.equal(boundedRestoreProfile(value),null);
  }
});
test('snapshot enforces total size and attribute count',()=>{
  assert.equal(boundedRestoreProfile(Object.fromEntries(Array.from({length:65},(_,i)=>['field'+i,1]))),null);
  assert.equal(boundedRestoreProfile(Object.fromEntries(Array.from({length:9},(_,i)=>['field'+i,'a'.repeat(2048)]))),null);
});
test('restoration comparison requires all keys and exact scalar values',()=>{
  assert.equal(sameProfile({a:null,b:true},{b:true,a:null}),true);
  assert.equal(sameProfile({a:null},{b:null}),false);
  assert.equal(sameProfile({a:1},{a:'1'}),false);
  assert.equal(sameProfile({a:null},{}),false);
});
test('provider events must match the exact user, app, type, time and unseen UUID',()=>{
  const since='2026-12-13T11:51:40.000Z',uid='user-a',appId='app-a',type='application.provision.user.deactivate';
  const event={eventType:type,target:[{id:uid},{id:appId}],published:since,uuid:'fresh',outcome:{result:'SUCCESS'}};
  const result=matchingEvents([event,{...event,uuid:'seen'},{...event,target:[{id:uid}]},{...event,target:[{id:'user-b'},{id:appId}]},{...event,eventType:'other'},{...event,published:'2026-12-13T11:51:39.999Z'},{...event,uuid:null}],{types:[type],uid,appId,since,seen:new Set(['seen'])});
  assert.deepEqual(result,[event]);
});
