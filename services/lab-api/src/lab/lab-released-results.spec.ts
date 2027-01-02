import type { PoolClient } from 'pg';
import type { AuditService } from '../audit/audit.service';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import { IdentityService } from '../identity/identity.service';
import type { AuthorizationDecision,AuthorizationRequest,IdentityProvider } from '../identity/identity.types';
import { LabExecutionsService } from './lab-executions.service';
import { LabOrderRouteAccess } from './order-route-access';
import { PATIENT_READABLE_SQL } from './patient-readable';

// Released Lab results for readers who hold lab.result.released.read without
// lab.execution.read (the doctor, clinician and nurse roles, 0021): they get the
// released revisions of a result and nothing of a correction that is not yet
// released, by result (history) or by the EHR order they placed.

const facilityId='10000000-0000-4000-8000-000000000001',membershipId='40000000-0000-4000-8000-000000000001';
const accountId='20000000-0000-4000-8000-000000000001',patientId='60000000-0000-4000-8000-000000000001';
const executionId='70000000-0000-4000-8000-000000000001',pendingExecutionId='70000000-0000-4000-8000-000000000002';
const resultId='a0000000-0000-4000-8000-000000000001',pendingResultId='a0000000-0000-4000-8000-000000000002';
const workItemId='b0000000-0000-4000-8000-000000000001',sourceEhrOrderId='c0000000-0000-4000-8000-000000000001';
const grantId='e0000000-0000-4000-8000-000000000001';
// The lab scientist who entered every revision here: never the reader, and never named in an answer.
const scientistId='20000000-0000-4000-8000-000000000009';
// The doctor role's Lab permissions (0017, 0018, 0021): no execution or accession read.
const DOCTOR=['lab.import.read','lab.import.write','lab.work-item.read','lab.work-item.accept','lab.result.released.read'];
const LAB_STAFF=['lab.execution.read','lab.result.released.read','lab.result.enter','lab.result.correct'];
const contextWith=(permissions:string[],purposeOfUse:DataAccessContext['purposeOfUse']='direct-care'):DataAccessContext=>({
 correlationId:'released-results-correlation',facilityId,membershipId,purposeOfUse,
 actor:{id:'actor',subject:'staff:doctor',accountId,roles:['doctor'],permissions,facilityIds:[facilityId],facilities:[],authenticationMethod:'local'}});
const doctor=contextWith(DOCTOR),labStaff=contextWith(LAB_STAFF);

const enteredAt=new Date('2026-10-02T10:30:00.000Z'),verifiedAt=new Date('2026-10-02T12:30:00.000Z');
const releasedAt=new Date('2026-10-02T13:00:00.000Z'),invalidatedAt=new Date('2026-10-02T15:00:00.000Z');
const acceptedAt=new Date('2026-10-01T09:05:00.000Z');
const CORRECTION_REASON='Synthetic transcription correction';
interface Revision {version:number;value:number;verified?:boolean;released?:boolean|Date;invalidated?:boolean;critical?:boolean}
const withdrawnBy=scientistId,withdrawalReason='sample_mix_up';
interface StoredResult {executionId:string;currentVersion:number;revisions:Revision[]}
const revisionRow=(id:string,result:StoredResult,r:Revision)=>({id:`revision-${id}-${r.version}`,result_id:id,execution_id:result.executionId,
 patient_id:patientId,facility_id:facilityId,version:String(r.version),result_type:'numeric',numeric_value:String(r.value),text_value:null,
 unit:'g/dL',reference_range:'12.0-16.0',abnormal_flag:r.critical?'critical_candidate':'normal',entry_source:'manual',verification_status:'unverified',entered_at:enteredAt,
 entered_by:scientistId,correction_reason:r.version===1?null:CORRECTION_REASON,request_sha256:'a'.repeat(64),verified_at:r.verified?verifiedAt:null,
 released_at:r.released instanceof Date?r.released:r.released?releasedAt:null,invalidated_at:r.invalidated?invalidatedAt:null,
 invalidated_by:r.invalidated?withdrawnBy:null,invalidation_reason:r.invalidated?withdrawalReason:null});
