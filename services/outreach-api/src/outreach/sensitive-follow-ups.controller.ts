import { Controller, Get, Header, Query, Req } from '@nestjs/common';
import { RequirePermissions } from '../common/decorators';
import { requireRequestContext, type HidRequest } from '../common/request-context';
import { ListSensitiveFollowUpsQueryDto } from './dto/list-sensitive-follow-ups.dto';
import { SensitiveFollowUpsService } from './sensitive-follow-ups.service';

/**
 * "Follow-up needed": who still has to be told, counselled or referred after a reactive or positive result (0171).
 * On its own path, not under a registration, and only for those who may read sensitive results.
 */
@Controller('outreach/sensitive-follow-ups')
export class SensitiveFollowUpsController {
  constructor(private readonly followUps: SensitiveFollowUpsService) {}

  /**
   * { items, total, nextCursor?, unattendedCampaigns? }, longest waiting first. It never names a test, a result or
   * how many are open.
   * The website shows it online only and never keeps it on the phone.
   */
  @Get()
  @Header('Cache-Control', 'no-store')
  @RequirePermissions('outreach.sensitive-test.read')
  list(@Query() query: ListSensitiveFollowUpsQueryDto, @Req() request: HidRequest) {
    return this.followUps.list(requireRequestContext(request),
      { campaignId: query.campaignId, limit: query.limit, before: query.before });
  }
}
