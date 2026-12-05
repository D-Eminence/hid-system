import { Injectable } from '@nestjs/common';
import { IdentityApiClient,IdentityApiProblem } from '@hid/api-client';
import { AuditService } from '../audit/audit.service';
import { LabWorkloadIdentityService } from '../auth/lab-workload-identity.service';
import { getEnvironment } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { DomainProblem } from '../common/problem';
import type { PoolClient } from 'pg';
import { requireRequestContext } from '../common/request-context';
import type { HidRequest } from '../common/request-context';

// Staff chat: every released current version, with the correction reason.
export const STAFF_LAB_QUERY = `select r.id, r.current_version::text||':'||rel.id::text version,t.name title,
 rel.released_at as "recordedAt",s.collected_at as "effectiveAt",
 jsonb_build_object('test',t.name,'codeSystem',t.code_system,'code',t.code,
 'specimen',s.specimen_type,'resultType',v.result_type,'numericValue',v.numeric_value::text,
 'textValue',v.text_value,'unit',v.unit,'referenceRange',v.reference_range,'recordedFlag',v.abnormal_flag,
 'revisionKind',v.revision_kind,'correctionReason',v.correction_reason,
 'collectedAt',s.collected_at,'releasedAt',rel.released_at,'verification','exact-version manually verified and released') fields
 from lab.results r join lab.result_revisions v on v.result_id=r.id and v.version=r.current_version
 and v.patient_id=r.patient_id and v.facility_id=r.facility_id
 join lab.result_releases rel on rel.result_id=r.id and rel.result_version=r.current_version
 and rel.patient_id=r.patient_id and rel.facility_id=r.facility_id
 join lab.result_verifications ver on ver.id=rel.verification_id and ver.result_id=r.id and ver.result_version=r.current_version
 and ver.patient_id=r.patient_id and ver.facility_id=r.facility_id
 join lab.test_executions e on e.id=r.execution_id and e.patient_id=r.patient_id and e.facility_id=r.facility_id
 join lab.work_item_requested_tests t on t.id=e.requested_test_id and t.patient_id=r.patient_id and t.facility_id=r.facility_id
 join lab.specimens s on s.id=e.specimen_id and s.patient_id=r.patient_id and s.facility_id=r.facility_id
 where r.patient_id=$1 and r.id::text>$2 and not exists(select 1 from lab.result_invalidations i
 where i.result_id=r.id and i.result_version=r.current_version and i.patient_id=r.patient_id)
 order by r.id::text limit 201`;

/*
 * Sensitive tests (S4), left out of the patient's own chat until a clinician
 * has discussed them. A constant default list for Ola to approve; it matches
 * SENSITIVE_TEST_FRAGMENTS in ehr-api's patient-evidence.policy.ts, which
 * filters the same names again. No value from a request is interpolated.
 * SENSITIVE_LOINC_CODES (identical to ehr-api's) are left out when the code
 * system is LOINC, whatever the name: HIV 1+2 Ab/Ag and HIV 1 Ab, HIV 1 RNA
 * viral load, CD4 count, HBsAg, HCV Ab, hCG, PSA, AFP, CEA and CA-125. The
 * code system is LOINC by name or URL, or by its OID (LOINC_SYSTEM_SQL_PATTERN,
 * identical to ehr-api's).
 */
