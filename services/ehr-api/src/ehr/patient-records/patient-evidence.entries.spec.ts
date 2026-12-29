import type { PoolClient } from 'pg';
import { PATIENT_ENTRY_EVIDENCE_QUERY, PATIENT_EVIDENCE_QUERY, STAFF_ENTRY_EVIDENCE_QUERY, STAFF_EVIDENCE_QUERY } from './patient-evidence.query';
import { PatientEvidenceService } from './patient-evidence.service';
import { StaffEvidenceService } from './staff-evidence.service';
import { STAFF_SOURCE_PERMISSIONS, type StaffChatScope } from './staff-chat-scope.service';

// The records patients add (0185) in both chats' evidence: read once a read, in one statement, after the pages of
// the other kinds, within the same 2,000 rows a read takes in all. Fictional records only.
jest.mock('../patient-entries/patient-entries.flag', () => ({ patientEntriesEnabled: () => true }));

const patientId = '11111111-1111-4111-8111-111111111111';
type Row = ReturnType<typeof row>;
const row = (kind: string, n: number) => ({ kind, id: `22222222-2222-4222-8222-${String(n).padStart(12, '0')}`, version: '1',
  title: `Synthetic ${kind} ${n}`, recorded_at: new Date('2026-10-01T00:00:00Z'), effective_at: null, provenance: 'Synthetic provenance',
  quality: kind === 'diagnosis' ? 'confirmed' : 'recorded', origin_hint: null, patient_id: patientId,
  fields: kind === 'patient_entry' ? { type: 'visit', place: null, date: '2026-10-01', notes: null }
    : kind === 'prescription' ? { medication: `Synthetic medicine ${n}`, status: 'active', _encounterStatus: 'completed' }
      : kind === 'vital' ? { pulse_bpm: 70 } : { condition: `Synthetic condition ${n}`, verificationStatus: 'confirmed' } });
const rows = (kind: string, count: number) => Array.from({ length: count }, (_, i) => row(kind, i + 1));
const order = (a: Row, b: Row) => a.kind < b.kind ? -1 : a.kind > b.kind ? 1 : a.id < b.id ? -1 : 1;

/** A client that answers each statement as the database does: 201 rows after the cursor, or as many added records as asked for. */
function database(all: Row[]) {
  const sorted = [...all].sort(order), calls: { sql: string; values: unknown[] }[] = [];
  const query = jest.fn(async (sql: string, values: unknown[] = []) => {
    calls.push({ sql, values });
    if (sql === PATIENT_EVIDENCE_QUERY || sql === STAFF_EVIDENCE_QUERY) {
      const [, kind, id, allowed] = values as [string, string, string, string[] | undefined];
      return { rows: sorted.filter(r => r.kind !== 'patient_entry' && (!allowed || allowed.includes(r.kind))
        && (r.kind > kind || (r.kind === kind && r.id > id))).slice(0, 201) };
    }
    if (sql === PATIENT_ENTRY_EVIDENCE_QUERY || sql === STAFF_ENTRY_EVIDENCE_QUERY) {
      return { rows: sorted.filter(r => r.kind === 'patient_entry').slice(0, values[1] as number) };
    }
    return { rows: [] };
  });
  return { client: { query } as unknown as PoolClient, calls };
}
const none = { read: async () => ({ records: [], pending: 0, complete: true }) };
const lab = { patientReleasedResults: async () => ({ records: [], nextCursor: null }), staffReleasedResults: async () => ({ records: [], nextCursor: null }) };
const identity = { patientProfile: async () => ({ patientId, version: 1 }), staffPatientProfile: async () => ({ patientId, version: 1 }) };
const request = { correlationId: 'synthetic-added-records' } as never;

