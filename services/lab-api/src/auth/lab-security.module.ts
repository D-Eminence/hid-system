import { Global,Module } from '@nestjs/common';
import { AuditedLabSecurityGuard } from './audited-lab-security.guard';
import { LabRemoteSecurityGuard } from './lab-remote-security.guard';
import { LabWorkloadIdentityService } from './lab-workload-identity.service';
@Global()
@Module({providers:[LabWorkloadIdentityService,LabRemoteSecurityGuard,AuditedLabSecurityGuard],exports:[LabRemoteSecurityGuard,AuditedLabSecurityGuard,LabWorkloadIdentityService]})
export class LabSecurityModule {}
