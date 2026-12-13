import { createPrivateKey, generateKeyPairSync, sign, createHash, randomUUID } from 'node:crypto';
import { pathToFileURL } from 'node:url';

// Pure acceptance checks. Importing this module performs no requests.
export function boundedRestoreProfile(snapshot) {
  const profileObject=Boolean(snapshot&&typeof snapshot==='object'&&!Array.isArray(snapshot));
  const entries=profileObject?Object.entries(snapshot):[];
  const safeKey=k=>/^[A-Za-z][A-Za-z0-9_.-]{0,63}$/.test(k)&&!/password|secret|token|credential|private.?key|api.?key|authorization|authentication|session|recovery|otp|pinCode|constructor|prototype/i.test(k);
  const safeValue=v=>v===null||typeof v==='boolean'||(typeof v==='number'&&Number.isFinite(v))||(typeof v==='string'&&Buffer.byteLength(v,'utf8')<=2048&&!/[\u0000-\u001f\u007f]/.test(v));
  const restorable=profileObject&&entries.length<=64&&Buffer.byteLength(JSON.stringify(snapshot),'utf8')<=16384&&entries.every(([k,v])=>safeKey(k)&&safeValue(v));
  return restorable?Object.fromEntries(entries.filter(([,v])=>v!==null)):null;
}

export const sameProfile=(a,b)=>a&&b&&Object.keys(a).length===Object.keys(b).length&&Object.entries(a).every(([k,v])=>Object.hasOwn(b,k)&&b[k]===v);

export function matchingEvents(events,{types,uid,appId,since,seen}) {
  return events.filter(e=>types.includes(e.eventType)&&e.target?.some(t=>t.id===uid)&&e.target?.some(t=>t.id===appId)&&Date.parse(e.published)>=Date.parse(since)&&typeof e.uuid==='string'&&!seen.has(e.uuid));
}

// Independent authenticated HTTP GET. Never log raw response, ID or token.
export async function readBackUser({token,id,active,givenName,familyName,email,unique=false,fetcher=fetch}) {
  if(typeof token!=='string'||!/^[A-Za-z0-9_-]{43,128}$/.test(token))throw new Error('Missing or invalid SCIM readback credential');
  if(typeof id!=='string'||!/^[A-Za-z0-9_-]{1,128}$/.test(id))throw new Error('Invalid downstream identifier');
  const response=await fetcher('https://scim.crmable.app/scim/v2/Users/'+encodeURIComponent(id),{
    method:'GET',redirect:'error',signal:AbortSignal.timeout(15000),
    headers:{Authorization:'Bearer '+token,Accept:'application/scim+json'}
  });
  if(response.status!==200)throw new Error('Downstream readback rejected');
  if(typeof familyName!=='string'||!familyName||typeof email!=='string'||!email)
    throw new Error('Missing expected profile');
  const matches=user=>Array.isArray(user?.schemas)&&user.schemas.includes('urn:ietf:params:scim:schemas:core:2.0:User')&&
    user.id===id&&user.userName==='alice@crmable.app'&&user.active===active&&user.name?.givenName===givenName&&
    user.name?.familyName===familyName&&Array.isArray(user.emails)&&user.emails.some(e=>e?.value===email)&&!Object.hasOwn(user,'password');
  if(!matches(await response.json()))throw new Error('Downstream readback mismatch');
  if(unique){
    const query=new URLSearchParams({filter:'userName eq "alice@crmable.app"',startIndex:'1',count:'2'});
    const listResponse=await fetcher('https://scim.crmable.app/scim/v2/Users?'+query,{
      method:'GET',redirect:'error',signal:AbortSignal.timeout(15000),
      headers:{Authorization:'Bearer '+token,Accept:'application/scim+json'}
    });
    if(listResponse.status!==200)throw new Error('Downstream filter rejected');
    const list=await listResponse.json();
    if(!Array.isArray(list?.schemas)||!list.schemas.includes('urn:ietf:params:scim:api:messages:2.0:ListResponse')||
      list.totalResults!==1||!Array.isArray(list.Resources)||list.Resources.length!==1||!matches(list.Resources[0]))
      throw new Error('Downstream uniqueness mismatch');
  }
}

// Read-only group inventory for the isolated acceptance app. No identifiers or names are logged.
export function groupReadiness({features,assignedGroups,mappings,sourceGroups,downstreamGroups,assignmentGroupId}) {
  const source=sourceGroups.filter(g=>groupNames.includes(g?.profile?.name)&&g.type==='OKTA_GROUP');
  const sourceIds=new Set(source.map(g=>g.id));
  const linked=mappings.filter(m=>sourceIds.has(m.sourceGroupId));
  const downstream=downstreamGroups.filter(g=>groupNames.includes(g?.displayName));
  return {
    groupPushEnabled:features.includes('GROUP_PUSH'),
    assignmentGroupNotPushed:!mappings.some(m=>m.sourceGroupId===assignmentGroupId),
    dedicatedSourceCount:source.length,
    dedicatedSourceNotAssigned:!assignedGroups.some(g=>sourceIds.has(g.id)),
    dedicatedMappingCount:linked.length,
    dedicatedDownstreamCount:downstream.length
  };
}

