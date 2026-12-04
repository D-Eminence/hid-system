import { Injectable } from '@nestjs/common';
import { ListBackupJobsCommand } from '@aws-sdk/client-backup';
import { DescribeBudgetsCommand } from '@aws-sdk/client-budgets';
import { DescribeAlarmsCommand, GetMetricDataCommand, ListMetricsCommand } from '@aws-sdk/client-cloudwatch';
import { DescribeServicesCommand } from '@aws-sdk/client-ecs';
import { GetObjectCommand, ListObjectsV2Command } from '@aws-sdk/client-s3';
import { GetParameterCommand } from '@aws-sdk/client-ssm';
import type { PlatformAdminContext } from '../../common/request-context';
import { getEnvironment } from '../../config/environment';
import { DatabaseService } from '../../database/database.service';
import { AdminOperationsService } from '../admin-operations.service';
import { OperationsAwsClients } from './operations-aws';
import { SectionUnavailable, TtlCache, isoOrNull, round, section, type Section } from './sections';

/** The five sweeps that log hid.sweep.completed and hid.sweep.failed (the names the backend writes and their alarms carry). */
export const SWEEPS = ['consultation-draft-sweep', 'appointment-reminder-sweep', 'outreach-retention-sweep',
  'patient-lifecycle-sweep', 'verification-quota-prune'] as const;
export const JOB_STATES = ['ok', 'late', 'failing', 'off'] as const;
export type JobState = typeof JOB_STATES[number];
export const ALARM_GROUPS = ['services', 'database', 'messages', 'events', 'jobs', 'ocr', 'documents', 'edge', 'other'] as const;
export type AlarmGroup = typeof ALARM_GROUPS[number];
export const SNAPSHOT_TTL_MS = 60_000;
export const COST_TTL_MS = 3_600_000;
/**
 * Each card's own deadline (the alarm read it may wait for included). The gateway gives /api/v1/admin/ 30 seconds, and
 * the cards are read side by side, so a slow AWS service makes its cards TIMEOUT and never the route a 504.
 */
export const CARD_DEADLINE_MS = 10_000;
/**
 * The per-code companion of the one abnormalities metric: Terraform's second metric filter on the hid.abnormality
 * line, in the abnormalities alarm's namespace, with the dimension Code from $.code (value 1).
 */
export const ABNORMALITY_BY_CODE_METRIC = 'AbnormalitiesByCode';
/** Codes read per snapshot (one GetMetricData call takes up to 500 queries; the codes are a short fixed list). */
const ABNORMALITY_CODES_READ = 100;
/** The daily image rescan is "missed" when its last result is older than this. */
export const RESCAN_MISSED_AFTER_MS = 36 * 3_600_000;
const RECEIPT_FILES = new Set(['started.json', 'complete.json', 'failed.json']);
/** <kind>-<GitHub run id>-<run attempt>-<content hash>: run ids only grow, so the highest (run, attempt) is the newest. */
const RELEASE_ID = /^(backend|frontend)-([0-9]{1,20})-([0-9]{1,6})-[0-9a-f]{16}$/;
/** Release ids listed per kind before the card says TRUNCATED rather than risk an older answer (1,000 per page). */
const RELEASE_LIST_PAGES = 20;
/** A fixed failure code (message failures and abnormalities alike); anything else is counted as UNSPECIFIED. */
export const FAILURE_CODE = /^[A-Z][A-Z0-9_]{1,79}$/;
/** The rescan's approvals expiry: a date (the contract), or an ISO instant from an older writer, read as its UTC date. */
const DAY = /^(\d{4})-(\d{2})-(\d{2})$/;
const INSTANT = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,9})?)?(Z|[+-]\d{2}:\d{2})$/;

interface Alarm {
  name: string; state: string; since: string | null
  namespace?: string; metricName?: string; dimensions: Record<string, string>
  queries: Array<{ id: string; namespace?: string; metricName?: string; dimensions: Record<string, string> }>
}
type Release = { releaseId: string; status: 'deployed' | 'failed' | 'rolled_back' | 'in_progress'; at: string };

export interface SystemHealth {
  generatedAt: string
  alarms: Section<{ firingCount: number; okCount: number; firing: Array<{ name: string; group: AlarmGroup; since: string | null }> }>
  services: Section<{ items: Array<{ name: string; running: number; desired: number }> }>
  errors: Section<{ windowHours: 24; byService: Array<{ service: string; serverErrors: number }>; gatewayErrorRatePct: number | null }>
  messages: Section<{ failed24h: number; byCode: Array<{ code: string; count: number }> }>
  /** Handled failures the services logged as hid.abnormality in 24 hours, by code (the one abnormalities alarm's breakdown). */
  abnormalities: Section<{ windowHours: 24; total: number; byCode: Array<{ code: string; count: number }> }>
  events: Section<{ pending: number; retrying: number; failedTerminal: number }>
  jobs: Section<{ items: Array<{ name: string; lastCompletedAt: string | null; state: JobState }> }>
  database: Section<{ cpuPct: number | null; freeStorageGiB: number | null; connections: number | null }>
  backups: Section<{ lastJobAt: string | null; lastState: 'COMPLETED' | 'FAILED' | 'RUNNING' | 'NONE' }>
  documentScanning: Section<{ pending: number | null; threatsFound: number; needsPerson: number }>
  release: Section<{ backend: Release | null; website: Release | null }>
  securityScan: Section<{
    status: 'clean' | 'findings' | 'incomplete' | 'missed'; generatedAt: string; scannedCount: number; notScannedCount: number
    grypeDbBuilt: string | null; approvalsExpireAt: string | null; findingsHigh: number; findingsCritical: number
  }>
  cost: Section<{ monthToDateUsd: number; budgetUsd: number; forecastUsd: number | null }>
}

