import { Controller, Get } from '@nestjs/common';
import { NoAudit, Public } from './common/decorators';
import { DomainProblem } from './common/problem';
import { DatabaseService } from './database/database.service';

@Controller('health')
@Public()
@NoAudit()
export class HealthController {
  constructor(private readonly database: DatabaseService) {}

  @Get('live')
  live() {
    return { status: 'ok' };
  }

  /**
   * Ready when the database answers and has the schema this image needs (owner decision 33.3: migration 0178's
   * lab.result_verifications.self_check and lab.one_person_lab_enabled(), which every check and every Lab staff result
   * read name); otherwise 503, so a deploy that reaches a database without 0178 fails its health check instead of
   * answering 500.
   */
  @Get('ready')
  async ready() {
    await this.database.healthCheck();
    if (!(await this.database.requiredSchemaPresent())) {
      throw new DomainProblem(503, 'LAB_SCHEMA_NOT_READY', 'The lab database is not ready for this release yet.');
    }
    return { status: 'ready' };
  }
}
