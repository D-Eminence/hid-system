import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {readableLines,PatientAttachmentTextService,attachmentTextQuery,ATTACHMENT_PROVENANCE} from './patient-attachment-text.service';
jest.mock('../../config/environment',()=>({getEnvironment:()=>({S3_REGION:'eu-west-1'})}));
it('omits unreadable or uncertain OCR lines instead of treating uncertain medical values as facts',()=>{
 const result=readableLines([{BlockType:'PAGE',Page:1},{BlockType:'LINE',Page:1,Text:'Recorded medicine: synthetic',Confidence:99},
  {BlockType:'LINE',Page:1,Text:'UNCERTAIN MEDICAL NUMBER',Confidence:41}]);
 expect(result.text).toContain('Recorded medicine: synthetic');expect(result.text).not.toContain('UNCERTAIN MEDICAL NUMBER');
 expect(result.unclear).toBe(1);expect(result.pages).toBe(1);
});
it('does not expose cached document text when the current object checksum or version fails verification',async()=>{
 const row={kind:'attachment',id:'file-a',source_created_at:new Date(),object_version_id:'version-a',storage_bucket:'owned-bucket',storage_key:'owned-key',
  sha256_hex:'a'.repeat(64),size_bytes:'100',scan_result:'clean',status:'ready',extracted_text:'Private document text',unclear_lines:0,page_count:1,updated_at_token:'synthetic'};
 const query=jest.fn().mockResolvedValue({rows:[row]});const transact=jest.fn(async(_a:unknown,_c:string,work:(client:unknown)=>Promise<unknown>)=>work({query}));
 const storage={bucket:()=> 'owned-bucket',inspectVersion:jest.fn().mockResolvedValue({versionId:'version-a',sha256Hex:'b'.repeat(64),sizeBytes:100})};
 const svc=new PatientAttachmentTextService({withPatientTransaction:transact} as never,{authorizeSelf:jest.fn().mockResolvedValue({patientId:'patient-a'})} as never,storage as never);
 const reply=await svc.read({correlationId:'synthetic-document'} as never);expect(reply.records).toEqual([]);expect(reply.pending).toBe(1);
 expect(JSON.stringify(reply)).not.toContain('Private document text');
});
it('omits a dose line with an uncertain word even when aggregate line confidence is high',()=>{
 const result=readableLines([{BlockType:'LINE',Text:'Dose 10 mg',Confidence:99,Relationships:[{Type:'CHILD',Ids:['dose-word']}]},
 {BlockType:'WORD',Id:'dose-word',Text:'10',Confidence:40}]);
 expect(result.text).not.toContain('10 mg');expect(result.unclear).toBe(1);
});
it('reads and prepares only phi documents for the patient, and keeps the staff query separate',async()=>{
 const query=jest.fn().mockResolvedValue({rows:[]});const transact=jest.fn(async(_a:unknown,_c:string,work:(client:unknown)=>Promise<unknown>)=>work({query}));
 const storage={bucket:()=> 'owned-bucket',inspectVersion:jest.fn()};
 const svc=new PatientAttachmentTextService({withPatientTransaction:transact} as never,{authorizeSelf:jest.fn().mockResolvedValue({patientId:'patient-a'})} as never,storage as never);
 await svc.read({correlationId:'synthetic-document'} as never);
 await svc.prepare({correlationId:'synthetic-document'} as never,new AbortController().signal);
 expect(query).toHaveBeenCalledTimes(2);
 // The photos and files the patient added (0187) are not read: PATIENT_ENTRY_FILES_ENABLED is off by default.
 for(const [sql] of query.mock.calls){expect(sql).toBe(attachmentTextQuery('patient'));expect(sql).toContain("d.classification='phi'");}
 expect(attachmentTextQuery('staff')).not.toContain('classification');
});