type SystemHealthData<Key extends keyof SystemHealth> = SystemHealth[Key] extends Section<infer Data> ? Data : never;

/**
 * GET /admin/operations/health: one snapshot of every System health card,
 * read from AWS and our database only (never GitHub), kept for 60 seconds
 * (the cost card for an hour). Each card answers on its own: a card that
 * cannot be read is {"state":"unavailable","reason":<fixed code>} and the
 * others still answer. Counts and states only: no rows, patient or account
 * ids, correlation ids or upstream messages.
 */
@Injectable()
export class SystemHealthService {
  private readonly snapshots = new TtlCache<SystemHealth>(SNAPSHOT_TTL_MS);
  private readonly costs = new TtlCache<SystemHealth['cost']>(COST_TTL_MS);

  constructor(private readonly database: DatabaseService, private readonly aws: OperationsAwsClients,
    private readonly operations: AdminOperationsService) {}

  health(context: PlatformAdminContext): Promise<SystemHealth> {
    return this.snapshots.get('snapshot', () => this.snapshot(context));
  }

  private async snapshot(context: PlatformAdminContext): Promise<SystemHealth> {
    const environment = getEnvironment();
    const prefixes = environment.OPS_HEALTH_ALARM_PREFIXES.split(',').map((prefix) => prefix.trim()).filter(Boolean);
    const now = new Date();
    // The alarms are read once for every card built from them, and given up at the cards' deadline.
    const alarmController = new AbortController();
    const alarmTimer = setTimeout(() => alarmController.abort(), CARD_DEADLINE_MS);
    const alarmRead = this.readAlarms(prefixes, alarmController.signal).then((alarms) => ({ ok: true as const, alarms }),
      (error: unknown) => ({ ok: false as const, error })).finally(() => clearTimeout(alarmTimer));
    const card = <Data>(read: (signal: AbortSignal) => Promise<Data>) => section(read, CARD_DEADLINE_MS);
    const fromAlarms = <Data>(read: (alarms: Alarm[], signal: AbortSignal) => Promise<Data>) => card(async (signal) => {
      const result = await alarmRead;
      if (!result.ok) throw new SectionUnavailable('ALARMS_UNAVAILABLE');
      return read(result.alarms, signal);
    });
    const [alarms, services, errors, messages, events, jobs, database, backups, documentScanning, release, securityScan, cost,
      abnormalities] = await Promise.all([
        card(async () => {
          const result = await alarmRead;
          if (!result.ok) throw result.error;
          return this.alarmSummary(result.alarms, prefixes);
        }),
        fromAlarms((list, signal) => this.services(list, signal)),
        fromAlarms((list, signal) => this.errors(list, prefixes, now, signal)),
        card(() => this.messages(context)),
        card(() => this.events(context)),
        fromAlarms((list, signal) => this.jobs(list, prefixes, now, signal)),
        fromAlarms((list, signal) => this.databaseMetrics(list, now, signal)),
        card((signal) => this.backups(environment.OPS_HEALTH_BACKUP_VAULT, now, signal)),
        fromAlarms((list, signal) => this.documentScanning(list, now, signal)),
        card((signal) => this.release(environment.OPS_HEALTH_RELEASE_BUCKET, environment.OPS_HEALTH_RELEASE_PREFIX, signal)),
        card((signal) => this.securityScan(environment.OPS_HEALTH_RESCAN_PARAMETER, now, signal)),
        this.costReading(environment.OPS_HEALTH_BUDGET_NAME),
        fromAlarms((list, signal) => this.abnormalities(list, prefixes, now, signal)),
      ]);
    return { generatedAt: now.toISOString(), alarms, services, errors, messages, abnormalities, events, jobs, database, backups,
      documentScanning, release, securityScan, cost };
  }

  /** The cost card, kept for an hour once read; a card that could not be read is asked again next time. */
  private async costReading(budgetName: string | undefined): Promise<SystemHealth['cost']> {
    const reading = await this.costs.get('cost', () => section((signal) => this.cost(budgetName, signal), CARD_DEADLINE_MS));
    if (reading.state === 'unavailable') this.costs.clear();
    return reading;
  }

  // Alarms ---------------------------------------------------------------

