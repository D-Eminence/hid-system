import { createHash, randomUUID } from 'node:crypto';
import { type BeforeApplicationShutdown, Injectable, Logger } from '@nestjs/common';
import type { QueryResultRow } from 'pg';
import { AuditService } from '../audit/audit.service';
import { NotificationOtpClient } from '../auth/notification-otp.client';
import { AFTER_RESPONSE_SHUTDOWN_GRACE_MS, AfterResponseTasks } from '../common/after-response-tasks';
import { DomainProblem } from '../common/problem';
import type { PlatformAdminContext, HidRequest } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import type { CreateDemoRequestDto, ListDemoRequestsDto, UpdateDemoRequestStatusDto } from './demo-request.dto';

interface DemoRequestRow extends QueryResultRow {
  id: string;
  contactName: string;
  contactEmail: string;
  contactPhone: string | null;
  contactRole: string | null;
  organizationName: string | null;
  organizationType: string | null;
  productCode: string;
  message: string | null;
  sourcePage: string | null;
  sourceSection: string | null;
  ctaLabel: string | null;
  status: string;
  version: string;
  createdAt: Date;
  updatedAt: Date;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
/** When a request was made as the list's cursor carries it: in UTC, to the microsecond, as PostgreSQL keeps it. It has no year 0. */
const CURSOR_TIME = /^(?!0000)\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$/;

/** The page cursor: when the last request of the page was made, and its id, in base64url JSON. */
export function encodeDemoRequestCursor(createdAt: string, requestId: string): string {
  return Buffer.from(JSON.stringify({ c: createdAt, r: requestId }), 'utf8').toString('base64url');
}

/** The page cursor back. Only what PostgreSQL takes as a time and an id passes: a made-up one is a 400, not a database error. */
export function decodeDemoRequestCursor(cursor: string | undefined): { createdAt: string; requestId: string } | null {
  if (cursor === undefined) return null;
  try {
    const value = JSON.parse(Buffer.from(cursor, 'base64url').toString('utf8')) as { c?: unknown; r?: unknown };
    if (typeof value.c === 'string' && CURSOR_TIME.test(value.c) && typeof value.r === 'string' && UUID.test(value.r)) {
      // Back to the same text: JavaScript rolls 30 February over to March, and PostgreSQL refuses it.
      const upToMilliseconds = value.c.slice(0, 23);
      if (new Date(`${upToMilliseconds}Z`).toISOString().slice(0, 23) === upToMilliseconds) return { createdAt: value.c, requestId: value.r };
    }
  } catch { /* answered below */ }
  throw new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
    [{ field: 'cursor', messages: ['cursor is not a page cursor of this list'] }]);
}

const DEMO_PROJECTION = `id::text, contact_name as "contactName", contact_email as "contactEmail",
  contact_phone as "contactPhone", contact_role as "contactRole", organization_name as "organizationName",
  organization_type as "organizationType", product_code as "productCode", message,
  source_page as "sourcePage", source_section as "sourceSection", cta_label as "ctaLabel",
  status, row_version::text as version, created_at as "createdAt", updated_at as "updatedAt"`;

@Injectable()
export class DemoRequestsService implements BeforeApplicationShutdown {
  private readonly logger = new Logger(DemoRequestsService.name);
  /** The team's email about a new request: sent after the visitor's answer, never waited for. */
  private readonly emails = new AfterResponseTasks(this.logger,
    'Demo request email could not be sent', 'DEMO_REQUEST_EMAIL_FAILED');

  constructor(private readonly database: DatabaseService, private readonly audit: AuditService,
    private readonly notification: NotificationOtpClient) {}

  async beforeApplicationShutdown(): Promise<void> {
    await this.emails.settle(AFTER_RESPONSE_SHUTDOWN_GRACE_MS);
  }

  async submit(input: CreateDemoRequestDto, idempotencyKey: string, request: HidRequest) {
    const requestId = randomUUID();
    const keyHash = createHash('sha256').update(`hid-demo-request\n${idempotencyKey}`).digest('hex');
    const inserted = await this.database.withSystemTransaction(request.correlationId, async (client) => {
      // ON CONFLICT names no column: with one, PostgreSQL also applies the read policy to the new row, which this role
      // does not pass (0044's demo_requests_admin_read).
      const result = await client.query(
        `insert into identity.demo_requests (id, idempotency_key_sha256, contact_name,
           contact_email, contact_phone, contact_role, organization_name, organization_type,
           product_code, message, source_page, source_section, cta_label)
         values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
         on conflict do nothing`,
        [requestId, keyHash, input.contactName, input.contactEmail.toLowerCase(),
          input.contactPhone ?? null, input.contactRole ?? null, input.organizationName ?? null,
          input.organizationType ?? null, input.productCode, input.message ?? null,
          input.sourcePage ?? null, input.sourceSection ?? null, input.ctaLabel ?? null],
      );
      if (result.rowCount === 1) {
        await this.audit.recordWithClient(client, {
          correlationId: request.correlationId,
          actorType: 'system',
          action: 'commercial.demo-request.submitted',
          resourceType: 'demo-request',
          resourceId: requestId,
          outcome: 'success',
          sourceIp: request.ip,
          userAgent: request.header('user-agent'),
          details: { productCode: input.productCode },
        });
      }
      return result.rowCount === 1;
    });
    // Once stored and only then: a repeated press or a retry stores nothing and sends nothing.
    if (inserted) this.tellTeam(requestId, input, request.correlationId);
    return { accepted: true, replayed: !inserted };
  }

