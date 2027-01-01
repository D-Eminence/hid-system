import 'reflect-metadata';
import { ValidationPipe } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { AuditService } from '../audit/audit.service';
import type { DataAccessContext } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import type { IdentityService } from '../identity/identity.service';
import { CreateAccessionDto, RejectSpecimenDto } from './dto/accession.dto';
import { LabAccessionsService } from './lab-accessions.service';
import { LabOrderRouteAccess } from './order-route-access';

const context={correlationId:'lab-accession-correlation',facilityId:'10000000-0000-4000-8000-000000000001',
  membershipId:'40000000-0000-4000-8000-000000000001',purposeOfUse:'direct-care',actor:{id:'actor',subject:'staff:lab',
    accountId:'20000000-0000-4000-8000-000000000001',roles:['lab'],permissions:['lab.accession.create','lab.accession.read',
      'lab.specimen.collect','lab.specimen.receive','lab.specimen.reject'],facilityIds:[],facilities:[],authenticationMethod:'local'}} satisfies DataAccessContext;
const patientId='50000000-0000-4000-8000-000000000001';
const workItemId='60000000-0000-4000-8000-000000000001';
const accessionId='70000000-0000-4000-8000-000000000001';
const specimenId='80000000-0000-4000-8000-000000000001';
const accession={id:accessionId,accession_number:'LAB-20260810-0000000001',work_item_id:workItemId,patient_id:patientId,
  facility_id:context.facilityId,status:'accessioned',priority:'routine',row_version:'1',created_at:new Date(),request_sha256:''};
const specimen={id:specimenId,specimen_identifier:'SPC-20260810-0000000001',requirement_id:'90000000-0000-4000-8000-000000000001',
  accession_id:accessionId,patient_id:patientId,facility_id:context.facilityId,specimen_type:'whole blood',container_type:'EDTA',
  status:'required',collected_at:null,received_at:null,rejected_at:null,rejection_reason:null,row_version:'1'};

const harness=(query:(sql:string,values?:unknown[])=>Promise<unknown>,decision={allowed:true,breakGlass:false})=>{
  const client={query:jest.fn(query)} as unknown as PoolClient;
  const database={withTransaction:async <T>(_context:DataAccessContext,fn:(c:PoolClient)=>Promise<T>)=>fn(client)} as unknown as DatabaseService;
  const identity={authorize:jest.fn().mockResolvedValue(decision)} as unknown as IdentityService;
  const audit={recordWithClient:jest.fn().mockResolvedValue(undefined)} as unknown as AuditService;
  return {service:new LabAccessionsService(database,audit,new LabOrderRouteAccess(identity)),client,identity,audit};
};

