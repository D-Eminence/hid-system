import { Injectable } from '@nestjs/common';
import { HidRequestTimeoutError, type PatientLabPage } from '@hid/api-client';
import type { PoolClient, QueryResultRow } from 'pg';
import { DomainProblem } from '../../common/problem';
import type { DataAccessContext } from '../../common/request-context';
import { IdentityApiService } from '../../integrations/identity-api.service';
import { LabApiService } from '../../integrations/lab-api.service';
import { type LabOwnProgress, OWN_PROGRESS_BATCH, type PharmacyOwnProgress, untilStopped,
  WorkItemProgressService } from '../../integrations/work-item-progress.service';
import { emergencyAllergies, type EmergencyAllergies } from '../allergies/allergy-reader';
import { lagosCalendarDate } from '../encounters/lagos-day';
import { OrderRouteReader, returnedByRowPatient, RouteReadTime,
  summariesByRowPatient } from '../order-routes/order-route-reader';
import { completedElsewhere, type OrderRouteKind, type OrderRouteSummary, type RouteReturn,
  withOrderRoute } from '../order-routes/order-route.mapping';
import { calendarDate } from '../shared/calendar-date';
import { ClinicalRepository } from '../shared/clinical.repository';
import { chartRecordIds, LINKED_RECORD_IDS_SQL, linkedRecordIds, linkedSql,
  mergedReadDetails } from '../shared/patient-record-ids';
import { type LatestVitals, readLatestVitals } from '../vitals/vitals.service';
import { countableCourse, type DurationUnit, durationUnit, prescribedTime, type PrescribedTime } from './prescribed-time';

/*
 * EHR-C4 (Akos P1-1, N-11): GET ehr/patients/:patientId/chart-summary. One
 * call for what a doctor's chart opens with. Each section is read only when
 * the caller holds the permission its own route needs, under the same consent
 * check (ClinicalRepository.run: Identity decides, then row-level security
 * reads), with the same readers. Nothing here widens access: a section the
 * caller may not read is left out and listed in `leftOut`, with the reason.
 *
 * Direct care: every section the caller's permissions allow. Emergency
 * (break-glass): exactly what the emergency read (GET .../emergency-records)
 * shows today, its allergies and completed visits here, under the same
 * break-glass-only check; every other section is left out.
 *
 * The parts read from other services (the patient card from Identity, released
 * results from Lab, own pharmacy and laboratory progress) are read after the
 * EHR transaction, as the per-section routes read them, and never fail the
 * answer: a service that refuses leaves its section out as `permission`, one
 * that cannot be reached as `unavailable`. The laboratory's parts share one
 * time limit (LAB_WAIT_MS).
 *
 * What was entered in error, itself or by its visit, is left out of the EHR's
 * own sections. A released result is not: Lab's row is answered as it is, and
 * says so when the lab request that it answers is in error (`requestInError`).
 *
 * ID-8b (merge by link): the EHR's own sections read the chart patient's rows
 * and those of every record linked to it by a live merge
 * (identity.patient_record_ids, shared/patient-record-ids.ts), each row
 * answering `fromMergedRecord`; `mergedRecords` says how many linked records
 * the chart includes. Emergency reads the same way (break-glass on the kept
 * record covers its linked records). Nothing is written to a linked record.
 */

export const CHART_SECTIONS = ['demographics', 'problems', 'medications', 'allergies', 'latestVitals',
  'recentVisits', 'openLabRequests', 'recentResults', 'importedRecords'] as const;
export type ChartSection = (typeof CHART_SECTIONS)[number];

/** The permission each section's own route needs (unchanged; no new permission). */
export const CHART_SECTION_PERMISSIONS: Readonly<Record<ChartSection, string>> = Object.freeze({
  demographics: 'identity.patient.read',
  problems: 'ehr.diagnosis.read',
  medications: 'ehr.prescription.read',
  allergies: 'ehr.note.read',
  latestVitals: 'ehr.vital.read',
  recentVisits: 'ehr.encounter.read',
  openLabRequests: 'ehr.lab-request.read',
  recentResults: 'lab.result.released.read',
  importedRecords: 'ehr.note.read',
});

/** The route is open to anyone who may read at least one EHR section; each section is then checked on its own. */
export const CHART_SUMMARY_ROUTE_PERMISSIONS = ['ehr.encounter.read', 'ehr.diagnosis.read', 'ehr.prescription.read',
  'ehr.lab-request.read', 'ehr.vital.read', 'ehr.note.read'] as const;

/** The emergency read's permissions (GET .../emergency-records): both are needed. */
export const EMERGENCY_READ_PERMISSIONS = ['ehr.encounter.read', 'ehr.note.read'] as const;

/** The sections the emergency read already shows. */
export const EMERGENCY_SECTIONS: readonly ChartSection[] = ['allergies', 'recentVisits'];

/** Bounded sizes: each list answers at most this many, newest (or most serious) first. */
export const CHART_LIMITS = Object.freeze({
  recentVisits: 10,
  problems: 50,
  /** One pharmacy progress call asks about 100 ids. */
  medications: 100,
  /** Those still waiting for a result, of the labRequestsRead newest active or on-hold ones. */
  openLabRequests: 50,
  /** As many as two progress calls (100 ids each) can ask about. */
  labRequestsRead: 200,
  /** Those with their results back, listed apart (`finished`). */
  finishedLabRequests: 5,
  /** The allergy reader's own bound. */
  allergies: 200,
  recentResults: 10,
  /** Released results being corrected, listed apart (`recentResults.beingCorrected`). */
  resultsBeingCorrected: 10,
  /** The newest lab requests no longer open that a result can be matched to (`labRequestId`), besides the open ones read. */
  resultRequestsRead: 200,
  /** Those entered in error, themselves or by their visit, are read apart from them (`requestInError`), the newest. */
  resultRequestsInErrorRead: 200,
  /** The old records are counted up to this many: their own route lists no more. */
  importedRecords: 50,
});

/** An older lab-api answers the released results page by page (200 a page, by id); at most this many are read. */
export const RESULT_PAGE_LIMIT = 5;

/**
 * All of one summary's calls to lab-api (the read of the results and the requests' progress) share this, from the moment
 * the first is sent: a slow laboratory costs the chart its laboratory parts, and at most this much time.
 */
export const LAB_WAIT_MS = 5_000;

/**
 * All route reads of one summary (the medicines', the lab requests' and what came back by them) share this, inside the
 * transaction: a slow route read costs the chart its later route parts, and at most this much time.
 */
export const ROUTE_READS_MS = 3_000;

export type LeftOutReason = 'permission' | 'unavailable';
export type LeftOutPart = ChartSection | 'medications.ownProgress' | 'openLabRequests.ownProgress'
  | 'importedRecords.paperVisits';
export interface LeftOut { section: LeftOutPart; reason: LeftOutReason; message: string }

