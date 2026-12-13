import test from 'node:test';
import assert from 'node:assert/strict';
import { boundedRestoreProfile, sameProfile, matchingEvents, readBackUser, groupReadiness, exactGroup, exerciseGroupLifecycle, recoverOrphanGroup, exerciseSecurity } from './smoke.mjs';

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

test('readback uses only fixed-origin authenticated GET and checks persisted values',async()=>{
  const token='a'.repeat(43),id='synthetic-id';
  const user={schemas:['urn:ietf:params:scim:schemas:core:2.0:User'],id,userName:'alice@crmable.app',active:false,name:{givenName:'Alice',familyName:'Example'},emails:[{value:'alice@crmable.app'}]};
  const fetcher=async(url,options)=>{
    assert.equal(url,'https://scim.crmable.app/scim/v2/Users/synthetic-id');
    assert.equal(options.method,'GET');
    assert.equal(options.redirect,'error');
    assert.equal(options.headers.Authorization,'Bearer '+token);
    return {status:200,json:async()=>user};
  };
  await readBackUser({familyName:'Example',email:'alice@crmable.app',token,id,active:false,givenName:'Alice',fetcher});
  await assert.rejects(readBackUser({familyName:'Example',email:'alice@crmable.app',token,id,active:true,givenName:'Alice',fetcher}),/mismatch/);
  await assert.rejects(readBackUser({familyName:'Example',email:'alice@crmable.app',token,id,active:false,givenName:'Other',fetcher}),/mismatch/);
  await assert.rejects(readBackUser({familyName:'Example',email:'alice@crmable.app',token,id,active:false,givenName:'Alice',fetcher:async()=>({status:401})}),/rejected/);
  await assert.rejects(readBackUser({familyName:'Example',email:'alice@crmable.app',token,id:'../../other',active:false,givenName:'Alice',fetcher:async()=>assert.fail('network must not run')}),/identifier/);
  await assert.rejects(readBackUser({familyName:'Example',email:'alice@crmable.app',token:'',id,active:false,givenName:'Alice',fetcher:async()=>assert.fail('network must not run')}),/credential/);
});

test('baseline independently checks exact profile and unique scoped filter result',async()=>{
  const args={token:'a'.repeat(43),id:'synthetic-id',active:true,givenName:'Alice',familyName:'Example',email:'alice@crmable.app',unique:true};
  const user={schemas:['urn:ietf:params:scim:schemas:core:2.0:User'],id:args.id,userName:'alice@crmable.app',active:true,name:{givenName:'Alice',familyName:'Example'},emails:[{value:args.email}]};
  const list={schemas:['urn:ietf:params:scim:api:messages:2.0:ListResponse'],totalResults:1,Resources:[user]};
  const requests=[];
  const fetcher=async(url,options)=>{
    requests.push(url);assert.equal(options.method,'GET');assert.equal(options.redirect,'error');assert.equal(options.headers.Authorization,'Bearer '+args.token);
    if(url.includes('?')){
      const parsed=new URL(url);assert.equal(parsed.pathname,'/scim/v2/Users');assert.equal(parsed.searchParams.get('filter'),'userName eq "alice@crmable.app"');assert.equal(parsed.searchParams.get('count'),'2');
    }
    return {status:200,json:async()=>url.includes('?')?list:user};
  };
  await readBackUser({...args,fetcher});assert.equal(requests.length,2);
  for(const change of [{totalResults:2},{Resources:[]},{Resources:[{...user,id:'other'}]}]){
    await assert.rejects(readBackUser({...args,fetcher:async url=>({status:200,json:async()=>url.includes('?')?{...list,...change}:user})}),/uniqueness/);
  }
  for(const change of [{name:{givenName:'Alice',familyName:'Wrong'}},{emails:[]},{password:'fake'}]){
    await assert.rejects(readBackUser({...args,fetcher:async()=>({status:200,json:async()=>({...user,...change})})}),/mismatch/);
  }
});

