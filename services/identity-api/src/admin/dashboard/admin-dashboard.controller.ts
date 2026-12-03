import { Controller, Get, Query, Req } from '@nestjs/common';
import { Type } from 'class-transformer';
import { IsIn } from 'class-validator';
import { AuditAction, FacilityOptional, RequirePermissions } from '../../common/decorators';
import type { HidRequest } from '../../common/request-context';
import { IsOptionalButNotNull } from '../../common/validation';
import { requireAdminContext } from '../admin-context';
import { ACTIVITY_PERIODS, AdminActivityService, type ActivityPeriod } from './activity.service';
import { SystemHealthService } from './system-health.service';

/**
 * The permission of the super admin's dashboard figures: the website shows
 * the activity, service and error cards only to its holders ("Super admin
 * only", Dashboard.tsx). 0165 gives it to platform_super_admin and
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
  constructor(private readonly health: SystemHealthService, private readonly activity: AdminActivityService) {}

  @Get('operations/health')
  @RequirePermissions(DASHBOARD_PERMISSION)
  @AuditAction('admin.operations.health.read.request')
  systemHealth(@Req() request: HidRequest) {
    return this.health.health(requireAdminContext(request));
  }

  @Get('overview/activity')
  @RequirePermissions(DASHBOARD_PERMISSION)
  @AuditAction('admin.overview.activity.read.request')
  platformActivity(@Query() query: ActivityQueryDto, @Req() request: HidRequest) {
    return this.activity.activity(requireAdminContext(request), query.days);
  }
}
