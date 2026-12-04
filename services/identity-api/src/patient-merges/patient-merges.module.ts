import { type MiddlewareConsumer, Module, type NestModule } from '@nestjs/common';
import { PatientMergeStartupCheck } from './patient-merges';
import { PatientMergesController } from './patient-merges.controller';
import { PatientMergesOffMiddleware } from './patient-merges-off.middleware';
import { PatientMergesService } from './patient-merges.service';

/**
 * ID-8a (0172): merge requests and the review list; ID-8b (0173): approve and
 * undo. DatabaseService and AuditService come from the global modules.
 * PatientMergeStartupCheck refuses to start with
 * PATIENT_MERGE_REQUESTS_ENABLED=true while one of 0172's functions or its
 * grant is missing, and with PATIENT_MERGE_APPROVE_ENABLED=true as well while
 * 0173's approve or undo or its grant is missing; while the requests setting
 * is false the routes answer 404 (PatientMergesOffMiddleware).
 */
@Module({
  controllers: [PatientMergesController],
  providers: [PatientMergesService, PatientMergeStartupCheck],
})
export class PatientMergesModule implements NestModule {
  configure(consumer: MiddlewareConsumer): void {
    consumer.apply(PatientMergesOffMiddleware).forRoutes(PatientMergesController);
  }
}