test('group preflight distinguishes push groups from app assignment groups',()=>{
  const baseline={features:['GROUP_PUSH'],assignedGroups:[{id:'assignment'}],mappings:[],sourceGroups:[],downstreamGroups:[],assignmentGroupId:'assignment'};
  assert.deepEqual(groupReadiness(baseline),{groupPushEnabled:true,assignmentGroupNotPushed:true,dedicatedSourceCount:0,dedicatedSourceNotAssigned:true,dedicatedMappingCount:0,dedicatedDownstreamCount:0});
  const group={id:'push',type:'OKTA_GROUP',profile:{name:'Scimable Acceptance Push'}};
  assert.equal(groupReadiness({...baseline,sourceGroups:[group],assignedGroups:[{id:'push'}]}).dedicatedSourceNotAssigned,false);
  assert.equal(groupReadiness({...baseline,mappings:[{sourceGroupId:'assignment'}]}).assignmentGroupNotPushed,false);
  assert.equal(groupReadiness({...baseline,features:[]}).groupPushEnabled,false);
  assert.equal(groupReadiness({...baseline,sourceGroups:[group,group]}).dedicatedSourceCount,2);
  assert.equal(groupReadiness({...baseline,sourceGroups:[group],mappings:[{sourceGroupId:'push'}]}).dedicatedMappingCount,1);
});

test('group readback rejects duplicate, wrong IDs, wrong name and unrelated members',()=>{
  const expected={id:'group-1',name:'Scimable Acceptance Push',memberIds:['alice']};
  const group={id:'group-1',displayName:expected.name,schemas:['urn:ietf:params:scim:schemas:core:2.0:Group'],members:[{value:'alice'}]};
  assert.equal(exactGroup(group,expected),true);
  for(const change of [{id:'other'},{displayName:'wrong'},{members:[{value:'other'}]},{members:[{value:'alice'},{value:'alice'}]},{members:[]},{schemas:[]}]){
    assert.equal(exactGroup({...group,...change},expected),false);
  }
});
test('group lifecycle refuses existing namespace before any write',async()=>{
  const calls=[];
  const api=async(method,path)=>{calls.push(method);assert.equal(method,'GET');return {status:200,body:path.includes('search=')?[{profile:{name:'Scimable Acceptance Push'}}]:[],hasNext:false};};
  await assert.rejects(exerciseGroupLifecycle({api,scimGet:async()=>assert.fail('must not reach SCIM'),uid:'00uAlice',scimId:'alice',appId:'0oaApp',assignmentGroupId:'00gAssignment',marker:'crmable-r3-00000000-0000-4000-8000-000000000000'}),/namespace not empty/);
  assert.ok(calls.length>0);
});

