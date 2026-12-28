import {
  CallHandler,
  ExecutionContext,
  Injectable,
  NestInterceptor,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import type { Response } from 'express';
import { catchError, from, mergeMap, type Observable, throwError } from 'rxjs';
import { AUDIT_ACTION, AUDIT_FAILURES_ONLY, AUDIT_REQUESTED_PATIENT, NO_AUDIT } from '../common/decorators';
import type { HidRequest } from '../common/request-context';
import { type AuditEventInput, AuditService } from './audit.service';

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
    // 0179's routes: the path's patient id is only what the request named (AuditRequestedPatient).
    const requestedPatient = this.reflector.getAllAndOverride<boolean>(AUDIT_REQUESTED_PATIENT, [
      context.getHandler(),
      context.getClass(),
    ]) === true;
    const record = (event: AuditEventInput) =>
      requestedPatient ? this.audit.recordRequestedPatient(event) : this.audit.record(event);
    const action = this.reflector.getAllAndOverride<string>(AUDIT_ACTION, [
      context.getHandler(),
      context.getClass(),
    ]) ?? `${request.method.toLowerCase()}.${request.route?.path ?? 'unresolved'}`;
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
        patientId: this.patientId(request, requestedPatient),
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
        patientId: this.patientId(request, requestedPatient),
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

  /** The path's patient id; on a route marked AuditRequestedPatient, only a UUID (anything else is not stored). */
  private patientId(request: HidRequest, requestedPatient = false): string | undefined {
    const value = request.params?.patientId;
    if (typeof value !== 'string') return undefined;
    return !requestedPatient || UUID.test(value) ? value : undefined;
  }

  private purpose(request: HidRequest): string | undefined {
    const value = request.query?.purpose;
    return typeof value === 'string' ? value : request.header('x-purpose-of-use');
  }
}