export const LEFT_OUT_MESSAGES = Object.freeze({
  permission: 'You do not have permission to see this part of the chart.',
  emergency: 'Emergency access shows allergies and past visits only. This part of the chart is not shown.',
  unavailable: 'This part of the chart could not be loaded just now. Try again in a moment.',
  pharmacyProgress: 'Pharmacy progress could not be loaded just now. The medicines are shown without it.',
  labProgress: 'Laboratory progress could not be loaded just now. The lab requests are shown without it.',
});

/** ID-8b: every row of a chart section says whether it is of a record merged into this one. */
interface FromMergedRecord { fromMergedRecord: boolean }

interface VisitRow extends QueryResultRow, FromMergedRecord {
  id: string; encounterNumber?: string | null; encounterType: string; status: string; startedAt: Date;
  endedAt: Date | null; chiefComplaint?: string | null; importedPaperRecords: boolean;
}
/** codeSystem and code are both null for a diagnosis saved by its name only (0166). */
interface ProblemRow extends QueryResultRow, FromMergedRecord {
  id: string; encounterId: string; codeSystem: string | null; code: string | null; display: string; clinicalStatus: string;
  verificationStatus: string; onsetAt: Date | null; notes: string | null; createdAt: Date;
}
/** A current medicine as its row says (dates as YYYY-MM-DD). */
export interface Medication extends FromMergedRecord {
  id: string; encounterId: string; medicationCodeSystem: string | null; medicationCode: string | null;
  medicationDisplay: string; doseQuantity: string | null; doseUnit: string | null; routeCode: string | null;
  frequency: string; instructions: string; startsOn: string | null; endsOn: string | null;
  status: 'active' | 'on_hold'; createdAt: Date;
  /** The length as it was prescribed (0125): both null when none was recorded. */
  durationValue: number | null; durationUnit: DurationUnit | null;
  /** How many more times it may be dispensed (0154); 0 when nothing was said. */
  refillsAllowed: number;
}
interface MedicationRow extends QueryResultRow, Omit<Medication, 'startsOn' | 'endsOn'> {
  startsOn: Date | string | null; endsOn: Date | string | null; updatedAt: Date; prescriptionPatientId?: string;
}
/**
 * A medicine with its latest route to another facility's pharmacy (`orderRoute`), as the prescriptions list answers it:
 * null when it was not sent, and no field at all when the routes could not be read.
 */
type RoutedMedication = Medication & { orderRoute?: OrderRouteSummary | null };
/** With the time of the row's last change, which prescribedTimePassed is counted with; the answer does not carry it. */
type ReadMedication = RoutedMedication & { updatedAt: Date };
/**
 * A current medicine as the summary answers it. `routeDispensingReversed` is true when the other pharmacy took back
 * every dispensing of it that it reported: `orderRoute` stays completed after that, and the patient does not have the
 * medicine from there. It is null when nobody can tell (what came back could not be read, or not in time, or says
 * nothing of a dispensing): then "dispensed" must not stand alone. No key means that a dispensing still stands, or that
 * no other pharmacy completed it.
 */
export type ChartMedication = RoutedMedication & { ownProgress: PharmacyOwnProgress; routeDispensingReversed?: true | null }
  & PrescribedTime;
/** testCodeSystem and testCode are both null for a test ordered by its name only (0166). */
interface LabRequestRow extends QueryResultRow, FromMergedRecord {
  id: string; encounterId: string; testCodeSystem: string | null; testCode: string | null; testDisplay: string;
  priority: string;
  status: 'active' | 'on_hold'; specimenTypeCode: string | null; clinicalInformation: string | null; createdAt: Date;
}
/**
 * A lab request with its latest route to another facility (`orderRoute`), as
 * the per-visit list answers it: null when it has none, and no field at all
 * when the routes could not be read. So a request with no work at this
 * facility's laboratory can be told from one sent to another laboratory.
 */
type RoutedLabRequest = LabRequestRow & { orderRoute?: OrderRouteSummary | null };
/** A lab request as the summary answers it. */
export type ChartLabRequest = RoutedLabRequest & { ownProgress: LabOwnProgress };

export interface ChartList<Item> { items: Item[]; more: boolean }

/**
 * The active and on-hold lab requests. The EHR's status stays active after
 * the results are back (nothing but a person's entry completes it), so the
 * list is split by what the laboratories say: `items` are those still waiting
 * for a result, newest first, and `finished` those with results back.
 */
export interface OpenLabRequests extends ChartList<ChartLabRequest> {
  /** The newest by the time of the result; `count` is all of them among the requests read. */
  finished: ChartList<ChartLabRequest> & { count: number };
  /**
   * False when it could not be told for every request: `items` may hold finished ones, and `count` is a minimum (with an
   * older lab-api it has only those done at another laboratory).
   */
  finishedKnown: boolean;
  /** False when there are more requests than were read: the older ones were not looked at, waiting or not. */
  allRead: boolean;
}
export interface Demographics {
  patientId: string; fullName: string | null; firstName: string | null; lastName: string | null;
  dateOfBirth: string | null; gender: string | null;
}

/**
 * The EHR lab request and visit that a result answers, so that they can be
 * opened from it: both or neither. Only what this facility's own rows confirm
 * is answered. `requestInError` stands in their place when that request, or
 * its visit, is marked entered in error here, which is often done because it
 * was for another patient: the result is answered as it is, and is not to be
 * read as this patient's without a check. Everyone who sees the result sees
 * it, also without the permission to open requests. The key is there only
 * when it is true.
 *
 * It comes from the status `entered_in_error` alone, so without it nothing is
 * said of whether the request was right. For a linked record's request the
 * status of that request or of its visit counts in the same way.
 *
 * None of the three means not known: the request is another facility's or
 * older than those read, Lab did not name it, or this reader may not open it.
 */
interface ResultOrder { labRequestId?: string; encounterId?: string; requestInError?: true }
export interface ReleasedResult extends FromMergedRecord, ResultOrder {
  id: string; version: string; title: string; recordedAt: string; effectiveAt: string | null;
  fields: Record<string, unknown>;
}

/**
 * A released result that the laboratory is correcting: which test, and when
 * it was last released (`recordedAt`, as on a released one), with no value
 * and nothing of the newer version.
 * `releasedInError`: the last released version was marked entered in error
 * (no key when Lab did not say).
 */
export interface ResultBeingCorrected extends FromMergedRecord, ResultOrder {
  id: string; title: string; recordedAt: string; collectedAt: string | null; releasedInError?: boolean;
}

/**
 * The newest released results, by the time of their last release: the one that
 * the laboratory's computer sent with it (`occurredAt`), not the server's.
 * `complete` says that these are the newest there are by that time; `more` says
 * whether there are older ones. `complete` is false when only a part of them
 * was read, from an older lab-api that answers page by page in the order of
 * the ids: a newer result may then be missing.
 *
 * `beingCorrected` stands apart, with its own limit, so that a result being
 * corrected neither reads as a released one nor falls off after newer ones. It
 * is left out when Lab did not confirm that it marks them (an older lab-api):
 * that means not known, never none.
 */
