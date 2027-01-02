/**
 * Withdrawing a lab result on PostgreSQL, through the real services, the real DatabaseService (its SERIALIZABLE
 * transactions and reruns) and lab-api's runtime role: who may, what every reader then sees, and what happens when a
 * withdrawal meets a correction, a check, a release or another withdrawal on a second connection.
 *
 * Runs only when LAB_WITHDRAW_REHEARSAL_URL names a disposable database whose name ends in `_rehearsal`, with every
 * migration applied and the runtime roles bootstrapped, reached as a superuser (skipped otherwise). The migration
 * rehearsal (scripts/tuf-staging-migration-rehearsal.mjs) runs it on a copy of its own database. It commits its rows,
 * each run under ids of its own, and switches the order notices on: drop the database afterwards. Identity is stubbed
 * to refuse everyone but the doctor and the patient; fictional data only.
 */
import 'reflect-metadata';
import { randomUUID } from 'node:crypto';
import { Logger } from '@nestjs/common';
import { Pool, type PoolClient, type QueryResultRow } from 'pg';
import { AuditService } from '../audit/audit.service';
import type { LabWorkloadIdentityService } from '../auth/lab-workload-identity.service';
import type { DataAccessContext, HidRequest } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import { DatabaseService, type TransactionOptions } from '../database/database.service';
import type { IdentityService } from '../identity/identity.service';
import type { WithdrawResultDto } from './dto/execution.dto';
import { LabExecutionsService } from './lab-executions.service';
import { LabWorkItemsService } from './lab-work-items.service';
import { LabOrderRouteAccess } from './order-route-access';
import { LabOrderRouteCards } from './order-route-cards';
import { LabOwnWork } from './own-work-access';
import { OWN_WORK_PATIENT_CARDS_OFF } from './own-work-patient-cards';
import { PatientResultsService, STAFF_LAB_MARKED_QUERY, STAFF_LAB_QUERY } from './patient-results.service';
import { LabWorkItemProgressService } from './work-item-progress.service';

const url = process.env.LAB_WITHDRAW_REHEARSAL_URL;
const describeRehearsal = url && new URL(url).pathname.endsWith('_rehearsal') ? describe : describe.skip;
jest.setTimeout(120_000);

/**
 * Stops one transaction, once its snapshot is taken, before its first statement (START) or after the first one that
 * matches, until it is told to go on. Only the first try stops.
 */
const START = 'start';
interface Pause { after: RegExp | typeof START; reached: Promise<void>; arrive: () => void; go: Promise<void>; resume: () => void; used: boolean }
function pauseAfter(after: Pause['after']): Pause {
  let arrive!: () => void;
  let resume!: () => void;
  const reached = new Promise<void>((resolve) => { arrive = resolve; });
  const go = new Promise<void>((resolve) => { resume = resolve; });
  return { after, reached, arrive, go, resume, used: false };
}
class PausingDatabase extends DatabaseService {
  pause: Pause | undefined;
  attempts = 0;
  override withTransaction<Result>(context: DataAccessContext, operation: (client: PoolClient) => Promise<Result>,
    options: TransactionOptions = {}): Promise<Result> {
    const pause = this.pause;
    const stop = async () => {
      if (!pause || pause.used) return;
      pause.used = true;
      pause.arrive();
      await pause.go;
    };
    return super.withTransaction(context, async (client) => {
      this.attempts += 1;
      if (!pause) return operation(client);
      if (pause.after === START) await stop();
      return operation(new Proxy(client, { get: (target, name) => (name !== 'query' ? Reflect.get(target, name, target)
        : async (sql: string, values?: unknown[]) => {
          const answer = await target.query(sql, values);
          if (pause.after instanceof RegExp && pause.after.test(sql)) await stop();
          return answer;
        }) }));
    }, options);
  }
}

type Member = { account: string; subject: string; membership: string; role: string; facility: string };
type Work = { order: string; workItem: string; accession: string; accessionNumber: string; execution: string; specimen: string; test: string };

