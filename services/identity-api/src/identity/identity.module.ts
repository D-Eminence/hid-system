import { Module } from '@nestjs/common';
import { getEnvironment } from '../config/environment';
import { AuthModule } from '../auth/auth.module';
import { TurnstileModule } from '../auth/turnstile.module';
import { NotificationOtpClient } from '../auth/notification-otp.client';
import { IntegrationModule } from '../integrations/integration.module';
import { IdentityController } from './identity.controller';
import { NinRegistrationController } from './nin-registration.controller';
import { RegistrationWithoutNinService } from './registration-without-nin.service';
import { PatientNinLinkService } from './patient-nin-link.service';
import { UnknownPatientsController } from './unknown-patients.controller';
import { UnknownPatientsService } from './unknown-patients.service';
import { PostgresIdentityProvider } from './postgres-identity.provider';
import { IdentityService } from './identity.service';
import { RecordAccessNoticeService } from './record-access-notice.service';
import { IDENTITY_PROVIDER } from './identity.types';
import { HidCodeGenerator } from './hid-code-generator.service';
import { NinIdentifierProtector } from './nin-identifier-protector';
import { NinCheckOnceModule } from './nin-check-once.module';
import { NinRegistrationService } from './nin-registration.service';
import { DeferredNinVerificationProvider, DeterministicTestNinVerificationProvider, UnavailableNinVerificationProvider } from './nin-verification.provider';
import { NIN_VERIFICATION_PROVIDER } from './nin.types';
import { QoreIdNinVerificationProvider, selectNinVerificationProvider } from './qoreid-nin-verification.provider';
import { NinProviderBreaker } from './nin-provider-breaker';
import {
  QOREID_ADAPTER_CONFIGURATION,
  QOREID_FETCH,
  QoreIdVerificationAdapter,
  qoreIdAdapterConfigurationFromEnvironment,
} from './qoreid-verification.adapter';
import { QoreIdVerificationController } from './qoreid-verification.controller';
import { QoreIdVerificationService } from './qoreid-verification.service';
import { AdminOrganizationApplicationsController, PublicOrganizationApplicationsController,
  PublicOrganizationProfileCompletionController } from './organization-applications.controller';
import { OrganizationApplicationsService } from './organization-applications.service';
import { OrganizationProfileCompletionService } from './organization-profile-completion.service';
import { PatientEnrollmentController } from './patient-enrollment.controller';
import { PatientEnrollmentService } from './patient-enrollment.service';
import { PUBLIC_PATIENT_IDENTITY_PROVIDER, QoreIdPublicPatientIdentityProvider } from './patient-enrollment.provider';
import { ProviderEnrollmentController } from './provider-enrollment.controller';
import { ProviderEnrollmentService } from './provider-enrollment.service';
import { AdminSelfServiceApplicationsController,
  AdminSelfServiceFacilitiesController } from './self-service-facilities.controller';
import { SelfServiceFacilitiesService } from './self-service-facilities.service';
import { AdminFacilityStaffController } from './admin-facility-staff.controller';
import { FacilityStaffController } from './facility-staff.controller';
import { FacilityStaffRolesService } from './facility-staff-roles.service';
import { FacilityStaffService } from './facility-staff.service';
import { FacilityProfileController } from './facility-profile.controller';
import { FacilityProfileService } from './facility-profile.service';
import { FacilitySettingsController } from './facility-settings.controller';
import { FacilitySettingsService } from './facility-settings.service';
import { StaffInvitationsPublicController } from './staff-invitations-public.controller';
import { StaffInvitationsSignedInController } from './staff-invitations-signed-in.controller';
import { StaffInvitationsService } from './staff-invitations.service';
import { StaffReauthenticationService } from './staff-reauthentication.service';
import { OrderDestinationsController } from './order-destinations.controller';
import { OrderDestinationsService } from './order-destinations.service';
import { PatientLookupMissService } from './patient-lookup-miss.service';
import { SupportHealthIdController } from './support-health-id.controller';
import { SupportHealthIdService } from './support-health-id.service';
import { OutreachHealthIdController } from './outreach-health-id.controller';
import { OutreachHealthIdService } from './outreach-health-id.service';

