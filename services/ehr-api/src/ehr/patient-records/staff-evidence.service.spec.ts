import { createHash } from 'node:crypto';
import { Logger } from '@nestjs/common';
import { STAFF_ATTACHMENT_TEXT_QUERY, STAFF_EVIDENCE_QUERY, StaffEvidenceService } from './staff-evidence.service';
import { PATIENT_EVIDENCE_QUERY } from './patient-evidence.query';
import { attachmentTextQuery } from './patient-attachment-text.service';
import { STAFF_SOURCE_PERMISSIONS, type StaffChatScope } from './staff-chat-scope.service';
import { LAB_UNAVAILABLE, MERGED_DOCUMENTS_NOT_READ, MERGED_RECORD_LABEL, binding, type SourceKind } from './patient-evidence.types';
import { DomainProblem } from '../../common/problem';
import { CHAT_ALLERGIES_SQL, PATIENT_OWN_ALLERGIES_SQL } from '../allergies/allergy-reader';
const patientId='11111111-1111-4111-8111-111111111111',sourceId='22222222-2222-4222-8222-222222222222';
function setup() {
  const row={kind:'note',id:sourceId,version:'1',title:'Synthetic note',recorded_at:new Date(),effective_at:null,
    provenance:'Signed note',quality:'released',fields:{text:'Synthetic A evidence'},patient_id:patientId};
  const query=jest.fn().mockResolvedValue({rows:[row]}),authorize=jest.fn().mockResolvedValue({patientId});
  const permissions=['ehr.note.read'];
  // The allergies saved in the chart, which every read of a member with ehr.note.read asks for too: none, unless a test says so.
  const allergies={recorded:[] as Record<string,unknown>[],own:{allergies:null,updated_at:null,old_health_id:null,readable:true} as Record<string,unknown>};
  const send=(sql:string,values?:unknown[])=>sql===CHAT_ALLERGIES_SQL?Promise.resolve({rows:allergies.recorded}):sql===PATIENT_OWN_ALLERGIES_SQL?Promise.resolve({rows:[allergies.own]}):query(sql,values);
  const scope={patientId,context:{actor:{accountId:'staff-a'},membershipId:'member-a',facilityId:'facility-a'},permissions,
    authorize,transaction:async(_auth:unknown,_c:string,work:(client:unknown)=>Promise<unknown>)=>work({query:send}),
    allows:(kind:SourceKind)=>STAFF_SOURCE_PERMISSIONS[kind].every(p=>permissions.includes(p))} as unknown as StaffChatScope;
  const documents={prepare:jest.fn(),read:jest.fn().mockResolvedValue({records:[],pending:2,complete:false})};
  const lab={staffReleasedResults:jest.fn().mockResolvedValue({records:[],nextCursor:null})};
  const identity={staffPatientProfile:jest.fn().mockResolvedValue({patientId,version:1,firstName:'Synthetic'})};
  const service=new StaffEvidenceService(documents as never,lab as never,{recordWithClient:jest.fn()} as never,identity as never);
  const request={correlationId:'synthetic-staff-evidence'} as never;
  return {service,scope,request,row,query,authorize,permissions,documents,lab,identity,allergies};
}
/** What the snapshot holds beside the chart's allergies, which are always there. */
const others=(snapshot:{records:{kind:SourceKind}[]})=>snapshot.records.filter(r=>r.kind!=='allergy') as Awaited<ReturnType<ReturnType<StaffEvidenceService['bind']>['snapshot']>>['records'];
const evidenceCall=(query:jest.Mock)=>query.mock.calls.find(call=>call[0]===STAFF_EVIDENCE_QUERY)!;
it('supplies the explicit patient and allowed kinds in SQL, without querying documents, profile or Lab when permission is missing',async()=>{
  const s=setup(),snapshot=await s.service.bind(s.scope).snapshot(s.request);
  expect(evidenceCall(s.query)[1]).toEqual([patientId,'','',['note','import','import_version','health_profile','allergy']]);
  expect(snapshot.records[0]).toMatchObject({id:sourceId,kind:'note'});expect(snapshot.coverage.complete).toBe(false);
  expect(s.documents.read).not.toHaveBeenCalled();expect(s.lab.staffReleasedResults).not.toHaveBeenCalled();expect(s.identity.staffPatientProfile).not.toHaveBeenCalled();
});
it('uses only the internal staff profile contract and rejects a different returned patient',async()=>{
  const s=setup();s.permissions.push('identity.patient.read');s.identity.staffPatientProfile.mockResolvedValue({patientId:'other',version:1,firstName:'Synthetic'});
  await expect(s.service.bind(s.scope).snapshot(s.request)).rejects.toThrow('profile authorization changed');
});
it('does not expose forged source IDs or source kinds outside the current permission scope',async()=>{
  const s=setup();await expect(s.service.source(s.scope,s.request,'note','foreign-id')).rejects.toMatchObject({code:'CHAT_SOURCE_UNAVAILABLE'});
  await expect(s.service.source(s.scope,s.request,'prescription',sourceId)).rejects.toMatchObject({code:'CHAT_SOURCE_UNAVAILABLE'});
  await expect(s.service.source(s.scope,s.request,'__proto__',sourceId)).rejects.toMatchObject({code:'CHAT_SOURCE_UNAVAILABLE'});
});
it('rejects an answer binding when a source changes before delivery',async()=>{
  const s=setup(),evidence=s.service.bind(s.scope),snapshot=await evidence.snapshot(s.request);
  s.query.mockResolvedValue({rows:[{...s.row,title:'Changed source'}]});
  await expect(evidence.assertCurrent(s.request,snapshot.records.map(binding))).rejects.toMatchObject({code:'CHAT_SOURCES_CHANGED'});
});
it('discards partial Lab pages after an outage and refuses when the laboratory refuses',async()=>{
  const s=setup();s.permissions.push('lab.result.released.read');
  s.lab.staffReleasedResults.mockResolvedValueOnce({records:[{id:sourceId,version:'1',title:'Synthetic result',recordedAt:new Date().toISOString(),effectiveAt:null,fields:{numericValue:'20.05'}}],nextCursor:sourceId} as never)
    .mockRejectedValueOnce(new DomainProblem(503,'LAB_SERVICE_UNAVAILABLE','Unavailable'));
  const snapshot=await s.service.bind(s.scope).snapshot(s.request);
  expect(snapshot.records.some(r=>r.kind==='lab_result')).toBe(false);expect(snapshot.coverage.unavailable).toContain(LAB_UNAVAILABLE);
  s.lab.staffReleasedResults.mockRejectedValue(new DomainProblem(403,'PERMISSION_DENIED','Revoked'));
  await expect(s.service.bind(s.scope).snapshot(s.request)).rejects.toMatchObject({status:403,code:'CHAT_ACCESS_DENIED'});
});
it('uses staff-owned document extraction storage and preserves pending coverage',async()=>{
  const s=setup();s.permissions.push('ehr.document.read');
  const snapshot=await s.service.bind(s.scope).snapshot(s.request);
  const access=s.documents.read.mock.calls[0]![3] as {query:string;table:(kind:string)=>string};
  expect(access.query).toContain('ehr.staff_attachment_extractions');expect(access.query).not.toContain('ehr.patient_document_extractions');
  expect(access.table('document')).toBe('ehr.staff_document_extractions');expect(snapshot.coverage.pendingDocuments).toBe(2);
});
it('reads each row\'s origin and answers a source with where it came from, in staff words',async()=>{
  const s=setup();const scannedId='22222222-2222-4222-8222-222222222299';
  s.query.mockResolvedValue({rows:[{...s.row,origin_hint:null},{...s.row,id:scannedId,origin_hint:'scanned_paper'},
    {...s.row,kind:'import',id:'22222222-2222-4222-8222-222222222298',origin_hint:'patient-provided'}]});
  const snapshot=await s.service.bind(s.scope).snapshot(s.request);
  expect(others(snapshot).map(r=>r.origin)).toEqual(['health_worker','scanned_paper','patient']);
  expect(snapshot.records.every(r=>!('originHint' in r))).toBe(true);
  await expect(s.service.source(s.scope,s.request,'note',scannedId)).resolves.toMatchObject({id:scannedId,origin:'scanned_paper',
    originLabel:'From a scanned paper record'});
  await expect(s.service.source(s.scope,s.request,'note',sourceId)).resolves.toMatchObject({originLabel:'Recorded by a health worker'});
  await expect(s.service.source(s.scope,s.request,'import','22222222-2222-4222-8222-222222222298')).resolves.toMatchObject({originLabel:'Added by the patient'});
});