export interface RecentResults extends ChartList<ReleasedResult> {
  complete: boolean;
  beingCorrected?: ChartList<ResultBeingCorrected>;
}

/** This facility's visit that holds the notes read from a patient's paper records (0113), with its notes by state. */
export interface PaperVisit extends FromMergedRecord { encounterId: string; signedNotes: number; unsignedNotes: number }

/**
 * That there is older history, as counts only: the records come from the old
 * Health ID system (GET ehr/patients/:patientId/imported-records lists them,
 * the chart patient's own), `newestAt` being the newest one's time there, not
 * the day it was imported. `paperVisits` needs ehr.encounter.read as well: no
 * key means not known, never none. A count of 0 is not "no older history":
 * uploaded files, the old health profile, and results and medicines read from
 * paper are not counted.
 */
export interface ImportedRecords { count: number; more: boolean; newestAt: Date | null; paperVisits?: PaperVisit[] }

/**
 * ID-8b: whether the chart includes the rows of records merged into it, and
 * how many such records are linked (0 and false where there is no link, or on
 * a schema without 0175).
 */
export interface MergedRecords { included: boolean; count: number }
export const NO_MERGED_RECORDS: MergedRecords = Object.freeze({ included: false, count: 0 }) as MergedRecords;

export interface ChartSummary {
  patientId: string;
  facilityId: string;
  purposeOfUse: 'direct-care' | 'emergency';
  limits: typeof CHART_LIMITS;
  mergedRecords: MergedRecords;
  sections: {
    demographics?: Demographics;
    problems?: ChartList<ProblemRow>;
    medications?: ChartList<ChartMedication>;
    allergies?: EmergencyAllergies;
    latestVitals?: LatestVitals;
    recentVisits?: ChartList<VisitRow>;
    openLabRequests?: OpenLabRequests;
    recentResults?: RecentResults;
    importedRecords?: ImportedRecords;
  };
  leftOut: LeftOut[];
}

/** A visit entered in error hides everything recorded in it (EHR-C8a). */
const VISIT_NOT_IN_ERROR = (alias: string) => `not exists (select 1 from ehr.encounters e
     where e.id = ${alias}.encounter_id and e.patient_id = ${alias}.patient_id and e.facility_id = ${alias}.facility_id
       and e.status = 'entered_in_error')`;

/**
 * $1 the chart patient (bound once), $2 facility, $3 limit (+1 to tell
 * whether there are more). Every list reads the chart patient's rows and,
 * ID-8b, those of a record linked to it by a merge (`fromMergedRecord`).
 * Visits entered in error left out.
 */
export const RECENT_VISITS_SQL = `select id, encounter_number as "encounterNumber", encounter_type as "encounterType",
    status, started_at as "startedAt", ended_at as "endedAt", chief_complaint as "chiefComplaint",
    imported_paper_records as "importedPaperRecords", patient_id <> $1::uuid as "fromMergedRecord"
  from ehr.encounters
  where patient_id = any(${chartRecordIds(1)}) and facility_id = $2 and status <> 'entered_in_error'
  order by started_at desc, id desc limit $3`;

/** The emergency read's visits: completed ones at this facility, with the emergency read's columns. */
export const EMERGENCY_VISITS_SQL = `select id, encounter_type as "encounterType", status, started_at as "startedAt",
    ended_at as "endedAt", imported_paper_records as "importedPaperRecords",
    patient_id <> $1::uuid as "fromMergedRecord"
  from ehr.encounters
  where patient_id = any(${chartRecordIds(1)}) and facility_id = $2 and status = 'completed'
  order by started_at desc, id desc limit $3`;

/** Active problems: active, recurring or relapsed; never refuted or entered in error. */
export const ACTIVE_PROBLEMS_SQL = `select d.id, d.encounter_id as "encounterId", d.code_system as "codeSystem", d.code,
    d.display, d.clinical_status as "clinicalStatus", d.verification_status as "verificationStatus",
    d.onset_at as "onsetAt", d.notes, d.created_at as "createdAt", d.patient_id <> $1::uuid as "fromMergedRecord"
  from ehr.diagnoses d
  where d.patient_id = any(${chartRecordIds(1)}) and d.facility_id = $2
    and d.clinical_status in ('active', 'recurrence', 'relapse')
    and d.verification_status not in ('refuted', 'entered_in_error')
    and ${VISIT_NOT_IN_ERROR('d')}
  order by d.created_at desc, d.id desc limit $3`;

/**
 * Whether a prescription's own row says that its course is over: the same days as prescribedTimePassed (Lagos days, a
 * month ending on its last day where it lacks the day), without the pharmacy. On hold, without a length, with refills or
 * with an end date still ahead counts as running.
 */
const OVER_BY_ITS_OWN_DATES = (alias: string) => `${alias}.status = 'active' and ${alias}.ends_on is null
    and ${alias}.duration_value is not null and coalesce(${alias}.refills_allowed, 0) = 0
    and greatest(${alias}.starts_on, (${alias}.created_at at time zone 'Africa/Lagos')::date,
        (${alias}.updated_at at time zone 'Africa/Lagos')::date)
      + case ${alias}.duration_unit when 'day' then make_interval(days => ${alias}.duration_value)
          when 'week' then make_interval(weeks => ${alias}.duration_value)
          else make_interval(months => ${alias}.duration_value) end
      <= (now() at time zone 'Africa/Lagos')::date`;

/**
 * Current medicines: active or on hold, not ended before today (Lagos). The length and the refills are read whether or
 * not a prescription can be given them here (PRESCRIPTION_DISPENSING_DETAILS_ENABLED, ORD-12), since a row that has
 * them keeps them. `updatedAt` is for prescribedTimePassed only, and `prescriptionPatientId` is the prescription's own
 * patient, which its route is read under; the answer carries neither.
 *
 * Those still running come before those that are over by their own dates, each newest first, so that old short courses
 * with a recorded length cannot push a long-term medicine past the limit. Without an end date and a length nothing says
 * that a course is over: it counts as still running, and newer ones of that kind can push an older medicine off. A course
 * that was dispensed late can stand with the second although its prescribedTimePassed is false: here only the
 * prescription is known.
 */
export const CURRENT_MEDICATIONS_SQL = `select p.id, p.encounter_id as "encounterId",
    p.medication_code_system as "medicationCodeSystem", p.medication_code as "medicationCode",
    p.medication_display as "medicationDisplay", p.dose_quantity as "doseQuantity", p.dose_unit as "doseUnit",
    p.route_code as "routeCode", p.frequency, p.instructions, p.starts_on as "startsOn", p.ends_on as "endsOn",
    p.status, p.duration_value as "durationValue", p.duration_unit as "durationUnit",
    coalesce(p.refills_allowed, 0) as "refillsAllowed", p.created_at as "createdAt", p.updated_at as "updatedAt",
    p.patient_id as "prescriptionPatientId", p.patient_id <> $1::uuid as "fromMergedRecord"
  from ehr.prescriptions p
  where p.patient_id = any(${chartRecordIds(1)}) and p.facility_id = $2 and p.status in ('active', 'on_hold')
    and (p.ends_on is null or p.ends_on >= (now() at time zone 'Africa/Lagos')::date)
    and ${VISIT_NOT_IN_ERROR('p')}
  order by (${OVER_BY_ITS_OWN_DATES('p')}), p.created_at desc, p.id desc limit $3`;

