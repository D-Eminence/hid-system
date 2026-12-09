import { Module } from '@nestjs/common';
import { AuditModule } from '../audit/audit.module';
import { DatabaseModule } from '../database/database.module';
import { IdentityModule } from '../identity/identity.module';
import { PatientSafetyModule } from '../patient-safety/patient-safety.module';
import { IntegrationAdminController } from '../integrations/integration-admin.controller';
import { IntegrationAdminService } from '../integrations/integration-admin.service';
import { AdminController } from './admin.controller';
import { AdminOperationsService } from './admin-operations.service';
import { AdminService } from './admin.service';
import { PricingService } from './pricing.service';
import { PublicPricingController } from './public-pricing.controller';
import { AdminOrderRouteCommandsController, AdminOrderRouteReadsController } from './order-routes.controller';
import { AdminOrderRoutesService } from './order-routes.service';
import { HealthIdInUrlRefusalModule } from './health-id-in-url';
import { AdminOcrUsageController } from './ocr-usage.controller';
import { AdminOcrUsageService } from './ocr-usage.service';
import { AdminActivityService } from './dashboard/activity.service';
import { AdminDashboardController } from './dashboard/admin-dashboard.controller';
import { OperationsAwsClients } from './dashboard/operations-aws';
import { PublicSiteVisits } from './dashboard/public-site-visits';
import { SecurityFindingsService } from './dashboard/security-findings.service';
import { SystemHealthService } from './dashboard/system-health.service';

@Module({
  imports: [DatabaseModule, AuditModule, IdentityModule, PatientSafetyModule, HealthIdInUrlRefusalModule],
  controllers: [AdminController, PublicPricingController, IntegrationAdminController,
    // Orders between facilities (P4c): support's summary, listing, lookup and close.
    AdminOrderRouteReadsController, AdminOrderRouteCommandsController,
    // OCR page allowance and monthly use per facility (migration 0107).
    AdminOcrUsageController,
    // The super admin's dashboard figures: System health, activity (0170, monitoring plan of 3 December 2026) and the
    // security scan findings (the daily rescan's private report, owner decision of 7 December 2026).
    AdminDashboardController],
  providers: [AdminService, AdminOperationsService, PricingService, IntegrationAdminService, AdminOrderRoutesService,
    AdminOcrUsageService, OperationsAwsClients, PublicSiteVisits, SystemHealthService, AdminActivityService,
    SecurityFindingsService],
})
export class AdminModule {}
