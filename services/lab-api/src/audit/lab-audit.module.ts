import { Global,Module } from '@nestjs/common';
import { AuditService } from './audit.service';
import { GuardRefusalAuditService } from './guard-refusal-audit.service';
@Global()
@Module({providers:[AuditService,GuardRefusalAuditService],exports:[AuditService,GuardRefusalAuditService]})
export class LabAuditModule {}
