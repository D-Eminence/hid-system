import type { PlatformAdminContext } from '../../common/request-context';
import { resetEnvironmentForTests } from '../../config/environment';
import type { DatabaseService } from '../../database/database.service';
import type { AdminOperationsService } from '../admin-operations.service';
import type { OperationsAwsClients } from './operations-aws';
import { ABNORMALITY_BY_CODE_METRIC, CARD_DEADLINE_MS, FAILURE_CODE, SWEEPS, SystemHealthService, alarmGroup, approvalsDay, jobState }
  from './system-health.service';

const ACCOUNT = '123456789012';
const NOW = new Date();
const minutesAgo = (minutes: number) => new Date(NOW.getTime() - minutes * 60_000);
const context = { correlationId: 'system-health-correlation-0001', actor: { platformPermissions: ['platform.admin.access'] },
  purposeOfUse: 'healthcare-operations' } as unknown as PlatformAdminContext;

type Handler = (input: Record<string, any>) => unknown;
type Handlers = Record<string, Handler>;

function alarm(name: string, state: string, extra: Record<string, unknown> = {}) {
  return { AlarmName: name, StateValue: state, StateUpdatedTimestamp: minutesAgo(5), ...extra };
}
const dims = (values: Record<string, string>) => Object.entries(values).map(([Name, Value]) => ({ Name, Value }));
const lb = { LoadBalancer: 'app/hid-staging-public/abc', TargetGroup: 'targetgroup/hid-staging-gateway/def' };

/** The alarms the Terraform makes, a few of them firing. */
function defaultAlarms() {
  return [
    alarm('hid-production-identity-api-running-tasks', 'OK', { Namespace: 'AWS/ECS', MetricName: 'LiveTaskCount',
      Dimensions: dims({ ClusterName: 'hid-production', ServiceName: 'hid-production-identity-api' }) }),
    alarm('hid-production-ehr-api-running-tasks', 'ALARM', { Namespace: 'AWS/ECS', MetricName: 'LiveTaskCount',
      Dimensions: dims({ ClusterName: 'hid-production', ServiceName: 'hid-production-ehr-api' }) }),
    alarm('hid-staging-identity-api-server-errors', 'OK', { Namespace: 'AWS/ApplicationELB', MetricName: 'HTTPCode_Target_5XX_Count',
      Dimensions: dims({ LoadBalancer: 'app/hid-staging-internal/1', TargetGroup: 'targetgroup/identity/2' }) }),
    alarm('hid-staging-ehr-api-server-errors', 'OK', { Namespace: 'AWS/ApplicationELB', MetricName: 'HTTPCode_Target_5XX_Count',
      Dimensions: dims({ LoadBalancer: 'app/hid-staging-internal/1', TargetGroup: 'targetgroup/ehr/3' }) }),
    alarm('hid-staging-gateway-server-error-rate', 'OK', { Metrics: [
      { Id: 'rate', Expression: 'IF(...)' },
      { Id: 'target_errors', MetricStat: { Metric: { Namespace: 'AWS/ApplicationELB', MetricName: 'HTTPCode_Target_5XX_Count',
        Dimensions: dims(lb) }, Period: 300, Stat: 'Sum' } },
      { Id: 'edge_errors', MetricStat: { Metric: { Namespace: 'AWS/ApplicationELB', MetricName: 'HTTPCode_ELB_5XX_Count',
        Dimensions: dims({ LoadBalancer: lb.LoadBalancer }) }, Period: 300, Stat: 'Sum' } },
      { Id: 'requests', MetricStat: { Metric: { Namespace: 'AWS/ApplicationELB', MetricName: 'RequestCount',
        Dimensions: dims({ LoadBalancer: lb.LoadBalancer }) }, Period: 300, Stat: 'Sum' } },
    ] }),
    alarm('hid-staging-database-cpu', 'OK', { Namespace: 'AWS/RDS', MetricName: 'CPUUtilization',
      Dimensions: dims({ DBInstanceIdentifier: 'hid-staging-postgres' }) }),
    alarm('hid-staging-document-scan-oldest-pending', 'OK', { Namespace: 'HID/DocumentScanning', MetricName: 'OldestPendingScanSeconds',
      Dimensions: dims({ Environment: 'staging' }) }),
    alarm('hid-staging-notification-dead-letters', 'ALARM'),
    alarm('hid-staging-abnormalities', 'OK', { Namespace: 'HID/staging/Ops', MetricName: 'Abnormalities' }),
    ...SWEEPS.flatMap((sweep, index) => [
      alarm(`hid-staging-${sweep}-missed`, index === 1 ? 'ALARM' : 'OK', { Namespace: 'HID/staging/Ops', MetricName: 'SweepCompleted',
        Dimensions: dims({ Sweep: sweep }) }),
      alarm(`hid-staging-${sweep}-failing`, index === 2 ? 'ALARM' : 'OK', { Namespace: 'HID/staging/Ops', MetricName: 'SweepFailures',
        Dimensions: dims({ Sweep: sweep }) }),
    ]),
  ];
}

function metricValue(query: Record<string, any>): Array<[Date, number]> {
  const metric = query.MetricStat.Metric;
  const dimension = (name: string) => metric.Dimensions.find((item: { Name: string }) => item.Name === name)?.Value;
  switch (metric.MetricName) {
    case 'HTTPCode_Target_5XX_Count':
      if (dimension('TargetGroup') === 'targetgroup/identity/2') return [[minutesAgo(60), 3], [minutesAgo(120), 4]];
      if (dimension('TargetGroup') === lb.TargetGroup) return [[minutesAgo(60), 6]];
      return [];
    case 'HTTPCode_ELB_5XX_Count': return [[minutesAgo(60), 4]];
    case 'RequestCount': return [[minutesAgo(60), 400], [minutesAgo(120), 600]];
    case 'SweepCompleted':
      return dimension('Sweep') === 'consultation-draft-sweep' ? [[minutesAgo(5), 0], [minutesAgo(10), 1], [minutesAgo(15), 1]] : [];
    case 'CPUUtilization': return [[minutesAgo(1), 12.345], [minutesAgo(2), 80]];
    case 'FreeStorageSpace': return [[minutesAgo(1), 53.5 * 1024 ** 3]];
    case 'DatabaseConnections': return [[minutesAgo(1), 17]];
    case 'ThreatsFound': return [[minutesAgo(60), 1], [minutesAgo(600), 1]];
    case 'ReconcileExhausted': return [[minutesAgo(10), 2], [minutesAgo(25), 3]];
    case 'PendingScans': return [[minutesAgo(10), 3], [minutesAgo(25), 5]];
    case 'OldestPendingScanSeconds': return [[minutesAgo(10), 1200]];
    // The one abnormalities metric (8 in 24 hours) and its per-code companion (7 of them with a code).
    case 'Abnormalities': return [[minutesAgo(60), 5], [minutesAgo(120), 3]];
    case 'AbnormalitiesByCode': {
      const code = dimension('Code');
      if (code === 'NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE') return [[minutesAgo(60), 3], [minutesAgo(180), 1]];
      if (code === 'PATIENT_RECIPIENT_LOOKUP_FAILED') return [[minutesAgo(60), 2]];
      if (code === 'not a code') return [[minutesAgo(60), 1]];
      return [];
    }
    default: return [];
  }
}

