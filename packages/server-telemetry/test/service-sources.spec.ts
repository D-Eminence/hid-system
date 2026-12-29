import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { isDeliberateUnavailable, isRouteTemplate } from '../src';

/*
 * Checks against the services' own source (services/<name>/src, .ts and the
 * plain-JavaScript services' .mjs/.cjs/.js, not specs or tests),
 * so a change there that this package would mishandle fails here.
 */
const repository = join(__dirname, '..', '..', '..');

function sourceFiles(): string[] {
  const out: string[] = [];
  const walk = (directory: string) => {
    for (const entry of readdirSync(directory, { withFileTypes: true })) {
      const path = join(directory, entry.name);
      if (entry.isDirectory()) {
        if (entry.name !== 'node_modules') walk(path);
      } else if (/\.(?:ts|mjs|cjs|js)$/.test(entry.name) && !/\.(?:spec|test)\.[cm]?[jt]s$/.test(entry.name)
        && !entry.name.endsWith('.d.ts')) {
        out.push(path);
      }
    }
  };
  for (const service of readdirSync(join(repository, 'services'))) {
    const src = join(repository, 'services', service, 'src');
    if (existsSync(src)) walk(src);
  }
  return out.sort();
}

const files = sourceFiles().map((path) => ({ path: relative(repository, path), text: readFileSync(path, 'utf8') }));

it('finds the services\' source', () => {
  expect(files.length).toBeGreaterThan(100);
});

/*
 * Every code a service answers with a 503, and how it is classified. A
 * deliberate one (something switched off, paused or deferred) writes no
 * hid.server_problem line; every other one is a real server problem: it
 * writes the line, which #395's low-threshold alarm counts and pages on. A new
 * 503 code fails this test until it is listed here, so it cannot page (or be
 * silenced) by accident.
 */
