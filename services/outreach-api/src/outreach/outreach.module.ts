import { Module } from '@nestjs/common';
import { IdentityModule } from '../identity/identity.module';
import { OutreachController } from './outreach.controller';
import { OutreachService } from './outreach.service';
import { SensitiveFollowUpsController } from './sensitive-follow-ups.controller';
import { SensitiveFollowUpsService } from './sensitive-follow-ups.service';
import { SensitiveTestsController } from './sensitive-tests.controller';
import { SensitiveTestsService } from './sensitive-tests.service';

@Module({ imports: [IdentityModule],
  controllers: [OutreachController, SensitiveTestsController, SensitiveFollowUpsController],
  providers: [OutreachService, SensitiveTestsService, SensitiveFollowUpsService] })
export class OutreachModule {}
