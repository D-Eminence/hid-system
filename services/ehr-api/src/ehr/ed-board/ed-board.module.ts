import { Module } from '@nestjs/common';
import { EdBoardController } from './ed-board.controller';
import { EdBoardService } from './ed-board.service';

/** ED-1 (0163, 0164): the emergency department board, behind ED_BOARD_ENABLED. */
@Module({
  controllers: [EdBoardController],
  providers: [EdBoardService],
})
export class EdBoardModule {}
