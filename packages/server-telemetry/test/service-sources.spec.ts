import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { isDeliberateUnavailable, isRouteTemplate } from '../src';

/*
 * Checks against the services' own source (services/<name>/src, not specs),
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
      } else if (entry.name.endsWith('.ts') && !entry.name.endsWith('.spec.ts')) {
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
  'APPOINTMENTS_NOT_AVAILABLE', 'ED_BOARD_NOT_AVAILABLE', 'INTEGRATION_PAUSED', 'LAB_REQUEST_GROUPS_UNAVAILABLE', 'NIN_PROVIDER_DEFERRED',
  'OCR_PUBLICATION_PAUSED', 'OFFLINE_ESCROW_UNAVAILABLE', 'ORDER_NOTICES_UNAVAILABLE', 'PATIENT_CHAT_DISABLED', 'PLATFORM_MAINTENANCE',
  'QOREID_DISABLED', 'QOREID_NIN_ONLY_DISABLED', 'QOREID_PATIENT_NIN_BINDING_DISABLED',
];
const SERVER_PROBLEM_503 = [
  'ACCOUNT_DELETION_UNAVAILABLE', 'ADMIN_COMMAND_UNAVAILABLE', 'ADMIN_CONTROL_UNAVAILABLE', 'ADMIN_DATA_UNAVAILABLE',
  'ADMIN_OUTREACH_UNAVAILABLE', 'APPLICATION_RATE_LIMIT_UNAVAILABLE', 'CATALOG_UNAVAILABLE',
  'CHAT_HISTORY_SOURCE_UNAVAILABLE', 'COLLECTED_FIELDS_UNAVAILABLE', 'CONSENT_COMMAND_UNAVAILABLE',
  'CONSULTATION_DRAFTS_UNAVAILABLE', 'CONTACT_CHANGE_UNAVAILABLE', 'CONTACT_LOOKUP_UNAVAILABLE',
  'DEMO_REQUEST_UNAVAILABLE', 'DEPENDENCY_UNAVAILABLE', 'EHR_SERVICE_AUTH_UNAVAILABLE', 'EHR_SERVICE_UNAVAILABLE',
  'EMERGENCY_CONTACTS_UNAVAILABLE', 'ENROLLMENT_ACTIVATION_UNAVAILABLE', 'ENROLLMENT_CONFIGURATION_UNAVAILABLE',
  'ENROLLMENT_EVIDENCE_UNAVAILABLE', 'ENROLLMENT_RATE_LIMIT_UNAVAILABLE', 'ENROLLMENT_RECONCILIATION_REQUIRED',
  'ENROLLMENT_UNAVAILABLE', 'FACILITY_PROFILE_UNAVAILABLE', 'GOOGLE_SIGN_IN_UNAVAILABLE',
  'IDENTITY_SERVICE_UNAVAILABLE', 'IDENTITY_WORKLOAD_IDENTITY_INVALID', 'IDENTITY_WORKLOAD_IDENTITY_UNAVAILABLE',
  'INTEGRATION_UNAVAILABLE', 'LAB_ACCESSION_NOT_CREATED', 'LAB_EXECUTION_NOT_CREATED', 'LAB_IMPORT_NOT_CREATED',
  'LAB_RESULT_NOT_CREATED', 'LAB_SERVICE_AUTH_UNAVAILABLE', 'LAB_SERVICE_UNAVAILABLE', 'LAB_SPECIMEN_NOT_CREATED',
  'LAB_WORK_ITEM_NOT_CREATED', 'METAMAP_AUTH_UNAVAILABLE', 'METAMAP_NOT_CONFIGURED', 'METAMAP_SUBMISSION_UNCONFIRMED',
  'MY_ORDERS_UNAVAILABLE', 'NIN_CHECK_UNAVAILABLE', 'NIN_LINK_UNAVAILABLE', 'NIN_PROTECTION_UNAVAILABLE',
  'NIN_PROVIDER_UNAVAILABLE', 'OCR_CONFIRMATION_NOT_CREATED', 'OCR_JOB_NOT_CREATED', 'OCR_PUBLICATION_NOT_CREATED',
  'OCR_USAGE_UNAVAILABLE', 'OCR_VALIDATION_NOT_CREATED', 'OFFLINE_AUDIT_UNAVAILABLE', 'ORDER_DESTINATIONS_UNAVAILABLE',
  'ORDER_ROUTES_ADMIN_UNAVAILABLE', 'ORDER_ROUTE_UNAVAILABLE', 'ORGANIZATION_APPLICATION_UNAVAILABLE',
  'ORGANIZATION_APPROVAL_UNAVAILABLE', 'ORGANIZATION_COMPLETION_UNAVAILABLE', 'ORGANIZATION_REVIEW_UNAVAILABLE',
  'OTP_DELIVERY_UNAVAILABLE', 'OTP_UNAVAILABLE', 'OUTREACH_CAMPAIGN_UNAVAILABLE', 'OUTREACH_HEALTH_ID_UNAVAILABLE',
  'OUTREACH_INVITATION_UNAVAILABLE', 'OUTREACH_ORGANISER_SIGNUP_UNAVAILABLE', 'OWN_FACILITY_ACCESS_UNAVAILABLE',
  'OWN_PHARMACY_SEND_UNAVAILABLE', 'PATIENT_CHAT_UNAVAILABLE', 'PATIENT_ENROLLMENT_UNAVAILABLE',
  'PATIENT_NIN_BINDING_UNAVAILABLE', 'PATIENT_PIN_COMMAND_UNAVAILABLE', 'PATIENT_SEARCH_UNAVAILABLE',
  'PHARMACY_ACCEPTANCE_UNAVAILABLE', 'PHARMACY_DISPENSING_NOT_CREATED', 'PHARMACY_IMPORT_NOT_CREATED',
  'PHARMACY_REVERSAL_NOT_CREATED', 'PHARMACY_SCHEMA_NOT_READY', 'PHARMACY_SERVICE_AUTH_UNAVAILABLE',
  'PHARMACY_SERVICE_UNAVAILABLE', 'PHARMACY_WORK_ITEM_NOT_CREATED', 'PLATFORM_CONTROL_UNAVAILABLE',
  'PRICING_UNAVAILABLE', 'PROFILE_PROTECTION_UNAVAILABLE', 'PROVIDER_CAC_VERIFICATION_UNAVAILABLE',
  'PROVIDER_ENROLLMENT_ACTIVATION_UNAVAILABLE', 'PROVIDER_ENROLLMENT_RATE_LIMIT_UNAVAILABLE',
  'PROVIDER_ENROLLMENT_UNAVAILABLE', 'QOREID_AUTHENTICATION_FAILED', 'QOREID_CONFIGURATION_INVALID',
  'QOREID_NETWORK_UNAVAILABLE', 'QOREID_PROVIDER_UNAVAILABLE', 'REGISTRATION_CASE_NOT_CREATED',
  'REGISTRATION_WITHOUT_NIN_UNAVAILABLE', 'SELF_SERVICE_FACILITY_REVIEW_UNAVAILABLE',
  'SELF_SERVICE_FACILITY_UNAVAILABLE', 'SERVICE_WORKLOAD_IDENTITY_INVALID', 'SERVICE_WORKLOAD_IDENTITY_UNAVAILABLE',
  'SHARE_UNAVAILABLE', 'SSO_PROVIDER_UNAVAILABLE', 'STAFF_INVITATION_UNAVAILABLE', 'STAFF_MANAGEMENT_UNAVAILABLE',
  'TURNSTILE_UNAVAILABLE', 'UNKNOWN_PATIENT_UNAVAILABLE', 'VERIFICATION_EVIDENCE_UNAVAILABLE',
  'VERIFICATION_QUOTA_UNAVAILABLE', 'VISIT_QUEUE_UNAVAILABLE', 'VITALS_STATUS_UNAVAILABLE', 'WEB_PUSH_UNAVAILABLE',
  'WORKLOAD_IDENTITY_UNAVAILABLE',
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

function answered503Codes(): { literal: Set<string>; computedIn: Set<string> } {
  const literal = new Set<string>();
  const computedIn = new Set<string>();
  const problem = /DomainProblem\(\s*(?:503|HttpStatus\.SERVICE_UNAVAILABLE)\s*,\s*([^,)]*)/g;
  for (const { path, text } of files) {
    for (const match of text.matchAll(problem)) {
      const code = /^(['"`])([A-Z][A-Z0-9_]*)\1$/.exec(match[1]!.trim());
      if (code) literal.add(code[2]!);
      else computedIn.add(path);
    }
  }
  return { literal, computedIn };
}

describe('every 503 the services answer is classified', () => {
  const { literal, computedIn } = answered503Codes();
  const answered = new Set([...literal, ...Object.values(COMPUTED_503_CODES).flat()]);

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
