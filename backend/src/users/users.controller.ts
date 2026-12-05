import { Body, Controller, Delete, Get, Patch, Post, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { IsString } from 'class-validator';
import { AuthUser, CurrentUser } from '../auth/current-user.decorator';
import { JwtAuthGuard } from '../auth/jwt-auth.guard';
import { UsersService } from './users.service';

class UpdateTimezoneDto {
  @IsString()
  timezone: string;
}

@ApiTags('Users')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard)
@Controller('users')
export class UsersController {
  constructor(private readonly usersService: UsersService) {}

  @Get('me')
  @ApiOperation({ summary: 'Get authenticated user profile and own streak' })
  getProfile(@CurrentUser() user: AuthUser) {
    return this.usersService.getProfile(user.id);
  }

  @Post('me/consent')
  @ApiOperation({ summary: 'Record explicit recording and analysis consent' })
  recordConsent(@CurrentUser() user: AuthUser) {
    return this.usersService.recordConsent(user.id);
  }

  @Patch('me/timezone')
  @ApiOperation({ summary: 'Update user IANA timezone' })
  updateTimezone(@CurrentUser() user: AuthUser, @Body() dto: UpdateTimezoneDto) {
    return this.usersService.updateTimezone(user.id, dto.timezone);
  }

  @Get('me/export')
  @ApiOperation({ summary: 'Export all personal data, transcripts, and reports' })
  exportMyData(@CurrentUser() user: AuthUser) {
    return this.usersService.exportMyData(user.id);
  }

  @Delete('me')
  @ApiOperation({ summary: 'Permanently delete user account and all data' })
  deleteMyData(@CurrentUser() user: AuthUser) {
    return this.usersService.deleteMyData(user.id);
  }
}
