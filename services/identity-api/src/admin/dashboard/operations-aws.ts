import { Injectable } from '@nestjs/common';
import { BackupClient } from '@aws-sdk/client-backup';
import { BudgetsClient } from '@aws-sdk/client-budgets';
import { CloudWatchClient } from '@aws-sdk/client-cloudwatch';
import { ECSClient } from '@aws-sdk/client-ecs';
import { S3Client } from '@aws-sdk/client-s3';
import { SSMClient } from '@aws-sdk/client-ssm';
import { GetCallerIdentityCommand, STSClient } from '@aws-sdk/client-sts';

/** The one method the System health page uses on every AWS client. */
export interface CommandClient {
  send(command: any, options?: { abortSignal?: AbortSignal }): Promise<any>;
}

/**
 * The AWS clients behind the admin System health page, made on first use
 * with identity-api's task role (the default credential chain). Reads only:
 * the task role grants DescribeAlarms, GetMetricData, ListMetrics (the
 * abnormality codes; it cannot be scoped to a resource), DescribeServices,
 * GetParameter on the rescan parameter, ListBucket and GetObject on the
 * release receipts, ListBackupJobs and ViewBudget (Terraform
 * operations-health-read), and GetObject on the rescan report's
 * reports/latest.json alone (rescan-findings-read). No CloudWatch Logs call is made. STS
 * GetCallerIdentity needs no grant. Each call is tried at most twice, and
 * each attempt fails with a TimeoutError when AWS has not answered within
 * 3 seconds (2 to connect); every System health card also aborts its calls
 * at its own 10-second deadline.
 */
@Injectable()
export class OperationsAwsClients {
  private readonly made = new Map<string, CommandClient>();
  private accountPromise: Promise<string> | undefined;

  get cloudwatch(): CommandClient { return this.client('cloudwatch', () => new CloudWatchClient(OperationsAwsClients.options())); }
  get ecs(): CommandClient { return this.client('ecs', () => new ECSClient(OperationsAwsClients.options())); }
  get ssm(): CommandClient { return this.client('ssm', () => new SSMClient(OperationsAwsClients.options())); }
  get s3(): CommandClient { return this.client('s3', () => new S3Client(OperationsAwsClients.options())); }
  get backup(): CommandClient { return this.client('backup', () => new BackupClient(OperationsAwsClients.options())); }
  /** AWS Budgets is a global service answered from us-east-1. */
  get budgets(): CommandClient {
    return this.client('budgets', () => new BudgetsClient({ ...OperationsAwsClients.options(), region: 'us-east-1' }));
  }
  get sts(): CommandClient { return this.client('sts', () => new STSClient(OperationsAwsClients.options())); }

  /** The region the task runs in (ECS sets AWS_REGION), for the release bucket's name. */
  region(): string | undefined {
    const value = process.env.AWS_REGION ?? process.env.AWS_DEFAULT_REGION;
    return value && /^[a-z]{2}(-[a-z]+)+-\d$/.test(value) ? value : undefined;
  }

  /** This account's id, from STS once per process (a failure is asked again next time). */
  account(signal?: AbortSignal): Promise<string> {
    if (!this.accountPromise) {
      const pending = this.sts.send(new GetCallerIdentityCommand({}), { abortSignal: signal }).then((answer: { Account?: unknown }) => {
        if (typeof answer.Account !== 'string' || !/^\d{12}$/.test(answer.Account)) throw new Error('INVALID_ACCOUNT');
        return answer.Account;
      });
      pending.catch(() => { if (this.accountPromise === pending) this.accountPromise = undefined; });
      this.accountPromise = pending;
    }
    return this.accountPromise;
  }

  private client(name: string, make: () => CommandClient): CommandClient {
    let client = this.made.get(name);
    if (!client) { client = make(); this.made.set(name, client); }
    return client;
  }

  private static options() {
    // throwOnRequestTimeout: without it the handler only logs a warning at requestTimeout and the call keeps waiting.
    return { maxAttempts: 2, requestHandler: { connectionTimeout: 2000, requestTimeout: 3000, throwOnRequestTimeout: true } };
  }
}
