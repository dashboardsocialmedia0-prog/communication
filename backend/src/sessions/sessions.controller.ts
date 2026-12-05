import { Body, Controller, Get, Headers, Param, Post, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { SessionStatus } from '@prisma/client';
import { IsOptional, IsString } from 'class-validator';
import { AuthUser, CurrentUser } from '../auth/current-user.decorator';
import { JwtAuthGuard } from '../auth/jwt-auth.guard';
import { SessionsService, UsageMeteringService } from './sessions.service';

class CreateSessionDto {
  @IsOptional()
  @IsString()
  scenarioId?: string;
}

@ApiTags('Sessions')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard)
@Controller('sessions')
export class SessionsController {
  constructor(
    private readonly sessionsService: SessionsService,
    private readonly usageService: UsageMeteringService,
  ) {}

  @Get('usage/today')
  @ApiOperation({ summary: 'Get today daily practice usage and remaining seconds' })
  getTodayUsage(@CurrentUser() user: AuthUser) {
    return this.usageService.getDailyUsage(user.id, user.timezone);
  }

  @Post()
  @ApiOperation({ summary: 'Create a new call session (idempotent)' })
  createSession(
    @CurrentUser() user: AuthUser,
    @Body() dto: CreateSessionDto,
    @Headers('idempotency-key') idempotencyKey?: string,
  ) {
    const key = idempotencyKey || `${user.id}-${Date.now()}`;
    return this.sessionsService.createSession(user.id, user.timezone, dto.scenarioId, key);
  }

  @Post(':id/end')
  @ApiOperation({ summary: 'End an active call session and enqueue analysis' })
  endSession(@CurrentUser() user: AuthUser, @Param('id') id: string) {
    return this.sessionsService.endSession(id, user.id, SessionStatus.COMPLETED, 'user_ended');
  }
}
