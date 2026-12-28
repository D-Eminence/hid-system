import assert from 'node:assert/strict';
import test from 'node:test';
import { App } from 'aws-cdk-lib';
import { Template } from 'aws-cdk-lib/assertions';
import { environmentConfig, environmentSettingsFrom, environmentSettingVariables, externalAwsEnvironment,
  type EnvironmentSettings } from '../src/config.js';
import { readFileSync } from 'node:fs';
import { HidCostGovernanceStack } from '../src/cost-governance-stack.js';
import { HidRegionalStack } from '../src/hid-regional-stack.js';
import { costInventory } from '../src/cost-inventory.js';
import { browserPaths, databaseConnectionDemand, validateDatabaseConnectionBudget,
  workloadNames, workloadScale } from '../src/workloads.js';

interface Resource {
  readonly Type: string;
  readonly Properties?: Record<string, unknown>;
  readonly DeletionPolicy?: string;
  readonly UpdateReplacePolicy?: string;
}

const application = new App();
const configuration = environmentConfig('production');
const regionalStack = new HidRegionalStack(application, 'RegionalTest', { configuration });
const regional = Template.fromStack(regionalStack).toJSON() as {
  readonly Parameters: Record<string, Record<string, unknown>>;
  readonly Resources: Record<string, Resource>;
};
const stagingApplication = new App();
const stagingRegionalStack = new HidRegionalStack(stagingApplication, 'StagingRegionalTest', {
  configuration: environmentConfig('staging', { stagingMode: 'economy' }),
});
const stagingRegional = Template.fromStack(stagingRegionalStack).toJSON() as {
  readonly Parameters: Record<string, Record<string, unknown>>;
  readonly Resources: Record<string, Resource>;
};
const sleepConfiguration = environmentConfig('staging', { stagingMode: 'sleep' });
const sleepApplication = new App();
const sleepRegional = Template.fromStack(new HidRegionalStack(sleepApplication, 'SleepRegionalTest', {
  configuration: sleepConfiguration,
})).toJSON() as typeof regional;
const fidelityConfiguration = environmentConfig('staging', { stagingMode: 'fidelity' });
const fidelityApplication = new App();
const fidelityRegional = Template.fromStack(new HidRegionalStack(fidelityApplication, 'FidelityRegionalTest', {
  configuration: fidelityConfiguration,
})).toJSON() as typeof regional;
const qoreIdStagingApplication = new App();
const qoreIdStagingRegional = Template.fromStack(new HidRegionalStack(qoreIdStagingApplication, 'QoreIdStagingRegionalTest', {
  configuration: environmentConfig('staging', { stagingMode: 'economy', qoreIdEnabled: 'true' }),
})).toJSON() as typeof regional;
const ownWorkPatientCardApplication = new App();
const ownWorkPatientCardRegional = Template.fromStack(new HidRegionalStack(ownWorkPatientCardApplication,
  'OwnWorkPatientCardRegionalTest', {
    configuration: environmentConfig('staging', { stagingMode: 'economy', ownWorkPatientCardEnabled: 'true' }),
  })).toJSON() as typeof regional;
const prescriptionDispensingDetailsApplication = new App();
const prescriptionDispensingDetailsRegional = Template.fromStack(new HidRegionalStack(prescriptionDispensingDetailsApplication,
  'PrescriptionDispensingDetailsRegionalTest', {
    configuration: environmentConfig('staging', { stagingMode: 'economy', prescriptionDispensingDetailsEnabled: 'true' }),
  })).toJSON() as typeof regional;
const facilitySelectionKeepApplication = new App();
const facilitySelectionKeepRegional = Template.fromStack(new HidRegionalStack(facilitySelectionKeepApplication,
  'FacilitySelectionKeepRegionalTest', {
    configuration: environmentConfig('staging', { stagingMode: 'economy', staffFacilitySelectionMode: 'keep' }),
  })).toJSON() as typeof regional;
const facilitySelectionAskApplication = new App();
const facilitySelectionAskRegional = Template.fromStack(new HidRegionalStack(facilitySelectionAskApplication,
  'FacilitySelectionAskRegionalTest', {
    configuration: environmentConfig('production', { staffFacilitySelectionMode: 'ask' }),
  })).toJSON() as typeof regional;
const openPatientApplication = new App();
const openPatientRegional = Template.fromStack(new HidRegionalStack(openPatientApplication,
  'OpenPatientRegionalTest', {
    configuration: environmentConfig('staging', { stagingMode: 'economy', staffOpenPatientEnabled: 'true' }),
  })).toJSON() as typeof regional;
const mergeRequestsApplication = new App();
const mergeRequestsRegional = Template.fromStack(new HidRegionalStack(mergeRequestsApplication,
  'MergeRequestsRegionalTest', {
    configuration: environmentConfig('production', { patientMergeRequestsEnabled: 'true' }),
  })).toJSON() as typeof regional;
const mergeApproveApplication = new App();
const mergeApproveRegional = Template.fromStack(new HidRegionalStack(mergeApproveApplication,
  'MergeApproveRegionalTest', {
    configuration: environmentConfig('production', { patientMergeRequestsEnabled: 'true', patientMergeApproveEnabled: 'true' }),
  })).toJSON() as typeof regional;
const communityHealthWorkerApplication = new App();
const communityHealthWorkerRegional = Template.fromStack(new HidRegionalStack(communityHealthWorkerApplication,
  'CommunityHealthWorkerRegionalTest', {
    configuration: environmentConfig('production', { communityHealthWorkerEnabled: 'true' }),
  })).toJSON() as typeof regional;

function resources(template: typeof regional, type: string): Array<[string, Resource]> {
  return Object.entries(template.Resources).filter(([, resource]) => resource.Type === type);
}

function properties(template: typeof regional, type: string): Array<Record<string, unknown>> {
  return resources(template, type).map(([, resource]) => resource.Properties ?? {});
}

function statements(): Array<Record<string, unknown>> {
  return properties(regional, 'AWS::IAM::Policy').flatMap((policy) => {
    const document = policy.PolicyDocument as { readonly Statement?: Array<Record<string, unknown>> } | undefined;
    return document?.Statement ?? [];
  });
}