const receipts = [
  { Key: 'production/releases/backend-100-1-0123456789abcdef/started.json', LastModified: minutesAgo(300) },
  { Key: 'production/releases/backend-100-1-0123456789abcdef/complete.json', LastModified: minutesAgo(290) },
  { Key: 'production/releases/backend-100-1-0123456789abcdef/intent-identity-api.json', LastModified: minutesAgo(295) },
  { Key: 'production/releases/backend-90-1-aaaaaaaaaaaaaaaa/failed.json', LastModified: minutesAgo(900) },
  { Key: 'production/releases/frontend-200-2-fedcba9876543210/started.json', LastModified: minutesAgo(30) },
  { Key: 'production/releases/frontend-190-1-bbbbbbbbbbbbbbbb/complete.json', LastModified: minutesAgo(600) },
  { Key: 'production/releases/not-a-release/started.json', LastModified: minutesAgo(1) },
];

/** ListObjectsV2 over a list of objects as S3 answers it: by prefix, rolled up at the delimiter, in pages. */
function listing(objects: Array<{ Key: string; LastModified: Date }>, pageSize = 1000) {
  return (input: Record<string, any>) => {
    const matching = objects.filter((object) => object.Key.startsWith(input.Prefix ?? '')).sort((a, b) => a.Key.localeCompare(b.Key));
    const entries: Array<{ key: string; object?: { Key: string; LastModified: Date } }> = [];
    for (const object of matching) {
      const rest = object.Key.slice((input.Prefix ?? '').length);
      const cut = input.Delimiter ? rest.indexOf(input.Delimiter) : -1;
      const key = cut >= 0 ? object.Key.slice(0, (input.Prefix ?? '').length + cut + 1) : object.Key;
      if (cut >= 0 && entries.some((entry) => entry.key === key)) continue;
      entries.push(cut >= 0 ? { key } : { key, object });
    }
    const size = Math.min(pageSize, input.MaxKeys ?? 1000);
    const offset = input.ContinuationToken ? Number(input.ContinuationToken) : 0;
    const page = entries.slice(offset, offset + size);
    const truncated = offset + size < entries.length;
    return { Contents: page.flatMap((entry) => entry.object ? [entry.object] : []),
      CommonPrefixes: page.flatMap((entry) => entry.object ? [] : [{ Prefix: entry.key }]),
      IsTruncated: truncated, NextContinuationToken: truncated ? String(offset + size) : undefined };
  };
}

/** The AbnormalitiesByCode metrics ListMetrics knows: one per code seen in two weeks (and one with another dimension). */
const abnormalityMetrics = ['NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE', 'PATIENT_RECIPIENT_LOOKUP_FAILED', 'not a code',
  'SEEN_LAST_WEEK_ONLY'].map((code) => ({ Namespace: 'HID/staging/Ops', MetricName: ABNORMALITY_BY_CODE_METRIC,
  Dimensions: dims({ Code: code }) })).concat([{ Namespace: 'HID/staging/Ops', MetricName: ABNORMALITY_BY_CODE_METRIC,
  Dimensions: dims({ Code: 'EXTRA_DIMENSION', Service: 'identity-api' }) }]);

const rescan = { status: 'clean', generatedAt: minutesAgo(120).toISOString(), scannedCount: 13, notScannedCount: 0,
  grypeDbBuilt: minutesAgo(600).toISOString(), approvalsExpireAt: '2026-12-12', findingsHigh: 0, findingsCritical: 0 };

function defaultHandlers(): Handlers {
  return {
    DescribeAlarmsCommand: (input) => ({ MetricAlarms: defaultAlarms().filter((item) => item.AlarmName.startsWith(input.AlarmNamePrefix)
     ), CompositeAlarms: [] }),
    GetMetricDataCommand: (input) => ({ MetricDataResults: input.MetricDataQueries.map((query: Record<string, any>) => {
      const points = metricValue(query);
      return { Id: query.Id, Timestamps: points.map(([at]) => at), Values: points.map(([, value]) => value) };
    }) }),
    DescribeServicesCommand: (input) => ({ services: input.services.map((name: string) => ({ serviceName: name,
      runningCount: name.endsWith('ehr-api') ? 0 : 2, desiredCount: 2 })) }),
    ListBackupJobsCommand: () => ({ BackupJobs: [
      { State: 'COMPLETED', CreationDate: minutesAgo(1500), CompletionDate: minutesAgo(1440) },
      { State: 'FAILED', CreationDate: minutesAgo(100), CompletionDate: minutesAgo(90) },
    ] }),
    ListObjectsV2Command: listing(receipts),
    ListMetricsCommand: (input) => ({ Metrics: input.Namespace === 'HID/staging/Ops' && input.MetricName === ABNORMALITY_BY_CODE_METRIC
      ? abnormalityMetrics : [] }),
    GetObjectCommand: (input) => ({ Body: { transformToString: async () => JSON.stringify({ status: 'success',
      candidate: { operation: input.Key.includes('backend-100') ? 'rollback' : 'deploy', source_commit: 'abc' } }) } }),
    GetParameterCommand: () => ({ Parameter: { Value: JSON.stringify(rescan) } }),
    DescribeBudgetsCommand: () => ({ Budgets: [
      { BudgetName: 'small', BudgetType: 'COST', TimeUnit: 'MONTHLY', BudgetLimit: { Amount: '50', Unit: 'USD' },
        CalculatedSpend: { ActualSpend: { Amount: '10', Unit: 'USD' } } },
      { BudgetName: 'hid-monthly', BudgetType: 'COST', TimeUnit: 'MONTHLY', BudgetLimit: { Amount: '400.0', Unit: 'USD' },
        CalculatedSpend: { ActualSpend: { Amount: '123.456', Unit: 'USD' }, ForecastedSpend: { Amount: '389.1', Unit: 'USD' } } },
    ] }),
  };
}

