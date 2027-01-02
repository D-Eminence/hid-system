import { Logger, NotFoundException } from '@nestjs/common';
import type { ArgumentsHost } from '@nestjs/common';
import type { Response } from 'express';
import type { HidRequest } from './request-context';
import { DomainProblem, ProblemDetailsFilter } from './problem';

// Every answered 5xx, coded or not, is one fixed {"event":"hid.server_problem",...} line on stderr (ECS sends
// stderr to the same CloudWatch log group as stdout), which the CloudWatch metric filter
// `{ $.event = "hid.server_problem" && $.status >= 500 }` counts. Never on stdout, where a verifier script prints its
// one JSON result. A switched-off 503 and a 4xx write nothing, and the line never carries the route, the correlation
// id or the message.
describe('ProblemDetailsFilter server problem line', () => {
  let lines: string[];
  let stdoutLines: string[];
  let write: jest.SpyInstance;
  let stdoutWrite: jest.SpyInstance;
  let logs: jest.SpyInstance[];

  beforeEach(() => {
    lines = [];
    stdoutLines = [];
    write = jest.spyOn(process.stderr, 'write').mockImplementation((chunk: unknown) => {
      lines.push(String(chunk));
      return true;
    });
    stdoutWrite = jest.spyOn(process.stdout, 'write').mockImplementation((chunk: unknown) => {
      stdoutLines.push(String(chunk));
      return true;
    });
    logs = (['error', 'warn', 'log'] as const).map((level) =>
      jest.spyOn(Logger.prototype, level).mockImplementation(() => undefined));
  });
  afterEach(() => {
    write.mockRestore();
    stdoutWrite.mockRestore();
    for (const log of logs) log.mockRestore();
  });

  function answer(exception: unknown): void {
    const request = {
      correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ',
      method: 'GET',
      route: { path: '/patients/:patientId' },
    } as unknown as HidRequest;
    const response = {
      status: jest.fn().mockReturnThis(),
      type: jest.fn().mockReturnThis(),
      json: jest.fn().mockReturnThis(),
      setHeader: jest.fn(),
    } as unknown as Response;
    const host = {
      switchToHttp: () => ({ getRequest: () => request, getResponse: () => response }),
    } as unknown as ArgumentsHost;
    new ProblemDetailsFilter().catch(exception, host);
  }

  const serverProblemLines = () => lines.filter((line) => line.includes('hid.server_problem'));

  it('writes the exact line for a coded 5xx and for an unexpected error', () => {
    answer(new DomainProblem(503, 'PLATFORM_CONTROL_UNAVAILABLE', 'The platform control is unavailable.'));
    answer(new DomainProblem(502, 'UPSTREAM_FAILED', 'The upstream failed for 08031234567.'));
    answer(new Error('Adaeze Okonkwo 12345678901'));
    expect(serverProblemLines()).toEqual([
      '{"event":"hid.server_problem","status":503,"code":"PLATFORM_CONTROL_UNAVAILABLE"}\n',
      '{"event":"hid.server_problem","status":502,"code":"UPSTREAM_FAILED"}\n',
      '{"event":"hid.server_problem","status":500,"code":"INTERNAL_ERROR"}\n',
    ]);
    expect(stdoutLines.filter((line) => line.includes('hid.'))).toEqual([]);
  });

  it('writes nothing for a switched-off 503 or a client error', () => {
    answer(new DomainProblem(503, 'PLATFORM_MAINTENANCE', 'Maintenance.'));
    answer(new DomainProblem(503, 'FEATURE_DISABLED', 'Switched off.'));
    answer(new NotFoundException('missing'));
    answer(new DomainProblem(409, 'CONFLICT', 'Conflict.'));
    expect(serverProblemLines()).toEqual([]);
  });
});