/** The revision as a released-only reader receives it. */
const released=(version:number,value:number)=>({version,resultType:'numeric',
 numericValue:value,textValue:null,unit:'g/dL',referenceRange:'12.0-16.0',abnormalFlag:'normal',entrySource:'manual',verificationStatus:'verified',
 releaseStatus:'released',enteredAt,enteredByYou:false,releasedAt,correctionReason:version===1?null:CORRECTION_REASON});
/** A withdrawn result as a released-only reader receives it: no revision, but when, why, since when it could be seen and whether it was critical. */
const withdrawnView=(currentVersion:number,withdrawal:object={})=>({id:resultId,executionId,status:'entered_in_error',verificationStatus:'entered_in_error',
 currentVersion,currentReleasedVersion:null,correctionPending:false,revisions:[],
 withdrawal:{at:invalidatedAt,reason:withdrawalReason,releasedAt,wasCritical:false,...withdrawal}});

// Version 1 (12.5) released; version 2 (7.1), a correction, entered and not verified.
const correctedAfterRelease:StoredResult={executionId,currentVersion:2,revisions:[{version:1,value:12.5,verified:true,released:true},{version:2,value:7.1}]};
// Never released (9.9).
const neverReleased:StoredResult={executionId:pendingExecutionId,currentVersion:1,revisions:[{version:1,value:9.9,verified:true}]};
const workItem={id:workItemId,patient_id:patientId,facility_id:facilityId,source_ehr_order_id:sourceEhrOrderId,source_ehr_order_version:'1',
 test_code_system:'http://loinc.org',test_code:'718-7',test_name:'Haemoglobin',accepted_at:acceptedAt};
const RESULT_READS=/\blab\.(test_executions|results|result_revisions|result_verifications|result_releases|result_invalidations)\b/;
const decision=(overrides:Partial<AuthorizationDecision>={}):AuthorizationDecision=>({allowed:true,patientId,facilityId,membershipId,
 scope:'read_records',purpose:'direct-care',consentGrantId:grantId,breakGlass:false,...overrides});

interface ReleasedOrderResults {workItemId:string;sourceEhrOrderId:string;sourceEhrOrderVersion:number;patientId:string;acceptedAt:Date;
 test:{codeSystem:string;code:string;name:string};results:unknown[]}
/** The released-results read by EHR order; absent before LAB5-A. */
const byOrder=(service:LabExecutionsService)=>service as unknown as {
 listReleasedForEhrOrder(context:DataAccessContext,sourceEhrOrderId:string):Promise<ReleasedOrderResults>};

