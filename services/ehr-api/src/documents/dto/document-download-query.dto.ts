import { IsIn, IsOptional } from 'class-validator';

/**
 * GET /api/v1/ehr/documents/:id/download?view=page. `view=page` is the caller
 * saying it shows the page on a screen, not that a person pressed download.
 * Both are an access to the document: the mark goes into the audit row's
 * details and changes nothing else.
 */
export class DocumentDownloadQueryDto {
  @IsOptional()
  @IsIn(['page'])
  view?: 'page';
}