export const SENSITIVE_TEST_SQL_PATTERN = '(^|[^a-z0-9])(?:'+[
  'hiv[a-z0-9]*','aids','rvs','retrovir[a-z]*','cd[ -]?4[a-z0-9]*','viral[ -]?loads?',
  'hepatitis','hbsag','hbeag','anti[ -]?hbc','hbc[ -]?ab','hbv[a-z]*','hcv[a-z]*',
  'syphili[a-z]*','vdrl','rpr','tpha','treponem[a-z]*','chlamydi[a-z]*','gonorr[a-z]*','gonococc[a-z]*',
  'herpes','hsv[a-z0-9]*','trichomon[a-z]*','sti','std',
  'b?hcg','pregnan[a-z]*','upt',
  'psa','afp','cea','ca[ .-]?125','ca[ .-]?19[ .-]?9','ca[ .-]?15[ .-]?3','tumou?r[ -]?markers?',
  'biops[a-z]*','histolog[a-z]*','histopath[a-z]*','cytolog[a-z]*','pap','pap[ -]?smears?',
  'karyotyp[a-z]*','brca[0-9]*','genetic[a-z]*','genotyp[a-z]*',
  'phq[ -]?[0-9]*','gad[ -]?[0-9]+','psych[a-z]*',
  'vl','hb[ -]?electrophoresis','ha?emoglobin[ -]?electrophoresis',
  'prostate[ -]specific','[a-z]*fetoprotein','carcinoembryonic','cancer[ -]?(?:ag|antigen)','chorionic','choriogonadotrop[a-z]*',
  'human[ -]*immuno[ -]*deficiency','hep[ .-]*[bc](?:[ .-]*[sec])?(?:[ .-]*a[gb])?','hbs[ -]?ag','h[ .]+i[ .]+v',
].join('|')+')($|[^a-z0-9])';
export const SENSITIVE_LOINC_CODES=[
  '75622-1','56888-1','7917-8','68961-2','20447-9','24467-3','5196-1','5195-3','16128-1','13955-0',
  '2106-3','21198-7','2119-6','2857-1','35741-8','1834-1','19176-1','2039-6','10334-1',
  '7918-6','29893-5','31201-7','5221-7','10351-5','25836-8','2118-8','19080-2',
] as const;
export const LOINC_SYSTEM_SQL_PATTERN='(loinc|(^|[^0-9.])2[.]16[.]840[.]1[.]113883[.]6[.]1($|[^0-9.]))';
/** Codes hold only digits and a hyphen, so the quoted list cannot break out of the SQL. */
export const SENSITIVE_LOINC_SQL_LIST=SENSITIVE_LOINC_CODES.map(code=>`'${code}'`).join(',');

/*
 * The patient's own released results. The latest release of each result is
 * found first. When it is the current version, the row is as staff see it,
 * less the lab's correction reason. When a correction is pending (the current
 * version is not released yet), the patient gets a placeholder that says the
 * lab is correcting the result and carries no value. A result whose current or
 * last released version was entered in error is left out.
 *
 * "Discussed with the patient" (0179; owner Q24): lab.patient_self_result_gates
 * gives, for each of the patient's results among the ids it is given, its last
 * released version, whether its visit is finished and whether a clinician's
 * mark is active on that version. Only results from a finished visit are read
 * (D-F: a completed encounter that is not an Imported paper records visit, a
 * request that is active, on hold or completed, and a route that did not end
 * wrong_patient or entered_in_error). A gated result (a sensitive test by the
 * list above, by name or LOINC code, or a critical result, both judged on the
 * last released version `v`) is read only while that version is marked
 * discussed; a mark changes only whether a gated result is read, never which
 * results are gated. `_discussed` tells ehr-api's policy so, which strips it.
 * Before 0179 is applied the gate function does not exist and this query
 * fails, so the patient chat treats Lab as unavailable (0179's release order).
 * The staff query is unchanged and keeps full access.
 *
 * The page is bounded (Ola's call S2): the gate runs for the page's
 * candidates only, never for every result of the patient. One statement takes
 * the next $3 candidates after $2 (r.id::text order, as before: the results
 * that pass every other condition), runs the gate once for their ids, and
 * answers the ones it lets through (`shown`), with `scanned` (how many
 * candidates it took) and `last_key` (the last one's sort key) on every row; a
 * batch that lets none through answers one row of nulls with the two. Each
 * step from a result to its release, revision, verification, execution, test
 * and specimen is a lookup by its key (limit 1: each is a unique key), so the
 * work follows the batch, not the patient's history. readPatientLabPage takes
 * batches until the page has its 201 rows or the candidates run out; the page,
 * its order and its rows are exactly those of the one statement before it.
 */