const harness=({results={[resultId]:correctedAfterRelease} as Record<string,StoredResult>,listed=undefined as string[]|undefined,
 item=workItem as typeof workItem|null}={},authorize:(request:AuthorizationRequest)=>Promise<AuthorizationDecision>=async()=>decision())=>{
 const order=listed??Object.keys(results);
 const client={query:jest.fn(async(sql:string,values:readonly unknown[]=[])=>{
  if(sql===PATIENT_READABLE_SQL)return {rows:[{allowed:true}]};
  if(/\bfrom lab\.work_items\b/.test(sql))return {rows:item?[item]:[]};
  if(/\bjoin lab\.test_executions\b/.test(sql))return {rows:order.map(id=>({id,execution_id:results[id]?.executionId}))};
  const stored=results[String(values[0])];
  if(sql.includes('select patient_id::text from lab.results'))return {rows:stored?[{patient_id:patientId}]:[]};
  if(sql.includes('from lab.results where id=$1'))return {rows:stored?[{id:String(values[0]),execution_id:stored.executionId,status:'entered_unverified',current_version:String(stored.currentVersion)}]:[]};
  if(/\bfrom lab\.result_revisions rr\b/.test(sql))return {rows:stored?stored.revisions.map(r=>revisionRow(String(values[0]),stored,r)):[]};
  return {rows:[]};
 })};
 const database={withTransaction:async<T>(_c:DataAccessContext,fn:(c:PoolClient)=>Promise<T>)=>fn(client as unknown as PoolClient)} as unknown as DatabaseService;
 const record=jest.fn().mockResolvedValue(undefined);const audit={record,recordRequestedPatient:record,recordWithClient:jest.fn().mockResolvedValue(undefined)};
 const provider={authorize:jest.fn(authorize),lookupExactHid:jest.fn(),consentStatus:jest.fn()} satisfies IdentityProvider;
 const service=new LabExecutionsService(database,audit as unknown as AuditService,new LabOrderRouteAccess(new IdentityService(provider,audit as unknown as AuditService)));
 const statements=()=>client.query.mock.calls.map(call=>String(call[0]));
 const resultReads=()=>statements().filter(sql=>RESULT_READS.test(sql));
 const firstResultRead=()=>{const index=client.query.mock.calls.findIndex(call=>RESULT_READS.test(String(call[0])));return index<0?Infinity:client.query.mock.invocationCallOrder[index]??Infinity;};
 const authorizationOutcomes=()=>audit.record.mock.calls.map(([event])=>event as {action:string;outcome:string}).filter(event=>event.action==='identity.authorization.check');
 return {service,client,provider,audit,statements,resultReads,firstResultRead,authorizationOutcomes};
};
const rejection=async(promise:Promise<unknown>)=>{try{await promise;}catch(error){return error;}throw new Error('Expected the read to be refused');};
const auditEvent=(fields:Record<string,unknown>)=>expect.objectContaining({correlationId:'released-results-correlation',actorType:'staff',
 actorSubject:'staff:doctor',actorAccountId:accountId,actorMembershipId:membershipId,facilityId,patientId,outcome:'success',
 purposeOfUse:'direct-care',sourceSystem:'lab-api',...fields});

