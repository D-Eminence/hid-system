import { Body, Controller, type INestApplication, Module, Post, ValidationPipe } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { IsEmail } from 'class-validator';
import { ProblemDetailsFilter } from './problem';
import { RequestFieldsPipe } from './validation';

class AddressDto { @IsEmail() address!: string; }

@Controller()
class AddressController { @Post('address') save(@Body() body: AddressDto): object { return { kept: body.address }; } }

@Module({ controllers: [AddressController] })
class AddressModule {}

describe('a field that the check of an e-mail address cannot even read', () => {
  const applications: INestApplication[] = [];
  const start = async (pipe: ValidationPipe): Promise<(body: string) => Promise<[number, string]>> => {
    const app = await NestFactory.create(AddressModule, { logger: false });
    applications.push(app);
    app.useGlobalPipes(pipe);
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.listen(0, '127.0.0.1');
    return async (body) => {
      const answer = await fetch(`${await app.getUrl()}/address`, { method: 'POST', body, headers: { 'content-type': 'application/json' } });
      return [answer.status, ((await answer.json()) as { code?: string }).code ?? ''];
    };
  };
  const half = (character: string): string => `{"address":"${character}@example.test"}`;

  afterAll(() => Promise.all(applications.map((app) => app.close())));

  it('is a wrong field (400), where the usual pipe makes it a fault of the service', async () => {
    const [ours, usual] = [await start(new RequestFieldsPipe()), await start(new ValidationPipe())];
    for (const body of [half('a\\ud83d'), half('\\ude00a')]) {
      expect(await ours(body)).toEqual([400, 'VALIDATION_FAILED']);
      expect(await usual(body)).toEqual([500, 'INTERNAL_ERROR']);
    }
    expect(await ours(half('someone'))).toEqual([201, '']);
  });

  it('and another error of a check stays what it is', async () => {
    class Failing { get address(): string { return ''; } set address(_value: string) { throw new TypeError('synthetic'); } }
    await expect(new RequestFieldsPipe({ transform: true }).transform({ address: 'x' }, { type: 'body', metatype: Failing }))
      .rejects.toThrow(TypeError);
  });
});