  private async readAlarms(prefixes: readonly string[], signal: AbortSignal): Promise<Alarm[]> {
    if (prefixes.length === 0) throw new SectionUnavailable('NOT_CONFIGURED');
    const alarms = new Map<string, Alarm>();
    for (const prefix of prefixes) {
      let nextToken: string | undefined;
      for (let page = 0; page < 10; page += 1) {
        const answer = await this.aws.cloudwatch.send(new DescribeAlarmsCommand({ AlarmNamePrefix: prefix, MaxRecords: 100,
          AlarmTypes: ['MetricAlarm', 'CompositeAlarm'], NextToken: nextToken }), { abortSignal: signal });
        for (const raw of [...(answer.MetricAlarms ?? []), ...(answer.CompositeAlarms ?? [])]) {
          const alarm = toAlarm(raw);
          if (alarm) alarms.set(alarm.name, alarm);
        }
        nextToken = typeof answer.NextToken === 'string' ? answer.NextToken : undefined;
        if (!nextToken) break;
      }
    }
    return [...alarms.values()];
  }

  private alarmSummary(alarms: Alarm[], prefixes: readonly string[]) {
    const firing = alarms.filter((alarm) => alarm.state === 'ALARM')
      .map((alarm) => ({ name: alarm.name, group: alarmGroup(alarm.name, prefixes), since: alarm.since }))
      .sort((a, b) => (b.since ?? '').localeCompare(a.since ?? '') || a.name.localeCompare(b.name));
    return { firingCount: firing.length, okCount: alarms.filter((alarm) => alarm.state === 'OK').length,
      firing: firing.slice(0, 50) };
  }

  // Services: running and desired tasks of the services the running-task alarms watch.

  private async services(alarms: Alarm[], signal: AbortSignal) {
    const byCluster = new Map<string, Set<string>>();
    for (const alarm of alarms) {
      const cluster = alarm.dimensions.ClusterName;
      const service = alarm.dimensions.ServiceName;
      if (alarm.namespace !== 'AWS/ECS' || !cluster || !service) continue;
      byCluster.set(cluster, (byCluster.get(cluster) ?? new Set()).add(service));
    }
    if (byCluster.size === 0) throw new SectionUnavailable('NO_SERVICE_ALARMS');
    const items: Array<{ name: string; running: number; desired: number }> = [];
    for (const [cluster, names] of byCluster) {
      const all = [...names].sort();
      for (let index = 0; index < all.length; index += 10) {
        const answer = await this.aws.ecs.send(new DescribeServicesCommand({ cluster, services: all.slice(index, index + 10) }),
          { abortSignal: signal });
        for (const service of answer.services ?? []) {
          if (typeof service.serviceName !== 'string') continue;
          items.push({ name: service.serviceName.startsWith(`${cluster}-`) ? service.serviceName.slice(cluster.length + 1)
            : service.serviceName, running: whole(service.runningCount), desired: whole(service.desiredCount) });
        }
      }
    }
    return { items: items.sort((a, b) => a.name.localeCompare(b.name)) };
  }

  // Server errors in 24 hours: per service from its server-errors alarm's metric, and the gateway's error rate.

  private async errors(alarms: Alarm[], prefixes: readonly string[], now: Date, signal: AbortSignal) {
    const perService = alarms.filter((alarm) => alarm.name.endsWith('-server-errors')
      && alarm.namespace === 'AWS/ApplicationELB' && alarm.metricName === 'HTTPCode_Target_5XX_Count');
    const gateway = alarms.find((alarm) => alarm.name.endsWith('-gateway-server-error-rate'));
    const gatewayMetric = (name: string) => gateway?.queries.find((query) => query.namespace === 'AWS/ApplicationELB'
      && query.metricName === name);
    const gatewayQueries = gateway ? {
      gt: gatewayMetric('HTTPCode_Target_5XX_Count'), ge: gatewayMetric('HTTPCode_ELB_5XX_Count'), gr: gatewayMetric('RequestCount'),
    } : undefined;
    if (perService.length === 0 && !gatewayQueries?.gr) throw new SectionUnavailable('NO_ERROR_ALARMS');
    const queries = perService.map((alarm, index) => ({ id: `s${index}`, namespace: alarm.namespace!,
      metricName: alarm.metricName!, dimensions: alarm.dimensions }));
    if (gatewayQueries?.gr) {
      for (const [id, query] of Object.entries(gatewayQueries)) {
        if (query?.namespace && query.metricName) queries.push({ id, namespace: query.namespace, metricName: query.metricName,
          dimensions: query.dimensions });
      }
    }
    const sums = await this.metricSums(queries, 'Sum', 3600, new Date(now.getTime() - 24 * 3_600_000), now, signal);
    const byService = perService.map((alarm, index) => ({ service: serviceName(alarm.name, prefixes, '-server-errors'),
      serverErrors: Math.round(sums.get(`s${index}`) ?? 0) })).sort((a, b) => b.serverErrors - a.serverErrors
      || a.service.localeCompare(b.service));
    const requests = sums.get('gr') ?? 0;
    const gatewayErrorRatePct = gatewayQueries?.gr && requests > 0
      ? round(100 * ((sums.get('gt') ?? 0) + (sums.get('ge') ?? 0)) / requests, 2) : null;
    return { windowHours: 24 as const, byService, gatewayErrorRatePct };
  }