test('environment names are typed and production is multi-AZ', () => {
  assert.equal(configuration.name, 'production');
  assert.equal(configuration.databaseMultiAz, true);
  assert.equal(configuration.availabilityZones, 3);
  assert.equal(configuration.publicApiSubdomain, 'api');
  assert.throws(() => environmentConfig('staging'), /HID_STAGING_MODE/);
  assert.throws(() => environmentConfig('production', { stagingMode: 'sleep' }), /valid only/);
  assert.throws(() => environmentConfig('staging', { stagingMode: 'economy', qoreIdEnabled: 'enabled' }), /HID_QOREID_ENABLED/);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy' }).qoreIdEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', qoreIdEnabled: 'true' }).qoreIdEnabled, true);
  assert.throws(() => environmentConfig('staging', { stagingMode: 'economy', ownWorkPatientCardEnabled: 'enabled' }),
    /HID_OWN_WORK_PATIENT_CARD_ENABLED must be true or false when supplied/);
  assert.throws(() => environmentConfig('production', { ownWorkPatientCardEnabled: 'TRUE' }), /HID_OWN_WORK_PATIENT_CARD_ENABLED/);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy' }).ownWorkPatientCardEnabled, false);
  assert.equal(environmentConfig('production').ownWorkPatientCardEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', ownWorkPatientCardEnabled: 'false' }).ownWorkPatientCardEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', ownWorkPatientCardEnabled: 'true' }).ownWorkPatientCardEnabled, true);
  assert.equal(environmentConfig('production', { ownWorkPatientCardEnabled: 'true' }).ownWorkPatientCardEnabled, true);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', ownWorkPatientCardEnabled: 'true' }).qoreIdEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', qoreIdEnabled: 'true' }).ownWorkPatientCardEnabled, false);
  assert.throws(() => environmentConfig('staging', { stagingMode: 'economy', prescriptionDispensingDetailsEnabled: 'enabled' }),
    /HID_PRESCRIPTION_DISPENSING_DETAILS_ENABLED must be true or false when supplied/);
  assert.throws(() => environmentConfig('production', { prescriptionDispensingDetailsEnabled: 'TRUE' }),
    /HID_PRESCRIPTION_DISPENSING_DETAILS_ENABLED/);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy' }).prescriptionDispensingDetailsEnabled, false);
  assert.equal(environmentConfig('production').prescriptionDispensingDetailsEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', prescriptionDispensingDetailsEnabled: 'false' }).prescriptionDispensingDetailsEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', prescriptionDispensingDetailsEnabled: 'true' }).prescriptionDispensingDetailsEnabled, true);
  assert.equal(environmentConfig('production', { prescriptionDispensingDetailsEnabled: 'true' }).prescriptionDispensingDetailsEnabled, true);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', prescriptionDispensingDetailsEnabled: 'true' }).qoreIdEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', prescriptionDispensingDetailsEnabled: 'true' }).ownWorkPatientCardEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', qoreIdEnabled: 'true', ownWorkPatientCardEnabled: 'true' }).prescriptionDispensingDetailsEnabled, false);
  // 0129: a staff member's chosen facility, kept per sign-in. Off unless keep
  // or ask is given at synth time; anything else refuses to synthesize.
  for (const invalid of ['on', 'true', 'false', 'KEEP', ' keep', 'keep ', '', 'default']) {
    assert.throws(() => environmentConfig('staging', { stagingMode: 'economy', staffFacilitySelectionMode: invalid }),
      /HID_STAFF_FACILITY_SELECTION_MODE must be off, keep or ask when supplied/);
  }
  assert.throws(() => environmentConfig('production', { staffFacilitySelectionMode: 'Ask' }), /HID_STAFF_FACILITY_SELECTION_MODE/);
  assert.equal(environmentConfig('development').staffFacilitySelectionMode, 'off');
  assert.equal(environmentConfig('staging', { stagingMode: 'economy' }).staffFacilitySelectionMode, 'off');
  assert.equal(environmentConfig('staging', { stagingMode: 'sleep' }).staffFacilitySelectionMode, 'off');
  // SX-8 (0140): the open patient kept across a reload. Off unless true is
  // given at synth time; anything else refuses to synthesize.
  for (const invalid of ['on', 'TRUE', 'True', ' true', 'true ', '', '1', 'yes']) {
    assert.throws(() => environmentConfig('staging', { stagingMode: 'economy', staffOpenPatientEnabled: invalid }),
      /HID_STAFF_OPEN_PATIENT_ENABLED must be true or false when supplied/);
  }
  assert.equal(environmentConfig('development').staffOpenPatientEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy' }).staffOpenPatientEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', staffFacilitySelectionMode: 'keep' }).staffOpenPatientEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', staffOpenPatientEnabled: 'false' }).staffOpenPatientEnabled, false);
  assert.equal(environmentConfig('production', { staffOpenPatientEnabled: 'true' }).staffOpenPatientEnabled, true);
  assert.equal(environmentSettingsFrom({ HID_STAFF_OPEN_PATIENT_ENABLED: 'true' }).staffOpenPatientEnabled, 'true');
  // ID-8a (0174): merge requests and the review list. Off unless true is given
  // at synth time; anything else refuses to synthesize.
  for (const invalid of ['on', 'TRUE', 'True', ' true', 'true ', '', '1', 'yes']) {
    assert.throws(() => environmentConfig('staging', { stagingMode: 'economy', patientMergeRequestsEnabled: invalid }),
      /HID_PATIENT_MERGE_REQUESTS_ENABLED must be true or false when supplied/);
  }
  assert.equal(environmentConfig('development').patientMergeRequestsEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy' }).patientMergeRequestsEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', staffOpenPatientEnabled: 'true' }).patientMergeRequestsEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', patientMergeRequestsEnabled: 'false' }).patientMergeRequestsEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', patientMergeRequestsEnabled: 'true' }).patientMergeRequestsEnabled, true);
  assert.equal(environmentConfig('production', { patientMergeRequestsEnabled: 'true' }).patientMergeRequestsEnabled, true);
  assert.equal(environmentConfig('production', { patientMergeRequestsEnabled: 'true' }).staffOpenPatientEnabled, false);
  assert.equal(environmentSettingsFrom({ HID_PATIENT_MERGE_REQUESTS_ENABLED: 'true' }).patientMergeRequestsEnabled, 'true');
  // ID-8b (0175): approve and undo. Off unless true is given at synth time;
  // anything else refuses to synthesize; independent of the requests setting.
  for (const invalid of ['on', 'TRUE', 'True', ' true', 'true ', '', '1', 'yes']) {
    assert.throws(() => environmentConfig('staging', { stagingMode: 'economy', patientMergeApproveEnabled: invalid }),
      /HID_PATIENT_MERGE_APPROVE_ENABLED must be true or false when supplied/);
  }
  assert.equal(environmentConfig('development').patientMergeApproveEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy' }).patientMergeApproveEnabled, false);
  assert.equal(environmentConfig('production', { patientMergeRequestsEnabled: 'true' }).patientMergeApproveEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', patientMergeApproveEnabled: 'false' }).patientMergeApproveEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', patientMergeApproveEnabled: 'true' }).patientMergeApproveEnabled, true);
  assert.equal(environmentConfig('production', { patientMergeApproveEnabled: 'true' }).patientMergeApproveEnabled, true);
  assert.equal(environmentConfig('production', { patientMergeApproveEnabled: 'true' }).patientMergeRequestsEnabled, false);
  assert.equal(environmentSettingsFrom({ HID_PATIENT_MERGE_APPROVE_ENABLED: 'true' }).patientMergeApproveEnabled, 'true');
  // CHW-1 (0176): the community health worker role offered by identity-api.
  // Off unless true is given at synth time; anything else refuses to synthesize.
  for (const invalid of ['on', 'TRUE', 'True', ' true', 'true ', '', '1', 'yes']) {
    assert.throws(() => environmentConfig('staging', { stagingMode: 'economy', communityHealthWorkerEnabled: invalid }),
      /HID_COMMUNITY_HEALTH_WORKER_ENABLED must be true or false when supplied/);
  }
  assert.equal(environmentConfig('development').communityHealthWorkerEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy' }).communityHealthWorkerEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', staffOpenPatientEnabled: 'true' }).communityHealthWorkerEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', communityHealthWorkerEnabled: 'false' }).communityHealthWorkerEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', communityHealthWorkerEnabled: 'true' }).communityHealthWorkerEnabled, true);
  assert.equal(environmentConfig('production', { communityHealthWorkerEnabled: 'true' }).communityHealthWorkerEnabled, true);
  assert.equal(environmentConfig('production', { communityHealthWorkerEnabled: 'true' }).staffOpenPatientEnabled, false);
  assert.equal(environmentSettingsFrom({ HID_COMMUNITY_HEALTH_WORKER_ENABLED: 'true' }).communityHealthWorkerEnabled, 'true');
  assert.equal(environmentConfig('production').staffFacilitySelectionMode, 'off');
  for (const mode of ['off', 'keep', 'ask'] as const) {
    assert.equal(environmentConfig('staging', { stagingMode: 'economy', staffFacilitySelectionMode: mode }).staffFacilitySelectionMode, mode);
    assert.equal(environmentConfig('production', { staffFacilitySelectionMode: mode }).staffFacilitySelectionMode, mode);
  }
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', qoreIdEnabled: 'true' }).staffFacilitySelectionMode, 'off');
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', staffFacilitySelectionMode: 'keep' }).qoreIdEnabled, false);
  // Each opt-in leaves the others as they were.
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', ownWorkPatientCardEnabled: 'true', prescriptionDispensingDetailsEnabled: 'true' }).staffFacilitySelectionMode, 'off');
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', staffFacilitySelectionMode: 'keep' }).ownWorkPatientCardEnabled, false);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy', staffFacilitySelectionMode: 'keep' }).prescriptionDispensingDetailsEnabled, false);
  assert.equal(environmentConfig('production', { ownWorkPatientCardEnabled: 'true', prescriptionDispensingDetailsEnabled: 'true', staffFacilitySelectionMode: 'ask' }).staffFacilitySelectionMode, 'ask');
  assert.equal(environmentConfig('production', { ownWorkPatientCardEnabled: 'true', prescriptionDispensingDetailsEnabled: 'true', staffFacilitySelectionMode: 'ask' }).ownWorkPatientCardEnabled, true);
  assert.equal(environmentConfig('production', { ownWorkPatientCardEnabled: 'true', prescriptionDispensingDetailsEnabled: 'true', staffFacilitySelectionMode: 'ask' }).prescriptionDispensingDetailsEnabled, true);
  assert.equal(environmentConfig('staging', { stagingMode: 'economy' }).publicApiSubdomain, 'api.staging');
  assert.deepEqual(environmentConfig('staging', { stagingMode: 'economy' }).browserSubdomains, [
    'staging', 'ehr.staging', 'lab.staging', 'pharmacy.staging', 'migrate.staging', 'outreach.staging', 'admin.staging',
  ]);
  assert.deepEqual(environmentConfig('production').browserSubdomains, [
    'www', 'ehr', 'lab', 'pharmacy', 'migrate', 'outreach', 'admin',
  ]);
});

test('account and region are both external or both absent', () => {
  assert.deepEqual(externalAwsEnvironment(undefined, undefined), undefined);
  assert.throws(() => externalAwsEnvironment('123456789012', undefined));
  assert.deepEqual(externalAwsEnvironment('123456789012', 'eu-west-1'), {
    account: '123456789012', region: 'eu-west-1',
  });
});

