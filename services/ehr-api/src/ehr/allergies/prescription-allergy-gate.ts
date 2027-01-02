import type { PoolClient } from 'pg';
import { DomainProblem } from '../../common/problem';
import type { DataAccessContext } from '../../common/request-context';
import { chartRecordIds, chartRecordSql, type MergedReadDetails } from '../shared/patient-record-ids';
import type { AllergyMatch } from './allergy-match';
import { checkMedicineAgainstAllergies, lockPatientAllergies, patientReportedTerm, warningToken } from './allergy-reader';
import { type AllergyAcknowledgementDto, isValidAcknowledgementReason, WARNING_TOKEN } from './allergies.dto';

/**
 * When the reason was given: at create, on Activate (draft), on Resume (on
 * hold), on sending a draft or active prescription to another facility, or
 * on handing an active one to this facility's pharmacy (the hand-off).
 */
export type AllergyAcknowledgementStage = 'create' | 'activate' | 'resume' | 'send' | 'handoff';

/**
 * What failed in the acknowledgement, as one `errors[]` entry each
 * (`field: allergyAcknowledgement.rejected`, `code`, a plain-English message):
 * - ALLERGY_ACKNOWLEDGEMENT_MISSING: none was sent (the first warning);
 * - ALLERGY_ACKNOWLEDGEMENT_REASON_MISSING: no reason, or only spaces;
 * - ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID: under 10 or over 500 characters
 *   after trimming, no word of three letters, or a control character;
 * - ALLERGY_WARNING_TOKEN_INVALID: no warningToken, or not 64 lower-case hex;
 * - ALLERGY_WARNING_TOKEN_STALE: a well-formed token of another warning (an
 *   allergy recorded meanwhile, another medicine, the patient's text changed).
 * A reason and a token can both fail: two entries.
 */
export type AllergyAcknowledgementFailure =
  | 'ALLERGY_ACKNOWLEDGEMENT_MISSING'
  | 'ALLERGY_ACKNOWLEDGEMENT_REASON_MISSING'
  | 'ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID'
  | 'ALLERGY_WARNING_TOKEN_INVALID'
  | 'ALLERGY_WARNING_TOKEN_STALE';

export const ALLERGY_ACKNOWLEDGEMENT_REJECTED_FIELD = 'allergyAcknowledgement.rejected';

const FAILURE_MESSAGES: Readonly<Record<AllergyAcknowledgementFailure, string>> = {
  ALLERGY_ACKNOWLEDGEMENT_MISSING: 'Check the allergies and give a reason to go ahead.',
  ALLERGY_ACKNOWLEDGEMENT_REASON_MISSING: 'Give a reason to go ahead with this medicine.',
  ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID:
    'The reason must be 10 to 500 characters, with at least one word, and no control characters other than new lines.',
  ALLERGY_WARNING_TOKEN_INVALID: 'The allergy warning was not identified. Check the allergies again.',
  ALLERGY_WARNING_TOKEN_STALE:
    'The allergy warning changed since it was shown. Check the allergies again and give a reason to go ahead.',
};

/** Which parts of the acknowledgement fail for the current warning (empty: it is accepted). */
export function acknowledgementFailures(
  acknowledgement: AllergyAcknowledgementDto | undefined, currentToken: string,
): AllergyAcknowledgementFailure[] {
  if (!acknowledgement) return ['ALLERGY_ACKNOWLEDGEMENT_MISSING'];
  const failures: AllergyAcknowledgementFailure[] = [];
  const reason = typeof acknowledgement.reason === 'string' ? acknowledgement.reason.trim() : '';
  if (reason.length === 0) failures.push('ALLERGY_ACKNOWLEDGEMENT_REASON_MISSING');
  else if (!isValidAcknowledgementReason(reason)) failures.push('ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID');
  const token = acknowledgement.warningToken;
  if (typeof token !== 'string' || !WARNING_TOKEN.test(token)) failures.push('ALLERGY_WARNING_TOKEN_INVALID');
  else if (token !== currentToken) failures.push('ALLERGY_WARNING_TOKEN_STALE');
  return failures;
}

/**
 * The 409 that asks for (or again for) the prescriber's reason, with every
 * current warning, its token, and one entry per part of the acknowledgement
 * that failed (`failures`; ALLERGY_ACKNOWLEDGEMENT_MISSING when none is given).
 */
export function allergyAcknowledgementRequired(
  matches: readonly AllergyMatch[], medicine: { display: string; code?: string | null },
  failures: readonly AllergyAcknowledgementFailure[] = ['ALLERGY_ACKNOWLEDGEMENT_MISSING'],
): DomainProblem {
  const stale = failures.includes('ALLERGY_WARNING_TOKEN_STALE');
  const onlyMissing = failures.length === 1 && failures[0] === 'ALLERGY_ACKNOWLEDGEMENT_MISSING';
  return new DomainProblem(409, 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED',
    stale
      ? FAILURE_MESSAGES.ALLERGY_WARNING_TOKEN_STALE
      : onlyMissing
        ? 'This medicine may match an allergy on the patient\'s record. Check the allergies and give a reason to go ahead.'
        : 'The reason to go ahead after the allergy warning was not accepted. Check the allergies and give a reason to go ahead.',
    [
      ...matches.map((match) => ({ field: 'allergyAcknowledgement', messages: [match.message] })),
      { field: 'allergyAcknowledgement.warningToken', messages: [warningToken(matches, medicine)] },
      ...failures.map((code) => ({ field: ALLERGY_ACKNOWLEDGEMENT_REJECTED_FIELD, code, messages: [FAILURE_MESSAGES[code]] })),
    ]);
}