  // Messages: failed in 24 hours by code, from our database (0165's count function).

  private async messages(context: PlatformAdminContext) {
    const rows = await this.database.withPlatformTransaction(context, async (client) => (await client.query<{
      code: string; failures: string }>('select code, failures::text as failures from identity.admin_message_failures($1)', [24])).rows,
    { readOnly: true });
    const counts = new Map<string, number>();
    for (const row of rows) {
      const count = Number(row.failures);
      if (!Number.isSafeInteger(count) || count < 0) continue;
      const code = typeof row.code === 'string' && FAILURE_CODE.test(row.code) ? row.code : 'UNSPECIFIED';
      counts.set(code, (counts.get(code) ?? 0) + count);
    }
    const byCode = [...counts].map(([code, count]) => ({ code, count }));
    return { failed24h: byCode.reduce((total, row) => total + row.count, 0), byCode };
  }

  // Event delivery: the dispatcher's counts.

  private async events(context: PlatformAdminContext) {
    const answer = await this.operations.eventCounts(context.correlationId);
    if (!answer.ok) throw new SectionUnavailable(answer.code);
    return { pending: answer.pending, retrying: answer.retrying, failedTerminal: answer.failedTerminal };
  }

  // Abnormalities: the codes behind the one abnormalities alarm, from its per-code companion metric (CloudWatch only:
  // no log is read). The total is the alarm's own metric; what no code accounts for is UNSPECIFIED.

  private async abnormalities(alarms: Alarm[], prefixes: readonly string[], now: Date, signal: AbortSignal) {
    const alarm = alarms.find((item) => prefixes.some((prefix) => item.name === `${prefix}abnormalities`));
    if (!alarm?.namespace || !alarm.metricName) throw new SectionUnavailable('NO_ABNORMALITY_ALARM');
    const codes = new Set<string>();
    let nextToken: string | undefined;
    for (let page = 0; page < 5 && codes.size < ABNORMALITY_CODES_READ; page += 1) {
      const answer = await this.aws.cloudwatch.send(new ListMetricsCommand({ Namespace: alarm.namespace,
        MetricName: ABNORMALITY_BY_CODE_METRIC, NextToken: nextToken }), { abortSignal: signal });
      for (const metric of answer.Metrics ?? []) {
        const dimensions = dimensionMap(metric?.Dimensions);
        const code = dimensions.Code;
        if (Object.keys(dimensions).length === 1 && typeof code === 'string' && code.length > 0 && code.length <= 255
            && codes.size < ABNORMALITY_CODES_READ) codes.add(code);
      }
      nextToken = typeof answer.NextToken === 'string' ? answer.NextToken : undefined;
      if (!nextToken) break;
    }
    const listed = [...codes].sort();
    const queries = [
      { id: 'total', namespace: alarm.namespace, metricName: alarm.metricName, dimensions: alarm.dimensions },
      ...listed.map((code, index) => ({ id: `c${index}`, namespace: alarm.namespace!, metricName: ABNORMALITY_BY_CODE_METRIC,
        dimensions: { Code: code } })),
    ];
    const sums = await this.metricSums(queries, 'Sum', 3600, new Date(now.getTime() - 24 * 3_600_000), now, signal);
    const counts = new Map<string, number>();
    listed.forEach((raw, index) => {
      const times = Math.round(sums.get(`c${index}`) ?? 0);
      // A dimension value is whatever the log line said: only a fixed code is shown, anything else is UNSPECIFIED.
      const code = FAILURE_CODE.test(raw) ? raw : 'UNSPECIFIED';
      if (times > 0) counts.set(code, (counts.get(code) ?? 0) + times);
    });
    const coded = [...counts.values()].reduce((sum, value) => sum + value, 0);
    const total = Math.max(Math.round(sums.get('total') ?? 0), coded);
    if (total > coded) counts.set('UNSPECIFIED', (counts.get('UNSPECIFIED') ?? 0) + total - coded);
    const byCode = [...counts].map(([code, count]) => ({ code, count }))
      .sort((left, right) => right.count - left.count || left.code.localeCompare(right.code)).slice(0, 50);
    return { windowHours: 24 as const, total, byCode };
  }

  // Scheduled jobs: each sweep's last completed run (its heartbeat metric) and its two alarms. Terraform makes no alarm
  // for a sweep that is switched off (appointments off, or its service at desired count 0): that sweep is 'off'.

