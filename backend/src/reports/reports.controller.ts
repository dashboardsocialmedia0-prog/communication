import { Controller, Get, NotFoundException, Param, ParseIntPipe, Query, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { AuthUser, CurrentUser } from '../auth/current-user.decorator';
import { JwtAuthGuard } from '../auth/jwt-auth.guard';
import { PrismaService } from '../common/prisma/prisma.service';

@ApiTags('Reports')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard)
@Controller('reports')
export class ReportsController {
  constructor(private readonly prisma: PrismaService) {}

  @Get()
  @ApiOperation({ summary: 'List past conversation reports for the authenticated user' })
  async list(
    @CurrentUser() user: AuthUser,
    @Query('page', new ParseIntPipe({ optional: true })) page = 1,
    @Query('limit', new ParseIntPipe({ optional: true })) limit = 20,
  ) {
    const take = Math.min(50, Math.max(1, limit));
    const skip = (Math.max(1, page) - 1) * take;

    const [items, total] = await Promise.all([
      this.prisma.conversationReport.findMany({
        where: { userId: user.id },
        orderBy: { createdAt: 'desc' },
        skip,
        take,
        include: {
          session: {
            select: {
              id: true,
              durationSeconds: true,
              localDate: true,
              scenario: { select: { title: true, industry: true, initialEmotion: true } },
            },
          },
        },
      }),
      this.prisma.conversationReport.count({ where: { userId: user.id } }),
    ]);

    return { items, pagination: { page, limit: take, total } };
  }

  @Get(':id')
  @ApiOperation({ summary: 'Get detailed conversation report by ID' })
  async getOne(@CurrentUser() user: AuthUser, @Param('id') id: string) {
    const report = await this.prisma.conversationReport.findFirst({
      where: { id, userId: user.id },
      include: {
        session: {
          select: {
            id: true,
            durationSeconds: true,
            userSpeechSeconds: true,
            interruptionCount: true,
            wordsPerMinute: true,
            localDate: true,
            scenario: { select: { title: true, industry: true, initialEmotion: true } },
          },
        },
      },
    });
    if (!report) throw new NotFoundException('Report not found');
    return report;
  }
}
