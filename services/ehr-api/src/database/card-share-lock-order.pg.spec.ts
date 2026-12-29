import { createHash, randomUUID } from 'node:crypto';
import { Client } from 'pg';

// The card-link commands (0186) take their locks in one order, the login, the
// patient, the address, the links by id, then a link's view and codes, so two
// of them at the same moment, or one and the deletion of the patient's login
// (which holds the login, then ends its links), wait and never end in a
// deadlock (40P01). And what the open of a card counts and writes stays exact
// with eight connections at once. Connections against PostgreSQL with every migration applied and the runtime
// roles bootstrapped: set HID_CARD_SHARE_TEST_DATABASE_URL as for
// card-share-transaction.pg.spec.ts; skipped otherwise. The fixture is
// committed, so use a throwaway database only; synthetic values.
const url = process.env.HID_CARD_SHARE_TEST_DATABASE_URL;
const sha256 = (value: string) => createHash('sha256').update(value).digest('hex');
const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const letters = (length: number) => Array.from({ length },
  () => ALPHABET[Math.floor(Math.random() * ALPHABET.length)]).join('');

(url ? describe : describe.skip)('Card-link commands at the same moment on PostgreSQL (0186)', () => {
  const clients: Client[] = [];
  let admin: Client;
  let holder: Client;
  let first: Client;
  let second: Client;

  async function connect(role?: string): Promise<Client> {
    const client = new Client({ connectionString: url, ...(role ? { options: `-c role=${role}` } : {}) });
    await client.connect();
    clients.push(client);
    return client;
  }
  beforeAll(async () => {
    admin = await connect();
    holder = await connect();
    first = await connect('hid_identity_api_runtime');
    second = await connect('hid_identity_api_runtime');
  });
  afterAll(async () => { await Promise.all(clients.map((client) => client.end())); });

  type Owner = Awaited<ReturnType<typeof patient>>;
  type Shared = Awaited<ReturnType<typeof link>>;
  async function patient() {
    const ids = { account: randomUUID(), patient: randomUUID(), session: randomUUID() };
    const subject = `patient:${ids.account}`;
    await admin.query(`insert into auth.accounts (id, subject, email, display_name, status, email_verified_at, source_system)
      values ($1, $2, $3, 'Pg Cardlock', 'active', clock_timestamp(), 'hid')`,
    [ids.account, subject, `e8-lock-${ids.account.slice(0, 8)}@example.invalid`]);
    await admin.query(`insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, status,
        notifications_enabled, source_system) values ($1, $2, $3, 'Pg', 'Cardlock', 'Pg Cardlock', 'active', true, 'hid')`,
    [ids.patient, ids.account, `HID-${letters(8)}`]);
    await admin.query(`insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti,
        account_token_version, authentication_method, issued_at, expires_at, absolute_expires_at, session_kind, patient_id)
      values ($1, $2, $1, $3, gen_random_uuid(), 1, 'password', clock_timestamp(), clock_timestamp() + interval '1 hour',
        clock_timestamp() + interval '2 hours', 'patient', $4)`, [ids.session, ids.account, sha256(ids.session), ids.patient]);
    return { ...ids, subject };
  }
  // A link with a live view; id prefix 0 sorts before every other link, prefix f after.
  async function link(patientId: string, address: string,
    options: { prefix?: '0' | 'f'; expired?: boolean; wrongTries?: number } = {}) {
    const share = `${options.prefix ?? '7'}${randomUUID().slice(1)}`;
    const ids = { share, code: randomUUID(), view: randomUUID() };
    const age = options.expired ? '25 hours' : '1 minute';
    await admin.query(`insert into identity.card_shares (id, patient_id, reference, scope, duration_preset, consent_version,
        recipient_ciphertext, recipient_key_version, recipient_hmac, recipient_hint, token_hmac, created_at, expires_at,
        delivery_outcome, idempotency_key, request_hmac, wrong_tries)
      select $1, $2, $3, 'card', '24h', 'card-share-v1', decode(repeat('ab', 40), 'hex'), 'test-v1', $4,
        'k•••@example.com', $5, made.at, made.at + interval '24 hours', 'sent', $6, $5, $8
        from (select now() - $7::interval as at) made`,
    [share, patientId, `${letters(4)}-${letters(4)}`, sha256(address), sha256(`token:${share}`), `e8-lock-idem-${share}`, age,
      options.wrongTries ?? 0]);
    await admin.query(`insert into identity.card_share_codes (id, share_id, verifier_hmac, key_version, requester_sha256,
        created_at, expires_at, delivery_outcome, consumed_at)
      values ($1, $2, $3, 'test-v1', $3, now(), now() + interval '10 minutes', 'sent', now())`,
    [ids.code, share, sha256(`code:${share}`)]);
    await admin.query(`insert into identity.card_share_views (id, share_id, code_id, secret_sha256, created_at, expires_at)
      values ($1, $2, $3, $4, now(), now() + interval '30 minutes')`, [ids.view, share, ids.code, sha256(`secret:${share}`)]);
    // And a code asked for since, not typed yet.
    await admin.query(`insert into identity.card_share_codes (id, share_id, verifier_hmac, key_version, requester_sha256,
        created_at, expires_at, delivery_outcome)
      values (gen_random_uuid(), $1, $2, 'test-v1', $2, now(), now() + interval '10 minutes', 'sent')`,
    [share, sha256(`next:${share}`)]);
    return { ...ids, secret: sha256(`secret:${share}`) };
  }
  // One command in its own transaction: its first row, or the SQLSTATE that ended it.
  async function command(client: Client, subject: string, sql: string, values: unknown[]): Promise<unknown> {
    await client.query('begin');
    try {
      await client.query(`select set_config('app.actor_subject', $1, true), set_config('app.correlation_id', $2, true)`,
        [subject, `e8-lock-${randomUUID()}`]);
      const answer = await client.query(sql, values);
      await client.query('commit');
      return answer.rows[0]?.outcome;
    } catch (error) {
      await client.query('rollback');
      return (error as { code?: string }).code;
    }
  }
  async function waits(client: Client): Promise<void> {
    for (let tries = 0; tries < 300; tries += 1) {
      const row = await admin.query('select wait_event_type from pg_stat_activity where pid = $1',
        [(client as unknown as { processID: number }).processID]);
      if (row.rows[0]?.wait_event_type === 'Lock') return;
      await new Promise((resolve) => { setTimeout(resolve, 10); });
    }
    throw new Error('The command did not wait');
  }
  const holding = (share: string) => holder.query('begin')
    .then(() => holder.query('select 1 from identity.card_shares where id = $1 for update', [share]));

  const END = 'select outcome from identity.end_my_card_share($1, $2, $3)';
  const CHECK = 'select outcome from identity.card_share_view($1, $2)';
  const STOP = 'select identity.stop_card_share_emails($1, $2) as outcome';
  const VERIFY = `select outcome from identity.verify_card_share_code($1, $2, $3, gen_random_uuid(), $4, null)`;
  const DELIVERED = `select identity.record_my_card_share_delivery($1, $2, $3, 'accepted', 'ses', null) is null as outcome`;
  const mailbox = (address: string) => sha256(address).slice(0, 32);
  const CREATE = `select outcome from identity.create_my_card_share($1, $2, $3, $4, 'k•••@example.com',
    decode(repeat('ab', 40), 'hex'), 'test-v1', $5, 'card', '24h', 'card-share-v1', $6, $5)`;

  it('the patient ends a link while its page checks the same view', async () => {
    const owner = await patient();
    const shared = await link(owner.patient, `end-${owner.patient}`);
    await holding(shared.share);
    const ended = command(first, owner.subject, END, [owner.subject, owner.session, shared.share]);
    await waits(first);
    const checked = command(second, 'system:auth', CHECK, [shared.view, shared.secret]);
    await waits(second);
    await holder.query('commit');
    expect([await ended, await checked]).toEqual(['ended', 'ended']);
  });

  it('the receiver stops the emails while a patient sends to the same address again', async () => {
    const [one, two] = [await patient(), await patient()];
    const address = `stop-${one.patient}`;
    const held = await link(two.patient, address, { prefix: '0' });
    const expired = await link(one.patient, address, { prefix: 'f', expired: true });
    await holding(held.share);
    const stopped = command(first, 'system:auth', STOP, [held.share, mailbox(address)]);
    await waits(first);
    const share = randomUUID();
    const created = command(second, one.subject, CREATE, [one.subject, one.session, share, sha256(address),
      sha256(`token:${share}`), `e8-lock-idem-${share}`]);
    await waits(second);
    await holder.query('commit');
    expect([await stopped, await created]).toEqual(['blocked', 'created']);
    const rows = await admin.query(`select id, ended_reason from identity.card_shares where id = any($1)`,
      [[held.share, expired.share, share]]);
    expect(Object.fromEntries(rows.rows.map((row) => [row.id, row.ended_reason]))).toEqual({
      [held.share]: 'address_blocked', [expired.share]: 'address_blocked', [share]: 'not_sent' });
  });

  // As 0096 deletes a login: its row FOR UPDATE, then the status, whose trigger ends its links.
  it.each([
    ['the receiver stops the emails', 'blocked', (owner: Owner, shared: Shared) => command(first, 'system:auth', STOP,
      [shared.share, mailbox(`gone-${owner.patient}`)])],
    ['the receiver\'s 15th wrong code locks the link and tells the patient', 'ended', (_owner: Owner, shared: Shared) =>
      command(first, 'system:auth', VERIFY, [sha256(`token:${shared.share}`), sha256('wrong'), sha256(`next:${shared.share}`),
        sha256(`view:${shared.share}`)])],
    ['the receiver\'s right code opens the card and tells the patient', 'ended', (_owner: Owner, shared: Shared) =>
      command(first, 'system:auth', VERIFY, [sha256(`token:${shared.share}`), sha256(`next:${shared.share}`),
        sha256(`next:${shared.share}`), sha256(`view:${shared.share}`)])],
    ['the patient ends the link', 'already_ended', (owner: Owner, shared: Shared) => command(first, owner.subject, END,
      [owner.subject, owner.session, shared.share])],
    ['the link\'s email is recorded as sent', true, (owner: Owner, shared: Shared) => command(first, owner.subject, DELIVERED,
      [owner.subject, owner.session, shared.share])],
  ] as const)('a login is deleted while %s', async (_what, outcome, act) => {
    const owner = await patient();
    const shared = await link(owner.patient, `gone-${owner.patient}`, { wrongTries: 14 });
    await holder.query('begin');
    await holder.query('select 1 from auth.accounts where id = $1 for update', [owner.account]);
    const answered = act(owner, shared);
    await waits(first);
    const deleted = await holder.query(`update auth.accounts set status = 'deleted' where id = $1`, [owner.account])
      .then(() => holder.query('commit')).then(() => 'deleted', async (error: { code?: string }) => {
        await holder.query('rollback');
        return error.code;
      });
    expect([deleted, await answered]).toEqual(['deleted', outcome]);
    const rows = await admin.query(`select ended_reason, recipient_hmac is null and recipient_hint is null as erased
      from identity.card_shares where id = $1`, [shared.share]);
    expect(rows.rows).toEqual([{ ended_reason: 'account_deleted', erased: true }]);
  });

  const crowd: Client[] = [];
  // Eight connections of the receiver's service, each with several commands one after the other, all started together.
  async function together<T>(work: (client: Client, index: number) => Promise<T>): Promise<T[]> {
    while (crowd.length < 8) crowd.push(await connect('hid_identity_api_runtime'));
    return Promise.all(crowd.map(work));
  }
  const verify = (client: Client, shared: Shared, code = 'wrong') => command(client, 'system:auth', VERIFY,
    [sha256(`token:${shared.share}`), sha256(code), sha256(`next:${shared.share}`), sha256(`view:${randomUUID()}`)]);
  const refusals = async (shared: Shared) => (await admin.query(`select details->>'reason' as reason,
      (details->>'wrongTries')::int as tries from audit.events
    where action = 'identity.card-share.open.refused' and resource_id = $1 order by sequence_id`, [shared.share])).rows;

  it('answers without a live code from eight connections at once write one row, and one more an hour later', async () => {
    const owner = await patient();
    const shared = await link(owner.patient, `hour-${owner.patient}`);
    await admin.query(`update identity.card_share_codes set invalidated_at = now(), invalidated_reason = 'resend'
      where share_id = $1 and consumed_at is null`, [shared.share]);
    const round = async () => new Set((await together(async (client) => {
      const answers: unknown[] = [];
      for (let n = 0; n < 5; n += 1) answers.push(await verify(client, shared));
      return answers;
    })).flat());
    expect([...await round()]).toEqual(['code_expired']);
    expect(await refusals(shared)).toEqual([{ reason: 'no_live_code', tries: null }]);
    // An hour since that row: the first of the next eight writes the second one.
    await admin.query('begin');
    await admin.query('set local session_replication_role = replica');
    await admin.query(`update identity.card_shares set no_code_logged_at = no_code_logged_at - interval '1 hour' where id = $1`,
      [shared.share]);
    await admin.query('commit');
    expect([...await round()]).toEqual(['code_expired']);
    expect(await refusals(shared)).toHaveLength(2);
    const row = await admin.query('select wrong_tries, lock_count from identity.card_shares where id = $1', [shared.share]);
    expect(row.rows).toEqual([{ wrong_tries: 0, lock_count: 0 }]);
  });

  it('two answers that waited for the same link write one row, though both began before it', async () => {
    const owner = await patient();
    const shared = await link(owner.patient, `wait-${owner.patient}`);
    await admin.query(`update identity.card_share_codes set invalidated_at = now(), invalidated_reason = 'resend'
      where share_id = $1 and consumed_at is null`, [shared.share]);
    await holding(shared.share);
    const answers = [verify(first, shared), verify(second, shared)];
    await waits(first);
    await waits(second);
    await holder.query('commit');
    expect(await Promise.all(answers)).toEqual(['code_expired', 'code_expired']);
    expect(await refusals(shared)).toHaveLength(1);
  });

  it('forty wrong codes at once use the code\'s five tries, no more and no fewer', async () => {
    const owner = await patient();
    const shared = await link(owner.patient, `tries-${owner.patient}`);
    const answers = (await together(async (client) => {
      const mine: unknown[] = [];
      for (let n = 0; n < 5; n += 1) mine.push(await verify(client, shared));
      return mine;
    })).flat();
    expect(answers.filter((answer) => answer === 'wrong')).toHaveLength(4);
    expect(answers.filter((answer) => answer === 'code_expired')).toHaveLength(36);
    const rows = await admin.query(`select share.wrong_tries, code.failed_attempts, code.invalidated_reason
      from identity.card_shares share join identity.card_share_codes code on code.share_id = share.id and code.consumed_at is null
      where share.id = $1`, [shared.share]);
    expect(rows.rows).toEqual([{ wrong_tries: 5, failed_attempts: 5, invalidated_reason: 'attempts_exhausted' }]);
    expect(await refusals(shared)).toEqual([...[1, 2, 3, 4, 5].map((tries) => ({ reason: 'wrong_code', tries })),
      { reason: 'no_live_code', tries: null }]);
  });

  it('every command of two patients\' links to one address at once: none ends in a deadlock', async () => {
    const [one, two] = [await patient(), await patient()];
    const address = `all-${one.patient}`;
    const links = [{ owner: one, shared: await link(one.patient, address) },
      { owner: two, shared: await link(two.patient, address) }, { owner: two, shared: await link(two.patient, `${address}-2`) }];
    const ISSUE = `select outcome from identity.issue_card_share_code($1, gen_random_uuid(), $2, 'test-v1', $2, null)`;
    const answers = (await together(async (client, index) => {
      const mine: unknown[] = [];
      for (let n = 0; n < 40; n += 1) {
        const { owner, shared } = links[(n + index) % 3]!;
        const token = sha256(`token:${shared.share}`);
        switch ((n + index * 3) % 8) {
          case 0: case 1: case 2: mine.push(await verify(client, shared)); break;
          case 3: mine.push(await command(client, 'system:auth', ISSUE, [token, sha256('new')])); break;
          case 4: mine.push(await command(client, 'system:auth', CHECK, [shared.view, shared.secret])); break;
          case 5: mine.push(await command(client, 'system:auth',
            `select 'swept' as outcome from identity.close_expired_card_shares(50)`, [])); break;
          case 6: mine.push(await command(client, owner.subject, DELIVERED, [owner.subject, owner.session, shared.share])); break;
          default: {
            const share = randomUUID();
            mine.push(await command(client, owner.subject, CREATE, [owner.subject, owner.session, share, sha256(address),
              sha256(`token:${share}`), `e8-lock-idem-${share}`]));
          }
        }
        if (n === 30 && index === 0) mine.push(await command(client, 'system:auth', STOP, [links[0]!.shared.share, mailbox(address)]));
        if (n === 35 && index === 1) mine.push(await command(client, two.subject, END, [two.subject, two.session, links[2]!.shared.share]));
      }
      return mine;
    })).flat().map(String);
    // Refusals of the limits (P0001, 55000) are answers; a deadlock, a timeout or a broken rule is not.
    expect(answers.filter((answer) => /^(40|55P|57|23|22|XX|42)/.test(answer))).toEqual([]);
    expect(answers).toEqual(expect.arrayContaining(['code_expired', 'swept', 'blocked']));
    for (const { shared } of links) {
      expect((await refusals(shared)).filter((row) => row.reason !== 'wrong_code').length).toBeLessThanOrEqual(1);
    }
  });

  it('the sweep leaves a view another command holds to the next one, without waiting', async () => {
    const owner = await patient();
    const [held, free] = [await link(owner.patient, `sweep-1-${owner.patient}`), await link(owner.patient, `sweep-2-${owner.patient}`)];
    await admin.query('begin');
    await admin.query('set local session_replication_role = replica');
    await admin.query(`update identity.card_share_views set created_at = created_at - interval '31 minutes',
      expires_at = expires_at - interval '31 minutes' where id = any($1)`, [[held.view, free.view]]);
    await admin.query('commit');
    await holder.query('begin');
    await holder.query('select 1 from identity.card_share_views where id = $1 for update', [held.view]);
    await first.query(`set lock_timeout = '2s'`);
    try {
      expect(await command(first, 'system:auth', `select 'swept' as outcome from identity.close_expired_card_shares(500)`, []))
        .toBe('swept');
    } finally {
      await first.query('reset lock_timeout');
      await holder.query('commit');
    }
    const rows = await admin.query('select id, ended_reason from identity.card_share_views where id = any($1)',
      [[held.view, free.view]]);
    expect(Object.fromEntries(rows.rows.map((row) => [row.id, row.ended_reason]))).toEqual({
      [held.view]: null, [free.view]: 'expired' });
  });
});