const DELIBERATE_503 = [
  'APPOINTMENTS_NOT_AVAILABLE', 'ED_BOARD_NOT_AVAILABLE',
  // notification-api while EMERGENCY_CONTACT_DELIVERY_ENABLED is off (identity-api retries and keeps the alert pending).
  'EMERGENCY_CONTACT_DELIVERY_DISABLED', 'INTEGRATION_PAUSED', 'LAB_REQUEST_GROUPS_UNAVAILABLE', 'NIN_PROVIDER_DEFERRED',
  'OCR_PUBLICATION_PAUSED', 'OFFLINE_ESCROW_UNAVAILABLE', 'ORDER_NOTICES_UNAVAILABLE', 'PATIENT_CHAT_DISABLED', 'PLATFORM_MAINTENANCE',
  'QOREID_DISABLED', 'QOREID_NIN_ONLY_DISABLED', 'QOREID_PATIENT_NIN_BINDING_DISABLED',
];
const SERVER_PROBLEM_503 = [
  'ACCOUNT_DELETION_UNAVAILABLE', 'ADMIN_COMMAND_UNAVAILABLE', 'ADMIN_CONTROL_UNAVAILABLE', 'ADMIN_DATA_UNAVAILABLE',
  'ADMIN_OUTREACH_UNAVAILABLE', 'APPLICATION_RATE_LIMIT_UNAVAILABLE', 'AUTHENTICATION_REQUIRED',
  'BILLING_UNAVAILABLE',
  // Card links (0186) answer 404 while CARD_LINKS_ENABLED is off, so this one is a real problem.
  'CARD_SHARE_UNAVAILABLE', 'CATALOG_UNAVAILABLE', 'CHAT_HISTORY_SOURCE_UNAVAILABLE', 'COLLECTED_FIELDS_UNAVAILABLE',
  'CONSENT_COMMAND_UNAVAILABLE', 'CONSULTATION_DRAFTS_UNAVAILABLE', 'CONTACT_CHANGE_UNAVAILABLE',
  'CONTACT_LOOKUP_UNAVAILABLE', 'DEMO_REQUEST_UNAVAILABLE', 'DEPENDENCY_UNAVAILABLE', 'EHR_SERVICE_AUTH_UNAVAILABLE',
  'EHR_SERVICE_ERROR', 'EHR_SERVICE_UNAVAILABLE', 'EMERGENCY_CONTACTS_UNAVAILABLE',
  'ENROLLMENT_ACTIVATION_UNAVAILABLE', 'ENROLLMENT_CONFIGURATION_UNAVAILABLE', 'ENROLLMENT_EVIDENCE_UNAVAILABLE',
  'ENROLLMENT_RATE_LIMIT_UNAVAILABLE', 'ENROLLMENT_RECONCILIATION_REQUIRED', 'ENROLLMENT_UNAVAILABLE',
  'FACILITY_PROFILE_UNAVAILABLE', 'FACILITY_SETTINGS_UNAVAILABLE', 'GOOGLE_SIGN_IN_UNAVAILABLE',
  'IDENTITY_AUTHORIZATION_DENIED',
  'IDENTITY_SERVICE_ERROR', 'IDENTITY_SERVICE_UNAVAILABLE', 'IDENTITY_WORKLOAD_IDENTITY_INVALID',
  'IDENTITY_WORKLOAD_IDENTITY_UNAVAILABLE', 'INTEGRATION_UNAVAILABLE', 'LAB_ACCESSION_NOT_CREATED',
  'LAB_EXECUTION_NOT_CREATED', 'LAB_IMPORT_NOT_CREATED', 'LAB_RESULT_NOT_CREATED', 'LAB_SCHEMA_NOT_READY',
  'LAB_SERVICE_AUTH_UNAVAILABLE',
  'LAB_SERVICE_ERROR', 'LAB_SERVICE_UNAVAILABLE', 'LAB_SPECIMEN_NOT_CREATED', 'LAB_WORK_ITEM_NOT_CREATED',
  // Also answered while approve is switched off (0175); any database failure answers it too, so it must raise the alarm.
  'MERGE_UNAVAILABLE',
  'METAMAP_AUTH_UNAVAILABLE', 'METAMAP_NOT_CONFIGURED', 'METAMAP_SUBMISSION_UNCONFIRMED', 'MY_ORDERS_UNAVAILABLE',
  'NIN_CHECK_UNAVAILABLE', 'NIN_LINK_UNAVAILABLE', 'NIN_PROTECTION_UNAVAILABLE', 'NIN_PROVIDER_UNAVAILABLE',
  'OCR_CONFIRMATION_NOT_CREATED', 'OCR_JOB_NOT_CREATED', 'OCR_PUBLICATION_NOT_CREATED', 'OCR_USAGE_UNAVAILABLE',
  'OCR_VALIDATION_NOT_CREATED', 'OFFLINE_AUDIT_UNAVAILABLE', 'ORDER_DESTINATIONS_UNAVAILABLE',
  'ORDER_NOTICES_STORE_UNAVAILABLE', 'ORDER_ROUTES_ADMIN_UNAVAILABLE', 'ORDER_ROUTE_UNAVAILABLE',
  'ORGANIZATION_APPLICATION_UNAVAILABLE', 'ORGANIZATION_APPROVAL_UNAVAILABLE', 'ORGANIZATION_COMPLETION_UNAVAILABLE',
  'ORGANIZATION_REVIEW_UNAVAILABLE', 'OTP_DELIVERY_UNAVAILABLE', 'OTP_UNAVAILABLE', 'OUTREACH_CAMPAIGN_UNAVAILABLE',
  'OUTREACH_FOLLOW_UPS_BUSY',
  'OUTREACH_HEALTH_ID_UNAVAILABLE', 'OUTREACH_INVITATION_UNAVAILABLE', 'OUTREACH_ORGANISER_SIGNUP_UNAVAILABLE',
  'OWN_FACILITY_ACCESS_UNAVAILABLE', 'OWN_PHARMACY_SEND_UNAVAILABLE', 'PATIENT_ACCESS_DENIED',
  'PATIENT_CHAT_UNAVAILABLE', 'PATIENT_ENROLLMENT_UNAVAILABLE', 'PATIENT_NIN_BINDING_UNAVAILABLE',
  'PATIENT_PIN_COMMAND_UNAVAILABLE', 'PATIENT_SEARCH_UNAVAILABLE', 'PHARMACY_ACCEPTANCE_UNAVAILABLE',
  'PHARMACY_DISPENSING_NOT_CREATED', 'PHARMACY_IMPORT_NOT_CREATED', 'PHARMACY_REVERSAL_NOT_CREATED',
  'PHARMACY_SCHEMA_NOT_READY', 'PHARMACY_SERVICE_AUTH_UNAVAILABLE', 'PHARMACY_SERVICE_ERROR',
  'PHARMACY_SERVICE_UNAVAILABLE', 'PHARMACY_WORK_ITEM_NOT_CREATED', 'PLATFORM_CONTROL_UNAVAILABLE',
  'PRICING_UNAVAILABLE', 'PROFILE_PROTECTION_UNAVAILABLE', 'PROVIDER_CAC_VERIFICATION_UNAVAILABLE',
  'PROVIDER_ENROLLMENT_ACTIVATION_UNAVAILABLE', 'PROVIDER_ENROLLMENT_RATE_LIMIT_UNAVAILABLE',
  'PROVIDER_ENROLLMENT_UNAVAILABLE', 'QOREID_AUTHENTICATION_FAILED', 'QOREID_CONFIGURATION_INVALID',
  'QOREID_NETWORK_UNAVAILABLE', 'QOREID_PROVIDER_UNAVAILABLE', 'REGISTRATION_CASE_NOT_CREATED',
  'REGISTRATION_WITHOUT_NIN_UNAVAILABLE', 'SELF_SERVICE_FACILITY_REVIEW_UNAVAILABLE',
  'SELF_SERVICE_FACILITY_UNAVAILABLE', 'SERVICE_WORKLOAD_IDENTITY_INVALID', 'SERVICE_WORKLOAD_IDENTITY_UNAVAILABLE',
  'SHARE_UNAVAILABLE', 'SSO_PROVIDER_UNAVAILABLE', 'STAFF_INVITATION_UNAVAILABLE', 'STAFF_MANAGEMENT_UNAVAILABLE',
  'STATUS_DEPENDENCY_UNAVAILABLE', 'SUPPORT_BOT_UNAVAILABLE', 'TURNSTILE_UNAVAILABLE', 'UNCODED_SERVER_PROBLEM',
  'UNKNOWN_PATIENT_UNAVAILABLE', 'VERIFICATION_EVIDENCE_UNAVAILABLE', 'VERIFICATION_QUOTA_UNAVAILABLE',
  'VISIT_QUEUE_UNAVAILABLE', 'VITALS_STATUS_UNAVAILABLE', 'WEB_PUSH_UNAVAILABLE', 'WORKLOAD_IDENTITY_UNAVAILABLE',
];
/**
 * The places that answer a 503 with a code computed at run time (not a string
 * literal), and every code each can produce. A new such place fails the test
 * until it is listed here.
 */
