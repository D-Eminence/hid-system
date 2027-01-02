#!/usr/bin/env node
// Called by the private synthetic migration rehearsal, never an external DB.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { createCipheriv, randomBytes, randomUUID } from 'node:crypto';
import { resolve, join } from 'node:path';
const service = resolve(import.meta.dirname, '..');
const require = createRequire(join(service, 'package.json'));
const socket = process.env.PGHOST;
assert(process.env.NODE_ENV === 'test' && socket?.startsWith('/tmp/hid-tuf-migration.')
  && process.env.PGDATABASE === 'hid_rehearsal', 'Only the owned synthetic rehearsal is supported');
// Synthetic keys of this run: a patient's phone, as sign-up stores it, and its lookup.
const phoneKey = randomBytes(32);
Object.assign(process.env, { NIN_ENCRYPTION_KEY_B64: phoneKey.toString('base64'), NIN_KEY_VERSION: 'local-v1',
  CONTACT_LOOKUP_HMAC_KEY_B64: randomBytes(32).toString('base64') });
require('ts-node').register({ project: join(service, 'tsconfig.json'), transpileOnly: true });
require('reflect-metadata');
const { Pool } = require('pg');
const { OtpService } = require(join(service, 'src/auth/otp.service.ts'));
const { LocalAuthProvider } = require(join(service, 'src/auth/local-auth.provider.ts'));
const { clearLoginAttempts, LoginAttemptsService } = require(join(service, 'src/auth/login-attempts.service.ts'));
const { createContactLookupHmac } = require(join(service, 'src/identity/contact-lookup.ts'));
const pool = new Pool({ host: socket, user: process.env.PGUSER, database: process.env.PGDATABASE, max: 20 });
let delivered;
// B1: a reset also sends the patient-named code email and, once completed, "password updated".
let passwordUpdated = 0;
const notification = {
  deliver: async input => { delivered=input;return { outcome:'accepted',provider:'ses' }; },
  deliverPasswordResetCode: async input => { delivered=input;return { outcome:'accepted',provider:'ses' }; },
  deliverPasswordUpdated: async () => { passwordUpdated += 1;return { outcome:'accepted',provider:'ses' }; },
  // 0095's (B4) and 0096's (B5) emails: no service this verifier builds calls them; stubbed so a wiring change cannot reach the network.
  deliverPatientShareInvitation: async () => ({ outcome:'accepted',provider:'ses' }),
  deliverShareReceived: async () => ({ outcome:'accepted',provider:'ses' }),
  deliverRecordAccessAlert: async () => ({ outcome:'accepted',provider:'ses' }),
  deliverAccountDeletionNotice: async () => ({ outcome:'accepted',provider:'ses' }),
  // 0097's (B6) web push: no service this verifier builds sends one; stubbed for the same reason.
  deliverWebPush: async () => ({ outcome:'accepted' }),
};
const database = {
  query: async (sql, values) => {
    const client=await pool.connect();
    try { await client.query('begin');await client.query('set local role hid_identity_api_runtime');
      const result=await client.query(sql,values);await client.query('commit');return result;
    } catch(error){await client.query('rollback');throw error;}finally{client.release();}
  },
  withSystemTransaction: async (correlation, operation) => {
    const client=await pool.connect();
    try {await client.query('begin');await client.query('set local role hid_identity_api_runtime');
      await client.query("select set_config('app.actor_subject','system:auth',true),set_config('app.correlation_id',$1,true)",[correlation]);
      const result=await operation(client);await client.query('commit');return result;
    } catch(error){await client.query('rollback');throw error;}finally{client.release();}
  },
};
const otp=new OtpService(database,notification);
const id=randomUUID();
const email=`synthetic-${id}@example.invalid`;
try {
  await pool.query("insert into auth.accounts(id,subject,email,status) values($1,$2,$3,'active')",[id,`synthetic:otp-runtime:${id}`,email]);
  const started=await otp.start({identifier:email,purpose:'PASSWORD_RESET',remoteIp:'192.0.2.219',correlationId:'otp-runtime-start-001'});
  assert.equal(delivered.challengeId,started.challengeId);
  assert.match(delivered.code,/^\d{6}$/);
  const verified=await otp.verify({challengeId:started.challengeId,purpose:'PASSWORD_RESET',code:delivered.code,correlationId:'otp-runtime-verify-001'});
  const completion={challengeId:started.challengeId,purpose:'PASSWORD_RESET',verificationToken:verified.verificationToken,newPassword:'Synthetic-Recovery-Password-2026',correlationId:'otp-runtime-complete-001'};
  // A very common password is refused without using up the verified code: the same one completes just below.
  await assert.rejects(otp.complete({...completion,newPassword:'Password1'}),error=>error.code==='PASSWORD_TOO_COMMON'&&error.getStatus()===400);
  const concurrent=await Promise.allSettled([otp.complete(completion),otp.complete(completion)]);
  assert.equal(concurrent.filter(result=>result.status==='fulfilled').length,1,'Only one concurrent completion may succeed');
  const denial=concurrent.find(result=>result.status==='rejected');
  assert.equal(denial.reason.code,'OTP_INVALID_OR_EXPIRED');
  const current=(await pool.query('select password_hash,password_algorithm,token_version::integer from auth.accounts where id=$1',[id])).rows[0];
  assert.equal(current.token_version,2);assert.equal(current.password_algorithm,'argon2id');
  assert(await require('argon2').verify(current.password_hash,completion.newPassword));
  assert.equal((await pool.query("select count(*)::integer as n from audit.events where actor_account_id=$1 and action='auth.otp.recovery.completed'",[id])).rows[0].n,1);
  // The confirmation is best-effort and runs after the answer: wait for it, briefly.
  for (let wait=0; passwordUpdated===0 && wait<40; wait+=1) await new Promise(done=>setTimeout(done,50));
  assert.equal(passwordUpdated,1,'One "password updated" email per completed reset');
  const disabledId=randomUUID(), disabledEmail=`synthetic-${disabledId}@example.invalid`;
  await pool.query("insert into auth.accounts(id,subject,email,status) values($1,$2,$3,'active')",
    [disabledId,`synthetic:otp-disabled:${disabledId}`,disabledEmail]);
  const pending=await otp.start({identifier:disabledEmail,purpose:'PASSWORD_RESET',remoteIp:'192.0.2.221',correlationId:'otp-disable-start-001'});
  const proof=await otp.verify({challengeId:pending.challengeId,purpose:'PASSWORD_RESET',code:delivered.code,correlationId:'otp-disable-verify-001'});
  await pool.query("update auth.accounts set status='disabled',token_version=token_version+1,row_version=row_version+1 where id=$1",[disabledId]);
  const disabledCompletion={...completion,challengeId:pending.challengeId,verificationToken:proof.verificationToken,correlationId:'otp-disable-complete-001'};
  await assert.rejects(otp.complete(disabledCompletion),error=>error.code==='OTP_INVALID_OR_EXPIRED');
  assert.equal((await pool.query('select status from auth.accounts where id=$1',[disabledId])).rows[0].status,'disabled');
  await pool.query("update auth.accounts set status='active',token_version=token_version+1,row_version=row_version+1 where id=$1",[disabledId]);
  await assert.rejects(otp.complete(disabledCompletion),error=>error.code==='OTP_INVALID_OR_EXPIRED');
  // Sign-in is locked for a patient by email, Health ID and phone together; the new password of a reset signs in by each at once.
  const attempts=new LoginAttemptsService(database), local=new LocalAuthProvider(database,attempts);
  const patientAccount=randomUUID(), patientId=randomUUID(), enrollmentId=randomUUID();
  const patientEmail=`synthetic-${patientAccount}@example.invalid`, hid='HID-RUNTMERST', phone='+2348030000417';
  const forgotten='Synthetic-Forgotten-Password-2026', phoneLookup=createContactLookupHmac('phone',phone), emailLookup=createContactLookupHmac('email',patientEmail);
  const nonce=randomBytes(12), cipher=createCipheriv('aes-256-gcm',phoneKey,nonce);
  cipher.setAAD(Buffer.from(`identity:public-patient-enrollment:${enrollmentId}:phone`));
  const phoneCiphertext=Buffer.concat([Buffer.from([1]),nonce,cipher.update(phone,'utf8'),cipher.final(),cipher.getAuthTag()]);
  await pool.query("insert into auth.accounts(id,subject,email,display_name,status,password_hash,password_algorithm,email_verified_at) values($1,$2,$3,'Synthetic patient','active',$4,'argon2id',clock_timestamp())",
    [patientAccount,`synthetic:otp-patient:${patientAccount}`,patientEmail,await require('argon2').hash(forgotten,{type:require('argon2').argon2id})]);
  await pool.query("insert into identity.patients(id,account_id,hid_code,first_name,last_name,full_name,status,phone_e164_ciphertext,phone_lookup_hmac,contact_key_version) values($1,$2,$3,'Runtime','Reset','Runtime Reset','active',$4,$5,'local-v1')",
    [patientId,patientAccount,hid,phoneCiphertext,phoneLookup]);
  await pool.query(`insert into identity.public_patient_enrollments(id,profile_ciphertext,profile_sha256,key_version,request_hmac,token_hmac,state,
      contact_channel,contact_hmac,contact_ciphertext,contact_lookup_hmac,contact_verified_at,patient_id,account_id,activated_at,
      signup_email_lookup_hmac,signup_phone_lookup_hmac,signup_phone_ciphertext)
    values($1,$2,$3,'local-v1',$3,$4,'active','email',$5,$2,$5,clock_timestamp(),$6,$7,clock_timestamp(),$5,$8,$9)`,
    [enrollmentId,randomBytes(40),randomBytes(32).toString('hex'),randomBytes(32).toString('hex'),emailLookup,patientId,patientAccount,phoneLookup,phoneCiphertext]);
  const names=[patientEmail,hid,phone];
  const signIn=(name,password)=>local.authenticate(name,password,'patient','otp-runtime-sign-in-001').then(found=>found.accountId,error=>error.message);
  const signIns=async password=>{const answers=[];for(const name of names)answers.push(await signIn(name,password));return answers;};
  const counters=async()=>(await pool.query('select failure_count,window_started_at,locked_until,locked_until>clock_timestamp() as locked from auth.login_attempts where principal_hmac=any($1) order by principal_hmac',
    [[local.personHash(patientAccount),...names.map(name=>local.lockoutKey(name,'patient').principalHmac)]])).rows;
  assert.deepEqual(await signIns(forgotten),[patientAccount,patientAccount,patientAccount]);
  for (let attempt=0; attempt<5; attempt+=1) assert.equal(await signIn(phone,`wrong-${attempt}`),'Invalid credentials');
  // The first of the five is now over 15 minutes old, the lock is not: a try, right or wrong, changes nothing about it.
  await pool.query("update auth.login_attempts set window_started_at=window_started_at-interval '16 minutes' where principal_hmac=any($1)",
    [[local.personHash(patientAccount),local.lockoutKey(phone,'patient').principalHmac]]);
  const locked=await counters();
  assert.deepEqual(locked.map(row=>[row.failure_count,row.locked]),[[5,true],[5,true]]);
  assert.deepEqual(await signIns('wrong-again'),names.map(()=>'Invalid credentials'));
  assert.deepEqual(await signIns(forgotten),names.map(()=>'Invalid credentials'),'Five wrong tries by phone lock all three names');
  const after=await counters();
  assert.deepEqual(after.filter(row=>row.locked),locked,'A try made while sign-in is locked changes no locked counter');
  assert.deepEqual(after.filter(row=>!row.locked).map(row=>row.failure_count),[2,2],'It counts for the name it was made with, a right password too');
  const lost=await otp.start({identifier:patientEmail,purpose:'PASSWORD_RESET',remoteIp:'192.0.2.222',correlationId:'otp-locked-start-001'});
  const found=await otp.verify({challengeId:lost.challengeId,purpose:'PASSWORD_RESET',code:delivered.code,correlationId:'otp-locked-verify-001'});
  await otp.complete({...completion,challengeId:lost.challengeId,verificationToken:found.verificationToken,correlationId:'otp-locked-complete-001'});
  assert.deepEqual(await counters(),[],'A completed reset clears the counters of the account');
  assert.deepEqual(await signIns(completion.newPassword),[patientAccount,patientAccount,patientAccount],'The new password signs in by every name at once');
  // A try on a counter that is open, while a reset is between its two deletes: neither waits for the other in a circle.
  const crossing=['a','b'].map(letter=>letter.repeat(64)), pepperVersion=Number(process.env.AUTH_LOGIN_PEPPER_VERSION ?? 1);
  await pool.query(`insert into auth.login_attempts(principal_hmac,pepper_version,failure_count,window_started_at,locked_until,last_failed_at)
    values($1,$3,5,clock_timestamp(),clock_timestamp()+interval '10 minutes',clock_timestamp()),($2,$3,1,clock_timestamp(),null,clock_timestamp())`,[...crossing,pepperVersion]);
  let tried;
  await database.withSystemTransaction('otp-crossing-clear-001',client=>clearLoginAttempts({query:async(...statement)=>{
    const result=await client.query(...statement);
    if(!tried){tried=attempts.settle(crossing,true).catch(error=>error.message);await Promise.race([tried,new Promise(done=>{setTimeout(done,400);})]);}
    return result;
  }},crossing,pepperVersion));
  assert.equal(await tried,'locked','A try beside a reset is decided');
  assert.equal((await pool.query('select count(*)::int as count from auth.login_attempts where principal_hmac=any($1)',[crossing])).rows[0].count,0,'The reset clears its counters');
  // Twelve wrong tries at once are decided one by one, also where the database's own default is a stricter isolation level.
  const strict=new Pool({ host: socket, user: process.env.PGUSER, database: process.env.PGDATABASE, max: 12, options: '-c default_transaction_isolation=serializable' });
  try {
    const together=new LoginAttemptsService({query:text=>strict.query(text)});
    const outcomes=await Promise.all(Array.from({length:12},()=>together.settle(['c'.repeat(64)],false).catch(error=>error.message)));
    assert.deepEqual(outcomes.sort(),[...Array(7).fill('locked'),...Array(5).fill('wrong')]);
  } finally { await strict.end(); }
  await pool.query('delete from auth.login_attempts where principal_hmac=$1',['c'.repeat(64)]);
  // Later database suites count the enrollments they find.
  await pool.query('delete from identity.public_patient_enrollments where id=$1',[enrollmentId]);
  const unknownIdentifier=`absent-${randomUUID()}@example.invalid`;
  const rate=await Promise.allSettled(Array.from({length:8},()=>otp.start({identifier:unknownIdentifier,purpose:'PASSWORD_RESET',remoteIp:'192.0.2.220',correlationId:'otp-runtime-rate-001'})));
  assert.equal(rate.filter(result=>result.status==='fulfilled').length,5,'Exactly five concurrent first-bucket requests may be accepted');
  assert.equal(rate.filter(result=>result.status==='rejected'&&result.reason.code==='OTP_RATE_LIMITED').length,3);
  process.stdout.write(JSON.stringify({status:'passed',scope:'local-synthetic-only',role:'hid_identity_api_runtime',otp_start_verify_complete:'passed',provider:'test-double-no-delivery',concurrent_completion_successes:1,concurrent_completion_denials:1,argon2_password_verified:true,common_password_refused_code_kept:true,semantic_audit_count:1,password_updated_email_requested:1,locked_sign_in_unchanged_by_tries:true,reset_unlocks_every_name:true,try_beside_a_reset_decided:true,tries_at_once_under_a_stricter_default:'five_wrong_then_locked',disabled_after_verification_denied:true,reenabled_old_challenge_denied:true,concurrent_rate_allowed:5,concurrent_rate_denied:3})+'\n');
} finally { await pool.end(); }