const sha=(text:string)=>createHash('sha256').update(text).digest('hex');
describe('staff queries are pinned (golden)',()=>{
  // Measured at 34d69557: today's staff evidence query (LOCAL_EVIDENCE_QUERY with the
  // $4 permission filter and completed-visit diagnoses and vitals) with only
  // ",patient_id" added to the final select, and today's staff document query.
  // EHR-C8b (0142) changed the vitals branch on purpose: readings entered in
  // error are left out and the status columns stay out of the fields (was
  // fd73cd5d42d12fb4f1faa20cc4f22851aed5eda132c87d614cfb1a02c48b250f and
  // 0621ed428f74b62604eb2566a1654a19cf41bdee0d33330a8ad5eb52e1d53bd5).
  // ID-8b (F8) changed its patient filter on purpose, to the chart's record ids; with that one filter
  // put back, the query is the one pinned here.
  const linkedFilter='where patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[]) and kind=any($4::text[]) and (kind';
  const unlinked=(query:string)=>query.replace(linkedFilter,'where patient_id=$1 and kind=any($4::text[]) and (kind');
  it('keeps the staff evidence query exactly as it was, plus patient_id in the final select and the link filter',()=>{
    expect(STAFF_EVIDENCE_QUERY).toContain(linkedFilter);
    expect(STAFF_EVIDENCE_QUERY.split('identity.patient_record_ids(')).toHaveLength(2);
    expect(sha(unlinked(STAFF_EVIDENCE_QUERY).replace(',origin_hint,patient_id from sources',',origin_hint from sources')))
      .toBe('b15ada065bb22c1564484a2ca6bc993da04bd24eec626c75d6ccf81be681bffc');
    expect(sha(unlinked(STAFF_EVIDENCE_QUERY))).toBe('3ad9ad00df95e2bb36267cafecfc20cefde2d46f364b1519a935d9012c0a7a6c');
    expect(STAFF_EVIDENCE_QUERY).not.toBe(PATIENT_EVIDENCE_QUERY);
    expect(PATIENT_EVIDENCE_QUERY).not.toContain('patient_record_ids');
  });
  it('keeps the staff document query byte-identical, with every classification and file names',()=>{
    expect(STAFF_ATTACHMENT_TEXT_QUERY).toBe(attachmentTextQuery('staff'));
    expect(sha(STAFF_ATTACHMENT_TEXT_QUERY)).toBe('fc695715139604a243b48813cac51bc7f33d91b1b03d0a029c659ebd8c743dab');
    expect(STAFF_ATTACHMENT_TEXT_QUERY).not.toContain('classification');
  });
});
it('sends the staff document query and the staff evidence query to the database',async()=>{
  const s=setup();s.permissions.push('ehr.document.read');
  await s.service.bind(s.scope).snapshot(s.request);
  expect(evidenceCall(s.query)[0]).toBe(STAFF_EVIDENCE_QUERY);
  expect((s.documents.read.mock.calls[0]![3] as {query:string}).query).toBe(STAFF_ATTACHMENT_TEXT_QUERY);
});
describe('one patient per chat',()=>{
  const other='99999999-9999-4999-8999-999999999999';
  it('refuses the snapshot with 403 when any row is for another patient, or names no patient',async()=>{
    for(const patient_id of [other,undefined,null,'']) {
      const s=setup();s.query.mockResolvedValue({rows:[s.row,{...s.row,id:'22222222-2222-4222-8222-222222222223',patient_id}]});
      await expect(s.service.bind(s.scope).snapshot(s.request)).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
    }
  });
  it('refuses the source viewer and the currentness check the same way',async()=>{
    const s=setup(),evidence=s.service.bind(s.scope),snapshot=await evidence.snapshot(s.request);
    s.query.mockResolvedValue({rows:[{...s.row,patient_id:other}]});
    await expect(s.service.source(s.scope,s.request,'note',sourceId)).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
    await expect(evidence.assertCurrent(s.request,snapshot.records.map(binding))).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
  });
  it('refuses when the scope authorizes a different patient than the chat was opened for',async()=>{
    const s=setup();s.authorize.mockResolvedValue({patientId:other});
    await expect(s.service.bind(s.scope).snapshot(s.request)).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
    expect(s.query).not.toHaveBeenCalled();
  });
  it('checks every document row the document reader receives, and passes other client calls through',async()=>{
    const s=setup();s.permissions.push('ehr.document.read');
    await s.service.bind(s.scope).snapshot(s.request);
    const access=s.documents.read.mock.calls[0]![3] as {transaction:(a:unknown,c:string,w:(client:{query:(sql:string)=>Promise<{rows:unknown[]}>})=>Promise<unknown>)=>Promise<unknown>};
    s.query.mockResolvedValueOnce({rows:[{id:'doc',patient_id:patientId}]});
    await expect(access.transaction({patientId},'c',client=>client.query('select'))).resolves.toEqual({rows:[{id:'doc',patient_id:patientId}]});
    s.query.mockResolvedValueOnce({rows:[]});
    await expect(access.transaction({patientId},'c',client=>client.query('insert'))).resolves.toEqual({rows:[]});
    s.query.mockResolvedValueOnce({rows:[{id:'doc',patient_id:other}]});
    await expect(access.transaction({patientId},'c',client=>client.query('select'))).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
  });
});
it('applies no patient-chat policy: staff keeps refuted diagnoses with notes, cancelled items, reasons and the full profile',async()=>{
  const s=setup();s.permissions.push('ehr.diagnosis.read','ehr.prescription.read','ehr.lab-request.read','identity.patient.read');
  s.identity.staffPatientProfile.mockResolvedValue({patientId,version:2,firstName:'Ngozi',lastName:'Eze',fullName:'Ngozi Eze',dateOfBirth:'1990-04-12',gender:'female'});
  const at=new Date('2026-10-01T10:00:00Z');
  s.query.mockResolvedValue({rows:[
    {...s.row,kind:'diagnosis',id:'22222222-2222-4222-8222-222222222231',quality:'refuted',recorded_at:at,
      fields:{condition:'Essential hypertension',verificationStatus:'refuted',notes:'Synthetic clinician note'}},
    {...s.row,kind:'prescription',id:'22222222-2222-4222-8222-222222222232',quality:'cancelled',recorded_at:at,
      fields:{medication:'Amlodipine 5 mg',status:'cancelled',instructions:'Synthetic instructions'}},
    {...s.row,kind:'investigation',id:'22222222-2222-4222-8222-222222222233',quality:'cancelled',recorded_at:at,
      fields:{test:'Full blood count',status:'cancelled',information:'Synthetic request reason',priority:'urgent'}},
  ]});
  const snapshot=await s.service.bind(s.scope).snapshot(s.request);
  const by=(kind:string)=>snapshot.records.find(r=>r.kind===kind)!;
  expect(by('diagnosis').fields).toEqual({condition:'Essential hypertension',verificationStatus:'refuted',notes:'Synthetic clinician note'});
  expect(by('prescription')).toMatchObject({quality:'cancelled',fields:{status:'cancelled',instructions:'Synthetic instructions'}});
  expect(by('investigation').fields).toMatchObject({information:'Synthetic request reason',priority:'urgent'});
  expect(by('profile')).toMatchObject({title:'Patient profile',fields:{firstName:'Ngozi',lastName:'Eze',fullName:'Ngozi Eze',dateOfBirth:'1990-04-12',gender:'female'}});
});