test('group lifecycle proves resumed membership convergence and deletes only its owned objects',async()=>{
  const name='Scimable Acceptance Push',renamed=name+' Renamed',marker='crmable-r3-00000000-0000-4000-8000-000000000000';
  let source=null,mapping=null,downstream=null,sourceMembers=[],deletePending=false;
  const calls=[];
  const copy=x=>structuredClone(x);
  const response=(status,body)=>({status,body:copy(body),hasNext:false});
  const sync=()=>{if(mapping?.status==='ACTIVE')downstream={id:'scimGroup',displayName:source.profile.name,schemas:['urn:ietf:params:scim:schemas:core:2.0:Group'],members:sourceMembers.map(()=>({value:'scimAlice'}))};};
  const api=async(method,path,payload)=>{
    calls.push([method,path]);
    const url=new URL(path,'https://example.test'),p=url.pathname;
    if(method==='GET'){
      if(p==='/api/v1/groups')return response(200,source&&url.searchParams.get('search')==='profile.name eq '+JSON.stringify(source.profile.name)?[source]:[]);
      if(p.endsWith('/mappings'))return response(200,mapping?[mapping]:[]);
      if(p.endsWith('/mappings/map1'))return mapping?response(200,mapping):response(404,null);
      if(p==='/api/v1/groups/00gTest/apps')return response(200,[]);
      if(p==='/api/v1/groups/00gTest/users')return response(200,sourceMembers);
      if(p==='/api/v1/groups/00gTest')return source?response(200,source):response(404,null);
    }
    if(method==='POST'&&p==='/api/v1/groups'){source={id:'00gTest',type:'OKTA_GROUP',profile:payload.profile};return response(200,source);}
    if(method==='POST'&&p.endsWith('/mappings')){assert.equal(payload.sourceGroupId,'00gTest');mapping={id:'map1',sourceGroupId:'00gTest',targetGroupId:'00gTarget',status:'ACTIVE'};sync();return response(201,mapping);}
    if(p==='/api/v1/groups/00gTest/users/00uAlice'){sourceMembers=method==='PUT'?[{id:'00uAlice'}]:[];sync();return response(204,null);}
    if(method==='PUT'&&p==='/api/v1/groups/00gTest'){source.profile=payload.profile;sync();return response(200,source);}
    if(method==='PATCH'&&p.endsWith('/mappings/map1')){mapping.status=payload.status;sync();return response(200,mapping);}
    if(method==='DELETE'&&p.endsWith('/mappings/map1')){assert.equal(url.searchParams.get('deleteTargetGroup'),'true');assert.equal(mapping.status,'INACTIVE');deletePending=true;return response(202,null);}
    if(method==='DELETE'&&p==='/api/v1/groups/00gTest'){assert.equal(mapping,null);source=null;return response(204,null);}
    assert.fail('unexpected operation '+method+' '+path);
  };
  const scimGet=async(path)=>{
    const url=new URL(path,'https://example.test');
    if(url.pathname==='/Groups/scimGroup')return downstream?response(200,downstream):response(404,null);
    assert.equal(url.pathname,'/Groups');
    const rows=downstream&&url.searchParams.get('filter')==='displayName eq '+JSON.stringify(downstream.displayName)?[downstream]:[];
    return response(200,{schemas:['urn:ietf:params:scim:api:messages:2.0:ListResponse'],Resources:rows,totalResults:rows.length});
  };
  await exerciseGroupLifecycle({api,scimGet,uid:'00uAlice',scimId:'scimAlice',appId:'0oaApp',assignmentGroupId:'00gAssignment',marker,attempts:2,pause:async()=>{if(deletePending){mapping=null;downstream=null;deletePending=false;}}});
  assert.equal(source,null);assert.equal(mapping,null);assert.equal(downstream,null);
  assert.equal(calls.filter(([m,p])=>m==='PUT'&&p.endsWith('/users/00uAlice')).length,2);
  assert.equal(calls.filter(([m,p])=>m==='DELETE'&&p.endsWith('/users/00uAlice')).length,2);
  assert.ok(calls.every(([,p])=>!p.includes('00gAssignment')));
});

