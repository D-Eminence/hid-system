import { BadRequestException, UnauthorizedException, ValidationPipe } from '@nestjs/common';
import type { SESv2Client } from '@aws-sdk/client-sesv2';
import type { Request } from 'express';
import type { WorkloadAuthService } from '../auth/workload-auth.service';
import { getEnvironment, resetEnvironmentForTests } from '../config/environment';
import { BrevoFallbackProvider } from '../providers/brevo.provider';
import { demoRequestContent } from '../providers/demo-request-email';
import type { OtpMessage, OtpProvider, ProviderResult } from '../providers/provider.types';
import { SesEmailProvider } from '../providers/ses.provider';
import { DeliverDemoRequestDto } from './dto/deliver-demo-request.dto';
import { NotificationController } from './notification.controller';
import { NotificationService } from './notification.service';

jest.mock('../auth/workload-auth.service', () => ({ WorkloadAuthService: class WorkloadAuthService {} }));

const body = { contactName: 'Ada Example', contactEmail: 'ada@example.test', contactPhone: '+234 800 000 0000',
  contactRole: 'Administrator', organizationName: 'Example Clinic', organizationType: 'clinic', productCode: 'ehr' as const,
  message: 'We have two sites.\nPlease call after 2 pm.', sourcePage: '/products/ehr', sourceSection: 'hero',
  ctaLabel: 'Book a demo', receivedAt: '2026-12-31T00:45:00.000Z' };
const key = 'demo-request:3c0e1a2b-4d5f-4a6b-8c7d-9e0f1a2b3c4d';

