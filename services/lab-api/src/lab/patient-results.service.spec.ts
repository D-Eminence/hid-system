import {DomainProblem} from '../common/problem';
import {MARKED_READ_TIMEOUT_MS,PatientResultsService,PATIENT_SELF_LAB_QUERY,STAFF_LAB_MARKED_QUERY,STAFF_LAB_QUERY} from './patient-results.service';
import { PATIENT_READABLE_SQL } from './patient-readable';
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
 // As the database of a reader whose access holds; the reads' own fakes answer everything but that question.
 const query=jest.fn().mockResolvedValue({rows:[{id:'result-a',fields:{numericValue:'20.05'}}]});
 const transaction=jest.fn(async(_context,work)=>work({query:async(sql:string,...values:unknown[])=>{
  const answer=await query(sql,...values);return sql===PATIENT_READABLE_SQL?{rows:[{allowed:true}]}:answer;}}));
 const service=new PatientResultsService({withTransaction:transaction} as never,{identityHeaders:jest.fn()} as never,{recordWithClient:jest.fn()} as never);
 const request={actor:{kind:'staff',sessionId:'session-a',accountId:'account-a',subject:'staff-a',permissions:['lab.result.released.read'],facility:{membershipId:'membership-a'}},
   facilityId:'facility-a',correlationId:'staff-lab-synthetic',header:(name:string)=>name==='x-purpose-of-use'?'direct-care':name==='cookie'?'synthetic-session':undefined} as never;
 authorizeStaff.mockResolvedValue({allowed:true,breakGlass:false,patientId:'patient-a',facilityId:'facility-a',membershipId:'membership-a'});
 return {service,request,query,transaction};
}
it('reads exact current released results under the delegated staff facility and consent context',async()=>{
 const s=staffSetup();const result=await s.service.readStaff(s.request,'patient-a');
 // ID-8b: the statement runs in its savepoint (a schema without 0175 falls back inside it).
 expect(s.query.mock.calls.map(call=>call[0])).toEqual(['savepoint lab_chart_record_ids',STAFF_LAB_QUERY,'release savepoint lab_chart_record_ids',PATIENT_READABLE_SQL]);
 expect(result.records[0]!.fields.numericValue).toBe('20.05');expect(s.query.mock.calls[1][1]).toEqual(['patient-a','']);
 expect(s.transaction.mock.calls[0]![0]).toMatchObject({facilityId:'facility-a',membershipId:'membership-a',purposeOfUse:'direct-care'});
});
it('refuses a read whose access ended after Identity said yes, with one denied row and no success row, never an empty page',async()=>{
 const reader=(readable:boolean[],corrections?:string)=>{
  const s=staffSetup();const audit={recordWithClient:jest.fn(),record:jest.fn()};let asked=0;
  const transaction=jest.fn(async(_context:unknown,work:(client:unknown)=>unknown)=>work({query:async(sql:string)=>({rows:
   sql===PATIENT_READABLE_SQL?[{allowed:readable[Math.min(asked++,readable.length-1)]}]:[]})}));
  const service=new PatientResultsService({withTransaction:transaction} as never,{identityHeaders:jest.fn()} as never,audit as never);
  return {audit,transaction,answer:service.readStaff(s.request,'patient-a','',corrections)};
 };
 for(const corrections of [undefined,'marked']) {
  const refused=reader([false],corrections);
  await expect(refused.answer).rejects.toMatchObject({status:403,code:'PATIENT_ACCESS_DENIED'});
  expect(refused.transaction).toHaveBeenCalledTimes(2);
  expect(refused.audit.recordWithClient).not.toHaveBeenCalled();
  expect(refused.audit.record.mock.calls).toEqual([[expect.objectContaining({action:'lab.staff.chat.released-results.read',patientId:'patient-a',
   facilityId:'facility-a',outcome:'denied',purposeOfUse:'direct-care',details:{reason:'row_policy'}})]]);
 }
 // The patient replaced the grant: the second read, in a transaction of its own, answers.
 const replaced=reader([false,true]);
 await expect(replaced.answer).resolves.toEqual({records:[],nextCursor:null});
 expect([replaced.audit.recordWithClient.mock.calls.length,replaced.audit.record.mock.calls.length]).toEqual([1,0]);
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
 * ID-8b (0175): the chart's recent results and the staff chat read the chart's
 * record ids, so a released result of a record linked to the chart by a merge
 * is answered, marked fromMergedRecord, with no id of that record; the audit
 * row keeps its action under the chart patient and adds viaMerge and the
 * linked ids. A schema without 0175 reads the chart patient alone.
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
 it('on a schema without 0175 (42883) rolls back to its savepoint and reads the chart patient alone',async()=>{
  const s=linkedSetup(async sql=>{
   if(sql===STAFF_LAB_QUERY)throw Object.assign(new Error('function identity.patient_record_ids(uuid) does not exist'),{code:'42883'});
   return {rows:sql.includes('select array[$1::uuid]')?[linkedRows[0]]:[]};
  });
  const result=await s.service.readStaff(s.request,'patient-a');
  expect(result.records.map(record=>record.id)).toEqual(['result-a']);
  const statements=s.query.mock.calls.map(call=>call[0] as string);
  expect(statements).toEqual(['savepoint lab_chart_record_ids',STAFF_LAB_QUERY,'rollback to savepoint lab_chart_record_ids',
   STAFF_LAB_QUERY.replace('(select identity.patient_record_ids($1::uuid))::uuid[]','(select array[$1::uuid])::uuid[]'),
   'release savepoint lab_chart_record_ids',PATIENT_READABLE_SQL]);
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

/*
 * corrections=marked: the chart summary's read, one page with the newest
 * released results and, apart from them, the results being corrected. Without
 * it, or with any other value, the answer is the one of before, so an ehr-api
 * that does not know the option and the staff chat never get a marked row.
 */
describe('the newest released results, and the ones being corrected marked',()=>{
 const id=(n:number)=>`8c2d1e3f-0000-4000-8000-${String(n).padStart(12,'0')}`;
 const released=(n:number,patientId='patient-a')=>({id:id(n),version:`1:release-${n}`,title:'Haemoglobin',recordedAt:'2026-11-30T10:00:00Z',effectiveAt:null,
   fields:{numericValue:'12.1'},patientId,fromMergedRecord:patientId!=='patient-a',ehrOrder:null,beingCorrected:false});
 const marked=(n:number,patientId='patient-a')=>({id:id(n),version:`1:pending:release-${n}`,title:'Potassium',recordedAt:'2026-11-29T10:00:00Z',
   effectiveAt:'2026-11-29T08:00:00Z',fields:{test:'Potassium',correctionPending:true,releasedInError:false},patientId,fromMergedRecord:patientId!=='patient-a',
   ehrOrder:null,beingCorrected:true});
 /** A row of the staff query, which has neither the order nor the kind. */
 const plain=(n:number)=>{const {ehrOrder:_order,beingCorrected:_kind,...row}=released(n);return row;};
 function markedSetup(rows:unknown[]) {
  const s=staffSetup();s.query.mockImplementation(async(sql:string)=>({rows:/^with chart/.test(sql)?rows:[]}));
  const audit={recordWithClient:jest.fn()};
  const service=new PatientResultsService({withTransaction:s.transaction} as never,{identityHeaders:jest.fn()} as never,audit as never);
  return {...s,service,audit,reads:()=>s.query.mock.calls.filter(call=>/^with chart/.test(call[0] as string)),
   details:()=>audit.recordWithClient.mock.calls[0][1].details as Record<string,unknown>};
 }
 it('runs the marked statement, says so on the page, and counts the marked rows in the audit row',async()=>{
  const order={id:id(901),encounterId:id(902)};
  const s=markedSetup([{...released(1),ehrOrder:order},{...marked(2,'patient-source'),ehrOrder:null}]);
  const page=await s.service.readStaff(s.request,'patient-a','','marked');
  expect(s.reads()).toEqual([[STAFF_LAB_MARKED_QUERY,['patient-a']]]);
  expect(page).toEqual({corrections:'marked',nextCursor:null,moreReleased:false,moreBeingCorrected:false,records:[
   {id:id(1),version:'1:release-1',title:'Haemoglobin',recordedAt:'2026-11-30T10:00:00Z',effectiveAt:null,fields:{numericValue:'12.1'},fromMergedRecord:false,
    sourceEhrOrderId:order.id,sourceEncounterId:order.encounterId},
   {id:id(2),version:'1:pending:release-2',title:'Potassium',recordedAt:'2026-11-29T10:00:00Z',effectiveAt:'2026-11-29T08:00:00Z',
    fields:{test:'Potassium',correctionPending:true,releasedInError:false},fromMergedRecord:true,
    sourceEhrOrderId:null,sourceEncounterId:null}]});
  expect(s.audit.recordWithClient.mock.calls[0][1]).toMatchObject({action:'lab.staff.chat.released-results.read',patientId:'patient-a'});
  // Counts and the linked record, as before: the order and the visit are not in the audit row.
  expect(s.details()).toEqual({recordCount:2,correctionPendingCount:1,viaMerge:true,sourcePatientIds:['patient-source']});
 });
 it('turns the compiler off and sets the time limit for this transaction only, before the read',async()=>{
  const s=markedSetup([released(1)]);
  await s.service.readStaff(s.request,'patient-a','','marked');
  expect(s.query.mock.calls.map(call=>call[0])).toEqual(["select set_config('jit','off',true)",
   "select set_config('statement_timeout',$1,true)",'savepoint lab_chart_record_ids',STAFF_LAB_MARKED_QUERY,
   'release savepoint lab_chart_record_ids',PATIENT_READABLE_SQL]);
  // A little less than the 5 seconds that the chart summary waits for all its calls to this service.
  expect([MARKED_READ_TIMEOUT_MS,s.query.mock.calls[1]![1]]).toEqual([4500,['4500']]);
 });
 /** The marked read, or the one without the option, that PostgreSQL ends with this SQL state. */
 async function ended(code:string,corrections?:string) {
  const stopped=Object.assign(new Error('synthetic driver text'),{code});
  const s=markedSetup([]);
  s.query.mockImplementation(async(sql:string)=>{if(/^with chart/.test(sql))throw stopped;return {rows:[]};});
  const answer:unknown=await s.service.readStaff(s.request,'patient-a','',corrections).then(()=>'a page',(error:unknown)=>error);
  expect(s.reads()).toHaveLength(1);
  expect(s.audit.recordWithClient).not.toHaveBeenCalled();
  return {answer,stopped};
 }
 it('says that the time ran out, with the error as its cause: no page, and no audit row that says it was read',async()=>{
  const {answer,stopped}=await ended('57014','marked');
  expect(answer).toBeInstanceOf(DomainProblem);
  const problem=answer as DomainProblem;
  expect([problem.getStatus(),problem.code,problem.cause]).toEqual([503,'RELEASED_RESULTS_TOO_SLOW',stopped]);
 });
 it.each([['42501','marked'],['08006','marked'],['57014',undefined]])('passes on every other failure as it is (%s, corrections=%s)',async(code,corrections)=>{
  const {answer,stopped}=await ended(code,corrections);
  expect(answer).toBe(stopped);
 });
 it('says marked, and counts none, when no result is being corrected: none is then known',async()=>{
  const s=markedSetup([released(1)]);
  expect(await s.service.readStaff(s.request,'patient-a','','marked')).toMatchObject({corrections:'marked',moreBeingCorrected:false});
  expect(s.details()).toEqual({recordCount:1,correctionPendingCount:0});
 });
 it.each([undefined,'','true','MARKED','marked,marked'])('reads the option %j as none: the statement, page and audit row of before',async value=>{
  const s=markedSetup([plain(1)]);
  const page=await s.service.readStaff(s.request,'patient-a','',value);
  expect(s.reads()).toEqual([[STAFF_LAB_QUERY,['patient-a','']]]);
  expect(s.query.mock.calls[0]![0]).toBe('savepoint lab_chart_record_ids');
  expect(Object.keys(page)).toEqual(['records','nextCursor']);
  expect(Object.keys(page.records[0]!)).toEqual(['id','version','title','recordedAt','effectiveAt','fields','fromMergedRecord']);
  expect(s.details()).toEqual({recordCount:1});
 });
 it('answers ten of each kind, says for each whether there are more, and counts the rows it answers',async()=>{
  const some=(count:number,row:(n:number)=>unknown,from:number)=>Array.from({length:count},(_,n)=>row(from+n));
  const read=async(newest:number,corrected:number)=>{
   const s=markedSetup([...some(newest,released,1),...some(corrected,marked,101)]);
   const {records,...said}=await s.service.readStaff(s.request,'patient-a','','marked');
   return {ids:records.map(record=>record.id),said,details:s.details()};
  };
  const ids=(count:number,from:number)=>some(count,id,from);
  const said=(moreReleased:boolean,moreBeingCorrected:boolean)=>({nextCursor:null,corrections:'marked',moreReleased,moreBeingCorrected});
  expect(await read(11,3)).toEqual({ids:[...ids(10,1),...ids(3,101)],said:said(true,false),details:{recordCount:13,correctionPendingCount:3}});
  expect(await read(4,11)).toEqual({ids:[...ids(4,1),...ids(10,101)],said:said(false,true),details:{recordCount:14,correctionPendingCount:10}});
  expect(await read(10,10)).toEqual({ids:[...ids(10,1),...ids(10,101)],said:said(false,false),details:{recordCount:20,correctionPendingCount:10}});
 });
 it('refuses a cursor with it: there is one page, and an id has no place in the order of the releases',async()=>{
  const s=markedSetup([released(1)]);
  await expect(s.service.readStaff(s.request,'patient-a',id(1),'marked')).rejects.toMatchObject({code:'INVALID_CURSOR'});
  expect(s.query).not.toHaveBeenCalled();
  // The default read still takes it.
  await s.service.readStaff(s.request,'patient-a',id(1));
  expect(s.reads()).toEqual([[STAFF_LAB_QUERY,['patient-a',id(1)]]]);
 });
 it('asks Identity and the permission as before, before any read',async()=>{
  const s=markedSetup([marked(1)]);authorizeStaff.mockResolvedValue({allowed:false});
  await expect(s.service.readStaff(s.request,'patient-a','','marked')).rejects.toThrow('not authorized');
  await expect(s.service.readStaff({...s.request as object,actor:{kind:'staff',sessionId:'a',permissions:[]}} as never,'patient-a','','marked'))
   .rejects.toThrow('permission');
  expect(s.query).not.toHaveBeenCalled();
 });
});
