import { createHash } from 'node:crypto';
import { Injectable, Logger, NotFoundException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { DomainProblem } from '../../common/problem';
import type { HidRequest } from '../../common/request-context';
import { DatabaseService } from '../../database/database.service';
import { patientEntriesEnabled } from '../patient-entries/patient-entries.flag';
import { readPatientEntries } from '../patient-entries/patient-entries.query';
import { readImportedHealthProfile, readImportedRecords } from '../patient-records/imported-records.query';
import { cardLinksEnabled } from './card-links.flag';

const VIEW_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const VIEW_SECRET = /^[A-Za-z0-9_-]{43}$/;
/** Rows shown of each list; one more is read, so the answer says when there are more. */
const LIST_LIMIT = 50;

export type CardShareScope = 'card' | 'card_and_records';

/**
 * "Card only": the blood group, genotype and allergies the patient saved here or, until their first save, the ones their
 * old Health ID kept (0062). One statement, so a first save at the same moment gives the one or the other, never
 * neither. Old allergies that are blank, or a list of blanks, are null. card-links.integration.sql runs it word for word.
 */
export const CARD_ONLY_HEALTH_SQL = `select blood_group, genotype, allergies, false as old_health_id, null::timestamptz as updated_at
      from ehr.patient_reported_health_profiles where patient_id = $1
    union all
    select clinical_payload ->> 'blood_group', clinical_payload ->> 'genotype',
        case when jsonb_typeof(clinical_payload -> 'allergies') = 'array' then (select string_agg(item.value, ', ' order by item.place)
            from jsonb_array_elements_text(clinical_payload -> 'allergies') with ordinality item(value, place)
            where item.value ~ '\\S')
          when clinical_payload ->> 'allergies' ~ '\\S' then clinical_payload ->> 'allergies' end,
        true, source_updated_at
      from ehr.imported_patient_health_profiles where patient_id = $1
       and not exists (select 1 from ehr.patient_reported_health_profiles where patient_id = $1)`;

/**
 * "Card and records": the signed notes, each with its current revision, none of a visit entered in error (as the two
 * note policies of 0186). card-links.integration.sql runs it word for word.
 */
export const CARD_NOTES_SQL = `select n.id, n.encounter_id as "encounterId", n.facility_id as "facilityId",
      n.note_type as "noteType", n.title, n.status, n.current_revision_no as "revisionNo", r.content, n.signed_at as "signedAt"
      from ehr.clinical_notes n join ehr.clinical_note_revisions r
        on r.clinical_note_id = n.id and r.revision_no = n.current_revision_no
        and r.patient_id = n.patient_id and r.facility_id = n.facility_id
      where n.patient_id = $1 and n.status in ('signed', 'amended')
        and not ehr.note_visit_entered_in_error(n.encounter_id, n.patient_id, n.facility_id)
      order by n.signed_at desc, n.id desc limit $2`;

/** 410 CARD_SHARE_VIEW_ENDED: the view is gone, timed out, closed, replaced or its link ended. Never 401. */
export function cardShareViewEnded(): DomainProblem {
  return new DomainProblem(410, 'CARD_SHARE_VIEW_ENDED', 'This card is no longer shared with you.');
}

/**
 * The records a live card-link view shows (0186), read in a card-share
 * transaction (DatabaseService.withCardShareTransaction: the view context
 * audits the read, then the transaction turns read only) where
 * only ehr.card_share_read_context's policies admit rows: "Card only" the
 * blood group, genotype and allergies the patient entered (or, until they
 * first save any, the ones their old Health ID kept); "Card and records"
 * also completed visits (the "Imported paper records" one, labelled, only
 * once it holds a signed note: 0113, as the patient's own read), signed notes
 * (current revision, and none of a visit entered in error), the imported
 * history (each record's current version alone) and profile, all the health
 * information the patient entered, and the records the patient added (while
 * PATIENT_ENTRIES_ENABLED is on: while it is off patientEntries is null, not
 * read, so nobody is told the patient added none). Every key is always
 * present, each list says when it has more than is shown, and imported files
 * carry a name and type only (no downloads in v1).
 *
 * Under "Card only" the row policies admit the whole health-information row
 * (and until the first save the whole old one), so the three fields are this
 * service's to choose. Each statement sees the
 * view as it is then, so one that ends during the reads would leave a record
 * with parts missing: the view is checked again last, and the answer is then
 * 410, never part of a record.
 *
 * 410 is the answer of a view that ended alone (55000). A right the service
 * lacks (42501: runtime-grants.sql without 0186's block, or no card-share
 * context) is this service's fault: logged as an error, by its code only, and
 * answered as every other fault, 500 INTERNAL_ERROR.
 */
@Injectable()
export class CardShareRecordsService {
  private readonly logger = new Logger(CardShareRecordsService.name);

  constructor(private readonly database: DatabaseService) {}

  async read(request: HidRequest) {
    if (!cardLinksEnabled()) throw new NotFoundException();
    const viewId = String(request.header('x-card-view') ?? '').toLowerCase();
    if (!VIEW_ID.test(viewId)) throw cardShareViewEnded();
    const cookies = (request as HidRequest & { cookies?: Record<string, unknown> }).cookies ?? {};
    const secret = cookies[`hid_cv_${viewId.replace(/-/g, '')}`];
    if (typeof secret !== 'string' || !VIEW_SECRET.test(secret)) throw cardShareViewEnded();
    const digest = createHash('sha256').update(secret).digest('hex');
    try {
      return await this.database.withCardShareTransaction(digest, request.correlationId, async (client, context) => {
        if (context.view_id !== viewId) throw cardShareViewEnded();
        const answer = context.scope === 'card_and_records'
          ? await this.records(client, context.patient_id)
          : await this.cardOnly(client, context.patient_id);
        const open = (await client.query<{ open: boolean }>('select ehr.card_share_read_context($1, $2) as open',
          [context.patient_id, context.scope === 'card_and_records' ? 'records' : 'card'])).rows[0]?.open;
        if (open !== true) throw cardShareViewEnded();
        return answer;
      });
    } catch (error) {
      if (error instanceof DomainProblem) throw error;
      const code = typeof (error as { code?: unknown })?.code === 'string' ? (error as { code: string }).code : '';
      if (code === '55000') throw cardShareViewEnded();
      if (code === '42501') {
        // The code and the request only: a database message can name a function or a table, never needed here.
        this.logger.error(`Card records not readable: a database right is missing (event=card_share_right_missing code=42501 `
          + `correlation=${request.correlationId})`);
      }
      throw error;
    }
  }

  private async cardOnly(client: PoolClient, patientId: string) {
    const profile = (await client.query<{ blood_group: string | null; genotype: string | null; allergies: string | null;
      old_health_id: boolean; updated_at: Date | null }>(CARD_ONLY_HEALTH_SQL, [patientId])).rows[0];
    // The old details keep the names "Card and records" and the patient's own records give them in. Allergies kept as a
    // list are one text here; there the list is answered as it is stored.
    return { scope: 'card' as const, encounters: [], encountersMore: false, notes: [], notesMore: false,
      importedRecords: [], importedRecordsMore: false,
      importedHealthProfile: profile?.old_health_id ? { content: { blood_group: profile.blood_group,
        genotype: profile.genotype, allergies: profile.allergies }, updatedAt: profile.updated_at } : null,
      healthProfile: profile && !profile.old_health_id
        ? { bloodGroup: profile.blood_group, genotype: profile.genotype, allergies: profile.allergies } : null,
      patientEntries: [], patientEntriesMore: false, ...EMPTY };
  }

  private async records(client: PoolClient, patientId: string) {
    const encounters = await client.query(`select id, facility_id as "facilityId", encounter_type as "encounterType",
      status, started_at as "startedAt", ended_at as "endedAt",
      imported_paper_records as "importedPaperRecords" from ehr.encounters
      where patient_id = $1 and status = 'completed'
        and (not imported_paper_records or ehr.imported_paper_records_signed(id, patient_id, facility_id))
      order by started_at desc, id desc limit $2`, [patientId, LIST_LIMIT + 1]);
    const notes = await client.query(CARD_NOTES_SQL, [patientId, LIST_LIMIT + 1]);
    const imported = (await readImportedRecords(client, patientId, 51, 'current')) as Array<Record<string, unknown>>;
    const profile = (await client.query<{ blood_group: string | null; genotype: string | null; allergies: string | null;
      current_medications: string | null; chronic_conditions: string | null; medical_notes: string | null }>(
      `select blood_group, genotype, allergies, current_medications, chronic_conditions, medical_notes
         from ehr.patient_reported_health_profiles where patient_id = $1`, [patientId])).rows[0];
    const entries = patientEntriesEnabled() ? await readPatientEntries(client, patientId) : null;
    return {
      scope: 'card_and_records' as const,
      encounters: encounters.rows.slice(0, LIST_LIMIT),
      encountersMore: encounters.rows.length > LIST_LIMIT,
      notes: notes.rows.slice(0, LIST_LIMIT),
      notesMore: notes.rows.length > LIST_LIMIT,
      importedRecords: imported.slice(0, LIST_LIMIT).map((record) => ({ ...record,
        files: (Array.isArray(record.files) ? record.files as Array<Record<string, unknown>> : [])
          .map((file) => ({ id: file.id, fileName: file.fileName, mediaType: file.mediaType })) })),
      importedRecordsMore: imported.length > LIST_LIMIT,
      importedHealthProfile: withoutBlankAllergies(await readImportedHealthProfile(client, patientId)),
      healthProfile: profile ? { bloodGroup: profile.blood_group, genotype: profile.genotype, allergies: profile.allergies,
        chronicConditions: profile.chronic_conditions, medications: profile.current_medications,
        notes: profile.medical_notes } : null,
      patientEntries: entries ? entries.items : null,
      patientEntriesMore: entries?.more ?? false,
      ...EMPTY,
    };
  }
}

/** The old Health ID's details as they are stored; blank allergies, or a list of blanks, as null, as under "Card only". */
function withoutBlankAllergies<T extends { content?: unknown } | null>(old: T): T {
  const content = old?.content as Record<string, unknown> | null | undefined;
  const kept = content?.allergies;
  const blank = (Array.isArray(kept) ? kept : [kept]).every((text) => typeof text === 'string' && !/\S/.test(text));
  return blank ? { ...old, content: { ...content, allergies: null } } : old;
}

/** Kept for the answer's shape: card links never show these in v1. */
const EMPTY = { diagnoses: [], prescriptions: [], labRequests: [], vitals: [], documents: [], limit: LIST_LIMIT } as const;