export const PATIENT_SELF_LAB_QUERY = `with page as materialized (select r.id,
 case when rel.result_version=r.current_version then r.current_version::text||':'||rel.id::text
 else r.current_version::text||':pending:'||rel.id::text end version,t.name title,
 rel.released_at as "recordedAt",s.collected_at as "effectiveAt",
 case when rel.result_version=r.current_version then jsonb_build_object('test',t.name,'codeSystem',t.code_system,'code',t.code,
 'specimen',s.specimen_type,'resultType',v.result_type,'numericValue',v.numeric_value::text,
 'textValue',v.text_value,'unit',v.unit,'referenceRange',v.reference_range,'recordedFlag',v.abnormal_flag,
 'revisionKind',v.revision_kind,
 'collectedAt',s.collected_at,'releasedAt',rel.released_at,'verification','exact-version manually verified and released')
 else jsonb_build_object('test',t.name,'codeSystem',t.code_system,'code',t.code,'specimen',s.specimen_type,
 'collectedAt',s.collected_at,'correctionPending',true,'status','The lab is correcting this result.') end fields,
 r.sort_key,rel.result_version released_version,
 (coalesce(t.name,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'
 or (btrim(coalesce(t.code_system,'')) ~* '${LOINC_SYSTEM_SQL_PATTERN}' and btrim(coalesce(t.code,'')) in (${SENSITIVE_LOINC_SQL_LIST}))
 or v.abnormal_flag='critical_candidate') gated
 from (select r.id,r.current_version,r.execution_id,r.patient_id,r.facility_id,r.id::text sort_key from lab.results r
 where r.patient_id=$1 and r.id::text>$2 order by r.id::text) r
 join lateral(select x.id,x.result_version,x.released_at,x.verification_id from lab.result_releases x
 where x.result_id=r.id and x.patient_id=r.patient_id and x.facility_id=r.facility_id
 order by x.result_version desc limit 1) rel on true
 join lateral(select v.result_type,v.numeric_value,v.text_value,v.unit,v.reference_range,v.abnormal_flag,v.revision_kind
 from lab.result_revisions v where v.result_id=r.id and v.version=rel.result_version
 and v.patient_id=r.patient_id and v.facility_id=r.facility_id limit 1) v on true
 join lateral(select 1 from lab.result_verifications ver where ver.id=rel.verification_id and ver.result_id=r.id
 and ver.result_version=rel.result_version and ver.patient_id=r.patient_id and ver.facility_id=r.facility_id limit 1) ver on true
 join lateral(select e.requested_test_id,e.specimen_id from lab.test_executions e
 where e.id=r.execution_id and e.patient_id=r.patient_id and e.facility_id=r.facility_id limit 1) e on true
 join lateral(select t.name,t.code_system,t.code from lab.work_item_requested_tests t
 where t.id=e.requested_test_id and t.patient_id=r.patient_id and t.facility_id=r.facility_id limit 1) t on true
 join lateral(select s.specimen_type,s.collected_at from lab.specimens s
 where s.id=e.specimen_id and s.patient_id=r.patient_id and s.facility_id=r.facility_id limit 1) s on true
 where not exists(select 1 from lab.result_invalidations i
 where i.result_id=r.id and i.result_version=r.current_version and i.patient_id=r.patient_id)
 and not exists(select 1 from lab.result_invalidations i
 where i.result_id=r.id and i.result_version=rel.result_version and i.patient_id=r.patient_id)
 order by r.sort_key limit $3),
 g as materialized (select g.result_id,g.released_version,g.finished_visit,g.discussed
 from lab.patient_self_result_gates($1,array(select page.id from page)) g)
 select shown.id,shown.version,shown.title,shown."recordedAt",shown."effectiveAt",shown.fields,batch.scanned,batch.last_key
 from (select count(*)::integer scanned,max(page.sort_key) last_key from page) batch
 left join lateral(select page.id,page.version,page.title,page."recordedAt",page."effectiveAt",
 page.fields||jsonb_build_object('_discussed',g.discussed) fields,page.sort_key
 from page join g on g.result_id=page.id and g.released_version=page.released_version
 where g.finished_visit and (g.discussed or not page.gated)) shown on true
 order by shown.sort_key`;

const SENSITIVE_TEST=new RegExp(SENSITIVE_TEST_SQL_PATTERN,'i');
const LOINC_SYSTEM=new RegExp(LOINC_SYSTEM_SQL_PATTERN,'i');
const LOINC_CODES=new Set<string>(SENSITIVE_LOINC_CODES);
const text=(value:unknown)=>typeof value==='string'?value:'';
/** A facility's own test (0165): code system HID-FACILITY and the item's id, a UUID that means nothing. */
const FACILITY_ITEM_CODE=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/**
 * Whether a released result is held back from the patient chat until a
 * clinician marks it "Discussed with the patient" (0179, D-B): a sensitive
 * test or a critical result (abnormal flag critical_candidate), judged on the
 * last released version. The test is read as ehr-api's isSensitiveTest reads
 * it under 0165's rule (#347, which releases before 0179; until it is merged
 * this tree's ehr-api also reads a facility test's UUID code against the
 * names, so it holds back a superset, the safe direction), so every result
 * either service holds back can be marked:
 * the name, then the code against the same names (a name-only test, 0166, has
 * both codes null, read as '', so its name alone decides), except a facility
 * test's UUID code under HID-FACILITY, which is never read as a name ("cd4a"
 * in a UUID is not CD4), and a listed LOINC code under LOINC. The list is the
 * patient query's, unchanged; the patient query itself reads the name and the
 * LOINC code only, and ehr-api's policy reads the code again.
 */
