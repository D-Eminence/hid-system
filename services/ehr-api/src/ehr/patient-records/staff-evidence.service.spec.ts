import { createHash } from 'node:crypto';
import { STAFF_ATTACHMENT_TEXT_QUERY, STAFF_EVIDENCE_QUERY, StaffEvidenceService } from './staff-evidence.service';
import { PATIENT_EVIDENCE_QUERY } from './patient-evidence.query';
import { attachmentTextQuery } from './patient-attachment-text.service';
import { STAFF_SOURCE_PERMISSIONS, type StaffChatScope } from './staff-chat-scope.service';
import { LAB_UNAVAILABLE, binding, type SourceKind } from './patient-evidence.types';
import { DomainProblem } from '../../common/problem';
// PATIENT_ENTRIES_ENABLED (0181), off unless a test turns it on.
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
it('supplies the explicit patient and allowed kinds in SQL, without querying documents, profile or Lab when permission is missing',async()=>{
  const s=setup(),snapshot=await s.service.bind(s.scope).snapshot(s.request);
  expect(s.query.mock.calls[0]![1]).toEqual([patientId,'','',['note','import','import_version','health_profile']]);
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
  expect(off.query.mock.calls[0]![0]).not.toContain('patient_entries');
  expect(off.query.mock.calls[0]![1][3]).not.toContain('patient_entry');
  expect(offSnapshot.coverage.unavailable).not.toContain('Some record categories are outside your current read permissions.');
  mockEntriesEnabled=true;
  const on=setup();on.permissions.push(...every);
  on.query.mockResolvedValue({rows:[{...on.row,kind:'patient_entry',id:'22222222-2222-4222-8222-222222222297',origin_hint:null,
    fields:{type:'medicine',place:null,date:'2026-10-01',notes:null}}]});
  const onSnapshot=await on.service.bind(on.scope).snapshot(on.request);
  expect(on.query.mock.calls[0]![0]).toContain("from ehr.patient_entries pe where pe.status='active'");
  expect(on.query.mock.calls[0]![1][3]).toContain('patient_entry');
  expect(onSnapshot.coverage.unavailable).not.toContain('Some record categories are outside your current read permissions.');
  expect(onSnapshot.records.find(r=>r.kind==='patient_entry')).toMatchObject({origin:'patient'});
  await expect(on.service.source(on.scope,on.request,'patient_entry','22222222-2222-4222-8222-222222222297'))
    .resolves.toMatchObject({origin:'patient',originLabel:'Added by the patient'});
  // Without ehr.note.read the kind is outside the permissions, and the coverage says so.
  const narrow=setup();narrow.permissions.splice(0,narrow.permissions.length,'ehr.document.read');
  mockEntriesEnabled=true;
  const narrowSnapshot=await narrow.service.bind(narrow.scope).snapshot(narrow.request);
  expect(narrow.query.mock.calls[0]![1][3]).not.toContain('patient_entry');
  expect(narrowSnapshot.coverage.unavailable).toContain('Some parts of this record are outside what you are allowed to read, so they are not included.');
  // One patient per chat: a record the patient added for anyone else refuses the read, as any row does.
  const foreign=setup();foreign.permissions.push(...every);mockEntriesEnabled=true;
  foreign.query.mockResolvedValue({rows:[foreign.row,{...foreign.row,kind:'patient_entry',id:'22222222-2222-4222-8222-222222222296',origin_hint:null,
    patient_id:'99999999-9999-4999-8999-999999999999',fields:{type:'visit',place:null,date:'2026-10-01',notes:null}}]});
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
  it('keeps the staff evidence query exactly as it was, plus patient_id in the final select',()=>{
    expect(sha(STAFF_EVIDENCE_QUERY.replace(',origin_hint,patient_id from sources',',origin_hint from sources')))
      .toBe('b15ada065bb22c1564484a2ca6bc993da04bd24eec626c75d6ccf81be681bffc');
    expect(sha(STAFF_EVIDENCE_QUERY)).toBe('3ad9ad00df95e2bb36267cafecfc20cefde2d46f364b1519a935d9012c0a7a6c');
    expect(STAFF_EVIDENCE_QUERY).toContain('where patient_id=$1 and kind=any($4::text[]) and (kind');
    expect(STAFF_EVIDENCE_QUERY).not.toBe(PATIENT_EVIDENCE_QUERY);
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
  expect(s.query.mock.calls[0]![0]).toBe(STAFF_EVIDENCE_QUERY);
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
