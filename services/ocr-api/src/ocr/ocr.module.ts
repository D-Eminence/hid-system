import { Module } from '@nestjs/common';
import { OcrController, OcrPublicationController } from './ocr.controller';
import { OcrPublicationSwitch } from './ocr-publication-switch';
import { OcrReadingSwitch } from './ocr-reading-switch';
import { OcrService } from './ocr.service';
import { OcrLearningService } from './learning/learning.service';
import { OcrCorrectionCapture } from './learning/correction-capture';
import { OcrQualityController } from './quality/quality-summary.controller';
import { OcrQualityService } from './quality/quality-summary.service';
import { ServiceClientsModule } from '../integrations/service-clients.module';
// SX-9: the facility's OCR job list.
import { OcrJobListController } from './job-list/ocr-job-list.controller';
import { OcrJobListService } from './job-list/ocr-job-list.service';

@Module({
  imports: [ServiceClientsModule],
  controllers: [OcrController, OcrPublicationController, OcrQualityController, OcrJobListController],
  providers: [OcrService, OcrQualityService, OcrLearningService, OcrPublicationSwitch, OcrReadingSwitch, OcrJobListService,
    // OCR_CORRECTION_CAPTURE, read once at start-up (off unless configured).
    { provide: OcrCorrectionCapture, useFactory: () => new OcrCorrectionCapture() }],
})
export class OcrModule {}
