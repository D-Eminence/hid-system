import { Body, Controller, Get, Headers, HttpCode, Param, ParseUUIDPipe, Post, Query, Req } from '@nestjs/common';
import { AuditAction, Public, RequireAnyPermission, RequirePermissions } from '../common/decorators';
import { requireRequestContext, type HidRequest } from '../common/request-context';
import { DocumentService } from './document.service';
import { CreateDocumentUploadDto } from './dto/create-document-upload.dto';
import { DocumentDownloadQueryDto } from './dto/document-download-query.dto';
import { DocumentScanEventDto } from './dto/document-scan-event.dto';
import { IdentityApiService } from '../integrations/identity-api.service';
import { ListDocumentsDto } from './dto/list-documents.dto';
import { ListScanTargetsDto } from './dto/list-scan-targets.dto';
import { ResolveScanTargetDto } from './dto/resolve-scan-target.dto';

@Controller('ehr/documents')
export class DocumentController {
  constructor(
    private readonly documents: DocumentService,
    private readonly identity: IdentityApiService,
  ) {}

  @Post('upload-intents')
  @RequirePermissions('ehr.document.write')
  @AuditAction('ehr.document.upload-intent.request')
  createUpload(
    @Body() input: CreateDocumentUploadDto,
    @Headers('idempotency-key') idempotencyKey: string | undefined,
    @Req() request: HidRequest,
  ) {
    const context = requireRequestContext(request);
    return this.documents.createUploadIntent(input, idempotencyKey ?? '', context);
  }

  // ehr.document.read, or the front desk's ehr.document.read-own: then only
  // its own uploads (owner decision Q112 A, migration 0136).
  @Get()
  @RequireAnyPermission('ehr.document.read', 'ehr.document.read-own')
  @AuditAction('ehr.document.list.request')
  list(@Query() query: ListDocumentsDto, @Req() request: HidRequest) {
    return this.documents.list(query.patientId, query.encounterId, requireRequestContext(request));
  }

  @Post(':id/complete')
  @RequirePermissions('ehr.document.write')
  @AuditAction('ehr.document.upload-complete.request')
  complete(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @Req() request: HidRequest,
  ) {
    return this.documents.complete(id, requireRequestContext(request));
  }

  @Get(':id/download')
  @RequireAnyPermission('ehr.document.read', 'ehr.document.read-own')
  @AuditAction('ehr.document.download.request')
  download(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @Query() query: DocumentDownloadQueryDto,
    @Req() request: HidRequest,
  ) {
    return this.documents.createDownload(id, requireRequestContext(request), query.view);
  }

  @Post('scan-events')
  @Public()
  @AuditAction('ehr.document.scan-event.request')
  @HttpCode(202)
  async recordScan(@Body() input: DocumentScanEventDto, @Req() request: HidRequest) {
    const actor = await this.identity.authorizeDocumentScanner(
      request.header('authorization'),
      request.correlationId,
    );
    return this.documents.recordScan(input, actor, request.correlationId);
  }

  // The document scanner's two read commands (0105), authorized exactly as
  // scan-events: a workload JWT checked by Identity before any database call.
  // The public gateway answers 404 for /api/v1/ehr/documents/scan-*; only the
  // internal load balancer serves them.
  @Post('scan-targets/resolve')
  @Public()
  @AuditAction('ehr.document.scan-target.resolve.request')
  @HttpCode(200)
  async resolveScanTarget(@Body() input: ResolveScanTargetDto, @Req() request: HidRequest) {
    const actor = await this.identity.authorizeDocumentScanner(
      request.header('authorization'),
      request.correlationId,
    );
    return this.documents.resolveScanTarget(input, actor, request.correlationId);
  }

  @Get('scan-targets')
  @Public()
  @AuditAction('ehr.document.scan-target.list.request')
  async listScanTargets(@Query() query: ListScanTargetsDto, @Req() request: HidRequest) {
    const actor = await this.identity.authorizeDocumentScanner(
      request.header('authorization'),
      request.correlationId,
    );
    return this.documents.listScanTargets(query, actor, request.correlationId);
  }
}