test('each setting is named, read by its own variable, and changes only its own field', () => {
  // Every setting has exactly one variable, and the names are the ones the deploy workflows set.
  assert.deepEqual(environmentSettingVariables, {
    stagingMode: 'HID_STAGING_MODE',
    qoreIdEnabled: 'HID_QOREID_ENABLED',
    ownWorkPatientCardEnabled: 'HID_OWN_WORK_PATIENT_CARD_ENABLED',
    prescriptionDispensingDetailsEnabled: 'HID_PRESCRIPTION_DISPENSING_DETAILS_ENABLED',
    staffFacilitySelectionMode: 'HID_STAFF_FACILITY_SELECTION_MODE',
    staffOpenPatientEnabled: 'HID_STAFF_OPEN_PATIENT_ENABLED',
    patientMergeRequestsEnabled: 'HID_PATIENT_MERGE_REQUESTS_ENABLED',
    patientMergeApproveEnabled: 'HID_PATIENT_MERGE_APPROVE_ENABLED',
    communityHealthWorkerEnabled: 'HID_COMMUNITY_HEALTH_WORKER_ENABLED',
  });
  assert.equal(new Set(Object.values(environmentSettingVariables)).size, Object.keys(environmentSettingVariables).length);
  // Read from an environment by name; unset and unrelated variables are left out.
  assert.deepEqual(environmentSettingsFrom({
    HID_INFRA_ENV: 'staging', HID_STAGING_MODE: 'economy', HID_QOREID_ENABLED: 'true',
    HID_OWN_WORK_PATIENT_CARD_ENABLED: 'false', HID_PRESCRIPTION_DISPENSING_DETAILS_ENABLED: 'true',
    HID_STAFF_FACILITY_SELECTION_MODE: 'ask', HID_STAFF_OPEN_PATIENT_ENABLED: 'true',
    HID_PATIENT_MERGE_REQUESTS_ENABLED: 'false', HID_PATIENT_MERGE_APPROVE_ENABLED: 'true',
    HID_COMMUNITY_HEALTH_WORKER_ENABLED: 'false', HID_SOMETHING_ELSE: 'true', PATH: '/usr/bin',
  }), {
    stagingMode: 'economy', qoreIdEnabled: 'true', ownWorkPatientCardEnabled: 'false',
    prescriptionDispensingDetailsEnabled: 'true', staffFacilitySelectionMode: 'ask', staffOpenPatientEnabled: 'true',
    patientMergeRequestsEnabled: 'false', patientMergeApproveEnabled: 'true', communityHealthWorkerEnabled: 'false',
  });
  assert.deepEqual(environmentSettingsFrom({}), {});
  assert.deepEqual(environmentSettingsFrom({ HID_QOREID_ENABLED: undefined }), {});
  // Setting any one switch alone changes that field and no other: the swap positional arguments allowed.
  const base = environmentConfig('production');
  const alone: Array<[keyof EnvironmentSettings, string, Partial<ReturnType<typeof environmentConfig>>]> = [
    ['qoreIdEnabled', 'true', { qoreIdEnabled: true }],
    ['ownWorkPatientCardEnabled', 'true', { ownWorkPatientCardEnabled: true }],
    ['prescriptionDispensingDetailsEnabled', 'true', { prescriptionDispensingDetailsEnabled: true }],
    ['staffFacilitySelectionMode', 'keep', { staffFacilitySelectionMode: 'keep' }],
    ['staffOpenPatientEnabled', 'true', { staffOpenPatientEnabled: true }],
    ['patientMergeRequestsEnabled', 'true', { patientMergeRequestsEnabled: true }],
    ['patientMergeApproveEnabled', 'true', { patientMergeApproveEnabled: true }],
    ['communityHealthWorkerEnabled', 'true', { communityHealthWorkerEnabled: true }],
  ];
  for (const [name, value, changed] of alone) {
    const fromSettings = environmentConfig('production', { [name]: value });
    assert.deepEqual(fromSettings, { ...base, ...changed }, name);
    // The same through the environment variable.
    assert.deepEqual(environmentConfig('production', environmentSettingsFrom({ [environmentSettingVariables[name]]: value })),
      fromSettings, environmentSettingVariables[name]);
  }
  // A positional value from an unchecked JavaScript caller is refused, not read as a setting.
  assert.throws(() => environmentConfig('staging', 'economy' as unknown as EnvironmentSettings),
    /takes its settings by name.*received string/);
  // An unknown name is refused, not ignored (a misspelt setting built outside an object literal).
  assert.throws(() => environmentConfig('production', { qoreIDEnabled: 'true' } as unknown as EnvironmentSettings),
    /Unknown environment setting qoreIDEnabled/);
  // The CDK entry reads every setting by its variable, never by position.
  const entry = readFileSync(new URL('../bin/hid-infrastructure.ts', import.meta.url), 'utf8');
  assert.match(entry, /environmentConfig\(process\.env\.HID_INFRA_ENV, environmentSettingsFrom\(process\.env\)\)/);
  assert.doesNotMatch(entry, /process\.env\.HID_(STAGING_MODE|QOREID_ENABLED|OWN_WORK|PRESCRIPTION|STAFF_FACILITY|STAFF_OPEN)/);
});

test('staging requires the selected Novu region while production configuration is unchanged', () => {
  for (const template of [stagingRegional, fidelityRegional, sleepRegional]) {
    assert.deepEqual(template.Parameters.StagingNovuApiUrl?.AllowedValues,
      ['https://api.novu.co', 'https://eu.api.novu.co']);
    assert.equal(template.Parameters.StagingNovuApiUrl?.Default, undefined);
    const task = resources(template, 'AWS::ECS::TaskDefinition')
      .find(([id]) => id.startsWith('NotificationWorkerTaskDefinition'))?.[1];
    assert.ok(task);
    const containers = task.Properties!.ContainerDefinitions as Array<{ Name: string; Environment: Array<{ Name: string; Value: unknown }> }>;
    const worker = containers.find(container => container.Name === 'notification-worker');
    assert.ok(worker);
    assert.deepEqual(worker.Environment.find(entry => entry.Name === 'NOVU_API_URL')?.Value, { Ref: 'StagingNovuApiUrl' });
  }
  assert.equal(regional.Parameters.StagingNovuApiUrl, undefined);
  const serialized = JSON.stringify(regional);
  assert.ok(!serialized.includes('StagingNovuApiUrl'));
});

test('RDS is private', () => {
  const [database] = properties(regional, 'AWS::RDS::DBInstance');
  assert.equal(database!.PubliclyAccessible, false);
});

test('internal HTTPS ingress is limited to the eight owner-service security groups', () => {
  const allowedSourcePrefixes = [
    'IdentityApi', 'EhrApi', 'LabApi', 'PharmacyApi', 'OcrApi', 'OutreachApi',
    'NotificationApi', 'NotificationWorker',
  ];
  for (const template of [regional, stagingRegional, fidelityRegional]) {
    const internal = resources(template, 'AWS::EC2::SecurityGroup').find(([, group]) =>
      group.Properties?.GroupDescription === 'Internal HTTPS service boundary for server-to-server calls');
    assert.ok(internal);
    const [internalId, internalGroup] = internal;
    assert.deepEqual(internalGroup.Properties?.SecurityGroupIngress ?? [], [],
      'the listener must not add an inline world-open ingress rule');

    const ingress = properties(template, 'AWS::EC2::SecurityGroupIngress').filter((rule) =>
      JSON.stringify(rule.GroupId) === JSON.stringify({ 'Fn::GetAtt': [internalId, 'GroupId'] }));
    assert.equal(ingress.length, allowedSourcePrefixes.length);
    const actualSources = new Set<string>();
    for (const rule of ingress) {
      assert.equal(rule.IpProtocol, 'tcp');
      assert.equal(rule.FromPort, 443);
      assert.equal(rule.ToPort, 443);
      assert.equal(rule.CidrIp, undefined);
      assert.equal(rule.CidrIpv6, undefined);
      const source = rule.SourceSecurityGroupId as { readonly 'Fn::GetAtt': readonly string[] };
      assert.deepEqual(source['Fn::GetAtt'].slice(1), ['GroupId']);
      actualSources.add(source['Fn::GetAtt'][0]!);
    }
    const expectedSources = allowedSourcePrefixes.map((prefix) => {
      const source = resources(template, 'AWS::EC2::SecurityGroup').find(([id]) =>
        id.startsWith(`${prefix}SecurityGroup`));
      assert.ok(source, `missing ${prefix} source security group`);
      return source[0];
    });
    assert.deepEqual(actualSources, new Set(expectedSources));
  }
  assert.equal(resources(sleepRegional, 'AWS::EC2::SecurityGroup').some(([, group]) =>
    group.Properties?.GroupDescription === 'Internal HTTPS service boundary for server-to-server calls'), false);
});

test('RDS is encrypted with a customer-managed KMS key', () => {
  const [database] = properties(regional, 'AWS::RDS::DBInstance');
  assert.equal(database!.StorageEncrypted, true);
  assert.ok(database!.KmsKeyId);
});

test('production RDS has deletion protection, Multi-AZ, backups, and final snapshot behavior', () => {
  const databaseResource = resources(regional, 'AWS::RDS::DBInstance')[0]?.[1];
  assert.ok(databaseResource);
  assert.equal(databaseResource.Properties!.DeletionProtection, true);
  assert.equal(databaseResource.Properties!.MultiAZ, true);
  assert.equal(databaseResource.Properties!.BackupRetentionPeriod, 35);
  assert.equal(databaseResource.DeletionPolicy, 'Snapshot');
});

test('staging snapshots only RDS and uses supported retention elsewhere', () => {
  for (const resource of Object.values(stagingRegional.Resources)) {
    if (resource.Type === 'AWS::RDS::DBInstance') {
      assert.equal(resource.DeletionPolicy, 'Snapshot');
      assert.equal(resource.UpdateReplacePolicy, 'Snapshot');
      continue;
    }
    assert.notEqual(resource.DeletionPolicy, 'Snapshot');
    assert.notEqual(resource.UpdateReplacePolicy, 'Snapshot');
  }
});

test('RDS uses PostgreSQL 16 family without a pinned minor version', () => {
  const [database] = properties(regional, 'AWS::RDS::DBInstance');
  assert.equal(database!.Engine, 'postgres');
  assert.equal(database!.EngineVersion, '16');
  const [parameterGroup] = properties(regional, 'AWS::RDS::DBParameterGroup');
  assert.equal(parameterGroup!.Family, 'postgres16');
});

