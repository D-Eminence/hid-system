import {PatientResultsService,PATIENT_SELF_LAB_QUERY,STAFF_LAB_QUERY} from './patient-results.service';
jest.mock('@hid/api-client',()=>({IdentityApiClient:jest.fn().mockImplementation(()=>({authorizePatientSelf:authorize,authorizeStaffRecordRead:authorizeStaff})),IdentityApiProblem:class extends Error{}}));
jest.mock('../config/environment',()=>({getEnvironment:()=>({IDENTITY_API_URL:'https://identity.example.test'})}));
const authorize=jest.fn(),authorizeStaff=jest.fn();
const auth={patientId:'patient-a',accountId:'account-a',subject:'subject-a',sessionId:'session-a',expiresAt:new Date(Date.now()+30000).toISOString()};
function setup() {
 const query=jest.fn().mockResolvedValue({rows:[{id:'result-a',version:'2:release-a',fields:{numericValue:'12.7'}}]});
 const transaction=jest.fn(async(_a:unknown,_c:string,work:(client:unknown)=>Promise<unknown>)=>work({query}));
 const service=new PatientResultsService({withPatientTransaction:transaction} as never,{identityHeaders:jest.fn()} as never,{recordWithClient:jest.fn()} as never);
 const request={actor:{kind:'patient',...auth},correlationId:'synthetic-lab',header:()=>undefined} as never;
 return {service,request,query,transaction};
}
beforeEach(()=>authorize.mockResolvedValue(auth));
it('derives the patient from fresh Identity authorization and uses exact release/verification/invalidation joins',async()=>{
 const s=setup();expect((await s.service.read(s.request)).records).toHaveLength(1);
 expect(s.query.mock.calls[0][1]).toEqual(['patient-a','']);
 expect(s.query.mock.calls[0][0]).toContain('result_invalidations');expect(s.query.mock.calls[0][0]).toContain('result_verifications');
 expect(s.query.mock.calls[0][0]).toBe(PATIENT_SELF_LAB_QUERY);
});
it('rejects a mismatched authorization before querying results',async()=>{
 const s=setup();authorize.mockResolvedValue({...auth,patientId:'other-patient'});
 await expect(s.service.read(s.request)).rejects.toThrow('authorization changed');expect(s.transaction).not.toHaveBeenCalled();
});
it('rejects staff sessions and invalid cursors without exposing any result metadata',async()=>{
 const s=setup();await expect(s.service.read({actor:{kind:'staff'},correlationId:'synthetic-lab',header:()=>undefined} as never)).rejects.toThrow('patient session');
 await expect(s.service.read(s.request,'invalid cursor')).rejects.toThrow('Invalid record cursor');expect(s.query).not.toHaveBeenCalled();
});

function staffSetup() {
 const query=jest.fn().mockResolvedValue({rows:[{id:'result-a',fields:{numericValue:'20.05'}}]});
 const transaction=jest.fn(async(_context,work)=>work({query}));
 const service=new PatientResultsService({withTransaction:transaction} as never,{identityHeaders:jest.fn()} as never,{recordWithClient:jest.fn()} as never);
 const request={actor:{kind:'staff',sessionId:'session-a',accountId:'account-a',subject:'staff-a',permissions:['lab.result.released.read'],facility:{membershipId:'membership-a'}},
   facilityId:'facility-a',correlationId:'staff-lab-synthetic',header:(name:string)=>name==='x-purpose-of-use'?'direct-care':name==='cookie'?'synthetic-session':undefined} as never;
 authorizeStaff.mockResolvedValue({allowed:true,breakGlass:false,patientId:'patient-a',facilityId:'facility-a',membershipId:'membership-a'});
 return {service,request,query,transaction};
}
it('reads exact current released results under the delegated staff facility and consent context',async()=>{
 const s=staffSetup();const result=await s.service.readStaff(s.request,'patient-a');
 // ID-8b: the statement runs in its savepoint (a schema without 0173 falls back inside it).
 expect(s.query.mock.calls.map(call=>call[0])).toEqual(['savepoint lab_chart_record_ids',STAFF_LAB_QUERY,'release savepoint lab_chart_record_ids']);
 expect(result.records[0]!.fields.numericValue).toBe('20.05');expect(s.query.mock.calls[1][1]).toEqual(['patient-a','']);
 expect(s.transaction.mock.calls[0]![0]).toMatchObject({facilityId:'facility-a',membershipId:'membership-a',purposeOfUse:'direct-care'});
});
it.each([{allowed:false},{breakGlass:true},{membershipId:'other'},{patientId:'other'}])('withholds Lab results after a denied or mismatched staff decision %j',async patch=>{
 const s=staffSetup();authorizeStaff.mockResolvedValue({allowed:true,breakGlass:false,patientId:'patient-a',facilityId:'facility-a',membershipId:'membership-a',...patch});
 await expect(s.service.readStaff(s.request,'patient-a')).rejects.toThrow('not authorized');expect(s.query).not.toHaveBeenCalled();
});
it('does not use patient-self credentials or absent released-result permission for the staff collection',async()=>{
 const s=staffSetup();await expect(s.service.readStaff({...s.request as object,actor:{kind:'patient'}} as never,'patient-a')).rejects.toThrow('permission');
 await expect(s.service.readStaff({...s.request as object,actor:{kind:'staff',sessionId:'a',permissions:[]}} as never,'patient-a')).rejects.toThrow('permission');
 expect(s.query).not.toHaveBeenCalled();
});