/**
 * The allergy check reads the allergies under forced RLS, which admits only
 * read access (`read_records`) to the patient at the current facility. Write
 * access does not always bring it: a write_records grant covers reading, but a
 * patient's deny directive may name read_records alone. The reads would then
 * see no allergy and the check no match, so the check fails closed: it asks
 * the database, in the caller's transaction, whether this facility may read
 * the patient's records, and if not refuses as ClinicalRepository.run refuses
 * a missing consent (403 CONSENT_REQUIRED), before anything is written.
 */
export async function requireAllergyReadAccess(
  client: PoolClient, context: DataAccessContext, patientId: string,
): Promise<void> {
  const result = await client.query<{ allowed: boolean | null }>(
    `select ehr.context_allows($1::uuid, $2::uuid, 'read_records') as allowed`,
    [patientId, context.facilityId],
  );
  if (result.rows[0]?.allowed !== true) {
    throw new DomainProblem(403, 'CONSENT_REQUIRED',
      'Active consent to read the patient\'s records is required to check their allergies');
  }
}

/**
 * What the prescribing allergy check answers: the matches the reason covers
 * (empty: nothing to record), and the audit details of what it read (ID-8b:
 * `viaMerge` and the linked records whose allergies it read; none when every
 * allergy read is the chart patient's own), which the caller adds to its
 * command's audit row.
 */
export interface PrescriptionAllergyCheck {
  matches: AllergyMatch[];
  mergedRead: MergedReadDetails;
}

/**
 * The allergy check before a prescription is written as, or becomes, active,
 * and before it leaves the prescriber (sent to another facility or handed to
 * this facility's pharmacy) (0117). Answers the matches the reason covers
 * (empty: nothing to record). A match already covered by a reason stored for
 * this prescription (`prescriptionId`, on Activate, Resume, send or hand-off)
 * needs none.
 * Otherwise the request must carry an acknowledgement with a valid reason
 * whose warningToken is the one of the current warning; if not, 409 with the
 * current warning and what failed. With no match, an acknowledgement is
 * ignored, whatever it holds. Without read access to the patient's records at
 * this facility, 403 CONSENT_REQUIRED (requireAllergyReadAccess): no match
 * found under RLS never stands for "no allergy".
 */
export async function checkPrescriptionAllergies(
  client: PoolClient,
  context: DataAccessContext,
  patientId: string,
  medicine: { display: string; code?: string | null },
  acknowledgement: AllergyAcknowledgementDto | undefined,
  prescriptionId?: string,
): Promise<PrescriptionAllergyCheck> {
  // Serialized with recording an allergy for this patient, in the transaction that writes the prescription.
  await lockPatientAllergies(client, patientId);
  // After the lock, right before the reads it guards: the check takes no lock (the lock order is
  // unchanged), and under READ COMMITTED no lock wait lies between it and the reads.
  await requireAllergyReadAccess(client, context, patientId);
  const { matches, mergedRead } = await checkMedicineAgainstAllergies(client, patientId, context.facilityId, medicine);
  if (matches.length === 0) return { matches: [], mergedRead };
  if (prescriptionId && await allCovered(client, context, patientId, prescriptionId, matches)) {
    return { matches: [], mergedRead };
  }
  const failures = acknowledgementFailures(acknowledgement, warningToken(matches, medicine));
  if (failures.length > 0) throw allergyAcknowledgementRequired(matches, medicine, failures);
  return { matches, mergedRead };
}

async function allCovered(
  client: PoolClient, context: DataAccessContext, patientId: string, prescriptionId: string, matches: readonly AllergyMatch[],
): Promise<boolean> {
  const stored = await client.query<{ matchedRecordedAllergyIds: string[] | null; patientReportedTerms: string[] | null }>(
    `select matched_recorded_allergy_ids as "matchedRecordedAllergyIds", patient_reported_terms as "patientReportedTerms"
       from ehr.prescription_allergy_acknowledgements
      where prescription_id = $1 and patient_id = $2 and facility_id = $3`,
    [prescriptionId, patientId, context.facilityId],
  );
  const acknowledged = new Set(stored.rows.flatMap((row) => row.matchedRecordedAllergyIds ?? []));
  // Each of the patient's own terms must have been acknowledged itself: a term added since is new.
  const terms = new Set(stored.rows.flatMap((row) => row.patientReportedTerms ?? []));
  return matches.every((match) => match.source === 'patient_reported'
    ? terms.has(patientReportedTerm(match))
    : (match.allergyIds ?? (match.allergyId ? [match.allergyId] : [])).every((id) => acknowledged.has(id)));
}

