import { Injectable } from '@nestjs/common';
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
export interface PlatformActivity {
  days: ActivityPeriod
  generatedAt: string
  signups: { total: number; byDay: Daily }
  registrationsCompleted: { total: number; byDay: Daily }
  appointmentsBooked: { total: number; byDay: Daily }
  activeAccounts: { daily: Daily }
  webVisits: Section<WebVisits>
}

interface CountRow {
  day: string | Date; signups: string; registrations_completed: string; appointments_booked: string; active_accounts: string;
}

/**
 * GET /admin/overview/activity?days=: the super admin's activity figures by
 * UTC day, from our database through 0215's count function (counts only:
 * no name, contact, Health ID or account id), with the public site's visits
 * from Cloudflare Web Analytics as their own section. Kept for 60 seconds
 * per period. A database failure answers 503; the visits section answers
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
    const [rows, webVisits] = await Promise.all([this.counts(context, days), this.visits.visits(days, now)]);
    const series = (pick: (row: CountRow) => string): Daily => rows.map((row) => ({ day: isoDay(row.day), count: whole(pick(row)) }));
    const total = (daily: Daily) => daily.reduce((sum, item) => sum + item.count, 0);
    const signups = series((row) => row.signups);
    const registrations = series((row) => row.registrations_completed);
    const appointments = series((row) => row.appointments_booked);
    return {
      days, generatedAt: now.toISOString(),
      signups: { total: total(signups), byDay: signups },
      registrationsCompleted: { total: total(registrations), byDay: registrations },
      appointmentsBooked: { total: total(appointments), byDay: appointments },
      activeAccounts: { daily: series((row) => row.active_accounts) },
      webVisits,
    };
  }

  private async counts(context: PlatformAdminContext, days: ActivityPeriod): Promise<CountRow[]> {
    try {
      return await this.database.withPlatformTransaction(context, async (client) => (await client.query<CountRow>(
        `select to_char(day, 'YYYY-MM-DD') as day, signups::text as signups,
           registrations_completed::text as registrations_completed, appointments_booked::text as appointments_booked,
           active_accounts::text as active_accounts
           from identity.admin_activity_counts($1)`, [days])).rows, { readOnly: true });
    } catch (error) {
      if (error instanceof DomainProblem) throw error;
      throw new DomainProblem(503, 'ADMIN_DATA_UNAVAILABLE', 'Administration data is unavailable');
    }
  }
}

const whole = (value: string) => {
  const number = Number(value);
  return Number.isSafeInteger(number) && number >= 0 ? number : 0;
};
const isoDay = (value: string | Date) => value instanceof Date ? value.toISOString().slice(0, 10) : String(value).slice(0, 10);
