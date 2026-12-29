import 'reflect-metadata';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { ResultDiscussionsService } from './result-discussions.service';

/*
 * What the patient's Activity says about release 6's lab actions (0179, 0180) is decided in the database, by
 * identity.patient_self_access_log, which 0186 replaces. It reads the rows this service writes, so the action, the actor and
 * the `replayed` detail must be the ones 0186 names: a renamed action would leave the patient's list without a word.
 * Synthetic identifiers only.
 */
const migration = readFileSync(join(__dirname, '../../../ehr-api/database/migrations/0186_card_links.sql'), 'utf8');
const log = migration.slice(migration.indexOf('create or replace function identity.patient_self_access_log('),
  migration.indexOf('comment on function identity.patient_self_access_log('));
const PATIENT = '5a000000-0000-4000-8000-000000000001';
const RESULT = '5b000000-0000-4000-8000-000000000001';

/** The regular expression of one kind, as the database puts it together from its pieces. */
function actionsOf(kind: 'viewed' | 'changed'): RegExp {
  const before = log.slice(0, log.indexOf(`then '${kind}'`));
  const pieces = before.slice(before.lastIndexOf('when raw.action ~ (')).match(/'[^']*'/g) ?? [];
  return new RegExp(pieces.map((piece) => piece.slice(1, -1)).join(''));
}

type Written = { action: string; actorType: string; outcome: string; sourceSystem: string; details: Record<string, unknown> };

async function written(run: (service: ResultDiscussionsService, request: never) => Promise<unknown>, rows: unknown[]) {
  const client = { query: jest.fn(async (sql: string) => ({ rows: /discussion\(/.test(sql) ? rows : [] })) };
  const audit = { recordWithClient: jest.fn(async (_client: unknown, _event: unknown) => undefined), record: jest.fn(async () => undefined),
    recordRequestedPatient: jest.fn(async () => undefined) };
  const service = new ResultDiscussionsService({
    withTransaction: async (_context: unknown, work: (c: unknown) => Promise<unknown>) => work(client) } as never, audit as never);
  const headers: Record<string, string> = { 'x-purpose-of-use': 'direct-care', cookie: 'synthetic-session' };
  await run(service, { correlationId: 'synthetic-activity-marks', facilityId: 'facility-a', method: 'POST',
    actor: { kind: 'staff', id: 'staff-a', subject: 'staff:synthetic-a', accountId: 'account-a', sessionId: 'session-a', roles: ['doctor'],
      permissions: ['lab.result.discuss', 'lab.result.released.read'], facilityIds: ['facility-a'], facilities: [],
      facility: { id: 'facility-a', membershipId: 'membership-a', organizationId: 'org-a' }, authenticationMethod: 'local' },
    header: (name: string) => headers[name.toLowerCase()] } as never);
  expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
  return audit.recordWithClient.mock.calls[0]![1] as Written;
}

const answer = (state: string, replayed: boolean) => ({ event_id: 'e1', event_no: 1, state, occurred_at: '2026-11-04T09:00:00Z',
  finished_visit: true, replayed, record_patient_id: PATIENT });

describe('The patient\'s Activity and the marks "discussed with the patient" (0180, 0186)', () => {
  it.each([
    ['record', 'result_discussed', 'discussed', (service: ResultDiscussionsService, request: never) =>
      service.record(request, PATIENT, RESULT, { resultVersion: 2 }, 'synthetic-activity-key-0001')],
    ['withdraw', 'result_discussion_withdrawn', 'withdrawn', (service: ResultDiscussionsService, request: never) =>
      service.withdraw(request, PATIENT, RESULT, { resultVersion: 2, reasonCode: 'not_yet_discussed',
        reason: 'Synthetic withdrawal reason' }, 'synthetic-activity-key-0002')],
  ] as const)('shows the row this service writes for %s as %s, and a repeat of the same request not again', async (command, kind, state, run) => {
    for (const replayed of [false, true]) {
      const event = await written(run, [answer(state, replayed)]);
      expect(event).toMatchObject({ action: `lab.result.discussion.${command}`, actorType: 'staff', outcome: 'success',
        sourceSystem: 'lab-api', details: { replayed } });
      expect(typeof event.details.replayed).toBe('boolean');
    }
    expect(log).toContain(`when raw.actor_type = 'staff' and raw.action = 'lab.result.discussion.${command}'
          and raw.discussion_replayed = 'false' then '${kind}'`);
    expect(log).toContain(`when event.action in ('lab.result.discussion.record', 'lab.result.discussion.withdraw')
             then event.details ->> 'replayed' end as discussion_replayed`);
    // Not also under another word.
    expect(actionsOf('viewed').test(`lab.result.discussion.${command}`)).toBe(false);
    expect(actionsOf('changed').test(`lab.result.discussion.${command}`)).toBe(false);
  });

  it('counts the clinician\'s list of marks as "viewed"', async () => {
    const event = await written((service, request) => service.list(request, PATIENT, {}), []);
    expect(event).toMatchObject({ action: 'lab.result.discussion.list', actorType: 'staff', outcome: 'success' });
    expect(actionsOf('viewed').test(event.action)).toBe(true);
    expect(actionsOf('changed').test(event.action)).toBe(false);
  });

  it('counts a check in a one-person lab (0179) as "changed", as any other check, and knows no other code for it', () => {
    // One command writes both rows, a check (with selfCheck in its details) and a release (lab-executions.service.spec.ts runs it).
    const service = readFileSync(join(__dirname, 'lab-executions.service.ts'), 'utf8');
    expect(service).toContain("key:string,operation:'verify'|'release',selfCheck:boolean)");
    expect(service).toContain('this.auditEvent(context,execution,`lab.result.${operation}`,');
    for (const action of ['lab.result.verify', 'lab.result.release']) {
      expect([action, actionsOf('changed').test(action), actionsOf('viewed').test(action)]).toEqual([action, true, false]);
    }
    // The switch itself is a facility's setting: its rows name no patient, so no patient's Activity has them.
    expect(log).not.toContain('one-person');
  });
});
