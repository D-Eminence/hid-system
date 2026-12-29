import { DomainProblem } from './common/problem';
import type { DatabaseService } from './database/database.service';
import { HealthController } from './health.controller';

describe('HealthController', () => {
  const database = {
    healthCheck: jest.fn<Promise<void>, []>(),
    requiredSchemaPresent: jest.fn<Promise<boolean>, []>(),
  };
  const controller = new HealthController(database as unknown as DatabaseService);

  beforeEach(() => {
    database.healthCheck.mockReset().mockResolvedValue();
    database.requiredSchemaPresent.mockReset().mockResolvedValue(true);
  });

  it('reports process liveness without probing dependencies', () => {
    expect(controller.live()).toEqual({ status: 'ok' });
    expect(database.healthCheck).not.toHaveBeenCalled();
  });

  it('reports readiness only after PostgreSQL passes', async () => {
    await expect(controller.ready()).resolves.toEqual({ status: 'ready' });
    expect(database.healthCheck).toHaveBeenCalledTimes(1);
    expect(database.requiredSchemaPresent).toHaveBeenCalledTimes(1);
  });

  it('0179 and 0180: is not ready (503 LAB_SCHEMA_NOT_READY) on a database without them, while still live', async () => {
    database.requiredSchemaPresent.mockResolvedValueOnce(false);
    expect(controller.live()).toEqual({ status: 'ok' });
    const refused = await controller.ready().catch((error: unknown) => error);
    expect(refused).toBeInstanceOf(DomainProblem);
    expect((refused as DomainProblem).getStatus()).toBe(503);
    expect((refused as DomainProblem).code).toBe('LAB_SCHEMA_NOT_READY');
  });

  it('fails readiness when PostgreSQL is unavailable', async () => {
    database.healthCheck.mockRejectedValueOnce(new Error('database unavailable'));

    await expect(controller.ready()).rejects.toThrow('database unavailable');
  });
});
