import { SetMetadata } from '@nestjs/common';

export const PUBLIC_ROUTE = Symbol('PUBLIC_ROUTE');
export const REQUIRED_PERMISSIONS = Symbol('REQUIRED_PERMISSIONS');
export const AUDIT_ACTION = Symbol('AUDIT_ACTION');
export const FACILITY_OPTIONAL = Symbol('FACILITY_OPTIONAL');
export const NO_AUDIT = Symbol('NO_AUDIT');
export const AUDIT_FAILURES_ONLY = Symbol('AUDIT_FAILURES_ONLY');
export const INTERNAL_CALLER = Symbol('INTERNAL_CALLER');
export const AUDIT_REQUESTED_PATIENT = Symbol('AUDIT_REQUESTED_PATIENT');

export const Public = (): MethodDecorator & ClassDecorator => SetMetadata(PUBLIC_ROUTE, true);
export const FacilityOptional = (): MethodDecorator & ClassDecorator => SetMetadata(FACILITY_OPTIONAL, true);
export const RequirePermissions = (...permissions: string[]): MethodDecorator & ClassDecorator =>
  SetMetadata(REQUIRED_PERMISSIONS, permissions);
export const AuditAction = (action: string): MethodDecorator & ClassDecorator => SetMetadata(AUDIT_ACTION, action);
export const NoAudit = (): MethodDecorator & ClassDecorator => SetMetadata(NO_AUDIT, true);
export const AuditFailuresOnly = (): MethodDecorator & ClassDecorator => SetMetadata(AUDIT_FAILURES_ONLY, true);
export const InternalCaller = (caller:'ehr-api'|'ocr-api'):MethodDecorator => SetMetadata(INTERNAL_CALLER,caller);
/**
 * The path's :patientId is only the id a request named (0179's routes; the
 * backend review of #404, S2): the audit interceptor names it as the row's
 * patient only when it is a UUID, and writes the row again without it when
 * audit.events refuses it as no patient (AuditService.recordRequestedPatient),
 * so a malformed or unknown id answers its own 400 or 403 with its row.
 */
export const AuditRequestedPatient = (): MethodDecorator & ClassDecorator => SetMetadata(AUDIT_REQUESTED_PATIENT, true);

/**
 * A POST that only reads (ORD-3): its ids travel in the body, not the URL. The
 * guard does not ask Identity for the browser-write (Origin and CSRF) check of
 * a forwarded cookie, because the clinician's browser request was a read. Only
 * on internal-caller routes, which a browser cannot reach.
 */
export const READ_ONLY_POST = Symbol('READ_ONLY_POST');
export const ReadOnlyPost = (): MethodDecorator => SetMetadata(READ_ONLY_POST, true);