// All mutations are confined to a newly created, marker-owned synthetic group.
export const groupNames=['Scimable Acceptance Push','Scimable Acceptance Push Renamed'];
const groupSchema='urn:ietf:params:scim:schemas:core:2.0:Group';
const listSchema='urn:ietf:params:scim:api:messages:2.0:ListResponse';
const validId=id=>typeof id==='string'&&/^[A-Za-z0-9_-]{1,128}$/.test(id);
const check=(ok,label)=>{if(!ok)throw new Error(label);};
export function exactGroup(group,{id,name,memberIds}){
  return Boolean(group&&validId(group.id)&&(!id||group.id===id)&&
    Array.isArray(group.schemas)&&group.schemas.includes(groupSchema)&&group.displayName===name&&
    Array.isArray(group.members)&&group.members.length===memberIds.length&&
    group.members.every(m=>memberIds.includes(m?.value))&&
    new Set(group.members.map(m=>m?.value)).size===memberIds.length);
}
// Recover only an empty, unlinked synthetic source left by the recorded failed run.
// A name match alone is never authorization to delete an object.
export async function recoverOrphanGroup({api,scimGet,appId,assignmentGroupId,uid,log=()=>{},
  pause=()=>new Promise(r=>setTimeout(r,3000)),attempts=20}){
  check(/^0oa[A-Za-z0-9]+$/.test(appId)&&/^00g[A-Za-z0-9]+$/.test(assignmentGroupId),'invalid lab identifiers');
  const get=path=>api('GET',path);
  const maps='/api/v1/apps/'+appId+'/group-push/mappings';
  async function list(path){
    const r=await get(path);
    check(r.status===200&&Array.isArray(r.body)&&!r.hasNext,'incomplete recovery inventory');
    return r.body;
  }
  async function sources(n){
    const rows=await list('/api/v1/groups?'+new URLSearchParams({search:'profile.name eq '+JSON.stringify(n),limit:'100'}));
    check(rows.every(g=>g?.profile?.name===n),'unexpected recovery source');return rows;
  }
  async function noTargets(){
    for(const n of groupNames){
      const r=await scimGet('/Groups?'+new URLSearchParams({filter:'displayName eq '+JSON.stringify(n),startIndex:'1',count:'100'}));
      check(r.status===200&&Array.isArray(r.body?.schemas)&&r.body.schemas.includes(listSchema)&&
        Array.isArray(r.body.Resources)&&r.body.totalResults===0&&r.body.Resources.length===0,'downstream recovery namespace not empty');
    }
  }
  const allSources=async()=> (await sources(groupNames[0])).concat(await sources(groupNames[1]));
  await noTargets();
  const rows=await allSources();
  check(rows.length<=1,'ambiguous recovery source');
  if(!rows.length){log('Group recovery: PASS (already clean)');return;}
  const candidate=rows[0],gid=candidate.id,path='/api/v1/groups/'+gid,name=candidate.profile.name;
  // Restrict recovery to the recorded incidents, never a general namespace sweep.
  const windows=[['2026-12-13T16:20:54Z','2026-12-13T16:20:57Z'],['2026-12-13T17:23:58Z','2026-12-13T17:24:01Z'],['2026-12-13T17:45:25Z','2026-12-13T17:45:28Z'],['2026-12-13T20:38:19Z','2026-12-13T20:38:22Z'],['2026-12-13T22:01:33Z','2026-12-13T22:01:36Z']];
  const incident=g=>windows.findIndex(([from,to])=>Date.parse(g.created)>=Date.parse(from)&&Date.parse(g.created)<=Date.parse(to));
  const owned=g=>g?.id===gid&&/^00g[A-Za-z0-9]+$/.test(gid)&&gid!==assignmentGroupId&&
    g.type==='OKTA_GROUP'&&g.profile?.name===name&&
    /^crmable-r3-[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(g.profile?.description||'')&&
    incident(g)>=0&&(name===groupNames[0]||incident(g)===4);
  check(owned(candidate),'recovery source not owned by recorded run');
  const verify=async()=>{
    const r=await get(path);
    check(r.status===200&&owned(r.body)&&r.body.profile.description===candidate.profile.description,'recovery ownership changed');
    check(incident(r.body)===incident(candidate),'recovery incident changed');
    const members=await list(path+'/users?limit=2');
    check(members.length===0||(incident(candidate)>0&&incident(candidate)<4&&/^00u[A-Za-z0-9]+$/.test(uid||'')&&members.length===1&&members[0].id===uid),'recovery source has unrelated members');
    check((await list(path+'/apps?limit=2')).length===0,'recovery source has app assignments');
    const all=await list(maps+'?limit=100');
    check(!all.some(m=>m.sourceGroupId===gid||m.sourceGroupId===assignmentGroupId),'recovery source or assignment group mapped');
    check((await list(maps+'?'+new URLSearchParams({sourceGroupId:gid,limit:'100'}))).length===0,'recovery source has push mapping');
    check((await allSources()).length===1,'ambiguous recovery source');
    await noTargets();
  };
  await verify();
  await verify();
  log('Group recovery ownership and empty namespace: PASS');
  check((await api('DELETE',path)).status===204,'recovery delete rejected');
  for(let i=0;i<attempts;i++){
    const r=await get(path);
    check([200,404].includes(r.status),'recovery readback rejected');
    if(r.status===404&&(await allSources()).length===0){
      await noTargets();
      log('Group recovery deletion and clean namespace: PASS');return;
    }
    if(i+1<attempts)await pause();
  }
  throw new Error('recovery deletion unconfirmed');
}

export async function exerciseGroupLifecycle({api,scimGet,uid,scimId,appId,assignmentGroupId,marker,
  log=()=>{},pause=()=>new Promise(r=>setTimeout(r,3000)),attempts=30}){
  check(/^00u[A-Za-z0-9]+$/.test(uid)&&validId(scimId)&&/^0oa[A-Za-z0-9]+$/.test(appId)&&
    /^00g[A-Za-z0-9]+$/.test(assignmentGroupId)&&/^crmable-r3-[a-f0-9-]{36}$/.test(marker),'invalid lab identifiers');
  const [name,renamed]=groupNames;
  const maps='/api/v1/apps/'+appId+'/group-push/mappings';
  const get=path=>api('GET',path);
  const sourcePath=id=>'/api/v1/groups/'+id;
  async function oktaList(path){
    const r=await get(path);check(r.status===200&&Array.isArray(r.body)&&!r.hasNext,'incomplete Okta list');return r.body;
  }
  async function sourceList(n){
    const rows=await oktaList('/api/v1/groups?'+new URLSearchParams({search:'profile.name eq '+JSON.stringify(n),limit:'100'}));
    check(rows.every(g=>g?.profile?.name===n),'unexpected source lookup');return rows;
  }
  async function downstreamList(n){
    const r=await scimGet('/Groups?'+new URLSearchParams({filter:'displayName eq '+JSON.stringify(n),startIndex:'1',count:'100'}));
    check(r.status===200&&Array.isArray(r.body?.schemas)&&r.body.schemas.includes(listSchema)&&
      Array.isArray(r.body.Resources)&&r.body.totalResults===r.body.Resources.length&&
      r.body.Resources.every(g=>validId(g.id)&&g.displayName===n&&g.schemas?.includes(groupSchema)), 'incomplete SCIM group list');
    return r.body.Resources;
  }
  async function until(fn,label){
    for(let i=0;i<attempts;i++){if(await fn())return; if(i+1<attempts)await pause();}
    throw new Error(label);
  }
  let gid,mid,did,targetId,mappingAttempted=false;
  const profile=n=>({profile:{name:n,description:marker}});
  async function ownSource(){
    const r=await get(sourcePath(gid));
    check(r.status===200&&r.body?.id===gid&&r.body.type==='OKTA_GROUP'&&
      groupNames.includes(r.body.profile?.name)&&r.body.profile?.description===marker&&gid!==assignmentGroupId,'source ownership unproven');
    const assigned=await oktaList(sourcePath(gid)+'/apps?limit=100');
    check(assigned.length===0,'test group assigned to app');
    return r.body;
  }
  async function mappingList(){
    const rows=await oktaList(maps+'?'+new URLSearchParams({sourceGroupId:gid,limit:'100'}));
    check(rows.every(m=>m.sourceGroupId===gid&&validId(m.id))&&rows.length<=1,'mapping ownership ambiguous');
    return rows;
  }
  async function ownMapping(){
    const r=await get(maps+'/'+mid);
    check(r.status===200&&r.body?.id===mid&&r.body.sourceGroupId===gid&&(!targetId||r.body.targetGroupId===targetId),'mapping ownership unproven');return r.body;
  }
  async function verify(n,members){
    await until(async()=>{
      const rows=await downstreamList(n);
      check(rows.length<=1,'duplicate downstream group');
      if(!rows.length)return false;
      if(did)check(rows[0].id===did,'downstream identity changed');
      if(!exactGroup(rows[0],{id:did,name:n,memberIds:members}))return false;
      const detail=await scimGet('/Groups/'+encodeURIComponent(rows[0].id));
      if(detail.status===404)return false;
      check(detail.status===200,'SCIM group detail rejected');
      if(!exactGroup(detail.body,{id:rows[0].id,name:n,memberIds:members}))return false;
      did=rows[0].id;return true;
    },'downstream group state not observed');
  }
  const allMappings=await oktaList(maps+'?limit=100');
  check(!allMappings.some(m=>m.sourceGroupId===assignmentGroupId),'assignment group is pushed');
  for(const n of groupNames)check((await sourceList(n)).length===0&&(await downstreamList(n)).length===0,'test namespace not empty');
  log('Group lifecycle clean namespace: PASS');
  let primary,cleanup,cleanupStage='source ownership';
  try{
    const created=await api('POST','/api/v1/groups',profile(name));
    check(created.status===200&&/^00g[A-Za-z0-9]+$/.test(created.body?.id)&&created.body.type==='OKTA_GROUP'&&
      created.body.profile?.name===name&&created.body.profile?.description===marker,'source creation unconfirmed');
    gid=created.body.id;
    await ownSource();
    check((await oktaList(sourcePath(gid)+'/users?limit=100')).length===0,'source group is not empty');
    log('Group source create: PASS');
    mappingAttempted=true;
    const pushed=await api('POST',maps,{sourceGroupId:gid,targetGroupName:name,status:'ACTIVE'});
    check([200,201].includes(pushed.status)&&validId(pushed.body?.id)&&pushed.body.sourceGroupId===gid,'mapping creation unconfirmed');
    mid=pushed.body.id;
    await ownMapping();
    await verify(name,[]);
    await until(async()=>{const m=await ownMapping();check(m.status!=='ERROR','mapping error');if(m.status!=='ACTIVE'||!validId(m.targetGroupId))return false;targetId=m.targetGroupId;return true;},'target mapping identity not confirmed');
    log('Group push create and empty SCIM readback: PASS');
    await ownSource();
    check((await api('PUT',sourcePath(gid)+'/users/'+uid)).status===204,'add member rejected');
    await verify(name,[scimId]);
    log('Group member add and independent readback: PASS');
    await ownSource();
    check((await api('DELETE',sourcePath(gid)+'/users/'+uid)).status===204,'remove member rejected');
    await verify(name,[]);
    log('Group member removal and independent readback: PASS');
    await ownSource();
    const updated=await api('PUT',sourcePath(gid),profile(renamed));
    check(updated.status===200&&updated.body?.id===gid&&updated.body.profile?.name===renamed,'rename rejected');
    await verify(renamed,[]);
    check((await downstreamList(name)).length===0,'old downstream name still present');
    log('Group rename and stable SCIM ID: PASS');
    await ownMapping();
    check((await api('PATCH',maps+'/'+mid,{status:'INACTIVE'})).status===200,'mapping pause rejected');
    await until(async()=>{const m=await ownMapping();check(m.status!=='ERROR','mapping error');return m.status==='INACTIVE';},'mapping not inactive');
    await ownSource();
    check((await api('PUT',sourcePath(gid)+'/users/'+uid)).status===204,'paused member add rejected');
    await until(async()=>{const users=await oktaList(sourcePath(gid)+'/users?limit=100');return users.length===1&&users[0].id===uid;},'source membership not observed');
    await verify(renamed,[]);
    check((await api('PATCH',maps+'/'+mid,{status:'ACTIVE'})).status===200,'mapping resume rejected');
    await until(async()=>{const m=await ownMapping();check(m.status!=='ERROR','mapping error');return m.status==='ACTIVE';},'mapping not active');
    await verify(renamed,[scimId]);
    await ownSource();
    check((await api('DELETE',sourcePath(gid)+'/users/'+uid)).status===204,'resync member removal rejected');
    await verify(renamed,[]);
    log('Group repeat synchronization and uniqueness: PASS');
  }catch(e){primary=e;if(!gid)log('Group creation not confirmed; inspect dedicated namespace before retry');}
  finally{
    if(gid){
      try{
        await ownSource();
        if(mappingAttempted){
          cleanupStage='mapping ownership';
          const rows=await mappingList();
          if(mid)check(rows.length===1&&rows[0].id===mid,'mapping missing or changed');
          if(rows.length){
            mid=rows[0].id;
            const m=await ownMapping();
            // Only delete target if independently bound to this run's created group.
            check(did&&validId(did)&&targetId&&m.targetGroupId===targetId,'downstream ownership unconfirmed; manual cleanup required');
            cleanupStage='mapping pause';
            if(m.status==='ACTIVE'){
              check((await api('PATCH',maps+'/'+mid,{status:'INACTIVE'})).status===200,'mapping pause rejected');
            }
            await until(async()=>['INACTIVE','ERROR'].includes((await ownMapping()).status),'mapping not deletable');
            cleanupStage='downstream ownership';
            const candidates=(await downstreamList(name)).concat(await downstreamList(renamed));
            check(candidates.length===1&&candidates[0].id===did,'downstream deletion ownership unproven');
            cleanupStage='mapping delete';
            const deleted=await api('DELETE',maps+'/'+mid+'?deleteTargetGroup=true');
            log('Group cleanup mapping DELETE: HTTP '+deleted.status);
            // A successful asynchronous response is not proof of deletion.
            check([200,202,204].includes(deleted.status),'mapping deletion rejected');
            cleanupStage='mapping and downstream readback';
            await until(async()=>{
              const detail=await scimGet('/Groups/'+encodeURIComponent(did));
              check([200,404].includes(detail.status),'SCIM deletion check rejected');
              const remaining=await mappingList();
              check(remaining.every(m=>m.id===mid),'mapping identity changed');
              const mapping=await get(maps+'/'+mid);
              check([200,404].includes(mapping.status),'mapping deletion read rejected');
              if(mapping.status===200)check(mapping.body?.id===mid&&mapping.body.sourceGroupId===gid&&mapping.body.targetGroupId===targetId,'mapping identity changed');
              return mapping.status===404&&remaining.length===0&&detail.status===404&&(await downstreamList(name)).length===0&&(await downstreamList(renamed)).length===0;
            },'downstream deletion not observed');
            log('Group mapping and downstream deletion: PASS');
          }else{
            throw new Error('ambiguous mapping creation; manual cleanup required');
          }
        }
        cleanupStage='source deletion ownership';
        await ownSource();
        check((await mappingList()).length===0,'source still mapped');
        check((await oktaList(sourcePath(gid)+'/users?limit=2')).every(u=>u.id===uid),'source has unrelated members');
        cleanupStage='source delete';
        check((await api('DELETE',sourcePath(gid))).status===204,'source deletion rejected');
        cleanupStage='source deletion readback';
        await until(async()=>{const r=await get(sourcePath(gid));check([200,404].includes(r.status),'source deletion read rejected');return r.status===404&&(await sourceList(name)).length===0&&(await sourceList(renamed)).length===0;},'source deletion unconfirmed');
        log('Group source cleanup: PASS');
      }catch(e){cleanup=e;log('Group cleanup blocked at: '+cleanupStage);}
    }
  }
  if(primary||cleanup)throw new Error((primary?'Group lifecycle failed':'Group lifecycle completed')+(cleanup?'; cleanup blocked':''));
  check(gid&&mid&&did,'incomplete lifecycle');
}


const securityUserSchema='urn:ietf:params:scim:schemas:core:2.0:User';
const securityPatchSchema='urn:ietf:params:scim:api:messages:2.0:PatchOp';
const securityErrorSchema='urn:ietf:params:scim:api:messages:2.0:Error';
const validToken=t=>typeof t==='string'&&/^[A-Za-z0-9_-]{43,128}$/.test(t);

// Direct SCIM acceptance, separate from IdP lifecycle. Only fresh synthetic resources.
export async function exerciseSecurity({token,secondToken,marker,fetcher=fetch,log=()=>{}}){
  check(validToken(token)&&(!secondToken||(validToken(secondToken)&&secondToken!==token)),'invalid security credentials');
  check(/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(marker),'invalid security marker');
  const userName='r3-security-'+marker+'@example.test',displayName='r3-security-'+marker;
  const owned=[];
  let phase='authentication';
  const request=async(method,path,credential,data)=>{
    const result=await fetcher('https://scim.crmable.app/scim/v2'+path,{method,redirect:'error',signal:AbortSignal.timeout(15000),
      headers:{Accept:'application/scim+json',...(credential?{Authorization:'Bearer '+credential}:{}),...(data?{'Content-Type':'application/scim+json'}:{})},...(data?{body:JSON.stringify(data)}:{})});
    let body;try{body=await result.json();}catch{body=null;}
    return {status:result.status,body};
  };
  const expect=(r,status)=>{check(r.status===status,'unexpected security status');return r.body;};
  const denial=(r,status)=>{
    const body=expect(r,status);
    check(body?.schemas?.includes(securityErrorSchema)&&String(body.status)===String(status),'invalid SCIM error');
  };
  const pathFor=(kind,id)=>'/'+kind+'/'+encodeURIComponent(id);
  const list=async(kind,credential)=>{
    const name=kind==='Users'?userName:displayName,key=kind==='Users'?'userName':'displayName';
    const body=expect(await request('GET','/'+kind+'?'+new URLSearchParams({filter:key+' eq '+JSON.stringify(name),startIndex:'1',count:'2'}),credential),200);
    check(body?.schemas?.includes(listSchema)&&Array.isArray(body.Resources)&&body.totalResults===body.Resources.length&&body.Resources.every(row=>validId(row.id)&&row[key]===name),'incomplete security list');
    return body.Resources;
  };
  const matches=(kind,row,id)=>kind==='Users'?row?.id===id&&row.userName===userName&&row.schemas?.includes(securityUserSchema)&&row.active===true:
    exactGroup(row,{id,name:displayName,memberIds:[]});
  const create=async(kind,credential)=>{
    check((await list(kind,credential)).length===0,'security namespace not empty');
    const data=kind==='Users'?{schemas:[securityUserSchema],userName,active:true}:{schemas:[groupSchema],displayName};
    const row=expect(await request('POST','/'+kind,credential,data),201);
    check(validId(row?.id)&&matches(kind,row,row.id),'security create not confirmed');
    const record={kind,id:row.id,credential};
    owned.push(record);
    return record;
  };
  const read=async(record)=>{
    const body=expect(await request('GET',pathFor(record.kind,record.id),record.credential),200);
    check(matches(record.kind,body,record.id),'security owned resource changed');
    const rows=await list(record.kind,record.credential);
    check(rows.length===1&&matches(record.kind,rows[0],record.id),'security uniqueness changed');
  };
  const patch=(record,credential,operations)=>request('PATCH',pathFor(record.kind,record.id),credential,{schemas:[securityPatchSchema],Operations:operations});
  let primary=false,cleanup=false;
  try{
    expect(await request('GET','/ServiceProviderConfig',token),200);
    denial(await request('GET','/Users',undefined),401);
    let invalid=randomUUID()+randomUUID();while(invalid===token||invalid===secondToken)invalid=randomUUID()+randomUUID();
    denial(await request('GET','/Users',invalid),401);
    denial(await request('GET','/Groups',invalid),401);
    log('Security missing and unknown bearer: PASS');
    if(secondToken)expect(await request('GET','/ServiceProviderConfig',secondToken),200);
    phase='synthetic resources';
    const user=await create('Users',token),group=await create('Groups',token);
    await read(user);await read(group);
    phase='atomic rollback';
    const missing=randomUUID();
    denial(await patch(group,token,[{op:'add',path:'members',value:[{value:user.id}]},{op:'add',path:'members',value:[{value:missing}]}]),400);
    await read(group);await read(user);
    log('Security group PATCH rollback: PASS');
    if(secondToken){
      phase='cross-directory isolation';
      check((await list('Users',secondToken)).length===0&&(await list('Groups',secondToken)).length===0,'foreign scope leaked list');
      const foreignUser=await create('Users',secondToken),foreignGroup=await create('Groups',secondToken);
      check(user.id!==foreignUser.id&&group.id!==foreignGroup.id,'directory identifiers collided');
      for(const record of [user,group,foreignUser,foreignGroup]){
        const other=record.credential===token?secondToken:token;
        denial(await request('GET',pathFor(record.kind,record.id),other),404);
        denial(await patch(record,other,[{op:'replace',path:record.kind==='Users'?'active':'displayName',value:record.kind==='Users'?false:displayName+'-denied'}]),404);
        denial(await request('DELETE',pathFor(record.kind,record.id),other),404);
        await read(record);
      }
      denial(await patch(group,token,[{op:'add',path:'members',value:[{value:foreignUser.id}]}]),400);
      denial(await patch(foreignGroup,secondToken,[{op:'add',path:'members',value:[{value:user.id}]}]),400);
      await read(group);await read(foreignGroup);
      log('Security cross-directory list, GET, PATCH, DELETE and membership: PASS');
    }else log('Security cross-directory live: BLOCKED (second SCIM bearer unavailable)');
  }catch{primary=true;log('Security failed at: '+phase);}
  finally{
    for(const record of owned.reverse()){
      try{
        // Exact freshly created ID and label; do not sweep or delete unknown objects.
        const path=pathFor(record.kind,record.id);
        const response=await request('GET',path,record.credential);
        if(response.status===200){
          const key=record.kind==='Users'?'userName':'displayName';
          check(response.body?.id===record.id&&response.body[key]===(record.kind==='Users'?userName:displayName),'cleanup ownership unproven');
          expect(await request('DELETE',path,record.credential),204);
        }else denial(response,404);
        denial(await request('GET',path,record.credential),404);
        check((await list(record.kind,record.credential)).length===0,'cleanup list not empty');
      }catch{cleanup=true;log('Security cleanup blocked: '+record.kind);}
    }
  }
  if(primary||cleanup)throw new Error('Security scenario failed');
  log('Security synthetic resource cleanup: PASS');
  log('Security credential revocation: NOT RUN (requires isolated rotation)');
  return {crossDirectory:secondToken?'passed':'blocked',revocation:'not-run'};
}

export async function run() {
  const origin = 'https://integrator-9459477.okta.com';
  const clientId = '0oa1ax1mky91ShGI9698';
  const tokenUrl = origin + '/oauth2/v1/token';
  const scopes = ['okta.apps.read','okta.groups.read','okta.logs.read','okta.users.read'];
  const requestedMode = process.env.ACCEPTANCE_MODE;
  if (!['read-only','preflight','profile-update','app-lifecycle-preflight','app-lifecycle','user-readback','profile-update-verified','app-lifecycle-verified','group-preflight','group-lifecycle','group-recovery','security-closeout'].includes(requestedMode)) throw new Error('Invalid mode');
  if (['profile-update','app-lifecycle','profile-update-verified','app-lifecycle-verified','group-lifecycle','group-recovery','security-closeout'].includes(requestedMode) && process.env.GITHUB_RUN_ATTEMPT !== '1') throw new Error('Use a new request for a write scenario, not rerun');
  const verifyDownstream=['user-readback','profile-update-verified','app-lifecycle-verified','group-preflight','group-lifecycle','group-recovery','security-closeout'].includes(requestedMode);
  const mode=requestedMode.replace(/-verified$/,'');
  const readbackToken=verifyDownstream?process.env.CRMABLE_OKTA_READBACK_TOKEN:undefined;
  delete process.env.CRMABLE_OKTA_READBACK_TOKEN;
  const secondToken=mode==='security-closeout'?process.env.CRMABLE_ENTRA_READBACK_TOKEN:undefined;
  delete process.env.CRMABLE_ENTRA_READBACK_TOKEN;
  if (mode === 'profile-update' || mode === 'preflight') scopes.push('okta.users.manage');
  if (mode === 'preflight' || mode === 'app-lifecycle') scopes.push('okta.apps.manage');
  if(mode==='group-lifecycle')scopes.push('okta.apps.manage','okta.groups.manage');
  if(mode==='group-recovery')scopes.push('okta.groups.manage');
  const enc = value => Buffer.from(JSON.stringify(value)).toString('base64url');
  const now = () => Math.floor(Date.now() / 1000);
  let stage = 'secret';
  function requireCondition(condition) {
    if (!condition) throw new Error('check failed');
  }
  function jwt(header, payload, key) {
    const data = enc(header) + '.' + enc(payload);
    const hash = {RS256:'sha256', RS384:'sha384', RS512:'sha512', ES256:'sha256', ES384:'sha384', ES512:'sha512'}[header.alg];
    requireCondition(hash);
    const signature = sign(hash, Buffer.from(data), header.alg.startsWith('ES') ? {key, dsaEncoding:'ieee-p1363'} : key);
    return data + '.' + signature.toString('base64url');
  }
  const knownErrors = ['invalid_client','invalid_grant','invalid_scope','invalid_request','unauthorized_client','use_dpop_nonce','invalid_dpop_proof','access_denied'];
  function safeError(body) {
    return knownErrors.includes(body?.error) ? body.error : 'other';
  }
  async function readJson(response) {
    try { return await response.json(); } catch { return null; }
  }
  try {
    if(verifyDownstream){
      stage='SCIM readback credential';
      requireCondition(typeof readbackToken==='string'&&/^[A-Za-z0-9_-]{43,128}$/.test(readbackToken));
    }
    requireCondition(process.env.OKTA_PRIVATE_JWK);
    console.log('Secret configured: PASS');
    stage = 'JWK validation';
    const raw = JSON.parse(process.env.OKTA_PRIVATE_JWK);
    const jwk = Array.isArray(raw.keys) && raw.keys.length === 1 ? raw.keys[0] : raw;
    requireCondition(typeof jwk.kid === 'string' && jwk.kid.length > 0 && typeof jwk.d === 'string');
    const alg = jwk.alg || (jwk.kty === 'RSA' ? 'RS256' : { 'P-256':'ES256', 'P-384':'ES384', 'P-521':'ES512' }[jwk.crv]);
    requireCondition((jwk.kty === 'RSA' && ['RS256','RS384','RS512'].includes(alg)) || (jwk.kty === 'EC' && ['ES256','ES384','ES512'].includes(alg)));
    const clientKey = createPrivateKey({key:jwk,format:'jwk'});
    delete process.env.OKTA_PRIVATE_JWK;
    console.log('Private signing JWK: PASS');
    stage = 'DPoP key generation';
    const {privateKey: proofKey, publicKey} = generateKeyPairSync('rsa',{modulusLength:2048});
    const proofJwk = publicKey.export({format:'jwk'});
    function proof(method, url, nonce, token) {
      const uri = new URL(url);
      const payload = {htm:method,htu:uri.origin+uri.pathname,iat:now(),jti:randomUUID()};
      if (nonce) payload.nonce = nonce;
      if (token) payload.ath = createHash('sha256').update(token).digest('base64url');
      return jwt({typ:'dpop+jwt',alg:'RS256',jwk:proofJwk},payload,proofKey);
    }
    stage = 'OAuth token';
    let nonce, tokenBody;
    for (let attempt=0; attempt<3; attempt++) {
      const assertion = jwt({alg,kid:jwk.kid,typ:'JWT'},{iss:clientId,sub:clientId,aud:tokenUrl,iat:now(),exp:now()+120,jti:randomUUID()},clientKey);
      const response = await fetch(tokenUrl,{method:'POST',redirect:'error',signal:AbortSignal.timeout(15000),
        headers:{'Content-Type':'application/x-www-form-urlencoded','Accept':'application/json','DPoP':proof('POST',tokenUrl,nonce)},
        body:new URLSearchParams({grant_type:'client_credentials',client_assertion_type:'urn:ietf:params:oauth:client-assertion-type:jwt-bearer',client_assertion:assertion,scope:scopes.join(' ')})});
      const body = await readJson(response);
      if (response.ok) { tokenBody=body; break; }
      const nextNonce = response.headers.get('dpop-nonce');
      if (nextNonce && (body?.error === 'use_dpop_nonce' || response.status === 400 || response.status === 401) && attempt<2) {
        nonce=nextNonce; console.log('DPoP nonce challenge: received'); continue;
      }
      console.log('OAuth token: HTTP '+response.status+' '+safeError(body)); throw new Error('token rejected');
    }
    requireCondition(tokenBody && typeof tokenBody.access_token === 'string');
    requireCondition(String(tokenBody.token_type).toLowerCase() === 'dpop');
    const actualScopes = new Set(String(tokenBody.scope || '').split(/\s+/));
    requireCondition(scopes.every(scope => actualScopes.has(scope)) && actualScopes.size === scopes.length);
    console.log('OAuth token: PASS (DPoP, exact requested scopes: '+scopes.length+')');
    const token=tokenBody.access_token;
    let failed=false;
    for (const [label,path] of [['Users','/api/v1/users?limit=10'],['Groups','/api/v1/groups?limit=10'],['Applications','/api/v1/apps?limit=10'],['System Logs','/api/v1/logs?limit=1']]) {
      stage=label;
      const url=origin+path;
      let resourceNonce;
      for(let attempt=0;attempt<2;attempt++){
        const response=await fetch(url,{redirect:'error',signal:AbortSignal.timeout(15000),headers:{Accept:'application/json',Authorization:'DPoP '+token,DPoP:proof('GET',url,resourceNonce,token)}});
        const nextNonce=response.headers.get('dpop-nonce');
        const body=await readJson(response);
        if(!response.ok && nextNonce && response.status===401 && attempt===0){resourceNonce=nextNonce;continue;}
        const ok=response.ok&&Array.isArray(body);
        console.log(label+': HTTP '+response.status+' '+(ok?'PASS':'FAIL'));
        if(ok&&label==='Users')console.log('Alice present in returned page: '+(body.some(user=>user.profile?.login==='alice@crmable.app')?'yes':'no'));
        failed ||= !ok;
        break;
      }
    }
    stage='read-only checks';
    requireCondition(!failed);

    // Inspect only the synthetic acceptance user's assignment.
    async function get(path) { return api('GET',path); }
    async function api(method,path,payload,etag) {
      const url=origin+path;
      let resourceNonce;
      for(let attempt=0;attempt<3;attempt++){
        const headers={Accept:'application/json',Authorization:'DPoP '+token,DPoP:proof(method,url,resourceNonce,token)};
        if(payload)headers['Content-Type']='application/json';
        if(etag)headers['If-Match']=etag;
        const response=await fetch(url,{method,redirect:'error',signal:AbortSignal.timeout(15000),headers,...(payload?{body:JSON.stringify(payload)}:{})});
        const nextNonce=response.headers.get('dpop-nonce');
        const body=await readJson(response);
        const nonceChallenge=body?.error==='use_dpop_nonce'||/\buse_dpop_nonce\b/.test(response.headers.get('www-authenticate')||'');
        if(!response.ok && nextNonce && attempt<2 && ((method==='GET'&&response.status===401)||nonceChallenge)){resourceNonce=nextNonce;continue;}
        if(!response.ok){
          const code=body?.errorCode;
          const safeCode=typeof code==='string'&&/^E000[0-9]{4}$/.test(code)?code:safeError(body);
          console.log('Targeted request error: HTTP '+response.status+' '+safeCode);
        }
        return {status:response.status,body,etag:response.headers.get('etag'),hasNext:/rel="next"/.test(response.headers.get('link')||'')};
      }
      throw new Error('resource nonce rejected');
    }
    stage='synthetic user lookup';
    const user=await get('/api/v1/users?'+new URLSearchParams({filter:'profile.login eq "alice@crmable.app"',limit:'2'}));
    console.log('Synthetic user lookup: HTTP '+user.status);
    requireCondition(user.status===200 && Array.isArray(user.body) && user.body.length===1 && !user.hasNext && user.body[0]?.profile?.login==='alice@crmable.app' && /^00u[A-Za-z0-9]+$/.test(user.body[0].id));
    const uid=user.body[0].id;
    const appId='0oa1awxpkupb7eYWr698';
    stage='synthetic app assignment';
    const assignment=await get('/api/v1/apps/'+appId+'/users/'+uid);
    console.log('Synthetic app assignment: HTTP '+assignment.status);
    if(assignment.status===200){
      const a=assignment.body;
      const statuses=['ACTIVE','INACTIVE','PROVISIONED','DEPROVISIONED','STAGED','SUSPENDED','PASSWORD_EXPIRED','RECOVERY','LOCKED_OUT'];
      const syncStates=['SYNCHRONIZED','UNSYNCHRONIZED','OUT_OF_SYNC','SYNCING','NOT_SYNCHRONIZED','ERROR'];
      console.log('Assignment status: '+(statuses.includes(a?.status)?a.status:'unknown'));
      console.log('Assignment sync state: '+(syncStates.includes(a?.syncState)?a.syncState:'unknown'));
      console.log('Assignment downstream identifier present: '+(typeof a?.externalId==='string'&&a.externalId.length>0?'yes':'no'));
    }
    stage='synthetic provisioning history';
    const eventTypes=['application.provision.user.push','application.provision.user.push_profile','application.provision.user.deactivate','application.provision.user.reactivate','application.provision.user.activate','application.provision.user.deprovision','application.provision.user.verify_exists','application.provision.user.sync'];
    const since=new Date(Date.now()-24*60*60*1000).toISOString();
    const until=new Date().toISOString();
    const filter='target.id eq "'+uid+'" and target.id eq "'+appId+'" and ('+eventTypes.map(t=>'eventType eq "'+t+'"').join(' or ')+')';
    const history=await get('/api/v1/logs?'+new URLSearchParams({since,until,filter,limit:'100',sortOrder:'DESCENDING'}));
    console.log('Provisioning history: HTTP '+history.status);
    requireCondition(history.status===200&&Array.isArray(history.body));
    const outcomes=['SUCCESS','FAILURE','SKIPPED','ALLOW','DENY','UNKNOWN'];
    const events=history.body.filter(e=>eventTypes.includes(e.eventType)&&e.target?.some(t=>t.id===uid)&&e.target?.some(t=>t.id===appId));
    for(const event of events){
      const date=Date.parse(event.published);
      if(!Number.isFinite(date))continue;
      console.log('Provisioning event: '+new Date(date).toISOString()+' '+event.eventType+' '+(outcomes.includes(event.outcome?.result)?event.outcome.result:'UNKNOWN'));
    }
    console.log('Provisioning evidence page truncated: '+(history.hasNext?'yes':'no'));
    console.log('Matching provisioning events: '+events.length);
    requireCondition(assignment.status===200);

    if(mode!=='read-only'){
      stage='isolated target preflight';
      requireCondition(assignment.body?.status==='PROVISIONED'&&assignment.body?.syncState==='SYNCHRONIZED'&&typeof assignment.body.externalId==='string'&&assignment.body.externalId.length>0);
      const groups=await get('/api/v1/users/'+uid+'/groups');
      requireCondition(groups.status===200&&Array.isArray(groups.body)&&!groups.hasNext);
      const matches=groups.body.filter(g=>g.profile?.name==='Scimable Acceptance Users'&&g.type==='OKTA_GROUP'&&/^00g[A-Za-z0-9]+$/.test(g.id));
      requireCondition(matches.length===1);
      const members=await get('/api/v1/groups/'+matches[0].id+'/users?limit=2');
      requireCondition(members.status===200&&Array.isArray(members.body)&&!members.hasNext&&members.body.length===1&&members.body[0].id===uid);
      const app=await get('/api/v1/apps/'+appId);
      requireCondition(app.status===200&&app.body?.id===appId&&app.body.label==='SCIM 2.0 Test App (Header Auth)');
      const path='/api/v1/users/'+uid;
      const current=await get(path);
      requireCondition(current.status===200&&current.body?.id===uid&&current.body.profile?.login==='alice@crmable.app'&&current.body.profile.firstName==='Alice'&&typeof current.etag==='string'&&current.etag.length>0);
      console.log('Isolated synthetic target and ETag: PASS');
      console.log('Requested management scope grant: PASS (role enforcement not proven)');
      async function verifyUser(active,givenName,label){
        if(!verifyDownstream)return;
        await readBackUser({token:readbackToken,id:assignment.body.externalId,active,givenName,
          familyName:current.body.profile.lastName,email:current.body.profile.email,unique:label==='baseline'});
        console.log('Independent SCIM readback: '+label+' PASS');
      }
      if(verifyDownstream){
        stage='independent baseline readback';
        await verifyUser(true,'Alice','baseline');
      }
      if(mode==='security-closeout'){
        stage='live security closeout';
        await exerciseSecurity({token:readbackToken,secondToken,marker:randomUUID(),log:console.log});
        stage='security final user baseline';
        await verifyUser(true,'Alice','baseline');
      }else if(mode==='group-recovery'){
        stage='group orphan recovery';
        requireCondition(app.body.features?.includes('GROUP_PUSH'));
        await recoverOrphanGroup({api,appId,assignmentGroupId:matches[0].id,uid,log:console.log,scimGet:async path=>{
          const response=await fetch('https://scim.crmable.app/scim/v2'+path,{method:'GET',redirect:'error',signal:AbortSignal.timeout(15000),headers:{Accept:'application/scim+json',Authorization:'Bearer '+readbackToken}});
          return {status:response.status,body:await readJson(response)};
        }});
        stage='group recovery final user baseline';
        await verifyUser(true,'Alice','baseline');
      }else if(mode==='group-lifecycle'){
        stage='group lifecycle';
        requireCondition(app.body.features?.includes('GROUP_PUSH'));
        await exerciseGroupLifecycle({api,uid,scimId:assignment.body.externalId,appId,assignmentGroupId:matches[0].id,
          marker:'crmable-r3-'+randomUUID(),log:console.log,scimGet:async path=>{
            const response=await fetch('https://scim.crmable.app/scim/v2'+path,{method:'GET',redirect:'error',signal:AbortSignal.timeout(15000),headers:{Accept:'application/scim+json',Authorization:'Bearer '+readbackToken}});
            return {status:response.status,body:await readJson(response)};
          }});
        stage='group lifecycle final user baseline';
        await verifyUser(true,'Alice','baseline');
        console.log('Group lifecycle acceptance: PASS');
      }else if(mode==='group-preflight'){
        stage='group push inventory';
        const assigned=await get('/api/v1/apps/'+appId+'/groups?limit=100');
        const mappings=await get('/api/v1/apps/'+appId+'/group-push/mappings?limit=100');
        const sourceGroups=[],downstreamGroups=[];
        for(const [label,result] of [['App assigned groups',assigned],['Group push mappings',mappings]]){
          console.log(label+': HTTP '+result.status);
          requireCondition(result.status===200&&Array.isArray(result.body)&&!result.hasNext);
        }
        for(const n of groupNames){
          const sources=await get('/api/v1/groups?'+new URLSearchParams({search:'profile.name eq '+JSON.stringify(n),limit:'100'}));
          requireCondition(sources.status===200&&Array.isArray(sources.body)&&!sources.hasNext&&sources.body.every(g=>g?.profile?.name===n&&g.type==='OKTA_GROUP'));
          sourceGroups.push(...sources.body);
          stage='independent SCIM group inventory';
          const query=new URLSearchParams({filter:'displayName eq '+JSON.stringify(n),startIndex:'1',count:'100'});
          const response=await fetch('https://scim.crmable.app/scim/v2/Groups?'+query,{
            method:'GET',redirect:'error',signal:AbortSignal.timeout(15000),
            headers:{Accept:'application/scim+json',Authorization:'Bearer '+readbackToken}
          });
          console.log('SCIM group inventory: HTTP '+response.status);
          requireCondition(response.status===200);
          const list=await readJson(response);
          requireCondition(Array.isArray(list?.schemas)&&list.schemas.includes(listSchema)&&
            Array.isArray(list.Resources)&&list.totalResults===list.Resources.length&&
            list.Resources.every(g=>g?.displayName===n&&Array.isArray(g.schemas)&&g.schemas.includes(groupSchema)));
          downstreamGroups.push(...list.Resources);
        }
        const readiness=groupReadiness({features:Array.isArray(app.body.features)?app.body.features:[],
          assignedGroups:assigned.body,mappings:mappings.body,sourceGroups,downstreamGroups,assignmentGroupId:matches[0].id});
        for(const [label,value] of Object.entries(readiness))console.log('Group readiness '+label+': '+value);
        requireCondition(readiness.groupPushEnabled&&readiness.assignmentGroupNotPushed&&readiness.dedicatedSourceNotAssigned&&
          readiness.dedicatedSourceCount<=1&&readiness.dedicatedMappingCount<=1&&readiness.dedicatedDownstreamCount<=1);
        console.log('Group inventory: PASS (no mutations; lifecycle not yet tested)');
      }else if(mode==='user-readback'){
        console.log('Readback only: PASS (no mutations)');
      }else if(mode==='profile-update'){
        stage='profile-update readiness';
        requireCondition(Array.isArray(app.body.features)&&app.body.features.includes('PUSH_PROFILE_UPDATES'));
        const original='Alice';
        const temporary='AliceR3Test';
        const externalId=assignment.body.externalId;
        const eventFilter='target.id eq "'+uid+'" and target.id eq "'+appId+'" and eventType eq "application.provision.user.push_profile"';
        const seen=new Set();
        async function waitPush(since,label){
          const deadline=Date.now()+60000;
          while(Date.now()<deadline){
            const result=await get('/api/v1/logs?'+new URLSearchParams({since,until:new Date().toISOString(),filter:eventFilter,limit:'100',sortOrder:'DESCENDING'}));
            requireCondition(result.status===200&&Array.isArray(result.body)&&!result.hasNext);
            const events=matchingEvents(result.body,{types:['application.provision.user.push_profile'],uid,appId,since,seen});
            if(events.some(e=>e.outcome?.result==='FAILURE'))throw new Error('provider push failure');
            const success=events.find(e=>e.outcome?.result==='SUCCESS');
            if(success){seen.add(success.uuid);console.log(label+' provider push: SUCCESS');return;}
            await new Promise(resolve=>setTimeout(resolve,3000));
          }
          throw new Error('provider push not observed');
        }
        let attempted=false;
        try {
          stage='synthetic profile update';
          const started=new Date().toISOString();
          attempted=true;
          const changed=await api('POST',path,{profile:{firstName:temporary}},current.etag);
          requireCondition(changed.status===200&&changed.body?.id===uid&&changed.body.profile?.firstName===temporary);
          console.log('Synthetic profile update: HTTP 200');
          await waitPush(started,'Update');
          const after=await get('/api/v1/apps/'+appId+'/users/'+uid);
          requireCondition(after.status===200&&after.body?.externalId===externalId&&after.body.syncState==='SYNCHRONIZED');
          console.log('Assignment identifier preserved: PASS');
          stage='independent updated profile readback';
          await verifyUser(true,temporary,'updated profile');
        } finally {
          if(attempted){
            stage='restore synthetic profile';
            const latest=await get(path);
            requireCondition(latest.status===200&&latest.body?.id===uid&&latest.body.profile?.login==='alice@crmable.app');
            if(latest.body.profile.firstName===temporary){
              requireCondition(typeof latest.etag==='string'&&latest.etag.length>0);
              const started=new Date().toISOString();
              const restored=await api('POST',path,{profile:{firstName:original}},latest.etag);
              requireCondition(restored.status===200&&restored.body?.profile?.firstName===original);
              console.log('Synthetic profile restored: HTTP 200');
              await waitPush(started,'Restore');
            }else{
              requireCondition(latest.body.profile.firstName===original);
              console.log('Original profile still present');
            }
            const final=await get(path);
            requireCondition(final.status===200&&final.body?.profile?.firstName===original);
            console.log('Original firstName read-back: PASS');
            stage='independent restored profile readback';
            await verifyUser(true,original,'restored profile');
          }
        }
        console.log('Profile lifecycle provider evidence: PASS');
      }else if(['app-lifecycle','app-lifecycle-preflight'].includes(mode)){
        // Exercise app-local deprovisioning, not org user deactivation.
        stage='app lifecycle readiness';
        const original=assignment.body;
        const features=Array.isArray(app.body.features)?app.body.features:[];
        const readiness={
          directAssignment: original.id===uid&&original.scope==='USER',
          stableOrgUser: current.body.status!=='DEPROVISIONED'&&!current.body.transitioningToStatus,
          createEnabled: features.includes('PUSH_NEW_USERS'),
          deactivateEnabled: features.includes('PUSH_USER_DEACTIVATION'),
          reactivateFeatureAdvertised: features.includes('REACTIVATE_USERS'),
          noDestructiveFeature: !features.some(feature=>/GRANULAR|DELETE_USER|USER_DELETION/i.test(feature))
        };
        const login='alice@crmable.app';
        readiness.expectedUsername=original.credentials?.userName===login;
        readiness.noPasswordValue=!original.credentials?.password?.value;
        readiness.noPasswordFeature=!features.some(feature=>/PASSWORD/.test(feature)&&feature!=='PUSH_NEW_USERS_WITHOUT_PASSWORD');
        const snapshot=original.profile;
        readiness.profileObject=Boolean(snapshot&&typeof snapshot==='object'&&!Array.isArray(snapshot));
        // Preserve app-specific profile values; mappings alone are not a backup.
        const u=current.body.profile;
        const mapped={
          userName:login,username:login,login,email:u.email,firstName:u.firstName,givenName:u.firstName,
          lastName:u.lastName,familyName:u.lastName,displayName:u.displayName||[u.firstName,u.lastName].filter(Boolean).join(' '),
          locale:u.locale||'en_US'
        };
        readiness.mappedProfileOnly=readiness.profileObject&&Object.entries(snapshot).every(([k,v])=>v===null||(Object.hasOwn(mapped,k)&&typeof v==='string'&&v===mapped[k]));
        // Okta assign API applies mappings before explicitly supplied profile values.
        // Restore only a bounded scalar profile from the same app and user; never credentials.
        const restoreProfile=boundedRestoreProfile(snapshot);
        readiness.restorableProfile=restoreProfile!==null;
        if(mode==='app-lifecycle-preflight'&&readiness.profileObject){
          // Only fixed schema labels and types, never raw values or unknown keys.
          const known=['userName','username','login','email','firstName','givenName','lastName','familyName','displayName','locale','externalId','active','emails','groups','name','middleName','honorificPrefix','honorificSuffix','preferredLanguage','timezone','userType','title','department','organization','division','employeeNumber','costCenter','manager','nickName','profileUrl','phoneNumbers','addresses'];
          const kind=v=>v===null?'null':Array.isArray(v)?'array':typeof v;
          let unknown=0;
          for(const [key,value] of Object.entries(snapshot)){
            if(!known.includes(key)){unknown++;continue;}
            const matches=value===null?'null':!Object.hasOwn(mapped,key)?'not-mapped':value===mapped[key]?'equal':'different';
            console.log('Assignment field '+key+': '+kind(value)+' '+matches);
          }
          console.log('Assignment unknown field count: '+unknown);
        }
        for(const [check,ok] of Object.entries(readiness))console.log('Lifecycle readiness '+check+': '+(ok?'PASS':'FAIL'));
        const ready=Object.entries(readiness).every(([check,ok])=>['reactivateFeatureAdvertised','mappedProfileOnly'].includes(check)||ok);
        requireCondition(ready);
        if(mode==='app-lifecycle-preflight'){
          console.log('Lifecycle preflight: PASS (no mutations)');
        }else{
        const appPath='/api/v1/apps/'+appId+'/users';
        const assignedPath=appPath+'/'+uid;
        const originalId=original.externalId;
        const seen=new Set();
        async function waitLifecycle(since,types,label,timeoutMs=90000){
          const filter='target.id eq "'+uid+'" and target.id eq "'+appId+'" and ('+types.map(t=>'eventType eq "'+t+'"').join(' or ')+')';
          const deadline=Date.now()+timeoutMs;
          while(Date.now()<deadline){
            const result=await get('/api/v1/logs?'+new URLSearchParams({since,until:new Date().toISOString(),filter,limit:'100',sortOrder:'DESCENDING'}));
            requireCondition(result.status===200&&Array.isArray(result.body)&&!result.hasNext);
            const events=matchingEvents(result.body,{types,uid,appId,since,seen});
            if(events.some(e=>e.outcome?.result==='FAILURE'))throw new Error('provider lifecycle failure');
            const success=events.find(e=>e.outcome?.result==='SUCCESS');
            if(success){seen.add(success.uuid);console.log(label+' provider push: SUCCESS ('+success.eventType+')');return;}
            await new Promise(resolve=>setTimeout(resolve,3000));
          }
          throw new Error('provider lifecycle push not observed');
        }
        async function waitAssignment(absent){
          const deadline=Date.now()+60000;
          while(Date.now()<deadline){
            const r=await get(assignedPath);
            if(absent&&r.status===404)return r;
            if(!absent&&r.status===200&&r.body?.id===uid&&r.body.status==='PROVISIONED'&&r.body.syncState==='SYNCHRONIZED'&&typeof r.body.externalId==='string'&&r.body.externalId.length>0)return r;
            requireCondition(r.status===200||r.status===404);
            await new Promise(resolve=>setTimeout(resolve,3000));
          }
          throw new Error('assignment transition not confirmed');
        }
        console.log('Direct synthetic assignment and restorable profile: PASS');
        // Wake the fixed disposable downstream service before any mutation.
        // No Okta token or customer data is sent to this health endpoint.
        stage='downstream readiness';
        const warmDeadline=Date.now()+90000;
        let warm=false;
        while(Date.now()<warmDeadline){
          try {
            const health=await fetch('https://scim.crmable.app/up',{redirect:'error',signal:AbortSignal.timeout(15000)});
            if(health.status===200){await health.body?.cancel();warm=true;break;}
            await health.body?.cancel();
          }catch{/* Retry only the unauthenticated health check. */}
          await new Promise(resolve=>setTimeout(resolve,3000));
        }
        requireCondition(warm);
        console.log('Downstream health: PASS');
        let attempted=false, removalAccepted=false;
        try {
          stage='synthetic app unassignment';
          const started=new Date().toISOString();
          attempted=true;
          const removed=await api('DELETE',assignedPath+'?sendEmail=false');
          requireCondition(removed.status===204);
          removalAccepted=true;
          console.log('Synthetic app unassignment: HTTP 204');
          await waitLifecycle(started,['application.provision.user.deactivate'],'Deactivate',180000);
          await waitAssignment(true);
          console.log('App assignment absent: PASS');
          stage='independent deactivated user readback';
          await verifyUser(false,'Alice','deactivated user');
        } catch(error) {
          console.log('Primary lifecycle phase failed at: '+stage);
          throw error;
        } finally {
          if(attempted){
            stage='restore synthetic app assignment';
            let latest=await get(assignedPath);
            requireCondition(latest.status===200||latest.status===404);
            // An accepted asynchronous removal may not be visible yet. Do not
            // recreate while the old assignment is still being removed.
            if(latest.status===200&&(removalAccepted||['REVOKED','DEPROVISIONED','INACTIVE'].includes(latest.body?.status))){
              latest=await waitAssignment(true);
            }
            if(latest.status===404){
              const started=new Date().toISOString();
              // Re-check the unchanged synthetic user and scope-defining group.
              const latestUser=await get(path);
              requireCondition(latestUser.status===200&&latestUser.body?.id===uid&&latestUser.body.profile?.login===login&&latestUser.body.profile.firstName==='Alice'&&latestUser.body.status===current.body.status);
              const stillMembers=await get('/api/v1/groups/'+matches[0].id+'/users?limit=2');
              requireCondition(stillMembers.status===200&&Array.isArray(stillMembers.body)&&!stillMembers.hasNext&&stillMembers.body.length===1&&stillMembers.body[0].id===uid);
              // Explicitly restore the original bounded app profile in the same assignment.
              // Omitted nulls are populated by mappings; exact final comparison remains mandatory.
              const assigned=await api('POST',appPath,{id:uid,scope:'USER',credentials:{userName:login},profile:restoreProfile});
              requireCondition(assigned.status===200&&assigned.body?.id===uid);
              console.log('Synthetic app reassignment: HTTP 200');
              await waitLifecycle(started,['application.provision.user.reactivate','application.provision.user.activate'],'Reactivate');
            }else{
              requireCondition(latest.body?.id===uid&&latest.body.scope==='USER'&&latest.body.externalId===originalId&&latest.body.status==='PROVISIONED');
              console.log('Original app assignment still present');
            }
            const final=await waitAssignment(false);
            requireCondition(final.body.externalId===originalId&&final.body.scope==='USER'&&final.body.credentials?.userName===login&&sameProfile(final.body.profile,snapshot));
            const finalUser=await get(path);
            requireCondition(finalUser.status===200&&finalUser.body?.id===uid&&finalUser.body.profile?.login===login&&finalUser.body.status===current.body.status);
            console.log('Original app assignment and identifier restored: PASS');
            console.log('Org user status unchanged: PASS');
            stage='independent reactivated user readback';
            await verifyUser(true,'Alice','reactivated user');
          }
        }
        console.log('App lifecycle provider evidence: PASS');
        }
      }else console.log('Permission preflight: PASS (no mutations)');
    }
    console.log('Acceptance scenario: PASS ('+requestedMode+')');
  } catch {
    console.log('Smoke failed at: '+stage);
    process.exitCode=1;
  }
}

// Inline workflow execution has no script filename; direct CLI execution is explicit.
if (!process.argv[1] || import.meta.url===pathToFileURL(process.argv[1]).href) await run();
