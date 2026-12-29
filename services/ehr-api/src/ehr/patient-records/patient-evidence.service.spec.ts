import type { PoolClient } from 'pg';
import { PatientEvidenceService } from './patient-evidence.service';
import { PATIENT_ENTRY_EVIDENCE_QUERY, PATIENT_EVIDENCE_QUERY } from './patient-evidence.query';
import { NOT_CHECKED_LINE, RESULT_LINE, sourceView } from './patient-chat-safety';
import { evidence } from './patient-evidence.types';

// PATIENT_ENTRIES_ENABLED (0185), off unless a test turns it on.
let mockEntriesEnabled=false;
jest.mock('../patient-entries/patient-entries.flag',()=>({patientEntriesEnabled:()=>mockEntriesEnabled}));
afterEach(()=>{mockEntriesEnabled=false;});

const patientId='11111111-1111-4111-8111-111111111111';
const auth={patientId,subject:'subject-a',accountId:'account-a',sessionId:'session-a',expiresAt:new Date(Date.now()+30000).toISOString()};
const row=(kind:string,id:string,origin_hint:string|null)=>({kind,id,version:'1',title:`Synthetic ${kind}`,recorded_at:new Date('2026-10-01T00:00:00Z'),
  effective_at:null,provenance:'Synthetic provenance',quality:'recorded',fields:{text:'Synthetic content',...(kind==='note'?{_encounterStatus:'completed'}:{})},origin_hint,patient_id:patientId});
/** Each statement answers its own kinds, as the database does. */
const serve=(query:jest.Mock,rows:unknown[])=>query.mockImplementation(async(sql:string)=>({rows:(rows as {kind:string}[])
  .filter(r=>(r.kind==='patient_entry')===(sql===PATIENT_ENTRY_EVIDENCE_QUERY))}));
function setup(rows:unknown[],profile:Record<string,unknown>={patientId,version:3}) {
  const query=jest.fn();serve(query,rows);
  const database={withPatientTransaction:async(_a:unknown,_c:string,work:(c:PoolClient)=>Promise<unknown>)=>work({query} as unknown as PoolClient)};
  const records={authorizeSelf:jest.fn().mockResolvedValue(auth)};
  const lab={patientReleasedResults:jest.fn().mockResolvedValue({records:[{id:'33333333-3333-4333-8333-333333333333',version:'1',title:'Synthetic result',
    recordedAt:'2026-10-02T00:00:00.000Z',effectiveAt:null,fields:{codeSystem:'HID-LAB',code:'SYN-1',numericValue:'1',revisionKind:'original'}}],nextCursor:null})};
  const attachments={read:jest.fn().mockResolvedValue({records:[],pending:0,complete:true})};
  const identity={patientProfile:jest.fn().mockResolvedValue(profile)};
  const service=new PatientEvidenceService(database as never,records as never,lab as never,{recordWithClient:jest.fn()} as never,
    attachments as never,identity as never);
  return {service,query,lab,attachments};
}
const request={correlationId:'synthetic-origin'} as never;

describe('PatientEvidenceService origin', () => {
  it('gives every source the origin worked out from its row, and answers a source with its label in the patient\'s words', async () => {
    const note='22222222-2222-4222-8222-000000000001',scanned='22222222-2222-4222-8222-000000000002';
    const provider='22222222-2222-4222-8222-000000000003',reported='22222222-2222-4222-8222-000000000004';
    const s=setup([row('note',note,null),row('note',scanned,'scanned_paper'),row('import',provider,'provider-authored'),
      row('import',reported,'patient-provided'),row('health_profile',patientId,null)]);
    const snapshot=await s.service.snapshot(request);
    const origin=(kind:string,id:string)=>snapshot.records.find(r=>r.kind===kind&&r.id===id)?.origin;
    expect(origin('note',note)).toBe('health_worker');
    expect(origin('note',scanned)).toBe('scanned_paper');
    expect(origin('import',provider)).toBe('health_worker');
    expect(origin('import',reported)).toBe('patient');
    expect(origin('health_profile',patientId)).toBe('patient');
    expect(origin('profile',patientId)).toBe('health_id_profile');
    expect(origin('lab_result','33333333-3333-4333-8333-333333333333')).toBe('health_worker');
  });

  it('reads with the patient query and refuses a row of anyone else', async () => {
    const s=setup([{...row('note','22222222-2222-4222-8222-000000000005',null),patient_id:'99999999-9999-4999-8999-999999999999'}]);
    await expect(s.service.snapshot(request)).rejects.toMatchObject({code:'PATIENT_ACCESS_DENIED',status:403});
    expect(s.query.mock.calls[0][0]).toBe(PATIENT_EVIDENCE_QUERY);
    expect(s.query.mock.calls[0][1]).toEqual([patientId,'','']);
  });
});