function recoveryFixture({change={},members=[],apps=[],mappings=[],downstream=[],hasNext=false,absent=false}={}){
  const name='Scimable Acceptance Push',id='00gOrphan';
  let source=absent?null:{id,type:'OKTA_GROUP',created:'2026-12-13T16:20:55.000Z',profile:{name,description:'crmable-r3-00000000-0000-4000-8000-000000000000'},...change};
  const deletes=[];
  const api=async(method,path)=>{
    const u=new URL(path,'https://example.test');
    if(method==='DELETE'){assert.equal(u.pathname,'/api/v1/groups/'+id);deletes.push(path);source=null;return {status:204};}
    assert.equal(method,'GET');
    if(u.pathname==='/api/v1/groups')return {status:200,body:source&&u.searchParams.get('search')==='profile.name eq '+JSON.stringify(source.profile.name)?[source]:[],hasNext};
    if(u.pathname.endsWith('/mappings'))return {status:200,body:mappings,hasNext:false};
    if(u.pathname.endsWith('/users'))return {status:200,body:members,hasNext:false};
    if(u.pathname.endsWith('/apps'))return {status:200,body:apps,hasNext:false};
    if(u.pathname==='/api/v1/groups/'+id)return source?{status:200,body:source}:{status:404};
    assert.fail('unexpected recovery call '+path);
  };
  const scimGet=async()=>({status:200,body:{schemas:['urn:ietf:params:scim:api:messages:2.0:ListResponse'],Resources:downstream,totalResults:downstream.length}});
  return {deletes,run:()=>recoverOrphanGroup({api,scimGet,appId:'0oaApp',assignmentGroupId:'00gAssignment',uid:'00uAlice',attempts:2,pause:async()=>{}})};
}
test('recovery deletes only the recorded empty orphan and verifies absence',async()=>{
  const fixture=recoveryFixture();await fixture.run();assert.equal(fixture.deletes.length,1);
  await fixture.run();assert.equal(fixture.deletes.length,1);
});
test('recovery fails closed for foreign, nonempty, mapped or ambiguous state',async()=>{
  for(const config of [
    {change:{created:'2026-12-13T16:00:00Z'}},
    {change:{profile:{name:'Scimable Acceptance Push',description:'manual'}}},
    {change:{id:'00gAssignment'}},{change:{type:'APP_GROUP'}},
    {members:[{id:'00uAlice'}]},{apps:[{id:'0oaApp'}]},
    {mappings:[{sourceGroupId:'00gOrphan'}]},
    {downstream:[{id:'target'}]},{hasNext:true}
  ]){
    const fixture=recoveryFixture(config);await assert.rejects(fixture.run());assert.deepEqual(fixture.deletes,[]);
  }
});

test('run five recovery accepts only Alice or empty membership on the recorded orphan',async()=>{
  const change={created:'2026-12-13T17:23:59.000Z'};
  for(const members of [[],[{id:'00uAlice'}]]){
    const fixture=recoveryFixture({change,members});await fixture.run();assert.equal(fixture.deletes.length,1);
  }
  for(const members of [[{id:'00uOther'}],[{id:'00uAlice'},{id:'00uOther'}]]){
    const fixture=recoveryFixture({change,members});await assert.rejects(fixture.run());assert.equal(fixture.deletes.length,0);
  }
  const mapped=recoveryFixture({change,members:[{id:'00uAlice'}],mappings:[{sourceGroupId:'00gOrphan'}]});
  await assert.rejects(mapped.run());assert.equal(mapped.deletes.length,0);
});

test('run six recovery remains restricted to the recorded orphan and synthetic Alice',async()=>{
  const change={created:'2026-12-13T17:45:26.000Z'};
  for(const members of [[],[{id:'00uAlice'}]]){
    const fixture=recoveryFixture({change,members});await fixture.run();assert.equal(fixture.deletes.length,1);
  }
  for(const config of [{change,members:[{id:'00uOther'}]},{change,mappings:[{sourceGroupId:'00gOrphan'}]},{change,downstream:[{id:'target'}]},{change:{created:'2026-12-13T17:45:29Z'}}]){
    const fixture=recoveryFixture(config);await assert.rejects(fixture.run());assert.equal(fixture.deletes.length,0);
  }
});

test('run seven recovery remains restricted to the recorded orphan and synthetic Alice',async()=>{
  const change={created:'2026-12-13T20:38:20.000Z'};
  for(const members of [[],[{id:'00uAlice'}]]){
    const fixture=recoveryFixture({change,members});await fixture.run();assert.equal(fixture.deletes.length,1);
  }
  for(const config of [{change,members:[{id:'00uOther'}]},{change,mappings:[{sourceGroupId:'00gOrphan'}]},{change,downstream:[{id:'target'}]},{change:{created:'2026-12-13T20:38:23Z'}}]){
    const fixture=recoveryFixture(config);await assert.rejects(fixture.run());assert.equal(fixture.deletes.length,0);
  }
});

