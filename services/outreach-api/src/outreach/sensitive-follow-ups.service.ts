import { Injectable } from '@nestjs/common';
import { AuditService } from '../audit/audit.service';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import { decodeRegistrationCursor, encodeRegistrationCursor } from './outreach.service';
import { unattendedCampaigns, type UnattendedCampaign } from './recorded-by';
import { FOLLOW_UP_FIELDS, type FollowUpField } from './registration-sensitive-tests';

/**
 * One person whose follow-up is not finished. It says what is missing, never which test, which result or how many:
 * the list may be open on a phone in a crowd. The person's own page shows the detail to those who may read it.
 */
export interface SensitiveFollowUp {
  caseId: string;
  fullName: string;
  ageYears: number | null;
  phone: string | null;
  campaignId: string | null;
  /** When the earliest of their open results was first recorded. */
  waitingSince: string;
  missing: FollowUpField[];
}

export interface SensitiveFollowUpList {
  items: SensitiveFollowUp[];
  /** Everyone waiting that the filter admits and the session can see, not only this page. */
  total: number;
  nextCursor?: string;
  /**
   * The facility's campaigns with someone waiting whom nobody still active in them can see, so who is not in `items`
   * nor in `total`; whatever the filter and the page. Left out when it could not be checked: that is not "none".
   */
  unattendedCampaigns?: UnattendedCampaign[];
}

export interface SensitiveFollowUpOptions { readonly campaignId?: string; readonly limit?: number; readonly before?: string }

interface SensitiveFollowUpRow {
  total: number;
  /** Null, with every column after it, on the one row that carries the total of an empty page. */
  id: string | null;
  full_name: string;
  age_years: number | null;
  phone: string | null;
  campaign_id: string | null;
  waiting_since: Date | string;
  result_not_given: boolean;
  not_counselled: boolean;
  not_referred: boolean;
  cursor_micros: string;
}

/**
 * The list's one statement: $1 the session facility, $2 one campaign or null, $3 and $4 the cursor or nulls, $5 the
 * page size and one more. followUpMissing's rule in SQL, one row per registration however many of its tests are open:
 * what is missing is the union over them, and the wait starts at the earliest recorded_at, which never changes, so
 * the order and the cursor are stable. Row-level security alone decides who is listed (0171's read policy; the
 * registration's facility and campaign membership, 0045 and 0121). It selects no test and no result.
 * outreach-sensitive-follow-ups.integration.sql runs this text as the runtime role; a spec holds the two equal.
 */
export const SENSITIVE_FOLLOW_UPS_SQL = `with open_tests as (
    select sensitive.registration_case_id, min(sensitive.recorded_at) as waiting_since,
           bool_or(sensitive.result_given_in_person is not true) as result_not_given,
           bool_or(sensitive.posttest_counselled is not true) as not_counselled,
           bool_or(sensitive.referred_to is null) as not_referred
      from outreach.registration_sensitive_tests sensitive
     where sensitive.facility_id = $1 and sensitive.result in ('reactive', 'positive')
       and (sensitive.result_given_in_person is not true or sensitive.posttest_counselled is not true
            or sensitive.referred_to is null)
     group by sensitive.registration_case_id
  ), waiting as (
    select registration.id, registration.full_name, registration.age_years, registration.phone,
           registration.campaign_id, open_tests.waiting_since, open_tests.result_not_given,
           open_tests.not_counselled, open_tests.not_referred
      from open_tests
      join outreach.registration_cases registration on registration.id = open_tests.registration_case_id
     where $2::uuid is null or registration.campaign_id = $2::uuid
  )
  select totals.total, page.*,
         ((extract(epoch from page.waiting_since) * 1000000)::numeric(20,0))::text as cursor_micros
    from (select count(*)::integer as total from waiting) totals
    left join (select * from waiting
                where $3::bigint is null
                   or (waiting_since, id) > (timestamptz 'epoch' + $3::bigint * interval '1 microsecond', $4::uuid)
                order by waiting_since, id limit $5) page on true
   order by page.waiting_since, page.id`;

