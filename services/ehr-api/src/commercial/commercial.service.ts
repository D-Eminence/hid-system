import { Inject, Injectable, Logger } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { DataAccessContext } from '../common/request-context';
import { DatabaseService, type TransactionOptions } from '../database/database.service';
import { billingProblem, classifyBillingError } from './commercial-errors';

/** The server's switches for patient billing (BILL-1), from the environment. */
export interface CommercialSwitches {
  /** COMMERCIAL_BILLING_ENABLED: false until go-live; the sealed QA and demo facilities are on regardless. */
  billingEnabled: boolean;
  /** COMMERCIAL_PAY_BEFORE_ENABLED: off until the clinical lead signs BILL-3. */
  payBeforeAvailable: boolean;
  /** COMMERCIAL_ONLINE_PAYMENT_ENABLED: off until legal, DPO and owner approval (BILL-14). */
  onlineAvailable: boolean;
}
export const COMMERCIAL_SWITCHES = Symbol('COMMERCIAL_SWITCHES');

/** One call of a billing database function, and what its refusal's audit row names. */
export interface BillingCall {
  /** The audit action of a refusal (commercial.*). */
  action: string;
  /** The code the member must hold here (checked again by the function). */
  code: string;
  /** Codes of which the member must also hold at least one here, when the route has them (checked again too). */
  alsoOneOf?: readonly string[];
  resourceType: string;
  resourceId?: string | null;
  /** One statement answering one row with one jsonb column named answer. */
  sql: string;
  values: readonly unknown[];
  /**
   * A function the call needs that an older schema lacks (a regprocedure signature), looked up first in the same
   * transaction: missing, the call is not made and the answer is 503 BILLING_UNAVAILABLE. POST /commercial/bills with
   * a payer names 0185's command, so an older bill_create (which ignores keys it does not know) never makes the bill
   * with the payer silently dropped.
   */
  requires?: string;
  /**
   * The isolation of the call's transaction (READ COMMITTED when left out). Only for a read whose function takes several
   * statements that must agree with each other, and that does nothing outside the database, so that it may be run again.
   */
  isolationLevel?: TransactionOptions['isolationLevel'];
}

export const SWITCHED_ON_SQL = 'select commercial.billing_switched_on($1) as switched_on';
export const AUDIT_REFUSAL_SQL = 'select commercial.audit_refusal($1, $2, $3, $4, $5)';
export const FUNCTION_PRESENT_SQL = 'select to_regprocedure($1) is not null as present';

/**
 * BILL-1 (0157-0162): every billing route is one SECURITY DEFINER function
 * of the commercial schema, called in one transaction with the request's
 * context (the function checks the member's code at the session facility,
 * locks, writes and audits). Before it, the facility must have billing
 * switched on (the server's COMMERCIAL_BILLING_ENABLED, or a sealed QA or
 * demo facility), else 404 BILLING_NOT_AVAILABLE. A refusal rolls the command
 * back and is then audited in its own transaction (code and resource id
 * only). Any other database failure is 503 BILLING_UNAVAILABLE, logged with
 * its SQLSTATE only: never a value, a name or the search text.
 */
@Injectable()
export class CommercialService {
  private readonly logger = new Logger(CommercialService.name);

  constructor(
    private readonly database: DatabaseService,
    @Inject(COMMERCIAL_SWITCHES) readonly switches: CommercialSwitches,
  ) {}

  async run<Answer = Record<string, unknown>>(context: DataAccessContext, call: BillingCall): Promise<Answer> {
    try {
      const held = context.actor.permissions;
      if (!held.includes(call.code) || (call.alsoOneOf !== undefined && !call.alsoOneOf.some((code) => held.includes(code)))) {
        throw billingProblem('BILLING_NOT_ALLOWED');
      }
      return await this.database.withTransaction(context, async (client: PoolClient) => {
        await this.requireSwitchedOn(client);
        if (call.requires !== undefined) await this.requirePresent(client, call.requires);
        const row = (await client.query<{ answer: Answer }>(call.sql, [...call.values])).rows[0];
        if (!row) throw billingProblem('BILLING_UNAVAILABLE');
        return row.answer;
      }, call.isolationLevel === undefined ? { repeatWhenCancelled: true } : { isolationLevel: call.isolationLevel });
    } catch (error) {
      const failure = classifyBillingError(error);
      if (failure.refusal === null) {
        this.logger.warn(`Billing call failed (${failure.sqlstate ?? 'no database code'})`);
      } else if (failure.refusal !== 'BILLING_NOT_AVAILABLE') {
        await this.auditRefusal(context, call, failure.refusal);
      }
      throw failure.problem;
    }
  }

  private async requireSwitchedOn(client: PoolClient): Promise<void> {
    const on = (await client.query<{ switched_on: boolean }>(SWITCHED_ON_SQL, [this.switches.billingEnabled]))
      .rows[0]?.switched_on;
    if (on !== true) throw billingProblem('BILLING_NOT_AVAILABLE');
  }

  /** Missing, it fails as the call itself would on that schema (42883, undefined function): 503, logged, not audited. */
  private async requirePresent(client: PoolClient, signature: string): Promise<void> {
    const present = (await client.query<{ present: boolean }>(FUNCTION_PRESENT_SQL, [signature])).rows[0]?.present;
    if (present !== true) throw Object.assign(new Error('A billing function this call needs is missing'), { code: '42883' });
  }

  private async auditRefusal(context: DataAccessContext, call: BillingCall, code: string): Promise<void> {
    const resourceId = call.resourceId && /^[0-9a-f-]{36}$/i.test(call.resourceId) ? call.resourceId : null;
    try {
      await this.database.withTransaction(context, (client) =>
        client.query(AUDIT_REFUSAL_SQL, [call.action, code, call.resourceType, resourceId, 'ehr-api']));
    } catch (error) {
      const sqlstate = (error as { code?: unknown })?.code;
      this.logger.warn(`Billing refusal audit failed (${typeof sqlstate === 'string' ? sqlstate : 'no database code'})`);
    }
  }
}