const COMPUTED_503_CODES: Record<string, string[]> = {
  // postJson(..., code): its two callers pass these.
  'services/identity-api/src/identity/metamap-govchecks.client.ts':
    ['METAMAP_SUBMISSION_UNCONFIRMED', 'METAMAP_AUTH_UNAVAILABLE'],
  // `${service}_SERVICE_AUTH_UNAVAILABLE` for service EHR, LAB or PHARMACY.
  'services/ocr-api/src/integrations/owning-service-auth.ts':
    ['EHR_SERVICE_AUTH_UNAVAILABLE', 'LAB_SERVICE_AUTH_UNAVAILABLE', 'PHARMACY_SERVICE_AUTH_UNAVAILABLE'],
};

/*
 * Status tables and other places that choose the status at run time
 * (`new DomainProblem(status, ...)` with `status` not a literal), and the
 * codes each can answer with a 503. A table row with a 503 is also found by
 * itself (TABLE_ROW_503 below), so a new 503 row needs no entry here; a new
 * such place fails the test until it is listed.
 */
const TABLE = 'a status table; its 503 rows, if any, are found by the table-row scan';
const RELAY = (fallback: string) => `relays an upstream service's status and code; an upstream 503 without a code becomes ${fallback}`;
const COMPUTED_STATUS: Record<string, { why: string; codes503: string[] }> = {
  // BILLING_UNAVAILABLE: [503, ...] is found as a table row.
  'services/ehr-api/src/commercial/commercial-errors.ts': { why: TABLE, codes503: [] },
  'services/pharmacy-api/src/pharmacy/stock/billing-errors.ts': { why: TABLE, codes503: [] },
  'services/ehr-api/src/documents/scan-errors.ts': { why: TABLE, codes503: [] },
  'services/ehr-api/src/ehr/order-routes/order-route.problems.ts': { why: TABLE, codes503: [] },
  'services/identity-api/src/identity/self-service-facilities.service.ts': { why: TABLE, codes503: [] },
  'services/identity-api/src/identity/staff-invitation-problems.ts': { why: TABLE, codes503: [] },
  'services/identity-api/src/identity/staff-role-problems.ts': { why: TABLE, codes503: [] },
  'services/identity-api/src/identity/unknown-patients.service.ts': { why: TABLE, codes503: [] },
  'services/identity-api/src/outreach-organisers/outreach-organisers-admin.ts': { why: TABLE, codes503: [] },
  // MERGE_UNAVAILABLE is its own literal 503; no row of its refusal table is one.
  'services/identity-api/src/patient-merges/patient-merges.service.ts': { why: TABLE, codes503: [] },
  'services/lab-api/src/lab/lab-executions.service.ts': { why: TABLE, codes503: [] },
  'services/lab-api/src/lab/lab-order-route.mapping.ts': { why: TABLE, codes503: [] },
  'services/pharmacy-api/src/pharmacy/pharmacy-order-route.mapping.ts': { why: TABLE, codes503: [] },
  'services/pharmacy-api/src/pharmacy/pharmacy.service.ts': { why: TABLE, codes503: [] },
  // Re-creates its own QOREID_TIMEOUT (504) with a Retry-After extension.
  'services/identity-api/src/identity/qoreid-nin-verification.provider.ts': { why: 'same status and code', codes503: [] },
  'services/ehr-api/src/integrations/identity-api.service.ts': { why: RELAY('IDENTITY_SERVICE_ERROR'), codes503: ['IDENTITY_SERVICE_ERROR'] },
  'services/ocr-api/src/integrations/identity-api.service.ts': { why: RELAY('IDENTITY_SERVICE_ERROR'), codes503: ['IDENTITY_SERVICE_ERROR'] },
  'services/ehr-api/src/integrations/lab-api.service.ts': { why: RELAY('LAB_SERVICE_ERROR'), codes503: ['LAB_SERVICE_ERROR'] },
  'services/ocr-api/src/integrations/lab-api.service.ts': { why: RELAY('LAB_SERVICE_ERROR'), codes503: ['LAB_SERVICE_ERROR'] },
  'services/ehr-api/src/integrations/pharmacy-api.service.ts': { why: RELAY('PHARMACY_SERVICE_ERROR'), codes503: ['PHARMACY_SERVICE_ERROR'] },
  'services/ocr-api/src/integrations/pharmacy-api.service.ts': { why: RELAY('PHARMACY_SERVICE_ERROR'), codes503: ['PHARMACY_SERVICE_ERROR'] },
  'services/ocr-api/src/integrations/ehr-api.service.ts': { why: RELAY('EHR_SERVICE_ERROR'), codes503: ['EHR_SERVICE_ERROR'] },
  'services/lab-api/src/identity/remote-identity.provider.ts':
    { why: RELAY('IDENTITY_AUTHORIZATION_DENIED'), codes503: ['IDENTITY_AUTHORIZATION_DENIED'] },
  'services/outreach-api/src/identity/identity.service.ts':
    // The second (healthIdProblem's) relays only a 4xx: a 5xx is 503 OUTREACH_HEALTH_ID_UNAVAILABLE.
    { why: RELAY('IDENTITY_AUTHORIZATION_DENIED'), codes503: ['IDENTITY_AUTHORIZATION_DENIED'] },
  'services/pharmacy-api/src/identity/identity.service.ts':
    { why: RELAY('IDENTITY_AUTHORIZATION_DENIED'), codes503: ['IDENTITY_AUTHORIZATION_DENIED'] },
  'services/lab-api/src/auth/lab-remote-security.guard.ts': { why: RELAY('AUTHENTICATION_REQUIRED'), codes503: ['AUTHENTICATION_REQUIRED'] },
  'services/outreach-api/src/auth/outreach-security.guard.ts': { why: RELAY('AUTHENTICATION_REQUIRED'), codes503: ['AUTHENTICATION_REQUIRED'] },
  'services/pharmacy-api/src/auth/pharmacy-security.guard.ts': { why: RELAY('AUTHENTICATION_REQUIRED'), codes503: ['AUTHENTICATION_REQUIRED'] },
  'services/lab-api/src/lab/patient-results.service.ts': { why: RELAY('PATIENT_ACCESS_DENIED'), codes503: ['PATIENT_ACCESS_DENIED'] },
};

