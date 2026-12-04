import { readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import type { PoolClient } from 'pg';
import { PATIENT_IMPORTS_QUERY, WORK_LIST_QUERY } from '../pharmacy/pharmacy.service';
import { WORK_ITEM_PROGRESS_QUERY } from '../pharmacy/work-item-progress.service';
import { CHART_RECORDS_SAVEPOINT, chartRecordIds, mergedReadDetails, ownRecordOnly,
  queryChartRecords } from './patient-record-ids';

/*
 * ID-8b (0173): the chart's reads in Pharmacy take the chart's record ids
 * (identity.patient_record_ids) once per statement, with the chart patient
 * bound once; on a schema without 0173 each runs with the chart patient alone.
 */
const CHART_READS = { WORK_ITEM_PROGRESS_QUERY, PATIENT_IMPORTS_QUERY };

/**
 * ID-8b (catalogue): every query constant a Pharmacy module exports that reads
 * a pharmacy. relation is either a chart read through the helper (CHART_READS)
 * or listed here as not a chart read, with why. A new constant fails until
 * someone classifies it.
 */
const NOT_CHART_READS: Readonly<Record<string, string>> = {
  WORK_LIST_QUERY: 'the Pharmacy work list at the session facility, by facility, never one patient\'s chart',
  WORK_LIST_QUERY_0133: 'the same work list on a schema with 0133 (own withdrawn items), by facility',
  WORK_ITEM_SELECT: 'the work item select the work list and the by-id reads and commands build on (by item or facility)',
  CHANGES_AFTER_DISPENSING_QUERY: 'the changes after dispensing of the work items a work list page holds, by item',
  OWN_WORK_STEPS_QUERY: 'the own-facility steps of the work items a page holds (0133, ORD-4), by item',
  OWN_WORK_STATES_QUERY: 'the own-facility states of the work items a page holds (0133), by item',
  DISPENSING_REPLAY_QUERY: 'the dispensing an idempotency key recorded for one work item (a command\'s replay)',
  LATER_FILL_QUERY: 'whether one work item has a later fill (a reversal\'s check)',
  ACCEPTANCE_BY_KEY_QUERY: 'the acceptance an idempotency key recorded (a command\'s replay)',
  WORK_ITEM_REFILLS_QUERY: 'the refills of the work items a page holds (ORD-12), by item',
  OPEN_REFILLS_QUERY: 'the work list\'s open refills (ORD-12), never one patient\'s chart',
};

/** Every string constant exported by a Pharmacy module (not a spec, not main.ts), by name. */
function exportedQueries(): Map<string, string> {
  const root = join(__dirname, '..');
  const files = (dir: string): string[] => readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) return files(path);
    return path.endsWith('.ts') && !path.endsWith('.spec.ts') && !path.endsWith('main.ts') ? [path] : [];
  });
  const found = new Map<string, string>();
  for (const file of files(root)) {
    for (const [name, value] of Object.entries(require(file) as Record<string, unknown>)) {
      if (typeof value === 'string' && /\b(from|join)\s+pharmacy\.\w+/.test(value)) found.set(name, value);
    }
  }
  return found;
}

describe('ID-8b: every exported Pharmacy query is a chart read through the helper or listed as not a chart read', () => {
  const queries = exportedQueries();

  it('classifies each one', () => {
    const unclassified = [...queries].filter(([name, sql]) => !sql.includes('identity.patient_record_ids(')
      && !(name in NOT_CHART_READS)).map(([name]) => name);
    expect(unclassified).toEqual([]);
    for (const [name, sql] of Object.entries(CHART_READS)) expect(queries.get(name)).toBe(sql);
  });

  it('lists only real queries that do not take the helper', () => {
    for (const name of Object.keys(NOT_CHART_READS)) {
      expect(queries.has(name)).toBe(true);
      expect(queries.get(name)).not.toContain('patient_record_ids');
    }
  });
});