export function isGatedLabResult(name:unknown,code:unknown,codeSystem:unknown,abnormalFlag:unknown):{sensitive:boolean;critical:boolean} {
  const facilityItemCode=text(codeSystem).trim().toUpperCase()==='HID-FACILITY'&&FACILITY_ITEM_CODE.test(text(code).trim());
  const sensitive=SENSITIVE_TEST.test(text(name))||(!facilityItemCode&&SENSITIVE_TEST.test(text(code)))
    ||(LOINC_SYSTEM.test(text(codeSystem).trim())&&LOINC_CODES.has(text(code).trim()));
  return {sensitive,critical:abnormalFlag==='critical_candidate'};
}

/** The patient's page: 200 records and the one more that says another page follows (as before 0179). */
export const PATIENT_LAB_PAGE_ROWS=201;
/**
 * Candidates the first statement takes: the page and about a tenth more, so a
 * page with a few results held back (gated and not marked, or from an
 * unfinished visit) needs no second statement, which would sort the patient's
 * results again.
 */
export const PATIENT_LAB_FIRST_BATCH=225;
/** The most candidates one statement takes (each costs a few milliseconds of row-level security). */
export const PATIENT_LAB_BATCH_MAX=1608;
export interface PatientLabRecord {id:string;version:string;title:string|null;recordedAt:Date|string|null;effectiveAt:Date|string|null;fields:Record<string,unknown>}
interface PatientLabBatchRow {id:string|null;version:string|null;title:string|null;recordedAt:Date|string|null;effectiveAt:Date|string|null;
  fields:Record<string,unknown>|null;scanned:number|string;last_key:string|null}
/**
 * The next statement's candidates: as many as the page still needs at the
 * rate the candidates so far were let through, with a quarter more and 8 to
 * spare (at least 32); twice as many as so far when none was let through.
 */
export function nextPatientLabBatch(needed:number,scanned:number,shown:number):number {
  const wanted=shown===0?scanned*2:Math.ceil(needed*scanned/shown*1.25)+8;
  return Math.min(PATIENT_LAB_BATCH_MAX,Math.max(32,wanted));
}
/**
 * The first 201 results after the cursor (r.id::text order) that the patient
 * may read: batches of candidates, each gated in the statement that reads it,
 * until the page is full or the candidates run out. A batch that took fewer
 * candidates than it asked for was the last. When nothing commits between the
 * batches, the page is exactly what one unbounded statement would give. Each
 * batch is its own READ COMMITTED statement, so a release or a mark committed
 * between two batches is seen by the later one only; every row is still gated
 * when it is read, so no gated row is shown early (the backend review of #404,
 * nit).
 */
export async function readPatientLabPage(client:{query:PoolClient['query']},patientId:string,cursor:string):Promise<PatientLabRecord[]> {
  const records:PatientLabRecord[]=[];
  let after=cursor,batch=PATIENT_LAB_FIRST_BATCH,scanned=0;
  for(;;) {
    const rows=(await client.query<PatientLabBatchRow>(PATIENT_SELF_LAB_QUERY,[patientId,after,batch])).rows;
    for(const {scanned:_scanned,last_key:_lastKey,...row} of rows) {
      if(row.id===null) continue;
      records.push(row as PatientLabRecord);
      if(records.length===PATIENT_LAB_PAGE_ROWS) return records;
    }
    const taken=Number(rows[0]?.scanned??0),lastKey=rows[0]?.last_key??null;
    if(taken<batch||lastKey===null) return records;
    scanned+=taken;after=lastKey;
    batch=nextPatientLabBatch(PATIENT_LAB_PAGE_ROWS-records.length,scanned,records.length);
  }
}