describe('ID-8b, F8 (MR-CHAT-1): the staff chat reads a record merged into the open one, and says so', () => {
  const linkedId='33333333-3333-4333-8333-333333333333',strangerId='44444444-4444-4444-8444-444444444444';
  const fixed={...setup().row,recorded_at:new Date('2026-11-18T08:00:00Z')};
  function linked(rows:Record<string,unknown>[]) {
    const s=setup();
    s.query.mockImplementation(async(sql:string)=>({rows:sql.includes('as "sourcePatientIds"')?[{sourcePatientIds:[linkedId]}]:rows}));
    return s;
  }
  it('keeps the linked record\'s rows, marks them fromMergedRecord outside content and hash, and audits them',async()=>{
    const s=linked([{...fixed,id:sourceId},{...fixed,id:linkedId,kind:'note',patient_id:linkedId}]);
    const audit={recordWithClient:jest.fn()};
    const service=new StaffEvidenceService(s.documents as never,s.lab as never,audit as never,s.identity as never);
    const snapshot=await service.bind(s.scope).snapshot(s.request);
    expect(others(snapshot).map(r=>[r.id,r.fromMergedRecord??false])).toEqual([[sourceId,false],[linkedId,true]]);
    // The same row of the chart patient's own record would have the same content and hash.
    const own=snapshot.records[1]!,plain=(await new StaffEvidenceService(s.documents as never,s.lab as never,audit as never,
      s.identity as never).bind(setupScopeWith([{...fixed,id:linkedId}])).snapshot(s.request)).records[0]!;
    expect([own.content,own.hash]).toEqual([plain.content,plain.hash]);
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(),expect.objectContaining({
      action:'ehr.staff.chat.evidence.read',patientId,details:{recordCount:2,complete:true,recordedAllergyCount:0,patientReportedAllergies:false,viaMerge:true,sourcePatientIds:[linkedId]}}));
  });
  it('sends the evidence query through the chart\'s record ids, binding the open patient once',async()=>{
    const s=linked([]);await s.service.bind(s.scope).snapshot(s.request);
    const call=s.query.mock.calls.find(c=>c[0]===STAFF_EVIDENCE_QUERY)!;
    expect(call[0]).toContain('patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[])');
    expect(call[1][0]).toBe(patientId);
  });
  it.each([[403,'ACCESS_DENIED'],[404,'PATIENT_NOT_FOUND']])('gives the chat\'s own refusal when Identity answers %i %s: the access ended since the chat asked',async(status,code)=>{
    const s=linked([]);s.permissions.push('identity.patient.read');
    s.identity.staffPatientProfile.mockRejectedValue(new DomainProblem(status,code,'Patient was not found or is not available'));
    await expect(s.service.bind(s.scope).snapshot(s.request)).rejects.toMatchObject({status:403,code:'CHAT_ACCESS_DENIED'});
  });
  it('gives the chat\'s own refusal when the laboratory refuses the person',async()=>{
    const s=linked([]);s.permissions.push('lab.result.released.read');
    s.lab.staffReleasedResults.mockRejectedValueOnce(new DomainProblem(403,'PATIENT_ACCESS_DENIED','Denied'));
    await expect(s.service.bind(s.scope).snapshot(s.request)).rejects.toMatchObject({status:403,code:'CHAT_ACCESS_DENIED'});
  });
  it.each([[403,'WORKLOAD_CALLER_DENIED',1],[401,'INVALID_WORKLOAD_IDENTITY',1],[401,'INTERNAL_SERVICE_AUTH_REQUIRED',1],[401,'AUTHENTICATION_REQUIRED',0],[503,'WORKLOAD_IDENTITY_UNAVAILABLE',0]])(
    'does not take the laboratory\'s %i %s for an ended access or sign-in: the answer says that results may be missing',async(status,code,warnings)=>{
    const s=linked([]);s.permissions.push('lab.result.released.read');
    s.lab.staffReleasedResults.mockRejectedValueOnce(new DomainProblem(status,code,'Denied'));
    const warned=jest.spyOn(Logger.prototype,'warn').mockImplementation(()=>undefined);
    expect((await s.service.bind(s.scope).snapshot(s.request)).coverage).toMatchObject({complete:false,unavailable:expect.arrayContaining([LAB_UNAVAILABLE])});
    expect(warned.mock.calls.map(([line])=>line)).toEqual(warnings?[expect.objectContaining({code})]:[]);
    warned.mockRestore();
  });
  it('asks Identity again after the laboratory\'s 401: a sign-in that has ended gets Identity\'s own answer',async()=>{
    const s=linked([]);s.permissions.push('lab.result.released.read');
    s.lab.staffReleasedResults.mockRejectedValueOnce(new DomainProblem(401,'AUTHENTICATION_REQUIRED','Denied'));
    const ended=new DomainProblem(401,'SESSION_ENDED','Sign in again');
    const scope={...s.scope,authorize:jest.fn(async()=>{if(s.lab.staffReleasedResults.mock.calls.length)throw ended;return {patientId};})};
    await expect(s.service.bind(scope as never).snapshot(s.request)).rejects.toBe(ended);
  });
  it('refuses the whole read for a row of a patient outside the chart\'s records',async()=>{
    const s=linked([{...fixed,patient_id:strangerId}]);
    await expect(s.service.bind(s.scope).snapshot(s.request)).rejects.toMatchObject({status:403,code:'CHAT_ACCESS_DENIED'});
  });
  it('keeps coverage truthful: with a linked record, its documents are not read and the answer says so',async()=>{
    const s=linked([]);s.permissions.push('ehr.document.read');
    s.documents.read.mockResolvedValue({records:[],pending:0,complete:true});
    const snapshot=await s.service.bind(s.scope).snapshot(s.request);
    expect(snapshot.coverage.unavailable).toContain(MERGED_DOCUMENTS_NOT_READ);
    expect(snapshot.coverage.complete).toBe(false);
    // Without a linked record, nothing is added.
    const own=setup();own.permissions.push('ehr.document.read');own.query.mockResolvedValue({rows:[]});
    own.documents.read.mockResolvedValue({records:[],pending:0,complete:true});
    expect((await own.service.bind(own.scope).snapshot(own.request)).coverage.unavailable).not.toContain(MERGED_DOCUMENTS_NOT_READ);
  });
  it('marks a lab result lab-api read through the link',async()=>{
    const s=linked([]);s.permissions.push('lab.result.released.read');
    s.lab.staffReleasedResults.mockResolvedValue({records:[{id:linkedId,version:'1',title:'Fictional haemoglobin',
      recordedAt:new Date().toISOString(),effectiveAt:null,fields:{numericValue:'12.5'},fromMergedRecord:true}],nextCursor:null} as never);
    const snapshot=await s.service.bind(s.scope).snapshot(s.request);
    expect(snapshot.records.find(r=>r.kind==='lab_result')).toMatchObject({id:linkedId,fromMergedRecord:true});
  });
  /** A scope over a client answering the evidence query with these rows and no linked record. */
  function setupScopeWith(rows:Record<string,unknown>[]) {
    const s=setup();s.query.mockImplementation(async(sql:string)=>({rows:sql.includes('as "sourcePatientIds"')?[]:rows}));
    return s.scope;
  }
});

