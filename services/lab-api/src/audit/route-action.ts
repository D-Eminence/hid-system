import type { ExecutionContext } from '@nestjs/common';
import type { Reflector } from '@nestjs/core';
import { AUDIT_ACTION } from '../common/decorators';
import type { HidRequest } from '../common/request-context';

/**
 * A route's audit action: its @AuditAction, else its method and path
 * template (never the path's values). The interceptor's row stores it as
 * `api.<action>`, and a guard refusal's row as `auth.refusal.<action>`.
 */
export function routeAction(reflector: Reflector, context: ExecutionContext, request: HidRequest): string {
  return reflector.getAllAndOverride<string>(AUDIT_ACTION, [
    context.getHandler(),
    context.getClass(),
  ]) ?? `${request.method.toLowerCase()}.${request.route?.path ?? 'unresolved'}`;
}
