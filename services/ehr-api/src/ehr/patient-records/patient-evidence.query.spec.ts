import { createHash } from 'node:crypto';
import { PATIENT_EVIDENCE_QUERY, STAFF_EVIDENCE_QUERY, evidenceQuery } from './patient-evidence.query';
import { attachmentTextQuery } from './patient-attachment-text.service';
import { LOINC_SYSTEM_SQL_PATTERN, SENSITIVE_LOINC_CODES, SENSITIVE_LOINC_SQL_LIST, SENSITIVE_RANGE_SQL_PATTERN, SENSITIVE_TEST_SQL_PATTERN }
  from './patient-evidence.policy';

const sha = (value: string) => createHash('sha256').update(value).digest('hex');
// The staff chat's two queries as they were at 34d69557 (staff-evidence.service.ts:15-18, :26-29).
// EHR-C8b (0142) changed the evidence query on purpose, in its vitals branch
// only: readings entered in error are left out, and the two status columns
// stay out of the fields (was fd73cd5d42d12fb4f1faa20cc4f22851aed5eda132c87d614cfb1a02c48b250f).
const STAFF_EVIDENCE_SHA256 = 'b15ada065bb22c1564484a2ca6bc993da04bd24eec626c75d6ccf81be681bffc';
const STAFF_DOCUMENTS_SHA256 = 'fc695715139604a243b48813cac51bc7f33d91b1b03d0a029c659ebd8c743dab';
const branch = (query: string, kind: string) => query.split('union all').find(b => b.includes(`'${kind}',`) || b.includes(`'${kind}' kind`))!;

describe('Staff chat queries stay exactly as they were (golden)', () => {
  it('keeps the staff evidence query, plus patient_id in the final select and (ID-8b) the chart\'s record ids', () => {
    expect(STAFF_EVIDENCE_QUERY).toBe(evidenceQuery('staff'));
    // ID-8b (F8): the one patient filter reads the chart's record ids; with it put back, the query is as pinned.
    const linkedFilter = 'where patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[]) and kind=any($4::text[])';
    expect(STAFF_EVIDENCE_QUERY).toContain(linkedFilter);
    const withoutPatientId = STAFF_EVIDENCE_QUERY.replace(linkedFilter, 'where patient_id=$1 and kind=any($4::text[])')
      .replace(',origin_hint,patient_id from sources', ',origin_hint from sources');
    expect(withoutPatientId).not.toBe(STAFF_EVIDENCE_QUERY);
    expect(sha(withoutPatientId)).toBe(STAFF_EVIDENCE_SHA256);
  });

  it('keeps the staff document query byte for byte', () => {
    expect(sha(attachmentTextQuery('staff'))).toBe(STAFF_DOCUMENTS_SHA256);
    expect(attachmentTextQuery('staff')).not.toContain('classification');
  });

  it('keeps everything staff needs: refuted diagnoses with notes, request reasons, instructions and cancelled items', () => {
    expect(STAFF_EVIDENCE_QUERY).toContain("'notes',d.notes");
    expect(STAFF_EVIDENCE_QUERY).toContain("'information',l.clinical_information");
    expect(STAFF_EVIDENCE_QUERY).toContain("'instructions',p.instructions");
    expect(STAFF_EVIDENCE_QUERY).toContain("from ehr.prescriptions p where p.status not in ('draft','entered_in_error')");
    expect(STAFF_EVIDENCE_QUERY).not.toContain(SENSITIVE_TEST_SQL_PATTERN);
    expect(STAFF_EVIDENCE_QUERY).not.toContain('_encounterStatus');
  });

  it('uses the same sensitive test list as lab-api (patient-results.query.spec.ts pins the same hash)', () => {
    expect(sha(SENSITIVE_TEST_SQL_PATTERN)).toBe('462002fa10ebb74694dae554046f709f05af809b83c538d63a08abfaabb72987');
    // The same list without its pregnancy words, for a lab result's reference range (Ola's call 2 for round 3).
    expect(sha(SENSITIVE_RANGE_SQL_PATTERN)).toBe('803cc245d7ed6f21f45e7622fecc8367953c5d4845f2beaf2c34aab3fa85b6e0');
  });

  it('refuses an unknown audience', () => {
    expect(() => evidenceQuery('other' as never)).toThrow('Unknown evidence audience');
    expect(() => attachmentTextQuery('other' as never)).toThrow('Unknown evidence audience');
  });
});