describe('The staff chat reads the allergies saved in the chart',()=>{
  const linkedId='66666666-6666-4666-8666-666666666666',at=new Date('2026-11-03T23:30:00Z');
  const row=(n:number,substance:string,more:Record<string,unknown>={})=>({id:`55555555-5555-4555-8555-${String(n).padStart(12,'0')}`,patient_id:patientId,substance,
    reaction:null,severity:'severe',facility_id:'facility-a',created_at:at,row_version:'1',total:1,...more});
  const read=async(s:ReturnType<typeof setup>)=>{const snapshot=await s.service.bind(s.scope).snapshot(s.request);return {snapshot,allergies:snapshot.records.filter(r=>r.kind==='allergy')};};
  it('as one list with where and when each was recorded, in the order of the read, also when it is empty',async()=>{
    const s=setup();
    const empty=await read(s);
    expect(empty.allergies).toHaveLength(1);
    expect(empty.allergies[0]).toMatchObject({id:patientId,title:'Allergy list in the chart (empty)',origin:'health_worker',recordedAt:null,fields:{allergies:[],total:0,leftOut:0}});
    s.allergies.recorded=[row(1,'Penicillin',{reaction:'Throat closed',total:2}),row(2,'Latex',{severity:'mild',facility_id:'facility-b',created_at:new Date('2026-12-01T08:00:00Z'),total:2})];
    const {allergies}=await read(s);
    // The day is the one in Nigeria: 23:30 UTC is already the next day there.
    expect(allergies[0]!.fields).toEqual({total:2,leftOut:0,allergies:[
      {substance:'Penicillin',reaction:'Throat closed',severity:'severe',recordedOn:'2026-11-04',recordedAt:'this facility'},
      {substance:'Latex',reaction:null,severity:'mild',recordedOn:'2026-12-01',recordedAt:'another facility'}]});
    expect(allergies[0]!.recordedAt).toBe('2026-12-01T08:00:00.000Z');
    // Neither who recorded one nor the other facility's id reaches the model; the page writes the kind's own words itself.
    expect(JSON.stringify(allergies)).not.toMatch(/facility-b|createdBy|Allergy in the chart/);
  });
  it('and the patient\'s own words as a source of their own, with one id of its own for one patient',async()=>{
    const s=setup();s.allergies.own={allergies:' Dust, no others ',updated_at:at,old_health_id:false,readable:true};
    const first=(await read(s)).allergies[1]!,again=(await read(s)).allergies[1]!;
    expect(first).toMatchObject({title:'Allergies in the patient\'s own words',origin:'patient',provenance:'Written by the patient in their Health ID',fields:{text:'Dust, no others'}});
    expect(first.id).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-8[0-9a-f]{3}-[0-9a-f]{12}$/);expect(first.id).not.toBe(patientId);expect(again).toEqual(first);
    s.allergies.own={allergies:'Septrin',updated_at:null,old_health_id:true,readable:true};
    expect((await read(s)).allergies[1]).toMatchObject({title:'Allergies from the patient\'s old Health ID',origin:'patient',provenance:'Kept by the patient\'s old Health ID',recordedAt:null,fields:{text:'Septrin'}});
    // What an old Health ID wrote for "none" is no answer of today; what the patient saved here is theirs, and is given.
    s.allergies.own={allergies:'None',updated_at:at,old_health_id:true,readable:true};expect((await read(s)).allergies).toHaveLength(1);
    s.allergies.own={allergies:'None',updated_at:at,old_health_id:false,readable:true};expect((await read(s)).allergies[1]!.fields).toEqual({text:'None'});
  });
  it('marks one of a record merged into the open one, audits it, and refuses one of anybody else',async()=>{
    const s=setup(),audit={recordWithClient:jest.fn()};
    s.query.mockImplementation(async(sql:string)=>({rows:sql.includes('as "sourcePatientIds"')?[{sourcePatientIds:[linkedId]}]:[]}));
    s.allergies.recorded=[row(1,'Penicillin',{patient_id:linkedId,total:1})];s.allergies.own={allergies:'Dust',updated_at:at,old_health_id:false,readable:true};
    const service=new StaffEvidenceService(s.documents as never,s.lab as never,audit as never,s.identity as never);
    const snapshot=await service.bind(s.scope).snapshot(s.request);
    expect((snapshot.records.find(r=>r.kind==='allergy')!.fields.allergies as Record<string,unknown>[])[0]).toMatchObject({mergedRecord:MERGED_RECORD_LABEL});
    expect(JSON.stringify(snapshot)).not.toContain(linkedId);
    expect(audit.recordWithClient.mock.calls[0]![1].details).toEqual({recordCount:0,complete:true,recordedAllergyCount:1,patientReportedAllergies:true,viaMerge:true,sourcePatientIds:[linkedId]});
    s.allergies.recorded=[row(1,'Penicillin',{patient_id:'99999999-9999-4999-8999-999999999999'})];
    await expect(read(s)).rejects.toMatchObject({status:403,code:'CHAT_ACCESS_DENIED'});
  });
  it('says when it can\'t give them all: the first ones stay, and the answer is not complete',async()=>{
    const s=setup(),every=[...new Set(Object.values(STAFF_SOURCE_PERMISSIONS).flat())];s.permissions.push(...every);
    s.documents.read.mockResolvedValue({records:[],pending:0,complete:true});
    s.allergies.recorded=[row(1,'Penicillin')];
    expect((await read(s)).snapshot.coverage.complete).toBe(true);
    s.allergies.recorded=Array.from({length:200},(_,n)=>row(n,`Substance ${n}`,{reaction:'r'.repeat(500),total:230}));
    const {snapshot,allergies}=await read(s),fields=allergies[0]!.fields as {allergies:{substance:string}[];total:number;leftOut:number};
    expect(fields.total).toBe(230);expect(fields.allergies.length).toBeGreaterThan(20);expect(fields.allergies.length+fields.leftOut).toBe(230);
    expect(fields.allergies[0]!.substance).toBe('Substance 0');expect(allergies[0]!.content.length).toBeLessThan(16_000);expect(snapshot.coverage.complete).toBe(false);
    s.allergies.recorded=[];s.allergies.own={allergies:'w'.repeat(5000),updated_at:at,old_health_id:true,readable:true};
    const words=await read(s);
    expect(words.allergies[1]!.fields).toEqual({text:'w'.repeat(4000),cut:true});expect(words.snapshot.coverage.complete).toBe(false);
  });
  it('notices a change below where the list is cut, so an answer given before is no longer current',async()=>{
    const s=setup();s.allergies.recorded=Array.from({length:200},(_,n)=>row(n,`Substance ${n}`,{reaction:'r'.repeat(500),total:200}));
    const evidence=s.service.bind(s.scope),before=(await read(s)).allergies.map(binding);
    await expect(evidence.assertCurrent(s.request,before)).resolves.toBeUndefined();
    s.allergies.recorded=[...s.allergies.recorded.slice(0,199),row(199,'Substance 199',{reaction:'r'.repeat(500),total:200,row_version:'2'})];
    await expect(evidence.assertCurrent(s.request,before)).rejects.toMatchObject({code:'CHAT_SOURCES_CHANGED'});
  });
  it('never answers without them: an ended access is the chat\'s own refusal, and a failed read fails the answer',async()=>{
    const s=setup();s.allergies.own={allergies:null,updated_at:null,old_health_id:null,readable:false};
    await expect(read(s)).rejects.toMatchObject({status:403,code:'CHAT_ACCESS_DENIED'});
    const failed=setup(),failure=Object.assign(new Error('statement timeout'),{code:'57014'});
    Object.defineProperty(failed.allergies,'recorded',{get:()=>{throw failure;}});
    await expect(read(failed)).rejects.toBe(failure);
  });
  it('opens both in the source viewer, with the chat\'s own check',async()=>{
    const s=setup();s.allergies.recorded=[row(1,'Penicillin')];s.allergies.own={allergies:'Dust',updated_at:at,old_health_id:false,readable:true};
    const [list,words]=(await read(s)).allergies;
    await expect(s.service.source(s.scope,s.request,'allergy',list!.id)).resolves.toMatchObject({title:'Allergies recorded in the chart',originLabel:'Recorded by a health worker',version:list!.version});
    await expect(s.service.source(s.scope,s.request,'allergy',words!.id)).resolves.toMatchObject({fields:{text:'Dust'},originLabel:'Added by the patient'});
    await expect(s.service.source(s.scope,s.request,'allergy',sourceId)).rejects.toMatchObject({code:'CHAT_SOURCE_UNAVAILABLE'});
    s.authorize.mockRejectedValue(new DomainProblem(403,'CHAT_ACCESS_DENIED','Ended'));
    await expect(s.service.source(s.scope,s.request,'allergy',list!.id)).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
  });
});