function setup(overrides: Handlers = {}, options: { database?: jest.Mock; events?: jest.Mock } = {}) {
  const handlers = { ...defaultHandlers(), ...overrides };
  const send = jest.fn(async (command: { constructor: { name: string }; input: Record<string, any> },
    _options?: { abortSignal?: AbortSignal }) => {
    const handler = handlers[command.constructor.name];
    if (!handler) throw new Error(`unexpected ${command.constructor.name}`);
    return handler(command.input);
  });
  const client = { send };
  const aws = { cloudwatch: client, ecs: client, ssm: client, s3: client, backup: client, budgets: client, sts: client,
    account: jest.fn(async () => ACCOUNT), region: () => 'eu-west-1' } as unknown as OperationsAwsClients;
  const query = options.database ?? jest.fn(async () => ({ rows: [{ code: 'PROVIDER_REJECTED', failures: '3' },
    { code: 'UNSPECIFIED', failures: '1' }] }));
  const database = { withPlatformTransaction: jest.fn(async (_context: unknown, run: (client: unknown) => unknown) => run({ query })) };
  const operations = { eventCounts: options.events ?? jest.fn(async () => ({ ok: true, pending: 4, retrying: 1, failedTerminal: 2 })) };
  const service = new SystemHealthService(database as unknown as DatabaseService, aws,
    operations as unknown as AdminOperationsService);
  return { service, send, query, database, operations, aws };
}

const commands = (send: jest.Mock, name: string) => send.mock.calls.filter(([command]) => command.constructor.name === name);