describe('The patient evidence query', () => {
  const completed = (alias: string) =>
    `join ehr.encounters e on e.id=${alias}.encounter_id and e.patient_id=${alias}.patient_id and e.facility_id=${alias}.facility_id and e.status='completed'`;

  it('reads the patient\'s own record only: no merge link is followed (0175, Q3; 0182, D-C)', () => {
    for (const query of [PATIENT_EVIDENCE_QUERY, attachmentTextQuery('patient')]) {
      expect(query).not.toMatch(/patient_record_ids|patient_merges|merged/i);
      expect(query).toMatch(/patient_id\s*=\s*\$1/);
    }
    expect(STAFF_EVIDENCE_QUERY).toContain('identity.patient_record_ids($1::uuid)');
  });

  it('reads notes, prescriptions and requests only from a completed visit (A4)', () => {
    expect(branch(PATIENT_EVIDENCE_QUERY, 'note')).toContain(completed('n'));
    expect(branch(PATIENT_EVIDENCE_QUERY, 'prescription')).toContain(completed('p'));
    expect(branch(PATIENT_EVIDENCE_QUERY, 'investigation')).toContain(completed('l'));
    for (const kind of ['note', 'prescription', 'investigation']) {
      expect(branch(PATIENT_EVIDENCE_QUERY, kind)).toContain("'_encounterStatus',e.status");
    }
  });

  it('reads confirmed diagnoses without notes (A1)', () => {
    const d = branch(PATIENT_EVIDENCE_QUERY, 'diagnosis');
    expect(d).toContain("where d.verification_status='confirmed'");
    expect(d).not.toContain('d.notes');
  });

  it('reads current prescriptions without instructions (A3), and current non-sensitive requests without reason or priority (A2)', () => {
    const p = branch(PATIENT_EVIDENCE_QUERY, 'prescription');
    expect(p).toContain("where p.status in ('active','on_hold','completed')");
    expect(p).not.toContain('instructions');
    const l = branch(PATIENT_EVIDENCE_QUERY, 'investigation');
    expect(l).toContain("where l.status in ('active','on_hold','completed')");
    expect(l).toContain(`coalesce(l.test_display,'') !~* '${SENSITIVE_TEST_SQL_PATTERN}'`);
    expect(l).not.toMatch(/clinical_information|priority/);
  });

  it('reads vitals as an explicit list of measures (A9)', () => {
    const v = branch(PATIENT_EVIDENCE_QUERY, 'vital');
    // The whole row is read only for the status filter (EHR-C8b), never for fields.
    expect(v.replace("where coalesce(to_jsonb(v)->>'status','recorded')='recorded'", '')).not.toContain('to_jsonb(v)');
    expect(v).toContain("jsonb_build_object('recorded_at',v.recorded_at,'height_cm',v.height_cm");
    expect(v).toContain("'source',v.source)||coalesce(c.replacement_values,'{}'::jsonb)");
  });

  it('keeps the OCR origin clause and selects the patient id of every row', () => {
    expect(PATIENT_EVIDENCE_QUERY).toContain("r.revision_no=1 and r.change_reason='OCR import from human-validated source evidence'");
    expect(PATIENT_EVIDENCE_QUERY).toContain('origin_hint,patient_id from sources');
    expect(PATIENT_EVIDENCE_QUERY).toContain('where patient_id=$1 and (kind,id::text)>($2::text,$3::text)');
    expect(PATIENT_EVIDENCE_QUERY).not.toContain('$4');
  });

  it('reads only documents classified phi, from the patient\'s own extraction tables (A5)', () => {
    const q = attachmentTextQuery('patient');
    expect(q).toContain("where d.patient_id=$1 and d.status='available' and d.classification='phi'");
    expect(q).toContain('ehr.patient_document_extractions');
    expect(q).not.toContain('ehr.staff_');
  });
});

