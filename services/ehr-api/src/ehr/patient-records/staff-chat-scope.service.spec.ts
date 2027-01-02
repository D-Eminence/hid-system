import { DomainProblem } from '../../common/problem';
import { StaffChatScopeService } from './staff-chat-scope.service';
const assignment={id:'facility-a',membershipId:'membership-a',permissions:['ehr.note.read','ehr.prescription.read']};
const actor={kind:'staff',subject:'staff-a',accountId:'account-a',sessionId:'session-a',facilities:[assignment],facility:assignment};
const decision={allowed:true,patientId:'patient-a',facilityId:'facility-a',membershipId:'membership-a',purpose:'direct-care',scope:'read_records',breakGlass:false};
function setup() {
  const fresh=jest.fn().mockResolvedValue(actor),authorize=jest.fn().mockResolvedValue(decision),query:jest.Mock=jest.fn(async(sql:string)=>({rows:sql.includes('ehr.staff_chat_context(')?[{allowed:true,late:false}]:[]}));
  const transaction=jest.fn(async(_context,work)=>work({query}));
  const service=new StaffChatScopeService({withTransaction:transaction} as never,{authenticateRequest:fresh,staffRecordRead:authorize} as never);
  const request={actor,facilityId:'facility-a',correlationId:'synthetic-staff',header:(name:string)=>name==='x-purpose-of-use'?'direct-care':undefined} as never;
  return {service,request,fresh,authorize,transaction,query};
}
it('uses fresh staff consent and per-kind permissions, and establishes a short-lived patient-bound database scope',async()=>{
  const s=setup(),scope=await s.service.open(s.request,'patient-a');
  expect(scope.allows('prescription')).toBe(true);expect(scope.allows('lab_result')).toBe(false);
  expect(scope.admissionKey).toBe('staff:account-a:facility-a');
  await scope.transaction(await scope.authorize(s.request),'synthetic',async()=>42);
  expect(s.query.mock.calls[0][1]).toEqual(['patient-a','account-a',expect.any(String),expect.stringMatching(/^[a-f0-9]{64}$/)]);
  expect(s.transaction.mock.calls[0]![0]).toMatchObject({facilityId:'facility-a',membershipId:'membership-a',purposeOfUse:'direct-care'});
});
it.each(['patient','membership','session','permission'])('rejects changed %s before using any stored evidence',async change=>{
  const s=setup(),scope=await s.service.open(s.request,'patient-a');
  if(change==='patient')s.fresh.mockResolvedValue({...actor,kind:'patient'});
  if(change==='membership')s.fresh.mockResolvedValue({...actor,facilities:[{...assignment,membershipId:'other'}]});
  if(change==='session')s.fresh.mockResolvedValue({...actor,sessionId:'other'});
  if(change==='permission')s.fresh.mockResolvedValue({...actor,facilities:[{...assignment,permissions:['ehr.note.read']}]});
  await expect(scope.authorize(s.request)).rejects.toThrow();expect(s.transaction).not.toHaveBeenCalled();
});
it.each([{allowed:false},{breakGlass:true},{patientId:'other'},{membershipId:'other'},{facilityId:'other'}])('denies a mismatched/revoked consent decision %j',async patch=>{
  const s=setup();s.authorize.mockResolvedValue({...decision,...patch});
  await expect(s.service.open(s.request,'patient-a')).rejects.toThrow('consent');expect(s.transaction).not.toHaveBeenCalled();
});
it('rejects emergency purpose and patient actors before any Identity or database call',async()=>{
  const s=setup();
  await expect(s.service.open({...s.request as object,header:()=> 'emergency'} as never,'patient-a')).rejects.toThrow('direct-care');
  await expect(s.service.open({...s.request as object,actor:{...actor,kind:'patient'}} as never,'patient-a')).rejects.toThrow('consent');
  expect(s.fresh).not.toHaveBeenCalled();
});
describe('one patient per chat, access re-checked on every use (C3)',()=>{
  it('binds the chat to the URL patient: every authorization and database scope is for that patient only',async()=>{
    const s=setup(),scope=await s.service.open(s.request,'patient-a');
    expect((await scope.authorize({...s.request as object,params:{patientId:'patient-b'}} as never)).patientId).toBe('patient-a');
    await scope.transaction(await scope.authorize(s.request),'synthetic',async()=>undefined);
    expect(s.authorize.mock.calls.every(c=>c[0]==='patient-a')).toBe(true);
    expect(s.query.mock.calls.filter(c=>c[0]!=='savepoint chat_work').every(c=>c[1][0]==='patient-a')).toBe(true);
  });
  it('refuses with 403, before any database work, once the record-read decision is withdrawn after opening',async()=>{
    const s=setup(),scope=await s.service.open(s.request,'patient-a');
    s.authorize.mockResolvedValue({...decision,allowed:false});
    await expect(scope.authorize(s.request)).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
    await expect(scope.transaction({patientId:'patient-a'} as never,'synthetic',async()=>42)).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
    expect(s.transaction).not.toHaveBeenCalled();
  });
  it.each([{scope:'read_summary'},{purpose:'emergency'}])('refuses a decision for another scope or purpose %j',async patch=>{
    const s=setup();s.authorize.mockResolvedValue({...decision,...patch});
    await expect(s.service.open(s.request,'patient-a')).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
  });
  it('gives 409 CHAT_ACCESS_CHANGED when permissions change during an open chat, and 403 when note reading is removed',async()=>{
    const s=setup(),scope=await s.service.open(s.request,'patient-a');
    s.fresh.mockResolvedValue({...actor,facilities:[{...assignment,permissions:['ehr.note.read','ehr.prescription.read','ehr.diagnosis.read']}]});
    await expect(scope.authorize(s.request)).rejects.toMatchObject({code:'CHAT_ACCESS_CHANGED'});
    s.fresh.mockResolvedValue({...actor,facilities:[{...assignment,permissions:['ehr.prescription.read']}]});
    await expect(scope.authorize(s.request)).rejects.toMatchObject({code:'CHAT_ACCESS_DENIED'});
    expect(s.transaction).not.toHaveBeenCalled();
  });
  it('re-checks Identity and the record-read decision on every transaction, with a 30-second database window',async()=>{
    const s=setup(),scope=await s.service.open(s.request,'patient-a');
    const before=s.authorize.mock.calls.length,started=Date.now();
    await scope.transaction({patientId:'patient-a'} as never,'synthetic',async()=>undefined);
    await scope.transaction({patientId:'patient-a'} as never,'synthetic',async()=>undefined);
    expect(s.authorize.mock.calls.length-before).toBe(2);expect(s.fresh.mock.calls.length).toBe(s.authorize.mock.calls.length);
    const until=Date.parse(s.query.mock.calls[0][1][2]);
    expect(until-started).toBeGreaterThanOrEqual(29_000);expect(until-started).toBeLessThanOrEqual(31_000);
  });
});
describe('the access ends while the chat is at work',()=>{
  const rowRefused=Object.assign(new Error('new row violates row-level security policy for table "staff_chat_state"'),{code:'42501'});
  async function during(operation:()=>Promise<unknown>,answer:{allowed:boolean;late:boolean}|Error){
    const s=setup(),scope=await s.service.open(s.request,'patient-a');
    s.query.mockImplementation(async(sql:string)=>{
      if(!sql.includes('ehr.staff_chat_context('))return{rows:[]};
      if(answer instanceof Error)throw answer;
      return{rows:[answer]};
    });
    return{answer:await scope.transaction({patientId:'patient-a'} as never,'synthetic',operation as never).catch((error:unknown)=>error),query:s.query};
  }
  it('refuses what was read when the access is gone after the last statement: part of it may have been hidden',async()=>{
    const {answer,query}=await during(async()=>({records:[]}),{allowed:false,late:false});
    expect(answer).toMatchObject({code:'CHAT_ACCESS_DENIED',status:403});
    expect(query.mock.calls.at(-1)![1]).toEqual(['patient-a','facility-a','account-a','membership-a']);
  });
  it('refuses, and does not say "not found" or "changed", when that is only so because the rows are hidden',async()=>{
    const gone=new DomainProblem(404,'CHAT_SOURCE_UNAVAILABLE','Source is unavailable');
    expect((await during(async()=>{throw gone;},{allowed:false,late:false})).answer).toMatchObject({code:'CHAT_ACCESS_DENIED'});
    expect((await during(async()=>{throw gone;},{allowed:true,late:false})).answer).toBe(gone);
  });
  const statements=(query:jest.Mock)=>query.mock.calls.map(call=>String(call[0])).map(sql=>sql.includes('staff_chat_context')?'asked':sql).filter(sql=>!sql.includes('set_config'));
  it.each([rowRefused,Object.assign(new Error('Active facility membership is required'),{code:'42501'})])(
    'answers 403 when the database refuses to save for somebody whose access ended (%s)',async refusal=>{
    const {answer,query}=await during(async()=>{throw refusal;},{allowed:false,late:false});
    expect(answer).toMatchObject({code:'CHAT_ACCESS_DENIED',status:403});
    // The transaction can only be asked again after the refused statement is undone.
    expect(statements(query)).toEqual(['savepoint chat_work','rollback to savepoint chat_work','asked']);
  });
  it('refuses nobody whose access stands because a row was refused for another reason (its document was withdrawn)',async()=>{
    const {answer,query}=await during(async()=>{throw rowRefused;},{allowed:true,late:false});
    expect(answer).toBe(rowRefused);expect(statements(query)).toEqual(['savepoint chat_work','rollback to savepoint chat_work','asked']);
  });
  it('asks to try again, and refuses nobody, when the database refused a row because the 30 seconds had run out',async()=>{
    expect((await during(async()=>{throw rowRefused;},{allowed:false,late:true})).answer).toMatchObject({code:'PATIENT_CHAT_UNAVAILABLE',status:503});
  });
  it('asks to try again when only the 30 seconds ran out',async()=>{
    expect((await during(async()=>42,{allowed:false,late:true})).answer).toMatchObject({code:'PATIENT_CHAT_UNAVAILABLE',status:503});
  });
  it('keeps the first error when the question itself fails, and every fault of the database',async()=>{
    const gone=new DomainProblem(404,'CHAT_SOURCE_UNAVAILABLE','Source is unavailable');
    expect((await during(async()=>{throw gone;},new Error('connection lost'))).answer).toBe(gone);
    const right=Object.assign(new Error('permission denied for table staff_chat_state'),{code:'42501'});
    expect((await during(async()=>{throw right;},{allowed:false,late:false})).answer).toBe(right);
  });
});
