import { createHash } from 'node:crypto';
import { STAFF_ATTACHMENT_TEXT_QUERY, STAFF_EVIDENCE_QUERY, StaffEvidenceService } from './staff-evidence.service';
import { PATIENT_EVIDENCE_QUERY, STAFF_ENTRY_EVIDENCE_QUERY } from './patient-evidence.query';
import { attachmentTextQuery } from './patient-attachment-text.service';
import { STAFF_SOURCE_PERMISSIONS, type StaffChatScope } from './staff-chat-scope.service';
import { LAB_UNAVAILABLE, MERGED_DOCUMENTS_NOT_READ, binding, type SourceKind } from './patient-evidence.types';
import { DomainProblem } from '../../common/problem';
// PATIENT_ENTRIES_ENABLED (0185), off unless a test turns it on.
let mockEntriesEnabled=false;
jest.mock('../patient-entries/patient-entries.flag',()=>({patientEntriesEnabled:()=>mockEntriesEnabled}));
afterEach(()=>{mockEntriesEnabled=false;});
const patientId='11111111-1111-4111-8111-111111111111',sourceId='22222222-2222-4222-8222-222222222222';
function setup() {
  const row={kind:'note',id:sourceId,version:'1',title:'Synthetic note',recorded_at:new Date(),effective_at:null,
    provenance:'Signed note',quality:'released',fields:{text:'Synthetic A evidence'},patient_id:patientId};
  const query=jest.fn().mockResolvedValue({rows:[row]}),authorize=jest.fn().mockResolvedValue({patientId});
  const permissions=['ehr.note.read'];
  const scope={patientId,context:{actor:{accountId:'staff-a'},membershipId:'member-a',facilityId:'facility-a'},permissions,
    authorize,transaction:async(_auth:unknown,_c:string,work:(client:unknown)=>Promise<unknown>)=>work({query}),
    allows:(kind:SourceKind)=>STAFF_SOURCE_PERMISSIONS[kind].every(p=>permissions.includes(p))} as unknown as StaffChatScope;
  const documents={prepare:jest.fn(),read:jest.fn().mockResolvedValue({records:[],pending:2,complete:false})};
  const lab={staffReleasedResults:jest.fn().mockResolvedValue({records:[],nextCursor:null})};
  const identity={staffPatientProfile:jest.fn().mockResolvedValue({patientId,version:1,firstName:'Synthetic'})};
  const service=new StaffEvidenceService(documents as never,lab as never,{recordWithClient:jest.fn()} as never,identity as never);
  const request={correlationId:'synthetic-staff-evidence'} as never;
  return {service,scope,request,row,query,authorize,permissions,documents,lab,identity};
}
/** The first evidence read; the linked-records read (ID-8b) comes before it. */
const evidenceCall=(query:jest.Mock)=>query.mock.calls.find(call=>call[0]===STAFF_EVIDENCE_QUERY)!;
/** The reads of the records patients add (0185), after the pages of the other kinds. */
const entryCalls=(query:jest.Mock)=>query.mock.calls.filter(call=>call[0]===STAFF_ENTRY_EVIDENCE_QUERY);
/** Each statement answers its own kinds, as the database does. */
const serve=(query:jest.Mock,rows:Record<string,unknown>[],linked:string[]=[])=>query.mockImplementation(async(sql:string)=>({rows:
  sql.includes('as "sourcePatientIds"')?[{sourcePatientIds:linked}]:sql===STAFF_ENTRY_EVIDENCE_QUERY?rows.filter(r=>r.kind==='patient_entry')
    :sql===STAFF_EVIDENCE_QUERY?rows.filter(r=>r.kind!=='patient_entry'):[]}));
