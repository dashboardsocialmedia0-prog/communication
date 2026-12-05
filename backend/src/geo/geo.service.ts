import { Injectable } from '@nestjs/common';
import { PrismaService } from '../common/prisma/prisma.service';

@Injectable()
export class GeoService {
  constructor(private readonly prisma: PrismaService) {}

  async listCountries() {
    return this.prisma.country.findMany({
      orderBy: { name: 'asc' },
      select: { id: true, code: true, name: true },
    });
  }

  async listStates(countryId: number) {
    return this.prisma.state.findMany({
      where: { countryId },
      orderBy: { name: 'asc' },
      select: { id: true, countryId: true, code: true, name: true },
    });
  }

  async listDistricts(stateId: number) {
    return this.prisma.district.findMany({
      where: { stateId },
      orderBy: { name: 'asc' },
      select: { id: true, stateId: true, name: true },
    });
  }
}
