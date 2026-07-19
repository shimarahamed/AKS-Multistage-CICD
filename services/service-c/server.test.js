const request = require('supertest');
const app = require('./server');

describe('service-c', () => {
  it('returns service c healthy on /', async () => {
    const res = await request(app).get('/');
    expect(res.statusCode).toBe(200);
    expect(res.body.service).toBe('c');
    expect(res.body.status).toBe('healthy');
  });

  it('liveness probe responds', async () => {
    const res = await request(app).get('/healthz');
    expect(res.statusCode).toBe(200);
  });

  it('readiness probe responds', async () => {
    const res = await request(app).get('/readyz');
    expect(res.statusCode).toBe(200);
  });
});