describe('SystemHealthService', () => {
  beforeEach(() => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost:5432/test', CORS_ORIGINS: 'http://localhost:3000',
      AUTH_MODE: 'local', AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
    });
    for (const name of ['OPS_HEALTH_ALARM_PREFIXES', 'OPS_HEALTH_BACKUP_VAULT', 'OPS_HEALTH_RESCAN_PARAMETER', 'OPS_HEALTH_RELEASE_BUCKET',
      'OPS_HEALTH_RELEASE_PREFIX', 'OPS_HEALTH_BUDGET_NAME']) delete process.env[name];
    resetEnvironmentForTests();
  });
  afterEach(() => resetEnvironmentForTests());

  it('answers every card from AWS and the database, counts and states only', async () => {
    const { service, send, query, database } = setup();
    const health = await service.health(context);
    expect(health.alarms).toEqual({ state: 'ok', data: { firingCount: 4, okCount: health.alarms.state === 'ok'
      ? health.alarms.data.okCount : -1, firing: expect.arrayContaining([
      { name: 'hid-production-ehr-api-running-tasks', group: 'services', since: minutesAgo(5).toISOString() },
      { name: 'hid-staging-notification-dead-letters', group: 'messages', since: minutesAgo(5).toISOString() },
      { name: 'hid-staging-appointment-reminder-sweep-missed', group: 'jobs', since: minutesAgo(5).toISOString() },
      { name: 'hid-staging-outreach-retention-sweep-failing', group: 'jobs', since: minutesAgo(5).toISOString() },
    ]) } });
    expect(health.alarms.state === 'ok' && health.alarms.data.okCount).toBe(defaultAlarms().length - 4);
    expect(health.services).toEqual({ state: 'ok', data: { items: [
      { name: 'ehr-api', running: 0, desired: 2 }, { name: 'identity-api', running: 2, desired: 2 },
    ] } });
    expect(commands(send, 'DescribeServicesCommand')[0]![0].input).toEqual({ cluster: 'hid-production',
      services: ['hid-production-ehr-api', 'hid-production-identity-api'] });
    expect(health.errors).toEqual({ state: 'ok', data: { windowHours: 24, byService: [
      { service: 'identity-api', serverErrors: 7 }, { service: 'ehr-api', serverErrors: 0 },
    ], gatewayErrorRatePct: 1 } });
    expect(health.messages).toEqual({ state: 'ok', data: { failed24h: 4, byCode: [{ code: 'PROVIDER_REJECTED', count: 3 },
      { code: 'UNSPECIFIED', count: 1 }] } });
    expect(query).toHaveBeenCalledWith(expect.stringContaining('identity.admin_message_failures($1)'), [24]);
    expect(database.withPlatformTransaction).toHaveBeenCalledWith(context, expect.any(Function), { readOnly: true });
    expect(health.events).toEqual({ state: 'ok', data: { pending: 4, retrying: 1, failedTerminal: 2 } });
    expect(health.jobs).toEqual({ state: 'ok', data: { items: [
      { name: 'consultation-draft-sweep', lastCompletedAt: minutesAgo(10).toISOString(), state: 'ok' },
      { name: 'appointment-reminder-sweep', lastCompletedAt: null, state: 'late' },
      { name: 'outreach-retention-sweep', lastCompletedAt: null, state: 'failing' },
      { name: 'patient-lifecycle-sweep', lastCompletedAt: null, state: 'ok' },
      { name: 'verification-quota-prune', lastCompletedAt: null, state: 'ok' },
    ] } });
    expect(health.database).toEqual({ state: 'ok', data: { cpuPct: 12.3, freeStorageGiB: 53.5, connections: 17 } });
    expect(health.backups).toEqual({ state: 'ok', data: { lastJobAt: minutesAgo(90).toISOString(), lastState: 'FAILED' } });
    expect(commands(send, 'ListBackupJobsCommand')[0]![0].input).toMatchObject({ ByBackupVaultName: 'hid-staging-backup' });
    expect(health.documentScanning).toEqual({ state: 'ok', data: { pending: 3, threatsFound: 2, needsPerson: 2 } });
    expect(health.release).toEqual({ state: 'ok', data: {
      backend: { releaseId: 'backend-100-1-0123456789abcdef', status: 'rolled_back', at: minutesAgo(290).toISOString() },
      website: { releaseId: 'frontend-200-2-fedcba9876543210', status: 'in_progress', at: minutesAgo(30).toISOString() },
    } });
    // Release ids per kind (one prefix per release), then only the newest release's receipts.
    expect(commands(send, 'ListObjectsV2Command').map(([command]) => command.input)).toEqual(expect.arrayContaining([
      { Bucket: `hid-staging-releases-${ACCOUNT}-eu-west-1`, Prefix: 'production/releases/backend-', Delimiter: '/',
        ContinuationToken: undefined, ExpectedBucketOwner: ACCOUNT },
      { Bucket: `hid-staging-releases-${ACCOUNT}-eu-west-1`, Prefix: 'production/releases/frontend-', Delimiter: '/',
        ContinuationToken: undefined, ExpectedBucketOwner: ACCOUNT },
      { Bucket: `hid-staging-releases-${ACCOUNT}-eu-west-1`, Prefix: 'production/releases/backend-100-1-0123456789abcdef/',
        MaxKeys: 100, ExpectedBucketOwner: ACCOUNT },
    ]));
    expect(commands(send, 'ListObjectsV2Command')).toHaveLength(4);
    expect(health.abnormalities).toEqual({ state: 'ok', data: { windowHours: 24, total: 8, byCode: [
      { code: 'NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE', count: 4 }, { code: 'PATIENT_RECIPIENT_LOOKUP_FAILED', count: 2 },
      { code: 'UNSPECIFIED', count: 2 },
    ] } });
    // The codes come from CloudWatch metrics only: ListMetrics in the alarm's namespace, then one GetMetricData for the
    // alarm's own metric (the total) and each code; no CloudWatch Logs call.
    expect(commands(send, 'ListMetricsCommand').map(([command]) => command.input)).toEqual([
      { Namespace: 'HID/staging/Ops', MetricName: 'AbnormalitiesByCode', NextToken: undefined }]);
    const abnormalityRead = commands(send, 'GetMetricDataCommand').map(([command]) => command.input)
      .find((input) => input.MetricDataQueries.some((query: any) => query.MetricStat.Metric.MetricName === 'AbnormalitiesByCode'));
    expect(abnormalityRead.MetricDataQueries.map((query: any) => [query.Id, query.MetricStat.Metric.MetricName,
      query.MetricStat.Metric.Dimensions, query.MetricStat.Stat, query.MetricStat.Period])).toEqual([
      ['total', 'Abnormalities', [], 'Sum', 3600],
      ['c0', 'AbnormalitiesByCode', [{ Name: 'Code', Value: 'NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE' }], 'Sum', 3600],
      ['c1', 'AbnormalitiesByCode', [{ Name: 'Code', Value: 'PATIENT_RECIPIENT_LOOKUP_FAILED' }], 'Sum', 3600],
      ['c2', 'AbnormalitiesByCode', [{ Name: 'Code', Value: 'SEEN_LAST_WEEK_ONLY' }], 'Sum', 3600],
      ['c3', 'AbnormalitiesByCode', [{ Name: 'Code', Value: 'not a code' }], 'Sum', 3600],
    ]);
    expect(abnormalityRead.EndTime.getTime() - abnormalityRead.StartTime.getTime()).toBe(24 * 3_600_000);
    expect(send.mock.calls.map(([command]) => command.constructor.name)).not.toEqual(expect.arrayContaining([
      expect.stringMatching(/Query|MetricFilter|LogGroup/)]));
    expect(health.securityScan).toEqual({ state: 'ok', data: { ...rescan, generatedAt: rescan.generatedAt } });
    expect(commands(send, 'GetParameterCommand')[0]![0].input).toEqual({ Name: '/hid/production/ops/daily-image-rescan' });
    expect(health.cost).toEqual({ state: 'ok', data: { monthToDateUsd: 123.46, budgetUsd: 400, forecastUsd: 389.1 } });
    expect(Date.parse(health.generatedAt)).not.toBeNaN();
    // Prefixes: both legacy names are read.
    expect(commands(send, 'DescribeAlarmsCommand').map(([command]) => command.input.AlarmNamePrefix))
      .toEqual(['hid-staging-', 'hid-production-']);
    // No correlation id, account id or upstream text reaches the answer.
    const text = JSON.stringify(health);
    expect(text).not.toContain(context.correlationId);
    expect(text).not.toContain(ACCOUNT);
  });

  it('keeps the snapshot for 60 seconds and the cost for an hour', async () => {
    jest.useFakeTimers({ now: NOW });
    try {
      const { service, send } = setup();
      await service.health(context);
      await service.health(context);
      expect(commands(send, 'DescribeAlarmsCommand')).toHaveLength(2);
      jest.setSystemTime(new Date(NOW.getTime() + 61_000));
      await service.health(context);
      expect(commands(send, 'DescribeAlarmsCommand')).toHaveLength(4);
      expect(commands(send, 'DescribeBudgetsCommand')).toHaveLength(1);
      jest.setSystemTime(new Date(NOW.getTime() + 3_601_000));
      await service.health(context);
      expect(commands(send, 'DescribeBudgetsCommand')).toHaveLength(2);
    } finally { jest.useRealTimers(); }
  });

  it('does not keep a cost card that could not be read', async () => {
    let calls = 0;
    const { service, send } = setup({ DescribeBudgetsCommand: () => {
      calls += 1;
      if (calls === 1) throw Object.assign(new Error('x'), { name: 'ThrottlingException' });
      return { Budgets: [{ BudgetName: 'b', BudgetType: 'COST', TimeUnit: 'MONTHLY', BudgetLimit: { Amount: '400', Unit: 'USD' },
        CalculatedSpend: { ActualSpend: { Amount: '1', Unit: 'USD' } } }] };
    } });
    jest.useFakeTimers({ now: NOW });
    try {
      expect((await service.health(context)).cost).toEqual({ state: 'unavailable', reason: 'AWS_THROTTLED' });
      jest.setSystemTime(new Date(NOW.getTime() + 61_000));
      expect((await service.health(context)).cost).toEqual({ state: 'ok', data: { monthToDateUsd: 1, budgetUsd: 400,
        forecastUsd: null } });
      expect(commands(send, 'DescribeBudgetsCommand')).toHaveLength(2);
    } finally { jest.useRealTimers(); }
  });

  it('answers each card on its own when the alarms cannot be read', async () => {
    const denied = Object.assign(new Error('User: arn:aws:sts::123456789012:assumed-role/x is not authorized'),
      { name: 'AccessDeniedException' });
    const { service } = setup({ DescribeAlarmsCommand: () => { throw denied; } });
    const health = await service.health(context);
    expect(health.alarms).toEqual({ state: 'unavailable', reason: 'AWS_ACCESS_DENIED' });
    for (const card of ['services', 'errors', 'jobs', 'database', 'documentScanning', 'abnormalities'] as const) {
      expect(health[card]).toEqual({ state: 'unavailable', reason: 'ALARMS_UNAVAILABLE' });
    }
    for (const card of ['messages', 'events', 'backups', 'release', 'securityScan', 'cost'] as const) {
      expect(health[card].state).toBe('ok');
    }
    expect(JSON.stringify(health)).not.toContain('arn:aws');
  });

  it('says which cards have no alarms to read from yet', async () => {
    const { service } = setup({ DescribeAlarmsCommand: () => ({ MetricAlarms: [] }) });
    const health = await service.health(context);
    expect(health.alarms).toEqual({ state: 'ok', data: { firingCount: 0, okCount: 0, firing: [] } });
    expect(health.services).toEqual({ state: 'unavailable', reason: 'NO_SERVICE_ALARMS' });
    expect(health.errors).toEqual({ state: 'unavailable', reason: 'NO_ERROR_ALARMS' });
    expect(health.jobs).toEqual({ state: 'unavailable', reason: 'NO_JOB_ALARMS' });
    expect(health.database).toEqual({ state: 'unavailable', reason: 'NO_DATABASE_ALARMS' });
    expect(health.documentScanning).toEqual({ state: 'unavailable', reason: 'NO_DOCUMENT_SCAN_ALARMS' });
    expect(health.abnormalities).toEqual({ state: 'unavailable', reason: 'NO_ABNORMALITY_ALARM' });
  });

  it('documentScanning: before the bridge publishes PendingScans, none waiting is 0 and a waiting document is not a count', async () => {
    const values = (pending: Array<[Date, number]>, oldest: Array<[Date, number]>) => (input: Record<string, any>) => ({
      MetricDataResults: input.MetricDataQueries.map((query: Record<string, any>) => {
        const name = query.MetricStat.Metric.MetricName;
        const points = name === 'PendingScans' ? pending : name === 'OldestPendingScanSeconds' ? oldest : metricValue(query);
        return { Id: query.Id, Timestamps: points.map(([at]) => at), Values: points.map(([, value]) => value) };
      }) });
    const none = setup({ GetMetricDataCommand: values([], [[minutesAgo(10), 0]]) });
    expect((await none.service.health(context)).documentScanning).toMatchObject({ state: 'ok', data: { pending: 0 } });
    const waiting = setup({ GetMetricDataCommand: values([], [[minutesAgo(10), 1800]]) });
    expect((await waiting.service.health(context)).documentScanning).toMatchObject({ state: 'ok', data: { pending: null } });
    const listed = setup({ GetMetricDataCommand: values([[minutesAgo(10), 0]], [[minutesAgo(10), 0]]) });
    expect((await listed.service.health(context)).documentScanning).toMatchObject({ state: 'ok', data: { pending: 0 } });
  });

  it('jobs: the five sweeps the backend names, and a sweep Terraform made no alarm for is off, not late', async () => {
    expect([...SWEEPS]).toEqual(['consultation-draft-sweep', 'appointment-reminder-sweep', 'outreach-retention-sweep',
      'patient-lifecycle-sweep', 'verification-quota-prune']);
    // Appointments off: Terraform leaves out appointment-reminder-sweep's two alarms.
    const appointmentsOff = setup({ DescribeAlarmsCommand: (input) => ({ MetricAlarms: defaultAlarms()
      .filter((item) => item.AlarmName.startsWith(input.AlarmNamePrefix) && !item.AlarmName.includes('appointment-reminder-sweep')),
    CompositeAlarms: [] }) });
    expect((await appointmentsOff.service.health(context)).jobs).toEqual({ state: 'ok', data: { items: [
      { name: 'consultation-draft-sweep', lastCompletedAt: minutesAgo(10).toISOString(), state: 'ok' },
      { name: 'appointment-reminder-sweep', lastCompletedAt: null, state: 'off' },
      { name: 'outreach-retention-sweep', lastCompletedAt: null, state: 'failing' },
      { name: 'patient-lifecycle-sweep', lastCompletedAt: null, state: 'ok' },
      { name: 'verification-quota-prune', lastCompletedAt: null, state: 'ok' },
    ] } });
    expect(jobState(undefined, undefined)).toBe('off');
    expect(jobState({ state: 'OK' }, { state: 'OK' })).toBe('ok');
    expect(jobState({ state: 'INSUFFICIENT_DATA' }, { state: 'OK' })).toBe('ok');
    expect(jobState({ state: 'ALARM' }, { state: 'OK' })).toBe('late');
    expect(jobState({ state: 'ALARM' }, { state: 'ALARM' })).toBe('failing');
    expect(jobState(undefined, { state: 'OK' })).toBe('late');
    expect(jobState({ state: 'OK' }, undefined)).toBe('ok');
  });

  it('messages and abnormalities: codes of up to 80 characters are kept, a longer or malformed one is UNSPECIFIED', async () => {
    const longest = `A${'B'.repeat(79)}`;
    const tooLong = `A${'B'.repeat(80)}`;
    expect(FAILURE_CODE.test(longest)).toBe(true);
    expect(FAILURE_CODE.test(tooLong)).toBe(false);
    expect(FAILURE_CODE.test('A')).toBe(false);
    expect(FAILURE_CODE.test('lower_case')).toBe(false);
    const database = jest.fn(async () => ({ rows: [{ code: longest, failures: '2' }, { code: tooLong, failures: '3' },
      { code: 'UNSPECIFIED', failures: '1' }, { code: 'PROVIDER_REJECTED', failures: 'not a number' }] }));
    const { service } = setup({
      ListMetricsCommand: () => ({ Metrics: ['C'.repeat(70), tooLong].map((code) => ({ Namespace: 'HID/staging/Ops',
        MetricName: ABNORMALITY_BY_CODE_METRIC, Dimensions: dims({ Code: code }) })) }),
      GetMetricDataCommand: (input) => ({ MetricDataResults: input.MetricDataQueries.map((query: Record<string, any>) => {
        const metric = query.MetricStat.Metric;
        const code = metric.Dimensions[0]?.Value;
        const points: Array<[Date, number]> = metric.MetricName === 'Abnormalities' ? [[minutesAgo(30), 6]]
          : metric.MetricName === ABNORMALITY_BY_CODE_METRIC ? [[minutesAgo(30), code === tooLong ? 1 : 5]] : metricValue(query);
        return { Id: query.Id, Timestamps: points.map(([at]) => at), Values: points.map(([, value]) => value) };
      }) }),
    }, { database });
    const health = await service.health(context);
    expect(health.messages).toEqual({ state: 'ok', data: { failed24h: 6, byCode: [{ code: longest, count: 2 },
      { code: 'UNSPECIFIED', count: 4 }] } });
    expect(health.abnormalities).toEqual({ state: 'ok', data: { windowHours: 24, total: 6, byCode: [
      { code: 'C'.repeat(70), count: 5 }, { code: 'UNSPECIFIED', count: 1 }] } });
  });

  it('securityScan: approvalsExpireAt is the contract date, or the UTC date of an ISO instant, else null', async () => {
    expect(approvalsDay('2026-12-20')).toBe('2026-12-20');
    expect(approvalsDay('2026-12-20T00:00:00.000Z')).toBe('2026-12-20');
    expect(approvalsDay('2026-12-20T23:30:00-05:00')).toBe('2026-12-21');
    expect(approvalsDay('2026-12-20T10:15Z')).toBe('2026-12-20');
    expect(approvalsDay(null)).toBeNull();
    expect(approvalsDay(undefined)).toBeNull();
    expect(approvalsDay(20261220)).toBeNull();
    expect(approvalsDay('2026-02-30')).toBeNull();
    expect(approvalsDay('2026-12-20 garbage')).toBeNull();
    expect(approvalsDay('2026-12-20T10:15:00')).toBeNull();
    expect(approvalsDay('in two weeks')).toBeNull();
    for (const [stored, read] of [['2026-12-20T00:00:00.000Z', '2026-12-20'], [null, null], ['soon', null]] as const) {
      const { service } = setup({ GetParameterCommand: () => ({ Parameter: { Value: JSON.stringify({ ...rescan,
        approvalsExpireAt: stored }) } }) });
      expect((await service.health(context)).securityScan).toMatchObject({ state: 'ok', data: { approvalsExpireAt: read } });
    }
  });

  it('abnormalities: none seen is zero, a total no code explains is UNSPECIFIED, read again every snapshot', async () => {
    const quiet = setup({ ListMetricsCommand: () => ({ Metrics: [] }), GetMetricDataCommand: (input) => ({
      MetricDataResults: input.MetricDataQueries.map((query: Record<string, any>) => ({ Id: query.Id,
        Timestamps: [], Values: [] })) }) });
    expect((await quiet.service.health(context)).abnormalities).toEqual({ state: 'ok', data: { windowHours: 24, total: 0,
      byCode: [] } });
    // Before the per-code metric filter is applied, the alarm's metric still gives the total.
    const uncoded = setup({ ListMetricsCommand: () => ({ Metrics: [] }) });
    expect((await uncoded.service.health(context)).abnormalities).toEqual({ state: 'ok', data: { windowHours: 24, total: 8,
      byCode: [{ code: 'UNSPECIFIED', count: 8 }] } });
    const denied = setup({ ListMetricsCommand: () => { throw Object.assign(new Error('x'), { name: 'AccessDenied' }); } });
    expect((await denied.service.health(context)).abnormalities).toEqual({ state: 'unavailable', reason: 'AWS_ACCESS_DENIED' });
    jest.useFakeTimers({ now: NOW });
    try {
      // No reading is kept beyond the 60-second snapshot, and a failed one is not kept at all.
      let calls = 0;
      const flaky = setup({ ListMetricsCommand: () => {
        calls += 1;
        if (calls === 1) throw Object.assign(new Error('x'), { name: 'ThrottlingException' });
        return { Metrics: abnormalityMetrics };
      } });
      expect((await flaky.service.health(context)).abnormalities).toEqual({ state: 'unavailable', reason: 'AWS_THROTTLED' });
      jest.setSystemTime(new Date(NOW.getTime() + 61_000));
      expect((await flaky.service.health(context)).abnormalities).toMatchObject({ state: 'ok', data: { total: 8 } });
      jest.setSystemTime(new Date(NOW.getTime() + 122_000));
      await flaky.service.health(context);
      expect(commands(flaky.send, 'ListMetricsCommand')).toHaveLength(3);
    } finally { jest.useRealTimers(); }
  });

  it('gives every card its own deadline: a call that never answers makes its cards TIMEOUT, not the route', async () => {
    jest.useFakeTimers({ now: NOW });
    try {
      const signals: AbortSignal[] = [];
      const never = (input: Record<string, any>, signal?: AbortSignal) => {
        if (signal) signals.push(signal);
        return new Promise(() => undefined);
      };
      // CloudWatch hangs for the alarms; SSM hangs for the security scan; everything else answers.
      const { service, send } = setup();
      const answer = send.getMockImplementation()!;
      send.mockImplementation(async (command, options) => (['DescribeAlarmsCommand', 'GetParameterCommand']
        .includes(command.constructor.name) ? never(command.input, options?.abortSignal) : answer(command, options)));
      let settled = false;
      const reading = service.health(context).then((health) => { settled = true; return health; });
      await jest.advanceTimersByTimeAsync(CARD_DEADLINE_MS - 1);
      expect(settled).toBe(false);
      await jest.advanceTimersByTimeAsync(1);
      const health = await reading;
      expect(CARD_DEADLINE_MS).toBeLessThanOrEqual(10_000);
      for (const card of ['alarms', 'services', 'errors', 'jobs', 'database', 'documentScanning', 'abnormalities',
        'securityScan'] as const) {
        expect([card, health[card]]).toEqual([card, { state: 'unavailable', reason: expect.stringMatching(/^(TIMEOUT|ALARMS_UNAVAILABLE)$/) }]);
      }
      expect(health.alarms).toEqual({ state: 'unavailable', reason: 'TIMEOUT' });
      expect(health.securityScan).toEqual({ state: 'unavailable', reason: 'TIMEOUT' });
      for (const card of ['messages', 'events', 'backups', 'release', 'cost'] as const) expect(health[card].state).toBe('ok');
      // The hanging calls were given a signal, and it was aborted at the deadline.
      expect(signals.length).toBeGreaterThanOrEqual(2);
      expect(signals.every((signal) => signal.aborted)).toBe(true);
    } finally { jest.useRealTimers(); }
  });

  it('a card that is slow after the alarms answer still answers TIMEOUT at its own deadline', async () => {
    jest.useFakeTimers({ now: NOW });
    try {
      const { service, send } = setup();
      const answer = send.getMockImplementation()!;
      send.mockImplementation(async (command, options) => command.constructor.name === 'ListMetricsCommand'
        ? new Promise(() => undefined) : answer(command, options));
      const reading = service.health(context);
      await jest.advanceTimersByTimeAsync(CARD_DEADLINE_MS);
      const health = await reading;
      expect(health.abnormalities).toEqual({ state: 'unavailable', reason: 'TIMEOUT' });
      for (const card of ['alarms', 'services', 'errors', 'jobs', 'database', 'documentScanning', 'messages', 'events', 'backups',
        'release', 'securityScan', 'cost'] as const) expect(health[card].state).toBe('ok');
    } finally { jest.useRealTimers(); }
  });

  it.each([
    ['the count function refuses', '42501', 'DATABASE_PERMISSION_DENIED'],
    ['0165 is not applied', '42883', 'DATABASE_NOT_MIGRATED'],
    ['the database is unreachable', '08006', 'DATABASE_UNAVAILABLE'],
    ['the database stops', '57P01', 'DATABASE_UNAVAILABLE'],
    ['a socket breaks (a Node code, not a SQLSTATE)', 'EPIPE', 'UPSTREAM_UNAVAILABLE'],
  ])('answers messages unavailable when %s', async (_name, code, reason) => {
    const failing = jest.fn(async () => { throw Object.assign(new Error('relation detail'), { code }); });
    const { service } = setup({}, { database: failing });
    expect((await service.health(context)).messages).toEqual({ state: 'unavailable', reason });
  });

  it('answers events unavailable with the dispatcher code', async () => {
    const { service } = setup({}, { events: jest.fn(async () => ({ ok: false, code: 'DISPATCHER_NOT_CONFIGURED' })) });
    expect((await service.health(context)).events).toEqual({ state: 'unavailable', reason: 'DISPATCHER_NOT_CONFIGURED' });
  });

  it.each([
    ['times out', () => { throw Object.assign(new Error('x'), { name: 'TimeoutError' }); }, 'TIMEOUT'],
    ['is throttled', () => { throw Object.assign(new Error('x'), { name: 'ThrottlingException' }); }, 'AWS_THROTTLED'],
    ['has no job', () => ({ BackupJobs: [] }), null],
  ])('backups: when AWS Backup %s', async (_name, handler, reason) => {
    const { service } = setup({ ListBackupJobsCommand: handler });
    const backups = (await service.health(context)).backups;
    expect(backups).toEqual(reason ? { state: 'unavailable', reason } : { state: 'ok', data: { lastJobAt: null, lastState: 'NONE' } });
  });

  it('release: a failed attempt, a deployment, none yet, and an unreadable bucket', async () => {
    const failed = setup({ ListObjectsV2Command: listing([
      { Key: 'production/releases/backend-300-1-cccccccccccccccc/started.json', LastModified: minutesAgo(20) },
      { Key: 'production/releases/backend-300-1-cccccccccccccccc/failed.json', LastModified: minutesAgo(10) },
      { Key: 'production/releases/frontend-190-1-bbbbbbbbbbbbbbbb/complete.json', LastModified: minutesAgo(600) },
    ]) });
    expect((await failed.service.health(context)).release).toEqual({ state: 'ok', data: {
      backend: { releaseId: 'backend-300-1-cccccccccccccccc', status: 'failed', at: minutesAgo(10).toISOString() },
      website: { releaseId: 'frontend-190-1-bbbbbbbbbbbbbbbb', status: 'deployed', at: minutesAgo(600).toISOString() },
    } });
    const none = setup({ ListObjectsV2Command: listing([]) });
    expect((await none.service.health(context)).release).toEqual({ state: 'ok', data: { backend: null, website: null } });
    const missing = setup({ ListObjectsV2Command: () => { throw Object.assign(new Error('x'), { name: 'NoSuchBucket' }); } });
    expect((await missing.service.health(context)).release).toEqual({ state: 'unavailable', reason: 'NOT_FOUND' });
  });

  it('release: the newest by run id, not by name order, with a long history and the website after every backend key', async () => {
    const history = Array.from({ length: 2500 }, (_, index) => {
      const run = 1000 + index;
      const id = `backend-${run}-1-${run.toString(16).padStart(16, '0')}`;
      return [
        { Key: `production/releases/${id}/started.json`, LastModified: minutesAgo(5000 - index) },
        ...Array.from({ length: 12 }, (__, component) => ({ Key: `production/releases/${id}/intent-c${component}.json`,
          LastModified: minutesAgo(5000 - index) })),
        { Key: `production/releases/${id}/complete.json`, LastModified: minutesAgo(5000 - index) },
      ];
    }).flat();
    history.push({ Key: 'production/releases/backend-999-3-ffffffffffffffff/complete.json', LastModified: minutesAgo(1) },
      { Key: 'production/releases/frontend-77-1-aaaaaaaaaaaaaaaa/complete.json', LastModified: minutesAgo(9000) });
    const { service, send } = setup({ ListObjectsV2Command: listing(history) });
    const release = (await service.health(context)).release;
    expect(release).toEqual({ state: 'ok', data: {
      backend: { releaseId: 'backend-3499-1-0000000000000dab', status: 'deployed', at: minutesAgo(2501).toISOString() },
      website: { releaseId: 'frontend-77-1-aaaaaaaaaaaaaaaa', status: 'deployed', at: minutesAgo(9000).toISOString() },
    } });
    // 2,501 backend ids are three pages of prefixes; one page for the website; one listing per chosen release.
    expect(commands(send, 'ListObjectsV2Command')).toHaveLength(6);

    const endless = setup({ ListObjectsV2Command: (input) => ({ CommonPrefixes: [{ Prefix: `${input.Prefix}1-1-0123456789abcdef/` }],
      IsTruncated: true, NextContinuationToken: 'more' }) });
    expect((await endless.service.health(context)).release).toEqual({ state: 'unavailable', reason: 'TRUNCATED' });
  });

  it('securityScan: missed after 36 hours, refused when the value is not the contract, NOT_FOUND before the first run', async () => {
    const stale = setup({ GetParameterCommand: () => ({ Parameter: { Value: JSON.stringify({ ...rescan,
      generatedAt: minutesAgo(37 * 60).toISOString() }) } }) });
    expect((await stale.service.health(context)).securityScan).toMatchObject({ state: 'ok', data: { status: 'missed' } });
    const placeholder = setup({ GetParameterCommand: () => ({ Parameter: { Value: JSON.stringify({ ...rescan, status: 'incomplete',
      generatedAt: '1970-01-01T00:00:00Z' }) } }) });
    expect((await placeholder.service.health(context)).securityScan).toMatchObject({ state: 'ok', data: { status: 'missed' } });
    for (const value of ['not json', JSON.stringify({ ...rescan, status: 'ok' }), JSON.stringify({ ...rescan, scannedCount: -1 }),
      JSON.stringify({ ...rescan, generatedAt: 'yesterday' })]) {
      const invalid = setup({ GetParameterCommand: () => ({ Parameter: { Value: value } }) });
      expect((await invalid.service.health(context)).securityScan).toEqual({ state: 'unavailable', reason: 'INVALID_PARAMETER' });
    }
    const absent = setup({ GetParameterCommand: () => { throw Object.assign(new Error('x'), { name: 'ParameterNotFound' }); } });
    expect((await absent.service.health(context)).securityScan).toEqual({ state: 'unavailable', reason: 'NOT_FOUND' });
  });

  it('cost: the named budget, no budget, and a budget not in dollars', async () => {
    process.env.OPS_HEALTH_BUDGET_NAME = 'small';
    resetEnvironmentForTests();
    const named = setup();
    expect((await named.service.health(context)).cost).toEqual({ state: 'ok', data: { monthToDateUsd: 10, budgetUsd: 50,
      forecastUsd: null } });
    delete process.env.OPS_HEALTH_BUDGET_NAME;
    resetEnvironmentForTests();
    const none = setup({ DescribeBudgetsCommand: () => ({ Budgets: [] }) });
    expect((await none.service.health(context)).cost).toEqual({ state: 'unavailable', reason: 'NO_BUDGET' });
    const naira = setup({ DescribeBudgetsCommand: () => ({ Budgets: [{ BudgetName: 'n', BudgetType: 'COST', TimeUnit: 'MONTHLY',
      BudgetLimit: { Amount: '1', Unit: 'NGN' }, CalculatedSpend: { ActualSpend: { Amount: '1', Unit: 'NGN' } } }] }) });
    expect((await naira.service.health(context)).cost).toEqual({ state: 'unavailable', reason: 'NOT_USD' });
    const noCredentials = setup({}, {});
    (noCredentials.aws.account as jest.Mock).mockRejectedValue(Object.assign(new Error('x'), { name: 'CredentialsProviderError' }));
    const health = await noCredentials.service.health(context);
    expect(health.cost).toEqual({ state: 'unavailable', reason: 'AWS_CREDENTIALS_UNAVAILABLE' });
    expect(health.release).toEqual({ state: 'unavailable', reason: 'AWS_CREDENTIALS_UNAVAILABLE' });
  });
});

