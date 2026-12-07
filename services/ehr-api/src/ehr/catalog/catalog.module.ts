import { Module } from '@nestjs/common';
import { CatalogController, TerminologyController } from './catalog.controller';
import { CatalogService } from './catalog.service';
import { FacilityItemsService } from './facility-items.service';
import { RecentDiagnosesService } from './recent-diagnoses.service';
import { LAB_REQUEST_GROUPS_PROVIDER } from '../lab-requests/lab-request-groups';
import { NAME_ONLY_CODES_PROVIDER } from '../shared/name-only-codes';

/**
 * ORD-7 (0149): the medicine and lab-test lists, and (0165) each facility's
 * own items; ORD-9: the ICD-11 diagnosis search (0152) and each member's
 * recent diagnoses (0153).
 */
@Module({
  controllers: [CatalogController, TerminologyController],
  // NameOnlyCodes: the status's labTestNameOnly and diagnosisNameOnly (0166); LabRequestGroups: its
  // labRequestGroups (ORD-6, 0169).
  providers: [CatalogService, RecentDiagnosesService, FacilityItemsService, NAME_ONLY_CODES_PROVIDER,
    LAB_REQUEST_GROUPS_PROVIDER],
})
export class CatalogModule {}
