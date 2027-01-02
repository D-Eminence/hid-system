import { OutreachApiClient, OutreachApiProblem, type OutreachRegistrationSensitiveTests,
  type OutreachSensitiveFollowUpList } from '@hid/api-client';
import type { RegistrationSensitiveTests } from '../outreach/registration-sensitive-tests';
import type { SensitiveFollowUpList } from '../outreach/sensitive-follow-ups.service';

const context = { correlationId: 'client-contract-1234',
  facilityId: '123e4567-e89b-42d3-a456-426614174001', purposeOfUse: 'direct-care' as const,
  csrfToken: 'opaque-csrf-token' };
const input = { localCommandId: '123e4567-e89b-42d3-a456-426614174002',
  temporaryPatientId: 'tmp_123e4567-e89b-42d3-a456-426614174003',
  fullName: 'Ada Person', sex: 'unknown' as const, ageYears: 30 };

describe('OutreachApiClient transport contract', () => {
  const originalFetch = global.fetch;
  afterEach(() => { global.fetch = originalFetch; });

  it('retries one transient idempotent command with the same context and key', async () => {
    const result = { id: '123e4567-e89b-42d3-a456-426614174004', ...input,
      facilityId: context.facilityId, status: 'identity_resolution_pending', phone: null,
      operationalNotes: null, resolvedPatientId: null, resolutionKind: null,
      rowVersion: 1, createdAt: '2026-08-10T10:00:00.000Z', updatedAt: '2026-08-10T10:00:00.000Z' };
    const fetchMock = jest.fn()
      .mockResolvedValueOnce(new Response(JSON.stringify({ detail: 'temporarily unavailable' }),
        { status: 503, headers: { 'content-type': 'application/problem+json' } }))
      .mockResolvedValueOnce(new Response(JSON.stringify(result),
        { status: 201, headers: { 'content-type': 'application/json' } }));
    global.fetch = fetchMock;
    const client = new OutreachApiClient({ baseUrl: 'https://outreach.test' });
    await expect(client.createRegistrationCase(input, context, 'outreach-client-key-1234'))
      .resolves.toMatchObject({ id: result.id, temporaryPatientId: input.temporaryPatientId });
    expect(fetchMock).toHaveBeenCalledTimes(2);
    for (const call of fetchMock.mock.calls) {
      expect((call[1] as RequestInit).headers).toMatchObject({
        'idempotency-key': 'outreach-client-key-1234',
        'x-facility-id': context.facilityId, 'x-purpose-of-use': 'direct-care',
        'x-csrf-token': 'opaque-csrf-token',
      });
    }
  });

  it('corrects an age with PATCH, once more after a transient error, and names the saved age of a refusal', async () => {
    const id = '123e4567-e89b-42d3-a456-426614174004';
    const problem = { 'content-type': 'application/problem+json' };
    const fetchMock = jest.fn()
      .mockResolvedValueOnce(new Response(JSON.stringify({ detail: 'temporarily unavailable' }), { status: 503, headers: problem }))
      .mockResolvedValueOnce(new Response(JSON.stringify({ code: 'OUTREACH_AGE_CHANGED', details: { ageYears: 36 } }),
        { status: 409, headers: problem }));
    global.fetch = fetchMock;
    const client = new OutreachApiClient({ baseUrl: 'https://outreach.test' });
    const error = await client.correctRegistrationAge(id, { ageYears: 63, expectedAgeYears: 20 }, context, 'outreach-client-age-1234')
      .catch((caught: unknown) => caught);
    expect(error).toBeInstanceOf(OutreachApiProblem);
    expect(error).toMatchObject({ status: 409, code: 'OUTREACH_AGE_CHANGED', details: { ageYears: 36 } });
    expect(fetchMock).toHaveBeenCalledTimes(2);
    for (const [url, init] of fetchMock.mock.calls as [string | URL, RequestInit][]) {
      expect(String(url)).toBe(`https://outreach.test/api/v1/outreach/registration-cases/${id}/age`);
      expect(init).toMatchObject({ method: 'PATCH', body: JSON.stringify({ ageYears: 63, expectedAgeYears: 20 }),
        headers: { 'idempotency-key': 'outreach-client-age-1234' } });
    }
  });

  it('does not retry a version conflict', async () => {
    const payload = { code: 'VERSION_CONFLICT', detail: 'Reload before reconciling' };
    const fetchMock = jest.fn().mockResolvedValue(new Response(JSON.stringify(payload),
      { status: 412, headers: { 'content-type': 'application/problem+json' } }));
    global.fetch = fetchMock;
    const client = new OutreachApiClient({ baseUrl: 'https://outreach.test' });
    await expect(client.linkExistingPatient('123e4567-e89b-42d3-a456-426614174004', {
      canonicalPatientId: '123e4567-e89b-42d3-a456-426614174005', expectedVersion: 1,
      reason: 'Exact existing Identity match was reviewed',
    }, context, 'outreach-link-key-1234')).rejects.toMatchObject<Partial<OutreachApiProblem>>({
      status: 412, code: 'VERSION_CONFLICT', retryable: false,
    });
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it('saves a screening with PUT, the key and If-Match, and reads it (0118)', async () => {
    const caseId = '123e4567-e89b-42d3-a456-426614174004';
    const fetchMock = jest.fn().mockImplementation(async () => new Response(JSON.stringify({ screening: null }),
      { status: 200, headers: { 'content-type': 'application/json' } }));
    global.fetch = fetchMock;
    const client = new OutreachApiClient({ baseUrl: 'https://outreach.test' });
    await client.saveRegistrationScreening(caseId, { pulseBpm: 72 }, 2, context, 'outreach-screen-key-1234');
    await client.saveRegistrationScreening(caseId, { pulseBpm: 72 }, undefined, context, 'outreach-screen-key-5678');
    await expect(client.getRegistrationScreening(caseId, context)).resolves.toEqual({ screening: null });
    const [first, second, read] = fetchMock.mock.calls as [[string, RequestInit], [string, RequestInit], [string, RequestInit]];
    expect(first[0]).toBe(`https://outreach.test/api/v1/outreach/registration-cases/${caseId}/screening`);
    expect(first[1].method).toBe('PUT');
    expect(first[1].headers).toMatchObject({ 'idempotency-key': 'outreach-screen-key-1234', 'if-match': '"2"' });
    expect(second[1].headers).not.toHaveProperty('if-match');
    expect(read[1].method).toBe('GET');
  });

  it('sends the 0170 checks as given and reads the offers (0170)', async () => {
    const caseId = '123e4567-e89b-42d3-a456-426614174004';
    const offers = { fields: ['respiratoryRate', 'spo2Percent'], sensitiveTests: [] };
    const fetchMock = jest.fn().mockImplementation(async () => new Response(JSON.stringify({ screening: null, offers }),
      { status: 200, headers: { 'content-type': 'application/json' } }));
    global.fetch = fetchMock;
    const client = new OutreachApiClient({ baseUrl: 'https://outreach.test' });
    await client.saveRegistrationScreening(caseId, { respiratoryRate: 18, spo2Percent: null, glucoseMeterLimit: 'below',
      glucoseTiming: 'fasting' }, undefined, context, 'outreach-screen-key-9012');
    expect(JSON.parse(String((fetchMock.mock.calls[0] as [string, RequestInit])[1].body))).toEqual({
      respiratoryRate: 18, spo2Percent: null, glucoseMeterLimit: 'below', glucoseTiming: 'fasting' });
    await expect(client.getRegistrationScreening(caseId, context)).resolves.toEqual({ screening: null, offers });
  });

  it('reads and saves sensitive test results with the key and If-Match (0171)', async () => {
    const caseId = '123e4567-e89b-42d3-a456-426614174004';
    const fetchMock = jest.fn().mockImplementation(async () => new Response(JSON.stringify({ sensitiveTests: null,
      offers: { sensitiveTests: ['hiv'] } }), { status: 200, headers: { 'content-type': 'application/json' } }));
    global.fetch = fetchMock;
    const client = new OutreachApiClient({ baseUrl: 'https://outreach.test' });
    const tests = [{ test: 'hiv' as const, result: 'non_reactive' as const, consented: true, consentMethod: 'self' as const,
      consentNoticeVersion: 'sensitive-notice-2026-12-17', hivPretestCounselled: true, testerName: 'Counsellor Bisi',
      counsellorName: 'Counsellor Bisi', testerTrained: true }];
    await client.saveRegistrationSensitiveTests(caseId, tests, 3, context, 'outreach-sensitive-key-1234');
    await client.saveRegistrationSensitiveTests(caseId, tests, undefined, context, 'outreach-sensitive-key-5678');
    await expect(client.getRegistrationSensitiveTests(caseId, context))
      .resolves.toEqual({ sensitiveTests: null, offers: { sensitiveTests: ['hiv'] } });
    const [first, second, read] = fetchMock.mock.calls as [[string, RequestInit], [string, RequestInit], [string, RequestInit]];
    expect(first[0]).toBe(`https://outreach.test/api/v1/outreach/registration-cases/${caseId}/sensitive-tests`);
    expect(first[1].method).toBe('PUT');
    expect(JSON.parse(String(first[1].body))).toEqual({ tests });
    expect(first[1].headers).toMatchObject({ 'idempotency-key': 'outreach-sensitive-key-1234', 'if-match': '"3"' });
    expect(second[1].headers).not.toHaveProperty('if-match');
    expect(read[0]).toBe(`https://outreach.test/api/v1/outreach/registration-cases/${caseId}/sensitive-tests`);
    expect(read[1].method).toBe('GET');
  });

  it('takes what the API answers of who recorded a result and of the unattended campaigns (0224)', async () => {
    const membership = '123e4567-e89b-42d3-a456-426614174003';
    const saved: RegistrationSensitiveTests = { caseId: '123e4567-e89b-42d3-a456-426614174004', version: 1, tests: [{
      test: 'genotype', result: 'AS', consented: false, consentMethod: null, guardianName: null, consentNoticeVersion: null,
      hivPretestCounselled: null, repeatedAfterInvalid: false, resultGivenInPerson: null, posttestCounselled: null,
      referredTo: null, testerName: null, counsellorName: null, testerTrained: false, followUpNeeded: false,
      followUpMissing: [], version: 1, recordedAt: '2026-12-17T09:00:00.000Z', recordedByMembershipId: membership,
      recordedByName: 'Ebun Former', updatedAt: '2026-12-17T09:00:00.000Z', updatedByMembershipId: membership,
      updatedByName: null }] };
    const list: SensitiveFollowUpList = { items: [], total: 0,
      unattendedCampaigns: [{ campaignId: '123e4567-e89b-42d3-a456-426614174006', name: 'Fictional Market Day' }] };
    // The API's own types must fit the client's (tsc), and its values arrive unchanged.
    const results: OutreachRegistrationSensitiveTests = saved;
    const answered: OutreachSensitiveFollowUpList = list;
    global.fetch = jest.fn().mockImplementation(async (url: string) => new Response(JSON.stringify(
      url.endsWith('/sensitive-follow-ups') ? answered : { sensitiveTests: results, offers: { sensitiveTests: [] } }),
    { status: 200, headers: { 'content-type': 'application/json' } }));
    const client = new OutreachApiClient({ baseUrl: 'https://outreach.test' });
    const { sensitiveTests } = await client.getRegistrationSensitiveTests(saved.caseId, context);
    expect(sensitiveTests?.tests.map((entry) => [entry.recordedByName, entry.updatedByMembershipId, entry.updatedByName]))
      .toEqual([['Ebun Former', membership, null]]);
    expect((await client.listSensitiveFollowUps({}, context)).unattendedCampaigns?.map((campaign) => campaign.name))
      .toEqual(['Fictional Market Day']);
  });

  it('reads the "Follow-up needed" list, with a campaign, a page size and a cursor when given', async () => {
    const campaignId = '123e4567-e89b-42d3-a456-426614174006';
    const list = { items: [{ caseId: '123e4567-e89b-42d3-a456-426614174004', fullName: 'Fictional Person', ageYears: 30,
      phone: null, campaignId, waitingSince: '2026-12-17T09:00:00.000Z', missing: ['posttestCounselled', 'referredTo'] }],
    total: 3, nextCursor: 'MTc5NzQ5ODAwMDAwMDAwMQ' };
    const fetchMock = jest.fn().mockImplementation(async () => new Response(JSON.stringify(list),
      { status: 200, headers: { 'content-type': 'application/json' } }));
    global.fetch = fetchMock;
    const client = new OutreachApiClient({ baseUrl: 'https://outreach.test' });
    await expect(client.listSensitiveFollowUps({}, context)).resolves.toEqual(list);
    await client.listSensitiveFollowUps({ campaignId, limit: 20, before: list.nextCursor }, context);
    const [first, second] = fetchMock.mock.calls as [[string, RequestInit], [string, RequestInit]];
    expect(first[0]).toBe('https://outreach.test/api/v1/outreach/sensitive-follow-ups');
    expect(first[1].method).toBe('GET');
    expect(first[1].headers).toMatchObject({ 'x-facility-id': context.facilityId, 'x-purpose-of-use': 'direct-care' });
    expect(first[1].headers).not.toHaveProperty('idempotency-key');
    expect(second[0]).toBe('https://outreach.test/api/v1/outreach/sensitive-follow-ups'
      + `?campaignId=${campaignId}&limit=20&before=MTc5NzQ5ODAwMDAwMDAwMQ`);
  });

  it('answers a 404 for the list from an API that does not serve it yet', async () => {
    global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify({ code: 'NOT_FOUND', status: 404 }),
      { status: 404, headers: { 'content-type': 'application/problem+json' } }));
    const client = new OutreachApiClient({ baseUrl: 'https://outreach.test' });
    await expect(client.listSensitiveFollowUps({}, context))
      .rejects.toMatchObject<Partial<OutreachApiProblem>>({ status: 404, code: 'NOT_FOUND', retryable: false });
  });

  it('reads an incomplete sensitive test refusal\'s test and field, and sends a result with nothing else (0171)',
    async () => {
      const payload = { code: 'OUTREACH_SENSITIVE_TEST_INCOMPLETE', status: 422,
        detail: 'Pre-test counselling is recorded with the HIV test only.',
        details: { test: 'genotype', field: 'hivPretestCounselled' } };
      global.fetch = jest.fn().mockResolvedValue(new Response(JSON.stringify(payload),
        { status: 422, headers: { 'content-type': 'application/problem+json' } }));
      const client = new OutreachApiClient({ baseUrl: 'https://outreach.test' });
      // Only the test and its result are required (the owner's decisions of 17 December 2026).
      await expect(client.saveRegistrationSensitiveTests('123e4567-e89b-42d3-a456-426614174004', [{ test: 'genotype',
        result: 'AS', hivPretestCounselled: true }], undefined, context, 'outreach-sensitive-key-9012'))
        .rejects.toMatchObject<Partial<OutreachApiProblem>>({ status: 422,
          code: 'OUTREACH_SENSITIVE_TEST_INCOMPLETE', details: { test: 'genotype', field: 'hivPretestCounselled' } });
      expect(JSON.parse(String((global.fetch as jest.Mock).mock.calls[0][1].body)))
        .toEqual({ tests: [{ test: 'genotype', result: 'AS', hivPretestCounselled: true }] });
    });
});
