import { Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { DomainProblem } from '../../common/problem';
import type { PlatformAdminContext } from '../../common/request-context';
import { DatabaseService } from '../../database/database.service';
import { PublicSiteVisits, type WebVisits } from './public-site-visits';
import { TtlCache, type Section } from './sections';

/** The periods GET /admin/overview/activity accepts (the website's ActivityDays). */
export const ACTIVITY_PERIODS = [7, 30, 90] as const;
export type ActivityPeriod = typeof ACTIVITY_PERIODS[number];
export const ACTIVITY_TTL_MS = 60_000;

type Daily = Array<{ day: string; count: number }>;

/**
 * The activity answer. The first block is the shape the website already
 * reads (its PlatformActivityBase: people, care, migrateAsk, daily,
 * recentSignups, recentUploads); the rest is what the monitoring plan of
 * 3 December 2026 adds. A figure that is null is not measured: the database
 * cannot count it without a new row-level security policy, which 0165 does
 * not add. recentSignups and recentUploads are always empty: they would be
 * rows about people, and this answer carries counts only.
 */
export interface PlatformActivity {
  days: ActivityPeriod
  generatedAt: string
  people: {
    accounts: number; verifiedPct: number | null; profilesCompletePct: number | null; activeInPeriod: number
    sharedWithFacility: number; accessPins: number; newInPeriod: number; prevNewInPeriod: number
  }
  care: {
    healthRecords: number | null; visits: number | null; labRequests: number | null; prescriptions: number | null
    emergencyAccess: number; outreachSignups: number
  }
  migrateAsk: { pagesRead: number | null; recordsMoved: number | null; questionsAnswered: number | null; answersWithSourcesPct: number | null }
  daily: Array<{ date: string; signups: number; activeAccounts: number }>
  recentSignups: never[]
  recentUploads: never[]
  signups: { total: number; byDay: Daily }
  registrationsCompleted: { total: number; byDay: Daily }
  appointmentsBooked: { total: number; byDay: Daily }
  activeAccounts: { daily: Daily }
  webVisits: Section<WebVisits>
}

interface CountRow {
  day: string | Date; signups: string; registrations_completed: string; appointments_booked: string; active_accounts: string;
}

interface SummaryRow {
  accounts: string; verified_accounts: string; profiles_complete: string; active_in_period: string;
  shared_with_facility: string; access_pins: string; new_in_period: string; prev_new_in_period: string;
  visits: string | null; emergency_access: string; outreach_signups: string; pages_read: string | null;
}

/**
 * GET /admin/overview/activity?days=: the super admin's activity figures,
 * from our database through 0165's count functions (counts only: no name,
 * contact, Health ID or account id), with the public site's visits from
 * Cloudflare Web Analytics as their own section. Kept for 60 seconds per
 * period. A database failure answers 503; the visits section answers
 * unavailable on its own.
 */
@Injectable()
export class AdminActivityService {
  private readonly cache = new TtlCache<PlatformActivity>(ACTIVITY_TTL_MS);

  constructor(private readonly database: DatabaseService, private readonly visits: PublicSiteVisits) {}

  activity(context: PlatformAdminContext, days: ActivityPeriod): Promise<PlatformActivity> {
    return this.cache.get(String(days), () => this.read(context, days));
  }

  private async read(context: PlatformAdminContext, days: ActivityPeriod): Promise<PlatformActivity> {
    const now = new Date();
    const [{ rows, summary }, webVisits] = await Promise.all([this.counts(context, days), this.visits.visits(days, now)]);
    const series = (pick: (row: CountRow) => string): Daily => rows.map((row) => ({ day: isoDay(row.day), count: whole(pick(row)) }));
    const total = (daily: Daily) => daily.reduce((sum, item) => sum + item.count, 0);
    const signups = series((row) => row.signups);
    const registrations = series((row) => row.registrations_completed);
    const appointments = series((row) => row.appointments_booked);
    const active = series((row) => row.active_accounts);
    // 0165 counts as accounts only patients with a sign-in account, and verified and profile-complete among them, so
    // both percentages share that denominator.
    const accounts = whole(summary.accounts);
    const share = (part: string) => accounts > 0 ? Math.round(100 * whole(part) / accounts) : null;
    return {
      days, generatedAt: now.toISOString(),
      people: {
        accounts, verifiedPct: share(summary.verified_accounts), profilesCompletePct: share(summary.profiles_complete),
        activeInPeriod: whole(summary.active_in_period), sharedWithFacility: whole(summary.shared_with_facility),
        accessPins: whole(summary.access_pins), newInPeriod: whole(summary.new_in_period),
        prevNewInPeriod: whole(summary.prev_new_in_period),
      },
      care: {
        healthRecords: null, visits: wholeOrNull(summary.visits), labRequests: null, prescriptions: null,
        emergencyAccess: whole(summary.emergency_access), outreachSignups: whole(summary.outreach_signups),
      },
      migrateAsk: { pagesRead: wholeOrNull(summary.pages_read), recordsMoved: null, questionsAnswered: null, answersWithSourcesPct: null },
      daily: signups.map((item, index) => ({ date: item.day, signups: item.count, activeAccounts: active[index]?.count ?? 0 })),
      recentSignups: [],
      recentUploads: [],
      signups: { total: total(signups), byDay: signups },
      registrationsCompleted: { total: total(registrations), byDay: registrations },
      appointmentsBooked: { total: total(appointments), byDay: appointments },
      activeAccounts: { daily: active },
      webVisits,
    };
  }

  private async counts(context: PlatformAdminContext, days: ActivityPeriod): Promise<{ rows: CountRow[]; summary: SummaryRow }> {
    try {
      return await this.database.withPlatformTransaction(context, async (client: PoolClient) => {
        const rows = (await client.query<CountRow>(
          `select to_char(day, 'YYYY-MM-DD') as day, signups::text as signups,
             registrations_completed::text as registrations_completed, appointments_booked::text as appointments_booked,
             active_accounts::text as active_accounts
             from identity.admin_activity_counts($1)`, [days])).rows;
        const summary = (await client.query<SummaryRow>(
          `select accounts::text, verified_accounts::text, profiles_complete::text, active_in_period::text,
             shared_with_facility::text, access_pins::text, new_in_period::text, prev_new_in_period::text,
             visits::text, emergency_access::text, outreach_signups::text, pages_read::text
             from identity.admin_activity_summary($1)`, [days])).rows[0];
        if (!summary) throw new DomainProblem(503, 'ADMIN_DATA_UNAVAILABLE', 'Administration data is unavailable');
        return { rows, summary };
      }, { readOnly: true });
    } catch (error) {
      if (error instanceof DomainProblem) throw error;
      throw new DomainProblem(503, 'ADMIN_DATA_UNAVAILABLE', 'Administration data is unavailable');
    }
  }
}

const whole = (value: string | null | undefined) => {
  const number = Number(value);
  return value !== null && value !== undefined && Number.isSafeInteger(number) && number >= 0 ? number : 0;
};
const wholeOrNull = (value: string | null | undefined) => {
  const number = Number(value);
  return value !== null && value !== undefined && Number.isSafeInteger(number) && number >= 0 ? number : null;
};
const isoDay = (value: string | Date) => value instanceof Date ? value.toISOString().slice(0, 10) : String(value).slice(0, 10);