describe('LabAccessionsService',()=>{
  // The times below are of this morning: a sample's time has limits, by the server's clock (lab-sample-times.http.spec.ts).
  beforeEach(()=>{ jest.spyOn(Date,'now').mockReturnValue(Date.parse('2026-08-10T11:00:00Z')); });
  afterEach(()=>{ jest.restoreAllMocks(); });

  it('creates server-identified accession, requirement, required specimen, history, audit and outbox atomically',async()=>{
    const queries:string[]=[];
    const {service,audit}=harness(async(sql)=>{queries.push(sql);
      if(sql.includes('from lab.work_items')) return {rows:[{id:workItemId,patient_id:patientId,facility_id:context.facilityId,priority:'routine',status:'accepted'}]};
      if(sql.includes('from lab.accessions')&&sql.includes('idempotency_key')) return {rows:[]};
      if(sql.includes('insert into lab.accessions')) return {rows:[accession]};
      if(sql.includes('insert into lab.specimens')) return {rows:[specimen]};
      if(sql.includes('from lab.specimens')) return {rows:[specimen]};
      return {rows:[],rowCount:1};
    });
    const result=await service.create(context,workItemId,{requirements:[{specimenType:'whole blood',containerType:'EDTA'}],reason:'CBC collection'},'accession-test-key-0001');
    expect(result).toMatchObject({accessionNumber:'LAB-20260810-0000000001',patientId,specimens:[{status:'required'}]});
    expect(queries.some((q)=>q.includes('insert into lab.specimen_requirements'))).toBe(true);
    expect(queries.some((q)=>q.includes('insert into lab.specimen_events'))).toBe(true);
    expect(queries.some((q)=>q.includes('insert into lab.outbox_events'))).toBe(true);
    expect(queries.join('\n')).not.toMatch(/insert into (identity\.patients|ehr\.)|result|execution|instrument|qc/i);
    // Work items and accessions are insert-only and the Lab runtime cannot lock
    // them (Phase 4 Stage 9): the parent and replay reads take no row lock.
    expect(queries.filter((q)=>/from lab\.(work_items|accessions)\b/.test(q)&&/\bfor\s+(update|share|no key update|key share)\b/i.test(q))).toEqual([]);
    expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
  });

  it('replays an identical accession and rejects conflicting reuse',async()=>{
    const {requestDigest}=jest.requireActual('../common/idempotency') as typeof import('../common/idempotency');
    const normalized={requirements:[{specimenType:'whole blood',containerType:null,notes:null}],reason:'CBC collection'};
    const digest=requestDigest('lab.accession.create',{workItemId,...normalized});
    const run=async(hash:string)=>harness(async(sql)=>{
      if(sql.includes('from lab.work_items')) return {rows:[{id:workItemId,patient_id:patientId,facility_id:context.facilityId,priority:'routine',status:'accepted'}]};
      if(sql.includes('from lab.accessions')) return {rows:[{...accession,request_sha256:hash}]};
      if(sql.includes('from lab.specimens')) return {rows:[specimen]}; return {rows:[]};
    }).service.create(context,workItemId,{requirements:[{specimenType:'whole blood'}],reason:'CBC collection'},'accession-test-key-0001');
    await expect(run(digest)).resolves.toMatchObject({id:accessionId});
    await expect(run('f'.repeat(64))).rejects.toMatchObject({code:'IDEMPOTENCY_CONFLICT'});
  });

  it('records collection with expected-version CAS, lifecycle evidence and minimum outbox',async()=>{
    const collected={...specimen,status:'collected',collected_at:new Date(),row_version:'2'};
    const queries:string[]=[]; const {service}=harness(async(sql)=>{queries.push(sql);
      if(sql.includes('select')&&sql.includes('from lab.specimens')) return {rows:[specimen]};
      if(sql.includes('specimen_command_idempotency')&&sql.includes('select')) return {rows:[]};
      if(sql.includes('update lab.specimens')) return {rows:[collected]}; return {rows:[],rowCount:1};
    });
    await expect(service.collect(context,accessionId,specimenId,{expectedVersion:1,collectedAt:'2026-08-10T10:00:00Z'},'specimen-command-key-0001'))
      .resolves.toMatchObject({status:'collected',version:2});
    expect(queries.some((q)=>q.includes("status='collected'"))).toBe(true);
    expect(queries.some((q)=>q.includes('insert into lab.specimen_events'))).toBe(true);
    expect(queries.some((q)=>q.includes('insert into lab.outbox_events'))).toBe(true);
  });

  // PostgreSQL refuses a statement with a value whose parameter it doesn't name (42P18), as a rejection's once had.
  it.each([
    ['collect',{expectedVersion:1,collectedAt:'2026-08-10T10:00:00Z',notes:'Left arm'}],
    ['receive',{expectedVersion:1,receivedAt:'2026-08-10T10:30:00Z',condition:'Good'}],
    ['reject',{expectedVersion:1,reason:'Haemolysed'}],
  ] as const)('sends no value that the statement of %s does not name, and none too few',async(command,input)=>{
    const updates:Array<{sql:string;values:unknown[]}>=[];
    const {service}=harness(async(sql,values)=>{
      if(sql.includes('update lab.specimens')) { updates.push({sql,values:values??[]}); return {rows:[{...specimen,row_version:'2'}]}; }
      if(sql.includes('select')&&sql.includes('from lab.specimens')) return {rows:[{...specimen,status:command==='collect'?'required':'collected'}]};
      if(sql.includes('specimen_command_idempotency')&&sql.includes('select')) return {rows:[]};
      return {rows:[],rowCount:1};
    });
    await (service[command] as (...given:unknown[])=>Promise<unknown>).call(service,context,accessionId,specimenId,input,'specimen-command-key-0002');
    expect(updates).toHaveLength(1);
    const {sql,values}=updates[0]!;
    const named=[...new Set([...sql.matchAll(/\$(\d+)/g)].map((match)=>Number(match[1])))].sort((a,b)=>a-b);
    expect(named).toEqual(values.map((_value,index)=>index+1));
    expect(sql).toContain(`status='${command==='collect'?'collected':command==='receive'?'received':'rejected'}'`);
    if(command==='reject') expect(values.slice(4)).toEqual([context.actor.accountId,context.membershipId,'Haemolysed']);
  });

  /** One step on a sample in `status`: what the update and the event were given, and the audit rows. */
  const step=(status:string,rowVersion='1')=>{
    const updates:unknown[][]=[]; const reasons:unknown[]=[];
    const made=harness(async(sql,values)=>{
      if(sql.includes('update lab.specimens')) { updates.push(values??[]); return {rows:[{...specimen,row_version:'2'}]}; }
      if(sql.includes('insert into lab.specimen_events')) reasons.push(values?.[8]);
      if(sql.includes('select')&&sql.includes('from lab.specimens')) return {rows:[{...specimen,status,row_version:rowVersion}]};
      return {rows:[],rowCount:1};
    });
    return {...made,updates,reasons};
  };

  // The event keeps 3 to 500 characters; 'OK' as the condition of a sample answered 500, and the sample stayed collected.
  it.each([
    ['OK','Specimen received'],['A','Specimen received'],['\u{1F44D}\u{1F44D}','Specimen received'],['','Specimen received'],
    ['Fit','Fit'],['  Good  ','Good'],['x'.repeat(500),'x'.repeat(500)],
  ])('receives a sample in the condition %j: kept in full on the sample, and the event says %j',async(condition,reason)=>{
    const h=step('collected');
    await expect(h.service.receive(context,accessionId,specimenId,{expectedVersion:1,receivedAt:'2026-08-10T10:30:00Z',condition},
      'specimen-command-key-0003')).resolves.toMatchObject({version:2});
    expect(h.updates[0]?.[7]).toBe(condition.trim()||null);
    expect(h.reasons).toEqual([reason]);
  });

  it.each([['ok','Specimen collected'],['n'.repeat(501),'Specimen collected'],['n'.repeat(1000),'Specimen collected'],['Left arm','Left arm']])(
    'collects a sample with a note of any allowed length: kept in full, and the event says what fits (%#)',async(notes,reason)=>{
      const h=step('required');
      await expect(h.service.collect(context,accessionId,specimenId,{expectedVersion:1,collectedAt:'2026-08-10T10:00:00Z',notes},
        'specimen-command-key-0004')).resolves.toMatchObject({version:2});
      expect(h.updates[0]?.[7]).toBe(notes);
      expect(h.reasons).toEqual([reason]);
    });

  // Each step the database's trigger refuses answered 500.
  it.each([
    ['receive','required','This sample has not been collected yet'],
    ['reject','required','This sample has not been collected yet'],
    ['collect','collected','This sample has already been collected'],
    ['receive','received','This sample has already been received'],
    ['reject','received','A sample that has been received can no longer be rejected'],
    ['receive','rejected','This sample was rejected'],['collect','rejected','This sample was rejected'],
    ['collect','cancelled','This sample is no longer in use'],['reject','entered_in_error','This sample is no longer in use'],
  ] as const)('refuses to %s a sample that is %s, and changes nothing',async(command,status,message)=>{
    const h=step(status);
    const input=command==='collect'?{expectedVersion:1,collectedAt:'2026-08-10T10:00:00Z'}
      : command==='receive'?{expectedVersion:1,receivedAt:'2026-08-10T10:30:00Z'}:{expectedVersion:1,reason:'Haemolysed'};
    await expect((h.service[command] as (...given:unknown[])=>Promise<unknown>).call(h.service,context,accessionId,specimenId,input,
      'specimen-command-key-0005')).rejects.toMatchObject({status:409,code:'SPECIMEN_STEP_NOT_ALLOWED',message});
    expect(h.updates).toEqual([]); expect(h.reasons).toEqual([]); expect(h.audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('says that the sample changed, before it judges the step, when the screen is old',async()=>{
    const h=step('received','3');
    await expect(h.service.receive(context,accessionId,specimenId,{expectedVersion:2,receivedAt:'2026-08-10T10:30:00Z'},'specimen-command-key-0006'))
      .rejects.toMatchObject({status:412,code:'VERSION_CONFLICT'});
    expect(h.updates).toEqual([]);
  });

  // The answer to the first press was lost, and the sample has moved on since: the same command is answered as saved, not
  // refused as a step out of order or from an old screen.
  it.each([
    ['collect','required','received',{expectedVersion:1,collectedAt:'2026-08-10T10:00:00Z',notes:'Left arm'}],
    ['receive','collected','received',{expectedVersion:1,receivedAt:'2026-08-10T10:30:00Z',condition:'OK'}],
    ['reject','collected','rejected',{expectedVersion:1,reason:'Haemolysed'}],
  ] as const)('answers a repeated %s of a sample from where it is now, whatever its step and version',async(command,before,after,input)=>{
    const press=async(status:string,rowVersion:string,saved?:string)=>{
      const writes:string[]=[]; let digest='';
      const h=harness(async(sql,values)=>{
        if(/^\s*(insert|update)\b/i.test(sql)) writes.push(sql);
        if(sql.includes('insert into lab.specimen_command_idempotency')) digest=String(values?.[6]);
        if(sql.includes('select request_sha256 from lab.specimen_command_idempotency')) return {rows:saved?[{request_sha256:saved}]:[]};
        if(sql.includes('update lab.specimens')) return {rows:[{...specimen,row_version:'2'}]};
        if(sql.includes('select')&&sql.includes('from lab.specimens')) return {rows:[{...specimen,status,row_version:rowVersion}]};
        return {rows:[],rowCount:1};
      });
      const answer=await (h.service[command] as (...given:unknown[])=>Promise<unknown>).call(h.service,context,accessionId,specimenId,input,
        'specimen-command-key-0007');
      return {answer,writes,digest,audit:h.audit};
    };
    const first=await press(before,'1');
    expect(first.digest).toMatch(/^[0-9a-f]{64}$/);
    const again=await press(after,'3',first.digest);
    expect(again.answer).toMatchObject({id:specimenId,status:after,version:3});
    expect(again.writes).toEqual([]); expect(again.audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('refuses a sample type of spaces only, which the database does not keep',async()=>{
    const pipe=new ValidationPipe({whitelist:true,forbidNonWhitelisted:true,transform:true});
    const typed=(specimenType:string)=>pipe.transform({requirements:[{specimenType}],reason:'CBC collection'},{type:'body',metatype:CreateAccessionDto});
    for(const blank of ['','  ','\t']) await expect(typed(blank)).rejects.toMatchObject({status:400});
    await expect(typed('Blood')).resolves.toMatchObject({requirements:[{specimenType:'Blood'}]});
  });

  it('asks for at least 3 characters where the database does: registering a sample, and rejecting one',async()=>{
    const pipe=new ValidationPipe({whitelist:true,forbidNonWhitelisted:true,transform:true});
    const accessionBody=(reason:string)=>pipe.transform({requirements:[{specimenType:'blood'}],reason},{type:'body',metatype:CreateAccessionDto});
    const rejectBody=(reason:string)=>pipe.transform({expectedVersion:1,reason},{type:'body',metatype:RejectSpecimenDto});
    for(const body of [accessionBody,rejectBody]) {
      for(const short of ['Hb','  Hb  ','   ','\u{1F44D}\u{1F44D}']) {
        const refused:unknown=await body(short).catch((error:unknown)=>error);
        expect(JSON.stringify((refused as {getResponse():unknown}).getResponse())).toContain('reason must be at least 3 characters');
      }
      await expect(body('FBC')).resolves.toMatchObject({reason:'FBC'});
      await expect(body('x'.repeat(501))).rejects.toMatchObject({status:400});
    }
  });

  it('denies absent permission and break-glass mutation before persistence',async()=>{
    const noPermission={...context,actor:{...context.actor,permissions:[]}};
    const first=harness(async()=>({rows:[]}));
    await expect(first.service.create(noPermission,workItemId,{requirements:[{specimenType:'blood'}],reason:'Required sample'},'accession-test-key-0001'))
      .rejects.toMatchObject({code:'LAB_OPERATION_ACCESS_DENIED'});
    const second=harness(async(sql)=>sql.includes('from lab.work_items')
      ? {rows:[{id:workItemId,patient_id:patientId,facility_id:context.facilityId,priority:'routine',status:'accepted'}]}:{rows:[]},
    {allowed:true,breakGlass:true});
    await expect(second.service.create(context,workItemId,{requirements:[{specimenType:'blood'}],reason:'Required sample'},'accession-test-key-0001'))
      .rejects.toMatchObject({code:'LAB_OPERATION_ACCESS_DENIED'});
  });
});
