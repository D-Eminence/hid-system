import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import type { PoolClient } from 'pg';
import {
  QA_ACCOUNT_IDS_SQL, QA_APPLICATIONS_SQL, QA_AUDIT_SQL, QA_FACILITY_IDS_SQL,
  qaAccountIds, qaApplicationIds, qaAuditMembers, qaFacilityIds,
} from './sealed-qa-flags';

/**
 * QA item 16: the reads behind support's qa flag. Each statement is held word for word to the database suite that
 * runs it as Identity's runtime role (qa-health-id-answers-migration.integration.sql), so the suite keeps testing
 * what the code sends. Fictional ids only.
 */
const SUITE = join(__dirname, '../../../ehr-api/test/database/qa-health-id-answers-migration.integration.sql');
const words = (text: string) => text.replace(/\s+/g, ' ').trim();
/** The body of the suite's pg_temp function `name`, which runs one of Identity's statements. */
function suiteStatement(name: string): string {
  const suite = readFileSync(SUITE, 'utf8');
  return new RegExp(`create function pg_temp\\.${name}\\([\\s\\S]*?as \\$\\$([\\s\\S]*?)\\$\\$`).exec(suite)?.[1]
    ?? `pg_temp.${name} is missing`;
}

const client = (rows: unknown[]) => ({ query: jest.fn().mockResolvedValue({ rows }) }) as unknown as PoolClient & {
  query: jest.Mock;
};

describe('QA item 16: the sealed QA tenant reads', () => {
  it.each([
    ['qa_facility_ids_sql', QA_FACILITY_IDS_SQL],
    ['qa_account_ids_sql', QA_ACCOUNT_IDS_SQL],
    ['qa_audit_sql', QA_AUDIT_SQL],
    ['qa_applications_sql', QA_APPLICATIONS_SQL],
  ] as const)('runs, in the database suite, %s word for word', (name, statement) => {
    expect(words(suiteStatement(name))).toBe(words(statement));
  });

  it('reads only the QA seal (0123) and 0218\'s QA marker, never a demo helper', () => {
    for (const statement of [QA_FACILITY_IDS_SQL, QA_ACCOUNT_IDS_SQL, QA_AUDIT_SQL, QA_APPLICATIONS_SQL]) {
      expect(statement).toMatch(/identity\.sealed_qa_(ids|application)\(/);
      expect(statement).not.toMatch(/sealed_demo/);
    }
  });

  it('answers the QA facility and account ids as sets of text, empty for no row, null or anything else', async () => {
    const qa = 'c0a00002-0000-4000-8000-000000000001';
    await expect(qaFacilityIds(client([{ ids: [qa] }]))).resolves.toEqual(new Set([qa]));
    await expect(qaAccountIds(client([{ ids: [qa, 7] }]))).resolves.toEqual(new Set([qa]));
    for (const rows of [[], [{ ids: null }], [{ ids: 'c0a0' }], [{}]]) {
      await expect(qaFacilityIds(client(rows))).resolves.toEqual(new Set());
      await expect(qaAccountIds(client(rows))).resolves.toEqual(new Set());
    }
    const read = client([{ ids: [] }]);
    await qaFacilityIds(read);
    expect(read.query).toHaveBeenCalledWith(QA_FACILITY_IDS_SQL);
  });

  it('answers the audit page\'s QA facilities and subjects, empty when the read gives nothing', async () => {
    await expect(qaAuditMembers(client([{ facilities: ['f'], subjects: ['synthetic:qa'] }])))
      .resolves.toEqual({ facilities: new Set(['f']), subjects: new Set(['synthetic:qa']) });
    await expect(qaAuditMembers(client([]))).resolves.toEqual({ facilities: new Set(), subjects: new Set() });
  });

  it('asks which listed applications are QA with the listed ids, and answers those it names', async () => {
    const read = client([{ id: 'c0a00007-0000-4000-8000-000000000012' }]);
    await expect(qaApplicationIds(read, ['c0a00007-0000-4000-8000-000000000012', 'c4600000-0000-4000-8000-000000000002']))
      .resolves.toEqual(new Set(['c0a00007-0000-4000-8000-000000000012']));
    expect(read.query).toHaveBeenCalledWith(QA_APPLICATIONS_SQL,
      [['c0a00007-0000-4000-8000-000000000012', 'c4600000-0000-4000-8000-000000000002']]);
  });
});
