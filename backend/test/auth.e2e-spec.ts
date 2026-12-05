import { INestApplication, ValidationPipe } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';

/**
 * Full auth integration test (requires running Postgres & Redis via docker-compose).
 * Run with: npm run test:e2e
 */
describe('Auth Flow (e2e)', () => {
  let app: INestApplication;
  const testEmail = `e2e_${Date.now()}@subha.test`;
  const testPhone = `+9199${String(Date.now()).slice(-8)}`;
  let accessToken = '';
  let refreshToken = '';

  beforeAll(async () => {
    const moduleRef = await Test.createTestingModule({
      imports: [AppModule],
    }).compile();

    app = moduleRef.createNestApplication();
    app.setGlobalPrefix('api/v1');
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true }));
    await app.init();
  });

  afterAll(async () => {
    await app.close();
  });

  it('registers, logs in, refreshes, verifies profile, and logs out', async () => {
    const countries = await request(app.getHttpServer()).get('/api/v1/geo/countries').expect(200);
    const countryId = countries.body[0].id;
    const states = await request(app.getHttpServer())
      .get(`/api/v1/geo/states?countryId=${countryId}`)
      .expect(200);
    const stateId = states.body[0].id;
    const districts = await request(app.getHttpServer())
      .get(`/api/v1/geo/districts?stateId=${stateId}`)
      .expect(200);
    const districtId = districts.body[0].id;

    const reg = await request(app.getHttpServer())
      .post('/api/v1/auth/register')
      .send({
        name: 'Integration Tester',
        email: testEmail,
        phone: testPhone,
        dateOfBirth: '1997-04-10',
        countryId,
        stateId,
        districtId,
        password: 'TestPassword@1',
        confirmPassword: 'TestPassword@1',
      })
      .expect(201);

    accessToken = reg.body.accessToken;
    refreshToken = reg.body.refreshToken;

    await request(app.getHttpServer())
      .get('/api/v1/users/me')
      .set('Authorization', `Bearer ${accessToken}`)
      .expect(200);

    const refreshed = await request(app.getHttpServer())
      .post('/api/v1/auth/refresh')
      .send({ refreshToken })
      .expect(200);

    accessToken = refreshed.body.accessToken;
    refreshToken = refreshed.body.refreshToken;

    await request(app.getHttpServer())
      .post('/api/v1/auth/logout')
      .set('Authorization', `Bearer ${accessToken}`)
      .send({ refreshToken })
      .expect(200);
  });
});