  private async jobs(alarms: Alarm[], prefixes: readonly string[], now: Date, signal: AbortSignal) {
    const named = (name: string) => alarms.find((alarm) => prefixes.some((prefix) => alarm.name === `${prefix}${name}`));
    const found = SWEEPS.map((sweep) => ({ sweep, missed: named(`${sweep}-missed`), failing: named(`${sweep}-failing`) }));
    if (found.every((item) => !item.missed && !item.failing)) throw new SectionUnavailable('NO_JOB_ALARMS');
    const queries = found.flatMap((item, index) => item.missed?.namespace && item.missed.metricName
      ? [{ id: `j${index}`, namespace: item.missed.namespace, metricName: item.missed.metricName, dimensions: item.missed.dimensions }]
      : []);
    const latest = await this.metricLatest(queries, 'Sum', 300, new Date(now.getTime() - 72 * 3_600_000), now, signal, true);
    return { items: found.map((item, index) => ({
      name: item.sweep,
      lastCompletedAt: latest.get(`j${index}`)?.at ?? null,
      state: jobState(item.missed, item.failing),
    })) };
  }

  // Database: the instance the database alarms watch, its latest CPU, free storage and connections.

  private async databaseMetrics(alarms: Alarm[], now: Date, signal: AbortSignal) {
    const instance = alarms.find((alarm) => alarm.namespace === 'AWS/RDS' && alarm.dimensions.DBInstanceIdentifier)
      ?.dimensions.DBInstanceIdentifier;
    if (!instance) throw new SectionUnavailable('NO_DATABASE_ALARMS');
    const dimensions = { DBInstanceIdentifier: instance };
    const from = new Date(now.getTime() - 30 * 60_000);
    const [cpu, storage, connections] = await Promise.all([
      this.metricLatest([{ id: 'cpu', namespace: 'AWS/RDS', metricName: 'CPUUtilization', dimensions }], 'Average', 60, from, now,
        signal),
      this.metricLatest([{ id: 'storage', namespace: 'AWS/RDS', metricName: 'FreeStorageSpace', dimensions }], 'Minimum', 60, from,
        now, signal),
      this.metricLatest([{ id: 'connections', namespace: 'AWS/RDS', metricName: 'DatabaseConnections', dimensions }], 'Maximum', 60,
        from, now, signal),
    ]);
    const value = (map: Map<string, { value: number }>, id: string) => map.get(id)?.value ?? null;
    const cpuPct = value(cpu, 'cpu');
    const freeBytes = value(storage, 'storage');
    const open = value(connections, 'connections');
    return { cpuPct: cpuPct === null ? null : round(cpuPct, 1),
      freeStorageGiB: freeBytes === null ? null : round(freeBytes / 1024 ** 3, 1),
      connections: open === null ? null : Math.round(open) };
  }

  // Backups: the newest AWS Backup job of the vault in the last 7 days.

  private async backups(vault: string, now: Date, signal: AbortSignal) {
    let newest: { at: Date; state: string; completed: Date | null } | null = null;
    let nextToken: string | undefined;
    for (let page = 0; page < 5; page += 1) {
      const answer = await this.aws.backup.send(new ListBackupJobsCommand({ ByBackupVaultName: vault,
        ByCreatedAfter: new Date(now.getTime() - 7 * 86_400_000), MaxResults: 100, NextToken: nextToken }), { abortSignal: signal });
      for (const job of answer.BackupJobs ?? []) {
        const created = job.CreationDate instanceof Date ? job.CreationDate : null;
        if (created && (!newest || created > newest.at)) {
          newest = { at: created, state: String(job.State ?? ''), completed: job.CompletionDate instanceof Date ? job.CompletionDate : null };
        }
      }
      nextToken = typeof answer.NextToken === 'string' ? answer.NextToken : undefined;
      if (!nextToken) break;
    }
    if (!newest) return { lastJobAt: null, lastState: 'NONE' as const };
    const lastState = newest.state === 'COMPLETED' ? 'COMPLETED' as const
      : ['FAILED', 'ABORTED', 'EXPIRED', 'PARTIAL'].includes(newest.state) ? 'FAILED' as const : 'RUNNING' as const;
    return { lastJobAt: (newest.completed ?? newest.at).toISOString(), lastState };
  }

  // Document scanning: the scan bridge's metrics (namespace and Environment from its alarms).