/**
 * Open lab requests: active or on hold. `requestPatientId` is the request's
 * own patient, which its route is read under; the answer does not carry it.
 */
export const OPEN_LAB_REQUESTS_SQL = `select l.id, l.encounter_id as "encounterId", l.test_code_system as "testCodeSystem",
    l.test_code as "testCode", l.test_display as "testDisplay", l.priority, l.status,
    l.specimen_type_code as "specimenTypeCode", l.clinical_information as "clinicalInformation",
    l.created_at as "createdAt", l.patient_id as "requestPatientId", l.patient_id <> $1::uuid as "fromMergedRecord"
  from ehr.lab_requests l
  where l.patient_id = any(${chartRecordIds(1)}) and l.facility_id = $2 and l.status in ('active', 'on_hold')
    and ${VISIT_NOT_IN_ERROR('l')}
  order by l.created_at desc, l.id desc limit $3`;

/**
 * The chart's own lab requests that are no longer open, with their visits: with the open ones, which are read above, the
 * ones that Lab's ids of a result are checked against. Every row read costs a consent check, so none is read twice.
 * Those entered in error are left out here and read below. The result of an older request only has no `labRequestId`.
 */
export const RESULT_REQUESTS_SQL = `select l.id, l.encounter_id as "encounterId"
  from ehr.lab_requests l
  where l.patient_id = any(${chartRecordIds(1)}) and l.facility_id = $2
    and l.status not in ('active', 'on_hold', 'entered_in_error')
    and ${VISIT_NOT_IN_ERROR('l')}
  order by l.created_at desc, l.id desc limit $3`;

/**
 * The chart's own lab requests that are entered in error, by their own status or by their visit's. A list of their own,
 * so that an old one does not fall off after 200 newer closed requests: a patient has few of them or none. PostgreSQL
 * compares the status and the visit before the row policy (both comparisons are leakproof), so only the rows in error
 * cost a consent check, however many requests the patient has.
 */
export const RESULT_REQUESTS_IN_ERROR_SQL = `select l.id
  from ehr.lab_requests l
  where l.patient_id = any(${chartRecordIds(1)}) and l.facility_id = $2
    and (l.status = 'entered_in_error' or l.encounter_id = any(array(select e.id from ehr.encounters e
      where e.patient_id = any(${chartRecordIds(1)}) and e.facility_id = $2 and e.status = 'entered_in_error')))
  order by l.created_at desc, l.id desc limit $3`;

/**
 * The records from the old Health ID system of the chart patient ($1) alone,
 * as their own route lists them, counted up to $2. `readable` is the row
 * policy's own test: rows it hides would otherwise count as 0.
 */
export const IMPORTED_RECORDS_SQL = `select ehr.imported_record_read_context($1::uuid) as readable,
    count(*)::int as found, max(r.source_created_at) as "newestAt"
  from (select source_created_at from ehr.imported_medical_records
         where patient_id = $1::uuid order by source_created_at desc, id desc limit $2) r`;

/**
 * The visits at this facility ($2) that hold notes read from paper records:
 * one for each patient (0113), so the chart patient's ($1) and one for each
 * linked record. Notes entered in error are not counted, and a visit left
 * without any other note is not answered.
 */
export const IMPORTED_PAPER_VISITS_SQL = `select e.id as "encounterId", notes.signed as "signedNotes",
    notes.unsigned as "unsignedNotes", e.patient_id <> $1::uuid as "fromMergedRecord"
  from ehr.encounters e
  cross join lateral (
    select count(*) filter (where n.status in ('signed', 'amended'))::int as signed,
           count(*) filter (where n.status = 'draft')::int as unsigned
      from ehr.clinical_notes n
     where n.encounter_id = e.id and n.patient_id = e.patient_id and n.facility_id = e.facility_id) notes
  where e.patient_id = any(${chartRecordIds(1)}) and e.facility_id = $2 and e.imported_paper_records
    and e.status <> 'entered_in_error' and notes.signed + notes.unsigned > 0
  order by e.started_at desc, e.id desc`;

/**
 * ID-8b: the records linked to the chart patient ($1) by a live merge whose
 * rows the chart reads (the helper's answer less the chart patient), oldest
 * link first.
 */
export const MERGED_RECORDS_SQL = LINKED_RECORD_IDS_SQL;

/** Whether the row policies let this reader ($1 the chart patient, $2 the facility) read the chart's rows. */
export const CHART_READABLE_SQL = `select ehr.context_allows($1::uuid, $2::uuid, 'read_records') as allowed`;

type LocalSections = Pick<ChartSummary['sections'], 'problems' | 'allergies' | 'latestVitals' | 'recentVisits'
  | 'importedRecords'> & {
  medications?: ChartList<ReadMedication>;
  openLabRequests?: ChartList<RoutedLabRequest>;
};

/** What the chart's own rows say of the lab requests that a result may name: their visits, and which are in error. */
interface ResultRequests { visits: ReadonlyMap<string, string>; inError: ReadonlySet<string> }

/** What came back by the completed routes of the medicines and lab requests, by order; none for an order not read. */
type RouteReturns = ReadonlyMap<string, RouteReturn>;

/** What the authorized transaction answers: the EHR's sections, the linked records they include, and what they need. */
interface LocalRead {
  sections: LocalSections; sourcePatientIds: string[]; routeReturns: RouteReturns; resultRequests?: ResultRequests;
}

@Injectable()
export class ChartSummaryService {
  constructor(
    private readonly repository: ClinicalRepository,
    private readonly identity: IdentityApiService,
    private readonly lab: LabApiService,
    private readonly progress: WorkItemProgressService,
    private readonly orderRoutes: OrderRouteReader,
  ) {}