test('database security-group ingress never uses a world CIDR', () => {
  const databaseIngress = properties(regional, 'AWS::EC2::SecurityGroupIngress')
    .filter((item) => item.FromPort === 5432 || item.ToPort === 5432);
  assert.equal(databaseIngress.length, 10);
  for (const ingress of databaseIngress) {
    assert.ok(ingress.SourceSecurityGroupId);
    assert.equal(ingress.CidrIp, undefined);
    assert.equal(ingress.CidrIpv6, undefined);
  }
});

test('all backend ECS services run without public IPs', () => {
  const services = properties(regional, 'AWS::ECS::Service');
  assert.equal(services.length, 11);
  for (const service of services) {
    const network = service.NetworkConfiguration as {
      readonly AwsvpcConfiguration: { readonly AssignPublicIp: string };
    };
    assert.equal(network.AwsvpcConfiguration.AssignPublicIp, 'DISABLED');
  }
});

test('execution and task roles are separate on every task definition', () => {
  const taskDefinitions = properties(regional, 'AWS::ECS::TaskDefinition');
  assert.equal(taskDefinitions.length, 12);
  for (const definition of taskDefinitions) {
    assert.notDeepEqual(definition.ExecutionRoleArn, definition.TaskRoleArn);
  }
});

test('OCR worker IAM is action-bounded and document-resource-bounded', () => {
  const workerStatements = statements().filter((statement) => String(statement.Sid ?? '').includes('Document')
    || statement.Sid === 'UseTextractDocumentOperations' || statement.Sid === 'DecryptDocumentObjects');
  assert.ok(workerStatements.some((statement) => statement.Sid === 'ReadExactDocumentVersions'));
  assert.ok(workerStatements.some((statement) => statement.Sid === 'ReadExactDocumentObjects'));
  const textract = workerStatements.find((statement) => statement.Sid === 'UseTextractDocumentOperations')!;
  assert.deepEqual(textract.Action, [
    'textract:AnalyzeDocument',
    'textract:StartDocumentTextDetection',
    'textract:GetDocumentTextDetection',
  ]);
  assert.deepEqual(textract.Resource, '*');
  assert.ok(textract.Condition);
});

test('dispatcher IAM can put only to the HID EventBridge bus', () => {
  const statement = statements().find((candidate) => candidate.Sid === 'PutOnlyToHidEventBus')!;
  assert.deepEqual(statement.Action, 'events:PutEvents');
  assert.notDeepEqual(statement.Resource, '*');
  assert.match(JSON.stringify(statement.Resource), /PlatformEventBus/);
});

test('document bucket blocks every public access mode', () => {
  const [bucket] = properties(regional, 'AWS::S3::Bucket');
  assert.deepEqual(bucket!.PublicAccessBlockConfiguration, {
    BlockPublicAcls: true,
    BlockPublicPolicy: true,
    IgnorePublicAcls: true,
    RestrictPublicBuckets: true,
  });
});

test('document bucket uses KMS encryption', () => {
  const [bucket] = properties(regional, 'AWS::S3::Bucket');
  assert.match(JSON.stringify(bucket!.BucketEncryption), /aws:kms/);
  assert.ok((bucket!.BucketEncryption as Record<string, unknown>).ServerSideEncryptionConfiguration);
});

test('document bucket is versioned and production-retained', () => {
  const bucket = resources(regional, 'AWS::S3::Bucket')[0]?.[1];
  assert.ok(bucket);
  assert.deepEqual(bucket.Properties!.VersioningConfiguration, { Status: 'Enabled' });
  assert.equal(bucket.DeletionPolicy, 'Retain');
});

test('clinical object versions have no generic current or noncurrent expiration', () => {
  const [bucket] = properties(regional, 'AWS::S3::Bucket');
  const rules = bucket!.LifecycleConfiguration as { readonly Rules: Array<Record<string, unknown>> };
  for (const prefix of ['clinical/', 'objects/']) {
    const rule = rules.Rules.find((candidate) => JSON.stringify(candidate).includes(prefix));
    assert.ok(rule, `missing ${prefix} clinical lifecycle boundary`);
    assert.equal(rule!.ExpirationInDays, undefined);
    assert.equal(rule!.NoncurrentVersionExpiration, undefined);
  }
  assert.ok(rules.Rules.some((rule) => JSON.stringify(rule).includes('temporary/')));
  assert.ok(rules.Rules.some((rule) => JSON.stringify(rule).includes('release-evidence/')));
  assert.ok(rules.Rules.some((rule) => JSON.stringify(rule).includes('test-staging/')));
});

test('OCR KMS use is exact-key and constrained to S3 via-service', () => {
  const statement = statements().find((candidate) => candidate.Sid === 'DecryptDocumentObjects')!;
  assert.deepEqual(statement.Action, 'kms:Decrypt');
  assert.notDeepEqual(statement.Resource, '*');
  assert.match(JSON.stringify(statement.Condition), /kms:ViaService/);
});

test('all workloads and the migration job have separate task definitions', () => {
  assert.equal(properties(regional, 'AWS::ECS::Service').length, workloadNames.length);
  assert.equal(properties(regional, 'AWS::ECS::TaskDefinition').length, workloadNames.length + 1);
  const families = properties(regional, 'AWS::ECS::TaskDefinition').map((item) => item.Family);
  assert.equal(new Set(families.map((item) => JSON.stringify(item))).size, workloadNames.length + 1);
});

test('CloudFront is absent because Cloudflare owns frontend and edge delivery', () => {
  assert.equal(resources(regional, 'AWS::CloudFront::Distribution').length, 0);
  assert.equal(regional.Parameters.PublicHostedZoneId, undefined);
  assert.equal(regional.Parameters.ApplicationDomainName, undefined);
});

test('staging and production synthesize distinct fixed public API hostnames and browser origins', () => {
  const productionText = JSON.stringify(regional);
  const stagingText = JSON.stringify(stagingRegional);
  assert.match(productionText, /api\./);
  assert.match(stagingText, /api\.staging\./);
  assert.match(productionText, /www\./);
  assert.match(stagingText, /ehr\.staging\./);
  assert.doesNotMatch(stagingText, /api\.healthidentitydirectory\.com/);
  assert.equal(regional.Parameters.OriginDomainName, undefined);
  assert.equal(stagingRegional.Parameters.OriginDomainName, undefined);
});

