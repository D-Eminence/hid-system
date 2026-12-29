// Called by the disposable full-schema rehearsal (test-patient-evidence-runtime.mjs). Everything here is written in one
// transaction and rolled back. Fictional data only: ids c18e..., .test addresses.
//
// A corrected lab result keeps its hold (0180, D-B, D-E): when any released version of a result was held, for any reason,
// its last released version needs a "Discussed with the patient" mark, though it is itself neither sensitive nor critical.
// Four places judge that, and nobody may be able to see, or have to look for, a result that the others judge otherwise:
//   the patient's page (lab-api's readPatientLabPage, in the patient's own session);
//   the clinicians' list (lab-api's ResultDiscussionsService.list, in a doctor's session);
//   ehr-api's own policy over what lab-api sends (patientEvidence);
//   the rule itself, written out here once more over the made-up versions (expected(), below), from the words of the
//   decision and not from the code.
// They are compared over every pair of versions of several kinds (released, never released, or entered in error), over
// three-version results made by a fixed seed, over sensitive names, a listed LOINC code, names with no code and
// dried-blood-spot specimens, for results reported back through an order route (whose text the ordering clinic's list
// judges as it was reported back), and again once the record is merged into another (0175). One difference is stated and
// checked as such: a route does not report the specimen's type, so a routed result held by its specimen alone is held
// from the patient and not offered at the clinic that ordered it. Both services read as the Lab API's own runtime role, so the real policies and grants apply.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const { readPatientLabPage } = require('../../lab-api/dist/lab/patient-results.service.js');
const { ResultDiscussionsService } = require('../../lab-api/dist/lab/result-discussions.service.js');
const { patientEvidence } = require('../dist/ehr/patient-records/patient-evidence.policy.js');
const { evidence } = require('../dist/ehr/patient-records/patient-evidence.types.js');

/** lab-api's production login is a member of this role and nothing more. */
const LAB_ROLE = 'hid_lab_api_runtime';
const id = (kind, n) => `c18e${kind}-0000-4000-8000-${String(n).padStart(12, '0')}`;
const ORGANIZATION = id('0001', 1), CLINIC = id('0002', 1), LABORATORY = id('0002', 2);
/** Doctors at the clinic (1) and at the laboratory (2), each with a direct-care write grant for the patients. */
const DOCTOR = 1, LAB_DOCTOR = 2;
const PATIENT = 1, KEPT = 2;

// What one version of a result says, and whether that holds the version back by the decision's words: the laboratory's
// critical flag, or a sensitive test's name in the value's text, the unit or the reference range (there without the
// pregnancy words).
const NUMBER = { type: 'numeric', number: 12.5, unit: 'g/dL', range: 'Male 13-17, female 12-15', flag: 'normal' };
const VERSION = {
  plain: { ...NUMBER, held: false },
  low: { ...NUMBER, number: 8.1, flag: 'low', held: false },
  words: { ...NUMBER, type: 'text', number: null, unit: null, text: 'Malaria parasite seen (++)', held: false },
  pregnancyRow: { ...NUMBER, range: 'Women (non-pregnant): 12-16 g/dL', held: false },
  critical: { ...NUMBER, number: 3.2, flag: 'critical_candidate', held: true },
  value: { ...NUMBER, type: 'text', number: null, unit: null, text: 'HIV-1/2 antibodies: REACTIVE', held: true },
  unit: { ...NUMBER, unit: 'HIV-1 RNA copies/mL', held: true },
  range: { ...NUMBER, range: 'Non-reactive (HIV-1/2)', held: true },
};
const LOINC = 'http://loinc.org';
const TEST = {
  ordinary: { name: 'Haemoglobin', code: '718-7', system: LOINC, held: false },
  sensitiveName: { name: 'Retroviral screening', code: '718-7', system: LOINC, held: true },
  sensitiveCode: { name: 'Screen', code: '75622-1', system: LOINC, held: true },
  nameOnly: { name: 'Full blood count', code: null, system: null, held: true },
};
const SPECIMEN = { blood: { type: 'blood', held: false }, dbs: { type: 'DBS', held: true } };

/** One made-up result. versions: [kind, 'released' | 'never' | 'in error'][]; "in error" is a released one voided since. */
const made = (why, versions, options = {}) => ({ why, versions: versions.map(([kind, state]) => ({ kind, state })),
  test: 'ordinary', specimen: 'blood', routed: false, ...options });
