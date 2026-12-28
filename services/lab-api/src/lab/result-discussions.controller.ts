import { Body, Controller, Get, Header, Headers, HttpCode, Param, ParseUUIDPipe, Post, Query, Req } from '@nestjs/common';
import { AuditAction, AuditRequestedPatient, RequirePermissions } from '../common/decorators';
import { requireIdempotencyKey } from '../common/idempotency';
import type { HidRequest } from '../common/request-context';
import { ListResultDiscussionsQueryDto, RecordResultDiscussionDto, WithdrawResultDiscussionDto } from './dto/result-discussion.dto';
import { ResultDiscussionsService } from './result-discussions.service';

const uuid = () => new ParseUUIDPipe({ version: '4' });

/**
 * The EHR's "Discussed with the patient" button (patient chat part 2, 0179).
 * Browser routes through the gateway (/api/v1/lab/...), facility required,
 * direct care only; never an internal caller. Listing needs
 * lab.result.released.read; marking and withdrawing need lab.result.discuss
 * (doctor, clinician). The database checks the member's care access to the
 * patient again (write consent to mark or withdraw, read consent to list).
 * Before 0179 is applied no role holds lab.result.discuss, so the guard
 * answers a mark or a withdrawal 403 PERMISSION_DENIED (and writes no audit
 * row: it runs before the audit interceptor), and the list, which passes the
 * guard, answers 503 LAB_SERVICE_UNAVAILABLE (its function is not there).
 * The path's patient id is only what the request named (the backend review of
 * #404, S2): the interceptor's row stores it only when it is a UUID, and a
 * row whose id is no patient is written without it, the id in
 * details.requestedPatientId (AuditRequestedPatient). So a malformed id
 * answers 400 BAD_REQUEST and an unknown one 403 PATIENT_ACCESS_DENIED, each
 * with its rows, as for any patient the member may not see.
 */
@Controller('lab/patients/:patientId') @AuditRequestedPatient()
export class ResultDiscussionsController {
  constructor(private readonly discussions: ResultDiscussionsService) {}

  /** One page, paged by cursor and limit as GET lab/imports is (?cursor=<the last page's nextCursor>&limit=1-100). */
  @Get('result-discussions') @Header('Cache-Control', 'no-store')
  @RequirePermissions('lab.result.released.read') @AuditAction('lab.result.discussion.list.request')
  list(@Param('patientId', uuid()) patientId: string, @Query() query: ListResultDiscussionsQueryDto, @Req() request: HidRequest) {
    return this.discussions.list(request, patientId, query);
  }

  @Post('results/:resultId/discussion') @HttpCode(201) @Header('Cache-Control', 'no-store')
  @RequirePermissions('lab.result.discuss') @AuditAction('lab.result.discussion.record.request')
  record(@Param('patientId', uuid()) patientId: string, @Param('resultId', uuid()) resultId: string,
    @Body() input: RecordResultDiscussionDto, @Headers('idempotency-key') key: string | undefined, @Req() request: HidRequest) {
    const idempotencyKey = requireIdempotencyKey(key);
    return this.discussions.record(request, patientId, resultId, input, idempotencyKey);
  }

  /** The interceptor's row carries no body: the reason is never audited. */
  @Post('results/:resultId/discussion/withdrawal') @HttpCode(200) @Header('Cache-Control', 'no-store')
  @RequirePermissions('lab.result.discuss') @AuditAction('lab.result.discussion.withdraw.request')
  withdraw(@Param('patientId', uuid()) patientId: string, @Param('resultId', uuid()) resultId: string,
    @Body() input: WithdrawResultDiscussionDto, @Headers('idempotency-key') key: string | undefined, @Req() request: HidRequest) {
    const idempotencyKey = requireIdempotencyKey(key);
    return this.discussions.withdraw(request, patientId, resultId, input, idempotencyKey);
  }
}