test('task definitions contain secret references rather than plaintext secrets', () => {
  const serialized = JSON.stringify(regional);
  assert.doesNotMatch(serialized, /postgresql:\/\//);
  assert.doesNotMatch(serialized, /replace-me|change-me|local-only-independent-random-secret/);
  const definitions = properties(regional, 'AWS::ECS::TaskDefinition');
  assert.ok(definitions.some((definition) => JSON.stringify(definition).includes('ValueFrom')));
});

test('no JWT value is embedded and caller credentials are file paths', () => {
  const serialized = JSON.stringify(regional);
  assert.doesNotMatch(serialized, /eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/);
  assert.match(serialized, /\/var\/run\/hid\/workload-tokens\/identity\.jwt/);
});

test('token-bearing tasks mount the token volume read-only', () => {
  const definitions = properties(regional, 'AWS::ECS::TaskDefinition');
  const mounted = definitions.filter((definition) => JSON.stringify(definition).includes('workload-tokens'));
  assert.equal(mounted.length, 6);
  for (const definition of mounted) assert.match(JSON.stringify(definition), /"ReadOnly":true/);
});

test('migration is a separate one-shot task with a safe plan default', () => {
  const migration = properties(regional, 'AWS::ECS::TaskDefinition')
    .find((definition) => JSON.stringify(definition.Family).includes('database-migration'))!;
  const containers = migration.ContainerDefinitions as Array<Record<string, unknown>>;
  assert.deepEqual(containers[0]!.Command, ['--plan']);
  assert.equal(properties(regional, 'AWS::ECS::Service')
    .some((service) => JSON.stringify(service).includes('database-migration')), false);
});

test('ordinary notifications have one selected EventBridge route and encrypted SQS/DLQ pair', () => {
  const rules = properties(regional, 'AWS::Events::Rule');
  assert.equal(rules.length, 1);
  assert.equal(resources(regional, 'AWS::SQS::Queue').length, 2);
  const eventPattern = rules[0]!.EventPattern as { readonly 'detail-type': readonly string[] };
  assert.deepEqual(eventPattern['detail-type'], [
    'PatientRegistered.v1',
    'PatientIdentityResolved.v1',
    'OcrPublicationSucceeded.v1',
    'LabResultReleased.v1',
    'MedicationDispensed.v1',
    'OutreachPatientResolved.v1',
    'PatientAccessPinVerified.v1',
  ]);
  assert.equal(eventPattern['detail-type'].some((eventType) => /otp|passwordreset/i.test(eventType)), false);
  assert.equal(resources(regional, 'AWS::Lambda::Function').length, 0);
  assert.equal(resources(regional, 'AWS::Events::EventBus').length, 1);
});

test('the canonical seven browser roots remain explicit', () => {
  assert.deepEqual(browserPaths, ['/', '/ehr/', '/lab/', '/pharmacy/', '/migrate/', '/outreach/', '/admin/']);
  assert.equal(browserPaths.length, 7);
});

test('all deployable resources receive governance tags', () => {
  const required = {
    Project: 'HID', Environment: 'production', ManagedBy: 'CDK', Owner: 'HID',
    CostCenter: 'HID', DataClassification: 'healthcare-restricted',
  } as const;
  for (const type of ['AWS::ECS::Service', 'AWS::ECS::TaskDefinition', 'AWS::ECR::Repository',
    'AWS::RDS::DBInstance', 'AWS::S3::Bucket', 'AWS::KMS::Key', 'AWS::SQS::Queue',
    'AWS::Events::EventBus', 'AWS::Logs::LogGroup', 'AWS::ElasticLoadBalancingV2::LoadBalancer',
    'AWS::WAFv2::WebACL', 'AWS::CloudWatch::Alarm']) {
    for (const item of properties(regional, type)) {
      const tags = item.Tags as Array<{ readonly Key: string; readonly Value: string }>;
      assert.ok(tags.some((tag) => tag.Key === 'Service'), `${type} lacks a Service tag`);
      for (const [key, value] of Object.entries(required)) {
        assert.ok(tags.some((tag) => tag.Key === key && tag.Value === value), `${type} lacks ${key}=${value}`);
      }
    }
  }
});

test('production logs are retained rather than destroyed', () => {
  for (const [, logGroup] of resources(regional, 'AWS::Logs::LogGroup')) {
    assert.equal(logGroup.DeletionPolicy, 'Retain');
    assert.equal(logGroup.Properties!.RetentionInDays, 365);
  }
});

test('every service and migration image is a required immutable-digest parameter', () => {
  const imageParameters = Object.entries(regional.Parameters).filter(([name]) => name.endsWith('ImageUri'));
  assert.equal(imageParameters.length, 12);
  for (const [, parameter] of imageParameters) {
    assert.equal(parameter.Default, undefined);
    assert.match(String(parameter.AllowedPattern), /sha256/);
  }
  assert.doesNotMatch(JSON.stringify(properties(regional, 'AWS::ECS::TaskDefinition')), /:latest/);
});

test('ECR repositories are encrypted, scan-on-push, immutable, and lifecycle-bounded', () => {
  const repositories = properties(regional, 'AWS::ECR::Repository');
  assert.equal(repositories.length, 11);
  for (const repository of repositories) {
    assert.equal(repository.ImageTagMutability, 'IMMUTABLE');
    assert.deepEqual(repository.ImageScanningConfiguration, { ScanOnPush: true });
    assert.equal(repository.EncryptionConfiguration, undefined, 'ECR AES256 encryption is the CloudFormation default');
    assert.ok(repository.LifecyclePolicy);
  }
});

test('regional API WAF requires the Cloudflare origin secret and baseline protections', () => {
  const [acl] = properties(regional, 'AWS::WAFv2::WebACL');
  const serialized = JSON.stringify(acl!.Rules);
  assert.match(serialized, /x-hid-origin-authorization/);
  assert.match(serialized, /ProductionCloudflareOriginSecret/);
  assert.doesNotMatch(serialized, /StagingCloudflareOriginSecret/);
  assert.match(serialized, /AWSManagedRulesCommonRuleSet/);
  assert.match(serialized, /AWSManagedRulesKnownBadInputsRuleSet/);
  assert.match(serialized, /RateBasedStatement/);
});

test('staging and production require independently named Cloudflare origin authorization inputs', () => {
  assert.ok(regional.Parameters.ProductionCloudflareOriginSecret);
  assert.equal(regional.Parameters.StagingCloudflareOriginSecret, undefined);
  assert.ok(stagingRegional.Parameters.StagingCloudflareOriginSecret);
  assert.equal(stagingRegional.Parameters.ProductionCloudflareOriginSecret, undefined);
  for (const parameter of [
    regional.Parameters.ProductionCloudflareOriginSecret,
    stagingRegional.Parameters.StagingCloudflareOriginSecret,
  ]) {
    assert.equal(parameter!.NoEcho, true);
    assert.equal(parameter!.Default, undefined);
  }
});

test('both ALB listeners enforce modern TLS', () => {
  const listeners = properties(regional, 'AWS::ElasticLoadBalancingV2::Listener');
  assert.equal(listeners.length, 2);
  for (const listener of listeners) assert.equal(listener.Protocol, 'HTTPS');
});

test('runtime database secret interfaces are unique and have no defaults', () => {
  const databaseSecretParameters = Object.entries(regional.Parameters)
    .filter(([name]) => name.endsWith('DatabaseSecretArn') && name !== 'MigrationDatabaseSecretArn');
  assert.equal(databaseSecretParameters.length, 9);
  for (const [, parameter] of databaseSecretParameters) {
    assert.equal(parameter.Default, undefined);
    assert.equal(parameter.NoEcho, true);
  }
});

test('human authentication secrets are injected only into the Identity authority', () => {
  const taskDefinitions = properties(regional, 'AWS::ECS::TaskDefinition');
  const carryingAuthSecret = taskDefinitions.filter((task) =>
    JSON.stringify(task.ContainerDefinitions).includes('AUTH_SIGNING_SECRET'));
  assert.equal(carryingAuthSecret.length, 1);
  assert.match(JSON.stringify(carryingAuthSecret[0]!.Family), /identity-api/i);
  const ehr = taskDefinitions.find((task) => JSON.stringify(task.Family).includes('ehr-api'));
  assert.ok(ehr);
  assert.doesNotMatch(JSON.stringify(ehr!.ContainerDefinitions), /AUTH_SIGNING_SECRET|AUTH_LOGIN_PEPPER|GOOGLE_OIDC_CLIENT_IDS/);
});

test('staging NIN is deferred and QoreID remains explicitly disabled without credential dependencies', () => {
  for (const template of [stagingRegional, fidelityRegional, sleepRegional, regional]) {
    const task = properties(template, 'AWS::ECS::TaskDefinition')
      .find(item => JSON.stringify(item.Family).includes('identity-api'))!;
    const api = (task.ContainerDefinitions as Array<{ Name: string; Environment: Array<{ Name: string; Value: unknown }>; Secrets: Array<{ Name: string }> }>)
      .find(item => item.Name === 'identity-api')!;
    const environment = Object.fromEntries(api.Environment.map(item => [item.Name, item.Value]));
    const names = api.Secrets.map(item => item.Name);
    assert.equal(environment.NIN_PROVIDER_MODE, template === regional ? 'unavailable' : 'deferred');
    for (const key of ['NIN_LOOKUP_HMAC_KEY_B64', 'NIN_ENCRYPTION_KEY_B64']) assert.equal(names.includes(key), template === regional);
    assert.ok(names.includes('OTP_HMAC_KEY_B64'));
    assert.ok(names.includes('TURNSTILE_SECRET_KEY'));
    assert.ok(names.includes('GOOGLE_OIDC_CLIENT_IDS'));
    assert.equal(environment.IDENTITY_SERVICE_IDENTITY_MODE, 'jwt');
    assert.equal(environment.TURNSTILE_MODE, 'required');
    assert.equal(environment.QOREID_ENABLED, 'false');
    assert.equal(names.includes('QOREID_CLIENT_ID'), false);
    assert.equal(names.includes('QOREID_CLIENT_SECRET'), false);
    assert.doesNotMatch(JSON.stringify(api), /METAMAP|metamap/);
  }
});

test('an explicit QoreID staging synth injects its distinct server-only secret into Identity only', () => {
  const parameter = qoreIdStagingRegional.Parameters.QoreIdCredentialsSecretArn;
  assert.ok(parameter);
  assert.equal(parameter.Default, undefined);
  assert.equal(parameter.NoEcho, true);
  const tasks = properties(qoreIdStagingRegional, 'AWS::ECS::TaskDefinition');
  const identity = tasks.find(task => JSON.stringify(task.Family).includes('identity-api'))!;
  const identityContainer = (identity.ContainerDefinitions as Array<{
    Name: string; Environment: Array<{ Name: string; Value: unknown }>; Secrets: Array<{ Name: string; ValueFrom: unknown }>;
  }>).find(container => container.Name === 'identity-api')!;
  const environment = Object.fromEntries(identityContainer.Environment.map(item => [item.Name, item.Value]));
  assert.equal(environment.QOREID_ENABLED, 'true');
  assert.deepEqual(identityContainer.Secrets.filter(item => item.Name.startsWith('QOREID_')).map(item => item.Name).sort(),
    ['QOREID_CLIENT_ID', 'QOREID_CLIENT_SECRET']);
  assert.ok(identityContainer.Secrets.some(item => item.Name === 'NIN_LOOKUP_HMAC_KEY_B64'));
  assert.ok(identityContainer.Secrets.some(item => item.Name === 'NIN_ENCRYPTION_KEY_B64'));
  for (const task of tasks.filter(task => task !== identity)) {
    assert.doesNotMatch(JSON.stringify(task.ContainerDefinitions), /QOREID_CLIENT_ID|QOREID_CLIENT_SECRET|NIN_LOOKUP_HMAC_KEY_B64/);
  }
});

test('own-work patient cards are passed to lab-api and pharmacy-api only, false unless explicitly enabled', () => {
  const carriers = ['lab-api', 'pharmacy-api'];
  const cases: Array<[typeof regional, string]> = [
    [regional, 'false'], [stagingRegional, 'false'], [fidelityRegional, 'false'], [sleepRegional, 'false'],
    [qoreIdStagingRegional, 'false'], [ownWorkPatientCardRegional, 'true'], [facilitySelectionKeepRegional, 'false'],
    [facilitySelectionAskRegional, 'false'],
  ];
  for (const [template, expected] of cases) {
    const tasks = properties(template, 'AWS::ECS::TaskDefinition');
    for (const name of carriers) {
      const task = tasks.find(item => JSON.stringify(item.Family).includes(name));
      assert.ok(task, `missing ${name}`);
      const api = (task.ContainerDefinitions as Array<{ Name: string; Environment: Array<{ Name: string; Value: unknown }> }>)
        .find(item => item.Name === name)!;
      const environment = Object.fromEntries(api.Environment.map(item => [item.Name, item.Value]));
      assert.equal(environment.OWN_WORK_PATIENT_CARD_ENABLED, expected, `${name} should carry ${expected}`);
    }
    const others = tasks.filter(task => !carriers.some(name => JSON.stringify(task.Family).includes(name)));
    assert.ok(others.length > 0);
    for (const task of others) {
      assert.doesNotMatch(JSON.stringify(task.ContainerDefinitions), /OWN_WORK_PATIENT_CARD_ENABLED/,
        `${JSON.stringify(task.Family)} should not carry OWN_WORK_PATIENT_CARD_ENABLED`);
    }
    const carrying = tasks.filter(task => JSON.stringify(task.ContainerDefinitions).includes('OWN_WORK_PATIENT_CARD_ENABLED'));
    assert.equal(carrying.length, carriers.length);
  }
});

test('prescription dispensing details are passed to ehr-api and pharmacy-api only, false unless explicitly enabled', () => {
  const carriers = ['ehr-api', 'pharmacy-api'];
  const cases: Array<[typeof regional, string]> = [
    [regional, 'false'], [stagingRegional, 'false'], [fidelityRegional, 'false'], [sleepRegional, 'false'],
    [qoreIdStagingRegional, 'false'], [ownWorkPatientCardRegional, 'false'], [prescriptionDispensingDetailsRegional, 'true'],
    [facilitySelectionKeepRegional, 'false'], [facilitySelectionAskRegional, 'false'],
  ];
  function environmentOf(tasks: Array<Record<string, unknown>>, name: string) {
    const task = tasks.find(item => JSON.stringify(item.Family).includes(name));
    assert.ok(task, `missing ${name}`);
    const api = (task.ContainerDefinitions as Array<{ Name: string; Environment: Array<{ Name: string; Value: unknown }> }>)
      .find(item => item.Name === name)!;
    return Object.fromEntries(api.Environment.map(item => [item.Name, item.Value]));
  }
  for (const [template, expected] of cases) {
    const tasks = properties(template, 'AWS::ECS::TaskDefinition');
    for (const name of carriers) {
      assert.equal(environmentOf(tasks, name).PRESCRIPTION_DISPENSING_DETAILS_ENABLED, expected, `${name} should carry ${expected}`);
    }
    const others = tasks.filter(task => !carriers.some(name => JSON.stringify(task.Family).includes(name)));
    assert.ok(others.length > 0);
    for (const task of others) {
      assert.doesNotMatch(JSON.stringify(task.ContainerDefinitions), /PRESCRIPTION_DISPENSING_DETAILS_ENABLED/,
        `${JSON.stringify(task.Family)} should not carry PRESCRIPTION_DISPENSING_DETAILS_ENABLED`);
    }
    const carrying = tasks.filter(task => JSON.stringify(task.ContainerDefinitions).includes('PRESCRIPTION_DISPENSING_DETAILS_ENABLED'));
    assert.equal(carrying.length, carriers.length);
  }
  // Switching it on changes no other setting.
  const tasks = properties(prescriptionDispensingDetailsRegional, 'AWS::ECS::TaskDefinition');
  assert.equal(environmentOf(tasks, 'identity-api').QOREID_ENABLED, 'false');
  for (const name of ['lab-api', 'pharmacy-api']) assert.equal(environmentOf(tasks, name).OWN_WORK_PATIENT_CARD_ENABLED, 'false');
});

test('the staff facility selection mode (0129) is passed to identity-api only, off unless keep or ask is given', () => {
  const cases: Array<[typeof regional, string]> = [
    [regional, 'off'], [stagingRegional, 'off'], [fidelityRegional, 'off'], [sleepRegional, 'off'],
    [qoreIdStagingRegional, 'off'], [ownWorkPatientCardRegional, 'off'], [prescriptionDispensingDetailsRegional, 'off'],
    [facilitySelectionKeepRegional, 'keep'], [facilitySelectionAskRegional, 'ask'],
  ];
  for (const [template, expected] of cases) {
    const tasks = properties(template, 'AWS::ECS::TaskDefinition');
    const identity = tasks.find(item => JSON.stringify(item.Family).includes('identity-api'));
    assert.ok(identity, 'missing identity-api');
    const api = (identity.ContainerDefinitions as Array<{ Name: string; Environment: Array<{ Name: string; Value: unknown }> }>)
      .find(item => item.Name === 'identity-api')!;
    const environment = Object.fromEntries(api.Environment.map(item => [item.Name, item.Value]));
    assert.equal(environment.STAFF_FACILITY_SELECTION_MODE, expected);
    const others = tasks.filter(task => task !== identity);
    assert.ok(others.length > 0);
    for (const task of others) {
      assert.doesNotMatch(JSON.stringify(task.ContainerDefinitions), /STAFF_FACILITY_SELECTION_MODE/,
        `${JSON.stringify(task.Family)} should not carry STAFF_FACILITY_SELECTION_MODE`);
    }
  }
});

test('the open patient setting (SX-8, 0140) is passed to identity-api only, false unless true is given', () => {
  const cases: Array<[typeof regional, string]> = [
    [regional, 'false'], [stagingRegional, 'false'], [fidelityRegional, 'false'], [sleepRegional, 'false'],
    [qoreIdStagingRegional, 'false'], [facilitySelectionKeepRegional, 'false'], [openPatientRegional, 'true'],
  ];
  for (const [template, expected] of cases) {
    const tasks = properties(template, 'AWS::ECS::TaskDefinition');
    const identity = tasks.find(item => JSON.stringify(item.Family).includes('identity-api'));
    assert.ok(identity, 'missing identity-api');
    const api = (identity.ContainerDefinitions as Array<{ Name: string; Environment: Array<{ Name: string; Value: unknown }> }>)
      .find(item => item.Name === 'identity-api')!;
    const environment = Object.fromEntries(api.Environment.map(item => [item.Name, item.Value]));
    assert.equal(environment.STAFF_OPEN_PATIENT_ENABLED, expected);
    assert.equal(environment.STAFF_FACILITY_SELECTION_MODE, template === facilitySelectionKeepRegional ? 'keep' : 'off');
    const others = tasks.filter(task => task !== identity);
    assert.ok(others.length > 0);
    for (const task of others) {
      assert.doesNotMatch(JSON.stringify(task.ContainerDefinitions), /STAFF_OPEN_PATIENT_ENABLED/,
        `${JSON.stringify(task.Family)} should not carry STAFF_OPEN_PATIENT_ENABLED`);
    }
  }
});

test('the merge requests setting (ID-8a, 0174) is passed to identity-api only, false unless true is given', () => {
  const cases: Array<[typeof regional, string]> = [
    [regional, 'false'], [stagingRegional, 'false'], [fidelityRegional, 'false'], [sleepRegional, 'false'],
    [qoreIdStagingRegional, 'false'], [openPatientRegional, 'false'], [mergeRequestsRegional, 'true'],
    [mergeApproveRegional, 'true'],
  ];
  for (const [template, expected] of cases) {
    const tasks = properties(template, 'AWS::ECS::TaskDefinition');
    const identity = tasks.find(item => JSON.stringify(item.Family).includes('identity-api'));
    assert.ok(identity, 'missing identity-api');
    const api = (identity.ContainerDefinitions as Array<{ Name: string; Environment: Array<{ Name: string; Value: unknown }> }>)
      .find(item => item.Name === 'identity-api')!;
    const environment = Object.fromEntries(api.Environment.map(item => [item.Name, item.Value]));
    assert.equal(environment.PATIENT_MERGE_REQUESTS_ENABLED, expected);
    assert.equal(environment.STAFF_OPEN_PATIENT_ENABLED, template === openPatientRegional ? 'true' : 'false');
    const others = tasks.filter(task => task !== identity);
    assert.ok(others.length > 0);
    for (const task of others) {
      assert.doesNotMatch(JSON.stringify(task.ContainerDefinitions), /PATIENT_MERGE_REQUESTS_ENABLED/,
        `${JSON.stringify(task.Family)} should not carry PATIENT_MERGE_REQUESTS_ENABLED`);
    }
  }
});

test('the merge approve setting (ID-8b, 0175) is passed to identity-api only, false unless true is given', () => {
  const cases: Array<[typeof regional, string]> = [
    [regional, 'false'], [stagingRegional, 'false'], [fidelityRegional, 'false'], [sleepRegional, 'false'],
    [qoreIdStagingRegional, 'false'], [openPatientRegional, 'false'], [mergeRequestsRegional, 'false'],
    [mergeApproveRegional, 'true'],
  ];
  for (const [template, expected] of cases) {
    const tasks = properties(template, 'AWS::ECS::TaskDefinition');
    const identity = tasks.find(item => JSON.stringify(item.Family).includes('identity-api'));
    assert.ok(identity, 'missing identity-api');
    const api = (identity.ContainerDefinitions as Array<{ Name: string; Environment: Array<{ Name: string; Value: unknown }> }>)
      .find(item => item.Name === 'identity-api')!;
    const environment = Object.fromEntries(api.Environment.map(item => [item.Name, item.Value]));
    assert.equal(environment.PATIENT_MERGE_APPROVE_ENABLED, expected);
    assert.equal(environment.PATIENT_MERGE_REQUESTS_ENABLED,
      template === mergeRequestsRegional || template === mergeApproveRegional ? 'true' : 'false');
    const others = tasks.filter(task => task !== identity);
    assert.ok(others.length > 0);
    for (const task of others) {
      assert.doesNotMatch(JSON.stringify(task.ContainerDefinitions), /PATIENT_MERGE_APPROVE_ENABLED/,
        `${JSON.stringify(task.Family)} should not carry PATIENT_MERGE_APPROVE_ENABLED`);
    }
  }
});

test('the community health worker setting (CHW-1, 0176) is passed to identity-api only, false unless true is given', () => {
  const cases: Array<[typeof regional, string]> = [
    [regional, 'false'], [stagingRegional, 'false'], [fidelityRegional, 'false'], [sleepRegional, 'false'],
    [qoreIdStagingRegional, 'false'], [openPatientRegional, 'false'], [communityHealthWorkerRegional, 'true'],
  ];
  for (const [template, expected] of cases) {
    const tasks = properties(template, 'AWS::ECS::TaskDefinition');
    const identity = tasks.find(item => JSON.stringify(item.Family).includes('identity-api'));
    assert.ok(identity, 'missing identity-api');
    const api = (identity.ContainerDefinitions as Array<{ Name: string; Environment: Array<{ Name: string; Value: unknown }> }>)
      .find(item => item.Name === 'identity-api')!;
    const environment = Object.fromEntries(api.Environment.map(item => [item.Name, item.Value]));
    assert.equal(environment.COMMUNITY_HEALTH_WORKER_ENABLED, expected);
    assert.equal(environment.STAFF_OPEN_PATIENT_ENABLED, template === openPatientRegional ? 'true' : 'false');
    const others = tasks.filter(task => task !== identity);
    assert.ok(others.length > 0);
    for (const task of others) {
      assert.doesNotMatch(JSON.stringify(task.ContainerDefinitions), /COMMUNITY_HEALTH_WORKER_ENABLED/,
        `${JSON.stringify(task.Family)} should not carry COMMUNITY_HEALTH_WORKER_ENABLED`);
    }
  }
});

test('staging email OTP injects only its SES sender while ordinary delivery retains Novu', () => {
  function container(template: typeof regional, name: string) {
    const task = properties(template, 'AWS::ECS::TaskDefinition')
      .find(item => JSON.stringify(item.Family).includes(name));
    assert.ok(task, `missing ${name}`);
    return (task.ContainerDefinitions as Array<{
      Name: string;
      Environment: Array<{ Name: string; Value: unknown }>;
      Secrets: Array<{ Name: string; ValueFrom: unknown }>;
    }>).find(item => item.Name === name)!;
  }
  for (const template of [stagingRegional, fidelityRegional, sleepRegional]) {
    const api = container(template, 'notification-api');
    assert.match(String(template.Parameters.NotificationProviderSecretArn!.Description), /sesFromAddress and novuApiKey/);
    assert.doesNotMatch(String(template.Parameters.NotificationProviderSecretArn!.Description), /Termii|Meta|Brevo/);
    const environment = Object.fromEntries(api.Environment.map(item => [item.Name, item.Value]));
    assert.equal(environment.NODE_ENV, 'production');
    assert.equal(environment.HID_DEPLOYMENT_ENV, 'staging');
    assert.equal(environment.NOTIFICATION_PROVIDER_MODE, 'live');
    assert.equal(environment.NOTIFICATION_WORKLOAD_IDENTITY_MODE, 'jwt');
    assert.equal(environment.NOTIFICATION_DELIVERY_PROFILE, 'email-only');
    assert.deepEqual(api.Secrets.map(item => item.Name), ['SES_FROM_ADDRESS']);
    assert.match(JSON.stringify(api.Secrets[0]!.ValueFrom), /sesFromAddress/);
    assert.doesNotMatch(JSON.stringify(api), /TERMII|META_|BREVO|termiiApiKey|metaAccessToken|brevoApiKey/);
    const worker = container(template, 'notification-worker');
    const workerEnvironment = Object.fromEntries(worker.Environment.map(item => [item.Name, item.Value]));
    assert.equal(workerEnvironment.NOVU_MODE, 'live');
    assert.ok(worker.Secrets.some(item => item.Name === 'NOVU_API_KEY'));
  }
  const productionApi = container(regional, 'notification-api');
  const productionEnvironment = Object.fromEntries(productionApi.Environment.map(item => [item.Name, item.Value]));
  assert.equal(productionEnvironment.NOTIFICATION_DELIVERY_PROFILE, undefined);
  assert.equal(productionEnvironment.HID_DEPLOYMENT_ENV, undefined);
  for (const name of ['SES_FROM_ADDRESS', 'TERMII_API_KEY', 'META_ACCESS_TOKEN', 'BREVO_API_KEY']) {
    assert.ok(productionApi.Secrets.some(item => item.Name === name));
  }
});

test('workload identity issuer, JWKS, and subjects are required external inputs', () => {
  for (const name of [
    'WorkloadIssuerUrl', 'WorkloadJwksUrl', 'EhrWorkloadSubject', 'LabWorkloadSubject',
    'PharmacyWorkloadSubject', 'OcrWorkloadSubject', 'OutreachWorkloadSubject',
    'IdentityWorkloadSubject',
  ]) {
    assert.ok(regional.Parameters[name]);
    assert.equal(regional.Parameters[name]!.Default, undefined);
  }
});

test('monitoring is focused on RDS, task health, OCR, and event delivery', () => {
  assert.equal(properties(regional, 'AWS::CloudWatch::Alarm').length, 47);
  assert.equal(properties(regional, 'AWS::Logs::MetricFilter').length, 13);
  assert.doesNotMatch(JSON.stringify(properties(regional, 'AWS::CloudWatch::Alarm')), /patient|\bnin\b|document_text/i);
});

test('sleep removes application ingress while retaining protected data and stable workload identity', () => {
  assert.equal(resources(sleepRegional, 'AWS::EC2::NatGateway').length, 0);
  assert.equal(resources(sleepRegional, 'AWS::EC2::VPCEndpoint')
    .filter(([, item]) => String(item.Properties?.VpcEndpointType) === 'Interface').length, 0);
  assert.equal(resources(sleepRegional, 'AWS::ElasticLoadBalancingV2::LoadBalancer').length, 0);
  assert.equal(resources(sleepRegional, 'AWS::WAFv2::WebACL').length, 0);
  assert.equal(resources(sleepRegional, 'AWS::ApplicationAutoScaling::ScalableTarget').length, 0);
  assert.equal(resources(sleepRegional, 'AWS::Scheduler::Schedule').length, 1);
  assert.equal(Object.keys(sleepRegional.Parameters).some((name) => name.endsWith('DesiredCount')), false);
  for (const service of properties(sleepRegional, 'AWS::ECS::Service')) assert.equal(service.DesiredCount, 0);
  const [database] = properties(sleepRegional, 'AWS::RDS::DBInstance');
  assert.equal(database!.DeletionProtection, true);
  assert.equal(database!.MultiAZ, false);
  assert.equal(database!.BackupRetentionPeriod, 14);
  assert.equal(resources(sleepRegional, 'AWS::S3::Bucket').length, 1);
  const signingKeys = resources(sleepRegional, 'AWS::KMS::Key')
    .filter(([, key]) => key.Properties?.KeyUsage === 'SIGN_VERIFY');
  assert.equal(signingKeys.length, 1);
  assert.equal(signingKeys[0]![1].Properties?.KeySpec, 'ECC_NIST_P256');
  assert.equal(signingKeys[0]![1].DeletionPolicy, 'Retain');
  assert.equal(signingKeys[0]![1].UpdateReplacePolicy, 'Retain');
  for (const template of [stagingRegional, fidelityRegional, sleepRegional]) {
    assert.equal(resources(template, 'AWS::KMS::Key').length, 4);
    assert.deepEqual(resources(template, 'AWS::KMS::Key')
      .filter(([, key]) => key.Properties?.KeyUsage === 'SIGN_VERIFY')
      .map(([id]) => id), signingKeys.map(([id]) => id),
    'sleep and wake must preserve the signing key logical identity');
    assert.equal(resources(template, 'AWS::ApiGateway::RestApi').length, 1);
    assert.equal(resources(template, 'AWS::Lambda::Function').length, 1);
  }
  assert.equal(resources(regional, 'AWS::KMS::Key').length, 3);
});

test('economy and fidelity are explicit, bounded staging modes', () => {
  assert.equal(resources(stagingRegional, 'AWS::EC2::NatGateway').length, 1);
  assert.equal(resources(stagingRegional, 'AWS::ElasticLoadBalancingV2::LoadBalancer').length, 2);
  assert.equal(resources(stagingRegional, 'AWS::EC2::VPCEndpoint')
    .filter(([, item]) => String(item.Properties?.VpcEndpointType) === 'Interface').length, 7);
  assert.equal(stagingRegional.Parameters.GatewayDesiredCount!.Default, 1);
  assert.equal(stagingRegional.Parameters.OcrWorkerDesiredCount!.Default, 0);
  assert.equal(properties(stagingRegional, 'AWS::RDS::DBInstance')[0]!.MultiAZ, false);

  assert.equal(resources(fidelityRegional, 'AWS::EC2::NatGateway').length, 2);
  assert.equal(resources(fidelityRegional, 'AWS::EC2::VPCEndpoint')
    .filter(([, item]) => String(item.Properties?.VpcEndpointType) === 'Interface').length, 8);
  assert.equal(fidelityRegional.Parameters.GatewayDesiredCount!.Default, 2);
  assert.equal(fidelityRegional.Parameters.OcrWorkerDesiredCount!.Default, 1);
  assert.equal(properties(fidelityRegional, 'AWS::RDS::DBInstance')[0]!.MultiAZ, true);
});

test('live staging can bootstrap restricted tasks through ECR, Logs, and secret endpoints', () => {
  for (const template of [stagingRegional, fidelityRegional]) {
    const endpoints = properties(template, 'AWS::EC2::VPCEndpoint')
      .filter((endpoint) => endpoint.VpcEndpointType === 'Interface');
    for (const service of ['ecr.api', 'ecr.dkr', 'logs', 'secretsmanager']) {
      assert.ok(endpoints.some((endpoint) => JSON.stringify(endpoint.ServiceName).includes(service)),
        `missing staging bootstrap endpoint ${service}`);
    }
    for (const name of ['Gateway', 'OcrWorker', 'EventDispatcher', 'Migration']) {
      const [groupId] = resources(template, 'AWS::EC2::SecurityGroup')
        .find(([id]) => id.startsWith(`${name}SecurityGroup`))!;
      const outbound = properties(template, 'AWS::EC2::SecurityGroupEgress')
        .filter((rule) => JSON.stringify(rule.GroupId).includes(groupId));
      assert.ok(outbound.some((rule) => rule.FromPort === 443 && rule.ToPort === 443
        && JSON.stringify(rule.DestinationSecurityGroupId ?? '').includes('AwsEndpointSecurityGroup')));
      assert.ok(outbound.some((rule) => rule.FromPort === 443 && rule.ToPort === 443
        && JSON.stringify(rule.DestinationPrefixListId ?? '').includes('S3PrefixListId')));
      for (const rule of outbound) {
        assert.equal(rule.CidrIp, undefined, `${name} must not gain public egress`);
        assert.equal(rule.CidrIpv6, undefined, `${name} must not gain public IPv6 egress`);
      }
      if (name === 'Migration') {
        assert.equal(outbound.length, 3, 'migration may reach only RDS, AWS endpoints, and S3');
        assert.ok(outbound.some((rule) => rule.FromPort === 5432 && rule.ToPort === 5432
          && JSON.stringify(rule.DestinationSecurityGroupId ?? '').includes('DatabaseSecurityGroup')));
      }
    }
  }
});

test('sleep keeps migration HTTPS paths closed', () => {
  const [groupId] = resources(sleepRegional, 'AWS::EC2::SecurityGroup')
    .find(([id]) => id.startsWith('MigrationSecurityGroup'))!;
  const outbound = properties(sleepRegional, 'AWS::EC2::SecurityGroupEgress')
    .filter((rule) => JSON.stringify(rule.GroupId).includes(groupId));
  assert.equal(outbound.length, 1);
  assert.equal(outbound[0]!.FromPort, 5432);
  assert.match(JSON.stringify(outbound[0]!.DestinationSecurityGroupId), /DatabaseSecurityGroup/);
});

test('staging HeadBucket access uses ListBucket only for the two exact document-bucket roles', () => {
  for (const template of [stagingRegional, fidelityRegional, sleepRegional]) {
    const policies = properties(template, 'AWS::IAM::Policy');
    const documentPolicies = policies.filter((policy) => JSON.stringify(policy).includes('s3:ListBucket'));
    assert.equal(documentPolicies.length, 2);
    for (const policy of documentPolicies) {
      assert.match(JSON.stringify(policy.Roles), /EhrApiTaskRole|OcrWorkerTaskRole/);
      const document = policy.PolicyDocument as { readonly Statement: Array<Record<string, unknown>> };
      for (const statement of document.Statement.filter((entry) => JSON.stringify(entry.Action).includes('s3:ListBucket'))) {
        assert.deepEqual(statement.Resource, {
          'Fn::GetAtt': [resources(template, 'AWS::S3::Bucket')[0]![0], 'Arn'],
        });
      }
    }
    assert.doesNotMatch(JSON.stringify(policies), /s3:HeadBucket/);
  }
});

test('staging public CA input and native templates respect CloudFormation quotas', () => {
  for (const template of [stagingRegional, fidelityRegional, sleepRegional]) {
    assert.equal(template.Parameters.RdsCaBundleBase64!.MaxLength, 4096);
    assert.equal(template.Parameters.RdsCaBundleBase64!.Default, undefined);
    assert.match(String(template.Parameters.RdsCaBundleBase64!.Description), /matching.*staging region and RDS CA/);
    assert.ok(Object.keys(template.Parameters).length <= 200);
    assert.ok(Object.keys(template.Resources).length <= 500);
    assert.ok(Buffer.byteLength(JSON.stringify(template)) <= 1024 * 1024);
  }
  assert.equal(regional.Parameters.RdsCaBundleBase64!.MaxLength, undefined,
    'this staging repair must preserve the approved production parameter');
});

test('every live workload has typed resource and autoscaling boundaries', () => {
  assert.equal(resources(regional, 'AWS::ApplicationAutoScaling::ScalableTarget').length, workloadNames.length);
  assert.equal(resources(regional, 'AWS::ApplicationAutoScaling::ScalingPolicy').length, 33);
  for (const name of workloadNames) {
    const scale = workloadScale('production', name);
    assert.ok(scale.minimumLiveTasks >= 2);
    assert.ok(scale.normalMaxTasks < scale.reviewedEmergencyMaxTasks);
  }
});

test('database connection budgets fail synthesis policy before unsafe ceilings ship', () => {
  assert.equal(databaseConnectionDemand('production'), 312);
  assert.equal(databaseConnectionDemand('production', true), 624);
  assert.doesNotThrow(() => validateDatabaseConnectionBudget('production', 400, 650));
  assert.throws(() => validateDatabaseConnectionBudget('production', 311, 650), /normal scaling requires 312/);
  assert.throws(() => validateDatabaseConnectionBudget('production', 400, 623), /reviewed-emergency scaling requires 624/);
});

test('cost inventory is deterministic and never labels sleep zero-cost', () => {
  const sleep = costInventory(sleepConfiguration);
  assert.deepEqual({ nat: sleep.natGateways, endpoints: sleep.interfaceEndpointAzAttachments,
    publicAlbs: sleep.publicAlbs, internalAlbs: sleep.internalAlbs,
    publicIpv4: sleep.estimatedPublicIpv4Count },
  { nat: 0, endpoints: 0, publicAlbs: 0, internalAlbs: 0, publicIpv4: 0 });
  assert.equal(sleep.rds.expectedComputeState, 'stopped-by-operation');
  assert.equal(sleep.s3Buckets, 1);
  assert.equal(sleep.kmsKeys, 4);
  for (const mode of ['sleep', 'economy', 'fidelity'] as const) {
    assert.equal(costInventory(environmentConfig('staging', { stagingMode: mode })).kmsKeys, 4,
      `${mode} must account for the retained workload signing key`);
  }
  for (const environment of ['development', 'production'] as const) {
    assert.equal(costInventory(environmentConfig(environment)).kmsKeys, 3);
  }
});

test('optional billing governance notifies without creating cost actions', () => {
  const costApp = new App();
  const cost = Template.fromStack(new HidCostGovernanceStack(costApp, 'CostTest')).toJSON() as typeof regional;
  assert.equal(resources(cost, 'AWS::Budgets::Budget').length, 3);
  assert.equal(resources(cost, 'AWS::Budgets::BudgetsAction').length, 0);
  assert.equal(resources(cost, 'AWS::CE::AnomalyMonitor').length, 2);
  assert.equal(resources(cost, 'AWS::CE::AnomalySubscription').length, 1);
  const text = JSON.stringify(cost);
  assert.match(text, /IncludeCredit/);
  assert.match(text, /CostNotificationEmail/);
  assert.doesNotMatch(text, /StopInstances|UpdateService|ExecutePolicy|iam:Attach/);
});


test('staging emergency notifications use the existing encrypted ordinary event route', () => {
  for (const template of [stagingRegional, fidelityRegional, sleepRegional]) {
    const rules = properties(template, 'AWS::Events::Rule');
    assert.equal(rules.length, 1);
    const pattern = rules[0]!.EventPattern as { readonly 'detail-type': readonly string[] };
    assert.equal(pattern['detail-type'].filter(type => type === 'EmergencyAccessActivated.v1').length, 1);
    assert.equal(pattern['detail-type'].some(type => /otp|passwordreset/i.test(type)), false);
  }
  const productionPattern = properties(regional, 'AWS::Events::Rule')[0]!.EventPattern as { readonly 'detail-type': readonly string[] };
  assert.equal(productionPattern['detail-type'].includes('EmergencyAccessActivated.v1'), false);
});