  private async documentScanning(alarms: Alarm[], now: Date, signal: AbortSignal) {
    const scanAlarm = alarms.find((alarm) => alarm.namespace === 'HID/DocumentScanning' && alarm.dimensions.Environment);
    if (!scanAlarm) throw new SectionUnavailable('NO_DOCUMENT_SCAN_ALARMS');
    const dimensions = { Environment: scanAlarm.dimensions.Environment! };
    const [threats, exhausted, waiting] = await Promise.all([
      this.metricSums([{ id: 'threats', namespace: 'HID/DocumentScanning', metricName: 'ThreatsFound', dimensions }], 'Sum', 3600,
        new Date(now.getTime() - 24 * 3_600_000), now, signal),
      // Each reconcile run (every 15 minutes) counts every document that three scans left without a result.
      this.metricLatest([{ id: 'exhausted', namespace: 'HID/DocumentScanning', metricName: 'ReconcileExhausted', dimensions }],
        'Sum', 900, new Date(now.getTime() - 3_600_000), now, signal),
      // Each reconcile run lists the documents with no scan result after 15 minutes (at most 50): PendingScans is how many,
      // OldestPendingScanSeconds the oldest one's age (0 when none waits).
      this.metricLatest([
        { id: 'pending', namespace: 'HID/DocumentScanning', metricName: 'PendingScans', dimensions },
        { id: 'oldest', namespace: 'HID/DocumentScanning', metricName: 'OldestPendingScanSeconds', dimensions },
      ], 'Maximum', 900, new Date(now.getTime() - 3_600_000), now, signal),
    ]);
    // Before the bridge publishes PendingScans, an oldest age of 0 still says none waits; otherwise the count is not known.
    const listed = waiting.get('pending')?.value;
    const pending = listed !== undefined ? Math.round(listed) : waiting.get('oldest')?.value === 0 ? 0 : null;
    return { pending, threatsFound: Math.round(threats.get('threats') ?? 0),
      needsPerson: Math.round(exhausted.get('exhausted')?.value ?? 0) };
  }

  // Release: the deploy receipts the backend controller and the website deploy write.
  // production/releases/<release id>/ holds started.json, an intent file per component, then complete.json or failed.json.
  // Release ids are listed per kind (one prefix per release, not every receipt), the newest is chosen by its GitHub run
  // id and attempt, and only that release's receipts are read.

  private async release(configuredBucket: string | undefined, prefix: string, signal: AbortSignal) {
    const account = await this.aws.account(signal);
    const region = this.aws.region();
    if (!configuredBucket && !region) throw new SectionUnavailable('NOT_CONFIGURED');
    const bucket = configuredBucket ?? `hid-staging-releases-${account}-${region}`;

    const newestId = async (kind: 'backend' | 'frontend'): Promise<string | null> => {
      let best: { id: string; run: bigint; attempt: number } | null = null;
      let token: string | undefined;
      let page = 0;
      do {
        if (page === RELEASE_LIST_PAGES) throw new SectionUnavailable('TRUNCATED');
        page += 1;
        const answer = await this.aws.s3.send(new ListObjectsV2Command({ Bucket: bucket, Prefix: `${prefix}${kind}-`, Delimiter: '/',
          ContinuationToken: token, ExpectedBucketOwner: account }), { abortSignal: signal });
        for (const common of answer.CommonPrefixes ?? []) {
          if (typeof common?.Prefix !== 'string' || !common.Prefix.endsWith('/')) continue;
          const id = common.Prefix.slice(prefix.length, -1);
          const match = RELEASE_ID.exec(id);
          if (!match || match[1] !== kind) continue;
          const run = BigInt(match[2]!);
          const attempt = Number(match[3]);
          if (!best || run > best.run || (run === best.run && attempt > best.attempt)) best = { id, run, attempt };
        }
        token = answer.IsTruncated && typeof answer.NextContinuationToken === 'string' ? answer.NextContinuationToken : undefined;
      } while (token);
      return best?.id ?? null;
    };

    const state = async (releaseId: string | null): Promise<Release | null> => {
      if (!releaseId) return null;
      const answer = await this.aws.s3.send(new ListObjectsV2Command({ Bucket: bucket, Prefix: `${prefix}${releaseId}/`,
        MaxKeys: 100, ExpectedBucketOwner: account }), { abortSignal: signal });
      const files = new Map<string, Date>();
      let latest: Date | null = null;
      for (const object of answer.Contents ?? []) {
        if (typeof object?.Key !== 'string' || !(object.LastModified instanceof Date)) continue;
        if (!latest || object.LastModified > latest) latest = object.LastModified;
        const file = object.Key.slice(`${prefix}${releaseId}/`.length);
        if (RECEIPT_FILES.has(file)) files.set(file, object.LastModified);
      }
      if (!latest) return null;
      const failed = files.get('failed.json');
      const complete = files.get('complete.json');
      if (failed) return { releaseId, status: 'failed', at: failed.toISOString() };
      if (complete) {
        const object = await this.aws.s3.send(new GetObjectCommand({ Bucket: bucket, Key: `${prefix}${releaseId}/complete.json`,
          ExpectedBucketOwner: account }), { abortSignal: signal });
        const text = await object.Body?.transformToString?.();
        let operation: unknown;
        try { operation = (JSON.parse(String(text)) as { candidate?: { operation?: unknown } })?.candidate?.operation; }
        catch { throw new SectionUnavailable('INVALID_RECEIPT'); }
        return { releaseId, status: operation === 'rollback' ? 'rolled_back' : 'deployed', at: complete.toISOString() };
      }
      return { releaseId, status: 'in_progress', at: (files.get('started.json') ?? latest).toISOString() };
    };

    const [backendId, websiteId] = await Promise.all([newestId('backend'), newestId('frontend')]);
    const [backend, website] = await Promise.all([state(backendId), state(websiteId)]);
    return { backend, website };
  }

  // Security scan: the daily image rescan's result, written to SSM by its workflow (counts only).

