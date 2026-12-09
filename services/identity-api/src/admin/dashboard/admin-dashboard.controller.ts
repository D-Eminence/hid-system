import { Controller, Get, Header, Query, Req } from '@nestjs/common';
import { Type } from 'class-transformer';
import { IsIn } from 'class-validator';
import { AuditAction, FacilityOptional, RequirePermissions } from '../../common/decorators';
import type { HidRequest } from '../../common/request-context';
import { IsOptionalButNotNull, NoQueryParametersPipe } from '../../common/validation';
import { requireAdminContext } from '../admin-context';
import { ACTIVITY_PERIODS, AdminActivityService, type ActivityPeriod } from './activity.service';
import { SecurityFindingsService } from './security-findings.service';
import { SystemHealthService } from './system-health.service';

/**
 * The permission of the super admin's dashboard figures: the website shows
 * the activity, service and error cards only to its holders ("Super admin
 * only", Dashboard.tsx). 0170 gives it to platform_super_admin and
 * platform_admin; platform.operations.read alone is not enough.
 */
export const DASHBOARD_PERMISSION = 'platform.dashboard.read';

export class ActivityQueryDto {
  @IsOptionalButNotNull()
  @Type(() => Number)
  @IsIn([...ACTIVITY_PERIODS])
  days: ActivityPeriod = 30;
}

@Controller('admin')
@FacilityOptional()
export class AdminDashboardController {
  constructor(private readonly health: SystemHealthService, private readonly activity: AdminActivityService,
    private readonly securityFindings: SecurityFindingsService) {}

  @Get('operations/health')
  @RequirePermissions(DASHBOARD_PERMISSION)
  @AuditAction('admin.operations.health.read.request')
  systemHealth(@Req() request: HidRequest, @Query(NoQueryParametersPipe) _query?: unknown) {
    return this.health.health(requireAdminContext(request));
  }

  /**
   * The daily image rescan's latest findings, one row each (OPS-2): the only admin route that answers per-finding rows.
   * Never cached by a browser or proxy. Takes no query string: any query parameter is refused (400 VALIDATION_FAILED),
   * as overview/activity refuses one its DTO does not declare.
   */
  @Get('operations/security-findings')
  @RequirePermissions(DASHBOARD_PERMISSION)
  @AuditAction('admin.operations.security-findings.read.request')
  @Header('Cache-Control', 'no-store')
  securityScanFindings(@Req() request: HidRequest, @Query(NoQueryParametersPipe) _query?: unknown) {
    requireAdminContext(request);
    return this.securityFindings.findings();
  }

  @Get('overview/activity')
  @RequirePermissions(DASHBOARD_PERMISSION)
  @AuditAction('admin.overview.activity.read.request')
  platformActivity(@Query() query: ActivityQueryDto, @Req() request: HidRequest) {
    return this.activity.activity(requireAdminContext(request), query.days);
  }
}