/*
 * Every other mention of 503 (or SERVICE_UNAVAILABLE / ServiceUnavailableException)
 * in the services' source that is not a coded answer, with the number of
 * mentions. A new mention fails the test until it is recognised above or
 * listed here with the reason it answers no request with a 503 code.
 */
const NOT_AN_ANSWER: Record<string, { why: string; mentions: number }> = {
  // labHandoff: { state: 'failed', status: 503, ... } describes one item's lab handoff inside a 2xx answer.
  'services/ehr-api/src/ehr/lab-requests/lab-requests.service.ts': { why: 'a field of a 2xx answer', mentions: 1 },
  // The AWS error name ServiceUnavailableException, retried by the dispatcher.
  'services/event-dispatcher/src/eventbridge.transport.ts': { why: 'an upstream error name', mentions: 1 },
  // dispatcherReadiness: the readiness probe's 503 (no code, answered to the ECS health check, not to a request).
  'services/event-dispatcher/src/status-server.ts': { why: 'readiness probe', mentions: 3 },
  'services/notification-worker/src/status-server.ts': { why: 'readiness probe', mentions: 1 },
  // The System health card's failure reason: an AWS error named ServiceUnavailableException is read as DATABASE_UNAVAILABLE (no answer).
  'services/identity-api/src/admin/dashboard/sections.ts': { why: 'an upstream error name', mentions: 1 },
  // A provider's 503 counts toward the NIN breaker.
  'services/identity-api/src/identity/nin-provider-breaker.ts': { why: 'an upstream status', mentions: 1 },
  // The local single sign-on fake's own 503 (never in production).
  'services/identity-api/src/testing/sso-fake-provider.ts': { why: 'a test fake', mentions: 1 },
  // Anthropic's 503 is retried.
  'services/ocr-worker/src/reading/claude.client.ts': { why: 'an upstream status', mentions: 1 },
  // The hid.server_problem line for server.mjs's 503 SUPPORT_BOT_UNAVAILABLE (found there as a plain answer).
  'services/support-api/src/failure-reporting.mjs': { why: 'the line for an answer found elsewhere', mentions: 1 },
};

