import { type CanActivate, type ExecutionContext, Injectable } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { GuardRefusalAuditService } from '../audit/guard-refusal-audit.service';
import { routeAction } from '../audit/route-action';
import type { HidRequest } from '../common/request-context';
import { LabRemoteSecurityGuard } from './lab-remote-security.guard';

/**
 * lab-api's APP_GUARD: LabRemoteSecurityGuard, and for each request it
 * refuses, the refusal's audit row (GuardRefusalAuditService; #258,
 * 7426112096). The guard runs before the audit interceptor, so its refusals
 * had no lab-api row. The refusal is thrown on exactly as the guard threw it,
 * once its row is written or counted, or after at most the write budget (200
 * ms) when the audit database is slow; writing it never fails the request.
 */
@Injectable()
export class AuditedLabSecurityGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly guard: LabRemoteSecurityGuard,
    private readonly refusals: GuardRefusalAuditService,
  ) {}

  async canActivate(execution: ExecutionContext): Promise<boolean> {
    try {
      return await this.guard.canActivate(execution);
    } catch (error) {
      const request = execution.switchToHttp().getRequest<HidRequest>();
      await this.refusals.record(request, () => routeAction(this.reflector, execution, request), error);
      throw error;
    }
  }
}