  private async securityScan(name: string, now: Date, signal: AbortSignal): Promise<SystemHealthData<'securityScan'>> {
    const answer = await this.aws.ssm.send(new GetParameterCommand({ Name: name }), { abortSignal: signal });
    const text = answer.Parameter?.Value;
    let value: Record<string, unknown>;
    try { value = JSON.parse(String(text)) as Record<string, unknown>; } catch { throw new SectionUnavailable('INVALID_PARAMETER'); }
    if (typeof value !== 'object' || value === null) throw new SectionUnavailable('INVALID_PARAMETER');
    const status = value.status;
    const generatedAt = isoOrNull(value.generatedAt);
    const counts = ['scannedCount', 'notScannedCount', 'findingsHigh', 'findingsCritical'] as const;
    if ((status !== 'clean' && status !== 'findings' && status !== 'incomplete') || !generatedAt
        || counts.some((key) => !Number.isSafeInteger(value[key]) || Number(value[key]) < 0)) {
      throw new SectionUnavailable('INVALID_PARAMETER');
    }
    const approvalsExpireAt = approvalsDay(value.approvalsExpireAt);
    return {
      status: now.getTime() - Date.parse(generatedAt) > RESCAN_MISSED_AFTER_MS ? 'missed' as const : status,
      generatedAt, scannedCount: Number(value.scannedCount), notScannedCount: Number(value.notScannedCount),
      grypeDbBuilt: isoOrNull(value.grypeDbBuilt), approvalsExpireAt,
      findingsHigh: Number(value.findingsHigh), findingsCritical: Number(value.findingsCritical),
    };
  }

  // Cost: month to date and forecast against the monthly budget (AWS Budgets; kept for an hour).

  private async cost(budgetName: string | undefined, signal: AbortSignal) {
    const account = await this.aws.account(signal);
    const answer = await this.aws.budgets.send(new DescribeBudgetsCommand({ AccountId: account, MaxResults: 100 }),
      { abortSignal: signal });
    const budgets: Array<Record<string, any>> = answer.Budgets ?? [];
    const amount = (spend: unknown) => {
      const record = spend as { Amount?: unknown; Unit?: unknown } | undefined;
      if (!record || record.Unit !== 'USD') return null;
      const value = Number(record.Amount);
      return Number.isFinite(value) && value >= 0 ? round(value, 2) : null;
    };
    const chosen = budgetName ? budgets.find((budget) => budget.BudgetName === budgetName)
      : budgets.filter((budget) => budget.BudgetType === 'COST' && budget.TimeUnit === 'MONTHLY')
        .sort((a, b) => (amount(b.BudgetLimit) ?? 0) - (amount(a.BudgetLimit) ?? 0))[0];
    if (!chosen) throw new SectionUnavailable('NO_BUDGET');
    const budgetUsd = amount(chosen.BudgetLimit);
    const monthToDateUsd = amount(chosen.CalculatedSpend?.ActualSpend);
    if (budgetUsd === null || monthToDateUsd === null) throw new SectionUnavailable('NOT_USD');
    return { monthToDateUsd, budgetUsd, forecastUsd: amount(chosen.CalculatedSpend?.ForecastedSpend) };
  }

  // CloudWatch metric reads ----------------------------------------------

  private async metricData(queries: Array<{ id: string; namespace: string; metricName: string; dimensions: Record<string, string> }>,
    stat: string, period: number, from: Date, to: Date, signal: AbortSignal) {
    const results = new Map<string, Array<{ at: Date; value: number }>>();
    if (queries.length === 0) return results;
    let nextToken: string | undefined;
    for (let page = 0; page < 5; page += 1) {
      const answer = await this.aws.cloudwatch.send(new GetMetricDataCommand({
        StartTime: from, EndTime: to, ScanBy: 'TimestampDescending', NextToken: nextToken,
        MetricDataQueries: queries.map((query) => ({ Id: query.id, ReturnData: true, MetricStat: {
          Metric: { Namespace: query.namespace, MetricName: query.metricName,
            Dimensions: Object.entries(query.dimensions).map(([Name, Value]) => ({ Name, Value })) },
          Period: period, Stat: stat } })),
      }), { abortSignal: signal });
      for (const result of answer.MetricDataResults ?? []) {
        if (typeof result.Id !== 'string') continue;
        const points = results.get(result.Id) ?? [];
        (result.Timestamps ?? []).forEach((at: unknown, index: number) => {
          const value = result.Values?.[index];
          if (at instanceof Date && typeof value === 'number' && Number.isFinite(value)) points.push({ at, value });
        });
        results.set(result.Id, points);
      }
      nextToken = typeof answer.NextToken === 'string' ? answer.NextToken : undefined;
      if (!nextToken) break;
    }
    return results;
  }

  private async metricSums(...args: Parameters<SystemHealthService['metricData']>) {
    const data = await this.metricData(...args);
    return new Map([...data].map(([id, points]) => [id, points.reduce((total, point) => total + point.value, 0)]));
  }