/** The most terms, and the most recorded allergies, one stored reason can name (0117's checks). */
const ACKNOWLEDGED_LIMIT = 50;

/**
 * Stores the reason with the allergies it covers (append-only), in the
 * caller's transaction. Answers the audit details: flags and counts only,
 * never the substance or the reason text. One row names at most 50 terms and
 * 50 recorded allergies; a warning with more (a long text of the patient's)
 * is stored in several rows with the same reason, so all of it is covered.
 */
export async function recordAllergyAcknowledgement(
  client: PoolClient,
  context: DataAccessContext,
  patientId: string,
  prescriptionId: string,
  stage: AllergyAcknowledgementStage,
  matches: readonly AllergyMatch[],
  acknowledgement: AllergyAcknowledgementDto,
): Promise<{ allergyOverride: true; matchedRecordedCount: number; patientReportedMatched: boolean }> {
  // checkPrescriptionAllergies accepted it; checked again so nothing else is ever stored.
  const reason = acknowledgement.reason?.trim() ?? '';
  if (!isValidAcknowledgementReason(reason)) {
    throw new Error('An allergy acknowledgement reason reached storage unchecked');
  }
  const matchedRecordedAllergyIds = [...new Set(matches.flatMap((match) =>
    match.allergyIds ?? (match.allergyId ? [match.allergyId] : [])))];
  const patientReportedTerms = [...new Set(matches.flatMap((match) =>
    match.source === 'patient_reported' ? [patientReportedTerm(match)] : []))];
  for (let from = 0; from === 0 || from < Math.max(matchedRecordedAllergyIds.length, patientReportedTerms.length);
    from += ACKNOWLEDGED_LIMIT) {
    const ids = matchedRecordedAllergyIds.slice(from, from + ACKNOWLEDGED_LIMIT);
    const terms = patientReportedTerms.slice(from, from + ACKNOWLEDGED_LIMIT);
    await client.query(
      `insert into ehr.prescription_allergy_acknowledgements (
         prescription_id, patient_id, facility_id, created_by, created_by_membership_id,
         reason, matched_recorded_allergy_ids, patient_reported_matched, stage, patient_reported_terms
       ) values ($1, $2, $3, $4, $5, $6, $7::uuid[], $8, $9, $10::text[])`,
      [prescriptionId, patientId, context.facilityId, context.actor.accountId, context.membershipId,
        reason, ids, terms.length > 0, stage, terms],
    );
  }
  return { allergyOverride: true, matchedRecordedCount: matchedRecordedAllergyIds.length,
    patientReportedMatched: patientReportedTerms.length > 0 };
}

/**
 * A stored acknowledgement as the prescription reads answer it (0117): when
 * (`stage`, `createdAt`), who (`createdBy` account, `createdByMembershipId`),
 * the reason, and what it covered (the recorded allergy ids, whether the
 * patient's own text matched and which of its terms). Oldest first.
 */
export interface PrescriptionAllergyAcknowledgement {
  id: string;
  stage: AllergyAcknowledgementStage;
  reason: string;
  createdBy: string;
  createdByMembershipId: string;
  createdAt: Date;
  matchedRecordedAllergyIds: string[];
  patientReportedMatched: boolean;
  patientReportedTerms: string[];
}

/**
 * The acknowledgements of the listed prescriptions ($1 their ids, $2 the
 * chart patient, $3 the facility): ID-8b, a prescription of a record linked
 * to the chart by a merge keeps its own.
 */
export const ALLERGY_ACKNOWLEDGEMENTS_SQL = `select id, prescription_id as "prescriptionId", stage, reason,
            created_by as "createdBy", created_by_membership_id as "createdByMembershipId", created_at as "createdAt",
            matched_recorded_allergy_ids as "matchedRecordedAllergyIds",
            patient_reported_matched as "patientReportedMatched", patient_reported_terms as "patientReportedTerms"
       from ehr.prescription_allergy_acknowledgements
      where prescription_id = any($1::uuid[]) and patient_id = any(${chartRecordIds(2)}) and facility_id = $3
      order by created_at, id`;

/**
 * The acknowledgements stored for these prescriptions, by prescription id,
 * in the caller's transaction (RLS: read access at their own facility).
 */
export async function readAllergyAcknowledgements(
  client: PoolClient, context: DataAccessContext, patientId: string, prescriptionIds: readonly string[],
): Promise<Map<string, PrescriptionAllergyAcknowledgement[]>> {
  const byPrescription = new Map<string, PrescriptionAllergyAcknowledgement[]>();
  if (prescriptionIds.length === 0) return byPrescription;
  const result = await client.query<PrescriptionAllergyAcknowledgement & { prescriptionId: string }>(
    chartRecordSql(client, ALLERGY_ACKNOWLEDGEMENTS_SQL),
    [prescriptionIds, patientId, context.facilityId],
  );
  for (const { prescriptionId, ...row } of result.rows) {
    const list = byPrescription.get(prescriptionId) ?? [];
    list.push(row);
    byPrescription.set(prescriptionId, list);
  }
  return byPrescription;
}