describe('PatientEvidenceService patient policy', () => {
  // Fictional patient and records only.
  const profile={patientId,version:4,firstName:'Adaeze',lastName:'Okafor',fullName:'Adaeze Okafor',dateOfBirth:'1994-03-12',gender:'female',
    country:'NG',state:'Lagos'};
  const local=(kind:string,id:string,fields:Record<string,unknown>,title=`Synthetic ${kind}`)=>({...row(kind,id,null),title,fields,patient_id:patientId});
  const rows=[
    local('diagnosis','22222222-2222-4222-8222-000000000011',{codeSystem:'ICD-10',code:'I10',condition:'Essential hypertension',verificationStatus:'confirmed',notes:'Synthetic working note'}),
    local('diagnosis','22222222-2222-4222-8222-000000000012',{codeSystem:'ICD-10',code:'E11',condition:'Type 2 diabetes',verificationStatus:'refuted',notes:'Synthetic refuted note'}),
    local('note','22222222-2222-4222-8222-000000000013',{_encounterStatus:'in_progress',noteType:'consultation',text:'Synthetic open-visit note'}),
    local('note','22222222-2222-4222-8222-000000000014',{_encounterStatus:'completed',noteType:'summary',text:'Adaeze Okafor, call 0803 123 4567.'}),
  ];

  it('cleans every record before anything downstream sees it, and counts only what remains', async () => {
    const s=setup(rows,profile);
    s.lab.patientReleasedResults.mockResolvedValue({records:[
      {id:'33333333-3333-4333-8333-000000000001',version:'2:pending:release-a',title:'Haemoglobin',recordedAt:'2026-10-02T00:00:00.000Z',effectiveAt:null,
        fields:{test:'Haemoglobin',codeSystem:'http://loinc.org',code:'718-7',correctionPending:true,status:'The lab is correcting this result.',numericValue:'99.9',_discussed:false,_earlierHeld:false}},
      // A facility test's UUID code is never read as a name, so only the name can hide this one, not the no-code rule.
      {id:'33333333-3333-4333-8333-000000000002',version:'1:release-b',title:'HIV 1/2 antibody',recordedAt:'2026-10-02T00:00:00.000Z',effectiveAt:null,
        fields:{test:'HIV 1/2 antibody',codeSystem:'HID-FACILITY',code:'7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01',textValue:'Synthetic sensitive value'}}],nextCursor:null});
    s.attachments.read.mockResolvedValue({records:[],pending:0,complete:true});
    const snapshot=await s.service.snapshot(request);
    const text=JSON.stringify(snapshot);
    expect(snapshot.records.map(r=>r.kind).sort()).toEqual(['diagnosis','lab_result','note','profile']);
    expect(snapshot.coverage.recordCount).toBe(4);
    expect(text).not.toMatch(/Adaeze|Okafor|1994|0803|Synthetic working note|Synthetic refuted note|Synthetic open-visit note|99\.9|HIV|Synthetic sensitive value|Lagos/);
    expect(snapshot.records.find(r=>r.kind==='profile')).toMatchObject({title:'Age and sex',fields:{ageYears:expect.any(Number),sex:'female'},origin:'health_id_profile'});
    expect(snapshot.records.find(r=>r.kind==='lab_result')!.fields).toMatchObject({correctionPending:true,status:'The lab is correcting this result.'});
  });

  it('gives the same records and hashes for two snapshots of the same data', async () => {
    const a=await setup(rows,profile).service.snapshot(request),b=await setup(rows,profile).service.snapshot(request);
    expect(a.records.map(r=>[r.kind,r.id,r.version,r.hash])).toEqual(b.records.map(r=>[r.kind,r.id,r.version,r.hash]));
  });

  it('reads the records the patient added only while the setting is on, labelled "You added this"', async () => {
    const entry='22222222-2222-4222-8222-000000000005';
    const off=setup([row('note','22222222-2222-4222-8222-000000000001',null)]);
    await off.service.snapshot(request);
    expect(off.query.mock.calls.map(call=>call[0])).toEqual([PATIENT_EVIDENCE_QUERY]);
    mockEntriesEnabled=true;
    const on=setup([{...row('patient_entry',entry,null),fields:{type:'test',place:'Lagoon Lab',date:'2026-10-01',notes:null}}]);
    const snapshot=await on.service.snapshot(request);
    // Once a read, after the other kinds, with room for the whole read's limit and one row more.
    expect(on.query.mock.calls).toEqual([[PATIENT_EVIDENCE_QUERY,[patientId,'','']],[PATIENT_ENTRY_EVIDENCE_QUERY,[patientId,2001]]]);
    const record=snapshot.records.find(r=>r.kind==='patient_entry'&&r.id===entry)!;
    expect(record).toMatchObject({origin:'patient',provenance:'Synthetic provenance',fields:{type:'test',place:'Lagoon Lab',date:'2026-10-01',notes:null}});
    expect(sourceView(record)).toMatchObject({kindLabel:'Record you added',originLabel:'You added this'});
    expect(sourceView(record).notices).toContain(NOT_CHECKED_LINE);
    // A scan or X-ray is shown in the words the patient chose it by, never the stored code; a result it states
    // carries the same line as a test's.
    const shown=(type:string)=>sourceView(evidence({kind:'patient_entry',id:entry,version:'1',title:'Chest X-ray',recordedAt:null,effectiveAt:null,
      provenance:'Synthetic provenance',quality:'patient reported',fields:{type,place:null,date:'2026-10-01',notes:'Result: clear'}}));
    expect(shown('imaging').items[0]).toEqual({label:'Type',value:'Scan or X-ray'});
    expect(shown('test').items[0]).toEqual({label:'Type',value:'test'});
    expect(shown('imaging').notices).toEqual(shown('test').notices);
    expect(shown('imaging').notices).toContain(RESULT_LINE);
  });

  it('applies the patient-chat policy to the records the patient added: refuses another patient\'s, cleans identifiers, hides sensitive ones', async () => {
    mockEntriesEnabled=true;
    const entry=(id:string,title:string,fields:Record<string,unknown>)=>({...row('patient_entry',id,null),title,fields});
    const other=setup([{...entry('22222222-2222-4222-8222-000000000021','Malaria test',{type:'test'}),patient_id:'99999999-9999-4999-8999-999999999999'}],profile);
    await expect(other.service.snapshot(request)).rejects.toMatchObject({code:'PATIENT_ACCESS_DENIED',status:403});
    const s=setup([
      entry('22222222-2222-4222-8222-000000000022','Clinic visit with Adaeze Okafor',{type:'visit',place:'Okafor family clinic',date:'2026-10-01',
        notes:'Adaeze Okafor, born 12/03/1994, call 0803 123 4567, HID-AB2CD3EF.',extra:'Synthetic extra field',_internal:'x'}),
      entry('22222222-2222-4222-8222-000000000023','HIV test',{type:'test',place:null,date:'2026-10-02',notes:null}),
      entry('22222222-2222-4222-8222-000000000026','CT scan for hepatitis B',{type:'imaging',place:null,date:'2026-10-02',notes:null}),
      entry('22222222-2222-4222-8222-000000000024','Tenofovir',{type:'medicine',place:null,date:'2026-10-02',notes:null}),
      entry('22222222-2222-4222-8222-000000000025','Breast cancer',{type:'other',place:null,date:'2026-10-02',notes:null}),
    ],profile);
    s.lab.patientReleasedResults.mockResolvedValue({records:[],nextCursor:null});
    const snapshot=await s.service.snapshot(request);
    const entries=snapshot.records.filter(r=>r.kind==='patient_entry');
    expect(entries.map(r=>r.id)).toEqual(['22222222-2222-4222-8222-000000000022']);
    expect(Object.keys(entries[0]!.fields).sort()).toEqual(['date','notes','place','type']);
    expect(JSON.stringify(entries[0])).not.toMatch(/Adaeze|Okafor|1994|0803|AB2CD3EF|Synthetic extra field/);
    expect(JSON.stringify(snapshot)).not.toMatch(/HIV|hepatitis|Tenofovir|Breast cancer/);
  });

  it('shows a photo or file the patient added only with the record it is on, without its name or the patient\'s identifiers', async () => {
    mockEntriesEnabled=true;
    const id=(n:number)=>`22222222-2222-4222-8222-0000000000${n}`;
    const entry=(n:number,title:string,fields:Record<string,unknown>)=>({...row('patient_entry',id(n),null),title,
      fields:{type:'imaging',place:null,date:'2026-10-02',notes:null,...fields}});
    const file=(n:number,entryId:unknown,name='adaeze_okafor_scan.jpg',read='Page 1: Adaeze Okafor. No fracture seen.')=>evidence({kind:'patient_entry_document',id:id(n),version:'v'+n,title:name,
      recordedAt:'2026-11-04T09:00:00.000Z',effectiveAt:'2026-10-02T00:00:00.000Z',provenance:'Synthetic provenance',quality:'machine extracted, unverified',
      fields:{text:read,_entryId:entryId}});
    const rows=[entry(31,'Chest X-ray',{}),entry(32,'CT scan for hepatitis B',{}),entry(33,'Chest X-ray',{place:'STI clinic'}),
      entry(34,'Chest X-ray',{notes:'Taking tenofovir'})];
    const files=[file(41,id(31)),file(42,id(32)),file(43,id(33)),file(44,id(34)),file(45,id(39)),file(46,undefined),
      // By their own name, and by the text read from them.
      file(47,id(31),'HIV result.jpg'),file(48,id(31),'scan.jpg','Page 1: HIV 1/2 antibodies REACTIVE')];
    const s=setup(rows,profile);
    s.lab.patientReleasedResults.mockResolvedValue({records:[],nextCursor:null});
    s.attachments.read.mockResolvedValue({records:files,pending:0,complete:true});
    const snapshot=await s.service.snapshot(request);
    expect(snapshot.records.filter(r=>r.kind.startsWith('patient_entry')).map(r=>r.id)).toEqual([id(31),id(41)]);
    const shown=snapshot.records.find(r=>r.id===id(41))!;
    expect(shown).toMatchObject({title:'File you added',origin:'patient',effectiveAt:'2026-10-02T00:00:00.000Z',version:'v41'});
    expect(shown.fields).toEqual({text:expect.stringContaining('No fracture seen.')});
    expect(JSON.stringify(shown)).not.toMatch(/adaeze|okafor|_entryId/i);
    // An answer that cites the file stops being current once its record leaves the chat.
    const cited={kind:shown.kind,id:shown.id,version:shown.version,hash:shown.hash};
    await expect(s.service.assertCurrent(request,[cited])).resolves.toBeUndefined();
    serve(s.query,rows.slice(1));
    await expect(s.service.assertCurrent(request,[cited])).rejects.toMatchObject({code:'CHAT_SOURCES_CHANGED',status:409});
    // With the records themselves switched off, no file is shown on its own.
    mockEntriesEnabled=false;serve(s.query,[]);
    expect((await s.service.snapshot(request)).records.some(r=>r.kind==='patient_entry_document')).toBe(false);
  });
});