const audiences = {
  patient: (all: Row[]) => {
    const { client, calls } = database(all), audit = { recordWithClient: jest.fn() };
    const service = new PatientEvidenceService({ withPatientTransaction: async (_a: unknown, _c: string, work: (c: PoolClient) => Promise<unknown>) => work(client) } as never,
      { authorizeSelf: async () => ({ patientId, subject: 'subject-a', accountId: 'account-a' }) } as never, lab as never, audit as never, none as never, identity as never);
    return { calls, audit, snapshot: () => service.snapshot(request), pages: PATIENT_EVIDENCE_QUERY, entries: PATIENT_ENTRY_EVIDENCE_QUERY };
  },
  staff: (all: Row[]) => {
    const { client, calls } = database(all), audit = { recordWithClient: jest.fn() };
    const scope = { patientId, permissions: Object.values(STAFF_SOURCE_PERMISSIONS).flat(), allows: () => true, authorize: async () => ({ patientId }),
      context: { actor: { accountId: 'account-b' }, membershipId: 'member-a', facilityId: 'facility-a' },
      transaction: async (_a: unknown, _c: string, work: (c: PoolClient) => Promise<unknown>) => work(client) } as unknown as StaffChatScope;
    const service = new StaffEvidenceService(none as never, lab as never, audit as never, identity as never);
    return { calls, audit, snapshot: () => service.bind(scope).snapshot(request), pages: STAFF_EVIDENCE_QUERY, entries: STAFF_ENTRY_EVIDENCE_QUERY };
  },
};
const count = (records: readonly { kind: string }[], kind: string) => records.filter(r => r.kind === kind).length;

describe.each(['patient', 'staff'] as const)('The %s chat reads the records patients add once a read', audience => {
  it('sends one statement for all of them, after the pages of the other kinds, whatever their number', async () => {
    const s = audiences[audience]([...rows('diagnosis', 450), ...rows('patient_entry', 1000)]);
    const { records, coverage } = await s.snapshot();
    expect(s.calls.filter(c => c.sql === s.pages || c.sql === s.entries).map(c => c.sql)).toEqual([s.pages, s.pages, s.pages, s.entries]);
    expect(s.calls.find(c => c.sql === s.entries)!.values.slice(0, 2)).toEqual([patientId, 2000 - 450 + 1]);
    expect([count(records, 'diagnosis'), count(records, 'patient_entry')]).toEqual([450, 1000]);
    expect(coverage.complete).toBe(true);
    expect(s.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ details: { recordCount: 1450, complete: true } }));
  });
  it('keeps the read\'s limit of 2,000 rows, and says so when some records are left out', async () => {
    const full = audiences[audience]([...rows('diagnosis', 450), ...rows('patient_entry', 1550)]);
    expect((await full.snapshot()).coverage.complete).toBe(true);
    const s = audiences[audience]([...rows('diagnosis', 450), ...rows('patient_entry', 1551)]);
    const { records, coverage } = await s.snapshot();
    expect([count(records, 'diagnosis'), count(records, 'patient_entry')]).toEqual([450, 1550]);
    expect(coverage.complete).toBe(false);
    expect(s.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ details: { recordCount: 2000, complete: false } }));
  });
  it('is truthful at the limit itself: other kinds that fill it leave no room, and more than that are not read further', async () => {
    const filled = await audiences[audience](rows('diagnosis', 2000)).snapshot();
    expect([count(filled.records, 'diagnosis'), filled.coverage.complete]).toEqual([2000, true]);
    const withOne = await audiences[audience]([...rows('diagnosis', 2000), ...rows('patient_entry', 1)]).snapshot();
    expect([count(withOne.records, 'patient_entry'), withOne.coverage.complete]).toEqual([0, false]);
    const over = audiences[audience]([...rows('diagnosis', 2001), ...rows('patient_entry', 5)]);
    const snapshot = await over.snapshot();
    expect([count(snapshot.records, 'diagnosis'), count(snapshot.records, 'patient_entry'), snapshot.coverage.complete]).toEqual([2000, 0, false]);
    expect(over.calls.some(c => c.sql === over.entries)).toBe(false);
  });
});

describe.each(['patient', 'staff'] as const)('The %s chat reads the records patients add last', audience => {
  it('still reads every prescription and vital of a patient with 2,500 added records', async () => {
    const s = audiences[audience]([...rows('patient_entry', 2500), ...rows('diagnosis', 30), ...rows('prescription', 120), ...rows('vital', 90)]);
    const { records, coverage } = await s.snapshot();
    expect(['diagnosis', 'prescription', 'vital', 'patient_entry'].map(kind => count(records, kind))).toEqual([30, 120, 90, 2000 - 240]);
    expect(records.filter(r => r.kind !== 'profile').map(r => r.kind).lastIndexOf('vital')).toBe(239);
    expect(records.findIndex(r => r.kind === 'patient_entry')).toBe(240);
    // Some of the added records did not fit, and the answer says that not everything was read.
    expect(coverage.complete).toBe(false);
  });
});
