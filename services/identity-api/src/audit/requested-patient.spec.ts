import { ServiceUnavailableException } from '@nestjs/common';
import { AuditService } from './audit.service';

/*
 * A row's patientId is often only the id that the request named. audit.events
 * refuses one that is no patient (23503 on events_patient_id_fkey), which
 * turned the request's own refusal into a 503 with no row. Fictional ids.
 */
const unknownPatient = '123e4567-e89b-42d3-a456-426614176001';
const knownPatient = '123e4567-e89b-42d3-a456-426614176002';
const facilityId = '123e4567-e89b-42d3-a456-426614176003';
const event = (patientId?: string) => ({ correlationId: 'requested-patient-0001', actorType: 'staff' as const,
  actorSubject: 'staff:fictional', facilityId, patientId, action: 'identity.authorization.check', resourceId: patientId,
  outcome: 'denied' as const, details: { scope: 'read_records' } });

function harness(failure?: object) {
  const rows: { patientId: unknown; resourceId: unknown; details: unknown }[] = [];
  const query = jest.fn(async (_sql: string, values: readonly unknown[]) => {
    if (failure && (values[7] === unknownPatient || !('constraint' in failure))) throw Object.assign(new Error('driver text'), failure);
    rows.push({ patientId: values[7], resourceId: values[10],
      details: JSON.parse(String(values.find((value) => typeof value === 'string' && value.startsWith('{')))) });
    return { rows: [], rowCount: 1 };
  });
  return { rows, query, service: new AuditService({ query } as never) };
}
const noPatient = { code: '23503', constraint: 'events_patient_id_fkey' };

describe('AuditService.record: a patient id that is no patient', () => {
  it('keeps the row, with no patient and the id that was asked for in its details', async () => {
    const { service, rows, query } = harness(noPatient);
    await expect(service.record(event(unknownPatient))).resolves.toBeUndefined();
    expect(query).toHaveBeenCalledTimes(2);
    expect(rows).toEqual([{ patientId: null, resourceId: unknownPatient,
      details: { scope: 'read_records', requestedPatientId: unknownPatient } }]);
  });

  it('writes a patient\'s row, and one that names none, once and as before', async () => {
    const { service, rows } = harness(noPatient);
    await service.record(event(knownPatient));
    await service.record(event());
    expect(rows).toEqual([{ patientId: knownPatient, resourceId: knownPatient, details: { scope: 'read_records' } },
      { patientId: null, resourceId: null, details: { scope: 'read_records' } }]);
  });

  it.each([{ code: '23503', constraint: 'events_facility_id_fkey' }, { code: '23514' }, { code: '08006' }, {}])(
    'refuses the request when the row fails for another reason %j, without a second try', async (failure) => {
      const { service, query, rows } = harness(failure);
      await expect(service.record(event(unknownPatient))).rejects.toBeInstanceOf(ServiceUnavailableException);
      expect(query).toHaveBeenCalledTimes(1);
      expect(rows).toEqual([]);
    });

  it('is saved whatever its texts hold, with the sign for an unreadable character', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [], rowCount: 1 });
    await new AuditService({ query } as never).record({ ...event(), purposeOfUse: 'a\0b', reason: 'why\0',
      details: { asked: 'c\0d', half: '\ud83d' } });
    const values = query.mock.calls[0]![1] as unknown[];
    expect(values).toContain('a\ufffdb');
    expect(values).toContain('why\ufffd');
    expect(values).toContain('{"asked":"c\ufffdd","half":"\ufffd"}');
  });

  it('refuses the request when the second row fails too', async () => {
    const query = jest.fn().mockRejectedValue(Object.assign(new Error('driver text'), noPatient));
    await expect(new AuditService({ query } as never).record(event(unknownPatient))).rejects.toBeInstanceOf(ServiceUnavailableException);
    expect(query).toHaveBeenCalledTimes(2);
  });
});