  /**
   * One email to the Health ID team for each stored request (owner decision
   * of 31 December 2026). A failure is logged with the correlation id and the
   * outcome only, never what the visitor typed; the request stays in the
   * admin list either way.
   */
  private tellTeam(requestId: string, input: CreateDemoRequestDto, correlationId: string): void {
    const { contactName, contactEmail, contactPhone, contactRole, organizationName, organizationType, productCode,
      message, sourcePage, sourceSection, ctaLabel } = input;
    const details = Object.fromEntries(Object.entries({ contactName, contactEmail: contactEmail.toLowerCase(),
      contactPhone, contactRole, organizationName, organizationType, productCode, message, sourcePage, sourceSection,
      ctaLabel }).filter((entry): entry is [string, string] => typeof entry[1] === 'string'));
    const receivedAt = new Date();
    this.emails.run(correlationId, async () => {
      const delivery = await this.notification.deliverDemoRequest({ requestId, details, receivedAt, correlationId });
      this.emails.reportDelivery(delivery);
      if (delivery.outcome !== 'accepted') {
        this.logger.warn(`Demo request email was not accepted (correlation ${correlationId}, `
          + `outcome ${delivery.outcome}${delivery.safeCode ? `, code ${delivery.safeCode}` : ''})`);
      }
    });
  }

  /** Newest first, one page at a time: `nextCursor` asks for the page after it, and is null on the last one. */
  async list(context: PlatformAdminContext, filters: ListDemoRequestsDto) {
    const limit = filters.limit ?? 50;
    const after = decodeDemoRequestCursor(filters.cursor);
    return this.database.withPlatformTransaction(context, async (client) => {
      // One more than the page, which says whether another page follows.
      const result = await client.query<DemoRequestRow & { cursorTime: string }>(
        `select ${DEMO_PROJECTION},
           to_char(created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') as "cursorTime"
         from identity.demo_requests
         where ($1::text is null or status = $1)
           and ($2::text is null or product_code = $2)
           and ($4::timestamptz is null or (created_at, id) < ($4::timestamptz, $5::uuid))
         order by created_at desc, demo_requests.id desc limit $3`,
        [filters.status ?? null, filters.productCode ?? null, limit + 1, after?.createdAt ?? null, after?.requestId ?? null],
      );
      const rows = result.rows.slice(0, limit);
      const last = rows.at(-1);
      // An administrator's audit action starts with 'admin.': 0064's audit_platform_scope_ck refuses any other
      // action from a platform actor, and the refused insert failed the whole read.
      await this.audit.recordWithClient(client, this.adminAudit(context, 'admin.demo-requests.list',
        'demo-request-collection', undefined, { returnedCount: rows.length, page: after ? 'next' : 'first' }));
      return { items: rows.map(({ cursorTime: _cursorTime, ...row }) => this.present(row)),
        nextCursor: result.rows.length > limit && last ? encodeDemoRequestCursor(last.cursorTime, last.id) : null };
    });
  }

  async transition(context: PlatformAdminContext, requestId: string, expectedVersion: number,
    input: UpdateDemoRequestStatusDto) {
    return this.database.withPlatformTransaction(context, async (client) => {
      const current = await client.query<DemoRequestRow>(
        `select ${DEMO_PROJECTION} from identity.demo_requests where id = $1 for update`, [requestId]);
      const row = current.rows[0];
      if (!row) throw new DomainProblem(404, 'DEMO_REQUEST_NOT_FOUND', 'Demo request was not found');
      if (Number(row.version) !== expectedVersion) {
        throw new DomainProblem(409, 'DEMO_REQUEST_VERSION_CONFLICT', 'Demo request changed; refresh and try again');
      }
      if (row.status === input.status) return { ...this.present(row), replayed: true };
      const updated = await client.query<DemoRequestRow>(
        `update identity.demo_requests set status = $2, row_version = row_version + 1,
           updated_at = clock_timestamp() where id = $1 returning ${DEMO_PROJECTION}`,
        [requestId, input.status],
      );
      const next = updated.rows[0];
      if (!next) throw new DomainProblem(503, 'DEMO_REQUEST_UNAVAILABLE', 'Demo request could not be updated');
      await client.query(
        `insert into identity.demo_request_events
           (request_id, from_status, to_status, reason, actor_account_id, correlation_id)
         values ($1,$2,$3,$4,$5,$6)`,
        [requestId, row.status, input.status, input.reason, context.actor.accountId, context.correlationId],
      );
      await this.audit.recordWithClient(client, this.adminAudit(context, 'admin.demo-request.status',
        'demo-request', requestId, { from: row.status, to: input.status, version: Number(next.version) }));
      return { ...this.present(next), replayed: false };
    });
  }

  private present(row: DemoRequestRow) {
    return { ...row, version: Number(row.version),
      createdAt: row.createdAt.toISOString(), updatedAt: row.updatedAt.toISOString() };
  }

  private adminAudit(context: PlatformAdminContext, action: string, resourceType: string,
    resourceId?: string, details?: Record<string, unknown>) {
    return {
      correlationId: context.correlationId,
      actorType: context.facilityId ? 'staff' as const : 'platform' as const,
      actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId,
      action, resourceType, resourceId, outcome: 'success' as const,
      purposeOfUse: context.purposeOfUse,
      details,
    };
  }
}
