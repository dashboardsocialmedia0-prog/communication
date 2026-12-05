import { Controller, Get, ParseIntPipe, Query } from '@nestjs/common';
import { ApiOperation, ApiQuery, ApiTags } from '@nestjs/swagger';
import { GeoService } from './geo.service';

@ApiTags('Geo')
@Controller('geo')
export class GeoController {
  constructor(private readonly geoService: GeoService) {}

  @Get('countries')
  @ApiOperation({ summary: 'List all countries' })
  listCountries() {
    return this.geoService.listCountries();
  }

  @Get('states')
  @ApiOperation({ summary: 'List states for a country' })
  @ApiQuery({ name: 'countryId', type: Number, required: true })
  listStates(@Query('countryId', ParseIntPipe) countryId: number) {
    return this.geoService.listStates(countryId);
  }

  @Get('districts')
  @ApiOperation({ summary: 'List districts for a state' })
  @ApiQuery({ name: 'stateId', type: Number, required: true })
  listDistricts(@Query('stateId', ParseIntPipe) stateId: number) {
    return this.geoService.listDistricts(stateId);
  }
}