it('supplies the explicit patient and allowed kinds in SQL, without querying documents, profile or Lab when permission is missing',async()=>{
  const s=setup(),snapshot=await s.service.bind(s.scope).snapshot(s.request);
  expect(evidenceCall(s.query)[1]).toEqual([patientId,'','',['note','import','import_version','health_profile']]);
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
it('discards partial Lab pages after an outage and propagates revoked Lab authorization',async()=>{
  const s=setup();s.permissions.push('lab.result.released.read');
  s.lab.staffReleasedResults.mockResolvedValueOnce({records:[{id:sourceId,version:'1',title:'Synthetic result',recordedAt:new Date().toISOString(),effectiveAt:null,fields:{numericValue:'20.05'}}],nextCursor:sourceId} as never)
    .mockRejectedValueOnce(new DomainProblem(503,'LAB_SERVICE_UNAVAILABLE','Unavailable'));
  const snapshot=await s.service.bind(s.scope).snapshot(s.request);
  expect(snapshot.records.some(r=>r.kind==='lab_result')).toBe(false);expect(snapshot.coverage.unavailable).toContain(LAB_UNAVAILABLE);
  s.lab.staffReleasedResults.mockRejectedValue(new DomainProblem(403,'PERMISSION_DENIED','Revoked'));
  await expect(s.service.bind(s.scope).snapshot(s.request)).rejects.toThrow('Revoked');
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
  expect(snapshot.records.map(r=>r.origin)).toEqual(['health_worker','scanned_paper','patient']);
  expect(snapshot.records.every(r=>!('originHint' in r))).toBe(true);
  await expect(s.service.source(s.scope,s.request,'note',scannedId)).resolves.toMatchObject({id:scannedId,origin:'scanned_paper',
    originLabel:'From a scanned paper record'});
  await expect(s.service.source(s.scope,s.request,'note',sourceId)).resolves.toMatchObject({originLabel:'Recorded by a health worker'});
  await expect(s.service.source(s.scope,s.request,'import','22222222-2222-4222-8222-222222222298')).resolves.toMatchObject({originLabel:'Added by the patient'});
});
it('leaves the records patients add out of the kinds and the coverage while the setting is off, and reads them as the patient\'s while it is on',async()=>{
  const every=[...new Set(Object.values(STAFF_SOURCE_PERMISSIONS).flat())];
  expect(STAFF_SOURCE_PERMISSIONS.patient_entry).toEqual(['ehr.note.read']);
  const off=setup();off.permissions.push(...every);
  const offSnapshot=await off.service.bind(off.scope).snapshot(off.request);
  expect(off.query.mock.calls.some(call=>String(call[0]).includes('patient_entries'))).toBe(false);
  expect(evidenceCall(off.query)[1][3]).not.toContain('patient_entry');
  expect(offSnapshot.coverage.unavailable).not.toContain('Some record categories are outside your current read permissions.');
  mockEntriesEnabled=true;
  const on=setup();on.permissions.push(...every);
  serve(on.query,[{...on.row,kind:'patient_entry',id:'22222222-2222-4222-8222-222222222297',origin_hint:null,
    fields:{type:'medicine',place:null,date:'2026-10-01',notes:null}}]);
  const onSnapshot=await on.service.bind(on.scope).snapshot(on.request);
  // Once a read, with the same kinds the staff member may read, and room for the whole read's limit and one row more.
  expect(entryCalls(on.query)).toEqual([[STAFF_ENTRY_EVIDENCE_QUERY,[patientId,2001,evidenceCall(on.query)[1][3]]]]);
  expect(evidenceCall(on.query)[1][3]).toContain('patient_entry');
  expect(onSnapshot.coverage.unavailable).not.toContain('Some record categories are outside your current read permissions.');
  expect(onSnapshot.records.find(r=>r.kind==='patient_entry')).toMatchObject({origin:'patient'});
  await expect(on.service.source(on.scope,on.request,'patient_entry','22222222-2222-4222-8222-222222222297'))
    .resolves.toMatchObject({origin:'patient',originLabel:'Added by the patient'});
  // Without ehr.note.read the kind is outside the permissions, and the coverage says so.
  const narrow=setup();narrow.permissions.splice(0,narrow.permissions.length,'ehr.document.read');
  mockEntriesEnabled=true;
  const narrowSnapshot=await narrow.service.bind(narrow.scope).snapshot(narrow.request);
  expect(evidenceCall(narrow.query)[1][3]).not.toContain('patient_entry');
  expect(entryCalls(narrow.query)).toEqual([]);
  expect(narrowSnapshot.coverage.unavailable).toContain('Some parts of this record are outside what you are allowed to read, so they are not included.');
  // One patient per chat: a record the patient added for anyone else refuses the read, as any row does.
  const foreign=setup();foreign.permissions.push(...every);mockEntriesEnabled=true;
  serve(foreign.query,[foreign.row,{...foreign.row,kind:'patient_entry',id:'22222222-2222-4222-8222-222222222296',origin_hint:null,
    patient_id:'99999999-9999-4999-8999-999999999999',fields:{type:'visit',place:null,date:'2026-10-01',notes:null}}]);
  await expect(foreign.service.bind(foreign.scope).snapshot(foreign.request)).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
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
    serve(s.query,rows,[linkedId]);
    return s;
  }
  it('keeps the linked record\'s rows, marks them fromMergedRecord outside content and hash, and audits them',async()=>{
    const s=linked([{...fixed,id:sourceId},{...fixed,id:linkedId,kind:'note',patient_id:linkedId}]);
    const audit={recordWithClient:jest.fn()};
    const service=new StaffEvidenceService(s.documents as never,s.lab as never,audit as never,s.identity as never);
    const snapshot=await service.bind(s.scope).snapshot(s.request);
    expect(snapshot.records.map(r=>[r.id,r.fromMergedRecord??false])).toEqual([[sourceId,false],[linkedId,true]]);
    // The same row of the chart patient's own record would have the same content and hash.
    const own=snapshot.records[1]!,plain=(await new StaffEvidenceService(s.documents as never,s.lab as never,audit as never,
      s.identity as never).bind(setupScopeWith([{...fixed,id:linkedId}])).snapshot(s.request)).records[0]!;
    expect([own.content,own.hash]).toEqual([plain.content,plain.hash]);
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(),expect.objectContaining({
      action:'ehr.staff.chat.evidence.read',patientId,details:{recordCount:2,complete:true,viaMerge:true,sourcePatientIds:[linkedId]}}));
  });
  it('sends the evidence query through the chart\'s record ids, binding the open patient once',async()=>{
    const s=linked([]);await s.service.bind(s.scope).snapshot(s.request);
    const call=s.query.mock.calls.find(c=>c[0]===STAFF_EVIDENCE_QUERY)!;
    expect(call[0]).toContain('patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[])');
    expect(call[1][0]).toBe(patientId);
  });
  it('reads the records the patient added on the linked record too (0185), marked fromMergedRecord, while the setting is on',async()=>{
    mockEntriesEnabled=true;
    const s=linked([{...fixed,id:linkedId,kind:'patient_entry',patient_id:linkedId,origin_hint:null,
      fields:{type:'medicine',place:null,date:'2026-10-01',notes:null}}]);
    const snapshot=await s.service.bind(s.scope).snapshot(s.request);
    expect(entryCalls(s.query)).toHaveLength(1);
    expect(entryCalls(s.query)[0]![0]).toContain('patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[])');
    expect(snapshot.records).toEqual([expect.objectContaining({kind:'patient_entry',id:linkedId,origin:'patient',fromMergedRecord:true})]);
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