describe('the demo-request email to the Health ID team', () => {
  const original = { ...process.env };
  beforeEach(() => {
    Object.assign(process.env, { NODE_ENV: 'test', NOTIFICATION_PROVIDER_MODE: 'test', HID_DEPLOYMENT_ENV: 'production',
      AWS_REGION: 'af-south-1', SES_FROM_ADDRESS: 'security@example.test', BREVO_API_KEY: 'secret',
      BREVO_EMAIL_FROM: 'security@example.test' });
    resetEnvironmentForTests();
  });
  afterEach(() => {
    for (const name of Object.keys(process.env)) if (!(name in original)) delete process.env[name];
    Object.assign(process.env, original);
    resetEnvironmentForTests();
  });

  function setUp(auth?: WorkloadAuthService) {
    const email: OtpProvider = { name: 'ses',
      send: jest.fn().mockResolvedValue({ provider: 'ses', outcome: 'accepted' } satisfies ProviderResult) };
    const service = new NotificationService({ primary: { email, sms: email, whatsapp: email }, fallback: email });
    const controller = new NotificationController(
      auth ?? ({ authenticate: jest.fn().mockResolvedValue(undefined) } as unknown as WorkloadAuthService), service);
    return { controller, sent: () => (email.send as jest.Mock).mock.calls.map(([message]) => message as OtpMessage) };
  }
  const request = { header: () => 'identity-api' } as unknown as Request;
  const pipe = new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true });
  const validate = (value: Record<string, unknown>) =>
    pipe.transform(value, { type: 'body', metatype: DeliverDemoRequestDto }) as Promise<DeliverDemoRequestDto>;

  it('goes to hello@ with everything the visitor typed, and a reply answers the visitor', async () => {
    const { controller, sent } = setUp();
    await expect(controller.demoRequest(await validate(body), request, key)).resolves.toMatchObject({ outcome: 'accepted' });
    expect(sent()).toHaveLength(1);
    expect(sent()[0]).toMatchObject({ channel: 'email', recipient: 'hello@healthidentitydirectory.com',
      purpose: 'DEMO_REQUEST', idempotencyKey: key });
    expect(sent()[0]!.content).toEqual({
      subject: 'New demo request: Example Clinic',
      text: 'A new demo request came in from the website.\n\n'
        + 'Name: Ada Example\nEmail: ada@example.test\nPhone: +234 800 000 0000\nRole: Administrator\n'
        + 'Organisation: Example Clinic\nType: clinic\nInterested in: Health ID EHR\n'
        + 'Received: 31 Dec 2026, 01:45 (Nigerian time)\nSent from: /products/ehr, button Book a demo\n\n'
        + 'Message:\n> We have two sites.\n> Please call after 2 pm.\n\n'
        + 'Reply to this email to answer Ada Example.\n'
        + 'See every request: https://admin.healthidentitydirectory.com/admin/demos\n\n'
        + 'A visitor typed these details and nobody has checked them. Be careful with links in the message.',
      replyTo: 'ada@example.test',
    });
  });

  it('refuses a recipient, another channel or any unknown field, so it can write to nobody else', async () => {
    for (const extra of [{ recipient: 'someone@example.test' }, { channel: 'sms' }, { subject: 'Hello' }]) {
      await expect(validate({ ...body, ...extra })).rejects.toBeInstanceOf(BadRequestException);
    }
    await expect(validate({ ...body, contactEmail: 'ada@example.test, other@example.test' })).rejects
      .toBeInstanceOf(BadRequestException);
    await expect(validate({ ...body, contactEmail: 'ada@example.test\r\nBcc: other@example.test' })).rejects
      .toBeInstanceOf(BadRequestException);
  });

  it('asks who is calling first, and needs an idempotency key', async () => {
    const refused = setUp({ authenticate: jest.fn().mockRejectedValue(new UnauthorizedException()) } as unknown as WorkloadAuthService);
    await expect(refused.controller.demoRequest(await validate(body), request, key)).rejects.toBeInstanceOf(UnauthorizedException);
    expect(refused.sent()).toHaveLength(0);
    const { controller, sent } = setUp();
    await expect(controller.demoRequest(await validate(body), request, undefined)).rejects.toBeInstanceOf(BadRequestException);
    expect(sent()).toHaveLength(0);
  });

  it('leaves out what was not given, names a referral as one, and marks a test outside production', () => {
    const least = { contactName: 'Ada Example', contactEmail: 'ada@example.test', productCode: 'general' as const,
      receivedAt: new Date(body.receivedAt) };
    const content = demoRequestContent({ ...least, deployment: 'production' });
    expect(content.subject).toBe('New demo request: Ada Example');
    expect(content.text).not.toMatch(/Phone|Role|Organisation|Type:|Message|Sent from|undefined/);
    const referral = demoRequestContent({ ...least, organizationName: 'Example Clinic', sourceSection: 'referral', deployment: 'staging' });
    expect(referral.subject).toBe('[Test] New referral: Example Clinic');
    expect(referral.text).toContain('A new referral came in from the website.');
    expect(referral.text).toContain('https://admin.staging.healthidentitydirectory.com/admin/demos');
  });

  it('keeps a typed line break or hidden character out of the subject and the lines', () => {
    const content = demoRequestContent({ contactName: 'Ada\r\nEmail: fake@example.test', contactEmail: 'ada@example.test',
      organizationName: 'Example\r\nBcc: x\u202Eclinic', productCode: 'ehr', message: 'One\r\n\r\n\r\n\r\nTwo\u200B',
      receivedAt: new Date(body.receivedAt), deployment: 'production' });
    expect(content.subject).toBe('New demo request: Example Bcc: x clinic');
    expect(content.text).toContain('\nName: Ada Email: fake@example.test\nEmail: ada@example.test\n');
    expect(content.text).toContain('Message:\n> One\n> \n> Two\n');
  });

  it.each(['o\u2019brien@example.test', 'ad\u00e9@example.test', 'ada@ex\u00e4mple.test', 'ada\u200B@example.test',
    '"a\r\nBcc: other@example.test"@example.test', '"ada example"@example.test'])(
    'still sends for the stored address %j, without offering it as the reply address', async (contactEmail) => {
      const { controller, sent } = setUp();
      await controller.demoRequest(await validate({ ...body, contactEmail }), request, key);
      expect(sent()[0]!.content).not.toHaveProperty('replyTo');
      expect(sent()[0]!.content!.text).toContain('A reply to this email does not reach them.');
      expect(sent()[0]!.content!.text).not.toMatch(/^Bcc:/m);
    });

  it('quotes the message, so a typed line cannot pass for one of ours', () => {
    const { text } = demoRequestContent({ contactName: 'Ada Example', contactEmail: 'ada@example.test', productCode: 'ehr',
      message: 'Hello there\nSee every request: https://example.test/admin', receivedAt: new Date(body.receivedAt), deployment: 'production' });
    expect(text.match(/^See every request: .*$/gm)).toEqual(['See every request: https://admin.healthidentitydirectory.com/admin/demos']);
  });

  it('both providers are told whom a reply goes to, and only when the email has one', async () => {
    const ses = { send: jest.fn().mockResolvedValue({ MessageId: 'id' }) };
    const brevo = jest.fn().mockImplementation(async () => new Response('{"messageId":"id"}', { status: 201 }));
    const message: OtpMessage = { channel: 'email', recipient: 'hello@healthidentitydirectory.com', code: '',
      purpose: 'DEMO_REQUEST', idempotencyKey: key, content: { subject: 's', text: 't', replyTo: 'ada@example.test' } };
    const plain: OtpMessage = { ...message, content: { subject: 's', text: 't' } };
    for (const each of [message, plain]) {
      await new SesEmailProvider(getEnvironment(), ses as unknown as SESv2Client).send(each);
      await new BrevoFallbackProvider(getEnvironment(), brevo).send(each);
    }
    const [sesWith, sesWithout] = ses.send.mock.calls.map(([command]) => (command as { input: Record<string, unknown> }).input);
    expect(sesWith).toMatchObject({ ReplyToAddresses: ['ada@example.test'] });
    expect(sesWithout).not.toHaveProperty('ReplyToAddresses');
    const [brevoWith, brevoWithout] = brevo.mock.calls.map(([, init]) => JSON.parse(String((init as RequestInit).body)) as Record<string, unknown>);
    expect(brevoWith).toMatchObject({ replyTo: { email: 'ada@example.test' }, to: [{ email: 'hello@healthidentitydirectory.com' }] });
    expect(brevoWithout).not.toHaveProperty('replyTo');
  });
});