  async read(context: DataAccessContext, patientId: string): Promise<ChartSummary> {
    const emergency = context.purposeOfUse === 'emergency';
    if (context.purposeOfUse !== 'direct-care' && !emergency) {
      throw new DomainProblem(400, 'PURPOSE_OF_USE_REQUIRED', 'X-Purpose-Of-Use must be direct-care or emergency');
    }
    const permissions = context.actor.permissions;
    // Emergency: the emergency read's own permissions, both of them, as its route requires.
    if (emergency && EMERGENCY_READ_PERMISSIONS.some((permission) => !permissions.includes(permission))) {
      throw new DomainProblem(403, 'PERMISSION_DENIED', 'Required permission is missing');
    }
    const leftOut: LeftOut[] = [];
    const wanted = new Set<ChartSection>();
    for (const section of CHART_SECTIONS) {
      if (emergency && !EMERGENCY_SECTIONS.includes(section)) {
        leftOut.push({ section, reason: 'permission', message: LEFT_OUT_MESSAGES.emergency });
      } else if (!permissions.includes(CHART_SECTION_PERMISSIONS[section])) {
        leftOut.push({ section, reason: 'permission', message: LEFT_OUT_MESSAGES.permission });
      } else {
        wanted.add(section);
      }
    }

    // One consent check and one audit row (ehr.chart-summary.read), as every EHR read. A refusal by Identity is 403
    // CONSENT_REQUIRED, audited as denied; one by the row policies, asked again inside the transaction, is the same 403,
    // in the request's own failure row. Neither reads any of the chart. Counts only, never values.
    // ID-8b: a read that reached a linked record adds viaMerge and the linked records' ids.
    const { sections: local, sourcePatientIds, routeReturns, resultRequests } = await this.repository.run(
      context, patientId, 'read_records',
      { action: 'ehr.chart-summary.read', resourceType: 'chart-summary', resourceId: patientId,
        ...(emergency ? { breakGlassOnly: true } : {}),
        details: { sections: [...wanted] } },
      async (client) => {
        const value = await this.readLocal(client, context, patientId, wanted, emergency);
        return { value, details: { counts: localCounts(value.sections),
          ...mergedReadDetails(value.sourcePatientIds.map((id) => ({ patientId: id })), patientId) } };
      },
      undefined,
      // Every list is of one moment: access that ends, or a merge that is undone, between two of them empties none. When
      // PostgreSQL cancels it, because a row that the audit row refers to was changed meanwhile, all of it is run again:
      // each attempt asks for the access and reads every list anew, with the whole time for the route reads.
      { isolationLevel: 'REPEATABLE READ' },
    );
    const mergedRecords: MergedRecords = sourcePatientIds.length > 0
      ? { included: true, count: sourcePatientIds.length } : NO_MERGED_RECORDS;

    // After the transaction, as the per-section routes do. None of these throws. The calls to Lab all start now.
    const lab = new AbortController();
    const labWait = setTimeout(() => lab.abort(new HidRequestTimeoutError()), LAB_WAIT_MS);
    const [demographics, recentResults, medicationProgress, labProgress] = await Promise.all([
      wanted.has('demographics') ? this.demographics(context, patientId) : undefined,
      wanted.has('recentResults') ? this.recentResults(context, patientId, resultRequests, lab.signal) : undefined,
      local.medications ? this.progress.pharmacy(context, patientId, local.medications.items) : undefined,
      local.openLabRequests ? this.labProgress(context, patientId, local.openLabRequests.items, lab.signal) : undefined,
    ]).finally(() => clearTimeout(labWait));

    const sections: ChartSummary['sections'] = {};
    if (demographics && 'value' in demographics) sections.demographics = demographics.value;
    else if (demographics) leftOut.push(demographics.leftOut);
    if (local.problems) sections.problems = local.problems;
    if (local.medications && medicationProgress) {
      const today = lagosCalendarDate(new Date());
      sections.medications = { ...local.medications, items: local.medications.items.map(({ updatedAt, ...item }) => {
        const ownProgress = medicationProgress.get(item.id)!;
        const returned = routeReturns.get(item.id);
        const reversed = completedElsewhere(item.orderRoute) && !returned?.stands
          ? { routeDispensingReversed: returned ? true as const : null } : {};
        return { ...item, ownProgress, ...prescribedTime({ ...item, updatedAt }, ownProgress, item.orderRoute, today, returned),
          ...reversed };
      }) };
      if ([...medicationProgress.values()].some((value) => value.status === 'unknown')) {
        leftOut.push({ section: 'medications.ownProgress', reason: 'unavailable', message: LEFT_OUT_MESSAGES.pharmacyProgress });
      }
    }
    if (local.allergies) sections.allergies = local.allergies;
    if (local.latestVitals) sections.latestVitals = local.latestVitals;
    if (local.recentVisits) sections.recentVisits = local.recentVisits;
    if (local.openLabRequests && labProgress) {
      sections.openLabRequests = splitLabRequests({ ...local.openLabRequests,
        items: local.openLabRequests.items.map((item) => ({ ...item, ownProgress: labProgress.get(item.id)! })) }, routeReturns);
      if ([...labProgress.values()].some((value) => value.status === 'unknown')) {
        leftOut.push({ section: 'openLabRequests.ownProgress', reason: 'unavailable', message: LEFT_OUT_MESSAGES.labProgress });
      }
    }
    if (recentResults && 'value' in recentResults) sections.recentResults = recentResults.value;
    else if (recentResults) leftOut.push(recentResults.leftOut);
    if (local.importedRecords) {
      sections.importedRecords = local.importedRecords;
      if (!local.importedRecords.paperVisits) {
        leftOut.push({ section: 'importedRecords.paperVisits', reason: 'permission', message: LEFT_OUT_MESSAGES.permission });
      }
    } else if (wanted.has('importedRecords')) leftOut.push(left('importedRecords', 'unavailable'));

    return { patientId, facilityId: context.facilityId, purposeOfUse: emergency ? 'emergency' : 'direct-care',
      limits: CHART_LIMITS, mergedRecords, sections, leftOut };
  }

