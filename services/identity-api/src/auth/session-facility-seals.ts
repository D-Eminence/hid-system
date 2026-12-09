import { Injectable, Logger } from '@nestjs/common';
import { DatabaseService } from '../database/database.service';
import type { SessionActor, SessionFacility } from './facility-modules';

/**
 * QA item 17 (5 December 2026): which sealed tenant a session's facility
 * belongs to, so the staff website can say "Test facility": 'demo' for the
 * sealed demo tenant (0098), 'qa' for the sealed QA tenant (0123), null for
 * a real facility. Read with the two seal helpers Identity's runtime may
 * already execute, once per session answer, for the session's facilities
 * only. It is a label: nothing in Identity acts on it, and nothing treats a
 * QA facility like the demo one.
 *
 * Held word for word by
 * services/ehr-api/test/database/qa-health-id-answers-migration.integration.sql,
 * which runs it as Identity's runtime role.
 */
export const SESSION_FACILITY_SEALS_SQL = `select facility.id::text as id,
          identity.sealed_demo_facility(facility.id) as demo,
          identity.sealed_qa_facility(facility.id) as qa
     from unnest($1::uuid[]) as facility(id)`;

export type FacilitySeal = 'demo' | 'qa' | null;

/** A session facility as the website-facing session answers give it: its areas, then its seal when known. */
export type SealedSessionFacility = SessionFacility & { sealed?: FacilitySeal };

/** Logged (with no identifiers) when the seals cannot be read; the answer then leaves `sealed` out. */
export const SESSION_FACILITY_SEALS_UNAVAILABLE_EVENT = 'session_facility_seals_unavailable';

@Injectable()
export class SessionFacilitySealsService {
  private readonly logger = new Logger(SessionFacilitySealsService.name);

  constructor(private readonly database: DatabaseService) {}

  /**
   * Each facility's seal, by facility id. A facility the read does not
   * answer for with two booleans (or that both seals mark, which 0123's
   * triggers never allow) is left out. Never throws: a failed read is an
   * empty map, logged once.
   */
  async seals(facilityIds: readonly string[]): Promise<ReadonlyMap<string, FacilitySeal>> {
    const ids = [...new Set(facilityIds)];
    if (ids.length === 0) return new Map();
    try {
      const result = await this.database.query<{ id: unknown; demo: unknown; qa: unknown }>(
        SESSION_FACILITY_SEALS_SQL, [ids]);
      const seals = new Map<string, FacilitySeal>();
      for (const row of result.rows) {
        if (typeof row.id !== 'string' || !ids.includes(row.id) || typeof row.demo !== 'boolean'
          || typeof row.qa !== 'boolean' || (row.demo && row.qa)) continue;
        seals.set(row.id, row.demo ? 'demo' : row.qa ? 'qa' : null);
      }
      return seals;
    } catch {
      this.logger.warn({ event: SESSION_FACILITY_SEALS_UNAVAILABLE_EVENT });
      return new Map();
    }
  }
}

/** The facility with `sealed` added after every existing field, when its seal is known. */
function withSeal(facility: SessionFacility, seals: ReadonlyMap<string, FacilitySeal>): SealedSessionFacility {
  return seals.has(facility.id) ? { ...facility, sealed: seals.get(facility.id) ?? null } : facility;
}

/**
 * The session actor with each facility, and the selected one, carrying
 * `sealed`. A patient, account-only or platform session has no facility and
 * comes back unchanged.
 */
export function withFacilitySeals(actor: SessionActor, seals: ReadonlyMap<string, FacilitySeal>): SessionActor {
  if (actor.facilities.length === 0 && !actor.facility) return actor;
  return {
    ...actor,
    facilities: actor.facilities.map((facility) => withSeal(facility, seals)),
    ...(actor.facility ? { facility: withSeal(actor.facility, seals) } : {}),
  };
}
