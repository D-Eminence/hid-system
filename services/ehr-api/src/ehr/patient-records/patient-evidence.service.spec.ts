import type { PoolClient } from 'pg';
import { PatientEvidenceService } from './patient-evidence.service';
import { PATIENT_EVIDENCE_QUERY } from './patient-evidence.query';
import { DomainProblem } from '../../common/problem';

const patientId='11111111-1111-4111-8111-111111111111';
const auth={patientId,subject:'subject-a',accountId:'account-a',sessionId:'session-a',expiresAt:new Date(Date.now()+30000).toISOString()};
const row=(kind:string,id:string,origin_hint:string|null)=>({kind,id,version:'1',title:`Synthetic ${kind}`,recorded_at:new Date('2026-10-01T00:00:00Z'),
  effective_at:null,provenance:'Synthetic provenance',quality:'recorded',fields:{text:'Synthetic content',...(kind==='note'?{_encounterStatus:'completed'}:{})},origin_hint,patient_id:patientId});
function setup(rows:unknown[],profile:Record<string,unknown>={patientId,version:3}) {
  const query=jest.fn().mockResolvedValue({rows});
  const database={withPatientTransaction:async(_a:unknown,_c:string,work:(c:PoolClient)=>Promise<unknown>)=>work({query} as unknown as PoolClient)};
  const records={authorizeSelf:jest.fn().mockResolvedValue(auth)};
  const lab={patientReleasedResults:jest.fn().mockResolvedValue({records:[{id:'33333333-3333-4333-8333-333333333333',version:'1',title:'Synthetic result',
    recordedAt:'2026-10-02T00:00:00.000Z',effectiveAt:null,fields:{codeSystem:'HID-LAB',code:'SYN-1',numericValue:'1'}}],nextCursor:null})};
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
        fields:{test:'Haemoglobin',codeSystem:'http://loinc.org',code:'718-7',correctionPending:true,status:'The lab is correcting this result.',numericValue:'99.9'}},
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

  it('says that the time is over, not that the laboratory is down, when the time cuts the laboratory off', async () => {
    const s=setup(rows,profile);const stop=new AbortController();const over=new DOMException('over','TimeoutError');
    s.lab.patientReleasedResults.mockImplementation(async()=>{stop.abort(over);throw new DomainProblem(503,'LAB_SERVICE_UNAVAILABLE','Lab service is unavailable');});
    await expect(s.service.snapshot(request,stop.signal)).rejects.toBe(over);
  });
  it('gives the same records and hashes for two snapshots of the same data', async () => {
    const a=await setup(rows,profile).service.snapshot(request),b=await setup(rows,profile).service.snapshot(request);
    expect(a.records.map(r=>[r.kind,r.id,r.version,r.hash])).toEqual(b.records.map(r=>[r.kind,r.id,r.version,r.hash]));
  });
});