describe('LabExecutionsService.getResultHistory for released-only readers',()=>{
 it('returns only the released revision while a correction awaits verification and release',async()=>{
  const {service}=harness();
  const history=await service.getResultHistory(doctor,resultId);
  expect(history).toEqual({id:resultId,executionId,status:'released',verificationStatus:'verified',currentVersion:1,
   currentReleasedVersion:1,correctionPending:true,revisions:[released(1,12.5)]});
  const body=JSON.stringify(history);
  expect(body).not.toContain('7.1');
  expect(body).not.toContain(CORRECTION_REASON);
  expect(body).not.toMatch(/hasUnreleased|unreleased/i);
 });

 it('hides a correction that is verified but not released',async()=>{
  const {service}=harness({results:{[resultId]:{...correctedAfterRelease,revisions:[{version:1,value:12.5,verified:true,released:true},{version:2,value:7.1,verified:true}]}}});
  const history=await service.getResultHistory(doctor,resultId);
  expect(history.revisions.map(r=>r.version)).toEqual([1]);
  expect(history).toMatchObject({status:'released',verificationStatus:'verified',currentVersion:1,currentReleasedVersion:1});
  expect(JSON.stringify(history)).not.toContain('7.1');
 });

 it('keeps every released revision, and says that a correction waits',async()=>{
  const {service}=harness({results:{[resultId]:{executionId,currentVersion:3,revisions:[{version:1,value:12.5,verified:true,released:true},
   {version:2,value:13.4,verified:true,released:true},{version:3,value:7.1}]}}});
  await expect(service.getResultHistory(doctor,resultId)).resolves.toEqual({id:resultId,executionId,status:'released',
   verificationStatus:'verified',currentVersion:2,currentReleasedVersion:2,correctionPending:true,revisions:[released(1,12.5),released(2,13.4)]});
 });

 // A withdrawal of any version is one of the whole result, for good: also of a version that a lab-api which did not look
 // for a withdrawal saved, checked or released above it.
 it.each([
  ['the released version',[{version:1,value:12.5,verified:true,released:true,invalidated:true}]],
  ['a correction that was waiting',[{version:1,value:12.5,verified:true,released:true},{version:2,value:7.1,invalidated:true}]],
  ['a released correction',[{version:1,value:12.5,verified:true,released:true},{version:2,value:7.1,verified:true,released:true,invalidated:true}]],
  ['a correction that was waiting, a version 3 typed above it',[{version:1,value:12.5,verified:true,released:true},{version:2,value:7.1,invalidated:true},{version:3,value:4.4}]],
  ['a correction that was waiting, a version 3 checked above it',[{version:1,value:12.5,verified:true,released:true},{version:2,value:7.1,invalidated:true},{version:3,value:4.4,verified:true}]],
  ['a correction that was waiting, a version 3 released above it',[{version:1,value:12.5,verified:true,released:true},{version:2,value:7.1,invalidated:true},{version:3,value:4.4,verified:true,released:true}]],
  ['the released version, a version 2 released above it',[{version:1,value:12.5,verified:true,released:true,invalidated:true},{version:2,value:7.1,verified:true,released:true}]],
 ] as [string,Revision[]][])('answers a withdrawn result without any value, with when and why: %s',async(_name,revisions)=>{
  const {service,audit,client}=harness({results:{[resultId]:{executionId,currentVersion:revisions.length,revisions}}});
  const view=withdrawnView(revisions.filter(r=>r.released).at(-1)!.version);
  await expect(service.getResultHistory(doctor,resultId)).resolves.toEqual(view);
  const listed=await byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId);
  expect(listed.results).toEqual([view]);
  for(const hidden of ['12.5','7.1','4.4','12.0-16.0','g/dL',withdrawnBy])expect(JSON.stringify(listed)).not.toContain(hidden);
  expect(audit.recordWithClient).toHaveBeenCalledWith(client,auditEvent({action:'lab.result.released.read',resourceType:'lab-result',
   resourceId:resultId,details:{versionsReturned:[]}}));
 });

 it('says since when a withdrawn result could be seen: the first release of any version',async()=>{
  const first=new Date('2026-10-01T08:00:00.000Z');
  const {service}=harness({results:{[resultId]:{executionId,currentVersion:2,revisions:[{version:1,value:12.5,verified:true,released:first},
   {version:2,value:7.1,verified:true,released:true,invalidated:true}]}}});
  await expect(service.getResultHistory(doctor,resultId)).resolves.toEqual(withdrawnView(2,{releasedAt:first}));
 });

 it.each([
  ['a released version was critical',true,[{version:1,value:2.1,verified:true,released:true,critical:true,invalidated:true}]],
  ['a released version was critical, its correction not',true,[{version:1,value:2.1,verified:true,released:true,critical:true},{version:2,value:7.1,verified:true,released:true,invalidated:true}]],
  ['a released version was critical, a correction was waiting',true,[{version:1,value:2.1,verified:true,released:true,critical:true},{version:2,value:7.1,invalidated:true}]],
  ['only the waiting correction was critical',false,[{version:1,value:12.5,verified:true,released:true},{version:2,value:2.1,critical:true,invalidated:true}]],
 ] as [string,boolean,Revision[]][])('says whether a withdrawn result was critical, without its value: %s',async(_name,wasCritical,revisions)=>{
  const {service}=harness({results:{[resultId]:{executionId,currentVersion:revisions.length,revisions}}});
  const history=await service.getResultHistory(doctor,resultId);
  expect(history).toEqual(withdrawnView(revisions.filter(r=>r.released).at(-1)!.version,{wasCritical}));
  expect(JSON.stringify(history)).not.toContain('2.1');
 });

 it('still answers nothing of a result withdrawn before it was ever released',async()=>{
  const {service}=harness({results:{[resultId]:{executionId,currentVersion:1,revisions:[{version:1,value:9.9,verified:true,invalidated:true}]}}});
  await expect(service.getResultHistory(doctor,resultId)).rejects.toMatchObject({status:404,code:'LAB_RESULT_NOT_FOUND'});
  await expect(byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId)).resolves.toMatchObject({results:[]});
 });

 it('keeps stored version numbers, so a revision never released leaves a gap and nothing else',async()=>{
  // Version 2 (7.1) was corrected again before verification; version 3 (13.4) was verified and released.
  const {service}=harness({results:{[resultId]:{executionId,currentVersion:3,revisions:[{version:1,value:12.5,verified:true,released:true},
   {version:2,value:7.1},{version:3,value:13.4,verified:true,released:true}]}}});
  const history=await service.getResultHistory(doctor,resultId);
  expect(history).toEqual({id:resultId,executionId,status:'released',verificationStatus:'verified',currentVersion:3,
   currentReleasedVersion:3,correctionPending:false,revisions:[released(1,12.5),released(3,13.4)]});
  expect(JSON.stringify(history)).not.toContain('7.1');
 });

 it('keeps the full history for Lab staff who hold lab.execution.read',async()=>{
  const {service}=harness();
  const history=await service.getResultHistory(labStaff,resultId);
  expect(history).toMatchObject({status:'entered_unverified',currentVersion:2,currentReleasedVersion:1});
  expect(history.revisions.map(r=>[r.version,r.numericValue,r.releaseStatus])).toEqual([[1,12.5,'released'],[2,7.1,'not_released']]);
 });

 it('still answers 404 when no revision is released, writing no read audit',async()=>{
  const {service,audit}=harness({results:{[resultId]:neverReleased}});
  await expect(service.getResultHistory(doctor,resultId)).rejects.toMatchObject({status:404,code:'LAB_RESULT_NOT_FOUND'});
  expect(audit.recordWithClient).not.toHaveBeenCalled();
 });

 it('records a patient-linked read audit naming the versions returned',async()=>{
  const reader=harness();
  await reader.service.getResultHistory(doctor,resultId);
  expect(reader.audit.recordWithClient).toHaveBeenCalledTimes(1);
  expect(reader.audit.recordWithClient).toHaveBeenCalledWith(reader.client,auditEvent({action:'lab.result.released.read',
   resourceType:'lab-result',resourceId:resultId,details:{versionsReturned:[1]}}));
  const staff=harness();
  await staff.service.getResultHistory(labStaff,resultId);
  expect(staff.audit.recordWithClient).toHaveBeenCalledTimes(1);
  expect(staff.audit.recordWithClient).toHaveBeenCalledWith(staff.client,auditEvent({action:'lab.result.history.read',
   resourceType:'lab-result',resourceId:resultId,details:{versionsReturned:[1,2]}}));
 });

 it('fails the read when its audit cannot be written',async()=>{
  const {service,audit}=harness();
  const outage=new Error('audit insert failed');
  audit.recordWithClient.mockRejectedValueOnce(outage);
  await expect(service.getResultHistory(doctor,resultId)).rejects.toBe(outage);
 });

 it('refuses with 403 when Identity denies the read, reading no revision',async()=>{
  const {service,statements}=harness({},async()=>decision({allowed:false,consentGrantId:undefined}));
  await expect(service.getResultHistory(doctor,resultId)).rejects.toMatchObject({status:403,code:'LAB_EXECUTION_ACCESS_DENIED'});
  expect(statements().filter(sql=>/\blab\.result_revisions\b/.test(sql))).toEqual([]);
 });
});

