import { AppointmentsModule } from './appointments/appointments.module';
import { ErrorReportingShutdown } from '@hid/server-telemetry';
import { MiddlewareConsumer, Module, NestModule } from '@nestjs/common';
import { APP_GUARD, APP_INTERCEPTOR } from '@nestjs/core';
import { AuditInterceptor } from './audit/audit.interceptor';
import { AuditModule } from './audit/audit.module';
import { AdminModule } from './admin/admin.module';
import { AuthModule } from './auth/auth.module';
import { SecurityGuard } from './auth/security.guard';
import { CorrelationMiddleware } from './common/correlation.middleware';
import { CommercialModule } from './commercial/commercial.module';
import { ConsentModule } from './consent/consent.module';
import { DatabaseModule } from './database/database.module';
import { HealthController } from './health.controller';
import { IdentityModule } from './identity/identity.module';
import { IntegrationModule } from './integrations/integration.module';
import { PatientSafetyModule } from './patient-safety/patient-safety.module';
import { PatientProfileModule } from './patient-profile/patient-profile.module';
import { OutreachOrganisersModule } from './outreach-organisers/outreach-organisers.module';
import { WebPushModule } from './web-push/web-push.module';
// SX-5 and SX-9 (lane B): own staff profile and facility staff names.
import { StaffProfileModule } from './staff-profile/staff-profile.module';
// 0132 (lane B): staff patient search and emergency search.
import { PatientSearchModule } from './patient-search/patient-search.module';
import { OpenPatientModule } from './open-patient/open-patient.module';
// ID-8a (0174): merge requests and the review list.
import { PatientMergesModule } from './patient-merges/patient-merges.module';
// SX-7 (0206): the staff member's language and Home shortcuts.
import { StaffPreferencesModule } from './staff-preferences/staff-preferences.module';

@Module({
  imports: [DatabaseModule, AuditModule, IntegrationModule, AuthModule, ConsentModule, IdentityModule, AdminModule, CommercialModule,
    PatientSafetyModule, PatientProfileModule, WebPushModule, OutreachOrganisersModule,
    StaffProfileModule,
    PatientSearchModule, OpenPatientModule, AppointmentsModule, PatientMergesModule, StaffPreferencesModule],
  controllers: [HealthController],
  providers: [
    { provide: APP_GUARD, useExisting: SecurityGuard },
    { provide: APP_INTERCEPTOR, useClass: AuditInterceptor },
    // Sends queued crash events to Sentry before the process ends.
    ErrorReportingShutdown,
  ],
})
export class AppModule implements NestModule {
  configure(consumer: MiddlewareConsumer): void {
    consumer.apply(CorrelationMiddleware).forRoutes('{*path}');
  }
}