describe('Review fixes: test requests coded in LOINC (S4)', () => {
  it('leaves out a request with a listed LOINC code, with the same list and hash as lab-api, and keeps the staff query', () => {
    const l = branch(PATIENT_EVIDENCE_QUERY, 'investigation');
    expect(l).toContain(`and not (btrim(coalesce(l.test_code_system,'')) ~* '${LOINC_SYSTEM_SQL_PATTERN}' and btrim(coalesce(l.test_code,'')) in (${SENSITIVE_LOINC_SQL_LIST}))`);
    expect(SENSITIVE_LOINC_SQL_LIST).toBe(SENSITIVE_LOINC_CODES.map(code => `'${code}'`).join(','));
    // patient-results.query.spec.ts in lab-api pins the same hash.
    expect(sha(SENSITIVE_LOINC_SQL_LIST)).toBe('a775ca2c7186606ab7a30fded571d975c4ac9d3c060a92a1953c9d3aa53c677d');
    // LOINC by name, URL or OID; patient-results.query.spec.ts in lab-api pins the same hash.
    expect(sha(LOINC_SYSTEM_SQL_PATTERN)).toBe('c2d253608793eec2a8437e3b718d2498e40feab386ad6e7163338b33bcf9f9ef');
    expect(STAFF_EVIDENCE_QUERY).not.toContain('loinc');
  });
});

describe('the imported paper records encounter (0113)', () => {
  it('the patient query shows it only once it holds a signed note, named as such', () => {
    expect(PATIENT_EVIDENCE_QUERY).toContain("from ehr.encounters e where e.status='completed' and (not e.imported_paper_records "
      + 'or ehr.imported_paper_records_signed(e.id,e.patient_id,e.facility_id))');
    expect(PATIENT_EVIDENCE_QUERY).toContain("case when e.imported_paper_records then 'Imported paper records (Migrate)'");
  });
  it('the staff query is unchanged by it', () => {
    expect(STAFF_EVIDENCE_QUERY).not.toContain('imported_paper_records');
  });
});

describe('EHR-C8b: readings entered in error leave the record evidence (0142)', () => {
  it.each([['staff', STAFF_EVIDENCE_QUERY], ['patient', PATIENT_EVIDENCE_QUERY]])('%s: only recorded readings', (_label, query) => {
    expect(branch(query, 'vital')).toContain("where coalesce(to_jsonb(v)->>'status','recorded')='recorded'");
  });

  it('staff fields never carry the status columns', () => {
    expect(branch(STAFF_EVIDENCE_QUERY, 'vital')).toContain("'current_correction_no','status','status_changed_at'])");
  });
});

// The clinical owner's decision of 7 Dec 2026 (#258, 7496653943), the same in the policy: a request with no code (0166's name-only
// path, both codes null) is kept out of the patient's reads, marked or not; a mark releases a result, a request never (8 Dec).
describe("The clinical owner's decision of 7 Dec 2026: a request with no code is kept out, marked or not (S4)", () => {
  it('leaves out a request whose test code is null, in the patient query only', () => {
    const l = branch(PATIENT_EVIDENCE_QUERY, 'investigation');
    expect(l).toContain(`in (${SENSITIVE_LOINC_SQL_LIST})) and l.test_code is not null\n`);
    expect(branch(STAFF_EVIDENCE_QUERY, 'investigation')).not.toContain('is not null');
    // Every other kind is read as before.
    for (const kind of ['note', 'encounter', 'diagnosis', 'prescription', 'vital', 'import', 'import_version', 'health_profile'])
      expect([kind, branch(PATIENT_EVIDENCE_QUERY, kind).includes('test_code is not null')]).toEqual([kind, false]);
  });
});