describe('the photos and files patients add (0187)',()=>{
 const saved=process.env.PATIENT_ENTRY_FILES_ENABLED;
 afterEach(()=>{if(saved===undefined)delete process.env.PATIENT_ENTRY_FILES_ENABLED;else process.env.PATIENT_ENTRY_FILES_ENABLED=saved;});
 it('reads only live, confirmed, clean files, into the patient\'s own extraction table, never for staff',()=>{
  const patient=attachmentTextQuery('patient',true);
  expect(patient).toContain("from ehr.patient_entry_documents_effective d left join ehr.patient_entry_document_extractions x");
  expect(patient).toContain("where d.patient_id=$1 and d.status='available'");
  expect(attachmentTextQuery('patient')).not.toContain('patient_entry_document');
  expect(attachmentTextQuery('staff')).not.toContain('patient_entry_document');
 });
 it('labels a file as the patient provided it, machine read and not checked',()=>{
  expect(ATTACHMENT_PROVENANCE.patient_entry_document).toBe('Patient provided file; machine extracted, not clinician verified');
 });
 it('reads the files only while PATIENT_ENTRY_FILES_ENABLED is exactly true',async()=>{
  for(const [setting,expected] of [[undefined,attachmentTextQuery('patient')],['false',attachmentTextQuery('patient')],
   ['true',attachmentTextQuery('patient',true)]] as const){
   if(setting===undefined)delete process.env.PATIENT_ENTRY_FILES_ENABLED;else process.env.PATIENT_ENTRY_FILES_ENABLED=setting;
   const query=jest.fn().mockResolvedValue({rows:[]});const transact=jest.fn(async(_a:unknown,_c:string,work:(client:unknown)=>Promise<unknown>)=>work({query}));
   const svc=new PatientAttachmentTextService({withPatientTransaction:transact} as never,{authorizeSelf:jest.fn().mockResolvedValue({patientId:'patient-a'})} as never,{bucket:()=> 'owned-bucket'} as never);
   await svc.read({correlationId:'synthetic-document'} as never);
   expect(query.mock.calls[0]![0]).toBe(expected);
  }
 });
 it('reads a clean file\'s text with the patient label',async()=>{
  const row={kind:'patient_entry_document',id:'file-p',source_created_at:new Date('2026-11-04T09:00:00Z'),object_version_id:'version-p',
   storage_bucket:'owned-bucket',storage_key:'clinical/objects/k',sha256_hex:'c'.repeat(64),size_bytes:'2048',scan_result:'clean',
   status:'ready',extracted_text:'Page 1: Malaria RDT positive',unclear_lines:0,page_count:1,updated_at_token:'2026-11-04 09:05:00+00',
   entry_id:'entry-p',entry_type:'test',entry_title:'Malaria test',entry_place:null,entry_notes:null,entry_date:new Date('2026-10-20T00:00:00Z')};
  const query=jest.fn().mockResolvedValue({rows:[row]});const transact=jest.fn(async(_a:unknown,_c:string,work:(client:unknown)=>Promise<unknown>)=>work({query}));
  const storage={bucket:()=> 'owned-bucket',inspectVersion:jest.fn().mockResolvedValue({versionId:'version-p',sha256Hex:'c'.repeat(64),sizeBytes:2048})};
  const svc=new PatientAttachmentTextService({withPatientTransaction:transact} as never,{authorizeSelf:jest.fn().mockResolvedValue({patientId:'patient-a'})} as never,storage as never);
  const reply=await svc.read({correlationId:'synthetic-document'} as never);
  expect(reply.records).toHaveLength(1);
  // The date is the one the patient gave for the record; when they uploaded the file is when it was recorded.
  expect(reply.records[0]).toMatchObject({kind:'patient_entry_document',origin:'patient',
   provenance:'Patient provided file; machine extracted, not clinician verified',
   recordedAt:'2026-11-04T09:00:00.000Z',effectiveAt:'2026-10-20T00:00:00.000Z',fields:{_entryId:'entry-p'}});
 });
 // Fictional files: each row as the query answers it, with the record it is on.
 const file=(id:string,entry:Record<string,unknown>,more:Record<string,unknown>={})=>({kind:'patient_entry_document',id,facility_id:null,
  title:'scan.jpg',source_created_at:new Date('2026-11-04T09:00:00Z'),object_version_id:'version-'+id,storage_bucket:'owned-bucket',storage_key:'clinical/objects/'+id,
  sha256_hex:'c'.repeat(64),size_bytes:'2048',scan_result:'clean',detected_media_type:'image/jpeg',status:'ready',extracted_text:'Page 1: Synthetic text',
  unclear_lines:0,page_count:1,updated_at_token:'t',entry_id:'entry-'+id,entry_type:'test',entry_title:'Malaria test',entry_place:null,entry_notes:null,
  entry_date:new Date('2026-10-20T00:00:00Z'),...entry,...more});
 const document=(id:string,more:Record<string,unknown>={})=>({...file(id,{entry_id:null,entry_title:null,entry_date:null}),kind:'document',facility_id:'facility-a',...more});
 const setup=(rows:unknown[])=>{
  const query=jest.fn(async(sql:string,_values:unknown[])=>({rows:sql.startsWith('with files')?rows:[]}));
  const transact=jest.fn(async(_a:unknown,_c:string,work:(client:unknown)=>Promise<unknown>)=>work({query}));
  const storage={bucket:()=> 'owned-bucket',inspectVersion:jest.fn(async(_key:string,versionId:string)=>({versionId,sha256Hex:'c'.repeat(64),sizeBytes:2048}))};
  const svc=new PatientAttachmentTextService({withPatientTransaction:transact} as never,{authorizeSelf:jest.fn().mockResolvedValue({patientId:'patient-a'})} as never,storage as never);
  const send=jest.fn().mockResolvedValue({JobId:'synthetic-job'});
  Object.assign(svc,{client:{send}});
  const inspected=()=>storage.inspectVersion.mock.calls.map(([key])=>key.replace('clinical/objects/',''));
  return {svc,query,send,inspected};
 };
 const LEFT_OUT:Array<[string,Record<string,unknown>]>=[["record's title",{entry_title:'HIV test'}],["record's place",{entry_place:'STI clinic'}],
  ["record's notes",{entry_notes:'Taking tenofovir'}],['record, which is not there',{entry_id:null,entry_title:null}],
  ['own name',{title:'HIV result.pdf'}]];
 it.each(LEFT_OUT)('neither reads nor counts a file that stays out of the chat by its %s',async(_name,entry)=>{
  const s=setup([document('doc'),file('left-out',entry),file('left-out-unread',entry,{status:null,extracted_text:null}),file('shown',{})]);
  const reply=await s.svc.read({correlationId:'synthetic-document'} as never);
  expect(reply.records.map(r=>r.id)).toEqual(['doc','shown']);
  expect(reply).toMatchObject({pending:0,complete:true});
  expect(s.inspected()).toEqual(['doc','shown']);
 });
 it('neither shows, reads from storage nor counts a file whose own text keeps it out, and reads no further page of it',async()=>{
  const words={extracted_text:'Page 1: HIV 1/2 antibodies REACTIVE'};
  const s=setup([document('doc'),file('left-out',{},words),file('half-read',{},{...words,status:'processing',job_id:'job',started_at:new Date()}),file('shown',{})]);
  const reply=await s.svc.read({correlationId:'synthetic-document'} as never);
  expect(reply.records.map(r=>r.id)).toEqual(['doc','shown']);
  expect(reply).toMatchObject({pending:0,complete:true});
  expect(s.inspected()).toEqual(['doc','shown']);
  await s.svc.prepare({correlationId:'synthetic-document'} as never,new AbortController().signal);
  expect(s.send).not.toHaveBeenCalled();
 });
 it('reads a file on a condition the patient named, "Sickle cell disease", as its record is shown',async()=>{
  const s=setup([file('shown',{entry_type:'diagnosis',entry_title:'Sickle cell disease'}),file('left-out',{entry_type:'test',entry_title:'Sickle cell'})]);
  expect((await s.svc.read({correlationId:'synthetic-document'} as never)).records.map(r=>r.id)).toEqual(['shown']);
 });
 it.each(LEFT_OUT)('does not send a file for machine reading when it stays out of the chat by its %s, and reads the next one',async(_name,entry)=>{
  const unread={status:null,extracted_text:null};
  const s=setup([file('left-out-1',entry,unread),file('left-out-2',entry,{...unread,status:'processing',job_id:'job',started_at:new Date()}),
   file('shown',{},unread)]);
  await s.svc.prepare({correlationId:'synthetic-document'} as never,new AbortController().signal);
  expect(s.inspected()).toEqual(['shown']);
  expect(s.send.mock.calls.map(([command])=>command.input.DocumentLocation?.S3Object.Name)).toEqual(['clinical/objects/shown']);
  const inserts=s.query.mock.calls.filter(([sql])=>sql.trim().startsWith('insert into'));
  expect(inserts).toHaveLength(1);
  expect(inserts[0]![0]).toContain('insert into ehr.patient_entry_document_extractions(');
 });
 it('reads the record beside each file and orders the files after every other document, so they take only the room those leave',async()=>{
  const patient=attachmentTextQuery('patient',true);
  expect(patient).toContain("join ehr.patient_entries pe on pe.id=f.entry_id and pe.patient_id=f.patient_id and pe.status='active'");
  expect(patient.endsWith("order by (kind='patient_entry_document'),source_created_at desc,kind,id desc limit 201")).toBe(true);
  // Both other queries are as they were: no record is read beside a document.
  for(const other of [attachmentTextQuery('patient'),attachmentTextQuery('staff')]) {
   expect(other).not.toContain('entry');
   expect(other.endsWith('order by source_created_at desc,kind,id desc limit 201')).toBe(true);
  }
  const s=setup([...Array.from({length:6},(_,i)=>document('doc'+i)),...Array.from({length:4},(_,i)=>file('own'+i,{}))]);
  const reply=await s.svc.read({correlationId:'synthetic-document'} as never);
  expect(reply.records.map(r=>r.id)).toEqual(['doc0','doc1','doc2','doc3','doc4','doc5','own0','own1']);
  expect(reply).toMatchObject({pending:2,complete:false});
 });
 it('sends exactly the query the database suite runs under row-level security',()=>{
  const suite=readFileSync(resolve(__dirname,'../../../test/database/patient-entry-documents.integration.sql'),'utf8');
  expect(suite).toContain(attachmentTextQuery('patient',true));
 });
});