describe('ID-8b (F12): a by-id read of a record merged into a chart answers 403, as its own patient',()=>{
 // The rows are the merged record's own (patient_id): a chart shows them through the link, but these reads ask Identity
 // for that exact patient, whose grants ended at the merge. Identity refuses, so both answer 403: a known, tested answer.
 const mergedRecordRefused=async(request:AuthorizationRequest)=>decision({allowed:false,patientId:request.patientId,
  consentGrantId:undefined});
 it('result history authorizes the result\'s own patient and answers 403, reading no revision',async()=>{
  const {service,provider,statements}=harness({},mergedRecordRefused);
  await expect(service.getResultHistory(doctor,resultId)).rejects.toMatchObject({status:403,code:'LAB_EXECUTION_ACCESS_DENIED'});
  expect(provider.authorize.mock.calls.map(([request])=>[request.patientId,request.scope])).toEqual([[patientId,'read_records']]);
  expect(statements().filter(sql=>/\blab\.result_revisions\b/.test(sql))).toEqual([]);
 });
 it('released results by EHR order authorize the work item\'s own patient and answer 403, reading no result',async()=>{
  const {service,provider,resultReads}=harness({},mergedRecordRefused);
  await expect(byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId))
   .rejects.toMatchObject({status:403,code:'LAB_EXECUTION_ACCESS_DENIED'});
  expect(provider.authorize.mock.calls.map(([request])=>request.patientId)).toEqual([workItem.patient_id]);
  expect(resultReads()).toEqual([]);
 });
});