  /**
   * The EHR's own sections, inside the one authorized transaction (row-level
   * security applies), and the records linked to the chart (ID-8b): every
   * list reads through the link when a record is linked, else (and where the
   * transaction's database has no link, before 0175) the chart patient alone.
   */
  private async readLocal(client: PoolClient, context: DataAccessContext, patientId: string,
    wanted: ReadonlySet<ChartSection>, emergency: boolean): Promise<LocalRead> {
    const facilityId = context.facilityId;
    // Asked before the first list: a reader whom the row policies do not admit gets the consent error, never empty lists.
    if ((await client.query<{ allowed: boolean | null }>(CHART_READABLE_SQL, [patientId, facilityId])).rows[0]?.allowed !== true) {
      throw new DomainProblem(403, 'CONSENT_REQUIRED', 'Active consent and facility membership are required');
    }
    // Asked first of the lists: without a linked record each list reads the chart patient alone, and stops at its limit.
    const sourcePatientIds = await linkedRecordIds(client, patientId);
    const linked = sourcePatientIds.length > 0;
    const list = async <Row extends QueryResultRow & FromMergedRecord>(sql: string, limit: number):
      Promise<ChartList<Row>> => {
      const rows = (await client.query<Row>(linkedSql(sql, linked), [patientId, facilityId, limit + 1])).rows;
      return { items: rows.slice(0, limit).map((row) => ({ ...row, fromMergedRecord: row.fromMergedRecord === true })),
        more: rows.length > limit };
    };
    const value: LocalSections = {};
    // Every route read of this chart shares one time limit, in the order the reads run.
    const routeTime = new RouteReadTime(ROUTE_READS_MS);
    const routeReturns = new Map<string, RouteReturn>();
    const readReturns = async (kind: OrderRouteKind, orders: ReadonlyArray<{ id: string; orderRoute?: OrderRouteSummary | null }>,
      owners: ReadonlyArray<{ id: string; patientId?: unknown }>) => {
      const patientOf = new Map(owners.map((row) => [row.id, row.patientId]));
      const asked = orders.flatMap(({ id, orderRoute }) => orderRoute && completedElsewhere(orderRoute)
        ? [{ id, routeId: orderRoute.id, patientId: patientOf.get(id) }] : []);
      const found = await returnedByRowPatient(this.orderRoutes, client, context, kind, patientId, asked, routeTime);
      for (const [id, said] of found ?? []) routeReturns.set(id, said);
    };
    const medicineOwners: { id: string; patientId?: unknown }[] = [];
    if (wanted.has('recentVisits')) {
      value.recentVisits = await list<VisitRow>(emergency ? EMERGENCY_VISITS_SQL : RECENT_VISITS_SQL,
        CHART_LIMITS.recentVisits);
    }
    if (wanted.has('allergies')) value.allergies = await emergencyAllergies(client, patientId, facilityId);
    if (emergency) return { sections: value, sourcePatientIds, routeReturns };
    if (wanted.has('problems')) value.problems = await list<ProblemRow>(ACTIVE_PROBLEMS_SQL, CHART_LIMITS.problems);
    if (wanted.has('medications')) {
      const page = await list<MedicationRow>(CURRENT_MEDICATIONS_SQL, CHART_LIMITS.medications);
      // As the prescriptions list reads them: a read that fails or takes too long leaves only `orderRoute` out.
      medicineOwners.push(...page.items.map((row) => ({ id: row.id, patientId: row.prescriptionPatientId })));
      const routes = await summariesByRowPatient(this.orderRoutes, client, context, 'prescription', patientId, medicineOwners,
        routeTime);
      value.medications = { ...page, items: page.items.map(({ prescriptionPatientId: _own, ...row }) => withOrderRoute({ ...row,
        startsOn: calendarDate(row.startsOn) ?? null, endsOn: calendarDate(row.endsOn) ?? null,
        durationUnit: durationUnit(row.durationUnit) } as ReadMedication, routes)) };
      // Those whose length can be counted: prescribedTimePassed needs what came back. The others are read below.
      await readReturns('prescription', value.medications.items.filter(countableCourse), medicineOwners);
    }
    if (wanted.has('latestVitals')) value.latestVitals = await readLatestVitals(client, patientId, facilityId);
    if (wanted.has('openLabRequests')) {
      const page = await list<LabRequestRow & { requestPatientId?: string }>(OPEN_LAB_REQUESTS_SQL,
        CHART_LIMITS.labRequestsRead);
      value.openLabRequests = await this.routedLabRequests(client, context, patientId, page, routeTime);
      await readReturns('lab_request', value.openLabRequests.items.filter((item) => item.status === 'active'),
        page.items.map((row) => ({ id: row.id, patientId: row.requestPatientId })));
    }
    // The last of the route reads, in what is left of their time, so that it takes none from an answer above.
    if (value.medications) {
      await readReturns('prescription', value.medications.items.filter((item) => !countableCourse(item)), medicineOwners);
    }
    if (wanted.has('importedRecords')) {
      value.importedRecords = await this.importedRecords(client, context, patientId, linked);
    }
    if (!wanted.has('recentResults')) return { sections: value, sourcePatientIds, routeReturns };
    return { sections: value, sourcePatientIds, routeReturns,
      resultRequests: await this.resultRequests(client, patientId, facilityId, linked, value.openLabRequests?.items) };
  }

  /**
   * What the chart's own rows say of the lab requests that a result may name, read here under this transaction's own
   * consent check for the results that Lab answers after it. Their visits are read for a reader of the requests alone
   * (`open` are the open ones, just read). Which are in error is read for every reader of the results. Both are of the
   * moment of every other list, so none is open in one and in error in the other.
   */
  private async resultRequests(client: PoolClient, patientId: string, facilityId: string, linked: boolean,
    open?: readonly RoutedLabRequest[]): Promise<ResultRequests> {
    const read = async <Row extends { id: string }>(sql: string, limit: number) =>
      (await client.query<Row>(linkedSql(sql, linked), [patientId, facilityId, limit])).rows;
    const closed = open ? await read<{ id: string; encounterId: string }>(RESULT_REQUESTS_SQL, CHART_LIMITS.resultRequestsRead) : [];
    const inError = await read(RESULT_REQUESTS_IN_ERROR_SQL, CHART_LIMITS.resultRequestsInErrorRead);
    return { visits: new Map([...(open ?? []), ...closed].map((row) => [row.id, row.encounterId])),
      inError: new Set(inError.map((row) => row.id)) };
  }

  /** The counts of older history, or undefined where the row policy does not let this reader see the old records. */
  private async importedRecords(client: PoolClient, context: DataAccessContext, patientId: string, linked: boolean):
    Promise<ImportedRecords | undefined> {
    const limit = CHART_LIMITS.importedRecords;
    const old = (await client.query<{ readable: boolean | null; found: number; newestAt: Date | null }>(
      IMPORTED_RECORDS_SQL, [patientId, limit + 1])).rows[0];
    if (old?.readable !== true) return undefined;
    const counted = { count: Math.min(old.found, limit), more: old.found > limit, newestAt: old.newestAt };
    if (!context.actor.permissions.includes(CHART_SECTION_PERMISSIONS.recentVisits)) return counted;
    const visits = await client.query<QueryResultRow & PaperVisit>(linkedSql(IMPORTED_PAPER_VISITS_SQL, linked),
      [patientId, context.facilityId]);
    return { ...counted, paperVisits: visits.rows.map((row) => ({ ...row, fromMergedRecord: row.fromMergedRecord === true })) };
  }

  /**
   * The requests with their routes to other facilities, read in the same
   * transaction and with the same reader as the per-visit list: a route read
   * that fails leaves `orderRoute` out of its rows and never fails the chart.
   * The newest 50 are read by themselves and the older ones after them, each
   * read in its own savepoint, so that a slow read of the older ones costs the
   * newest nothing; both within what the chart's route reads have left
   * (`time`). When the first read fails the second is not started: it would
   * most likely wait for the same thing.
   */
  private async routedLabRequests(client: PoolClient, context: DataAccessContext, patientId: string,
    page: ChartList<LabRequestRow & { requestPatientId?: string }>, time: RouteReadTime): Promise<ChartList<RoutedLabRequest>> {
    const read = (items: typeof page.items) => summariesByRowPatient(this.orderRoutes, client, context, 'lab_request',
      patientId, items.map((item) => ({ id: item.id, patientId: item.requestPatientId })), time);
    const newest = page.items.slice(0, CHART_LIMITS.openLabRequests);
    const older = page.items.slice(CHART_LIMITS.openLabRequests);
    const newestRoutes = await read(newest);
    const olderRoutes = older.length > 0 && newestRoutes ? await read(older) : undefined;
    const routed = (items: typeof page.items, routes: Awaited<ReturnType<typeof read>>) =>
      items.map(({ requestPatientId: _own, ...item }) => withOrderRoute(item as LabRequestRow, routes));
    return { ...page, items: [...routed(newest, newestRoutes), ...routed(older, olderRoutes)] };
  }