describe('ID-8b: the chart reads that take the chart\'s record ids', () => {
  it.each(Object.entries(CHART_READS))('%s calls identity.patient_record_ids once, as one scalar subquery on $1',
    (_name, sql) => {
      expect(sql.split('identity.patient_record_ids(')).toHaveLength(2);
      expect(sql).toContain(chartRecordIds(1));
      // The chart patient is bound once, in the call; no row is compared with it directly.
      expect(sql.match(/\$1\b/g)).toHaveLength(1);
      expect(sql).not.toMatch(/patient_id\s*=\s*\$1\b/);
      // Never once per row: the call is a scalar subquery (one InitPlan), cast so that any() reads an array.
      expect(sql).not.toMatch(/any\(identity\.patient_record_ids/);
      // On a schema without 0173, the same statement with the chart patient alone.
      const own = ownRecordOnly(sql);
      expect(own).not.toContain('patient_record_ids');
      expect(own).toContain('(select array[$1::uuid])::uuid[]');
      expect(own.replace('(select array[$1::uuid])::uuid[]', chartRecordIds(1))).toBe(sql);
    });

  it('leaves the pharmacy\'s own work list (no chart patient) alone', () => {
    expect(WORK_LIST_QUERY).not.toContain('patient_record_ids');
    expect(ownRecordOnly(WORK_LIST_QUERY)).toBe(WORK_LIST_QUERY);
  });

  it('writes the call for one positive parameter number only', () => {
    expect(chartRecordIds(3)).toBe('(select identity.patient_record_ids($3::uuid))::uuid[]');
    expect(() => chartRecordIds(0)).toThrow('A query parameter number is required');
    expect(() => chartRecordIds(1.5)).toThrow('A query parameter number is required');
    expect(ownRecordOnly(`a=any(${chartRecordIds(2)}) and b=any(${chartRecordIds(12)})`))
      .toBe('a=any((select array[$2::uuid])::uuid[]) and b=any((select array[$12::uuid])::uuid[])');
  });
});

describe('queryChartRecords: in a savepoint, with the chart patient alone on a schema without 0173', () => {
  const sql = `select id from pharmacy.work_items where patient_id=any(${chartRecordIds(1)}) and facility_id=$2`;
  const values = ['patient-chart', 'facility-a'];
  const client = (answer: (statement: string) => unknown) => {
    const query = jest.fn(async (statement: string, _values?: unknown[]) => answer(statement));
    return { query, client: { query } as unknown as PoolClient };
  };
  const code = (value: string) => Object.assign(new Error(`failure ${value}`), { code: value });

  it('runs the statement as written where the helper exists', async () => {
    const { query, client: c } = client((statement) => ({ rows: statement === sql ? [{ id: 'r1' }] : [] }));
    await expect(queryChartRecords(c, sql, values)).resolves.toMatchObject({ rows: [{ id: 'r1' }] });
    expect(query.mock.calls).toEqual([[`savepoint ${CHART_RECORDS_SAVEPOINT}`], [sql, values],
      [`release savepoint ${CHART_RECORDS_SAVEPOINT}`]]);
  });

  it('on 42883 rolls back to the savepoint and runs it with the chart patient alone', async () => {
    const { query, client: c } = client((statement) => {
      if (statement === sql) throw code('42883');
      return { rows: statement === ownRecordOnly(sql) ? [{ id: 'own' }] : [] };
    });
    await expect(queryChartRecords(c, sql, values)).resolves.toMatchObject({ rows: [{ id: 'own' }] });
    expect(query.mock.calls).toEqual([[`savepoint ${CHART_RECORDS_SAVEPOINT}`], [sql, values],
      [`rollback to savepoint ${CHART_RECORDS_SAVEPOINT}`], [ownRecordOnly(sql), values],
      [`release savepoint ${CHART_RECORDS_SAVEPOINT}`]]);
  });

  it.each(['42501', '40001', '40P01', '57014', '42P01'])('passes %s on, without a second statement', async (value) => {
    const failure = code(value);
    const { query, client: c } = client((statement) => {
      if (statement === sql) throw failure;
      return { rows: [] };
    });
    await expect(queryChartRecords(c, sql, values)).rejects.toBe(failure);
    expect(query.mock.calls.map(([statement]) => statement)).toEqual([`savepoint ${CHART_RECORDS_SAVEPOINT}`, sql]);
  });

  it('passes 42883 on for a statement with no helper call (nothing to fall back to), and a fallback\'s own failure',
    async () => {
      const plain = 'select missing_function($1)';
      const first = client((statement) => {
        if (statement === plain) throw code('42883');
        return { rows: [] };
      });
      await expect(queryChartRecords(first.client, plain, ['x'])).rejects.toMatchObject({ code: '42883' });
      expect(first.query).toHaveBeenCalledTimes(2);
      const again = code('42883');
      const second = client((statement) => {
        if (statement === sql) throw code('42883');
        if (statement === ownRecordOnly(sql)) throw again;
        return { rows: [] };
      });
      await expect(queryChartRecords(second.client, sql, values)).rejects.toBe(again);
    });
});

describe('mergedReadDetails: the audit details of a read that reached a linked record', () => {
  it('adds nothing when every row is the chart patient\'s own (letter case ignored), or there are none', () => {
    expect(mergedReadDetails([], 'aa')).toEqual({});
    expect(mergedReadDetails(['AA', 'aa', null, undefined], 'aa')).toEqual({});
  });

  it('adds viaMerge and the linked ids, once each, sorted', () => {
    expect(mergedReadDetails(['aa', 'cc', 'BB', 'cc'], 'aa')).toEqual({ viaMerge: true, sourcePatientIds: ['bb', 'cc'] });
  });
});