describe('LabExecutionsService.listReleasedForEhrOrder',()=>{
 it('returns the released results of the order to a doctor, without any unreleased correction or unreleased result',async()=>{
  const {service}=harness({results:{[resultId]:correctedAfterRelease,[pendingResultId]:neverReleased}});
  const found=await byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId);
  expect(found).toEqual({workItemId,sourceEhrOrderId,sourceEhrOrderVersion:1,patientId,acceptedAt,
   test:{codeSystem:'http://loinc.org',code:'718-7',name:'Haemoglobin'},
   results:[{id:resultId,executionId,status:'released',verificationStatus:'verified',currentVersion:1,currentReleasedVersion:1,correctionPending:true,revisions:[released(1,12.5)]}]});
  const body=JSON.stringify(found);
  for(const hidden of ['7.1','9.9',CORRECTION_REASON,pendingResultId,pendingExecutionId])expect(body).not.toContain(hidden);
  expect(body).not.toMatch(/hasUnreleased|unreleased/i);
 });

 it('says enteredByYou to a reader who entered the released version, and never names them',async()=>{
  const {service}=harness();
  const scientist={...doctor,actor:{...doctor.actor,accountId:scientistId}};
  const found=await byOrder(service).listReleasedForEhrOrder(scientist,sourceEhrOrderId);
  expect((found.results as {revisions:{enteredByYou:unknown}[]}[]).map(r=>r.revisions.map(v=>v.enteredByYou))).toEqual([[true]]);
  expect(JSON.stringify(found)).not.toContain(scientistId);
 });

 it('answers with no results while nothing of the order is released',async()=>{
  const {service}=harness({results:{[pendingResultId]:neverReleased}});
  await expect(byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId)).resolves.toEqual({workItemId,sourceEhrOrderId,
   sourceEhrOrderVersion:1,patientId,acceptedAt,test:{codeSystem:'http://loinc.org',code:'718-7',name:'Haemoglobin'},results:[]});
  const empty=harness({results:{}});
  await expect(byOrder(empty.service).listReleasedForEhrOrder(doctor,sourceEhrOrderId)).resolves.toMatchObject({workItemId,results:[]});
 });

 it('refuses a reader without lab.result.released.read before any database call or Identity check',async()=>{
  const {service,client,provider}=harness();
  const error=await rejection(byOrder(service).listReleasedForEhrOrder(contextWith(['lab.work-item.read']),sourceEhrOrderId));
  expect(error).toMatchObject({status:403,code:'LAB_EXECUTION_ACCESS_DENIED'});
  expect(client.query).not.toHaveBeenCalled();
  expect(provider.authorize).not.toHaveBeenCalled();
 });

 it('answers 404 LAB_WORK_ITEM_NOT_FOUND for an order whose work item it cannot see, without asking Identity',async()=>{
  const {service,provider,resultReads,audit}=harness({item:null});
  const error=await rejection(byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId));
  expect(error).toMatchObject({status:404,code:'LAB_WORK_ITEM_NOT_FOUND'});
  expect(provider.authorize).not.toHaveBeenCalled();
  expect(resultReads()).toEqual([]);
  expect(audit.recordWithClient).not.toHaveBeenCalled();
 });

 it('finds the work item by the order in the session facility and reads only that patient\'s results there',async()=>{
  const {service,client}=harness();
  await byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId);
  const lookup=client.query.mock.calls.find(call=>/\bfrom lab\.work_items\b/.test(String(call[0])));
  expect(String(lookup?.[0])).toMatch(/source_ehr_order_id\s*=\s*\$1/);
  expect(String(lookup?.[0])).toMatch(/facility_id\s*=\s*\$2/);
  expect(lookup?.[1]).toEqual([sourceEhrOrderId,facilityId]);
  const listing=client.query.mock.calls.find(call=>/\bjoin lab\.test_executions\b/.test(String(call[0])));
  expect(String(listing?.[0])).toMatch(/work_item_id\s*=\s*\$1/);
  expect(String(listing?.[0])).toMatch(/patient_id\s*=\s*\$2/);
  expect(String(listing?.[0])).toMatch(/facility_id\s*=\s*\$3/);
  expect(listing?.[1]).toEqual([workItemId,patientId,facilityId]);
 });

 it('authorizes the work item\'s patient with Identity for read_records before reading any result',async()=>{
  const {service,provider,firstResultRead,authorizationOutcomes}=harness();
  await byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId);
  expect(provider.authorize).toHaveBeenCalledTimes(1);
  expect(provider.authorize).toHaveBeenCalledWith({patientId,scope:'read_records',purpose:'direct-care',context:doctor});
  expect(firstResultRead()).toBeGreaterThan(provider.authorize.mock.invocationCallOrder[0]??Infinity);
  expect(authorizationOutcomes()).toEqual([expect.objectContaining({outcome:'success'})]);
 });

 it('refuses with 403 LAB_EXECUTION_ACCESS_DENIED when Identity denies the read, reading no result',async()=>{
  const {service,resultReads,audit,authorizationOutcomes}=harness({},async()=>decision({allowed:false,consentGrantId:undefined}));
  const error=await rejection(byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId));
  expect(error).toMatchObject({status:403,code:'LAB_EXECUTION_ACCESS_DENIED'});
  expect(resultReads()).toEqual([]);
  expect(JSON.stringify(error)).not.toContain('12.5');
  expect(audit.recordWithClient).not.toHaveBeenCalled();
  expect(authorizationOutcomes()).toEqual([expect.objectContaining({outcome:'denied'})]);
 });

 it('fails closed when Identity is unavailable',async()=>{
  for(const outage of [new DomainProblem(503,'IDENTITY_SERVICE_UNAVAILABLE','Identity authorization service is unavailable'),new Error('connect ECONNREFUSED')]){
   const {service,resultReads}=harness({},async()=>{throw outage;});
   await expect(byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId)).rejects.toBe(outage);
   expect(resultReads()).toEqual([]);
  }
 });

 it('records one patient-linked read audit naming the released versions returned',async()=>{
  const {service,client,audit}=harness({results:{[resultId]:correctedAfterRelease,[pendingResultId]:neverReleased}});
  await byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId);
  expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
  expect(audit.recordWithClient).toHaveBeenCalledWith(client,auditEvent({action:'lab.result.released.read',resourceType:'lab-work-item',
   resourceId:workItemId,details:{sourceEhrOrderId,results:[{resultId,versionsReturned:[1]}]}}));
 });

 it('fails the read when its audit cannot be written',async()=>{
  const {service,audit}=harness();
  const outage=new Error('audit insert failed');
  audit.recordWithClient.mockRejectedValueOnce(outage);
  await expect(byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId)).rejects.toBe(outage);
 });

 it('gives Lab staff the released view on this route too',async()=>{
  const {service}=harness();
  const found=await byOrder(service).listReleasedForEhrOrder(labStaff,sourceEhrOrderId);
  expect(found.results).toEqual([{id:resultId,executionId,status:'released',verificationStatus:'verified',currentVersion:1,currentReleasedVersion:1,correctionPending:true,revisions:[released(1,12.5)]}]);
 });

 it('allows an emergency read under an active break-glass grant, as the history read does',async()=>{
  const emergency=contextWith(DOCTOR,'emergency');
  const {service,provider}=harness({},async()=>decision({purpose:'emergency',breakGlass:true}));
  await expect(byOrder(service).listReleasedForEhrOrder(emergency,sourceEhrOrderId)).resolves.toMatchObject({workItemId,results:[{id:resultId}]});
  expect(provider.authorize).toHaveBeenCalledWith({patientId,scope:'read_records',purpose:'emergency',context:emergency});
 });
});