  /**
   * Each request's progress in the own laboratory. lab() asks its calls of 100 ids one after another; here they go at
   * the same time, so that 200 requests wait no longer than 100. A call that fails, or is not answered when `labWait`
   * ends, leaves only its own ids unknown.
   */
  private async labProgress(context: DataAccessContext, patientId: string, items: readonly RoutedLabRequest[],
    labWait: AbortSignal): Promise<Map<string, LabOwnProgress>> {
    const calls: Array<Promise<Map<string, LabOwnProgress>>> = [];
    for (let start = 0; start === 0 || start < items.length; start += OWN_PROGRESS_BATCH) {
      calls.push(this.progress.lab(context, patientId, items.slice(start, start + OWN_PROGRESS_BATCH),
        { signal: labWait, timeoutMs: LAB_WAIT_MS }));
    }
    return new Map((await Promise.all(calls)).flatMap((found) => [...found]));
  }

  /** The patient card Identity gives the EHR (name, date of birth, gender); never the Health ID. */
  private async demographics(context: DataAccessContext, patientId: string):
    Promise<{ value: Demographics } | { leftOut: LeftOut }> {
    try {
      const profile = await this.identity.staffPatientProfile(patientId, context);
      if (profile.patientId !== patientId) return { leftOut: left('demographics', 'unavailable') };
      return { value: { patientId, fullName: text(profile.fullName), firstName: text(profile.firstName),
        lastName: text(profile.lastName), dateOfBirth: text(profile.dateOfBirth), gender: text(profile.gender) } };
    } catch (error) {
      return { leftOut: left('demographics', reasonFor(error)) };
    }
  }

  /**
   * The newest released results Lab gives the EHR for this patient (Lab checks the access and audits the read), and
   * apart from them those being corrected. Lab answers both in one page, the newest of each kind, and says whether there
   * are more (isNewestPage), so one read is enough.
   *
   * An older lab-api answers page by page in the order of the ids. Its pages are read one after another, up to
   * RESULT_PAGE_LIMIT; when `labWait` ends, those read by then are answered as an incomplete read. Only the first
   * request asks for the marks: with them there is no cursor.
   *
   * A row that looks marked never reaches `items`, whatever Lab answered, nor does a result that also came as one being
   * corrected; one that came twice stands there once. `complete` is true only when the rows are what Lab says they are.
   */
  private async recentResults(context: DataAccessContext, patientId: string, requests: ResultRequests | undefined,
    labWait: AbortSignal): Promise<{ value: RecentResults } | { leftOut: LeftOut }> {
    const released: ReleasedResult[] = [];
    const corrected: ResultBeingCorrected[] = [];
    let newest: NewestPage | undefined;
    let cursor: string | undefined;
    let allRead = false;
    let asSaid = true;
    let pages = 0;
    try {
      for (; pages < RESULT_PAGE_LIMIT; pages++) {
        const answer = await untilStopped(this.lab.staffReleasedResults(context, patientId, cursor, labWait,
          { markCorrections: pages === 0 }), labWait);
        if (pages === 0 && isNewestPage(answer)) newest = answer;
        asSaid &&= newest !== undefined || !hasPartOfNewestPage(answer);
        for (const record of answer.records as Record<string, unknown>[]) {
          const result = releasedResult(record, patientId, requests);
          if (looksMarked(record)) {
            corrected.push(resultBeingCorrected(result));
            asSaid &&= newest !== undefined && result.fields.correctionPending === true;
          } else released.push(result);
        }
        if (!answer.nextCursor || answer.nextCursor === cursor) { allRead = !answer.nextCursor; break; }
        cursor = answer.nextCursor;
      }
    } catch (error) {
      // Only the time running out leaves the pages before it: after a refusal or a failure nothing is shown.
      if (pages === 0 || !labWait.aborted) return { leftOut: left('recentResults', reasonFor(error)) };
    }
    const limit = CHART_LIMITS.recentResults;
    const pending = new Set(corrected.map((result) => result.id));
    const items = released.filter((result) => !pending.has(result.id));
    // Lab answers each result once, in one of the two groups.
    asSaid &&= new Set([...released, ...corrected].map((result) => result.id)).size === released.length + corrected.length;
    // Too few rows although there are more: these are not the newest ones either.
    const complete = asSaid && (newest ? !newest.moreReleased || items.length >= limit : allRead);
    return { value: { ...newestFirst(items, (result) => result.recordedAt, limit, complete && !newest?.moreReleased), complete,
      ...(newest ? { beingCorrected: newestFirst(corrected, (result) => result.recordedAt,
        CHART_LIMITS.resultsBeingCorrected, !newest.moreBeingCorrected) } : {}) } };
  }
}

/** Lab's one page of corrections=marked: the newest of each kind, and for each whether there are more. */
type NewestPage = PatientLabPage & { moreReleased: boolean; moreBeingCorrected: boolean };

function isNewestPage(answer: PatientLabPage): answer is NewestPage {
  return answer.corrections === 'marked' && !answer.nextCursor && typeof answer.moreReleased === 'boolean'
    && typeof answer.moreBeingCorrected === 'boolean';
}

/** An older lab-api's page has none of these. One with only some is read as such a page, and never as a complete one. */
function hasPartOfNewestPage({ corrections, moreReleased, moreBeingCorrected }: PatientLabPage): boolean {
  return [corrections, moreReleased, moreBeingCorrected].some((said) => said !== undefined);
}

function left(section: ChartSection, reason: LeftOutReason): LeftOut {
  return { section, reason, message: reason === 'permission' ? LEFT_OUT_MESSAGES.permission : LEFT_OUT_MESSAGES.unavailable };
}

/** A refusal (403) is the caller's permission; anything else (down, slow, malformed, 401 between services) is unavailable. */
function reasonFor(error: unknown): LeftOutReason {
  return error instanceof DomainProblem && error.getStatus() === 403 ? 'permission' : 'unavailable';
}

function text(value: unknown): string | null {
  return typeof value === 'string' ? value : null;
}

/**
 * ID-8b: a released result as the summary answers it, with fromMergedRecord:
 * Lab's own flag when it answers one, else whether the result's patient (when
 * Lab answers it) is not the chart's, else false (a Lab image from before
 * ID-8b reads the chart patient's results only). Lab's linked read must answer
 * one of the two for a linked record's result to be marked.
 *
 * Lab's ids of the request and its visit are not passed on as they come
 * (resultOrder), and neither is anything of Lab's under the summary's names.
 */
