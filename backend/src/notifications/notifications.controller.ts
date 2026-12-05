import { Body, Controller, Patch, Post, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { IsObject, IsString } from 'class-validator';
import { AuthUser, CurrentUser } from '../auth/current-user.decorator';
import { JwtAuthGuard } from '../auth/jwt-auth.guard';
import { NotificationsService } from './notifications.service';

class RegisterTokenDto {
  @IsString()
  fcmToken: string;

  @IsString()
  platform: string;

  @IsString()
  deviceId: string;
}

class UpdatePrefsDto {
  @IsObject()
  preferences: Record<string, boolean>;
}

@ApiTags('Notifications')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard)
@Controller('notifications')
export class NotificationsController {
  constructor(private readonly notificationsService: NotificationsService) {}

  @Post('token')
  @ApiOperation({ summary: 'Register or refresh device FCM token' })
  registerToken(@CurrentUser() user: AuthUser, @Body() dto: RegisterTokenDto) {
    return this.notificationsService.registerToken(
      user.id,
      dto.fcmToken,
      dto.platform,
      dto.deviceId,
    );
  }

  @Patch('preferences')
  @ApiOperation({ summary: 'Update per-category notification preferences' })
  updatePrefs(@CurrentUser() user: AuthUser, @Body() dto: UpdatePrefsDto) {
    return this.notificationsService.updatePreferences(user.id, dto.preferences);
  }
}
