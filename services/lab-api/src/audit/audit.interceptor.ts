import {
  CallHandler,
  ExecutionContext,
  Injectable,
  NestInterceptor,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import type { Response } from 'express';
import { catchError, from, mergeMap, type Observable, throwError } from 'rxjs';
import { AUDIT_FAILURES_ONLY, NO_AUDIT } from '../common/decorators';
import type { HidRequest } from '../common/request-context';
import { type AuditEventInput, AuditService } from './audit.service';
import { routeAction } from './route-action';

/** A UUID as PostgreSQL's uuid type takes it, in its canonical form. */
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

@Injectable()
export class AuditInterceptor implements NestInterceptor {
  constructor(
    private readonly reflector: Reflector,
    private readonly audit: AuditService,
  ) {}

  intercept(context: ExecutionContext, next: CallHandler): Observable<unknown> {
    const noAudit = this.reflector.getAllAndOverride<boolean>(NO_AUDIT, [
      context.getHandler(),
      context.getClass(),
    ]);
    if (noAudit) return next.handle();
    const failuresOnly = this.reflector.getAllAndOverride<boolean>(AUDIT_FAILURES_ONLY, [
      context.getHandler(),
      context.getClass(),
    ]);

    const request = context.switchToHttp().getRequest<HidRequest>();
    const response = context.switchToHttp().getResponse<Response>();
    const action = routeAction(this.reflector, context, request);
    // A row that names the path's patient is written through recordRequestedPatient: that id is only what the request
    // named, and may be no patient (#258, 7432011384). Any other row is written as before.
    const record = (event: AuditEventInput) =>
      event.patientId ? this.audit.recordRequestedPatient(event) : this.audit.record(event);
    const startedAt = Date.now();

    const responseStream = next.handle();
    const successAudited = failuresOnly ? responseStream : responseStream.pipe(
      mergeMap((result) => from(record({
        correlationId: request.correlationId,
        actorSubject: request.actor?.subject,
        actorAccountId: request.actor?.accountId,
        actorMembershipId: request.actor?.facility?.membershipId,
        organizationId: request.actor?.facility?.organizationId,
        facilityId: request.facilityId,
        patientId: this.patientId(request),
        action: `api.${action}`,
        resourceType: 'http-request',
        outcome: 'success',
        purposeOfUse: this.purpose(request),
        sourceIp: request.ip,
        userAgent: request.header('user-agent'),
        details: { method: request.method, route: request.route?.path, status: response.statusCode, durationMs: Date.now() - startedAt },
      })).pipe(mergeMap(() => [result]))),
    );
    return successAudited.pipe(
      catchError((error: unknown) => from(record({
        correlationId: request.correlationId,
        actorSubject: request.actor?.subject,
        actorAccountId: request.actor?.accountId,
        actorMembershipId: request.actor?.facility?.membershipId,
        organizationId: request.actor?.facility?.organizationId,
        facilityId: request.facilityId,
        patientId: this.patientId(request),
        action: `api.${action}`,
        resourceType: 'http-request',
        outcome: 'failure',
        purposeOfUse: this.purpose(request),
        sourceIp: request.ip,
        userAgent: request.header('user-agent'),
        details: { method: request.method, route: request.route?.path, durationMs: Date.now() - startedAt },
      })).pipe(mergeMap(() => throwError(() => error)))),
    );
  }

  /**
   * The path's :patientId, only when it is a UUID (a malformed id is not
   * stored at all: the row's patient_id is a uuid, and 22P02 turned the
   * route's 400 into a 503 with no row). A UUID that is no patient is written
   * by recordRequestedPatient with no patientId and the id in details.
   */
  private patientId(request: HidRequest): string | undefined {
    const value = request.params?.patientId;
    return typeof value === 'string' && UUID.test(value) ? value : undefined;
  }

  private purpose(request: HidRequest): string | undefined {
    const value = request.query?.purpose;
    return typeof value === 'string' ? value : request.header('x-purpose-of-use');
  }
}