@Injectable()
export class PatientResultsService {
  private readonly identity:IdentityApiClient;
  constructor(private readonly database:DatabaseService,workload:LabWorkloadIdentityService,private readonly audit:AuditService) {
    this.identity=new IdentityApiClient({baseUrl:getEnvironment().IDENTITY_API_URL,caller:'lab-api',timeoutMs:5000,workloadHeaders:()=>workload.identityHeaders()});
  }
  async readStaff(request:HidRequest,patientId:string,cursor='') {
    if(cursor&&!/^[a-f0-9]{8}-[a-f0-9]{4}-[1-8][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(cursor))
      throw new DomainProblem(400,'INVALID_CURSOR','Invalid record cursor');
    if(request.actor?.kind==='patient'||!request.actor?.sessionId||!request.actor.permissions.includes('lab.result.released.read'))
      throw new DomainProblem(403,'PERMISSION_DENIED','Required Lab permission is missing');
    if(request.header('x-purpose-of-use')!=='direct-care') throw new DomainProblem(400,'PURPOSE_OF_USE_REQUIRED','Direct care is required');
    const context=requireRequestContext(request,'direct-care');
    const decision=await this.identity.authorizeStaffRecordRead(patientId,{
      correlationId:request.correlationId,facilityId:context.facilityId,purposeOfUse:'direct-care',
      authorization:context.authorization,cookie:context.userCookie,csrfToken:context.csrfToken,origin:context.origin,
    }).catch(error=>{if(error instanceof IdentityApiProblem)throw new DomainProblem(error.status,error.code??'PATIENT_ACCESS_DENIED',error.message);
      throw new DomainProblem(503,'IDENTITY_SERVICE_UNAVAILABLE','Patient authorization is unavailable');});
    if(!decision.allowed||decision.breakGlass||decision.patientId!==patientId||decision.facilityId!==context.facilityId
      ||decision.membershipId!==context.membershipId) throw new DomainProblem(403,'PATIENT_ACCESS_DENIED','Patient access is not authorized');
    return this.database.withTransaction(context,async client=>{
      const rows=(await client.query(STAFF_LAB_QUERY,[patientId,cursor])).rows;
      const records=rows.slice(0,200);
      await this.audit.recordWithClient(client,{correlationId:request.correlationId,actorType:'staff',actorSubject:context.actor.subject,
        actorAccountId:context.actor.accountId,actorMembershipId:context.membershipId,facilityId:context.facilityId,
        organizationId:context.actor.facility?.organizationId,patientId,action:'lab.staff.chat.released-results.read',
        resourceType:'released-result-collection',outcome:'success',purposeOfUse:'direct-care',details:{recordCount:records.length}});
      return {records,nextCursor:rows.length>200?records.at(-1)!.id:null};
    });
  }
  async read(request:HidRequest,cursor='') {
    if (cursor && !/^[a-f0-9]{8}-[a-f0-9]{4}-[1-8][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(cursor)) throw new DomainProblem(400,'INVALID_CURSOR','Invalid record cursor');
    const actor=request.actor;
    if (actor?.kind!=='patient'||!actor.patientId||!actor.sessionId) throw new DomainProblem(403,'PATIENT_SESSION_REQUIRED','An active patient session is required');
    const auth=await this.identity.authorizePatientSelf({correlationId:request.correlationId,
      authorization:request.header('authorization'),cookie:request.header('cookie'),origin:request.header('origin')})
      .catch(error=>{if(error instanceof IdentityApiProblem)throw new DomainProblem(error.status,error.code??'PATIENT_ACCESS_DENIED',error.message);
        throw new DomainProblem(503,'IDENTITY_SERVICE_UNAVAILABLE','Patient authorization is unavailable');});
    if(auth.patientId!==actor.patientId||auth.accountId!==actor.accountId||auth.subject!==actor.subject||auth.sessionId!==actor.sessionId)
      throw new DomainProblem(403,'PATIENT_ACCESS_DENIED','Patient authorization changed');
    return this.database.withPatientTransaction(auth,request.correlationId,async client=>{
      const rows=await readPatientLabPage(client,auth.patientId,cursor);
      const records=rows.slice(0,200);
      await this.audit.recordWithClient(client,{correlationId:request.correlationId,actorType:'patient',actorSubject:auth.subject,
        actorAccountId:auth.accountId,patientId:auth.patientId,action:'lab.patient.released-results.read',resourceType:'released-result-collection',
        outcome:'success',purposeOfUse:'patient-self',details:{recordCount:records.length}});
      return {records,nextCursor:rows.length>200?records.at(-1)!.id:null};
    });
  }
}