function releasedResult(record: Record<string, unknown>, chartPatientId: string,
  requests: ResultRequests | undefined): ReleasedResult {
  const { sourceEhrOrderId, sourceEncounterId, labRequestId: _request, encounterId: _visit, requestInError: _mark,
    ...row } = record;
  const fromMergedRecord = typeof record.fromMergedRecord === 'boolean' ? record.fromMergedRecord
    : typeof record.patientId === 'string' && record.patientId.toLowerCase() !== chartPatientId.toLowerCase();
  return { ...(row as unknown as ReleasedResult), fromMergedRecord,
    ...resultOrder(sourceEhrOrderId, sourceEncounterId, requests) };
}

/**
 * What is answered of the lab request and visit that Lab names for a result: both ids when the chart's own requests hold
 * that pair, and `requestInError` in their place when they hold the request as one in error, whatever visit Lab names.
 */
function resultOrder(request: unknown, visit: unknown, requests: ResultRequests | undefined): ResultOrder {
  const labRequestId = typeof request === 'string' ? request.toLowerCase() : '';
  if (requests?.inError.has(labRequestId)) return { requestInError: true };
  const encounterId = requests?.visits.get(labRequestId);
  return encounterId !== undefined && typeof visit === 'string' && visit.toLowerCase() === encounterId
    ? { labRequestId, encounterId } : {};
}

/**
 * Whether Lab marked the row as a result being corrected, or it only looks
 * so: any mark but false, its words, or the version text of a pending
 * correction. An ordinary row has no `releasedInError` at all. The safe side,
 * since a row in `items` reads as an ordinary released result.
 */
function looksMarked(record: Record<string, unknown>): boolean {
  const fields = record.fields as Record<string, unknown> | undefined;
  return [fields, record].some((row) => [row?.correctionPending, row?.releasedInError]
    .some((mark) => mark !== undefined && mark !== null && mark !== false))
    || (typeof fields?.status === 'string' && /\bcorrecting\b/i.test(fields.status))
    || (typeof record.version === 'string' && record.version.includes(':pending:'));
}

/** A marked row as the summary answers it: only these fields are taken, so no value can come with it. */
function resultBeingCorrected(result: ReleasedResult): ResultBeingCorrected {
  const releasedInError = result.fields.releasedInError;
  return { id: result.id, title: result.title, recordedAt: result.recordedAt, collectedAt: result.effectiveAt ?? null,
    ...(typeof releasedInError === 'boolean' ? { releasedInError } : {}), fromMergedRecord: result.fromMergedRecord,
    ...(result.labRequestId ? { labRequestId: result.labRequestId, encounterId: result.encounterId } : {}),
    ...(result.requestInError ? { requestInError: true } : {}) };
}

/**
 * The newest `limit` by a time (recordedAt is when the laboratory released it), each id once, by its newest row; `more`
 * also when these are not `all`.
 */
function newestFirst<Item extends { id: string }>(items: readonly Item[], at: (item: Item) => string | Date | null,
  limit: number, all: boolean): ChartList<Item> {
  const seen = new Set<string>();
  const sorted = [...items].sort((a, b) => timeOf(at(b)) - timeOf(at(a)) || (a.id < b.id ? 1 : -1))
    .filter(({ id }) => !seen.has(id) && seen.add(id));
  return { items: sorted.slice(0, limit), more: sorted.length > limit || !all };
}

function timeOf(value: string | Date | null): number {
  const time = value instanceof Date ? value.getTime() : Date.parse(value ?? '');
  return Number.isFinite(time) ? time : 0;
}

/**
 * The own laboratory released every result, corrects none of them now and has no other started test to finish. Lab must
 * say both: an older lab-api says neither, and its request stays with the waiting ones.
 */
const ownResultsBack = ({ ownProgress }: ChartLabRequest) => ownProgress.status === 'results_ready'
  && ownProgress.correctionPending === false && ownProgress.resultPending === false;

/**
 * Another laboratory sent results back that still stand: not reported as another patient's, and not all marked entered
 * in error since. Not known counts as not back.
 */
const routeResultsBack = ({ id, orderRoute }: ChartLabRequest, returns: RouteReturns) =>
  completedElsewhere(orderRoute) && returns.get(id)?.stands === true;

/**
 * Whether the answer above can be relied on for a request. One on hold stays
 * with the waiting ones whatever the laboratories say. Without
 * `correctionPending` and `resultPending` (an older lab-api) a result being
 * corrected or still to come beside a released one of the same test cannot be
 * seen.
 */
function resultsKnown(item: ChartLabRequest, returns: RouteReturns): boolean {
  if (item.status !== 'active' || routeResultsBack(item, returns)) return true;
  const { status, correctionPending, resultPending } = item.ownProgress;
  if (status === 'unknown' || correctionPending === undefined || resultPending === undefined) return false;
  if (ownResultsBack(item)) return true;
  return completedElsewhere(item.orderRoute) ? returns.has(item.id) : item.orderRoute !== undefined;
}

/**
 * The requests read, newest first, split into those still waiting and those
 * with results back. What is not known stays with the waiting ones: under
 * `finished` a test that nobody did would be hidden. Results back does not
 * mean that anyone has read them. `returns` says what came back by the
 * completed routes.
 */
export function splitLabRequests(read: ChartList<ChartLabRequest>, returns: RouteReturns): OpenLabRequests {
  const back = read.items.filter((item) => item.status === 'active' && (ownResultsBack(item) || routeResultsBack(item, returns)));
  const waiting = read.items.filter((item) => !back.includes(item));
  return {
    items: waiting.slice(0, CHART_LIMITS.openLabRequests),
    more: waiting.length > CHART_LIMITS.openLabRequests || read.more,
    finished: { count: back.length, ...newestFirst(back,
      (item) => item.ownProgress.lastResultAt ?? item.orderRoute?.completedAt ?? item.createdAt,
      CHART_LIMITS.finishedLabRequests, true) },
    finishedKnown: read.items.every((item) => resultsKnown(item, returns)),
    allRead: !read.more,
  };
}

function localCounts(value: LocalSections): Record<string, number> {
  const counts: Record<string, number> = {};
  if (value.recentVisits) counts.recentVisits = value.recentVisits.items.length;
  if (value.allergies) counts.allergies = value.allergies.recorded.length;
  if (value.problems) counts.problems = value.problems.items.length;
  if (value.medications) counts.medications = value.medications.items.length;
  if (value.latestVitals) counts.latestVitals = Object.keys(value.latestVitals.measures).length;
  if (value.openLabRequests) counts.openLabRequests = value.openLabRequests.items.length;
  if (value.importedRecords) counts.importedRecords = value.importedRecords.count;
  if (value.importedRecords?.paperVisits) counts.importedPaperVisits = value.importedRecords.paperVisits.length;
  return counts;
}