describe('alarmGroup', () => {
  const prefixes = ['hid-staging-', 'hid-production-'];
  it.each([
    ['hid-staging-document-scan-threats-found', 'documents'],
    ['hid-staging-ocr-worker-internal-errors', 'ocr'],
    ['hid-staging-ocr-source-deletion-overdue', 'ocr'],
    ['hid-staging-verification-quota-prune-missed', 'jobs'],
    ['hid-staging-verification-quota-prune-failing', 'jobs'],
    ['hid-staging-daily-image-rescan-missed', 'jobs'],
    ['hid-staging-event-dispatcher-loop-errors', 'events'],
    ['hid-staging-event-delivery-failed-terminal', 'events'],
    ['hid-staging-abnormalities', 'messages'],
    ['hid-staging-notification-backlog-age', 'messages'],
    ['hid-staging-sms-provider-failure', 'messages'],
    ['hid-staging-database-free-storage', 'database'],
    ['hid-staging-gateway-response-time-p95', 'edge'],
    ['hid-staging-gateway-server-error-rate', 'edge'],
    ['hid-production-lab-api-running-tasks', 'services'],
    ['hid-staging-ehr-api-server-problems', 'services'],
    ['hid-staging-notification-api-server-problems', 'services'],
    ['hid-staging-notification-api-server-errors', 'services'],
    ['hid-staging-notification-api-healthy-targets', 'services'],
    ['hid-production-notification-worker-running-tasks', 'services'],
    ['hid-staging-notification-api-provider-failure', 'messages'],
    ['hid-staging-notification-dead-letters', 'messages'],
    ['hid-staging-gateway-healthy-targets', 'edge'],
    ['hid-staging-gateway-server-errors', 'edge'],
    ['hid-production-ocr-worker-running-tasks', 'ocr'],
    ['hid-production-ocr-api-running-tasks', 'services'],
    ['hid-staging-ocr-api-server-errors', 'services'],
    ['hid-staging-ocr-api-job-failures', 'ocr'],
    ['hid-production-event-dispatcher-running-tasks', 'events'],
    ['hid-staging-workload-issuer-errors', 'services'],
    ['hid-staging-something-new', 'other'],
  ])('%s -> %s', (name, group) => { expect(alarmGroup(name, prefixes)).toBe(group); });
});