/** Comments replaced by spaces, so prose about 503s is not taken for code. */
function withoutComments(text: string): string {
  return text
    .replace(/\/\*[\s\S]*?\*\//g, (comment) => comment.replace(/[^\n]/g, ' '))
    .replace(/(^|[^:'"`\\])\/\/[^\n]*/g, (match, before: string) => before + ' '.repeat(match.length - before.length));
}

const STATUS_503 = String.raw`(?:503|HttpStatus\.SERVICE_UNAVAILABLE)`;
const CODE = String.raw`['"]([A-Z][A-Z0-9_]*)['"]`;
/** Coded 503 answers, each with the code it answers. */
const CODED_503: Array<{ kind: string; pattern: RegExp }> = [
  // throw new DomainProblem(503, 'CODE', ...): literal code, or computed (COMPUTED_503_CODES).
  { kind: 'domain-problem', pattern: new RegExp(String.raw`DomainProblem\(\s*${STATUS_503}\s*,\s*([^,)]*)`, 'g') },
  // A status table row: CODE: [503, 'detail'] (BILLING_UNAVAILABLE in ehr-api and pharmacy-api).
  { kind: 'table-row', pattern: new RegExp(String.raw`\b([A-Z][A-Z0-9_]*)['"]?\s*:\s*\[\s*${STATUS_503}\s*,`, 'g') },
  // A status table row: [503, 'CODE', 'detail'].
  { kind: 'table-row', pattern: new RegExp(String.raw`\[\s*${STATUS_503}\s*,\s*${CODE}`, 'g') },
  // A status table row: CODE: { status: 503, ... }.
  { kind: 'table-row', pattern: new RegExp(String.raw`\b([A-Z][A-Z0-9_]*)['"]?\s*:\s*\{\s*status\s*:\s*${STATUS_503}\b`, 'g') },
  // The code a ProblemDetailsFilter gives an HttpException without one: { 503: 'DEPENDENCY_UNAVAILABLE' }.
  { kind: 'status-default', pattern: new RegExp(String.raw`\b${STATUS_503}\s*:\s*${CODE}`, 'g') },
  // A plain http answer: respond(response, 503, { code: 'CODE' }) (support-api, event-dispatcher's status server).
  { kind: 'plain-answer', pattern: new RegExp(String.raw`\b(?:respond|json)\(\s*[\w.]+\s*,\s*503\s*,\s*\{[^}]*?\bcode\s*:\s*${CODE}[^}]*\}`, 'g') },
  // new ServiceUnavailableException({ ..., code: 'CODE', ... }).
  { kind: 'http-exception', pattern: new RegExp(String.raw`new\s+ServiceUnavailableException\(\s*\{[^}]*?\bcode\s*:\s*${CODE}[^}]*\}`, 'g') },
];
/** new ServiceUnavailableException('...') without a code: the filter's status default, or no code at all. */
const UNCODED_EXCEPTION = /new\s+ServiceUnavailableException\(/g;
const NEST_IMPORT = /import\s*\{[^}]*\}\s*from\s*'@nestjs\/common'/g;
const MENTION = /\b503\b|\bSERVICE_UNAVAILABLE\b|\bServiceUnavailableException\b/g;
const COMPUTED_STATUS_CALL = /DomainProblem\(\s*(?!\d|HttpStatus\.)[A-Za-z_$]/g;

/** The code a ProblemDetailsFilter writes for a 503 HttpException without a code, by service. */
const UNCODED = 'UNCODED_SERVER_PROBLEM';

function serviceOf(path: string): string {
  return path.split('/')[1]!;
}

function answered503Codes() {
  const literal = new Set<string>();
  const computedIn = new Set<string>();
  const computedStatusIn = new Map<string, number>();
  const unaccounted = new Map<string, number>();
  const statusDefault = new Map<string, string>();
  const uncodedExceptionIn = new Set<string>();
  const stripped = files.map(({ path, text }) => ({ path, text: withoutComments(text) }));
  for (const { path, text } of stripped) {
    for (const match of text.matchAll(new RegExp(CODED_503[4]!.pattern))) statusDefault.set(serviceOf(path), match[1]!);
  }
  for (const { path, text } of stripped) {
    const spans: Array<[number, number]> = [];
    for (const { kind, pattern } of CODED_503) {
      for (const match of text.matchAll(new RegExp(pattern))) {
        spans.push([match.index!, match.index! + match[0].length]);
        if (kind === 'domain-problem') {
          const code = /^(['"`])([A-Z][A-Z0-9_]*)\1$/.exec(match[1]!.trim());
          if (code) literal.add(code[2]!);
          else computedIn.add(path);
        } else {
          literal.add(match[1]!);
        }
      }
    }
    for (const match of text.matchAll(UNCODED_EXCEPTION)) {
      if (spans.some(([start, end]) => match.index! >= start && match.index! < end)) continue;
      spans.push([match.index!, match.index! + match[0].length]);
      uncodedExceptionIn.add(path);
      literal.add(statusDefault.get(serviceOf(path)) ?? UNCODED);
    }
    for (const match of text.matchAll(NEST_IMPORT)) spans.push([match.index!, match.index! + match[0].length]);
    for (const match of text.matchAll(MENTION)) {
      if (!spans.some(([start, end]) => match.index! >= start && match.index! < end)) {
        unaccounted.set(path, (unaccounted.get(path) ?? 0) + 1);
      }
    }
    const computed = [...text.matchAll(COMPUTED_STATUS_CALL)].length;
    if (computed > 0) computedStatusIn.set(path, computed);
  }
  return { literal, computedIn, computedStatusIn, unaccounted, uncodedExceptionIn };
}

describe('every 503 the services answer is classified', () => {
  const { literal, computedIn, computedStatusIn, unaccounted } = answered503Codes();
  const answered = new Set([
    ...literal,
    ...Object.values(COMPUTED_503_CODES).flat(),
    ...Object.values(COMPUTED_STATUS).flatMap(({ codes503 }) => codes503),
  ]);

  it('finds the table-driven, plain-http and uncoded 503s', () => {
    // A status table row (ehr-api commercial-errors.ts, pharmacy-api billing-errors.ts).
    expect(literal).toContain('BILLING_UNAVAILABLE');
    // support-api's plain http answer (server.mjs).
    expect(literal).toContain('SUPPORT_BOT_UNAVAILABLE');
    // A ServiceUnavailableException carrying a code (notification-api).
    expect(literal).toContain('EMERGENCY_CONTACT_DELIVERY_DISABLED');
    // A ServiceUnavailableException without one: the filter's default code.
    expect(literal).toContain('DEPENDENCY_UNAVAILABLE');
  });

  it('accounts for every mention of a 503 in the services\' source', () => {
    expect(Object.fromEntries([...unaccounted].sort(([a], [b]) => a.localeCompare(b))))
      .toEqual(Object.fromEntries(Object.entries(NOT_AN_ANSWER).map(([path, { mentions }]) => [path, mentions])));
  });

  it('lists every place that chooses its status at run time', () => {
    expect(Object.fromEntries([...computedStatusIn].sort(([a], [b]) => a.localeCompare(b))))
      .toEqual(Object.fromEntries(Object.keys(COMPUTED_STATUS).sort().map((path) => [path, computedStatusIn.get(path) ?? 0])));
  });

  it('lists every place that computes its 503 code', () => {
    expect([...computedIn].sort()).toEqual(Object.keys(COMPUTED_503_CODES).sort());
  });

  it('lists every code as deliberate or as a real server problem, never both', () => {
    const listed = new Set([...DELIBERATE_503, ...SERVER_PROBLEM_503]);
    expect(DELIBERATE_503.filter((code) => SERVER_PROBLEM_503.includes(code))).toEqual([]);
    expect([...answered].filter((code) => !listed.has(code)).sort()).toEqual([]);
    // No stale entry: each listed code is still answered somewhere.
    expect([...listed].filter((code) => !answered.has(code)).sort()).toEqual([]);
  });

  it('skips exactly the deliberate codes and reports every other', () => {
    expect(DELIBERATE_503.filter((code) => !isDeliberateUnavailable(503, code))).toEqual([]);
    expect(SERVER_PROBLEM_503.filter((code) => isDeliberateUnavailable(503, code))).toEqual([]);
  });
});

/*
 * Every route the seven APIs declare (global prefix api/v1, then the
 * controller's path and the handler's) must stay a valid route tag under the
 * tightened shape rule, or its crash events would lose their route.
 */
function declaredRoutes(): string[] {
  const routes: string[] = [];
  const decorator = /@(Controller|Get|Post|Put|Patch|Delete|All|Head|Options)\(\s*(?:\{\s*path:\s*)?((?:[^,(){}$]|\$\{[A-Z][A-Z0-9_]*\})*)/g;
  for (const { path, text } of files) {
    if (!text.includes('@Controller(')) continue;
    const constants = new Map<string, string>();
    for (const [, name, value] of text.matchAll(/const ([A-Z][A-Z0-9_]*) = '([^']*)'/g)) constants.set(name!, value!);
    const resolve = (raw: string): string => {
      const argument = raw.trim();
      if (argument === '') return '';
      const quoted = /^(['"`])(.*)\1$/s.exec(argument);
      if (quoted) {
        return quoted[2]!.replace(/\$\{([A-Z][A-Z0-9_]*)\}/g, (_, name: string) => {
          if (!constants.has(name)) throw new Error(`${path}: unresolved ${name}`);
          return constants.get(name)!;
        });
      }
      if (constants.has(argument)) return constants.get(argument)!;
      throw new Error(`${path}: unresolved route argument ${argument}`);
    };
    let prefix = '';
    for (const [, kind, argument] of text.matchAll(decorator)) {
      const value = resolve(argument!);
      if (kind === 'Controller') {
        prefix = value;
        continue;
      }
      routes.push(`/${['api/v1', prefix, value].filter(Boolean).join('/')}`.replace(/\/+/g, '/').replace(/(.)\/$/, '$1'));
    }
  }
  return routes;
}

describe('every declared route is a valid route tag', () => {
  const routes = declaredRoutes();

  it('finds the routes', () => {
    expect(routes.length).toBeGreaterThan(200);
    expect(routes).toContain('/api/v1/ehr/patients/:patientId/encounters/:encounterId/lab-requests/:requestId/order-routes/:routeId/withdraw');
  });

  it('keeps each one', () => {
    expect(routes.filter((route) => !isRouteTemplate(route))).toEqual([]);
  });
});
