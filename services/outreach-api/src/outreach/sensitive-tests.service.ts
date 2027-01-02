import { Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { AuditService } from '../audit/audit.service';
import { requestDigest } from '../common/idempotency';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import type { SaveRegistrationSensitiveTestsDto, SaveSensitiveTestDto } from './dto/registration-sensitive-tests.dto';
import { ENDED_CAMPAIGN_RULES, lockCampaignEnd, savedResultsKept, sensitiveTestAfterEnd,
  type EndedCampaignRules } from './ended-campaign';
import { outreachRuleProblem } from './outreach-tenant';
import { ReadTurns } from './read-turns';
import { NAME_READS_AT_ONCE, withRecordedByNames } from './recorded-by';
import { assertSensitiveTestComplete, normalizeSensitiveTests, pregnancyTestNotApplicable,
  registrationSensitiveTests, sameSensitiveTest, sensitiveTestOff, sensitiveTestsEnabled, sensitiveTestsRefusal,
  type RegistrationSensitiveTests, type SensitiveTestCode, type SensitiveTestFields,
  type SensitiveTestRow } from './registration-sensitive-tests';

/** A save's answer: 201 for the first save of a registration's results, 200 for an update or a replay. */
export interface SensitiveTestsSaveResult { status: 200 | 201; sensitiveTests: RegistrationSensitiveTests }

/** GET's answer: the results (null when none) and the tests on at the session facility. */
export interface SensitiveTestsRead {
  sensitiveTests: RegistrationSensitiveTests | null;
  offers: { sensitiveTests: readonly SensitiveTestCode[] };
}

const ENTRY_COLUMNS = `result,consented,consent_method,guardian_name,consent_notice_version,hiv_pretest_counselled,
  repeated_after_invalid,result_given_in_person,posttest_counselled,referred_to,tester_name,counsellor_name,
  tester_trained`;

function entryValues(entry: SensitiveTestFields): unknown[] {
  return [entry.result, entry.consented, entry.consentMethod, entry.guardianName, entry.consentNoticeVersion,
    entry.hivPretestCounselled, entry.repeatedAfterInvalid, entry.resultGivenInPerson, entry.posttestCounselled,
    entry.referredTo, entry.testerName, entry.counsellorName, entry.testerTrained];
}

/**
 * Outreach sensitive test results (0171), their own routes beside the
 * screening's: a screening save never touches them and a save here never
 * touches the screening. Audited with ids only, never a result.
 */
@Injectable()
export class SensitiveTestsService {
  /** Shared by reads and saves, so slow names never hold the connections the next saves need. */
  private readonly nameTurns = new ReadTurns(NAME_READS_AT_ONCE);
  /** What may still be saved after a campaign's end (ended-campaign.ts holds the two constants). */
  protected readonly endedCampaignRules: EndedCampaignRules = ENDED_CAMPAIGN_RULES;

  constructor(private readonly database: DatabaseService, private readonly audit: AuditService) {}

  /**
   * A registration's sensitive results, or null when none was recorded, and
   * the tests on at the session facility. 404 when the session cannot
   * see the registration. One audit row (ids only). The names of who recorded
   * them are read once that is committed.
   */
  async read(caseId: string, context: DataAccessContext): Promise<SensitiveTestsRead> {
    const answer = await this.database.withTransaction(context, async (client): Promise<SensitiveTestsRead> => {
      await this.visibleCase(client, caseId);
      const rows = (await client.query<SensitiveTestRow>(
        'select * from outreach.registration_sensitive_tests where registration_case_id=$1', [caseId])).rows;
      const enabled = await sensitiveTestsEnabled(client, context.facilityId);
      await this.audit.recordWithClient(client, context, 'outreach.registration-sensitive-tests.read', caseId);
      return { sensitiveTests: registrationSensitiveTests(caseId, rows), offers: { sensitiveTests: enabled } };
    });
    if (!answer.sensitiveTests) return answer;
    return { ...answer,
      sensitiveTests: await withRecordedByNames(this.database, context, this.nameTurns, answer.sensitiveTests) };
  }

  /**
   * Saves the tests a body lists, each its own row. The set's version is the
   * highest row's set_version: no If-Match for the first save (201), If-Match
   * the current set version after it (200); every changed row is written at
   * the next set version, an unchanged one is left alone, a stored test the
   * body leaves out stays. An entry identical to its stored result is skipped
   * first (nothing to write), and only then is a new or changed result for a
   * test the owner switched off at the session facility refused (409
   * OUTREACH_SENSITIVE_TEST_OFF), except withdrawing a stored result as
   * not_done. The Idempotency-Key and digest are kept on each row written: the
   * same key and body answer the current set (200), the same key with another
   * body 409 IDEMPOTENCY_CONFLICT. The registration's campaign is locked and
   * checked before anything is written, except for a first save, which its end
   * does not decide: after its end a caller who may not correct keeps every
   * saved result (ended-campaign.ts), and one refused entry refuses the whole
   * save. The names of who recorded the results are read once the save has
   * committed, so nothing about them can undo it, and one at a time per task,
   * so nothing about them can stop the next save.
   */
  async save(caseId: string, input: SaveRegistrationSensitiveTestsDto, expectedVersion: number | undefined,
    idempotencyKey: string, context: DataAccessContext): Promise<SensitiveTestsSaveResult> {
    const entries = normalizeSensitiveTests(input.tests);
    entries.forEach(assertSensitiveTestComplete);
    const digest = requestDigest('registration_sensitive_tests_save', { caseId, tests: entries });
    let saved: SensitiveTestsSaveResult;
    try {
      saved = await this.database.withTransaction(context, async (client): Promise<SensitiveTestsSaveResult> => {
        const { sex, campaignId } = await this.visibleCase(client, caseId);
        const rows = (await client.query<SensitiveTestRow>(`select * from outreach.registration_sensitive_tests
          where registration_case_id=$1 for update`, [caseId])).rows;
        const replayed = rows.filter((row) => row.idempotency_key === idempotencyKey);
        if (replayed.length > 0) {
          if (replayed.some((row) => row.request_sha256 !== digest)) throw new DomainProblem(409,
            'IDEMPOTENCY_CONFLICT', 'The Idempotency-Key belongs to a different Outreach request');
          return { status: 200, sensitiveTests: registrationSensitiveTests(caseId, rows) as RegistrationSensitiveTests };
        }
        const current = registrationSensitiveTests(caseId, rows);
        if (!current) {
          if (expectedVersion !== undefined) throw new DomainProblem(412, 'VERSION_CONFLICT',
            'The test results changed; reload before saving');
        } else {
          if (expectedVersion === undefined) throw new DomainProblem(409, 'OUTREACH_SENSITIVE_TESTS_EXIST',
            'This person already has test results; reload them and save your changes over them');
          if (current.version !== expectedVersion) throw new DomainProblem(412, 'VERSION_CONFLICT',
            'The test results changed; reload before saving');
        }
        // With nothing saved yet the end decides nothing (a late first value is accepted), so the campaign isn't locked.
        const end = !current && this.endedCampaignRules.lateFirstValues ? null
          : await lockCampaignEnd(client, campaignId, context);
        const saving = savedResultsKept(end, context, this.endedCampaignRules)
          ? entries.map((entry) => sensitiveTestAfterEnd(end,
            input.tests.find((given) => given.test === entry.test) as SaveSensitiveTestDto, entry,
            rows.find((row) => row.test === entry.test), this.endedCampaignRules))
          : entries;
        const enabled = await sensitiveTestsEnabled(client, context.facilityId);
        const setVersion = (current?.version ?? 0) + 1;
        const written: SensitiveTestRow[] = [];
        for (const entry of saving) {
          const stored = rows.find((row) => row.test === entry.test);
          // An unchanged stored result writes nothing, so it is skipped before the
          // OFF check: re-sending it after the owner switched its test off must not
          // block the other tests in the same body.
          if (stored && sameSensitiveTest(stored, entry)) continue;
          if (!enabled.includes(entry.test) && !(stored && entry.result === 'not_done')) {
            throw sensitiveTestOff(entry.test);
          }
          if (entry.test === 'pregnancy' && sex === 'male') throw pregnancyTestNotApplicable();
          const row = stored
            ? (await client.query<SensitiveTestRow>(`update outreach.registration_sensitive_tests set
                (${ENTRY_COLUMNS}) = ($3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15),
                version=version+1,set_version=$16,updated_by_account_id=$17,updated_by_membership_id=$18,
                idempotency_key=$19,request_sha256=$20
                where registration_case_id=$1 and test=$2 and version=$21 returning *`,
              [caseId, entry.test, ...entryValues(entry), setVersion, context.actor.accountId, context.membershipId,
                idempotencyKey, digest, Number(stored.version)])).rows[0]
            : (await client.query<SensitiveTestRow>(`insert into outreach.registration_sensitive_tests (
                registration_case_id,facility_id,test,${ENTRY_COLUMNS},version,set_version,
                recorded_by_account_id,recorded_by_membership_id,updated_by_account_id,updated_by_membership_id,
                idempotency_key,request_sha256
              ) values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,1,$17,$18,$19,$18,$19,$20,$21)
              returning *`,
              [caseId, context.facilityId, entry.test, ...entryValues(entry), setVersion, context.actor.accountId,
                context.membershipId, idempotencyKey, digest])).rows[0];
          if (!row) throw new DomainProblem(412, 'VERSION_CONFLICT', 'The test results changed; reload before saving');
          written.push(row);
        }
        const after = [...rows.filter((row) => !written.some((change) => change.test === row.test)), ...written];
        if (written.length > 0) {
          await this.audit.recordWithClient(client, context, 'outreach.registration-sensitive-tests.recorded', caseId);
        }
        const sensitiveTests = registrationSensitiveTests(caseId, after);
        if (!sensitiveTests) throw new DomainProblem(422, 'OUTREACH_SENSITIVE_TEST_INCOMPLETE',
          'Record at least one test result.');
        return { status: current ? 200 : 201, sensitiveTests };
      }, { isolationLevel: 'SERIALIZABLE' });
    } catch (error) {
      // A concurrent first save that committed first and remains after the retry.
      if (typeof error === 'object' && error && (error as { code?: string }).code === '23505') {
        throw new DomainProblem(409, 'OUTREACH_SENSITIVE_TESTS_EXIST',
          'This person already has test results; reload them and save your changes over them');
      }
      throw sensitiveTestsRefusal(error) ?? outreachRuleProblem(error) ?? error;
    }
    return { ...saved,
      sensitiveTests: await withRecordedByNames(this.database, context, this.nameTurns, saved.sensitiveTests) };
  }

  /**
   * The registration's recorded sex and its campaign (null for none); 404 unless the session can see the registration
   * (its row-level security).
   */
  private async visibleCase(client: PoolClient, caseId: string): Promise<{ sex: string; campaignId: string | null }> {
    const result = await client.query<{ sex: string; campaign_id: string | null }>(
      'select sex,campaign_id from outreach.registration_cases where id=$1', [caseId]);
    const row = result.rows[0];
    if (!row) throw new DomainProblem(404, 'OUTREACH_REGISTRATION_NOT_FOUND',
      'The Outreach registration case was not found');
    return { sex: row.sex, campaignId: row.campaign_id ?? null };
  }
}