/*
 * ID-8b (0173): the chart's recent results and the staff chat read the chart's
 * record ids, so a released result of a record linked to the chart by a merge
 * is answered, marked fromMergedRecord, with no id of that record; the audit
 * row keeps its action under the chart patient and adds viaMerge and the
 * linked ids. A schema without 0173 reads the chart patient alone.
 */
describe('ID-8b: released results of a record linked to the chart',()=>{
 const linkedRows=[{id:'result-a',version:'1:release-a',title:'Haemoglobin',recordedAt:'2026-11-30T10:00:00Z',effectiveAt:null,
   fields:{numericValue:'12.1',recordedFlag:'normal'},patientId:'patient-a',fromMergedRecord:false},
  {id:'result-b',version:'1:release-b',title:'Potassium',recordedAt:'2026-11-29T10:00:00Z',effectiveAt:null,
   fields:{numericValue:'6.4',recordedFlag:'high'},patientId:'patient-source',fromMergedRecord:true}];
 function linkedSetup(answer:(sql:string)=>Promise<unknown>) {
  const s=staffSetup();s.query.mockImplementation(answer);
  const audit={recordWithClient:jest.fn()};
  const service=new PatientResultsService({withTransaction:s.transaction} as never,{identityHeaders:jest.fn()} as never,audit as never);
  return {...s,service,audit};
 }
 it('answers the linked record\'s result with its flag and fromMergedRecord, never its patient id, and audits viaMerge',async()=>{
  const s=linkedSetup(async sql=>({rows:sql===STAFF_LAB_QUERY?linkedRows:[]}));
  const result=await s.service.readStaff(s.request,'patient-a');
  expect(result.records).toEqual([
   {id:'result-a',version:'1:release-a',title:'Haemoglobin',recordedAt:'2026-11-30T10:00:00Z',effectiveAt:null,
    fields:{numericValue:'12.1',recordedFlag:'normal'},fromMergedRecord:false},
   {id:'result-b',version:'1:release-b',title:'Potassium',recordedAt:'2026-11-29T10:00:00Z',effectiveAt:null,
    fields:{numericValue:'6.4',recordedFlag:'high'},fromMergedRecord:true}]);
  expect(JSON.stringify(result)).not.toContain('patient-source');
  expect(s.audit.recordWithClient.mock.calls[0][1]).toMatchObject({patientId:'patient-a',action:'lab.staff.chat.released-results.read',
   details:{recordCount:2,viaMerge:true,sourcePatientIds:['patient-source']}});
 });
 it('adds nothing to the audit row when every result is the chart patient\'s own',async()=>{
  const s=linkedSetup(async sql=>({rows:sql===STAFF_LAB_QUERY?[linkedRows[0]]:[]}));
  await s.service.readStaff(s.request,'patient-a');
  expect(s.audit.recordWithClient.mock.calls[0][1].details).toEqual({recordCount:1});
 });
 it('on a schema without 0173 (42883) rolls back to its savepoint and reads the chart patient alone',async()=>{
  const s=linkedSetup(async sql=>{
   if(sql===STAFF_LAB_QUERY)throw Object.assign(new Error('function identity.patient_record_ids(uuid) does not exist'),{code:'42883'});
   return {rows:sql.includes('select array[$1::uuid]')?[linkedRows[0]]:[]};
  });
  const result=await s.service.readStaff(s.request,'patient-a');
  expect(result.records.map(record=>record.id)).toEqual(['result-a']);
  const statements=s.query.mock.calls.map(call=>call[0] as string);
  expect(statements).toEqual(['savepoint lab_chart_record_ids',STAFF_LAB_QUERY,'rollback to savepoint lab_chart_record_ids',
   STAFF_LAB_QUERY.replace('(select identity.patient_record_ids($1::uuid))::uuid[]','(select array[$1::uuid])::uuid[]'),
   'release savepoint lab_chart_record_ids']);
  expect(statements[3]).not.toContain('patient_record_ids');
  expect(s.query.mock.calls[3][1]).toEqual(['patient-a','']);
 });
 it('passes any other failure on (a role without EXECUTE on the helper, 42501), so no result is left out in silence',async()=>{
  const denied=Object.assign(new Error('permission denied for function patient_record_ids'),{code:'42501'});
  const s=linkedSetup(async sql=>{if(sql===STAFF_LAB_QUERY)throw denied;return {rows:[]};});
  await expect(s.service.readStaff(s.request,'patient-a')).rejects.toBe(denied);
  expect(s.query.mock.calls.map(call=>call[0])).toEqual(['savepoint lab_chart_record_ids',STAFF_LAB_QUERY]);
  expect(s.audit.recordWithClient).not.toHaveBeenCalled();
 });
});