  /** The newest point per query (with positiveOnly, the newest point above zero). */
  private async metricLatest(queries: Parameters<SystemHealthService['metricData']>[0], stat: string, period: number, from: Date,
    to: Date, signal: AbortSignal, positiveOnly = false) {
    const data = await this.metricData(queries, stat, period, from, to, signal);
    const latest = new Map<string, { at: string; value: number }>();
    for (const [id, points] of data) {
      const point = points.filter((candidate) => !positiveOnly || candidate.value > 0)
        .sort((a, b) => b.at.getTime() - a.at.getTime())[0];
      if (point) latest.set(id, { at: point.at.toISOString(), value: point.value });
    }
    return latest;
  }
}

/** A sweep's state from its two alarms: neither made is 'off'; a firing failing alarm wins over a firing missed alarm. */
export function jobState(missed: { state: string } | undefined, failing: { state: string } | undefined): JobState {
  if (!missed && !failing) return 'off';
  if (failing?.state === 'ALARM') return 'failing';
  return !missed || missed.state === 'ALARM' ? 'late' : 'ok';
}

/** approvalsExpireAt as YYYY-MM-DD: a real calendar date, or the UTC date of an ISO instant; anything else is null. */
export function approvalsDay(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const day = DAY.exec(value);
  if (day) {
    const date = new Date(Date.UTC(Number(day[1]), Number(day[2]) - 1, Number(day[3])));
    return date.toISOString().slice(0, 10) === value ? value : null;
  }
  if (!INSTANT.test(value)) return null;
  const at = Date.parse(value);
  return Number.isNaN(at) ? null : new Date(at).toISOString().slice(0, 10);
}

/**
 * The card group of an alarm, by the name the Terraform gives it. A service's server-errors, server-problems,
 * running-task and target alarms are 'services' whatever the service (notification-api included); the gateway's stay
 * 'edge', and the OCR worker's and event dispatcher's stay with their own cards.
 */
export function alarmGroup(name: string, prefixes: readonly string[] = []): AlarmGroup {
  const prefix = prefixes.find((candidate) => name.startsWith(candidate));
  const bare = prefix ? name.slice(prefix.length) : name;
  if (bare.startsWith('document-scan')) return 'documents';
  if (SWEEPS.some((sweep) => bare === `${sweep}-missed` || bare === `${sweep}-failing`)
      || bare.includes('rescan') || bare.includes('sweep') || bare.includes('backup')) return 'jobs';
  // The OCR API's own service alarms are a service like any other; the rest of OCR (the worker, its jobs) is 'ocr'.
  if (bare.includes('ocr') && !(bare.startsWith('ocr-api-') && SERVICE_ALARM.test(bare))) return 'ocr';
  if (bare.startsWith('event-') || bare.includes('event-dispatcher') || bare.includes('event-delivery')) return 'events';
  if (bare.startsWith('gateway')) return 'edge';
  if (SERVICE_ALARM.test(bare)) {
    return 'services';
  }
  if (bare.startsWith('notification') || bare.includes('provider-failure') || bare.includes('abnormalit')) return 'messages';
  if (bare.startsWith('database') || bare.includes('rds')) return 'database';
  return 'other';
}

function serviceName(alarmName: string, prefixes: readonly string[], suffix: string) {
  const prefix = prefixes.find((candidate) => alarmName.startsWith(candidate)) ?? '';
  return alarmName.slice(prefix.length, alarmName.length - suffix.length);
}

const SERVICE_ALARM = /(running-tasks|unhealthy-tasks|healthy-targets|server-errors|server-problems|task-stopped|workload-issuer)/;

const whole = (value: unknown) => typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? value : 0;

function dimensionMap(value: unknown): Record<string, string> {
  if (!Array.isArray(value)) return {};
  return Object.fromEntries(value.flatMap((item: { Name?: unknown; Value?: unknown }) =>
    typeof item?.Name === 'string' && typeof item.Value === 'string' ? [[item.Name, item.Value]] : []));
}

function toAlarm(raw: any): Alarm | null {
  if (typeof raw?.AlarmName !== 'string') return null;
  return {
    name: raw.AlarmName,
    state: typeof raw.StateValue === 'string' ? raw.StateValue : 'INSUFFICIENT_DATA',
    since: isoOrNull(raw.StateUpdatedTimestamp ?? raw.StateTransitionedTimestamp),
    namespace: typeof raw.Namespace === 'string' ? raw.Namespace : undefined,
    metricName: typeof raw.MetricName === 'string' ? raw.MetricName : undefined,
    dimensions: dimensionMap(raw.Dimensions),
    queries: Array.isArray(raw.Metrics) ? raw.Metrics.flatMap((query: any) => query?.MetricStat?.Metric
      ? [{ id: String(query.Id), namespace: query.MetricStat.Metric.Namespace, metricName: query.MetricStat.Metric.MetricName,
        dimensions: dimensionMap(query.MetricStat.Metric.Dimensions) }] : []) : [],
  };
}