function sensitiveFollowUp(row: SensitiveFollowUpRow & { id: string }): SensitiveFollowUp {
  const missing: Record<FollowUpField, boolean> = { resultGivenInPerson: row.result_not_given,
    posttestCounselled: row.not_counselled, referredTo: row.not_referred };
  return {
    caseId: row.id,
    fullName: row.full_name,
    ageYears: row.age_years === null ? null : Number(row.age_years),
    phone: row.phone,
    campaignId: row.campaign_id,
    waitingSince: new Date(row.waiting_since).toISOString(),
    missing: FOLLOW_UP_FIELDS.filter((field) => missing[field]),
  };
}

/** The list's reads one task runs at once. Its pool has 5 connections (workloads.ts): the others stay free for saves. */
export const FOLLOW_UP_READS_AT_ONCE = 2;
/** How long another read waits for its turn: the website gives up on a request after 10 seconds. */
export const FOLLOW_UP_TURN_WAIT_MS = 8_000;

/**
 * The turns of one task's reads. Each checks 0171's read policy on every unfinished result of the facility, so many
 * at once would hold every connection of the pool and a save beside them would fail waiting for one. The rest wait
 * here, in order and without a connection; one that waits too long is answered 503 and never runs.
 */
class ReadTurns {
  private free = FOLLOW_UP_READS_AT_ONCE;
  private readonly waiting: Array<() => void> = [];

  async take(): Promise<void> {
    if (this.free > 0) { this.free -= 1; return; }
    await new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.waiting.splice(this.waiting.indexOf(turn), 1);
        reject(new DomainProblem(503, 'OUTREACH_FOLLOW_UPS_BUSY',
          'Many people are opening this list right now. Try again in a moment.', undefined, { exposeDetail: true }));
      }, FOLLOW_UP_TURN_WAIT_MS);
      const turn = () => { clearTimeout(timer); resolve(); };
      this.waiting.push(turn);
    });
  }

  /** A turn back: straight to the first read still waiting, else free. */
  give(): void {
    const next = this.waiting.shift();
    if (next) next();
    else this.free += 1;
  }
}

/**
 * "Follow-up needed": the people whose reactive or positive result (0171) is saved with its follow-up unfinished.
 * Nothing left empty stops a save (the owner's decision of 17 December 2026), so this list is what keeps such a
 * result from being forgotten. Nothing is stored for it: a result later corrected or withdrawn, a follow-up recorded
 * or a registration redacted leaves it by itself, and a test the owner has since switched off stays on it.
 */
@Injectable()
export class SensitiveFollowUpsService {
  private readonly turns = new ReadTurns();

  constructor(private readonly database: DatabaseService, private readonly audit: AuditService) {}

  /**
   * The people the session may see, longest waiting first: a page of `limit` (default 50) after a cursor, optionally
   * one campaign's. A campaign the session cannot see lists nobody. One audit row: the campaign asked for, never what
   * was answered. 503 OUTREACH_FOLLOW_UPS_BUSY when too many are reading it at once (ReadTurns). The unattended
   * campaigns are read after the list, in the same turn.
   */
  async list(context: DataAccessContext, options: SensitiveFollowUpOptions = {}): Promise<SensitiveFollowUpList> {
    const limit = options.limit ?? 50;
    const campaignId = options.campaignId ?? null;
    const cursor = options.before === undefined ? null : decodeRegistrationCursor(options.before);
    await this.turns.take();
    try {
      const list = await this.page(context, campaignId, cursor, limit);
      const unattended = await unattendedCampaigns(this.database, context);
      return { ...list, ...(unattended ? { unattendedCampaigns: unattended } : {}) };
    } finally { this.turns.give(); }
  }

  private page(context: DataAccessContext, campaignId: string | null, cursor: { micros: string; id: string } | null,
    limit: number): Promise<SensitiveFollowUpList> {
    return this.database.withTransaction(context, async (client) => {
      const { rows } = await client.query<SensitiveFollowUpRow>(SENSITIVE_FOLLOW_UPS_SQL,
        [context.facilityId, campaignId, cursor?.micros ?? null, cursor?.id ?? null, limit + 1]);
      const listed = rows.filter((row): row is SensitiveFollowUpRow & { id: string } => row.id !== null);
      const page = listed.slice(0, limit);
      await this.audit.recordFollowUpsReadWithClient(client, context, campaignId);
      const last = page[page.length - 1];
      return { items: page.map(sensitiveFollowUp), total: Number(rows[0]?.total ?? 0),
        ...(listed.length > limit && last ? { nextCursor: encodeRegistrationCursor(last.cursor_micros, last.id) } : {}) };
    });
  }
}
