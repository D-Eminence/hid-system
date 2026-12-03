import {nextPatientLabBatch,PATIENT_LAB_BATCH_MAX,PATIENT_LAB_FIRST_BATCH,PatientResultsService,PATIENT_SELF_LAB_QUERY,readPatientLabPage,STAFF_LAB_QUERY} from './patient-results.service';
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
 expect(s.query.mock.calls[0][1]).toEqual(['patient-a','',225]);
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
 expect(result.records[0].fields.numericValue).toBe('20.05');expect(s.query.mock.calls[0][1]).toEqual(['patient-a','']);
 expect(s.transaction.mock.calls[0]![0]).toMatchObject({facilityId:'facility-a',membershipId:'membership-a',purposeOfUse:'direct-care'});
 expect(s.query.mock.calls[0][0]).toBe(STAFF_LAB_QUERY);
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

describe('the patient page in batches, each gated in its own statement (Ola\'s call S2)',()=>{
 // Candidates are ids "r0000".."rNNNN" in sort order; a candidate the gate holds back is left out of `shown`.
 const id=(n:number)=>`r${String(n).padStart(4,'0')}`;
 function database(total:number,shown:(n:number)=>boolean) {
  const query=jest.fn(async(_sql:string,[,after,limit]:[string,string,number])=>{
   const candidates=Array.from({length:total},(_,n)=>n).filter(n=>id(n)>after).slice(0,limit);
   const batch={scanned:candidates.length,last_key:candidates.length?id(candidates.at(-1)!):null};
   const rows=candidates.filter(shown).map(n=>({id:id(n),version:'1:release',title:'Haemoglobin',recordedAt:null,effectiveAt:null,fields:{_discussed:false},...batch}));
   return {rows:rows.length?rows:[{id:null,version:null,title:null,recordedAt:null,effectiveAt:null,fields:null,...batch}]};
  });
  return {query};
 }
 const exact=(total:number,shown:(n:number)=>boolean,cursor='')=>Array.from({length:total},(_,n)=>n).filter(n=>id(n)>cursor&&shown(n)).slice(0,201).map(id);

 it('reads a page of up to 200 results and one more in one statement, as before',async()=>{
  for(const total of [0,1,200,201,225,226,2000]) {
   const db=database(total,()=>true);
   const records=await readPatientLabPage(db as never,'patient-a','');
   expect([total,records.map(record=>record.id)]).toEqual([total,exact(total,()=>true)]);
   expect([total,db.query.mock.calls.length]).toEqual([total,1]);
   expect(db.query.mock.calls[0]).toEqual([PATIENT_SELF_LAB_QUERY,['patient-a','',PATIENT_LAB_FIRST_BATCH]]);
  }
 });

 it('gives exactly the rows, order and page of one unbounded statement, whatever the gate holds back',async()=>{
  const patterns:[string,(n:number)=>boolean][]=[['none shown',()=>false],['every 3rd held back',n=>n%3!==0],['first 1500 held back',n=>n>=1500],
   ['one in 50 shown',n=>n%50===0],['last one shown',n=>n===1999],['alternate runs',n=>Math.floor(n/37)%2===0]];
  for(const [label,shown] of patterns) for(const cursor of ['',id(10),id(1990),id(5000)]) {
   const db=database(2000,shown);
   const records=await readPatientLabPage(db as never,'patient-a',cursor);
   expect([label,cursor,records.map(record=>record.id)]).toEqual([label,cursor,exact(2000,shown,cursor)]);
   // Never a record without an id (a batch that lets none through answers one row of nulls), nor the batch columns.
   for(const record of records) expect(Object.keys(record).sort()).toEqual(['effectiveAt','fields','id','recordedAt','title','version']);
   // Each statement starts after the last candidate of the one before.
   const calls=db.query.mock.calls.map(([,params])=>params);
   for(let i=1;i<calls.length;i++) expect(calls[i]![1]>calls[i-1]![1]).toBe(true);
   for(const [,,limit] of calls) expect(limit).toBeLessThanOrEqual(PATIENT_LAB_BATCH_MAX);
  }
 });

 it('stops when a batch takes fewer candidates than it asked for, or when the page is full',async()=>{
  const full=database(2000,()=>true);
  expect(await readPatientLabPage(full as never,'patient-a','')).toHaveLength(201);
  expect(full.query).toHaveBeenCalledTimes(1);
  const sparse=database(2000,n=>n%10===0);
  const records=await readPatientLabPage(sparse as never,'patient-a','');
  expect(records.map(record=>record.id)).toEqual(exact(2000,n=>n%10===0));
  expect(sparse.query.mock.calls.length).toBeLessThanOrEqual(3);
 });

 it('sizes the next batch by the rate the candidates so far were let through, within 32 and the maximum',()=>{
  expect(nextPatientLabBatch(1,225,200)).toBe(32);
  expect(nextPatientLabBatch(101,225,100)).toBe(Math.ceil(101*225/100*1.25)+8);
  expect(nextPatientLabBatch(201,225,0)).toBe(450);
  expect(nextPatientLabBatch(201,1608,0)).toBe(PATIENT_LAB_BATCH_MAX);
  expect(nextPatientLabBatch(200,1000,1)).toBe(PATIENT_LAB_BATCH_MAX);
 });

 it('fails as one statement would when the gate function is missing (before 0179): Lab is unavailable to the patient chat',async()=>{
  const query=jest.fn().mockRejectedValue(Object.assign(new Error('function lab.patient_self_result_gates(uuid, uuid[]) does not exist'),{code:'42883'}));
  await expect(readPatientLabPage({query} as never,'patient-a','')).rejects.toThrow('does not exist');
  expect(query).toHaveBeenCalledTimes(1);
 });
});

it('pages the patient\'s results with the cursor as before: 200 records and the 200th as nextCursor',async()=>{
 const s=setup();
 const rows=Array.from({length:201},(_,n)=>({id:`r${String(n).padStart(4,'0')}`,version:'1:release',title:null,recordedAt:null,effectiveAt:null,fields:{},scanned:225,last_key:'r0224'}));
 s.query.mockResolvedValueOnce({rows});
 const result=await s.service.read(s.request);
 expect(result.records).toHaveLength(200);expect(result.nextCursor).toBe('r0199');
 expect(result.records[0]).toEqual({id:'r0000',version:'1:release',title:null,recordedAt:null,effectiveAt:null,fields:{}});
});
