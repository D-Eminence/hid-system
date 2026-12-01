import type { PoolClient } from 'pg';
import { LAB_IMPORT_OBSERVATIONS_QUERY, LAB_PATIENT_IMPORTS_QUERY } from '../lab/lab-imports.service';
import { PATIENT_SELF_LAB_QUERY, STAFF_LAB_QUERY } from '../lab/patient-results.service';
import { LAB_WORK_ITEM_PROGRESS_QUERY } from '../lab/work-item-progress.service';
import { CHART_RECORDS_SAVEPOINT, chartRecordIds, mergedReadDetails, ownRecordOnly,
  queryChartRecords } from './patient-record-ids';

/*
 * ID-8b (0208): the chart's reads in Lab take the chart's record ids
 * (identity.patient_record_ids) once per statement, with the chart patient
 * bound once; on a schema without 0208 each runs with the chart patient alone.
 */
const CHART_READS = { STAFF_LAB_QUERY, LAB_WORK_ITEM_PROGRESS_QUERY, LAB_PATIENT_IMPORTS_QUERY };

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
      // On a schema without 0208, the same statement with the chart patient alone.
      const own = ownRecordOnly(sql);
      expect(own).not.toContain('patient_record_ids');
      expect(own).toContain('(select array[$1::uuid])::uuid[]');
      expect(own.replace('(select array[$1::uuid])::uuid[]', chartRecordIds(1))).toBe(sql);
    });

  it('leaves the patient\'s own results (the portal, Q3) and the observations by the page\'s own patients alone', () => {
    expect(PATIENT_SELF_LAB_QUERY).not.toContain('patient_record_ids');
    expect(LAB_IMPORT_OBSERVATIONS_QUERY).not.toContain('patient_record_ids');
    expect(ownRecordOnly(PATIENT_SELF_LAB_QUERY)).toBe(PATIENT_SELF_LAB_QUERY);
  });

  it('writes the call for one positive parameter number only', () => {
    expect(chartRecordIds(3)).toBe('(select identity.patient_record_ids($3::uuid))::uuid[]');
    expect(() => chartRecordIds(0)).toThrow('A query parameter number is required');
    expect(() => chartRecordIds(1.5)).toThrow('A query parameter number is required');
    expect(ownRecordOnly(`a=any(${chartRecordIds(2)}) and b=any(${chartRecordIds(12)})`))
      .toBe('a=any((select array[$2::uuid])::uuid[]) and b=any((select array[$12::uuid])::uuid[])');
  });
});

describe('queryChartRecords: in a savepoint, with the chart patient alone on a schema without 0208', () => {
  const sql = `select id from lab.results where patient_id=any(${chartRecordIds(1)}) and facility_id=$2`;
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