@Module({
  // NinCheckOnceModule: every patient NIN check through QoreID, once per NIN (0137).
  imports: [AuthModule, TurnstileModule, IntegrationModule, NinCheckOnceModule],
  controllers: [IdentityController, NinRegistrationController, UnknownPatientsController, QoreIdVerificationController,
    PublicOrganizationApplicationsController, PublicOrganizationProfileCompletionController,
    AdminOrganizationApplicationsController,
    PatientEnrollmentController,
    ProviderEnrollmentController,
    AdminSelfServiceFacilitiesController, AdminSelfServiceApplicationsController,
    // Facility staff invitations (P4b). The static segments (open, accept,
    // signed-in/preview, signed-in/accept) never match :invitationId/resend or
    // :invitationId/revoke.
    StaffInvitationsSignedInController, StaffInvitationsPublicController, FacilityStaffController,
    AdminFacilityStaffController,
    // The facility profile collected at sign-up and in the setup wizard (0114).
    FacilityProfileController,
    // The facility's own settings: One-person lab (owner decision 33.3, 0178).
    FacilitySettingsController,
    // The directory of laboratories and pharmacies an order can go to (P4c).
    OrderDestinationsController,
    // The support chat's server Health ID check (0109), for support-api's workload alone.
    SupportHealthIdController,
    // Assisted Health ID at an outreach (0119), for outreach-api's workload alone.
    OutreachHealthIdController],
  providers: [
    IdentityService,
    SupportHealthIdService,
    OutreachHealthIdService,
    RecordAccessNoticeService,
    NinRegistrationService,
    // ID-2 (0130): registration at the desk without a NIN.
    RegistrationWithoutNinService,
    PatientNinLinkService,
    UnknownPatientsService,
    // ID-0: one NIN service breaker per process, shared by resolve and registration-capabilities.
    NinProviderBreaker,
    FacilityProfileService,
    FacilitySettingsService,
    NinIdentifierProtector,
    HidCodeGenerator,
    DeterministicTestNinVerificationProvider,
    UnavailableNinVerificationProvider,
    DeferredNinVerificationProvider,
    {
      provide: QOREID_ADAPTER_CONFIGURATION,
      useFactory: qoreIdAdapterConfigurationFromEnvironment,
    },
    {
      provide: QOREID_FETCH,
      useFactory: () => globalThis.fetch,
    },
    QoreIdVerificationAdapter,
    QoreIdVerificationService,
    OrganizationApplicationsService,
    OrganizationProfileCompletionService,
    NotificationOtpClient,
    PatientEnrollmentService,
    ProviderEnrollmentService,
    SelfServiceFacilitiesService,
    StaffInvitationsService,
    FacilityStaffService,
    FacilityStaffRolesService,
    StaffReauthenticationService,
    OrderDestinationsService,
    QoreIdPublicPatientIdentityProvider,
    { provide: PUBLIC_PATIENT_IDENTITY_PROVIDER, useExisting: QoreIdPublicPatientIdentityProvider },
    PostgresIdentityProvider,
    {
      provide: IDENTITY_PROVIDER,
      useExisting: PostgresIdentityProvider,
    },
    // Q108: the desk's NIN check through QoreID (each stored record it uses kept by 0137's begin, Q115).
    QoreIdNinVerificationProvider,
    {
      provide: NIN_VERIFICATION_PROVIDER,
      inject: [DeterministicTestNinVerificationProvider, UnavailableNinVerificationProvider, DeferredNinVerificationProvider,
        QoreIdNinVerificationProvider],
      useFactory: (
        deterministicTest: DeterministicTestNinVerificationProvider,
        unavailable: UnavailableNinVerificationProvider,
        deferred: DeferredNinVerificationProvider,
        qoreId: QoreIdNinVerificationProvider,
      ) => selectNinVerificationProvider(getEnvironment(), { deterministicTest, unavailable, deferred, qoreId }),
    },
    // Q100 B: "No such patient" on the staff Health ID lookup, and its limit.
    PatientLookupMissService,
  ],
  exports: [IdentityService, IDENTITY_PROVIDER, HidCodeGenerator, QoreIdVerificationAdapter, NinCheckOnceModule,
    // The public application quota digest, shared with open sign-up on outreach.
    OrganizationProfileCompletionService],
})
export class IdentityModule {}