const NAMED = [
  made('critical, then not', [['critical', 'released'], ['plain', 'released']]),
  made('held by its own text, then not', [['value', 'released'], ['plain', 'released']]),
  made('critical, entered in error, then corrected', [['critical', 'in error'], ['plain', 'released']]),
  made('three versions, only the first one critical', [['critical', 'released'], ['low', 'released'], ['plain', 'released']]),
  made('three versions, only the second one held', [['plain', 'released'], ['unit', 'released'], ['low', 'released']]),
  made('a critical version between two ordinary ones, never released', [['plain', 'released'], ['critical', 'never'], ['plain', 'released']]),
  made('a critical first version never released', [['critical', 'never'], ['plain', 'released']]),
  made('ordered by its name only', [['plain', 'released']], { test: 'nameOnly' }),
  made('ordered by its name only, corrected', [['plain', 'released'], ['plain', 'released']], { test: 'nameOnly' }),
  made('a sensitive name, corrected', [['plain', 'released'], ['low', 'released']], { test: 'sensitiveName' }),
  made('a dried blood spot, corrected', [['words', 'released'], ['words', 'released']], { specimen: 'dbs' }),
  made('ordinary, corrected', [['plain', 'released'], ['low', 'released']]),
  made('ordinary, with a critical correction still waiting', [['plain', 'released'], ['critical', 'never']]),
  made('critical, with an ordinary correction still waiting', [['critical', 'released'], ['plain', 'never']]),
  made('a held version corrected by one that is entered in error too', [['critical', 'released'], ['plain', 'in error']]),
  made('ranges with a pregnancy row only', [['pregnancyRow', 'released'], ['pregnancyRow', 'released']]),
  made('never released', [['critical', 'never']]),
  made('routed: critical, then not', [['critical', 'released'], ['plain', 'released']], { routed: true }),
  made('routed: critical, entered in error, then corrected', [['critical', 'in error'], ['plain', 'released']], { routed: true }),
  made('routed: ordinary, corrected', [['low', 'released'], ['plain', 'released']], { routed: true }),
  made('routed: held by its value, then not', [['value', 'released'], ['words', 'released']], { routed: true }),
  made('routed: held by its unit, then twice not', [['unit', 'released'], ['plain', 'released'], ['low', 'released']], { routed: true }),
  made('routed: held by its range, then not', [['range', 'released'], ['pregnancyRow', 'released']], { routed: true }),
  made('routed: ordinary, then held by its value', [['words', 'released'], ['value', 'released']], { routed: true }),
  made('routed: held by its value, that version never released', [['value', 'never'], ['words', 'released']], { routed: true }),
  made('routed: a dried blood spot', [['words', 'released']], { routed: true, specimen: 'dbs' }),
  made('routed: a dried blood spot, corrected', [['words', 'released'], ['words', 'released']], { routed: true, specimen: 'dbs' }),
  made('routed: a dried blood spot, critical, then not', [['critical', 'released'], ['plain', 'released']], { routed: true, specimen: 'dbs' }),
];
/** A small fixed-seed generator (mulberry32), so every run makes the same results. */
const seeded = (seed) => () => { seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
function results() {
  const all = [...NAMED];
  const STATES = ['released', 'never', 'in error'];
  for (const kind of Object.keys(VERSION)) for (const test of Object.keys(TEST))
    all.push(made(`one version, ${kind}, ${test}`, [[kind, 'released']], { test }));
  const pairs = ['plain', 'low', 'critical', 'value', 'unit', 'range'];
  for (const first of pairs) for (const second of pairs) for (const state of STATES)
    all.push(made(`${first} (${state}), then ${second}`, [[first, state], [second, 'released']]));
  // Routed: the ordering clinic is told each released version's test, flag, value, unit and range.
  for (const first of pairs) for (const second of pairs) for (const state of STATES)
    all.push(made(`routed: ${first} (${state}), then ${second}`, [[first, state], [second, 'released']], { routed: true }));
  for (const first of ['plain', 'critical']) for (const second of ['plain', 'critical']) for (const state of STATES)
    all.push(made(`routed, a sensitive name: ${first} (${state}), then ${second}`, [[first, state], [second, 'released']], { test: 'sensitiveName', routed: true }));
  const random = seeded(180), one = (list) => list[Math.floor(random() * list.length)];
  const kinds = [...Object.keys(VERSION), 'plain', 'plain', 'low', 'words'];
  for (let i = 0; i < 90; i += 1) {
    const versions = Array.from({ length: 3 }, () => [one(kinds), one(STATES)]);
    const test = random() < 0.8 ? 'ordinary' : one(Object.keys(TEST)), specimen = random() < 0.9 ? 'blood' : 'dbs';
    all.push(made(`three versions: ${versions.map((v) => v.join(' ')).join(', ')}; ${test}, ${specimen}`, versions, { test, specimen }));
  }
  return all.map((result, i) => ({ ...result, n: i + 1, id: id('0014', i + 1) }));
}
/**
 * The decision, over the versions as made: null when no version that stands is the last released one. `specimenKnown`
 * false: as a reader judges it who is not told the specimen's type.
 */
function expected(result, specimenKnown = true) {
  const released = result.versions.map((version, i) => ({ ...version, number: i + 1 })).filter((version) => version.state !== 'never');
  const last = released.at(-1);
  if (!last || last.state === 'in error') return null;
  const always = TEST[result.test].held || (specimenKnown && SPECIMEN[result.specimen].held);
  const { flag, held } = VERSION[last.kind];
  return { version: last.number, gate: { sensitive: always || (held && flag !== 'critical_candidate'), critical: flag === 'critical_candidate',
    earlierVersion: released.slice(0, -1).some((version) => always || VERSION[version.kind].held) } };
}
const heldBack = (gate) => gate.sensitive || gate.critical || gate.earlierVersion;
/** What the ordering clinic's list says of a result: null when it leaves it out. A route does not report the specimen. */
const offer = (result) => { const want = expected(result, !result.routed); return want && heldBack(want.gate) ? want : null; };
/** Everything a version says. No answer of the list, and no audit entry of it, may have any of it. */
const SAID = [...new Set(Object.values(VERSION).flatMap(({ text, unit, range }) => [text, unit, range]).filter(Boolean))];

/** The people, and each result's chain from its visit to its releases, with triggers off (session_replication_role replica). */
async function write(admin, all) {
  const plan = all.map((result) => ({ n: result.n, routed: result.routed, test: TEST[result.test], specimen: SPECIMEN[result.specimen].type,
    versions: result.versions.map(({ kind, state }, i) => ({ v: i + 1, state, ...VERSION[kind] })) }));
  await admin.query('set local session_replication_role = replica');
  await admin.query(`
create function pg_temp.hold_id(kind text, n bigint) returns uuid language sql immutable as
$f$ select ('c18e' || kind || '-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $f$;
insert into identity.organizations(id,name,slug) values('${ORGANIZATION}','Hold Checks Organization','hold-checks-organization');
insert into identity.facilities(id,organization_id,name,code,timezone,active,lifecycle_status)
  select pg_temp.hold_id('0002',n),'${ORGANIZATION}','Hold Checks Facility '||n,'HOLD-CHECKS-'||n,'Africa/Lagos',true,'verified' from generate_series(1,2) n;
insert into auth.accounts(id,subject,email,display_name,status)
  select pg_temp.hold_id('0003',n),'synthetic:hold-'||n,'hold-'||n||'@example.test','Synthetic Hold '||n,'active' from unnest(array[1,2,11,12]) n;
insert into identity.staff(id,account_id,full_name,email,verification_status,default_role)
  select pg_temp.hold_id('0004',n),pg_temp.hold_id('0003',n),'Synthetic Hold '||n,'hold-'||n||'@example.test','verified','doctor' from generate_series(1,2) n;
insert into identity.staff_facility_memberships(id,staff_id,account_id,organization_id,facility_id,membership_role,app_role,active)
  select pg_temp.hold_id('0005',n),pg_temp.hold_id('0004',n),pg_temp.hold_id('0003',n),'${ORGANIZATION}',pg_temp.hold_id('0002',n),'doctor','doctor',true
  from generate_series(1,2) n;
insert into auth.account_roles(id,account_id,role_code,scope_type,membership_id,facility_id,grant_reason)
  select pg_temp.hold_id('0021',n),pg_temp.hold_id('0003',n),'doctor','facility',pg_temp.hold_id('0005',n),pg_temp.hold_id('0002',n),'Synthetic hold checks role'
  from generate_series(1,2) n;
insert into identity.patients(id,account_id,hid_code,first_name,last_name,full_name,status)
  select pg_temp.hold_id('0006',n),pg_temp.hold_id('0003',10+n),(array['HID-HQLDPA','HID-HQLDPB'])[n],'Synthetic','Hold','Synthetic Hold','active' from generate_series(1,2) n;
insert into auth.sessions(id,account_id,family_id,refresh_token_sha256,access_jti,account_token_version,authentication_method,issued_at,expires_at,
    absolute_expires_at,session_kind,patient_id)
  select pg_temp.hold_id('0007',n),account.id,pg_temp.hold_id('0007',n),repeat(md5('hold-session-'||n),2),gen_random_uuid(),account.token_version,'password',
    clock_timestamp(),clock_timestamp()+interval '1 hour',clock_timestamp()+interval '2 hours','patient',pg_temp.hold_id('0006',n)
  from generate_series(1,2) n join auth.accounts account on account.id=pg_temp.hold_id('0003',10+n);
insert into identity.consent_grants(id,patient_id,staff_id,account_id,membership_id,facility_id,scope,status,reason,starts_at,expires_at,break_glass,purpose_of_use)
  select pg_temp.hold_id('0008',patient*10+n),pg_temp.hold_id('0006',patient),pg_temp.hold_id('0004',n),pg_temp.hold_id('0003',n),pg_temp.hold_id('0005',n),
    pg_temp.hold_id('0002',n),'write_records','active','Synthetic hold checks grant',clock_timestamp()-interval '1 hour',clock_timestamp()+interval '1 day',false,'direct-care'
  from generate_series(1,2) n cross join generate_series(1,2) patient;`);
  // Each result: a finished visit at the clinic, its request, the work item at the laboratory that did it (the clinic's
  // own, or the other one through an order route), then its versions; a route reports each release back with its flag.
  const steps = [
    `insert into ehr.encounters(id,patient_id,facility_id,created_by,created_by_membership_id,encounter_type,status,started_at,ended_at)
      select pg_temp.hold_id('0009',n),pg_temp.hold_id('0006',1),pg_temp.hold_id('0002',1),pg_temp.hold_id('0003',1),pg_temp.hold_id('0005',1),'ambulatory','completed',
      clock_timestamp()-interval '2 days',clock_timestamp()-interval '1 day' from item`,
    `insert into ehr.lab_requests(id,encounter_id,patient_id,facility_id,created_by,created_by_membership_id,test_code_system,test_code,test_display,priority,status,
        clinical_information,created_at)
      select pg_temp.hold_id('0010',n),pg_temp.hold_id('0009',n),pg_temp.hold_id('0006',1),pg_temp.hold_id('0002',1),pg_temp.hold_id('0003',1),pg_temp.hold_id('0005',1),
      test->>'system',test->>'code',test->>'name','routine','active','Synthetic order',clock_timestamp()-interval '2 days' from item`,
    `insert into lab.work_items(id,patient_id,facility_id,ordering_facility_id,source_ehr_order_id,source_ehr_order_version,source_encounter_id,priority,
        test_code_system,test_code,test_name,requested_by,requested_at,accepted_by,accepted_by_membership_id,idempotency_key,request_sha256,correlation_id,order_route_id)
      select pg_temp.hold_id('0011',n),pg_temp.hold_id('0006',1),lab,pg_temp.hold_id('0002',1),pg_temp.hold_id('0010',n),1,pg_temp.hold_id('0009',n),'routine',
      test->>'system',test->>'code',test->>'name',pg_temp.hold_id('0003',1),clock_timestamp()-interval '2 days',worker,member,'hold-check-work-key-'||n,repeat('a',64),
      'synthetic-hold-checks',case when routed then pg_temp.hold_id('0019',n) end from item`,
    `insert into lab.work_item_requested_tests(id,work_item_id,facility_id,patient_id,ordinal,code_system,code,name)
      select pg_temp.hold_id('0012',n),pg_temp.hold_id('0011',n),lab,pg_temp.hold_id('0006',1),1,test->>'system',test->>'code',test->>'name' from item`,
    `insert into lab.specimens(id,requirement_id,accession_id,patient_id,facility_id,specimen_type)
      select pg_temp.hold_id('0018',n),gen_random_uuid(),pg_temp.hold_id('0020',n),pg_temp.hold_id('0006',1),lab,specimen from item`,
    `insert into lab.test_executions(id,accession_id,specimen_id,requested_test_id,patient_id,facility_id,status,started_by,started_by_membership_id,started_at,
        completed_by,completed_by_membership_id,completed_at,idempotency_key,request_sha256,correlation_id,row_version)
      select pg_temp.hold_id('0013',n),pg_temp.hold_id('0020',n),pg_temp.hold_id('0018',n),pg_temp.hold_id('0012',n),pg_temp.hold_id('0006',1),lab,'completed',worker,member,
      clock_timestamp(),worker,member,clock_timestamp(),'hold-check-execution-key-'||n,repeat('a',64),'synthetic-hold-checks',2 from item`,
    `insert into lab.results(id,execution_id,patient_id,facility_id,created_by,created_by_membership_id,current_version)
      select pg_temp.hold_id('0014',n),pg_temp.hold_id('0013',n),pg_temp.hold_id('0006',1),lab,worker,member,jsonb_array_length(versions) from item`,
    `insert into lab.result_revisions(id,result_id,execution_id,patient_id,facility_id,version,result_type,numeric_value,text_value,unit,reference_range,abnormal_flag,
        entered_by,entered_by_membership_id,idempotency_key,request_sha256,correlation_id,revision_kind,correction_reason,supersedes_version)
      select pg_temp.hold_id('0015',n*10+v),pg_temp.hold_id('0014',n),pg_temp.hold_id('0013',n),pg_temp.hold_id('0006',1),lab,v,said->>'type',(said->>'number')::numeric,
      said->>'text',said->>'unit',said->>'range',said->>'flag',worker,member,'hold-check-revision-key-'||n||'-'||v,repeat('a',64),'synthetic-hold-checks',
      case when v=1 then 'original' else 'correction' end,case when v>1 then 'Synthetic correction' end,case when v>1 then v-1 end from version`,
    `insert into lab.result_verifications(id,result_id,execution_id,patient_id,facility_id,result_version,verified_by,verified_by_membership_id,verified_at,reason,
        idempotency_key,request_sha256,correlation_id)
      select pg_temp.hold_id('0016',n*10+v),pg_temp.hold_id('0014',n),pg_temp.hold_id('0013',n),pg_temp.hold_id('0006',1),lab,v,worker,member,clock_timestamp(),
      'Synthetic verification','hold-check-verify-key-'||n||'-'||v,repeat('a',64),'synthetic-hold-checks' from version where said->>'state'<>'never'`,
    `insert into lab.result_releases(id,verification_id,result_id,execution_id,patient_id,facility_id,result_version,released_by,released_by_membership_id,released_at,
        reason,idempotency_key,request_sha256,correlation_id)
      select pg_temp.hold_id('0017',n*10+v),pg_temp.hold_id('0016',n*10+v),pg_temp.hold_id('0014',n),pg_temp.hold_id('0013',n),pg_temp.hold_id('0006',1),lab,v,worker,member,
      timestamptz '2026-10-01 08:00+00'+make_interval(mins=>n*10+v),'Synthetic release','hold-check-release-key-'||n||'-'||v,repeat('b',64),'synthetic-hold-checks'
      from version where said->>'state'<>'never'`,
    `insert into lab.result_invalidations(result_id,execution_id,patient_id,facility_id,result_version,disposition,actor_id,actor_membership_id,reason,idempotency_key,
        request_sha256,correlation_id)
      select pg_temp.hold_id('0014',n),pg_temp.hold_id('0013',n),pg_temp.hold_id('0006',1),lab,v,'entered_in_error',worker,member,'Synthetic entered in error',
      'hold-check-void-key-'||n||'-'||v,repeat('a',64),'synthetic-hold-checks' from version where said->>'state'='in error'`,
    `insert into ehr.order_routes(id,kind,patient_id,ordering_organization_id,ordering_facility_id,source_lab_request_id,source_encounter_id,source_order_version,
        receiving_organization_id,receiving_facility_id,state,sent_by_account_id,sent_by_membership_id,created_at,respond_by,patient_agreement,attestation_text_version,
        attested_by_name,attested_receiving_facility_name,orderer_account_id,orderer_membership_id,orderer_name,test_code_system,test_code,test_display,priority,requested_at,
        accepted_at,accepted_by_account_id,accepted_by_membership_id,accept_idempotency_key,accept_request_sha256,lab_work_item_id,writes_end_at,access_ends_at,
        idempotency_key,request_sha256,correlation_id)
      select pg_temp.hold_id('0019',n),'lab_request',pg_temp.hold_id('0006',1),'${ORGANIZATION}',pg_temp.hold_id('0002',1),pg_temp.hold_id('0010',n),
      pg_temp.hold_id('0009',n),1,'${ORGANIZATION}',lab,'accepted',pg_temp.hold_id('0003',1),pg_temp.hold_id('0005',1),timestamptz '2026-10-01 07:00+00',
      timestamptz '2026-10-01 07:00+00'+interval '168 hours','clinician_attested','order-route-lab-attestation-v1','Synthetic Hold 1','Hold Checks Facility 2',
      pg_temp.hold_id('0003',1),pg_temp.hold_id('0005',1),'Synthetic Hold 1',test->>'system',test->>'code',test->>'name','routine',timestamptz '2026-10-01 07:00+00',
      timestamptz '2026-10-01 07:30+00',worker,member,'hold-check-accept-key-'||n,repeat('c',64),pg_temp.hold_id('0011',n),timestamptz '2026-10-20 07:30+00',
      timestamptz '2026-10-30 07:30+00','hold-check-route-key-'||n,repeat('d',64),'synthetic-hold-checks' from item where routed`,
    `insert into lab.order_route_result_reports(route_id,work_item_id,result_id,result_version,kind,test_code_system,test_code,test_name,result_type,numeric_value,
        text_value,unit,reference_range,abnormal_flag,revision_kind,occurred_at,performing_facility_id)
      select pg_temp.hold_id('0019',n),pg_temp.hold_id('0011',n),pg_temp.hold_id('0014',n),v,'released',test->>'system',test->>'code',test->>'name',said->>'type',
      (said->>'number')::numeric,said->>'text',said->>'unit',said->>'range',said->>'flag',case when v=1 then 'original' else 'correction' end,
      timestamptz '2026-10-01 08:00+00'+make_interval(mins=>n*10+v),lab from version where routed and said->>'state'<>'never'`,
    `insert into lab.order_route_result_reports(route_id,work_item_id,result_id,result_version,kind,test_code_system,test_code,test_name,occurred_at,performing_facility_id)
      select pg_temp.hold_id('0019',n),pg_temp.hold_id('0011',n),pg_temp.hold_id('0014',n),v,'entered_in_error',test->>'system',test->>'code',test->>'name',
      timestamptz '2026-10-01 08:00+00'+make_interval(mins=>n*10+v),lab from version where routed and said->>'state'='in error'`,
  ];
  for (const step of steps)
    await admin.query(`with plan as (select made.* from jsonb_to_recordset($1::jsonb) made(n integer,routed boolean,test jsonb,specimen text,versions jsonb)),
      item as (select plan.*,pg_temp.hold_id('0002',case when routed then 2 else 1 end) lab,pg_temp.hold_id('0003',case when routed then 2 else 1 end) worker,
        pg_temp.hold_id('0005',case when routed then 2 else 1 end) member from plan),
      version as (select item.*,(said->>'v')::integer v,said from item cross join lateral jsonb_array_elements(versions) said)
      ${step}`, [JSON.stringify(plan)]);
  await admin.query('set local session_replication_role = origin');
}

export async function labResultHoldRuntimeChecks({ admin }) {
  const all = results(), byId = new Map(all.map((result) => [result.id, result]));
  assert.equal(new Set(all.map((result) => result.id)).size, all.length);
  /** Runs `work` as lab-api's role with these settings, then gives the superuser back; a refusal undoes its own part. */
  const as = async (settings, work) => {
    await admin.query('savepoint lab_api');
    try {
      for (const name of ['patient_id', 'account_id', 'session_id', 'self_authorized_until', 'facility_id', 'membership_id', 'own_facility_work'])
        await admin.query('select set_config($1,$2,true)', [`app.${name}`, settings[name] ?? '']);
      for (const name of ['actor_subject', 'purpose_of_use']) await admin.query('select set_config($1,$2,true)', [`app.${name}`, settings[name]]);
      await admin.query(`select set_config('app.correlation_id','synthetic-hold-checks',true)`);
      await admin.query(`set local role ${LAB_ROLE}`);
      const answer = await work();
      await admin.query('reset role');
      return answer;
    } catch (error) { await admin.query('rollback to savepoint lab_api'); throw error; }
  };
  const patientSession = (n) => ({ actor_subject: `synthetic:hold-${10 + n}`, account_id: id('0003', 10 + n), patient_id: id('0006', n), session_id: id('0007', n),
    self_authorized_until: new Date(Date.now() + 60000).toISOString(), purpose_of_use: 'patient-self' });
  /** The patient's whole page set, as lab-api reads it: 200 rows a page, the last row's id as the cursor. */
  const pageOf = (n) => as(patientSession(n), async () => {
    const rows = new Map();
    for (let cursor = ''; ;) {
      const page = await readPatientLabPage(admin, id('0006', n), cursor), shown = page.slice(0, 200);
      for (const row of shown) rows.set(row.id, row);
      if (page.length <= 200) return rows;
      cursor = shown.at(-1).id;
    }
  });
  const audited = [], answered = [];
  const discussions = new ResultDiscussionsService({ withTransaction: (context, work) => as({ actor_subject: context.actor.subject, facility_id: context.facilityId,
    membership_id: context.membershipId, purpose_of_use: context.purposeOfUse, own_facility_work: '0133' }, () => work(admin)) },
  { recordWithClient: async (_client, entry) => { audited.push(entry); }, record: async (entry) => { audited.push(entry); },
    recordRequestedPatient: async (entry) => { audited.push(entry); } });
  const request = (doctor) => ({ correlationId: 'synthetic-hold-checks', facilityId: id('0002', doctor), method: 'GET',
    actor: { kind: 'staff', id: id('0004', doctor), subject: `synthetic:hold-${doctor}`, accountId: id('0003', doctor), sessionId: id('0007', 90 + doctor), roles: ['doctor'],
      permissions: ['lab.result.released.read', 'lab.result.discuss'], facilityIds: [id('0002', doctor)], facilities: [],
      facility: { id: id('0002', doctor), membershipId: id('0005', doctor), organizationId: ORGANIZATION }, authenticationMethod: 'local' },
    header: (name) => ({ 'x-purpose-of-use': 'direct-care', cookie: 'synthetic-hold-cookie' })[name.toLowerCase()] });
  /** A doctor's whole list for a patient, followed page by page. */
  const listOf = async (doctor, n) => {
    const rows = new Map();
    for (let cursor; ;) {
      const page = await discussions.list(request(doctor), id('0006', n), { limit: 100, ...(cursor ? { cursor } : {}) });
      answered.push(page);
      for (const row of page.results) { assert.ok(!rows.has(row.resultId), 'No result is on two pages'); rows.set(row.resultId, row); }
      if (page.nextCursor === null) return rows;
      cursor = page.nextCursor;
    }
  };
  /** What ehr-api lets into the patient's chat of these rows, some of their internal fields set otherwise first. */
  const chatOf = (rows, change = (fields) => fields) => new Set(patientEvidence([...rows].map((row) => evidence({ kind: 'lab_result', id: row.id, version: String(row.version),
    title: row.title, recordedAt: null, effectiveAt: null, provenance: 'Synthetic', quality: 'Synthetic', fields: change({ ...row.fields }) })),
  { patientId: id('0006', PATIENT), version: 1 }, new Date()).map((record) => record.id));
  const differences = [];
  const compare = (result, what, got, want) => { try { assert.deepEqual(got, want); } catch {
    differences.push(`${what}: ${result.why}: expected ${JSON.stringify(want)}, got ${JSON.stringify(got)}`); } };
  const agreed = (stage) => assert.deepEqual(differences, [], `${stage}: the places that judge a hold agree`);

  await admin.query('begin');
  try {
    await write(admin, all);
    const role = await as(patientSession(PATIENT), async () => (await admin.query(`select current_user as name, rolsuper or rolbypassrls as bypasses from pg_roles
      where rolname=current_user`)).rows[0]);
    assert.deepEqual(role, { name: LAB_ROLE, bypasses: false }, 'Both services read as the Lab API\'s runtime role, under row-level security');
    // The patient's own session reads every earlier released version itself (the patient-self policies ask for the patient,
    // never for a version), so the patient query cannot take a hidden one for one that was never held.
    const released = all.flatMap((result) => result.versions.map((version, i) => ({ ...version, key: `${result.id}:${i + 1}` })).filter((version) => version.state !== 'never'));
    const readable = await as(patientSession(PATIENT), async () => (await admin.query(`select release.result_id||':'||release.result_version as key, version.abnormal_flag as flag,
        coalesce(version.text_value,'')||'/'||coalesce(version.unit,'')||'/'||coalesce(version.reference_range,'') as said
      from lab.result_releases release join lab.result_revisions version on version.result_id=release.result_id and version.version=release.result_version`)).rows);
    assert.deepEqual(new Map(readable.map((row) => [row.key, `${row.flag}/${row.said}`])), new Map(released.map(({ key, kind }) =>
      [key, `${VERSION[kind].flag}/${VERSION[kind].text ?? ''}/${VERSION[kind].unit ?? ''}/${VERSION[kind].range}`])),
    'The patient\'s session reads every released version, its flag and its text');

    // 1. Unmarked: the page has exactly the results that stand and are not held; the list offers exactly the held ones,
    // each with the reason, but for the routed ones held by their specimen alone (unoffered).
    const own = await pageOf(PATIENT), offered = await listOf(DOCTOR, PATIENT);
    const held = [], unoffered = new Set();
    for (const result of all) {
      const want = expected(result);
      compare(result, 'on the patient\'s page', own.has(result.id), want !== null && !heldBack(want.gate));
      const row = offered.get(result.id);
      compare(result, 'on the clinicians\' list', row ? { version: row.resultVersion, gate: row.gate } : null, offer(result));
      if (row) compare(result, 'visible to the patient', row.visibleToPatient, false);
      if (want && heldBack(want.gate)) held.push(result);
      if (want && heldBack(want.gate) && !offer(result)) unoffered.add(result);
    }
    agreed('Unmarked');
    assert.deepEqual([...unoffered].map((result) => result.why), ['routed: a dried blood spot', 'routed: a dried blood spot, corrected'],
      'Only a routed result held by its specimen alone is held from the patient and not offered');
    assert.equal(chatOf(own.values()).size, own.size, 'ehr-api holds back none that lab-api shows unmarked');
    const onlyEarlier = held.filter((result) => { const { gate } = expected(result); return !gate.sensitive && !gate.critical; });
    assert.ok(onlyEarlier.length >= 20 && own.size >= 40 && held.length >= 100, 
      `Enough of each kind: ${onlyEarlier.length} held by an earlier version only, ${own.size} shown, ${held.length} held`);

    // 2. A mark binds one version: one on an earlier version of a corrected result releases nothing.
    await admin.query(`insert into lab.result_discussion_events(result_id,result_version,patient_id,result_facility_id,event_no,kind,actor_kind,actor_account_id,
        actor_membership_id,actor_facility_id,idempotency_key,request_sha256,correlation_id)
      select release.result_id,release.result_version,release.patient_id,release.facility_id,1,'discussed','staff',$1,$2,$3,
        'hold-check-earlier-mark-'||release.result_version||'-'||right(release.result_id::text,12),repeat('a',64),'synthetic-hold-checks'
      from lab.result_releases release where release.patient_id=$4 and release.result_version<(select max(latest.result_version) from lab.result_releases latest
        where latest.result_id=release.result_id)`, [id('0003', DOCTOR), id('0005', DOCTOR), CLINIC, id('0006', PATIENT)]);
    assert.deepEqual([...(await pageOf(PATIENT)).keys()], [...own.keys()], 'Marks on earlier versions change nothing on the patient\'s page');

    // 3. The doctor marks each offered result at the version shown, by lab-api's own command. Then the page has every
    // result that stands (but the ones nobody was offered), and ehr-api, told of the marks, lets each one in; without them it holds back the very results
    // the list offered, so the two services judge each alike.
    let n = 0;
    for (const row of offered.values()) {
      const marked = await discussions.record(request(DOCTOR), id('0006', PATIENT), row.resultId, { resultVersion: row.resultVersion }, `hold-check-mark-${String(n += 1).padStart(8, '0')}`);
      compare(byId.get(row.resultId), 'marked', [marked.state, marked.visibleToPatient], ['discussed', true]);
    }
    const afterMarks = await pageOf(PATIENT), listed = await listOf(DOCTOR, PATIENT);
    const chat = chatOf(afterMarks.values()), unmarkedChat = chatOf(afterMarks.values(), (fields) => ({ ...fields, _discussed: false }));
    const olderImage = chatOf(afterMarks.values(), ({ _discussed, _earlierHeld, ...fields }) => fields);
    for (const result of all) {
      const want = expected(result), stands = want !== null && !unoffered.has(result), isHeld = stands && heldBack(want.gate);
      compare(result, 'on the patient\'s page once marked', afterMarks.has(result.id), stands);
      compare(result, 'marked, by the page', afterMarks.get(result.id)?.fields._discussed ?? null, stands ? isHeld : null);
      compare(result, 'visible to the patient, by the list', listed.get(result.id)?.visibleToPatient ?? null, isHeld ? true : null);
      compare(result, 'in the patient\'s chat once marked', chat.has(result.id), stands);
      // While a correction waits, lab-api sends no value, text or flag at all, so ehr-api cannot judge the version itself.
      const waiting = stands && result.versions.length > want.version;
      if (!waiting) compare(result, 'in the patient\'s chat were it not marked (ehr-api\'s own policy)', unmarkedChat.has(result.id), stands && !isHeld);
      else compare(result, 'what is sent while a correction waits', ['numericValue', 'textValue', 'unit', 'referenceRange', 'recordedFlag'].filter((field) =>
        (afterMarks.get(result.id).fields[field] ?? null) !== null), []);
      // Sent by an older lab-api, which says neither: a held result never, nor any correction.
      if (olderImage.has(result.id)) compare(result, 'shown on an older lab-api\'s word', isHeld || want.version > 1, false);
    }
    agreed('Marked');

    // 4. Where the ordering clinic cannot see the reason (the stated limit: a routed result held by its specimen alone),
    // the patient's page holds it all the same, and the list at the laboratory that did the test offers it to a doctor
    // there with a grant for the patient, whose mark shows it to the patient. The laboratory does not know the visit, which
    // the clinic holds (0180, D-F): it is told null, never that the visit is unfinished or the result hidden.
    await admin.query('savepoint specimen_only');
    const atLaboratory = await listOf(LAB_DOCTOR, PATIENT);
    const marksThere = [...atLaboratory.values()].map((row) => [row.finishedVisit, row.discussion?.state ?? null, row.visibleToPatient]);
    assert.deepEqual([...new Set(marksThere.map((row) => JSON.stringify(row)))].sort(), ['[null,"discussed",null]', '[null,null,false]'],
      'At the laboratory: the visit not known, the chat not known once marked (by the clinic), false until then');
    for (const result of unoffered) {
      assert.equal((await pageOf(PATIENT)).has(result.id), false, 'Held by its specimen: not on the patient\'s page');
      const row = atLaboratory.get(result.id), want = expected(result);
      assert.deepEqual([row?.resultVersion, row?.gate], [want.version, want.gate], 'The laboratory\'s own list offers it');
      const marked = await discussions.record(request(LAB_DOCTOR), id('0006', PATIENT), result.id, { resultVersion: want.version }, `hold-check-lab-mark-${result.n}`);
      assert.deepEqual([marked.state, marked.visibleToPatient, audited.at(-1).details.finishedVisit], ['discussed', null, null]);
      assert.equal((await pageOf(PATIENT)).has(result.id), true, 'Marked there, it is on the patient\'s page');
    }
    // The route is known at the laboratory: ended entered in error or wrong patient, the patient's page drops the marked
    // result and the laboratory is told false too, no longer null.
    const [spot] = unoffered;
    for (const kind of ['entered_in_error', 'wrong_patient']) {
      await admin.query('set local session_replication_role = replica');
      await admin.query(`update ehr.order_routes set state='cancelled',ended_at=accepted_at+interval '1 day',ended_kind=$2 where id=$1`, [id('0019', spot.n), kind]);
      await admin.query('set local session_replication_role = origin');
      const row = (await listOf(LAB_DOCTOR, PATIENT)).get(spot.id);
      assert.deepEqual([row?.finishedVisit, row?.discussion?.state, row?.visibleToPatient, (await pageOf(PATIENT)).has(spot.id)],
        [false, 'discussed', false, false], `At the laboratory once the route ended ${kind}`);
    }
    // In doubt, held: were a later policy to hide an earlier released version's text and flag from the patient's session, the
    // result would leave the page, not be shown as one never held.
    const hidden = NAMED.findIndex((result) => result.why === 'ordinary, corrected') + 1;
    assert.equal(own.has(id('0014', hidden)), true);
    await admin.query(`create policy hold_check_hidden on lab.result_revisions as restrictive for select using (result_id<>'${id('0014', hidden)}' or version>1)`);
    assert.equal((await pageOf(PATIENT)).has(id('0014', hidden)), false, 'An earlier released version that cannot be read holds the result');
    await admin.query('rollback to savepoint specimen_only');

    // 5. The record merged into another (0175): the kept record's doctor is offered the clinic's own held results of the
    // merged record, by the same reasons, and the kept record's patient sees none of them, marked or not.
    await admin.query('set local session_replication_role = replica');
    await admin.query(`delete from lab.result_discussion_events where patient_id=$1`, [id('0006', PATIENT)]);
    await admin.query(`update identity.patients set account_id=null,status='merged' where id=$1`, [id('0006', PATIENT)]);
    await admin.query(`insert into identity.patient_merges(id,facility_id,source_patient_id,target_patient_id,requested_by_account_id,requested_by_membership_id,reason,status,
        request_idempotency_key,request_sha256,decided_by_account_id,decided_by_membership_id,decided_at,decision_idempotency_key,decision_request_sha256,merged_at,undo_until)
      values($1,$2,$3,$4,$5,$6,'Synthetic duplicate record','merged','hold-check-merge-request',repeat('a',64),$7,$8,now(),'hold-check-merge-approve',
        repeat('b',64),now(),now()+interval '30 days')`,
    [id('0041', 1), CLINIC, id('0006', PATIENT), id('0006', KEPT), id('0003', DOCTOR), id('0005', DOCTOR), id('0003', LAB_DOCTOR), id('0005', LAB_DOCTOR)]);
    await admin.query('set local session_replication_role = origin');
    const joined = await listOf(DOCTOR, KEPT);
    for (const result of all) {
      // A merged record has no order route (0174), so its routed results are not in the kept record's list.
      const want = result.routed ? null : expected(result), row = joined.get(result.id);
      compare(result, 'merged: on the kept record\'s list', row ? { version: row.resultVersion, gate: row.gate, merged: row.fromMergedRecord } : null,
        want && heldBack(want.gate) ? { ...want, merged: true } : null);
    }
    agreed('Merged');
    const [corrected] = onlyEarlier.filter((result) => !result.routed);
    const joinedMark = await discussions.record(request(DOCTOR), id('0006', KEPT), corrected.id, { resultVersion: expected(corrected).version }, 'hold-check-joined-mark-01');
    assert.deepEqual([joinedMark.state, joinedMark.fromMergedRecord, joinedMark.visibleToPatient], ['discussed', true, false]);
    assert.equal((await pageOf(KEPT)).size, 0, 'The kept record\'s patient sees no result of the merged record');

    // 6. No answer of the list, and nothing it audits, says what a result says: the text stays in lab-api.
    const said = JSON.stringify([answered, audited]);
    assert.ok(answered.length >= 5 && audited.length > offered.size, `${answered.length} pages, ${audited.length} audit entries`);
    assert.deepEqual(SAID.filter((text) => said.includes(JSON.stringify(text).slice(1, -1))), [], 'No result text in the list\'s answers or audit entries');
    return { results: all.length, held: held.length, heldByAnEarlierVersionOnly: onlyEarlier.length, shown: own.size, routed: all.filter((result) => result.routed).length,
      routedOfferedByTheirText: held.filter((result) => result.routed && !unoffered.has(result)
        && TEST[result.test] === TEST.ordinary && result.versions.every(({ kind }) => kind !== 'critical')).length,
      offeredOnTheKeptRecord: joined.size };
  } finally { await admin.query('rollback'); }
}