test('preflight counts renamed groups and their mappings',()=>{
  const group={id:'00gRenamed',type:'OKTA_GROUP',profile:{name:'Scimable Acceptance Push Renamed'}};
  const actual=groupReadiness({features:['GROUP_PUSH'],assignedGroups:[group],mappings:[{sourceGroupId:group.id}],sourceGroups:[group],downstreamGroups:[{displayName:group.profile.name}],assignmentGroupId:'00gAssignment'});
  assert.equal(actual.dedicatedSourceCount,1);
  assert.equal(actual.dedicatedMappingCount,1);
  assert.equal(actual.dedicatedDownstreamCount,1);
  assert.equal(actual.dedicatedSourceNotAssigned,false);
});
test('run eight recovery only accepts a recorded empty renamed orphan',async()=>{
  const change={created:'2026-12-13T22:01:34Z',profile:{name:'Scimable Acceptance Push Renamed',description:'crmable-r3-00000000-0000-4000-8000-000000000000'}};
  const fixture=recoveryFixture({change});await fixture.run();assert.equal(fixture.deletes.length,1);
  for(const config of [{change,members:[{id:'00uAlice'}]},{change,mappings:[{sourceGroupId:'00gOrphan'}]},{change:{...change,created:'2026-12-13T22:00:00Z'}}]){
    const bad=recoveryFixture(config);await assert.rejects(bad.run());assert.equal(bad.deletes.length,0);
  }
});

test('security runner uses fixed origin, verifies rollback, denies credentials and cleans owned resources',async()=>{
  const token='a'.repeat(48),marker='00000000-0000-4000-8000-000000000000',rows=new Map(),logs=[];
  const userSchema='urn:ietf:params:scim:schemas:core:2.0:User',groupSchema='urn:ietf:params:scim:schemas:core:2.0:Group',errorSchema='urn:ietf:params:scim:api:messages:2.0:Error';
  const response=(status,body)=>({status,json:async()=>body});
  const error=status=>response(status,{schemas:[errorSchema],status:String(status)});
  const fetcher=async(url,options)=>{
    assert.ok(url.startsWith('https://scim.crmable.app/scim/v2/'));
    assert.equal(options.redirect,'error');
    if(options.headers.Authorization!=='Bearer '+token)return error(401);
    const u=new URL(url),p=u.pathname.replace('/scim/v2',''),kind=p.split('/')[1];
    if(p==='/ServiceProviderConfig')return response(200,{});
    if(options.method==='POST'){
      const body=JSON.parse(options.body),id=kind==='Users'?'user-a':'group-a';
      const row={...body,id,...(kind==='Groups'?{members:[]}:{})};rows.set(p+'/'+id,row);return response(201,row);
    }
    if(options.method==='GET'&&u.searchParams.has('filter')){
      const Resources=[...rows].filter(([key])=>key.startsWith(p+'/')).map(([,v])=>v);
      return response(200,{schemas:['urn:ietf:params:scim:api:messages:2.0:ListResponse'],Resources,totalResults:Resources.length});
    }
    if(options.method==='GET')return rows.has(p)?response(200,rows.get(p)):error(404);
    if(options.method==='PATCH'){assert.equal(JSON.parse(options.body).Operations.length,2);return error(400);}
    if(options.method==='DELETE'){assert.ok(rows.delete(p));return response(204,null);}
    assert.fail('unexpected request');
  };
  assert.deepEqual(await exerciseSecurity({token,marker,fetcher,log:x=>logs.push(x)}),{crossDirectory:'blocked',revocation:'not-run'});
  assert.equal(rows.size,0);
  assert.ok(logs.includes('Security group PATCH rollback: PASS'));
  assert.ok(logs.some(x=>x.includes('BLOCKED')));
  await assert.rejects(exerciseSecurity({token,secondToken:token,marker,fetcher}));
});
