// Real restricted login, synthetic accounts, disposable full migrated schema.
import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import path from 'node:path';
import pg from 'pg';
const require = createRequire(import.meta.url);
const { PatientChatHistoryService } = require('../dist/ehr/patient-records/patient-chat-history.service.js');
const { PatientEvidenceService } = require('../dist/ehr/patient-records/patient-evidence.service.js');
const { AuditService } = require('../dist/audit/audit.service.js');
const container = `hid-chat-history-test-${randomUUID()}`;
const password = randomBytes(24).toString('hex');
const docker = (...args) => execFileSync('docker', args, { encoding: 'utf8', timeout: 180000, stdio: ['ignore','pipe','pipe'] });
let admin, runtime, started = false;
// Test-only simple DML batches. Each statement binds only its own placeholders.
async function preparedBatch(client,sql,values=[]) {
 for(const part of sql.split(';').filter(p=>p.trim())) {
  const ids=[...new Set([...part.matchAll(/\$(\d+)/g)].map(m=>Number(m[1])))].sort((a,b)=>a-b);
  const mapped=part.replace(/\$(\d+)/g,(_m,n)=>'$'+(ids.indexOf(Number(n))+1));
  await client.query(mapped,ids.map(i=>values[i-1]));
 }
}
try {
  docker('run','-d','--name',container,'--label','hid.purpose=disposable-chat-history-test',
    '-e',`POSTGRES_PASSWORD=${password}`,'-p','127.0.0.1::5432','pgvector/pgvector:pg16'); started=true;
  const port = Number(docker('port',container,'5432/tcp').trim().split(':').at(-1));
  const connect = async user => { const client = new pg.Client({host:'127.0.0.1',port,user,password,database:'postgres'});
    client.on('error',()=>{}); try { await client.connect(); return client; } catch(error) { await client.end(); throw error; } };
  for(let i=0;i<60;i++) { try {admin=await connect('postgres');break;} catch {await new Promise(r=>setTimeout(r,500));} }
  assert.ok(admin,'Disposable PostgreSQL startup');
  const url=new URL('postgresql://127.0.0.1/postgres');url.username='postgres';url.password=password;url.port=String(port);
  execFileSync(process.execPath,[path.join(import.meta.dirname,'apply-migrations.mjs')],{env:{...process.env,NODE_ENV:'test',
    DATABASE_URL:url.href,DATABASE_SSL:'false',MIGRATION_TARGET:'rds'},stdio:['ignore','pipe','pipe'],timeout:180000});
  await admin.query(await readFile(path.join(import.meta.dirname,'../database/runtime-grants.sql'),'utf8'));
  await admin.query(`create role chat_test_runtime login inherit nosuperuser nobypassrls password '${password}'; grant hid_ehr_api_runtime to chat_test_runtime;`);
  runtime=await connect('chat_test_runtime');
  const a=randomUUID(),b=randomUUID(),accountA=randomUUID(),accountB=randomUUID();
  await admin.query(`insert into auth.accounts(id,subject,email) values ($1,'chat-synthetic-a','a@example.test'),($2,'chat-synthetic-b','b@example.test')`,[accountA,accountB]);
  await admin.query(`insert into identity.patients(id,account_id,hid_code,first_name,last_name,full_name) values
    ($1,$2,'HID-CHATA2','Synthetic','A','Synthetic A'),($3,$4,'HID-CHATB2','Synthetic','B','Synthetic B')`,[a,accountA,b,accountB]);
  // The patient-self context is bound to a live patient session (0083), as
  // Identity's self authorization returns one.
  const liveSession=async(account,patient)=>{const id=randomUUID();
    await admin.query(`insert into auth.sessions(id,account_id,family_id,refresh_token_sha256,access_jti,account_token_version,
      authentication_method,issued_at,expires_at,absolute_expires_at,session_kind,patient_id)
      select $1::uuid,a.id,$1::uuid,md5($1::uuid::text)||md5($1::uuid::text),gen_random_uuid(),a.token_version,'password',
      clock_timestamp(),clock_timestamp()+interval '1 hour',clock_timestamp()+interval '2 hours','patient',$2::uuid
      from auth.accounts a where a.id=$3::uuid`,[id,patient,account]);
    return id;};
  const sessionA=await liveSession(accountA,a),sessionB=await liveSession(accountB,b);
  let authorization={patientId:a,accountId:accountA,subject:'chat-synthetic-a',sessionId:sessionA,expiresAt:new Date(Date.now()+30000).toISOString()};
  const database={withPatientTransaction:async(auth,correlation,operation)=>{
    await runtime.query('begin');
    try {await runtime.query(`select set_config('app.patient_id',$1,true),set_config('app.account_id',$2,true),
      set_config('app.actor_subject',$3,true),set_config('app.session_id',$4,true),set_config('app.self_authorized_until',$5,true),
      set_config('app.correlation_id',$6,true),set_config('app.purpose_of_use','patient-self',true)`,
    [auth.patientId,auth.accountId,auth.subject,auth.sessionId,auth.expiresAt,correlation]);
      const value=await operation(runtime);await runtime.query('commit');return value;
    } catch(error) {await runtime.query('rollback');throw error;}
  }};
  const records={authorizeSelf:async()=>({...authorization,expiresAt:new Date(Date.now()+30000).toISOString()})};
  const evidence=new PatientEvidenceService(database,records,{patientReleasedResults:async()=>({records:[],nextCursor:null})},new AuditService(database),{read:async()=>({records:[],pending:0,complete:true})},{patientProfile:async()=>({patientId:authorization.patientId,version:1})});
  const history=new PatientChatHistoryService(database,records,new AuditService(database),evidence);
  const request={correlationId:'synthetic-history-test'};
  const reply={status:'ready',answer:'Synthetic capability answer.',sources:[]};
  assert.equal((await history.read(request)).exchanges.length,0);
  const generation=await history.start(request,authorization);
  assert.equal((await history.context(request,generation)).exchanges.length,0);
  await history.save(request,generation,'Synthetic private question',reply);
  assert.equal((await history.read(request)).exchanges[0].question,'Synthetic private question');
  assert.equal((await history.context(request,generation)).exchanges[0].question,'Synthetic private question');
  for(let i=0;i<11;i++) await history.save(request,generation,'Question '+i,reply);
  assert.equal((await history.read(request)).exchanges.length,10);
  assert.equal((await admin.query('select count(*)::int as count from ehr.patient_chat_messages where patient_id=$1',[a])).rows[0].count,10);
  assert.equal((await history.context(request,generation)).exchanges.length,4);
  authorization={...authorization,patientId:b,accountId:accountB,subject:'chat-synthetic-b',sessionId:sessionB};
  assert.equal((await history.read(request)).exchanges.length,0);
  const bGeneration=await history.start(request,authorization);
  assert.equal((await history.context(request,bGeneration)).exchanges.length,0);
  await database.withPatientTransaction(authorization,'cross-patient',async client=>{
    assert.equal((await client.query('select * from ehr.patient_chat_messages where patient_id=$1',[a])).rows.length,0);
    assert.equal((await client.query('delete from ehr.patient_chat_messages where patient_id=$1',[a])).rowCount,0);
  });
  await assert.rejects(database.withPatientTransaction(authorization,'cross-insert',client=>client.query(
    'insert into ehr.patient_chat_messages(patient_id,generation,question,reply,source_bindings) values ($1,$2,$3,$4,$5)',
    [a,generation,'Forbidden question',JSON.stringify(reply),'[]'])),{code:'42501'});
  authorization={...authorization,patientId:a,accountId:accountA,subject:'chat-synthetic-a',sessionId:sessionA};
  await history.clear(request);
  assert.equal((await history.read(request)).exchanges.length,0);
  await assert.rejects(history.save(request,generation,'Late result',reply),/conversation was cleared/);
  await assert.rejects(history.context(request,generation),/conversation was cleared/);
  const fresh=await history.start(request,authorization);
  await history.save(request,fresh,'Expired synthetic message',reply);
  await admin.query("update ehr.patient_chat_messages set created_at=now()-interval '31 days' where patient_id=$1",[a]);
  assert.equal((await history.read(request)).exchanges.length,0);
  assert.equal((await admin.query('select count(*)::int as count from ehr.patient_chat_messages')).rows[0].count,0);
  await history.save(request,fresh,'Invisible stale citation',reply);
  await admin.query(`update ehr.patient_chat_messages set source_bindings=$1 where patient_id=$2`,
    [JSON.stringify([{noteId:randomUUID(),revisionNo:1,hash:'a'.repeat(64)}]),a]);
  assert.equal((await history.read(request)).exchanges.length,0);
  assert.equal((await runtime.query('select count(*)::int as count from ehr.patient_chat_messages')).rows[0].count,0);
  assert.equal((await runtime.query('select rolsuper,rolbypassrls from pg_roles where rolname=current_user')).rows[0].rolbypassrls,false);
  assert.equal((await history.context(request,fresh)).exchanges.length,0);
  // Actual current clinical sources in a disposable synthetic database only.
  const staffAccount=randomUUID();
  await admin.query("insert into auth.accounts(id,subject,email) values ($1,'synthetic:self:3','doctor@example.test')",[staffAccount]);
  const fixture=await readFile(path.join(import.meta.dirname,'../database/tests/patient-self.integration.sql'),'utf8');
  let seed=fixture.split('-- Clinical fixture attribution uses a separate real workforce principal.')[1].split('-- Seed a different patient')[0];
  for(const [from,to] of [['a1000000-0000-4000-8000-000000000001',accountA],['a1000000-0000-4000-8000-000000000002',accountB],
    ['a1000000-0000-4000-8000-000000000003',staffAccount],['a2000000-0000-4000-8000-000000000001',a],['a2000000-0000-4000-8000-000000000002',b]]) {
    seed=seed.replaceAll(from,to);
  }
  // The fixture constructs patient UUIDs in SELECTs, so substitute those expressions too.
  seed=seed.replaceAll("('a2000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid",`(case when n=1 then '${a}' else '${b}' end)::uuid`);
  seed=seed.replaceAll("('a2000000-0000-4000-8000-'||lpad((case when n=3 then 2 else 1 end)::text,12,'0'))::uuid",`(case when n=3 then '${b}' else '${a}' end)::uuid`);
  await admin.query("select set_config('app.correlation_id','synthetic-clinical-context',true);\n"+seed);
  await history.clear(request);
  const noteGeneration=await history.start(request,authorization);
  const noteId='a8000000-0000-4000-8000-000000000001';
  const evidenceReply={status:'ready',answer:'Synthetic clinical content [1].',sources:[{number:1,noteId,revisionNo:1,title:'Synthetic note',signedAt:new Date().toISOString()}]};
  await history.save(request,noteGeneration,'Explain the synthetic note',evidenceReply);
  const context=await history.context(request,noteGeneration);
  assert.equal(context.bindings[0].id,noteId);
  await history.save(request,noteGeneration,'A follow-up',reply,context.bindings);
  assert.equal((await history.read(request)).exchanges.length,2);
  await assert.rejects(history.save(request,noteGeneration,'Stale follow-up',reply,[{...context.bindings[0],hash:'f'.repeat(64)}]),/source records changed/);
  const inherited=(await admin.query('select source_bindings from ehr.patient_chat_messages where question=$1',['A follow-up'])).rows[0].source_bindings;
  assert.deepEqual(inherited,context.bindings);
  // Old evidence is no longer current: both the original and inherited reply must disappear.
  await preparedBatch(admin,`begin;
    select set_config('app.change_reason','Synthetic context amendment',true),set_config('app.correlation_id','synthetic-context-amendment',true),set_config('app.actor_subject','synthetic:self:3',true),set_config('app.membership_id','a6000000-0000-4000-8000-000000000001',true),
      set_config('app.facility_id','a4000000-0000-4000-8000-000000000002',true),set_config('app.purpose_of_use','direct-care',true);
    insert into ehr.clinical_note_revisions(clinical_note_id,patient_id,facility_id,revision_no,content,change_reason,created_by,created_by_membership_id)
      select id,patient_id,facility_id,2,'Updated synthetic clinical content','Synthetic amendment',created_by,created_by_membership_id
      from ehr.clinical_notes where id='${noteId}';
    update ehr.clinical_notes set current_revision_no=2,status='amended' where id='${noteId}';
    commit;`);
  assert.equal((await history.read(request)).exchanges.length,0);
  assert.equal((await history.context(request,noteGeneration)).exchanges.length,0);

  // Add an imported patient report with exact immutable provenance.
  const migrationRun=randomUUID(),importId=randomUUID(),versionId=randomUUID();
  await preparedBatch(admin,`begin;set constraints all deferred;
    insert into migration.runs(id,source_system,source_snapshot,mode,status,started_by)
    values($1,'synthetic-evidence','synthetic-records','stage','running','synthetic-test');`,[migrationRun]);
  await admin.query(`insert into ehr.imported_medical_records(id,patient_id,author_account_id,origin,current_version_id,source_run_id,
    source_payload,source_sha256,source_created_at,source_updated_at) values($1,$2,$3,'patient-provided',$4,$5,
    '{"title":"Synthetic reported medication","info_type":"medication"}',repeat('a',64),'2020-01-01','2020-01-01')`,[importId,a,accountA,versionId,migrationRun]);
  await preparedBatch(admin,`insert into ehr.imported_medical_record_versions(id,record_id,patient_id,version_no,author_account_id,origin,
    source_payload,source_sha256,source_created_at) values($1,$2,$3,2,$4,'patient-provided',
    '{"record":"Patient reports synthetic medicine","structured_data":{"medication_name":"Synthetic medicine"}}',repeat('b',64),'2020-01-01');commit;`,[versionId,importId,a,accountA]);
  const priorVersion=randomUUID();
  await admin.query(`insert into ehr.imported_medical_record_versions(id,record_id,patient_id,version_no,author_account_id,origin,
    source_payload,source_sha256,source_created_at) values($1,$2,$3,1,$4,'patient-provided',
    '{"record":"Historical diabetes mention"}',repeat('f',64),'2019-01-01')`,[priorVersion,importId,a,accountA]);
  let snapshot=await evidence.snapshot(request);
  const imported=snapshot.records.find(r=>r.kind==='import'&&r.id===importId);
  assert.ok(imported);assert.match(imported.provenance,/Patient reported/);
  assert.equal(snapshot.records.find(r=>r.kind==='import_version'&&r.id===priorVersion)?.quality,'superseded imported version; historical evidence, not current clinical truth');
  assert.equal(snapshot.records.some(r=>r.id==='a8000000-0000-4000-8000-000000000002'),false,'Draft note withheld');
  assert.equal(snapshot.records.some(r=>r.id==='a8000000-0000-4000-8000-000000000003'),false,'Other patient withheld');
  const typedReply={status:'ready',answer:'The patient reports a medicine [1].',sources:[{...imported,number:1}]};
  await history.save(request,noteGeneration,'Imported medicine',typedReply);
  assert.equal((await history.read(request)).exchanges.length,1);
  // Derived-vector isolation and lack of patient clinical-write authority.
  await database.withPatientTransaction(authorization,'synthetic-evidence-vector',async client=>{
    await client.query(`insert into ehr.patient_evidence_chunks(patient_id,source_kind,source_id,source_version,source_hash,chunk_no,model_id,embedding)
    values($1,'import',$2,$3,$4,0,'synthetic-model',(array_fill(0::real,array[1024]))::public.vector)`,[a,imported.id,imported.version,imported.hash]);
    assert.equal((await client.query('select count(*)::int count from ehr.patient_evidence_chunks')).rows[0].count,1);
  });
  authorization={...authorization,patientId:b,accountId:accountB,subject:'chat-synthetic-b',sessionId:sessionB};
  assert.equal((await evidence.snapshot(request)).records.some(r=>r.id===importId),false);
  await database.withPatientTransaction(authorization,'synthetic-other-vector',async client=>{
    assert.equal((await client.query('select count(*)::int count from ehr.patient_evidence_chunks')).rows[0].count,0);
  });
  authorization={...authorization,patientId:a,accountId:accountA,subject:'chat-synthetic-a',sessionId:sessionA};

  // Existing full native-schema fixture exercises real clinical/Lab triggers.
  const schemaFixture=(await readFile(path.join(import.meta.dirname,'../database/tests/schema.integration.sql'),'utf8'))
    .split('-- Pharmacy foundation:')[0].split('\n').filter(line=>line.charCodeAt(0)!==92).join('\n')
    .replace("('healthcare-operations', 'Healthcare operations', 'schema-test');","('healthcare-operations', 'Healthcare operations', 'schema-test') on conflict(code) do nothing;")
    +'\nreset role;commit;';
  await admin.query(schemaFixture);
  const verifier=randomUUID(),verifierStaff=randomUUID(),verifierMembership=randomUUID(),verification=randomUUID();
  await preparedBatch(admin,`begin;
    insert into auth.accounts(id,subject,email,status) values($1,'staff:synthetic-evidence-verifier','verifier@example.test','active');
    insert into identity.staff(id,account_id,full_name,email,verification_status,default_role)
    values($2,$1,'Synthetic verifier','verifier@example.test','verified','lab');
    insert into identity.staff_facility_memberships(id,staff_id,account_id,organization_id,facility_id,membership_role,app_role,is_primary,active)
    values($3,$2,$1,'10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','lab','lab',true,true);`,[verifier,verifierStaff,verifierMembership]);
  await preparedBatch(admin,`insert into auth.account_roles(id,account_id,role_code,scope_type,membership_id,facility_id,grant_reason)
    values($1,$2,'lab','facility',$3,'10000000-0000-4000-8000-000000000002','Synthetic independent verifier');
    select set_config('app.actor_subject','staff:synthetic-evidence-verifier',true),
    set_config('app.membership_id',$3::text,true),set_config('app.facility_id','10000000-0000-4000-8000-000000000002',true),
    set_config('app.correlation_id','synthetic-lab-release-evidence',true),set_config('app.purpose_of_use','direct-care',true);`,[randomUUID(),verifier,verifierMembership]);
  await admin.query(`insert into lab.result_verifications(id,result_id,execution_id,patient_id,facility_id,result_version,
    verified_by,verified_by_membership_id,verified_at,reason,idempotency_key,request_sha256,correlation_id)
    select $1,id,execution_id,patient_id,facility_id,current_version,$2,$3,clock_timestamp(),'Synthetic exact-version verification',
    'synthetic-evidence-verification-01',repeat('c',64),'synthetic-lab-release-evidence' from lab.results where id='f2000000-0000-4000-8000-000000000002'`,[verification,verifier,verifierMembership]);
  await preparedBatch(admin,`insert into lab.result_releases(verification_id,result_id,execution_id,patient_id,facility_id,result_version,
    released_by,released_by_membership_id,released_at,reason,idempotency_key,request_sha256,correlation_id)
    select $1,id,execution_id,patient_id,facility_id,current_version,$2,$3,clock_timestamp(),'Synthetic exact-version release',
    'synthetic-evidence-release-01',repeat('d',64),'synthetic-lab-release-evidence' from lab.results where id='f2000000-0000-4000-8000-000000000002';commit;`,[verification,verifier,verifierMembership]);
  await admin.query(`create role lab_evidence_test login inherit nosuperuser nobypassrls password '${password}';grant hid_lab_api_runtime to lab_evidence_test;`);
  const labRuntime=await connect('lab_evidence_test');
  const labPatientSession=await liveSession('20000000-0000-4000-8000-000000000002','50000000-0000-4000-8000-000000000001');
  try {
    // The patient's page is read as lab-api reads it (the clinical owner's call S2): readPatientLabPage, batches of candidates, each gated in its statement.
    const {STAFF_LAB_QUERY,readPatientLabPage}=require('../../lab-api/dist/lab/patient-results.service.js');
    const staffLabRead=async(patient,facility='10000000-0000-4000-8000-000000000002')=>{
      await labRuntime.query('begin');
      try {
        await labRuntime.query(`select set_config('app.actor_subject','staff:test-clinician',true),
          set_config('app.facility_id',$1,true),set_config('app.membership_id','40000000-0000-4000-8000-000000000001',true),
          set_config('app.purpose_of_use','direct-care',true),set_config('app.correlation_id','synthetic-staff-lab-evidence',true),
          set_config('app.patient_id','',true),set_config('app.self_authorized_until','',true)`,[facility]);
        return (await labRuntime.query(STAFF_LAB_QUERY,[patient,''])).rows;
      } finally {await labRuntime.query('rollback');}
    };
    assert.equal((await staffLabRead('50000000-0000-4000-8000-000000000001')).length,1,'Restricted Lab role reads authorized staff released results');
    assert.equal((await staffLabRead(a)).length,0,'Staff Lab collection excludes another patient without consent');
    assert.equal((await staffLabRead('50000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000003')).length,0,'Staff Lab collection retains facility isolation');
    // "Discussed with the patient" (0180): the patient reads a result only from a finished visit. The fixture's
    // encounter is still in progress, so the result is withheld until the clinician completes the visit.
    const labPatient='50000000-0000-4000-8000-000000000001',labResult='f2000000-0000-4000-8000-000000000002';
    const labEncounter='80000000-0000-4000-8000-000000000001';
    const patientLabRead=async(patient=labPatient)=>{
      await labRuntime.query('begin');
      try {
        await labRuntime.query(`select set_config('app.actor_subject','patient:test-person',true),set_config('app.account_id','20000000-0000-4000-8000-000000000002',true),
          set_config('app.patient_id','50000000-0000-4000-8000-000000000001',true),set_config('app.session_id',$1,true),
          set_config('app.self_authorized_until',$2,true),set_config('app.correlation_id','synthetic-lab-evidence-read',true),
          set_config('app.purpose_of_use','patient-self',true),set_config('app.facility_id','',true),set_config('app.membership_id','',true)`,[labPatientSession,new Date(Date.now()+30000).toISOString()]);
        return await readPatientLabPage(labRuntime,patient,'');
      } finally {await labRuntime.query('rollback');}
    };
    // Test-only edits of the fixture (as the disposable cluster's superuser, triggers off), each undone after its case.
    const fixtureEdit=(sql,values=[])=>preparedBatch(admin,`begin;set local session_replication_role=replica;${sql};commit;`,values);
    assert.equal((await patientLabRead()).length,0,'A result from a visit still in progress is withheld from the patient');
    assert.equal((await staffLabRead(labPatient)).length,1,'Staff keep the result of an open visit');
    await preparedBatch(admin,`begin;select set_config('app.actor_subject','staff:test-clinician',true),
      set_config('app.membership_id','40000000-0000-4000-8000-000000000001',true),
      set_config('app.facility_id','10000000-0000-4000-8000-000000000002',true),
      set_config('app.correlation_id','synthetic-lab-visit-completion',true),set_config('app.purpose_of_use','direct-care',true),
      set_config('app.change_reason','Synthetic encounter completion',true);
      update ehr.encounters set status='completed',ended_at=clock_timestamp() where id='${labEncounter}';commit;`);
    await labRuntime.query('begin');
    await labRuntime.query(`select set_config('app.actor_subject','patient:test-person',true),set_config('app.account_id','20000000-0000-4000-8000-000000000002',true),
      set_config('app.patient_id','50000000-0000-4000-8000-000000000001',true),set_config('app.session_id',$1,true),
      set_config('app.self_authorized_until',$2,true),set_config('app.correlation_id','synthetic-lab-evidence-read',true),
      set_config('app.purpose_of_use','patient-self',true),set_config('app.facility_id','',true),set_config('app.membership_id','',true)`,[labPatientSession,new Date(Date.now()+30000).toISOString()]);
    const result=await readPatientLabPage(labRuntime,'50000000-0000-4000-8000-000000000001','');
    assert.equal(result.length,1);assert.equal(result[0].fields.numericValue,'12.7');assert.equal(result[0].fields.unit,'g/dL');
    assert.equal(result[0].fields._discussed,false,'lab-api tells ehr-api the result is not marked discussed');
    assert.equal((await readPatientLabPage(labRuntime,a,'')).length,0,'Other patient cannot be selected by changing SQL parameter');
    assert.equal((await labRuntime.query("select has_table_privilege(current_user,'ehr.clinical_notes','SELECT') allowed")).rows[0].allowed,false);
    assert.equal((await labRuntime.query("select count(*)::int n from lab.work_items")).rows[0].n,0,'The patient session reads no work item itself');
    for(const sql of ['select 1 from lab.result_discussion_events',
      `insert into lab.result_discussion_events(result_id) values('${labResult}')`])
      await assert.rejects(labRuntime.query(`savepoint s;${sql}`).finally(()=>labRuntime.query('rollback to savepoint s')),e=>e.code==='42501',
        'The Lab runtime role cannot touch the discussion events directly');
    await labRuntime.query('rollback');
    // A cancelled visit (encounter or request) keeps the result out of the patient chat, and so does an Imported paper
    // records visit (0113; D-F, every one, signed or not); staff keep it.
    const visit=(await admin.query(`select encounter_type,ended_at,chief_complaint,encounter_number from ehr.encounters where id=$1`,[labEncounter])).rows[0];
    for(const [edit,undo,why,values=[]] of [
      [`update ehr.encounters set status='cancelled' where id='${labEncounter}'`,
       `update ehr.encounters set status='completed' where id='${labEncounter}'`,'cancelled encounter'],
      [`update ehr.lab_requests set status='cancelled' where id='f1000000-0000-4000-8000-000000000001'`,
       `update ehr.lab_requests set status='active' where id='f1000000-0000-4000-8000-000000000001'`,'cancelled request'],
      [`update ehr.lab_requests set status='entered_in_error' where id='f1000000-0000-4000-8000-000000000001'`,
       `update ehr.lab_requests set status='active' where id='f1000000-0000-4000-8000-000000000001'`,'request entered in error'],
      [`update ehr.encounters set imported_paper_records=true,encounter_type='other',ended_at=started_at,
        chief_complaint='Imported paper records (Migrate)',encounter_number=null where id='${labEncounter}'`,
       `update ehr.encounters set imported_paper_records=false,encounter_type=$1,ended_at=$2,chief_complaint=$3,encounter_number=$4
        where id='${labEncounter}'`,'visit that is Imported paper records',
       [visit.encounter_type,visit.ended_at,visit.chief_complaint,visit.encounter_number]],
    ]) {
      await fixtureEdit(edit);
      try {
        assert.equal((await patientLabRead()).length,0,'Result withheld after a '+why);
        assert.equal((await staffLabRead(labPatient)).length,1,'Staff keep the result after a '+why);
      } finally {await fixtureEdit(undo,values);}
    }
    assert.equal((await patientLabRead()).length,1,'The result is back once the visit is finished again');
    // A sensitive test, or a critical result, reaches the patient only while its released version is marked
    // discussed. A clinician's mark and withdrawal are staff rows naming the member (0180's actor CHECK); the
    // owner-signed undo's withdrawal is a system row naming no member, and it hides the result as well.
    const discussionEvent=(eventNo,kind,actorKind='staff')=>admin.query(`insert into lab.result_discussion_events(result_id,result_version,patient_id,
      result_facility_id,event_no,kind,reason_code,reason,actor_kind,actor_account_id,actor_membership_id,actor_facility_id,idempotency_key,
      request_sha256,correlation_id)
      select rel.result_id,rel.result_version,rel.patient_id,rel.facility_id,$1::integer,$2::text,
        case when $2::text='withdrawn' then case when $3::text='system' then 'other' else 'not_yet_discussed' end end,
        case when $2::text='withdrawn' then case when $3::text='system' then 'Withdrawn by the owner-signed undo of 0180'
          else 'Synthetic withdrawal reason' end end,$3::text,
        case when $3::text='staff' then $4::uuid end,case when $3::text='staff' then $5::uuid end,case when $3::text='staff' then rel.facility_id end,
        'synthetic-discussion-key-'||$1::integer::text||'-'||$6::text,repeat('a',64),'synthetic-discussion-runtime'
      from lab.result_releases rel where rel.result_id=$7::uuid order by rel.result_version desc limit 1`,
      [eventNo,kind,actorKind,verifier,verifierMembership,randomUUID(),labResult]);
    let eventNo=0;
    for(const [edit,undo,why,withdrawnBy] of [
      [`update lab.work_item_requested_tests set name='HIV 1/2 antibody' where id='f1000000-0000-4000-8000-000000000006'`,
       `update lab.work_item_requested_tests set name='Haemoglobin' where id='f1000000-0000-4000-8000-000000000006'`,'sensitive test','staff'],
      // The released version (2) is the one judged; it was recorded 'normal'.
      [`update lab.result_revisions set abnormal_flag='critical_candidate' where result_id='${labResult}' and version=2`,
       `update lab.result_revisions set abnormal_flag='normal' where result_id='${labResult}' and version=2`,'critical result','system'],
    ]) {
      await fixtureEdit(edit);
      try {
        assert.equal((await patientLabRead()).length,0,'An unmarked '+why+' is withheld from the patient');
        assert.equal((await staffLabRead(labPatient)).length,1,'Staff keep an unmarked '+why);
        await discussionEvent(++eventNo,'discussed');
        const marked=await patientLabRead();
        assert.equal(marked.length,1,'A '+why+' marked discussed reaches the patient');
        assert.equal(marked[0].fields._discussed,true);
        await discussionEvent(++eventNo,'withdrawn',withdrawnBy);
        assert.equal((await patientLabRead()).length,0,`A ${why} whose mark is withdrawn (a ${withdrawnBy} row) is withheld again`);
      } finally {await fixtureEdit(undo);}
    }
    assert.deepEqual((await admin.query(`select actor_kind,actor_account_id is null no_account,actor_membership_id is null no_membership,
      actor_facility_id is null no_facility,kind from lab.result_discussion_events where result_id=$1 order by event_no`,[labResult])).rows.map(r=>
      [r.actor_kind,r.no_account,r.no_membership,r.no_facility,r.kind]),[['staff',false,false,false,'discussed'],['staff',false,false,false,'withdrawn'],
      ['staff',false,false,false,'discussed'],['system',true,true,true,'withdrawn']],'Only the undo\'s row names no member');
    for(const [kind,actorKind] of [['discussed','system'],['withdrawn','staff']]) {
      const row=kind==='withdrawn'?`'withdrawn','other','Synthetic withdrawal reason'`:`'discussed',null,null`;
      await assert.rejects(admin.query(`insert into lab.result_discussion_events(result_id,result_version,patient_id,result_facility_id,event_no,kind,
        reason_code,reason,actor_kind,idempotency_key,request_sha256,correlation_id)
        select rel.result_id,rel.result_version,rel.patient_id,rel.facility_id,$1::integer,${row},$2::text,'synthetic-refused-key-'||$1::integer::text||'-row',repeat('b',64),
        'synthetic-discussion-runtime' from lab.result_releases rel where rel.result_id=$3::uuid order by rel.result_version desc limit 1`,
        [kind==='discussed'?eventNo+1:eventNo+2,actorKind,labResult]),e=>e.code==='23514'&&e.constraint==='result_discussion_events_actor_ck',
        `A ${actorKind} ${kind} row naming no member is refused`);
    }
    assert.equal((await patientLabRead())[0]?.fields._discussed,false,'An ordinary result stays visible with the mark withdrawn');
    // The QA tenant is a real facility (the clinical owner's call A5; the owner rule of 2 December 2026, #258 7348046670: acceptance
    // happens at QA Hospital with the QA logins, and nothing skips or degrades there). On 0123's sealed QA fixtures
    // (installed as their suites install them; the QA Clinician and QA Patient One active as after their first
    // sign-in), a finished QA Hospital visit has a name-only "Retroviral screening" result released by 0134's QA Lab
    // Scientist. The QA Clinician marks and withdraws it through lab-api's own commands (ResultDiscussionsService, in
    // a transaction set as lab-api's DatabaseService sets it, as the restricted Lab login), through QA Patient One's
    // own share; QA Patient One's chat evidence (ehr-api's PatientEvidenceService over lab-api's own patient page, as
    // the restricted EHR login) carries the result only while it is marked.
    const {ResultDiscussionsService}=require('../../lab-api/dist/lab/result-discussions.service.js');
    const qa={hospital:'c0a00002-0000-4000-8000-000000000001',organization:'c0a00001-0000-4000-8000-000000000001',
      doctor:'c0a00003-0000-4000-8000-000000000001',doctorMembership:'c0a00005-0000-4000-8000-000000000011',
      scientist:'c0a00003-0000-4000-8000-000000000003',scientistMembership:'c0a00005-0000-4000-8000-000000000032',
      patient:'c0a00009-0000-4000-8000-000000000001',patientAccount:'c0a00008-0000-4000-8000-000000000001',
      result:'f1790a00-0000-4000-8000-000000000006'};
    await admin.query(`update platform.control_settings set enabled=true where control_key='outreach_organiser_signup_enabled'`);
    await admin.query('select identity.sealed_qa_install()');
    await admin.query('select identity.sealed_qa_hospital_work_staff_install()');
    await admin.query(`update auth.accounts set status='active' where id=any($1::uuid[])`,[[qa.doctor,qa.patientAccount]]);
    await admin.query(`insert into identity.purpose_of_use_codes(code,display,source_system) values('direct-care','Direct patient care','chat-runtime-test')
      on conflict(code) do update set active=true`);
    await fixtureEdit(`insert into ehr.encounters(id,patient_id,facility_id,created_by,created_by_membership_id,encounter_type,status,started_at,ended_at)
      values('f1790a00-0000-4000-8000-000000000001','${qa.patient}','${qa.hospital}','${qa.doctor}','${qa.doctorMembership}','ambulatory','completed',
        clock_timestamp()-interval '2 days',clock_timestamp()-interval '1 day');
      insert into ehr.lab_requests(id,encounter_id,patient_id,facility_id,created_by,created_by_membership_id,test_code_system,test_code,test_display,
        priority,status,clinical_information,created_at)
      values('f1790a00-0000-4000-8000-000000000002','f1790a00-0000-4000-8000-000000000001','${qa.patient}','${qa.hospital}','${qa.doctor}',
        '${qa.doctorMembership}',null,null,'Retroviral screening','routine','active','Synthetic QA acceptance order',clock_timestamp()-interval '2 days');
      insert into lab.work_items(id,patient_id,facility_id,ordering_facility_id,source_ehr_order_id,source_ehr_order_version,source_encounter_id,priority,
        test_code_system,test_code,test_name,requested_by,requested_at,accepted_by,accepted_by_membership_id,idempotency_key,request_sha256,correlation_id)
      values('f1790a00-0000-4000-8000-000000000003','${qa.patient}','${qa.hospital}','${qa.hospital}','f1790a00-0000-4000-8000-000000000002',1,
        'f1790a00-0000-4000-8000-000000000001','routine',null,null,'Retroviral screening','${qa.doctor}',clock_timestamp()-interval '2 days',
        '${qa.scientist}','${qa.scientistMembership}','synthetic-qa-work-0001',repeat('a',64),'synthetic-qa-acceptance');
      insert into lab.work_item_requested_tests(id,work_item_id,facility_id,patient_id,ordinal,code_system,code,name)
      values('f1790a00-0000-4000-8000-000000000004','f1790a00-0000-4000-8000-000000000003','${qa.hospital}','${qa.patient}',1,null,null,'Retroviral screening');
      insert into lab.specimens(id,requirement_id,accession_id,patient_id,facility_id,specimen_type)
      values('f1790a00-0000-4000-8000-00000000000a',gen_random_uuid(),'f1790a00-0000-4000-8000-00000000000b','${qa.patient}','${qa.hospital}','blood');
      insert into lab.test_executions(id,accession_id,specimen_id,requested_test_id,patient_id,facility_id,status,started_by,started_by_membership_id,
        started_at,completed_by,completed_by_membership_id,completed_at,idempotency_key,request_sha256,correlation_id,row_version)
      values('f1790a00-0000-4000-8000-000000000005','f1790a00-0000-4000-8000-00000000000b','f1790a00-0000-4000-8000-00000000000a','f1790a00-0000-4000-8000-000000000004',
        '${qa.patient}','${qa.hospital}','completed','${qa.scientist}','${qa.scientistMembership}',clock_timestamp(),'${qa.scientist}',
        '${qa.scientistMembership}',clock_timestamp(),'synthetic-qa-execution-0001',repeat('a',64),'synthetic-qa-acceptance',2);
      insert into lab.results(id,execution_id,patient_id,facility_id,created_by,created_by_membership_id,current_version)
      values('${qa.result}','f1790a00-0000-4000-8000-000000000005','${qa.patient}','${qa.hospital}','${qa.scientist}','${qa.scientistMembership}',1);
      insert into lab.result_revisions(id,result_id,execution_id,patient_id,facility_id,version,result_type,text_value,abnormal_flag,entered_by,
        entered_by_membership_id,idempotency_key,request_sha256,correlation_id,revision_kind)
      values('f1790a00-0000-4000-8000-000000000007','${qa.result}','f1790a00-0000-4000-8000-000000000005','${qa.patient}','${qa.hospital}',1,
        'text','Non-reactive','normal','${qa.scientist}','${qa.scientistMembership}','synthetic-qa-revision-0001',repeat('a',64),
        'synthetic-qa-acceptance','original');
      insert into lab.result_verifications(id,result_id,execution_id,patient_id,facility_id,result_version,verified_by,verified_by_membership_id,
        verified_at,reason,idempotency_key,request_sha256,correlation_id)
      values('f1790a00-0000-4000-8000-000000000008','${qa.result}','f1790a00-0000-4000-8000-000000000005','${qa.patient}','${qa.hospital}',1,
        '${qa.scientist}','${qa.scientistMembership}',clock_timestamp(),'Synthetic verification','synthetic-qa-verify-0001',repeat('a',64),
        'synthetic-qa-acceptance');
      insert into lab.result_releases(id,verification_id,result_id,execution_id,patient_id,facility_id,result_version,released_by,
        released_by_membership_id,released_at,reason,idempotency_key,request_sha256,correlation_id)
      values('f1790a00-0000-4000-8000-000000000009','f1790a00-0000-4000-8000-000000000008','${qa.result}','f1790a00-0000-4000-8000-000000000005',
        '${qa.patient}','${qa.hospital}',1,'${qa.scientist}','${qa.scientistMembership}',clock_timestamp(),'Synthetic release',
        'synthetic-qa-release-0001',repeat('b',64),'synthetic-qa-acceptance')`);
    const qaSession=await liveSession(qa.patientAccount,qa.patient);
    // lab-api's patient page for QA Patient One, as lab-api's withPatientTransaction sets the session.
    const qaPatientLabRead=async()=>{
      await labRuntime.query('begin');
      try {
        await labRuntime.query(`select set_config('app.actor_subject',$3,true),set_config('app.account_id',$4,true),
          set_config('app.patient_id',$5,true),set_config('app.session_id',$1,true),set_config('app.self_authorized_until',$2,true),
          set_config('app.correlation_id','synthetic-qa-lab-read',true),set_config('app.purpose_of_use','patient-self',true),
          set_config('app.facility_id','',true),set_config('app.membership_id','',true)`,
          [qaSession,new Date(Date.now()+30000).toISOString(),'patient:'+qa.patientAccount,qa.patientAccount,qa.patient]);
        return await readPatientLabPage(labRuntime,qa.patient,'');
      } finally {await labRuntime.query('rollback');}
    };
    const qaAuthorization={patientId:qa.patient,accountId:qa.patientAccount,subject:'patient:'+qa.patientAccount,sessionId:qaSession};
    const qaEvidence=new PatientEvidenceService(database,{authorizeSelf:async()=>({...qaAuthorization,expiresAt:new Date(Date.now()+30000).toISOString()})},
      {patientReleasedResults:async()=>{const rows=await qaPatientLabRead();const page=rows.slice(0,200);return {records:page,nextCursor:rows.length>200?page.at(-1).id:null};}},
      new AuditService(database),{read:async()=>({records:[],pending:0,complete:true})},{patientProfile:async()=>({patientId:qa.patient,version:1})});
    const qaChatLab=async()=>{const snapshot=await qaEvidence.snapshot({correlationId:'synthetic-qa-chat'});
      assert.deepEqual(snapshot.coverage.unavailable,[],'QA Patient One\'s Lab evidence is available');
      return snapshot.records.filter(r=>r.kind==='lab_result').map(r=>[r.id,r.title,Object.keys(r.fields).some(key=>key.startsWith('_'))]);};
    // lab-api's commands for the QA Clinician at QA Hospital, in a transaction set as lab-api's DatabaseService sets it.
    const qaLab=new ResultDiscussionsService({withTransaction:async(context,work)=>{
      await labRuntime.query('begin');
      try {
        await labRuntime.query(`select set_config('app.actor_subject',$1,true),set_config('app.facility_id',$2,true),set_config('app.correlation_id',$3,true),
          set_config('app.membership_id',$4,true),set_config('app.purpose_of_use',$5,true),set_config('app.own_facility_work','0133',true)`,
          [context.actor.subject,context.facilityId,context.correlationId,context.membershipId,context.purposeOfUse]);
        const value=await work(labRuntime);await labRuntime.query('commit');return value;
      } catch(error) {await labRuntime.query('rollback');throw error;}
    }},{recordWithClient:async()=>undefined,record:async()=>undefined});
    const qaDoctor={correlationId:'synthetic-qa-discussion',facilityId:qa.hospital,method:'POST',
      actor:{kind:'staff',id:'c0a00004-0000-4000-8000-000000000001',subject:'sealed-qa:'+qa.doctor,accountId:qa.doctor,sessionId:randomUUID(),
        roles:['doctor'],permissions:['lab.result.released.read','lab.result.discuss'],facilityIds:[qa.hospital],facilities:[],
        facility:{id:qa.hospital,membershipId:qa.doctorMembership,organizationId:qa.organization},authenticationMethod:'local'},
      header:name=>({'x-purpose-of-use':'direct-care',cookie:'synthetic-qa-cookie'})[name.toLowerCase()]};
    assert.deepEqual(await qaChatLab(),[],'QA Patient One\'s chat does not carry an unmarked sensitive result');
    const qaListed=await qaLab.list(qaDoctor,qa.patient,{});
    assert.deepEqual(qaListed.results.map(r=>[r.resultId,r.test.name,r.gate.sensitive,r.finishedVisit,r.discussion]),
      [[qa.result,'Retroviral screening',true,true,null]],'The QA Clinician lists QA Patient One\'s sensitive result');
    const qaMarked=await qaLab.record(qaDoctor,qa.patient,qa.result,{resultVersion:1},'synthetic-qa-mark-0001');
    assert.deepEqual([qaMarked.state,qaMarked.visibleToPatient,qaMarked.replayed],['discussed',true,false],'The QA Clinician marks it discussed');
    assert.deepEqual(await qaChatLab(),[[qa.result,'Retroviral screening',false]],
      'While it is marked, QA Patient One\'s chat carries it (and no internal field)');
    const qaWithdrawn=await qaLab.withdraw(qaDoctor,qa.patient,qa.result,{resultVersion:1,reasonCode:'not_yet_discussed',
      reason:'Fictional QA acceptance withdrawal'},'synthetic-qa-withdraw-0001');
    assert.deepEqual([qaWithdrawn.state,qaWithdrawn.visibleToPatient],['withdrawn',false],'The QA Clinician withdraws the mark');
    assert.deepEqual(await qaChatLab(),[],'Once the mark is withdrawn, QA Patient One\'s chat no longer carries it');
    assert.deepEqual((await admin.query(`select kind,actor_kind,actor_account_id=$2 and actor_membership_id=$3 and actor_facility_id=$4 named
      from lab.result_discussion_events where result_id=$1 order by event_no`,[qa.result,qa.doctor,qa.doctorMembership,qa.hospital])).rows.map(r=>
      [r.kind,r.actor_kind,r.named]),[['discussed','staff',true],['withdrawn','staff',true]],'Both rows are staff rows naming the QA Clinician');
    // The clinical owner's decision of 7 Dec 2026 (#258, 7496653943; #426), run in PostgreSQL as lab-api runs it: the same released
    // result is held back when its value's text or its specimen type names a sensitive test, when its test is one of
    // the clinical owner's new names, and when its requested test has no code (name only, 0166). The clinical owner's call when #426 met 0180 (#258,
    // 8 Dec 2026): each of these is a part of 0180's gate, so the result stays out while it is not marked, exactly as
    // #426 leaves it out, and is released once a clinician marks its last released version discussed, as a result with
    // a sensitive name is. Each change (and a mark, where a case adds one) is made by the superuser with triggers off,
    // inside a transaction that is rolled back, so the rows below are as they were; the page is read in that
    // transaction with lab-api's own readPatientLabPage, in a patient-self session for the fixture's patient (the
    // superuser reads every row, so these cases run the patterns and the gate as written; the restricted Lab login's
    // own reads are the cases above). The visit is finished and the result's last mark withdrawn (above), so an
    // ordinary coded result is shown.
    const pageIf=async(change,marked=false)=>{await admin.query('begin');
      try {await admin.query("set local session_replication_role=replica");await admin.query(change);
        if(marked) await discussionEvent(eventNo+1,'discussed');
        await admin.query(`select set_config('app.actor_subject','patient:test-person',true),set_config('app.account_id','20000000-0000-4000-8000-000000000002',true),
          set_config('app.patient_id',$3,true),set_config('app.session_id',$1,true),set_config('app.self_authorized_until',$2,true),
          set_config('app.correlation_id','synthetic-lab-426-read',true),set_config('app.purpose_of_use','patient-self',true),
          set_config('app.facility_id','',true),set_config('app.membership_id','',true)`,[labPatientSession,new Date(Date.now()+30000).toISOString(),labPatient]);
        return await readPatientLabPage(admin,labPatient,'');}
      finally {await admin.query('rollback');}};
    const withheldIf=async change=>(await pageIf(change)).length===0;
    const releasedOnceMarked=async change=>{const rows=await pageIf(change,true);return rows.length===1&&rows[0].fields._discussed===true;};
    const labRevision="result_id='f2000000-0000-4000-8000-000000000002' and version=2";
    const labTest="id='f1000000-0000-4000-8000-000000000006'";
    assert.equal(await withheldIf('select 1'),false,'An ordinary coded result is shown');
    assert.equal(await withheldIf(`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,
      text_value='HIV-1/2 antibodies: REACTIVE' where ${labRevision}`),true,'A value whose text names the test is withheld');
    assert.equal(await withheldIf(`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,
      text_value='Malaria parasite seen (++)' where ${labRevision}`),false,'An ordinary text value is shown');
    assert.equal(await withheldIf("update lab.specimens set specimen_type='DBS' where id='f1000000-0000-4000-8000-000000000005'"),true,
      'A dried blood spot specimen is withheld');
    assert.equal(await withheldIf(`update lab.work_item_requested_tests set name='Retro status' where ${labTest}`),true,'A new name is withheld');
    // The names the review of 7 Dec 2026 added: the national list's specimen of the infant HIV test written out, an
    // ARV clinic name, and an Hb genotype in a value under an ordinary name.
    assert.equal(await withheldIf("update lab.specimens set specimen_type='Dried blood spot' where id='f1000000-0000-4000-8000-000000000005'"),
      true,'A dried blood spot specimen written out is withheld');
    assert.equal(await withheldIf(`update lab.work_item_requested_tests set name='ARV clinic labs' where ${labTest}`),true,
      'An ARV clinic name is withheld');
    assert.equal(await withheldIf(`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,
      text_value='Hb SC' where ${labRevision}`),true,'An Hb genotype in a value is withheld');
    assert.equal(await withheldIf(`update lab.work_item_requested_tests set code_system=null,code=null where ${labTest}`),true,
      'A test with no code is withheld');
    // Ola's calls for round 2 (#258, 7496653943): the unit and the reference range are read like the value's text; a
    // name with tone marks, precomposed or typed apart (NFD), is read in PostgreSQL as written; "determined" is shown.
    assert.equal(await withheldIf(`update lab.result_revisions set unit='HIV-1 RNA copies/mL' where ${labRevision}`),true,
      'A unit that names the test is withheld');
    assert.equal(await withheldIf(`update lab.result_revisions set reference_range='Non-reactive (HIV-1/2)' where ${labRevision}`),true,
      'A reference range that names the test is withheld');
    assert.equal(await withheldIf(`update lab.result_revisions set unit='x10^9/L',reference_range='Male 13-17, female 12-15'
      where ${labRevision}`),false,'An ordinary unit and reference range are shown');
    for(const name of ['Àrùn kògbóògùn','Àrùn kògbóògùn'.normalize('NFD'),'Kànjàmáù test'])
      assert.equal(await withheldIf(`update lab.work_item_requested_tests set name='${name}' where ${labTest}`),true,
        'A name with tone marks is withheld');
    assert.equal(await withheldIf(`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,
      text_value='Blood group could not be determined' where ${labRevision}`),false,'An everyday "determined" in a value is shown');
    // The review of round 2: kanjamau with Hausa's hooked k, small and capital (written out in both cases, as PostgreSQL
    // under a C collation folds no case beyond ASCII); the Determine kit glued to another test; "Determined" before a
    // result, the kit written with a d.
    for(const name of ['Cutar \u0199anjamau','\u0198ANJAMAU'])
      assert.equal(await withheldIf(`update lab.work_item_requested_tests set name='${name}' where ${labTest}`),true,
        'A name with the Hausa hooked k is withheld');
    assert.equal(await withheldIf(`update lab.work_item_requested_tests set name='DetermineHepB' where ${labTest}`),true,
      'A glued Determine kit name is withheld');
    assert.equal(await withheldIf(`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,
      text_value='Determined reactive' where ${labRevision}`),true,'"Determined" before a result is withheld');
    // Ola's calls for round 3 (#258): the reference range is read without the pregnancy words (its own pattern), so an Hb
    // range with a pregnancy row is shown, while a range with HIV in it, pregnancy row or not, is still withheld; the
    // value keeps the whole list. "Determined" before any of the kit's results is the kit again (call 1); kogboogun split
    // by a hyphen and an EtOH level are withheld (call 4).
    assert.equal(await withheldIf(`update lab.result_revisions set reference_range='Women (non-pregnant): 12-16 g/dL' where ${labRevision}`),
      false,'A reference range with a pregnancy row is shown');
    assert.equal(await withheldIf(`update lab.result_revisions set reference_range='Adult: 12-16; pregnancy: > 11' where ${labRevision}`),
      false,'A reference range with a pregnancy row is shown');
    assert.equal(await withheldIf(`update lab.result_revisions set reference_range='HIV negative (antenatal booking)' where ${labRevision}`),
      true,'A reference range with HIV in it is withheld');
    assert.equal(await withheldIf(`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,
      text_value='Women (non-pregnant): 12-16 g/dL' where ${labRevision}`),true,'A value with a pregnancy row is withheld');
    assert.equal(await withheldIf(`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,
      text_value='Determined positive' where ${labRevision}`),true,'"Determined positive" in a value is withheld');
    for(const name of ['K\u00f2-gb\u00f3\u00f2g\u00f9n test','Arun kogbo ogun','EtOH level'])
      assert.equal(await withheldIf(`update lab.work_item_requested_tests set name='${name}' where ${labTest}`),true,
        'A split kogboogun or an EtOH level is withheld');
    // The review of round 3: only the antenatal booking visit is a pregnancy word, so a range that names the antenatal
    // panel or the pregnancy test is withheld while an Hb range's booking row is shown; "Determined" before the kit's
    // other words is the kit; an alcohol screen is a test.
    assert.equal(await withheldIf(`update lab.result_revisions set reference_range='Antenatal booking: 11.0 or more' where ${labRevision}`),
      false,'A reference range with an antenatal booking row is shown');
    assert.equal(await withheldIf(`update lab.result_revisions set reference_range='Antenatal screen: non-reactive' where ${labRevision}`),
      true,'A reference range naming the antenatal panel is withheld');
    assert.equal(await withheldIf(`update lab.result_revisions set reference_range='Pregnancy test: negative' where ${labRevision}`),
      true,'A reference range naming the pregnancy test is withheld');
    assert.equal(await withheldIf(`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,
      text_value='Determined result: positive' where ${labRevision}`),true,'"Determined result: positive" in a value is withheld');
    assert.equal(await withheldIf(`update lab.work_item_requested_tests set name='Determined Ag/Ab Combo' where ${labTest}`),true,
      '"Determined Ag/Ab Combo" as a name is withheld');
    assert.equal(await withheldIf(`update lab.work_item_requested_tests set name='Alcohol screen' where ${labTest}`),true,
      'An alcohol screen is withheld');
    // The clinical owner's call of 8 Dec 2026 (#258): what #426 holds back is released by a mark on the released version, as a
    // sensitive name is, and by nothing else; an ordinary result is shown marked or not.
    assert.equal(await releasedOnceMarked('select 1'),true,'A marked ordinary result is shown, with the mark');
    for(const [change,why] of [
      [`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,text_value='HIV-1/2 antibodies: REACTIVE' where ${labRevision}`,
        'a result whose value names the test'],
      ["update lab.specimens set specimen_type='DBS' where id='f1000000-0000-4000-8000-000000000005'",'a result on a dried blood spot'],
      [`update lab.result_revisions set unit='HIV-1 RNA copies/mL' where ${labRevision}`,'a result whose unit names the test'],
      [`update lab.result_revisions set reference_range='Non-reactive (HIV-1/2)' where ${labRevision}`,'a result whose range names the test'],
      [`update lab.work_item_requested_tests set code_system=null,code=null where ${labTest}`,'a result of a test with no code'],
      [`update lab.work_item_requested_tests set name='Retro status' where ${labTest}`,'a result under one of the clinical owner\'s new names'],
    ]) {
      assert.equal(await withheldIf(change),true,`Unmarked, ${why} is withheld`);
      assert.equal(await releasedOnceMarked(change),true,`Marked discussed, ${why} reaches the patient (the clinical owner's call of 8 Dec 2026)`);
    }
    // The clinical owner's call 1 on the review of the merge (#258, 8 Dec 2026), (a): the clinician's list offers a result held back only
    // by its own text. lab-api's own list (ResultDiscussionsService) is read by the fixture's clinician at the result's
    // facility, in the same rolled-back transaction as the change, as the restricted Lab login (set as its role, so its
    // grants and row-level security apply) with the settings lab-api's DatabaseService sets. On each case the list offers
    // the result, gated sensitive, exactly when the patient's page (readPatientLabPage, above) holds it back.
    const fixtureFacility='10000000-0000-4000-8000-000000000002';
    const fixtureClinician={correlationId:'synthetic-own-text-list',facilityId:fixtureFacility,method:'GET',
      actor:{kind:'staff',id:'30000000-0000-4000-8000-000000000001',subject:'staff:test-clinician',accountId:'20000000-0000-4000-8000-000000000001',
        sessionId:randomUUID(),roles:['doctor'],permissions:['lab.result.released.read'],facilityIds:[fixtureFacility],facilities:[],
        facility:{id:fixtureFacility,membershipId:'40000000-0000-4000-8000-000000000001',organizationId:'10000000-0000-4000-8000-000000000001'},
        authenticationMethod:'local'},
      header:name=>({'x-purpose-of-use':'direct-care',cookie:'synthetic-own-text-cookie'})[name.toLowerCase()]};
    const listedIf=async(change,withVersion=false)=>{await admin.query('begin');
      try {await admin.query("set local session_replication_role=replica");await admin.query(change);
        const list=new ResultDiscussionsService({withTransaction:async(context,work)=>{
          await admin.query('set local role lab_evidence_test');
          await admin.query(`select set_config('app.actor_subject',$1,true),set_config('app.facility_id',$2,true),set_config('app.correlation_id',$3,true),
            set_config('app.membership_id',$4,true),set_config('app.purpose_of_use',$5,true),set_config('app.own_facility_work','0133',true)`,
            [context.actor.subject,context.facilityId,context.correlationId,context.membershipId,context.purposeOfUse]);
          return work(admin);}},{recordWithClient:async()=>undefined,record:async()=>undefined,recordRequestedPatient:async()=>undefined});
        const page=await list.list(fixtureClinician,labPatient,{});
        assert.equal((await admin.query('select current_user u')).rows[0].u,'lab_evidence_test','The list was read as the restricted Lab login');
        return page.results.filter(r=>r.resultId===labResult).map(r=>withVersion?{version:r.resultVersion,...r.gate}:r.gate);}
      finally {await admin.query('rollback');}};
    for(const [change,heldBack,why] of [
      ['select 1',false,'an ordinary coded result'],
      [`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,text_value='HIV-1/2 antibodies: REACTIVE' where ${labRevision}`,
        true,'a value that names the test'],
      [`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,text_value='Malaria parasite seen (++)' where ${labRevision}`,
        false,'an ordinary text value'],
      ["update lab.specimens set specimen_type='DBS' where id='f1000000-0000-4000-8000-000000000005'",true,'a dried blood spot specimen'],
      ["update lab.specimens set specimen_type='Dried blood spot' where id='f1000000-0000-4000-8000-000000000005'",true,'a dried blood spot written out'],
      [`update lab.result_revisions set unit='HIV-1 RNA copies/mL' where ${labRevision}`,true,'a unit that names the test'],
      [`update lab.result_revisions set reference_range='Non-reactive (HIV-1/2)' where ${labRevision}`,true,'a range that names the test'],
      [`update lab.result_revisions set unit='x10^9/L',reference_range='Male 13-17, female 12-15' where ${labRevision}`,false,
        'an ordinary unit and range'],
      [`update lab.result_revisions set reference_range='Women (non-pregnant): 12-16 g/dL' where ${labRevision}`,false,'a range with a pregnancy row'],
      [`update lab.result_revisions set reference_range='Adult: 12-16; pregnancy: > 11' where ${labRevision}`,false,'a range with a pregnancy row'],
      [`update lab.result_revisions set reference_range='Antenatal booking: 11.0 or more' where ${labRevision}`,false,'a range with a booking row'],
      [`update lab.result_revisions set reference_range='Antenatal screen: non-reactive' where ${labRevision}`,true,'a range naming the antenatal panel'],
      [`update lab.result_revisions set reference_range='Pregnancy test: negative' where ${labRevision}`,true,'a range naming the pregnancy test'],
      [`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,text_value='Women (non-pregnant): 12-16 g/dL' where ${labRevision}`,
        true,'a value with a pregnancy row'],
      [`update lab.result_revisions set result_type='text',numeric_value=null,unit=null,text_value='Determined result: positive' where ${labRevision}`,
        true,'"Determined result: positive" in a value'],
      [`update lab.work_item_requested_tests set name='Retro status' where ${labTest}`,true,'a sensitive name (the list read it before)'],
    ]) {
      const withheld=await withheldIf(change),listed=await listedIf(change);
      assert.equal(withheld,heldBack,`The patient's page ${heldBack?'holds back':'shows'} ${why}`);
      assert.deepEqual(listed,heldBack?[{sensitive:true,critical:false,earlierVersion:false}]:[],
        `The clinician's list ${heldBack?'offers':'leaves out'} ${why}, as the patient's page ${heldBack?'holds it back':'shows it'}`);
    }
    assert.deepEqual(await listedIf(`update lab.result_revisions set abnormal_flag='critical_candidate',unit='HIV-1 RNA copies/mL' where ${labRevision}`),
      [{sensitive:true,critical:true,earlierVersion:false}],'A critical result whose unit names the test is listed as both');
    // The review of d5f1d19f (F3): the list reads the version it lists, as the patient's page gates the last released
    // version, so a version that was never released changes nothing (one that was released before it does: 0180, D-B;
    // lab-result-hold-runtime-checks.mjs, below). The fixture's result has version 1 and its
    // correction, version 2, which is the one released. In the last two cases version 1 is the one released (its
    // release and verification are moved to it) and version 2 is a correction still waiting, so the list shows version 1.
    const labRevision1="result_id='f2000000-0000-4000-8000-000000000002' and version=1";
    const releasedVersion1=`update lab.result_verifications set result_version=1 where result_id='${labResult}';
      update lab.result_releases set result_version=1 where result_id='${labResult}';`;
    const testValue="result_type='text',numeric_value=null,unit=null,text_value='HIV-1/2 antibodies: REACTIVE'";
    const ordinaryValue="result_type='text',numeric_value=null,unit=null,text_value='Malaria parasite seen (++)'";
    for(const [change,version,heldBack,why] of [
      [`update lab.result_revisions set ${testValue} where ${labRevision1}`,2,false,
        'an earlier version, never released, whose value names the test, when the released version is ordinary'],
      [`update lab.result_revisions set ${testValue} where ${labRevision};update lab.result_revisions set ${ordinaryValue} where ${labRevision1}`,
        2,true,'a released version whose value names the test, when the earlier version is ordinary'],
      [`${releasedVersion1}update lab.result_revisions set ${testValue} where ${labRevision1};
        update lab.result_revisions set ${ordinaryValue} where ${labRevision}`,1,true,
        'a released version whose value names the test, while an ordinary correction waits'],
      [`${releasedVersion1}update lab.result_revisions set ${ordinaryValue} where ${labRevision1};
        update lab.result_revisions set ${testValue} where ${labRevision}`,1,false,
        'a correction whose value names the test that is not released yet, when the released version is ordinary'],
    ]) {
      const withheld=await withheldIf(change),listed=await listedIf(change,true);
      assert.equal(withheld,heldBack,`The patient's page ${heldBack?'holds back':'shows'} ${why}`);
      assert.deepEqual(listed,heldBack?[{version,sensitive:true,critical:false,earlierVersion:false}]:[],
        `The clinician's list ${heldBack?`offers version ${version} of`:'leaves out'} ${why}, as the patient's page ${heldBack?'holds it back':'shows it'}`);
    }
    // Joined patient records (0175; 0180's D-C), with lab-api's own code as the restricted Lab login (set as its role), in
    // one transaction that is rolled back. The fixture's record is merged into a kept one that has the sign-in, and its
    // critical result is held: the kept record's clinician finds, marks and withdraws it by the kept record's id, the kept
    // patient's own page never has it, and undoing the merge withdraws the mark, leaves the kept record's clinician
    // without the result, and shows it to nobody. (0175's own commands ask, approve and undo in the database suite.)
    await admin.query('begin');
    try {
      const kept=randomUUID(),keptAccount=randomUUID(),link=randomUUID(),audited=[];
      const member=[verifier,verifierMembership,fixtureFacility];
      await admin.query('set local session_replication_role=replica');
      await admin.query(`insert into auth.accounts(id,subject,email) values($1,'patient:kept-person','kept@example.test')`,[keptAccount]);
      await admin.query(`insert into identity.patients(id,account_id,hid_code,first_name,last_name,full_name) values($1,$2,'HID-KEPTA2','Synthetic','Kept','Synthetic Kept')`,
        [kept,keptAccount]);
      const keptSession=await liveSession(keptAccount,kept);
      await admin.query(`update identity.patients set account_id=null,status='merged' where id=$1`,[labPatient]);
      await admin.query(`insert into identity.patient_merges(id,facility_id,source_patient_id,target_patient_id,requested_by_account_id,
        requested_by_membership_id,reason,status,request_idempotency_key,request_sha256,decided_by_account_id,decided_by_membership_id,decided_at,
        decision_reason,decision_idempotency_key,decision_request_sha256,merged_at,undo_until)
        values($1,$6,$2,$3,$4,$5,'Synthetic duplicate record','merged','synthetic-merge-request-key',repeat('a',64),$4,$5,now(),
        'Synthetic duplicate record','synthetic-merge-decision-key',repeat('b',64),now(),now()+interval '30 days')`,
        [link,labPatient,kept,...member]);
      await admin.query(`insert into identity.consent_grants(id,patient_id,staff_id,account_id,membership_id,facility_id,scope,status,reason,starts_at,
        expires_at,break_glass,purpose_of_use) values(gen_random_uuid(),$1,'30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',
        '40000000-0000-4000-8000-000000000001',$2,'write_records','active','Synthetic direct care grant',clock_timestamp()-interval '1 hour',
        clock_timestamp()+interval '1 day',false,'direct-care')`,[kept,fixtureFacility]);
      await admin.query(`update lab.result_revisions set abnormal_flag='critical_candidate' where ${labRevision}`);
      await admin.query('set local session_replication_role=origin');
      const keep=async(_client,event)=>{audited.push(event);};
      const lab=new ResultDiscussionsService({withTransaction:async(context,work)=>{
        await admin.query('savepoint lab_api');
        try {
          await admin.query(`select set_config('app.patient_id','',true),set_config('app.account_id','',true),set_config('app.session_id','',true),
            set_config('app.self_authorized_until','',true),set_config('app.own_facility_work','0133',true),set_config('app.actor_subject',$1,true),
            set_config('app.facility_id',$2,true),set_config('app.correlation_id',$3,true),set_config('app.membership_id',$4,true),
            set_config('app.purpose_of_use',$5,true)`,
            [context.actor.subject,context.facilityId,context.correlationId,context.membershipId,context.purposeOfUse]);
          await admin.query('set local role lab_evidence_test');
          const answer=await work(admin);
          await admin.query('reset role');return answer;
        } catch(error) {await admin.query('rollback to savepoint lab_api');throw error;}
      }},{recordWithClient:keep,record:async event=>keep(null,event),recordRequestedPatient:async event=>keep(null,event)});
      const clinician={...fixtureClinician,correlationId:'synthetic-joined-records',
        actor:{...fixtureClinician.actor,permissions:['lab.result.released.read','lab.result.discuss']}};
      const listed=async()=>(await lab.list(clinician,kept,{})).results.map(r=>[r.resultId,r.gate.critical,r.discussion?.state??null,
        r.discussion?.actorKind??null,r.fromMergedRecord,r.visibleToPatient]);
      const pageOf=async(patient,account,subject,session)=>{
        await admin.query(`select set_config('app.actor_subject',$4,true),set_config('app.account_id',$3,true),set_config('app.patient_id',$1,true),
          set_config('app.session_id',$2,true),set_config('app.self_authorized_until',$5,true),set_config('app.purpose_of_use','patient-self',true),
          set_config('app.facility_id','',true),set_config('app.membership_id','',true),set_config('app.correlation_id','synthetic-joined-page',true)`,
          [patient,session,account,subject,new Date(Date.now()+30000).toISOString()]);
        await admin.query('set local role lab_evidence_test');
        try {return {own:(await readPatientLabPage(admin,patient,'')).length,other:(await readPatientLabPage(admin,patient===kept?labPatient:kept,'')).length};}
        finally {await admin.query('reset role');}
      };
      const keptPage=()=>pageOf(kept,keptAccount,'patient:kept-person',keptSession);
      const nothing={own:0,other:0};
      assert.deepEqual(await listed(),[[labResult,true,'withdrawn','system',true,false]],'The kept record\'s list has the merged record\'s held result');
      assert.deepEqual(await keptPage(),nothing,'Held, it is not on the kept patient\'s page');
      const marked=await lab.record(clinician,kept,labResult,{resultVersion:2},'synthetic-joined-mark-0001');
      assert.deepEqual([marked.state,marked.fromMergedRecord,marked.visibleToPatient,marked.replayed],['discussed',true,false,false]);
      assert.deepEqual(audited.at(-1).details,{resultVersion:2,eventNo:marked.eventNo,replayed:false,finishedVisit:true,viaMerge:true,
        recordPatientId:labPatient},'The audit row names the record the result is on');
      assert.equal(audited.at(-1).patientId,kept);
      assert.deepEqual(await listed(),[[labResult,true,'discussed','staff',true,false]]);
      assert.deepEqual(await keptPage(),nothing,'Marked, it is still not on the kept patient\'s page');
      const taken=await lab.withdraw(clinician,kept,labResult,{resultVersion:2,reasonCode:'marked_in_error',reason:'Synthetic withdrawal reason'},
        'synthetic-joined-withdraw-0001');
      assert.deepEqual([taken.state,taken.fromMergedRecord],['withdrawn',true]);
      const again=await lab.record(clinician,kept,labResult,{resultVersion:2},'synthetic-joined-mark-0002');
      await assert.rejects(lab.record(clinician,labPatient,labResult,{resultVersion:2},'synthetic-joined-mark-0003'),{code:'PATIENT_ACCESS_DENIED'});
      // The undo of the merge, with 0180's trigger on.
      await admin.query(`update identity.patient_merges set status='undone',undone_at=clock_timestamp(),undone_by_account_id=$2,undone_by_membership_id=$3,
        undo_reason='Synthetic undo of the merge',undo_idempotency_key='synthetic-merge-undo-key-01',undo_request_sha256=repeat('c',64) where id=$1`,
        [link,verifier,verifierMembership]);
      assert.deepEqual((await admin.query(`select event_no,kind,actor_kind,actor_account_id,reason,patient_id,merge_id from lab.result_discussion_events
        where result_id=$1 order by event_no desc limit 1`,[labResult])).rows[0],{event_no:again.eventNo+1,kind:'withdrawn',actor_kind:'system',
        actor_account_id:null,reason:'Withdrawn by Health ID: the two joined patient records were separated again',patient_id:labPatient,merge_id:link});
      assert.deepEqual(await listed(),[],'After the undo the kept record\'s list no longer has it');
      await assert.rejects(lab.record(clinician,kept,labResult,{resultVersion:2},'synthetic-joined-mark-0002'),{code:'RESULT_NOT_FOUND'});
      assert.deepEqual(await keptPage(),nothing);
      // The other record with a sign-in of its own again: its page holds the result, its mark withdrawn.
      await admin.query('set local session_replication_role=replica');
      await admin.query(`update identity.patients set account_id='20000000-0000-4000-8000-000000000002',status='active' where id=$1`,[labPatient]);
      await admin.query('set local session_replication_role=origin');
      assert.deepEqual(await pageOf(labPatient,'20000000-0000-4000-8000-000000000002','patient:test-person',labPatientSession),nothing,
        'The other record\'s own page holds it');
      await discussionEvent(again.eventNo+2,'discussed');
      assert.deepEqual(await pageOf(labPatient,'20000000-0000-4000-8000-000000000002','patient:test-person',labPatientSession),{own:1,other:0},
        'Until a mark on its own chart');
    } finally {await admin.query('rollback');}
    await preparedBatch(admin,`begin;select set_config('app.actor_subject','staff:synthetic-evidence-verifier',true),
      set_config('app.membership_id',$1::text,true),set_config('app.facility_id','10000000-0000-4000-8000-000000000002',true),
      set_config('app.correlation_id','synthetic-result-invalidation',true),set_config('app.purpose_of_use','direct-care',true);`,[verifierMembership]);
    await preparedBatch(admin,`insert into lab.result_invalidations(result_id,execution_id,patient_id,facility_id,result_version,actor_id,actor_membership_id,disposition,
      reason,idempotency_key,request_sha256,correlation_id)
      select id,execution_id,patient_id,facility_id,current_version,$1,$2,'entered_in_error','Synthetic invalidation test','synthetic-invalidation-evidence-01',repeat('e',64),
      'synthetic-result-invalidation' from lab.results where id='f2000000-0000-4000-8000-000000000002';commit;`,[verifier,verifierMembership]);
    await labRuntime.query('begin');
    await labRuntime.query(`select set_config('app.actor_subject','patient:test-person',true),set_config('app.account_id','20000000-0000-4000-8000-000000000002',true),
      set_config('app.patient_id','50000000-0000-4000-8000-000000000001',true),set_config('app.session_id',$1,true),
      set_config('app.self_authorized_until',$2,true),set_config('app.correlation_id','synthetic-lab-invalidation-read',true),
      set_config('app.purpose_of_use','patient-self',true)`,[labPatientSession,new Date(Date.now()+30000).toISOString()]);
    assert.equal((await readPatientLabPage(labRuntime,'50000000-0000-4000-8000-000000000001','')).length,0,'Invalidated current version withheld');
    await labRuntime.query('rollback');
    assert.equal((await staffLabRead('50000000-0000-4000-8000-000000000001')).length,0,'Invalidated current version withheld from staff');
  } finally {await labRuntime.end();}
  // Positive native clinical adapters use an attributed synthetic clinician,
  // then complete the encounter before exposing observations to patient self.
  await preparedBatch(admin,`begin;select set_config('app.actor_subject','synthetic:self:3',true),
    set_config('app.membership_id','a6000000-0000-4000-8000-000000000001',true),
    set_config('app.facility_id','a4000000-0000-4000-8000-000000000002',true),
    set_config('app.correlation_id','synthetic-native-evidence',true),set_config('app.purpose_of_use','direct-care',true),
    set_config('app.change_reason','Synthetic encounter completion',true);
    insert into ehr.prescriptions(encounter_id,patient_id,facility_id,created_by,created_by_membership_id,medication_display,frequency,instructions,status)
    select id,patient_id,facility_id,created_by,created_by_membership_id,'Synthetic prescribed medicine','daily','Synthetic instructions','active'
    from ehr.encounters where id='a7000000-0000-4000-8000-000000000002';
    insert into ehr.diagnoses(encounter_id,patient_id,facility_id,created_by,created_by_membership_id,code_system,code,display,clinical_status,verification_status)
    select id,patient_id,facility_id,created_by,created_by_membership_id,'synthetic','synthetic-condition','Synthetic condition','active','confirmed'
    from ehr.encounters where id='a7000000-0000-4000-8000-000000000002';
    insert into ehr.diagnoses(encounter_id,patient_id,facility_id,created_by,created_by_membership_id,code_system,code,display,clinical_status,verification_status)
    select id,patient_id,facility_id,created_by,created_by_membership_id,'synthetic','synthetic-kanjamau','Cutar kanjamau','active','confirmed'
    from ehr.encounters where id='a7000000-0000-4000-8000-000000000002';
    insert into ehr.vitals(encounter_id,patient_id,facility_id,created_by,created_by_membership_id,recorded_at,pulse_bpm)
    select id,patient_id,facility_id,created_by,created_by_membership_id,clock_timestamp(),80
    from ehr.encounters where id='a7000000-0000-4000-8000-000000000002';
    insert into ehr.lab_requests(encounter_id,patient_id,facility_id,created_by,created_by_membership_id,test_code_system,test_code,test_display,status)
    select id,patient_id,facility_id,created_by,created_by_membership_id,'synthetic','synthetic-test','Synthetic investigation','active'
    from ehr.encounters where id='a7000000-0000-4000-8000-000000000002';
    insert into ehr.lab_requests(encounter_id,patient_id,facility_id,created_by,created_by_membership_id,test_code_system,test_code,test_display,status)
    select id,patient_id,facility_id,created_by,created_by_membership_id,'synthetic','synthetic-retro','Retro status','active'
    from ehr.encounters where id='a7000000-0000-4000-8000-000000000002';
    insert into ehr.lab_requests(encounter_id,patient_id,facility_id,created_by,created_by_membership_id,test_code_system,test_code,test_display,status)
    select id,patient_id,facility_id,created_by,created_by_membership_id,null,null,'Synthetic name-only investigation','active'
    from ehr.encounters where id='a7000000-0000-4000-8000-000000000002';
    insert into ehr.lab_requests(encounter_id,patient_id,facility_id,created_by,created_by_membership_id,test_code_system,test_code,test_display,status)
    select id,patient_id,facility_id,created_by,created_by_membership_id,'synthetic','synthetic-kogboogun','Àrùn kògbóògùn test','active'
    from ehr.encounters where id='a7000000-0000-4000-8000-000000000002';
    insert into ehr.lab_requests(encounter_id,patient_id,facility_id,created_by,created_by_membership_id,test_code_system,test_code,test_display,status)
    select id,patient_id,facility_id,created_by,created_by_membership_id,'synthetic','synthetic-kanjamau','Gwajin \u0199anjamau','active'
    from ehr.encounters where id='a7000000-0000-4000-8000-000000000002';
    update ehr.encounters set status='completed',ended_at=clock_timestamp() where id='a7000000-0000-4000-8000-000000000002';commit;`);
  // The sensitive test list runs in PostgreSQL as written (the clinical owner's list of 7 Dec 2026, #258): a coded "Retro status" request is
  // left out by the patient query itself, and so is a test ordered by name only (both codes null), marked or not (a mark
  // releases a result, a request never: the clinical owner's call of 8 Dec 2026), and (round 2) a coded name with tone marks, "Àrùn
  // kògbóògùn test", and (its review) one with the Hausa hooked k, "Gwajin ƙanjamau".
  const {PATIENT_EVIDENCE_QUERY}=require('../dist/ehr/patient-records/patient-evidence.query.js');
  const investigations=(await database.withPatientTransaction(await records.authorizeSelf(request),'synthetic-sensitive-names',client=>
    client.query(PATIENT_EVIDENCE_QUERY,[a,'','']))).rows.filter(r=>r.kind==='investigation').map(r=>r.title);
  assert.deepEqual(investigations,['Synthetic investigation'],'A sensitive name and a name-only test are left out by the patient query');
  snapshot=await evidence.snapshot(request);
  assert.deepEqual(snapshot.records.filter(r=>r.kind==='investigation').map(r=>r.title),['Synthetic investigation']);
  // Ola's call 3 for round 3: a diagnosis typed "Cutar kanjamau" (HIV in Hausa) reaches the policy from the patient query
  // and is withheld there, as the condition list now reads kanjamau.
  const diagnoses=(await database.withPatientTransaction(await records.authorizeSelf(request),'synthetic-sensitive-diagnosis',client=>
    client.query(PATIENT_EVIDENCE_QUERY,[a,'','']))).rows.filter(r=>r.kind==='diagnosis').map(r=>r.title);
  assert.ok(diagnoses.includes('Cutar kanjamau'),'The patient query reads the kanjamau diagnosis');
  assert.deepEqual(snapshot.records.filter(r=>r.kind==='diagnosis').map(r=>r.title).filter(t=>/kanjamau/i.test(t)),[],
    'A kanjamau diagnosis is withheld');
  for(const kind of ['prescription','diagnosis','vital','investigation'])assert.ok(snapshot.records.some(r=>r.kind===kind),kind+' adapter available to restricted patient context');
  const denied=await database.withPatientTransaction(await records.authorizeSelf(request),'synthetic-forbidden-clinical-write',client=>
    client.query("update ehr.prescriptions set status='cancelled' where patient_id=$1",[a]));
  assert.equal(denied.rowCount,0,'Patient self cannot mutate clinician prescriptions');
  // Where each fact came from (owner decision 25), set by the server from the record itself: a note read from
  // a scanned paper record (its first revision is the OCR import's, and the patient session cannot read the
  // facility's OCR provenance row), a health worker's own note and orders, the patient's imported report.
  const scannedNote='a8000000-0000-4000-8000-000000000009';
  await preparedBatch(admin,`begin;select set_config('app.actor_subject','synthetic:self:3',true),
    set_config('app.membership_id','a6000000-0000-4000-8000-000000000001',true),
    set_config('app.facility_id','a4000000-0000-4000-8000-000000000002',true),
    set_config('app.correlation_id','synthetic-scanned-note',true),set_config('app.purpose_of_use','direct-care',true),
    set_config('app.change_reason','Synthetic scanned note',true);
    insert into ehr.clinical_notes(id,encounter_id,patient_id,facility_id,created_by,created_by_membership_id,note_type,title,status,
      current_revision_no,signed_at,signed_by)
    select '${scannedNote}',encounter_id,patient_id,facility_id,created_by,created_by_membership_id,'historical-record','Synthetic scanned record',
      'signed',1,clock_timestamp(),created_by from ehr.clinical_notes where id='a8000000-0000-4000-8000-000000000001';
    insert into ehr.clinical_note_revisions(clinical_note_id,patient_id,facility_id,revision_no,content,change_reason,created_by,created_by_membership_id)
    select id,patient_id,facility_id,1,'Synthetic scanned content','OCR import from human-validated source evidence',created_by,created_by_membership_id
    from ehr.clinical_notes where id='${scannedNote}';commit;`);
  snapshot=await evidence.snapshot(request);
  const originOf=(kind,id)=>snapshot.records.find(r=>r.kind===kind&&(!id||r.id===id))?.origin;
  assert.equal(originOf('note',scannedNote),'scanned_paper','A note read from a scanned paper record says so to the patient');
  assert.equal(originOf('note','a8000000-0000-4000-8000-000000000001'),'health_worker','A health worker\'s amended note');
  for(const kind of ['prescription','diagnosis','vital','investigation'])assert.equal(originOf(kind),'health_worker',kind+' recorded by a health worker');
  assert.equal(originOf('import',importId),'patient','A patient-provided import is the patient\'s');
  assert.equal(originOf('import_version',priorVersion),'patient');
  assert.equal(originOf('profile'),'health_id_profile');
  // The origin is outside the content and hash, so saved bindings and stored vectors stay current.
  const scanned=snapshot.records.find(r=>r.id===scannedNote);
  assert.ok(!scanned.content.includes('scanned_paper')&&!('originHint' in scanned));
  // Records the patient added (0185): 2,500 of them, more than a read takes in all. They are read last, so the
  // prescriptions and vitals stay; a withdrawn one and another patient's never come. Written as the disposable
  // cluster's superuser with triggers off: a patient adds at most 30 a day.
  await preparedBatch(admin,`begin;set local session_replication_role=replica;
    insert into ehr.patient_entries(id,patient_id,kind,title,occurred_on,created_by_account_id,request_sha256)
    select md5('synthetic-added-'||n)::uuid,$1,'other','Synthetic added record '||n,date '2015-01-01'+n,$2,repeat('a',64) from generate_series(1,2500) n;
    insert into ehr.patient_entries(id,patient_id,kind,title,occurred_on,created_by_account_id,request_sha256,status,withdrawn_at,row_version)
    values('00000000-0000-4000-8000-000000000001',$1,'other','Synthetic withdrawn record',date '2015-01-01',$2,repeat('a',64),'withdrawn',clock_timestamp(),2);
    insert into ehr.patient_entries(id,patient_id,kind,title,occurred_on,created_by_account_id,request_sha256)
    values('00000000-0000-4000-8000-000000000002',$3,'other','Synthetic record of another patient',date '2015-01-01',$4,repeat('a',64));commit;`,[a,accountA,b,accountB]);
  const before=snapshot.records.filter(r=>r.kind!=='profile').map(r=>[r.kind,r.id,r.hash]);
  snapshot=await evidence.snapshot(request);
  const read=snapshot.records.filter(r=>r.kind!=='profile');
  assert.deepEqual(read.slice(0,before.length).map(r=>[r.kind,r.id,r.hash]),before,'The other records come first, all of them, unchanged');
  for(const kind of ['prescription','vital'])assert.ok(before.some(([k])=>k===kind),kind+' read beside 2,500 added records');
  const addedRecords=read.slice(before.length);
  assert.ok(addedRecords.length>1900&&addedRecords.every(r=>r.kind==='patient_entry'&&r.title.startsWith('Synthetic added record ')),'Then the active records this patient added');
  assert.equal(snapshot.coverage.complete,false,'Some added records did not fit, and the coverage says so');
  const {staffChatRuntimeChecks}=await import('./staff-chat-runtime-checks.mjs');
  await staffChatRuntimeChecks({admin,runtime,patientA:a,patientB:b,staffAccount});
  // A busy laboratory's work list: over 1,000 work items, read as lab-api reads it, within its 15-second limit.
  const {labWorkListRuntimeChecks}=await import('./lab-work-list-runtime-checks.mjs');
  const labWorkList=await labWorkListRuntimeChecks({admin,connect,password});
  // A corrected result keeps its hold: the patient's page, the clinicians' list and ehr-api's policy against the rule,
  // over some hundreds of made-up results.
  const {labResultHoldRuntimeChecks}=await import('./lab-result-hold-runtime-checks.mjs');
  const labResultHold=await labResultHoldRuntimeChecks({admin});
  console.log(JSON.stringify({passed:true,restricted_login:true,legacy_checks:15,labWorkList,labResultHold,
    evidence_checks:['typed imports','patient-reported provenance','draft exclusion','cross-patient vectors','restricted Lab released results',
      'Lab results from finished visits only','discussed mark on sensitive and critical results','QA Hospital marks and QA Patient One\'s chat (A5)',
      'staff Lab patient and facility isolation','exact result invalidation','2,500 added records leave out no other record','server-set record origin','sensitive and name-only requests withheld',
      'Lab results withheld by value text, specimen, unit, reference range, name and no code until marked discussed',
      'a result #426 holds back released once marked discussed','reference ranges read without the pregnancy words',
      'a kanjamau diagnosis withheld','antenatal panel and pregnancy test ranges withheld',
      'the clinician\'s list offers a result held back only by its own text, exactly when the patient\'s page holds it back',
      'the clinician\'s list reads the version it lists, released or not the latest',
      'a corrected result keeps its hold: the page, the list and ehr-api\'s policy agree over many made-up results',
      'a merged record\'s held result: found and marked on the kept record\'s chart, never on the kept patient\'s page, withdrawn by the undo'],
    conversation_checks:['bounded context','patient isolation','clear generation','current source bindings','stale inherited reply withheld'],customer_data:false}));
} finally {
  await runtime?.end().catch(()=>{}); await admin?.end().catch(()=>{});
  if(started) docker('rm','-f',container);
}
