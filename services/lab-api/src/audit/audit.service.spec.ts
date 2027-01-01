import { AuditService } from './audit.service';

describe('a row of the audit trail', () => {
  it('is saved whatever its texts hold, with the sign for an unreadable character', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [], rowCount: 1 });
    await new AuditService({ query } as never).record({ correlationId: 'audit-row-0001', actorType: 'staff', actorSubject: 'staff:fictional',
      facilityId: '123e4567-e89b-42d3-a456-426614176003', action: 'lab.work-items.list', outcome: 'success', purposeOfUse: 'a\0b',
      details: { asked: 'c\0d', half: '\ud83d' } });
    const values = query.mock.calls[0]![1] as unknown[];
    expect(values).toContain('a\ufffdb');
    expect(values).toContain('{"asked":"c\ufffdd","half":"\ufffd"}');
  });
});
