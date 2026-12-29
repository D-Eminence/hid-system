import { createServer, type IncomingMessage, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { GetObjectCommand } from '@aws-sdk/client-s3';
import { OperationsAwsClients } from './operations-aws';
import { CARD_DEADLINE_MS } from './system-health.service';

/**
 * The AWS clients' own timeout, against a local endpoint that accepts each request and never answers (a hung AWS
 * call). Each attempt stops at 3 seconds with a TimeoutError, and the call (two attempts) gives up well inside the
 * card's 10-second deadline, so the card's own abort is the backstop, not the bound. Fictional account and keys only;
 * nothing leaves this machine.
 */
describe('OperationsAwsClients timeouts', () => {
  const saved = { ...process.env };
  let server: Server;
  const requests: string[] = [];

  beforeAll(async () => {
    server = createServer((request: IncomingMessage) => { requests.push(`${request.method} ${request.url}`); });
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const { port } = server.address() as AddressInfo;
    Object.assign(process.env, { AWS_ENDPOINT_URL: `http://127.0.0.1:${port}`, AWS_REGION: 'eu-west-1',
      AWS_ACCESS_KEY_ID: 'fictional-access-key-id', AWS_SECRET_ACCESS_KEY: 'fictional-secret-key-for-a-local-endpoint',
      AWS_EC2_METADATA_DISABLED: 'true' });
    for (const name of ['AWS_PROFILE', 'AWS_SESSION_TOKEN', 'AWS_ENDPOINT_URL_S3', 'AWS_ENDPOINT_URL_STS']) delete process.env[name];
  });

  afterAll(async () => {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
  });

  beforeEach(() => { requests.length = 0; });

  async function settle(call: Promise<unknown>) {
    const started = Date.now();
    const outcome = await Promise.race([
      call.then(() => ({ name: 'answered' }), (error: { name?: string }) => ({ name: String(error?.name) })),
      new Promise<{ name: string }>((resolve) => setTimeout(() => resolve({ name: 'still waiting' }), CARD_DEADLINE_MS - 500)),
    ]);
    return { ...outcome, elapsed: Date.now() - started };
  }

  it('stops a hung S3 read at 3 seconds an attempt, twice, inside the card deadline', async () => {
    const outcome = await settle(new OperationsAwsClients().s3.send(new GetObjectCommand({ Bucket: 'fictional-reports',
      Key: 'reports/latest.json', ExpectedBucketOwner: '123456789012' })));
    expect(outcome.name).toBe('TimeoutError');
    expect(outcome.elapsed).toBeGreaterThanOrEqual(2 * 3000 - 100);
    expect(outcome.elapsed).toBeLessThan(CARD_DEADLINE_MS - 500);
    expect(requests).toHaveLength(2);
    expect(requests[0]).toMatch(/^GET .*reports\/latest\.json/);
  }, 20_000);

  it('stops a hung STS GetCallerIdentity the same way', async () => {
    const outcome = await settle(new OperationsAwsClients().account());
    expect(outcome.name).toBe('TimeoutError');
    expect(outcome.elapsed).toBeGreaterThanOrEqual(2 * 3000 - 100);
    expect(outcome.elapsed).toBeLessThan(CARD_DEADLINE_MS - 500);
    expect(requests).toHaveLength(2);
    expect(requests.every((line) => line.startsWith('POST '))).toBe(true);
  }, 20_000);
});