/**
 * The clinician saw a released result with no sign that the lab was correcting it, so they could act on a value the lab
 * knew was wrong (lab-release step 9). The released view now says when a newer version of a released result waits to
 * be checked and released (correctionPending), and still answers nothing of that version.
 */
describe('The released view says when a correction of a released result is waiting',()=>{
 const pending=async(revisions:Revision[])=>(await harness({results:{[resultId]:{executionId,currentVersion:revisions.length,revisions}}})
  .service.getResultHistory(doctor,resultId) as {correctionPending?:unknown}).correctionPending;

 it('says so while a correction waits to be checked, and nothing of it',async()=>{
  const history=await harness().service.getResultHistory(doctor,resultId);
  expect(history).toMatchObject({correctionPending:true,currentVersion:1,currentReleasedVersion:1});
  expect(history.revisions.map(r=>r.version)).toEqual([1]);
  const body=JSON.stringify(history);
  for(const hidden of ['7.1',CORRECTION_REASON,'"version":2'])expect(body).not.toContain(hidden);
 });

 it('still says so once the correction is checked but not yet released',async()=>{
  expect(await pending([{version:1,value:12.5,verified:true,released:true},{version:2,value:7.1,verified:true}])).toBe(true);
 });

 it('says so for a correction corrected again before it was checked',async()=>{
  expect(await pending([{version:1,value:12.5,verified:true,released:true},{version:2,value:7.1},{version:3,value:13.4}])).toBe(true);
 });

 it('says nothing waits when the released version is the current one, or the correction is released',async()=>{
  expect(await pending([{version:1,value:12.5,verified:true,released:true}])).toBe(false);
  expect(await pending([{version:1,value:12.5,verified:true,released:true},{version:2,value:13.4,verified:true,released:true}])).toBe(false);
 });

 it('says nothing waits when the newer version was marked entered in error',async()=>{
  expect(await pending([{version:1,value:12.5,verified:true,released:true},{version:2,value:7.1,invalidated:true}])).toBe(false);
 });

 it('says it of each result of the order the clinician placed, naming only released versions in the audit row',async()=>{
  const settled:StoredResult={executionId:pendingExecutionId,currentVersion:1,revisions:[{version:1,value:9.9,verified:true,released:true}]};
  const {service,client,audit}=harness({results:{[resultId]:correctedAfterRelease,[pendingResultId]:settled}});
  const found=await byOrder(service).listReleasedForEhrOrder(doctor,sourceEhrOrderId);
  expect((found.results as {id:string;correctionPending:boolean}[]).map(r=>[r.id,r.correctionPending]))
   .toEqual([[resultId,true],[pendingResultId,false]]);
  expect(JSON.stringify(found)).not.toContain('7.1');
  expect(audit.recordWithClient).toHaveBeenCalledWith(client,auditEvent({action:'lab.result.released.read',resourceType:'lab-work-item',
   resourceId:workItemId,details:{sourceEhrOrderId,results:[{resultId,versionsReturned:[1]},{resultId:pendingResultId,versionsReturned:[1]}]}}));
 });
});