describeRehearsal('withdrawing a lab result on PostgreSQL as hid_lab_api_runtime', () => {
  let owner: Pool;
  const databases: PausingDatabase[] = [];
  const facility = randomUUID();
  const otherFacility = randomUUID();
  const smallLab = randomUUID();
  const encounter = randomUUID();
  const patient = randomUUID();
  const patientAccount = randomUUID();
  const patientSession = randomUUID();
  const patientSubject = `synthetic:withdraw:${patientAccount}`;
  const run = patient.slice(0, 8);
  const members: Record<string, Member> = {};
  const permissionsOf: Record<string, string[]> = {};
  /** A Health ID of the run's own (its characters leave out 0, 1, I and O). */
  const healthId = (letter: string) => `HID-${letter}${run.slice(0, 5).toUpperCase().replace(/0/g, 'X').replace(/1/g, 'Y')}`;
  let sequence = 0;
  const key = () => `lab-withdraw-${run}-${String(sequence += 1).padStart(6, '0')}`;
  const sql = async <Row extends QueryResultRow>(text: string, values: unknown[] = []) => (await owner.query<Row>(text, values)).rows;
  /** Rows of the fixture, with the triggers that would ask for a signed-in session off. */
  const plant = async (work: (client: PoolClient) => Promise<void>) => {
    const client = await owner.connect();
    try {
      await client.query('begin');
      await client.query('set local session_replication_role = replica');
      await work(client);
      await client.query('commit');
    } catch (error) {
      await client.query('rollback');
      throw error;
    } finally {
      client.release();
    }
  };

  const database = () => {
    const created = new PausingDatabase();
    databases.push(created);
    return created;
  };
  const identity = { authorize: jest.fn(async (patientId: string, scope: string, purpose: string, context: DataAccessContext) => ({
    allowed: context.actor.accountId === members.doctor!.account && scope === 'read_records', patientId, facilityId: facility,
    membershipId: context.membershipId, scope, purpose, breakGlass: false })) } as unknown as IdentityService;
  const services = (db: PausingDatabase) => {
    const audit = new AuditService(db);
    const routes = new LabOrderRouteAccess(identity, new LabOwnWork(true));
    return { db, results: new LabExecutionsService(db, audit, routes), progress: new LabWorkItemProgressService(db, identity, audit),
      list: new LabWorkItemsService(db, identity, audit, routes, new LabOrderRouteCards(db), OWN_WORK_PATIENT_CARDS_OFF, new LabOwnWork(true)) };
  };
  let first: ReturnType<typeof services>;
  let second: ReturnType<typeof services>;

  const as = (name: string, purposeOfUse: DataAccessContext['purposeOfUse'] = 'direct-care'): DataAccessContext => {
    const member = members[name]!;
    const permissions = permissionsOf[member.role] ?? [];
    return { correlationId: `lab-withdraw-${run}-${name}`, facilityId: member.facility, membershipId: member.membership, purposeOfUse,
      actor: { id: member.account, subject: member.subject, accountId: member.account, roles: [member.role], permissions,
        facilityIds: [member.facility], facilities: [], authenticationMethod: 'local' } };
  };

  /** A request received in the laboratory whose sample is tested, as lab-api's own commands leave it before a result. */
  const work = async (options: { of?: string; at?: string; samples?: number; facility?: string; acceptedAt?: string } = {}): Promise<Work> => {
    const made: Work = { order: randomUUID(), workItem: randomUUID(), accession: randomUUID(), accessionNumber: `LAB-WD-${key().toUpperCase()}`,
      execution: randomUUID(), specimen: randomUUID(), test: randomUUID() };
    const person = options.of ?? patient;
    const place = options.facility ?? facility;
    const staff = place === facility ? members.scientist! : place === smallLab ? members.alone! : members.elsewhere!;
    const orderer = members.doctor!;
    const at = options.acceptedAt ?? new Date().toISOString();
    await plant(async (client) => {
      await client.query(`insert into ehr.lab_requests (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
        test_code_system, test_code, test_display, priority, status) values ($1,$2,$3,$4,$5,$6,'http://loinc.org','2823-3','Potassium','urgent','active')`,
      [made.order, encounter, person, place, orderer.account, orderer.membership]);
      await client.query(`insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
        source_ehr_order_version, source_encounter_id, priority, test_code_system, test_code, test_name, requested_by, requested_at,
        accepted_by, accepted_by_membership_id, accepted_at, idempotency_key, request_sha256, correlation_id)
        values ($1,$2,$3,$3,$4,1,$5,'urgent','http://loinc.org','2823-3','Potassium',$6,$7,$8,$9,$7,$10,repeat('a',64),'lab-withdraw-fixture')`,
      [made.workItem, person, place, made.order, encounter, orderer.account, at, staff.account, staff.membership, key()]);
      await client.query(`insert into lab.work_item_requested_tests (id, work_item_id, facility_id, patient_id, ordinal, code_system, code, name)
        values ($1,$2,$3,$4,1,'http://loinc.org','2823-3','Potassium')`, [made.test, made.workItem, place, person]);
      await client.query(`insert into lab.accessions (id, accession_number, work_item_id, patient_id, facility_id, priority, created_by,
        created_by_membership_id, idempotency_key, request_sha256, correlation_id)
        values ($1,$2,$3,$4,$5,'urgent',$6,$7,$8,repeat('a',64),'lab-withdraw-fixture')`,
      [made.accession, made.accessionNumber, made.workItem, person, place, staff.account, staff.membership, key()]);
    });
    await sample(made, person, place, staff, 1, 'received', made.specimen, made.execution);
    return made;
  };
  const sample = async (on: Work, person: string, place: string, staff: Member, ordinal: number, status: string,
    specimen: string = randomUUID(), execution: string | null = randomUUID()) => {
    const requirement = randomUUID();
    await plant(async (client) => {
      await client.query(`insert into lab.specimen_requirements (id, accession_id, patient_id, facility_id, ordinal, specimen_type)
        values ($1,$2,$3,$4,$5,'whole blood')`, [requirement, on.accession, person, place, ordinal]);
      const taken = status === 'received';
      await client.query(`insert into lab.specimens (id, requirement_id, accession_id, patient_id, facility_id, specimen_type, status,
        collected_at, collected_by, collected_by_membership_id, received_at, received_by, received_by_membership_id, row_version)
        values ($1,$2,$3,$4,$5,'whole blood',$6,$7,$8,$9,$7,$8,$9,3)`, [specimen, requirement, on.accession, person, place, status,
        taken ? new Date() : null, taken ? staff.account : null, taken ? staff.membership : null]);
      if (execution) await client.query(`insert into lab.test_executions (id, accession_id, specimen_id, requested_test_id, patient_id,
        facility_id, status, started_by, started_by_membership_id, started_at, completed_by, completed_by_membership_id, completed_at,
        idempotency_key, request_sha256, correlation_id, row_version)
        values ($1,$2,$3,$4,$5,$6,'completed',$7,$8,now(),$7,$8,now(),$9,repeat('a',64),'lab-withdraw-fixture',2)`,
      [execution, on.accession, specimen, on.test, person, place, staff.account, staff.membership, key()]);
    });
    return { specimen, execution };
  };

  const entry = { expectedExecutionVersion: 2, resultType: 'numeric' as const, numericValue: 7.891, unit: 'mmol/L',
    referenceRange: '3.5-5.1', abnormalFlag: 'high' };
  const enter = async (on: { execution: string }, by = 'scientist', fields: object = {}) =>
    (await first.results.enterResult(as(by), on.execution, { ...entry, ...fields }, key())).id!;
  const governed = (expectedResultVersion: number) => ({ expectedResultVersion, occurredAt: new Date().toISOString(), reason: 'Checked against the print' });
  const verify = (result: string, version = 1, on = first) => on.results.verifyResult(as('colleague'), result, governed(version), key());
  const release = (result: string, version = 1, on = first) => on.results.releaseResult(as('colleague'), result, governed(version), key());
  const correct = (at: Work, result: string, version = 1, on = first) => on.results.correctResult(as('colleague'), at.execution, result,
    { ...entry, numericValue: 4.321, expectedResultVersion: version, reason: 'Read again after calibration' }, key());
  const withdraw = (result: string, version = 1, on = first, by = 'scientist', reason: WithdrawResultDto['reason'] = 'other_person', press = key()) =>
    on.results.withdrawResult(as(by), result, { expectedResultVersion: version, reason }, press);
  const releasedResult = async (at: Work, fields: object = {}) => {
    const result = await enter(at, 'scientist', fields);
    await verify(result);
    await release(result);
    return result;
  };
  /** A newer version as a lab-api that did not look for a withdrawal would save it. */
  const savedOnTop = (at: Work, result: string, version: number) => plant(async (client) => {
    await client.query('update lab.results set current_version=$2 where id=$1', [result, version]);
    await client.query(`insert into lab.result_revisions (result_id, execution_id, patient_id, facility_id, version, result_type,
      numeric_value, unit, reference_range, abnormal_flag, entered_by, entered_by_membership_id, correction_reason, idempotency_key,
      request_sha256, correlation_id, revision_kind, supersedes_version) values ($1,$2,$3,$4,$8,'numeric',$10,'mmol/L','3.5-5.1',
      'normal',$5,$6,'Read again',$7,repeat('a',64),'lab-withdraw-fixture','correction',$9)`,
    [result, at.execution, patient, facility, members.scientist!.account, members.scientist!.membership, key(), version, version - 1,
      version === 2 ? 4.321 : 5.432]);
  });
  const refused = (code: string, status?: number) => expect.objectContaining({ code, ...(status ? { status } : {}) });
  const settled = async <T>(promise: Promise<T>) => promise.then((value) => ({ value, error: undefined }), (error: unknown) => ({ value: undefined, error }));

  /** What is stored of a result: its version, withdrawals, releases, events and notices. */
  const stored = async (result: string, order: string) => {
    const [row] = await sql<{ version: string; revisions: string; withdrawn: string[]; releases: string; events: string; notices: string }>(`select
      r.current_version::text as version, (select count(*) from lab.result_revisions x where x.result_id=r.id)::text as revisions,
      array(select i.result_version::text||':'||i.reason from lab.result_invalidations i where i.result_id=r.id order by 1) as withdrawn,
      (select count(*) from lab.result_releases l where l.result_id=r.id)::text as releases,
      (select count(*) from lab.outbox_events o where o.aggregate_id=r.id and o.event_type='LabResultEnteredInError')::text as events,
      (select count(*) from ehr.order_notices n where n.order_id=$2 and n.kind='lab_result_withdrawn')::text as notices
      from lab.results r where r.id=$1`, [result, order]);
    return row!;
  };
  const audits = (result: string) => sql<{ action: string; details: Record<string, unknown> }>(`select action, details from audit.events
    where details->>'resultId'=$1 and action like 'lab.result.withdraw%' order by sequence_id`, [result]);

  /** The chart's recent results and staff chat (STAFF_LAB_QUERY), and the patient's own app and chat. */
  const charted = async (of = patient) => {
    // A database filled this moment has no statistics yet, and the chart's query then runs for half a minute.
    await sql('analyze lab.results, lab.result_revisions, lab.result_releases, lab.result_invalidations, lab.test_executions, lab.accessions, lab.work_items');
    return (await second.db.withTransaction(as('doctor'), (client) => client.query<{ id: string }>(STAFF_LAB_QUERY, [of, '']))).rows.map((row) => row.id);
  };
  /** The chart summary's read (STAFF_LAB_MARKED_QUERY): the newest released results and those being corrected. */
  const summarised = async () => (await second.db.withTransaction(as('doctor'), (client) =>
    client.query<{ id: string }>(STAFF_LAB_MARKED_QUERY, [patient]))).rows.map((row) => row.id);
  const patientSees = async () => {
    const session = { subject: patientSubject, accountId: patientAccount, patientId: patient, sessionId: patientSession };
    const own = new PatientResultsService(second.db, {} as LabWorkloadIdentityService, new AuditService(second.db));
    Object.assign(own, { identity: { authorizePatientSelf: async () => ({ ...session, expiresAt: new Date(Date.now() + 50_000).toISOString() }) } });
    const page = await own.read({ correlationId: `lab-withdraw-${run}-patient`, actor: { kind: 'patient', ...session }, header: () => undefined } as unknown as HidRequest);
    return page.records.map((row) => row.id);
  };
  const orderPage = async (order: string) => (await second.results.listReleasedForEhrOrder(as('doctor'), order)).results;
  const progress = async (order: string, asked = true) => (await second.progress.read(as('doctor'), { patientId: patient,
    sourceEhrOrderIds: [order] }, asked)).items[0]!.status;
  const flagged = async (order: string, asked = true) => (await second.progress.read(as('doctor'), { patientId: patient,
    sourceEhrOrderIds: [order] }, asked)).items[0]!.withdrawn;
  const listed = async (item: string) => {
    const found = (await second.list.list(as('colleague'))).items.find((row) => row.id === item);
    return found && [found.openWork, found.withdrawn];
  };

  beforeAll(async () => {
    jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const runtime = new URL(url!);
    runtime.searchParams.set('options', '-c role=hid_lab_api_runtime');
    Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: runtime.toString().replace(/^postgres:/, 'postgresql:'), DATABASE_SSL: 'false',
      DATABASE_POOL_MAX: '4', CORS_ORIGINS: 'https://ehr.test', LAB_SERVICE_IDENTITY_MODE: 'local-secret', LAB_INTERNAL_SERVICE_TOKEN: 'z'.repeat(32) });
    resetEnvironmentForTests();
    owner = new Pool({ connectionString: url, max: 3 });
    first = services(database());
    second = services(database());
    for (const row of await sql<{ role_code: string; permissions: string[] }>(`select role_code, array_agg(permission_code) as permissions
      from auth.role_permissions group by 1`)) permissionsOf[row.role_code] = row.permissions;
    const people: [string, string, string][] = [['scientist', 'lab', facility], ['colleague', 'lab', facility], ['gone', 'lab', facility],
      ['doctor', 'doctor', facility], ['clinician', 'clinician', facility], ['nurse', 'nurse', facility], ['pharmacist', 'pharmacist', facility],
      ['reception', 'receptionist', facility], ['manager', 'org_admin', facility], ['elsewhere', 'lab', otherFacility], ['alone', 'lab', smallLab]];
    await plant(async (client) => {
      const organizations = new Map<string, string>();
      for (const [place, name] of [[facility, 'Hospital'], [otherFacility, 'Other'], [smallLab, 'Small']] as const) {
        const organization = randomUUID();
        organizations.set(place, organization);
        await client.query('insert into identity.organizations (id, name, slug) values ($1,$2,$3)', [organization, `Withdraw ${name}`,
          `withdraw-${name.toLowerCase()}-${run}`]);
        await client.query(`insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
          values ($1,$2,$3,$4,'Africa/Lagos',true,'verified')`, [place, organization, `Withdraw ${name}`, `WD-${name}-${run}`.toUpperCase()]);
      }
      for (const [name, role, place] of people) {
        const member: Member = { account: randomUUID(), subject: `synthetic:withdraw:${name}:${run}`, membership: randomUUID(), role, facility: place };
        members[name] = member;
        const staff = randomUUID();
        const email = `${name}-${run}@example.invalid`;
        await client.query(`insert into auth.accounts (id, subject, email, display_name, status) values ($1,$2,$3,$4,'active')`,
          [member.account, member.subject, email, `Synthetic ${name}`]);
        await client.query(`insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
          values ($1,$2,$3,$4,'verified',$5)`, [staff, member.account, `Synthetic ${name}`, email, role]);
        await client.query(`insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
          membership_role, app_role, is_primary, active) values ($1,$2,$3,$4,$5,$6,$6,true,true)`,
        [member.membership, staff, member.account, organizations.get(place), place, role]);
        await client.query(`insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
          values (gen_random_uuid(),$1,$2,'facility',$3,$4,'Synthetic withdraw fixture')`, [member.account, role, member.membership, place]);
        // The patient's own consent, for everyone at the hospital but its laboratory.
        if (place === facility && role !== 'lab') await client.query(`insert into identity.consent_grants (id, patient_id, staff_id, account_id,
          membership_id, facility_id, scope, status, reason, starts_at, expires_at, break_glass, purpose_of_use) values (gen_random_uuid(),$1,$2,$3,$4,$5,
          'write_records','active','Synthetic consent',now()-interval '1 hour',now()+interval '1 day',false,'direct-care')`,
        [patient, staff, member.account, member.membership, place]);
      }
      await client.query(`insert into auth.accounts (id, subject, email, display_name, status) values ($1,$2,$3,'Synthetic Patient','active')`,
        [patientAccount, patientSubject, `patient-${run}@example.invalid`]);
      await client.query(`insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob, status)
        values ($1,$2,$3,'Synthetic','Patient','Synthetic Patient','female','1990-01-02','active')`, [patient, patientAccount, healthId('W')]);
      await client.query(`insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
        authentication_method, issued_at, expires_at, absolute_expires_at, session_kind, patient_id) values ($1,$2,$1,$3,gen_random_uuid(),1,'password',
        now()-interval '1 minute',now()+interval '1 hour',now()+interval '2 hours','patient',$4)`,
      [patientSession, patientAccount, run.padEnd(64, '0'), patient]);
      await client.query(`insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status, started_at, ended_at)
        values ($1,$2,$3,$4,$5,'ambulatory','completed',now()-interval '1 hour',now())`, [encounter, patient, facility, members.doctor!.account, members.doctor!.membership]);
    });
    await sql('update ehr.order_notice_switch set enabled = true');
  });

  afterEach(() => { for (const db of databases) db.pause = undefined; });
  afterAll(async () => {
    for (const db of databases) await db.onApplicationShutdown();
    await owner?.end();
    jest.restoreAllMocks();
  });

  it('a released result of the wrong patient, withdrawn by a lab member without the patient\'s consent, is gone from every reader and still stored', async () => {
    const at = await work();
    const result = await releasedResult(at);
    // Before: every reader shows it.
    expect(await charted()).toContain(result);
    expect(await summarised()).toContain(result);
    expect(await patientSees()).toContain(result);
    const [before] = await orderPage(at.order);
    expect(before).toMatchObject({ id: result, status: 'released', revisions: [{ numericValue: 7.891, releasedAt: expect.any(Date) }] });
    expect(await progress(at.order)).toBe('results_ready');
    expect(await flagged(at.order)).toBeUndefined();
    expect(await listed(at.workItem)).toEqual([false, undefined]);

    const answer = await withdraw(result);
    expect(answer).toMatchObject({ alreadyWithdrawn: false, withdrawal: { reason: 'other_person', byYou: true, wasReleased: true },
      result: { id: result, status: 'entered_in_error', currentReleasedVersion: null } });

    expect(await charted()).not.toContain(result);
    expect(await summarised()).not.toContain(result);
    expect(await patientSees()).not.toContain(result);
    const page = await orderPage(at.order);
    expect(page).toEqual([{ id: result, executionId: at.execution, status: 'entered_in_error', verificationStatus: 'entered_in_error', currentVersion: 1,
      currentReleasedVersion: null, correctionPending: false, revisions: [],
      withdrawal: { at: answer.withdrawal.at, reason: 'other_person', releasedAt: before!.revisions[0]!.releasedAt, wasCritical: false } }]);
    expect(await progress(at.order)).toBe('result_withdrawn');
    expect(await progress(at.order, false)).toBe('sample_collected');
    expect([await flagged(at.order), await flagged(at.order, false)]).toEqual([true, undefined]);
    expect(await listed(at.workItem)).toEqual([false, true]);
    // The laboratory still reads the value, with who asked and why.
    const history = await second.results.getResultHistory(as('colleague'), result);
    expect(history).toMatchObject({ currentReleasedVersion: null, withdrawal: { reason: 'other_person', byYou: false } });
    expect(history.revisions.map((revision) => revision.numericValue)).toEqual([7.891]);

    expect(await stored(result, at.order)).toEqual({ version: '1', revisions: '1', withdrawn: ['1:other_person'], releases: '1', events: '1', notices: '1' });
    const [row] = await sql(`select patient_id::text, facility_id::text, actor_id::text, actor_membership_id::text, disposition, reason
      from lab.result_invalidations where result_id=$1`, [result]);
    expect(row).toEqual({ patient_id: patient, facility_id: facility, actor_id: members.scientist!.account,
      actor_membership_id: members.scientist!.membership, disposition: 'entered_in_error', reason: 'other_person' });
    expect(await audits(result)).toEqual([{ action: 'lab.result.withdraw', details: { resultId: result, resultVersion: 1, reason: 'other_person',
      releasedVersions: [1], correctionPending: false, basis: 'own-work' } }]);
    // No value and no name in the event, the audit row or the notice.
    const traces = await sql<{ trace: string }>(`select to_jsonb(o)::text as trace from lab.outbox_events o where o.aggregate_id=$1::uuid
        and o.event_type='LabResultEnteredInError'
      union all select e.details::text from audit.events e where e.details->>'resultId'=$1::text and e.action like 'lab.result.withdraw%'
      union all select to_jsonb(n)::text from ehr.order_notices n where n.order_id=$2 and n.kind='lab_result_withdrawn'`, [result, at.order]);
    expect(traces).toHaveLength(3);
    for (const { trace } of traces) expect(trace).not.toMatch(/7\.891|mmol|Synthetic/);
    const [notice] = await sql(`select recipient_account_id::text as recipient, needs_seen from ehr.order_notices where order_id=$1
      and kind='lab_result_withdrawn'`, [at.order]);
    expect(notice).toEqual({ recipient: members.doctor!.account, needs_seen: false });
  });

  describe('two at the same moment, each on its own connection', () => {
    // The command that starts first has read its snapshot and stops; the other is saved; the first goes on.
    /** Runs `slow` until it has passed `at`, then `quick` to its end, then the rest of `slow`. */
    const overtaken = async <A, B>(at: Pause['after'], slow: (on: typeof first) => Promise<A>, quick: (on: typeof first) => Promise<B>) => {
      const pause = pauseAfter(at);
      first.db.pause = pause;
      first.db.attempts = 0;
      const running = settled(slow(first));
      await Promise.race([pause.reached, running]);
      const quickly = await settled(quick(second));
      pause.resume();
      return { slow: await running, quick: quickly, attempts: first.db.attempts };
    };
    /** Runs `holder` until it has written, then starts `waiter`, which waits for it, then ends both. */
    const queued = async <A, B>(at: RegExp, holder: (on: typeof first) => Promise<A>, waiter: (on: typeof first) => Promise<B>) => {
      const pause = pauseAfter(at);
      first.db.pause = pause;
      const holding = settled(holder(first));
      await Promise.race([pause.reached, holding]);
      const waiting = settled(waiter(second));
      await new Promise((resolve) => setTimeout(resolve, 300));
      pause.resume();
      return { holder: await holding, waiter: await waiting };
    };

    it.each([['just started', START], ['that has locked its execution', /for update of e/]] as const)(
      'correction %s, withdrawal saved: the correction is refused and the result stays withdrawn', async (_stage, stage) => {
      const at = await work();
      const result = await releasedResult(at);
      const met = await overtaken(stage, (on) => correct(at, result, 1, on), (on) => withdraw(result, 1, on));
      expect(met.quick.error).toBeUndefined();
      expect(met.slow.error).toEqual(refused('LAB_RESULT_WITHDRAWN', 409));
      // PostgreSQL stopped the correction and the service ran it again.
      expect(met.attempts).toBeGreaterThan(1);
      expect(await stored(result, at.order)).toMatchObject({ version: '1', revisions: '1', withdrawn: ['1:other_person'], events: '1', notices: '1' });
      expect(await charted()).not.toContain(result);
      expect(await patientSees()).not.toContain(result);
    });

    it('correction past its own look for a withdrawal, withdrawal pressed: the correction is saved first and the withdrawal is 412', async () => {
      const at = await work();
      const result = await releasedResult(at);
      const met = await queued(/from lab\.result_invalidations where/, (on) => correct(at, result, 1, on), (on) => withdraw(result, 1, on));
      expect(met.holder.error).toBeUndefined();
      expect(met.waiter.error).toEqual(refused('VERSION_CONFLICT', 412));
      expect(await stored(result, at.order)).toMatchObject({ version: '2', withdrawn: [], events: '0' });
      // Asked once more for the version now there, it goes, the released one with it.
      await expect(withdraw(result, 2)).resolves.toMatchObject({ withdrawal: { wasReleased: true } });
      expect(await stored(result, at.order)).toMatchObject({ version: '2', withdrawn: ['2:other_person'], notices: '1' });
    });

    it('withdrawal started, correction saved: the withdrawal is 412', async () => {
      const at = await work();
      const result = await releasedResult(at);
      const met = await overtaken(START, (on) => withdraw(result, 1, on), (on) => correct(at, result, 1, on));
      expect(met.quick.error).toBeUndefined();
      expect(met.slow.error).toEqual(refused('VERSION_CONFLICT', 412));
      expect(await stored(result, at.order)).toMatchObject({ version: '2', withdrawn: [] });
    });

    it('withdrawal written and not yet saved, correction pressed: the correction is refused', async () => {
      const at = await work();
      const result = await releasedResult(at);
      const met = await queued(/insert into lab\.result_invalidations/, (on) => withdraw(result, 1, on), (on) => correct(at, result, 1, on));
      expect(met.holder.error).toBeUndefined();
      expect(met.waiter.error).toEqual(refused('LAB_RESULT_WITHDRAWN', 409));
      expect(await stored(result, at.order)).toMatchObject({ version: '1', revisions: '1', withdrawn: ['1:other_person'] });
    });

    it.each(['check', 'release'] as const)('%s and withdrawal, in every order: it always ends withdrawn', async (command) => {
      const prepare = async () => {
        const at = await work();
        const result = await enter(at);
        if (command === 'release') await verify(result);
        return { at, result };
      };
      const act = command === 'check' ? verify : release;
      const write = command === 'check' ? /insert into lab\.result_verifications/ : /insert into lab\.result_releases/;
      const wasReleased = command === 'release';

      const late = await prepare();
      const lateCommand = await overtaken(START, (on) => act(late.result, 1, on), (on) => withdraw(late.result, 1, on));
      expect(lateCommand.quick.value).toMatchObject({ withdrawal: { wasReleased: false } });
      expect(lateCommand.slow.error).toEqual(refused('LAB_RESULT_WITHDRAWN', 409));

      const early = await prepare();
      const lateWithdrawal = await overtaken(START, (on) => withdraw(early.result, 1, on), (on) => act(early.result, 1, on));
      expect(lateWithdrawal.quick.error).toBeUndefined();
      expect(lateWithdrawal.slow.value).toMatchObject({ alreadyWithdrawn: false, withdrawal: { wasReleased } });

      const waited = await prepare();
      const waiting = await queued(write, (on) => act(waited.result, 1, on), (on) => withdraw(waited.result, 1, on));
      expect(waiting.holder.error).toBeUndefined();
      expect(waiting.waiter.value).toMatchObject({ withdrawal: { wasReleased } });

      const held = await prepare();
      const holding = await queued(/insert into lab\.result_invalidations/, (on) => withdraw(held.result, 1, on), (on) => act(held.result, 1, on));
      expect(holding.holder.error).toBeUndefined();
      expect(holding.waiter.error).toEqual(refused('LAB_RESULT_WITHDRAWN', 409));

      for (const [one, notices] of [[late, '0'], [early, wasReleased ? '1' : '0'], [waited, wasReleased ? '1' : '0'], [held, '0']] as const) {
        expect(await stored(one.result, one.at.order)).toMatchObject({ withdrawn: ['1:other_person'], events: '1', releases: notices, notices });
        expect(await charted()).not.toContain(one.result);
      }
    });

    it('two withdrawals: one row, one event, one notice, and the other is told it is withdrawn already', async () => {
      for (const meet of [
        (result: string) => overtaken(START, (on) => withdraw(result, 1, on, 'colleague', 'sample_mix_up'), (on) => withdraw(result, 1, on))
          .then((met) => ({ winner: met.quick, other: met.slow })),
        (result: string) => queued(/insert into lab\.result_invalidations/, (on) => withdraw(result, 1, on),
          (on) => withdraw(result, 1, on, 'colleague', 'sample_mix_up')).then((met) => ({ winner: met.holder, other: met.waiter }))]) {
        const at = await work();
        const result = await releasedResult(at);
        const { winner, other } = await meet(result);
        expect(winner.value).toMatchObject({ alreadyWithdrawn: false });
        expect(other.value).toMatchObject({ alreadyWithdrawn: true,
          withdrawal: { at: winner.value!.withdrawal.at, reason: 'other_person', byYou: false, wasReleased: true } });
        expect(await stored(result, at.order)).toMatchObject({ withdrawn: ['1:other_person'], events: '1', notices: '1' });
        expect((await audits(result)).map((row) => [row.action, row.details.reason])).toEqual([['lab.result.withdraw', 'other_person'],
          ['lab.result.withdraw.repeat', 'sample_mix_up']]);
      }
    });

    it('the same press sent twice at once gives both the same answer and stores one withdrawal', async () => {
      const at = await work();
      const result = await releasedResult(at);
      const press = key();
      const [one, two] = await Promise.all([withdraw(result, 1, first, 'scientist', 'other_person', press),
        withdraw(result, 1, second, 'scientist', 'other_person', press)]);
      expect(two).toEqual(one);
      expect(one.alreadyWithdrawn).toBe(false);
      expect(await stored(result, at.order)).toMatchObject({ withdrawn: ['1:other_person'], events: '1', notices: '1' });
      expect(await audits(result)).toHaveLength(1);
    });

    // Either side may win a round, and one of them often wins all: both orders are forced above.
    it('left to chance, twenty times, a saved withdrawal is never followed by a correction', async () => {
      for (let round = 0; round < 20; round += 1) {
        const at = await work();
        const result = await releasedResult(at);
        const later = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
        const [correction, withdrawal] = await Promise.all([
          settled(later(round % 5 === 0 ? 0 : round % 7).then(() => correct(at, result, 1, first))),
          settled(later(round % 3).then(() => withdraw(result, 1, second)))]);
        const now = await stored(result, at.order);
        if (withdrawal.error) {
          expect(withdrawal.error).toEqual(refused('VERSION_CONFLICT', 412));
          expect(correction.error).toBeUndefined();
          expect(now).toMatchObject({ version: '2', withdrawn: [] });
        } else {
          expect(correction.error).toEqual(refused('LAB_RESULT_WITHDRAWN', 409));
          expect(now).toMatchObject({ version: '1', withdrawn: ['1:other_person'] });
        }
      }
    });
  });

  describe('once withdrawn', () => {
    it('is not corrected, checked or released again, from any stage', async () => {
      const released = await work();
      const releasedId = await releasedResult(released);
      const entered = await work();
      const enteredId = await enter(entered);
      const checked = await work();
      const checkedId = await enter(checked);
      await verify(checkedId);
      for (const [at, result] of [[released, releasedId], [entered, enteredId], [checked, checkedId]] as const) {
        await withdraw(result, 1, first, 'colleague');
        for (const call of [correct(at, result), verify(result), release(result)]) {
          await expect(call).rejects.toMatchObject({ status: 409, code: 'LAB_RESULT_WITHDRAWN' });
        }
      }
      // Withdrawn before release: nobody outside the laboratory was told, and the order says so.
      for (const at of [entered, checked]) {
        expect(await orderPage(at.order)).toEqual([]);
        expect(await progress(at.order)).toBe('result_withdrawn');
        expect(await listed(at.workItem)).toEqual([false, true]);
      }
      expect(await stored(enteredId, entered.order)).toMatchObject({ withdrawn: ['1:other_person'], notices: '0' });
    });

    it('a correction that was waiting, and one released, go with the released version', async () => {
      const at = await work();
      const waiting = await releasedResult(at);
      await correct(at, waiting);
      expect(await orderPage(at.order)).toMatchObject([{ correctionPending: true, revisions: [{ numericValue: 7.891 }] }]);
      await withdraw(waiting, 2);
      const again = await work();
      const corrected = await releasedResult(again);
      await correct(again, corrected);
      await first.results.verifyResult(as('scientist'), corrected, governed(2), key());
      await release(corrected, 2);
      await withdraw(corrected, 2);
      for (const [one, result] of [[at, waiting], [again, corrected]] as const) {
        const page = await orderPage(one.order);
        expect(page).toMatchObject([{ id: result, status: 'entered_in_error', correctionPending: false, revisions: [], withdrawal: { reason: 'other_person' } }]);
        expect(JSON.stringify(page)).not.toMatch(/7\.891|4\.321/);
        expect(await charted()).not.toContain(result);
        expect(await patientSees()).not.toContain(result);
        expect(await stored(result, one.order)).toMatchObject({ version: '2', revisions: '2', withdrawn: ['2:other_person'], notices: '1' });
      }
      expect((await audits(waiting))[0]?.details).toMatchObject({ resultVersion: 2, releasedVersions: [1], correctionPending: true });
    });

    it('a version saved above it by a lab-api that did not look is not corrected, checked or released, and is withdrawn too', async () => {
      const at = await work();
      const result = await releasedResult(at);
      await withdraw(result);
      await savedOnTop(at, result, 2);
      for (const call of [() => correct(at, result, 2), () => verify(result, 2), () => release(result, 2)]) {
        await expect(call()).rejects.toMatchObject({ status: 409, code: 'LAB_RESULT_WITHDRAWN' });
      }
      expect(await stored(result, at.order)).toMatchObject({ version: '2', revisions: '2', withdrawn: ['1:other_person'], releases: '1' });
      // Nobody outside the laboratory reads a value, or that a correction is on its way.
      const page = await orderPage(at.order);
      expect(page).toMatchObject([{ id: result, status: 'entered_in_error', correctionPending: false }]);
      expect(JSON.stringify(page)).not.toMatch(/7\.891|4\.321/);
      expect(await charted()).not.toContain(result);
      expect(await summarised()).not.toContain(result);
      expect(await patientSees()).not.toContain(result);
      await expect(withdraw(result, 2)).resolves.toMatchObject({ alreadyWithdrawn: false, withdrawal: { wasReleased: true } });
      expect(await stored(result, at.order)).toMatchObject({ withdrawn: ['1:other_person', '2:other_person'] });
      expect(await listed(at.workItem)).toEqual([false, true]);
      expect(await progress(at.order)).toBe('result_withdrawn');
    });

    it('version 1 is never shown again when the withdrawal is on a waiting version 2 and a version 3 is saved above it', async () => {
      const at = await work();
      const result = await releasedResult(at);
      await correct(at, result);
      await withdraw(result, 2);
      await savedOnTop(at, result, 3);
      const seen = async () => {
        const page = await orderPage(at.order);
        expect(page).toMatchObject([{ id: result, status: 'entered_in_error', correctionPending: false, revisions: [], withdrawal: { reason: 'other_person' } }]);
        expect(JSON.stringify(page)).not.toMatch(/7\.891|4\.321|5\.432/);
        expect(await charted()).not.toContain(result);
        expect(await summarised()).not.toContain(result);
        expect(await patientSees()).not.toContain(result);
        expect(await listed(at.workItem)).toEqual([false, true]);
        expect(await progress(at.order)).toBe('result_withdrawn');
        const history = await second.results.getResultHistory(as('colleague'), result);
        expect(history).toMatchObject({ currentReleasedVersion: null });
        expect(history.revisions.map((revision) => revision.verificationStatus)).toEqual(['entered_in_error', 'entered_in_error', 'entered_in_error']);
      };
      await seen();
      for (const call of [() => correct(at, result, 3), () => verify(result, 3), () => release(result, 3)]) {
        await expect(call()).rejects.toMatchObject({ status: 409, code: 'LAB_RESULT_WITHDRAWN' });
      }
      await seen();
      // The laboratory can still withdraw version 3 too.
      await expect(withdraw(result, 3)).resolves.toMatchObject({ alreadyWithdrawn: false, withdrawal: { wasReleased: true } });
      expect(await orderPage(at.order)).toMatchObject([{ id: result, status: 'entered_in_error', revisions: [], withdrawal: { reason: 'other_person' } }]);
      expect(await listed(at.workItem)).toEqual([false, true]);
      expect(await progress(at.order)).toBe('result_withdrawn');
    });

    it.each([['the released version', 1], ['a waiting correction', 2]] as const)(
      'stays withdrawn when %s was withdrawn and a lab-api that does not look for a withdrawal releases a newer one', async (_which, version) => {
      const at = await work();
      const result = await releasedResult(at);
      if (version === 2) await correct(at, result);
      await withdraw(result, version);
      // The database itself takes the correction, the check by a second person and the release.
      const older = services(database());
      jest.spyOn(older.results as unknown as { refuseWithdrawn: () => Promise<void> }, 'refuseWithdrawn').mockResolvedValue(undefined);
      await correct(at, result, version, older);
      await older.results.verifyResult(as('scientist'), result, governed(version + 1), key());
      await release(result, version + 1, older);
      expect(await stored(result, at.order)).toMatchObject({ version: String(version + 1), withdrawn: [`${version}:other_person`], releases: '2' });

      const page = await orderPage(at.order);
      expect(page).toMatchObject([{ id: result, status: 'entered_in_error', currentReleasedVersion: null, correctionPending: false, revisions: [],
        withdrawal: { reason: 'other_person', wasCritical: false } }]);
      expect(JSON.stringify(page)).not.toMatch(/7\.891|4\.321/);
      expect(await charted()).not.toContain(result);
      expect(await patientSees()).not.toContain(result);
      expect(await progress(at.order)).toBe('result_withdrawn');
      expect(await listed(at.workItem)).toEqual([false, true]);
      expect(await second.results.getResultHistory(as('colleague'), result)).toMatchObject({ status: 'entered_in_error', currentReleasedVersion: null });
    });

    it('typed again on the same test, it is refused and nothing is stored', async () => {
      const at = await work();
      const result = await releasedResult(at);
      await withdraw(result);
      await expect(enter(at)).rejects.toMatchObject({ status: 409, code: 'LAB_RESULT_WITHDRAWN' });
      expect(await stored(result, at.order)).toMatchObject({ version: '1', revisions: '1', withdrawn: ['1:other_person'] });
    });

    it('a critical result keeps the notice that must be marked seen, beside the withdrawal\'s', async () => {
      const at = await work();
      const result = await releasedResult(at, { abnormalFlag: 'critical_candidate' });
      await withdraw(result, 1, first, 'colleague', 'result_not_reliable');
      expect(await orderPage(at.order)).toMatchObject([{ revisions: [], withdrawal: { reason: 'result_not_reliable', wasCritical: true } }]);
      expect(await sql(`select kind, needs_seen from ehr.order_notices where order_id=$1 order by kind`, [at.order]))
        .toEqual([{ kind: 'lab_result_critical', needs_seen: true }, { kind: 'lab_result_withdrawn', needs_seen: false }]);
    });

    it('a second person gets the first one\'s time and reason; the same press the same answer; the key with other content 409', async () => {
      const at = await work();
      const result = await releasedResult(at);
      const press = key();
      const answer = await withdraw(result, 1, first, 'scientist', 'sample_unusable', press);
      await expect(withdraw(result, 1, second, 'scientist', 'sample_unusable', press)).resolves.toEqual(answer);
      await expect(withdraw(result, 1, first, 'scientist', 'other_person', press)).rejects.toMatchObject({ status: 409, code: 'IDEMPOTENCY_CONFLICT' });
      await expect(withdraw(result, 1, first, 'colleague', 'other_person')).resolves.toMatchObject({ alreadyWithdrawn: true,
        withdrawal: { at: answer.withdrawal.at, reason: 'sample_unusable', byYou: false } });
      expect(await stored(result, at.order)).toMatchObject({ withdrawn: ['1:sample_unusable'], events: '1', notices: '1' });
      expect((await audits(result)).map((row) => row.action)).toEqual(['lab.result.withdraw', 'lab.result.withdraw.repeat']);
    });

    it('is hidden even when the doctor\'s notice cannot be written', async () => {
      const at = await work();
      const result = await releasedResult(at);
      const gaps = async () => (await sql<{ count: string }>(`select count(*)::text from ehr.order_notice_gaps where kind='lab_result_withdrawn'`))[0]!.count;
      const before = Number(await gaps());
      await sql('alter table ehr.order_notices rename to order_notices_kept');
      try {
        await expect(withdraw(result)).resolves.toMatchObject({ alreadyWithdrawn: false });
      } finally {
        await sql('alter table ehr.order_notices_kept rename to order_notices');
      }
      expect(await stored(result, at.order)).toMatchObject({ withdrawn: ['1:other_person'], notices: '0' });
      expect(Number(await gaps())).toBe(before + 1);
      expect(await charted()).not.toContain(result);
    });
  });

  describe('who may', () => {
    it('only the lab role holds the permission, and every other role is refused though it holds the patient\'s consent', async () => {
      expect(Object.keys(permissionsOf).filter((role) => permissionsOf[role]!.includes('lab.result.entered-in-error'))).toEqual(['lab']);
      const at = await work();
      const result = await releasedResult(at);
      for (const name of ['doctor', 'clinician', 'nurse', 'pharmacist', 'reception', 'manager']) {
        await expect(withdraw(result, 1, first, name)).rejects.toMatchObject({ status: 403, code: 'LAB_EXECUTION_ACCESS_DENIED' });
      }
      expect(await stored(result, at.order)).toMatchObject({ withdrawn: [] });
      expect(await audits(result)).toEqual([]);
    });

    it('another facility and a member whose membership ended get "not found"; only direct care is taken', async () => {
      const at = await work();
      const result = await releasedResult(at);
      await sql('update identity.staff_facility_memberships set active=false where id=$1', [members.gone!.membership]);
      for (const name of ['elsewhere', 'gone']) {
        await expect(withdraw(result, 1, first, name)).rejects.toMatchObject({ status: 404, code: 'LAB_RESULT_NOT_FOUND' });
      }
      for (const purpose of ['emergency', 'healthcare-operations'] as const) {
        await expect(first.results.withdrawResult(as('scientist', purpose), result, { expectedResultVersion: 1, reason: 'other_person' }, key()))
          .rejects.toMatchObject({ status: 400, code: 'PURPOSE_OF_USE_REQUIRED' });
      }
      expect(await stored(result, at.order)).toMatchObject({ withdrawn: [] });
    });

    it('the only person of a laboratory withdraws their own entry', async () => {
      const at = await work({ facility: smallLab });
      const result = await enter(at, 'alone');
      await expect(withdraw(result, 1, first, 'alone', 'wrong_test_or_double')).resolves.toMatchObject({ withdrawal: { byYou: true, wasReleased: false } });
      expect(await stored(result, at.order)).toMatchObject({ withdrawn: ['1:wrong_test_or_double'] });
    });

    it('a record joined to another can be withdrawn on; one marked dead or inactive, or a patient who blocked the facility, is "not found"', async () => {
      const person = randomUUID();
      await sql(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, status)
        values ($1,$2,'Synthetic','Joined','Synthetic Joined','female','active')`, [person, healthId('J')]);
      const one = await work({ of: person });
      const result = await releasedResult(one);
      const mark = (status: string) => plant(async (client) => { await client.query('update identity.patients set status=$2 where id=$1', [person, status]); });
      for (const status of ['deceased', 'inactive']) {
        await mark(status);
        await expect(withdraw(result)).rejects.toMatchObject({ status: 404, code: 'LAB_RESULT_NOT_FOUND' });
      }
      await mark('active');
      const directive = randomUUID();
      await plant(async (client) => {
        await client.query(`insert into identity.consent_directives (id, patient_id, source_system, current_version, row_version)
          values ($1,$2,'hid',1,1)`, [directive, person]);
        await client.query(`insert into identity.consent_directive_versions (id, directive_id, patient_id, version_no, status, provision_type,
          grantee_type, grantee_id, starts_at, source_reference, reason, content_sha256) values (gen_random_uuid(),$1,$2,1,'active','deny','facility',$3,
          now()-interval '1 minute','synthetic','Synthetic block',repeat('a',64))`, [directive, person, facility]);
      });
      await expect(withdraw(result)).rejects.toMatchObject({ status: 404, code: 'LAB_RESULT_NOT_FOUND' });
      await plant(async (client) => {
        await client.query('delete from identity.consent_directive_versions where directive_id=$1', [directive]);
        await client.query('delete from identity.consent_directives where id=$1', [directive]);
        await client.query(`insert into identity.patient_merges (id, facility_id, source_patient_id, target_patient_id, requested_by_account_id,
          requested_by_membership_id, reason, status, request_idempotency_key, request_sha256, decided_by_account_id, decided_by_membership_id,
          decided_at, decision_idempotency_key, decision_request_sha256, merged_at, undo_until) values (gen_random_uuid(),$1,$2,$3,$4,$5,'Synthetic join',
          'merged',$6,repeat('a',64),$4,$5,now(),$7,repeat('b',64),now(),now()+interval '30 days')`,
        [facility, person, patient, members.manager!.account, members.manager!.membership, key(), key()]);
      });
      await mark('merged');
      expect(await charted()).toContain(result);
      await expect(withdraw(result)).resolves.toMatchObject({ alreadyWithdrawn: false, withdrawal: { wasReleased: true } });
      expect(await charted()).not.toContain(result);
    });

    it('an order from another facility is refused here, whatever basis the member has', async () => {
      const at = await work();
      const result = await releasedResult(at);
      await plant(async (client) => { await client.query('update lab.work_items set order_route_id=gen_random_uuid(), ordering_facility_id=$2 where id=$1', [at.workItem, otherFacility]); });
      const routed = (outcome: string) => ({ authorize: async () => (outcome === 'route' ? { basis: 'order-route', orderRouteId: at.workItem }
        : { basis: 'consent' }) }) as unknown as LabOrderRouteAccess;
      for (const outcome of ['route', 'consent']) {
        const service = new LabExecutionsService(new Unrestricted() as unknown as DatabaseService, new AuditService(first.db), routed(outcome));
        await expect(service.withdrawResult(as('scientist'), result, { expectedResultVersion: 1, reason: 'other_person' }, key()))
          .rejects.toMatchObject({ status: 409, code: 'ORDER_FROM_ANOTHER_FACILITY' });
      }
      expect(await stored(result, at.order)).toMatchObject({ withdrawn: [] });
    });
  });

  describe('the lists', () => {
    it('two samples: the request stays open while another sample has work, and says so to the doctor', async () => {
      const at = await work();
      const other = await sample(at, patient, facility, members.scientist!, 2, 'received');
      const result = await releasedResult(at);
      await withdraw(result);
      expect(await listed(at.workItem)).toEqual([true, undefined]);
      expect(await progress(at.order)).toBe('sample_collected');
      expect(await flagged(at.order)).toBe(true);
      // The other sample's result, released: ready. Withdrawn as well: closed.
      const otherResult = await releasedResult({ ...at, execution: other.execution! });
      expect(await listed(at.workItem)).toEqual([false, undefined]);
      expect(await progress(at.order)).toBe('results_ready');
      expect(await flagged(at.order)).toBe(true);
      expect(await flagged(at.order, false)).toBeUndefined();
      await withdraw(otherResult);
      expect(await listed(at.workItem)).toEqual([false, true]);
      expect(await progress(at.order)).toBe('result_withdrawn');
      expect(await orderPage(at.order)).toHaveLength(2);
      // A new sample asked for: open again. Rejected: closed.
      const third = await sample(at, patient, facility, members.scientist!, 3, 'required', randomUUID(), null);
      expect(await listed(at.workItem)).toEqual([true, undefined]);
      expect(await progress(at.order)).toBe('sample_collected');
      await plant(async (client) => { await client.query(`update lab.specimens set status='cancelled' where id=$1`, [third.specimen]); });
      expect(await listed(at.workItem)).toEqual([false, true]);
      expect(await progress(at.order)).toBe('result_withdrawn');
    });

    it('a result older than 90 days, and one beyond the 200 rows, is found by its sample number and withdrawn', async () => {
      const old = await work({ acceptedAt: '2025-01-02T09:00:00Z' });
      const result = await releasedResult(old);
      expect(await listed(old.workItem)).toBeUndefined();
      const found = await second.list.list(as('colleague'), ` ${old.accessionNumber.toLowerCase()} `);
      expect(found.items).toMatchObject([{ id: old.workItem, accessionNumber: old.accessionNumber, openWork: false, specimenStatuses: ['received'] }]);
      expect(found.items[0]).not.toHaveProperty('withdrawn');
      await withdraw(result);
      expect((await second.list.list(as('colleague'), old.accessionNumber)).items).toMatchObject([{ id: old.workItem, openWork: false, withdrawn: true }]);
      // The member of another facility, and a number not in use, get an empty list.
      expect((await second.list.list(as('elsewhere'), old.accessionNumber)).items).toEqual([]);
      expect((await second.list.list(as('colleague'), 'LAB-WD-NOT-IN-USE')).items).toEqual([]);

      const newest = await work({ acceptedAt: '2026-01-01T00:00:00Z' });
      const beyond = await releasedResult(newest);
      for (let n = 0; n < 200; n += 1) await work({ acceptedAt: '2025-06-01T00:00:00Z' });
      expect((await second.list.list(as('colleague'))).items).toHaveLength(200);
      expect(await listed(newest.workItem)).toBeUndefined();
      expect((await second.list.list(as('colleague'), newest.accessionNumber)).items).toMatchObject([{ id: newest.workItem }]);
      await expect(withdraw(beyond)).resolves.toMatchObject({ alreadyWithdrawn: false });
    });
  });

  /** The service's statements as the database's owner, for a routed row this fixture has no live route for. */
  class Unrestricted {
    async withTransaction<Result>(context: DataAccessContext, operation: (client: PoolClient) => Promise<Result>): Promise<Result> {
      const client = await owner.connect();
      try {
        await client.query('begin');
        await client.query(`select set_config('app.actor_subject',$1,true),set_config('app.facility_id',$2,true),set_config('app.membership_id',$3,true)`,
          [context.actor.subject, context.facilityId, context.membershipId]);
        return await operation(client);
      } finally {
        await client.query('rollback');
        client.release();
      }
    }
  }
});
