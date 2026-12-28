"""production_apply_job.py end to end, with stand-ins for GitHub, the aws CLI and terraform.

The stand-ins are real programs on PATH, so the release helper, its lease and its second
plan run unchanged. Every value they print contains SECRET; none may reach public output.
"""
import contextlib
import copy
import datetime as dt
import json
import os
import pathlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
import production_apply_job as job
import production_deployment_core as c
import production_release_infrastructure as helper
from test_production_deployment_core import image, index

REPO = pathlib.Path(__file__).resolve().parents[3]
CALLED = REPO/'.github/workflows/production-infrastructure.yml'
CALLER = REPO/'.github/workflows/terraform.yml'
APPROVER, COMMIT, KEY = 4242, 'a'*40, 'arn:aws:kms:eu-west-1:659225405023:key/2d4e52a0'
SERVICE = 'module.application.aws_ecs_service.production["gateway"]'
TASK = 'module.application.aws_ecs_task_definition.production["gateway"]'
TOPIC = 'arn:aws:sns:eu-west-1:659225405023:SECRET'
REVISION = 'arn:aws:ecs:eu-west-1:659225405023:task-definition/SECRET:'

FAKE = '''#!%s -IS
import json, os, pathlib, signal, sys, time
home = pathlib.Path(os.environ["FAKE_HOME"]); world = json.loads((home/"world.json").read_text()); args = sys.argv[1:]
def save(): (home/"world.json").write_text(json.dumps(world))
def answer(value): save(); print(json.dumps(value)); sys.exit(0)
def fail(code): save(); print("An error occurred ("+code+") SECRET-detail", file=sys.stderr); sys.exit(254)
def opt(name): return args[args.index(name)+1]
'''
FAKE_AWS = FAKE + '''
call = args[0]+" "+args[1]; world["aws"].append(call)
data = json.loads(pathlib.Path(opt("--cli-input-json")[7:]).read_text()) if "--cli-input-json" in args else {}
lease = world["lease"]
if call == "sts get-caller-identity": answer({"Account": "659225405023"})
if call == "secretsmanager get-secret-value": answer({"SecretString": "SECRET-origin"})
if call == "s3api get-object":
    pathlib.Path(args[args.index("--region")-1]).write_text(json.dumps(world["index"]))
    answer({"VersionId": "v%%d" %% world["version"], "ETag": "e", "ServerSideEncryption": "aws:kms", "SSEKMSKeyId": "%s"})
if call == "s3api put-object":
    if data["Key"].rsplit("/", 1)[-1] in world["refuse_put"]: fail("AccessDenied")
    body = pathlib.Path(opt("--body")).read_text()
    if data["Key"] == "production/current.json": world["index"] = json.loads(body); world["version"] += 1
    else: world["saved"][data["Bucket"]+"/"+data["Key"]] = body
    answer({"VersionId": "new"})
if call == "dynamodb get-item": answer({"Item": lease})
if call == "dynamodb update-item":
    if "ADD generation" in data["UpdateExpression"]:
        if "holder" in lease: fail("ConditionalCheckFailedException")
        world["lease"] = {"holder": data["ExpressionAttributeValues"][":h"], "generation": {"N": "7"}, "expires_at": {"N": "9999999999"}}
        answer({"Attributes": world["lease"]})
    if "REMOVE holder" in data["UpdateExpression"]: world["lease"] = {}
    answer({})
if call == "ecs describe-services":
    answer({"services": [{"status": "ACTIVE", "desiredCount": 1, "runningCount": 1, "pendingCount": 0,
        "deployments": [{"rolloutState": "COMPLETED"}], "taskDefinition": world["live"][data["services"][0][15:]]}]})
if call == "ecs describe-task-definition": answer({"taskDefinition": world["tasks"][data["taskDefinition"]]})
fail("Unexpected")
'''
FAKE_TERRAFORM = FAKE + '''
world["terraform"].append(args)
if args == ["show", "-json"]:
    answer({"values": {"root_module": {"child_modules": [{"resources": [{"mode": "managed", "type": "aws_ecs_task_definition",
        "name": "production", "index": name, "values": {"arn": arn, "x": "SECRET"}} for name, arn in world["registered"].items()]}]}}})
if args[0] == "show": answer({"configuration": world["configuration"], **world["plans"].pop(0)})
if args[0] == "output": answer(world["migration"])
print("SECRET-stdout " + os.environ.get("TF_VAR_cloudflare_origin_secret", "")); print("SECRET-stderr", file=sys.stderr)
if args[0] == world["cancel"]:
    # Like Terraform: the first interrupt starts an orderly stop, which takes `saving` seconds.
    told = []; signal.signal(signal.SIGINT, lambda *_: told.append(1))
    save(); (home/"running").touch()
    if world["cancel_self"]: os.kill(os.getppid(), signal.SIGINT)
    end = time.monotonic()+15
    while not told and time.monotonic() < end: time.sleep(0.02)
    end = time.monotonic()+world["saving"]
    while time.monotonic() < end: time.sleep(0.02)
    if world["errored_state"]: pathlib.Path("errored.tfstate").write_text("SECRET-state")
    world["stopped_well"] = len(told); save(); sys.exit(1)
if args[0] == world["fail"]: save(); sys.exit(1)
if args[0] == "plan": pathlib.Path(opt_out := [a[5:] for a in args if a.startswith("-out=")][0]).write_text("plan")
if args[0] == "apply":
    if world["errored_state"]: pathlib.Path("errored.tfstate").write_text("SECRET-state")
    if world["fail_apply"]: save(); sys.exit(1)
    world["live"].update(world["after"])
save()
'''


def row(address, kind, actions, before=None, after=None, unknown=None, **extra):
    return {'address': address, 'mode': 'managed', 'type': kind, **extra, 'change': {'actions': actions, 'before': before,
            'after': after, 'after_unknown': unknown or {}}}


def service(running=1, revision=REVISION+'4', **changes):
    before = {'name': 'hid-production-gateway', 'desired_count': running, 'task_definition': revision, 'tags': {}, 'load_balancer': [{'port': 1}],
              'deployment_minimum_healthy_percent': 100, 'deployment_maximum_percent': 200}
    return row(SERVICE, 'aws_ecs_service', ['update'], before, {**before, **changes}, {'load_balancer': [{}], 'tags': {}})


def released(running=1, revision=REVISION+'4', **changes):
    """The service when its task definition is replaced in the same plan: the revision is not known yet."""
    change = service(running, revision, **changes)
    del change['change']['after']['task_definition']; change['change']['after_unknown']['task_definition'] = True
    return change


def configuration(references=('aws_ecs_task_definition.production', 'each.key'), **extra):
    """The part of the plan that shows the configuration, as Terraform 1.13 writes it."""
    gateway = {'address': 'aws_ecs_service.production', 'mode': 'managed', 'type': 'aws_ecs_service', 'name': 'production',
               'expressions': {'task_definition': {'references': list(references)}}}
    guard = {'address': 'terraform_data.x', 'mode': 'managed', 'type': 'terraform_data', 'name': 'x', 'expressions': {}, **extra}
    return {'root_module': {'module_calls': {'application': {'module': {'resources': [gateway],
                'module_calls': {'inner': {'module': {'resources': [guard]}}}}}}}}


def plan(*rows, **extra): return {'configuration': configuration(), 'resource_changes': list(rows), **extra}


def containers(name='gateway', uri=None, agent=(), **changes):
    """Container definitions as the provider writes them for a new revision."""
    main = {'name': name, 'image': uri or image(name), 'essential': True, 'readonlyRootFilesystem': False,
        'environment': [{'name': 'KEPT', 'value': 'SECRET-1'}, {'name': 'LIMIT', 'value': 'SECRET-2'}],
        'secrets': [{'name': 'TOKEN', 'valueFrom': 'SECRET-arn'}], 'portMappings': [{'containerPort': 3000, 'hostPort': 3000, 'protocol': 'tcp'}],
        'mountPoints': [{'containerPath': '/t', 'sourceVolume': 'workload-tokens', 'readOnly': True}],
        'logConfiguration': {'logDriver': 'awslogs', 'options': {'awslogs-group': 'SECRET-group'}}, **changes}
    helper = {'name': job.TOKEN_AGENT, 'image': 'SECRET-agent', 'command': ['main.mjs'], 'user': '65532:65532',
        'environment': [{'name': 'WORKLOAD_SUBJECT', 'value': 'SECRET-subject'}], **dict(agent)}
    return [main, helper]


# The same as AWS reads it back: with empty settings that nobody wrote (seen with provider 6.66).
OLD = [{**containers(uri='SECRET-old')[0], 'systemControls': [], 'volumesFrom': [],
        'logConfiguration': {'logDriver': 'awslogs', 'options': {'awslogs-group': 'SECRET-group'}, 'secretOptions': []}},
       {**containers()[1], 'portMappings': [], 'systemControls': [], 'volumesFrom': []}]

OLD_RELEASED = [{**OLD[0], 'image': image('gateway')}, OLD[1]]


def task(new=None, old=OLD, unknown=None, **changes):
    before = {'family': 'hid-production-gateway', 'task_role_arn': 'SECRET-role', 'skip_destroy': True, 'cpu': '256', 'arn': REVISION+'4',
        'revision': 4, 'ipc_mode': '', 'pid_mode': '', 'enable_fault_injection': False, 'volume': [{'name': 'workload-tokens'}],
        'container_definitions': json.dumps(old)}
    after = {**{k: v for k, v in before.items() if k not in ('arn', 'revision', 'enable_fault_injection')}, 'ipc_mode': None, 'pid_mode': None,
        'container_definitions': json.dumps(containers() if new is None else new), **changes}
    return row(TASK, 'aws_ecs_task_definition', ['delete', 'create'], before, after,
               {'arn': True, 'revision': True, 'enable_fault_injection': True, 'volume': [{}], **(unknown or {})})


def alarm(actions=('update',), row_extra=(), **changes):
    before = {'alarm_name': 'hid-x', 'actions_enabled': True, 'alarm_actions': [TOPIC], 'ok_actions': [TOPIC],
              'threshold': 1, 'metric_name': 'm', 'namespace': 'n', 'dimensions': {'a': 'b'}, 'tags': {}}
    after = {**before, **(changes or {'threshold': 2})}
    return row('aws_cloudwatch_metric_alarm.x', 'aws_cloudwatch_metric_alarm', list(actions), None if actions == ('create',) else before, after,
               **dict(row_extra))


def log_filter(actions=('create',), address='x', unknown=None, **changes):
    after = {'log_group_name': '/hid/x', 'name': 'n', 'pattern': 'b', **changes}
    return row('aws_cloudwatch_log_metric_filter.'+address, 'aws_cloudwatch_log_metric_filter', list(actions),
               None if actions == ('create',) else {**after, 'pattern': 'a'}, after, unknown)


# What a plan also lists: the resources that stay as they are.
KEPT = [row(TASK, 'aws_ecs_task_definition', ['no-op'], {'arn': REVISION+'4'}, {'arn': REVISION+'4'}),
        {**alarm(('no-op',), alarm_name='hid-kept'), 'address': 'module.operations.aws_cloudwatch_metric_alarm.kept'},
        log_filter(('no-op',), 'kept', name='kept')]
KEPT[1]['change']['before']['alarm_name'] = 'hid-kept'
ROUTINE = {'resource_changes': [task(), released(desired_count=2)], 'resource_drift': [{'address': 'SECRET.drifted'}]}
KMS = row('module.data.aws_kms_key.SECRET', 'aws_kms_key', ['update'], {'policy': 'SECRET'}, {'policy': 'SECRET2'})


class FakeGitHub:
    def __init__(self, _repo=None):
        policy = {'branch_policies': [{'name': 'dev', 'type': 'branch'}]}
        settings = {'can_admins_bypass': False, 'deployment_branch_policy': {'protected_branches': False, 'custom_branch_policies': True}}
        plan, apply = 'environments/'+job.PLAN_ENVIRONMENT, 'environments/'+job.APPLY_ENVIRONMENT
        self.pages = {plan: settings, plan+'/deployment-branch-policies?per_page=100': policy,
            apply: {**settings, 'protection_rules': [{'type': 'branch_policy'}, {'type': 'required_reviewers', 'prevent_self_review': True,
                'reviewers': [{'type': 'User', 'reviewer': {'id': APPROVER}}]}]}, apply+'/deployment-branch-policies?per_page=100': policy,
            'rules/branches/dev': [{'type': 'deletion'}, {'type': 'non_fast_forward'},
                {'type': 'pull_request', 'parameters': {'required_approving_review_count': 1,
                    'require_code_owner_review': True, 'dismiss_stale_reviews_on_push': True}}],
            'branches/dev': {'commit': {'sha': COMMIT}},
            'actions/runs/42/approvals': [{'state': 'approved', 'user': {'id': APPROVER}, 'environments': [{'name': job.APPLY_ENVIRONMENT}]}]}
        self.pages = copy.deepcopy(self.pages)

    def get(self, path):
        if path not in self.pages: raise c.ReleaseError('GITHUB_HTTP_404')
        return self.pages[path]


class JobTestCase(unittest.TestCase):
    def setUp(self):
        self.home = pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        root = self.home/'root'
        (root/'scripts').mkdir(parents=True); (root/'environments').mkdir()
        for name in ('production_deployment_core.py', 'production_release_infrastructure.py', 'read_production_release_state.py'):
            shutil.copy(helper.ROOT/'scripts'/name, root/'scripts')
        for name in ('main.tf', '.terraform.lock.hcl', 'environments/production.tfvars'): (root/name).write_text('# fixture\n')
        (self.home/'bin').mkdir()
        for name, text in (('aws', FAKE_AWS % (sys.executable, KEY)), ('terraform', FAKE_TERRAFORM % sys.executable)):
            (self.home/'bin'/name).write_text(text); (self.home/'bin'/name).chmod(0o755)
        recorded = index(); tasks, live = {}, {}
        def add(name, arn, uri):
            tasks[arn] = {'taskDefinitionArn': arn, 'family': name, 'containerDefinitions': [{'name': name, 'image': uri}]}
        for name, entry in recorded['backend'].items():
            arn = entry['task_definition']; live[name] = arn
            add(name, arn, entry['image_uri']); entry['config_sha256'] = c.task_config_hash(tasks[arn], name)
        self.new = recorded['backend']['gateway']['task_definition'][:-1]+'2'
        add('gateway', self.new, recorded['backend']['gateway']['image_uri'])
        add('database-migration', recorded['migration_task_definition'], recorded['migration_image_uri'])
        self.world(aws=[], terraform=[], lease={}, configuration=configuration(), index=recorded, version=1, saved={}, refuse_put=[], live=live, tasks=tasks,
            plans=[ROUTINE]*2, migration=recorded['migration_task_definition'], after={'gateway': self.new},
            registered={**live, 'gateway': self.new}, cancel=None, cancel_self=True, saving=0, stopped_well=0, fail=None, fail_apply=False, errored_state=False)
        self.github = FakeGitHub()
        self.enterContext(patch.object(job, 'APPROVER_ID', APPROVER))
        self.enterContext(patch.object(job, 'GitHub', lambda repo: self.github))
        self.enterContext(patch.object(helper, 'ROOT', root))
        self.enterContext(patch.object(job, 'VAR_FILE', root/'environments/production.tfvars'))
        self.env = {'PATH': str(self.home/'bin')+os.pathsep+os.environ['PATH'], 'FAKE_HOME': str(self.home), 'RUNNER_TEMP': str(self.home),
            'GITHUB_REPOSITORY': job.REPOSITORY, 'GITHUB_REPOSITORY_ID': job.REPOSITORY_ID, 'GITHUB_REPOSITORY_OWNER_ID': c.OWNER_ID,
            'GITHUB_EVENT_NAME': 'workflow_dispatch', 'GITHUB_REF': 'refs/heads/dev', 'GITHUB_RUN_ID': '42', 'GITHUB_RUN_ATTEMPT': '1',
            'GITHUB_ACTOR_ID': '7', 'GITHUB_SHA': COMMIT, 'COMMIT': COMMIT, 'APPLY_ENABLED': 'true', **job.ROLES,
            'GITHUB_STEP_SUMMARY': str(self.home/'summary'), 'GITHUB_OUTPUT': str(self.home/'output'),
            'RELEASE_BUCKET': 'hid-staging-releases-659225405023-eu-west-1', 'RELEASE_KMS_KEY_ARN': KEY,
            'RELEASE_LEASE_TABLE': 'hid-staging-deployment-leases'}

    def world(self, **changes):
        path = self.home/'world.json'
        value = json.loads(path.read_text()) if path.exists() else {}
        if changes: path.write_text(json.dumps({**value, **changes}))
        return {**value, **changes}

    def run_job(self, mode, **env):
        """(exit code, everything public: log, summary and job outputs)"""
        for name in ('output', 'summary'): (self.home/name).unlink(missing_ok=True)
        with patch.dict(os.environ, {**self.env, **env}), open(self.home/'log', 'w+') as log:
            sys.stdout.flush(); sys.stderr.flush()
            kept = os.dup(1), os.dup(2)
            os.dup2(log.fileno(), 1); os.dup2(log.fileno(), 2)
            try:
                with contextlib.redirect_stdout(os.fdopen(os.dup(1), 'w')) as out, contextlib.redirect_stderr(out): code = job.main(mode)
                out.close()
            finally:
                os.dup2(kept[0], 1); os.dup2(kept[1], 2); os.close(kept[0]); os.close(kept[1])
        public = ''.join((self.home/name).read_text() for name in ('log', 'summary', 'output') if (self.home/name).exists())
        self.assertNotIn('SECRET', public); self.assertNotIn('Traceback', public)
        return code, public

    def prepared(self):
        code, public = self.run_job('prepare')
        self.assertEqual(code, 0, public)
        values = dict(line.split('=', 1) for line in (self.home/'output').read_text().splitlines())
        self.assertEqual(values['outcome'], 'ready')
        self.env.update(MANIFEST=values['manifest'], REVIEW_SHA256=values['review_sha256'], PREPARED_AT=values['prepared_at'],
                        TASK_COUNTS=values['task_counts'])
        return public

    def applied(self): return any(args[0] == 'apply' for args in self.world()['terraform'])


class Gate(JobTestCase):
    def stops(self, code, mode='gate', **env):
        result, public = self.run_job(mode, **env)
        self.assertEqual(result, 1, code); self.assertIn('Stopped: '+code, public)
        self.assertEqual((self.world()['aws'], self.world()['terraform']), ([], []), code)

    def test_passes_only_when_everything_is_in_place(self):
        self.assertEqual(self.run_job('gate')[0], 0)
        self.assertEqual(self.world()['aws'], [])

    def test_ships_switched_off(self):
        source = (REPO/'infra/terraform/scripts/production_apply_job.py').read_text()
        self.assertIn('\nAPPROVER_ID = None\n', source)

    def test_each_switch_stops_every_mode_before_aws(self):
        for mode in ('gate', 'prepare', 'check', 'apply'):
            for value in ('', 'True', '1', 'false', ' true'): self.stops('APPLY_JOB_SWITCHED_OFF', mode, APPLY_ENABLED=value)
            self.stops('PLAN_ROLE_ARN_NOT_CONFIGURED', mode, PLAN_ROLE_ARN='')
            self.stops('APPLY_ROLE_ARN_NOT_CONFIGURED', mode, APPLY_ROLE_ARN=job.ROLES['PLAN_ROLE_ARN'])
            self.stops('UNTRUSTED_REPOSITORY', mode, GITHUB_REPOSITORY_ID='9')
            self.stops('MANUAL_RUN_FROM_DEV_REQUIRED', mode, GITHUB_REF='refs/heads/other')
            self.stops('MANUAL_RUN_FROM_DEV_REQUIRED', mode, GITHUB_EVENT_NAME='pull_request')
            self.stops('NEW_RUN_REQUIRED', mode, GITHUB_RUN_ATTEMPT='2')
            self.stops('COMMIT_IS_NOT_THE_TIP_OF_DEV', mode, COMMIT='b'*40)
            self.stops('COMMIT_IS_NOT_THE_TIP_OF_DEV', mode, COMMIT=COMMIT[:7])
            self.stops('APPROVER_STARTED_THE_RUN', mode, GITHUB_ACTOR_ID=str(APPROVER))
            with patch.object(job, 'APPROVER_ID', None): self.stops('APPROVER_NOT_SET', mode)

    def test_missing_or_weak_github_settings_stop(self):
        plan, apply = 'environments/'+job.PLAN_ENVIRONMENT, 'environments/'+job.APPLY_ENVIRONMENT
        reviewers = lambda pages: pages[apply]['protection_rules'][1]
        pull = lambda pages: pages['rules/branches/dev'][2]['parameters']
        cases = [('PLAN_ENVIRONMENT_MISSING', lambda p: p.pop(plan)), ('APPLY_ENVIRONMENT_MISSING', lambda p: p.pop(apply)),
            ('ENVIRONMENT_ADMIN_BYPASS_ALLOWED', lambda p: p[plan].update(can_admins_bypass=True)),
            ('ENVIRONMENT_ADMIN_BYPASS_ALLOWED', lambda p: p[apply].pop('can_admins_bypass')),
            ('ENVIRONMENT_BRANCH_NOT_DEV_ONLY', lambda p: p[apply].update(deployment_branch_policy=None)),
            ('ENVIRONMENT_BRANCH_NOT_DEV_ONLY', lambda p: p[plan+'/deployment-branch-policies?per_page=100']['branch_policies'].append({'name': '*'})),
            ('APPLY_ENVIRONMENT_REVIEWER_WRONG', lambda p: p[apply].pop('protection_rules')),
            ('APPLY_ENVIRONMENT_REVIEWER_WRONG', lambda p: reviewers(p).update(prevent_self_review=False)),
            ('APPLY_ENVIRONMENT_REVIEWER_WRONG', lambda p: reviewers(p)['reviewers'].append({'type': 'User', 'reviewer': {'id': 8}})),
            ('APPLY_ENVIRONMENT_REVIEWER_WRONG', lambda p: reviewers(p)['reviewers'][0].update(type='Team')),
            ('DEV_BRANCH_NOT_LOCKED', lambda p: p.update({'rules/branches/dev': []})),
            ('DEV_BRANCH_NOT_LOCKED', lambda p: p['rules/branches/dev'].pop(1)),
            ('DEV_BRANCH_NOT_LOCKED', lambda p: pull(p).update(require_code_owner_review=False)),
            ('DEV_BRANCH_NOT_LOCKED', lambda p: pull(p).update(required_approving_review_count=0)),
            ('DEV_BRANCH_NOT_LOCKED', lambda p: pull(p).update(dismiss_stale_reviews_on_push=False)),
            ('COMMIT_IS_NOT_THE_TIP_OF_DEV', lambda p: p['branches/dev']['commit'].update(sha='b'*40))]
        for code, change in cases:
            self.github = FakeGitHub(); change(self.github.pages)
            self.stops(code)

    def test_after_approve_the_plan_must_be_fresh_and_the_approval_real(self):
        at = lambda **age: (c.now()-dt.timedelta(**age)).isoformat()
        self.assertEqual(self.run_job('check', PREPARED_AT=at(hours=3, minutes=59))[0], 0)
        self.stops('PLAN_EXPIRED', 'check', PREPARED_AT=at(hours=4, minutes=1))
        self.stops('PLAN_EXPIRED', 'check', PREPARED_AT=at(hours=-1))
        self.stops('INVALID_TIMESTAMP', 'check', PREPARED_AT='')
        approval = self.github.pages['actions/runs/42/approvals'][0]
        for change in ({'state': 'rejected'}, {'user': {'id': 8}}, {'environments': [{'name': job.PLAN_ENVIRONMENT}]}):
            self.github.pages['actions/runs/42/approvals'] = [{**approval, **change}]
            self.stops('APPROVAL_NOT_RECORDED', 'check', PREPARED_AT=at(minutes=5))
        self.github = FakeGitHub(); self.github.pages['branches/dev']['commit']['sha'] = 'b'*40
        self.stops('COMMIT_IS_NOT_THE_TIP_OF_DEV', 'check', PREPARED_AT=at(minutes=5))


class PlanThenApply(JobTestCase):
    def test_an_approved_plan_is_applied_and_recorded(self):
        public = self.prepared()
        self.assertIn('replace '+TASK+': gateway image\n', public); self.assertIn('update  '+SERVICE+': desired_count, task_definition\n', public)
        self.assertIn('since the last apply: 1 (not listed here)', public)
        self.assertFalse(self.applied()); self.assertEqual(self.world()['lease'], {})
        self.assertEqual(self.run_job('check')[0], 0)
        code, public = self.run_job('apply')
        self.assertEqual(code, 0, public); self.assertIn('2 approved changes were applied', public)
        world = self.world(); saved = world['saved']
        self.assertEqual((world['lease'], world['version']), ({}, 2))
        self.assertEqual(world['index']['backend']['gateway']['task_definition'], self.new)
        self.assertEqual([args[0] for args in world['terraform']], ['init', 'plan', 'show', 'init', 'plan', 'show', 'apply', 'show', 'output'])
        self.assertEqual(world['terraform'][0], ['init', '-input=false', '-no-color', '-lockfile=readonly',
            '-backend-config=bucket=health-identity-tfstate-a9a5ea0aaedf638c8a164acb43',
            '-backend-config=key=health-identity/production/terraform.tfstate', '-backend-config=region=eu-west-1',
            '-backend-config=encrypt=true', '-backend-config=use_lockfile=true'])
        folder = job.STATE_BUCKET+'/'+job.RUNS_PREFIX+'42/'
        self.assertEqual(set(saved), {folder+'plan.txt', folder+'apply.txt'})
        self.assertTrue(all('SECRET-stdout SECRET-origin' in text and 'SECRET-stderr' in text for text in saved.values()))
        self.assertNotIn('TF_VAR_cloudflare_origin_secret', os.environ)

    def refused(self, code, change=lambda: None, **env):
        self.prepared(); change()
        result, public = self.run_job('apply', **env)
        self.assertEqual(result, 1); self.assertIn('Stopped: '+code, public)
        self.assertIn('Not applied: nothing was changed', public); self.assertNotIn('did NOT finish', public)
        self.assertFalse(self.applied())
        return public

    def test_wrong_manifest_hash(self): self.refused('EXPLICIT_REVIEWED_MANIFEST_HASH_REQUIRED', REVIEW_SHA256='0'*64)

    def test_changed_source(self):
        self.refused('REVIEWED_INFRASTRUCTURE_SOURCE_CHANGED', lambda: (helper.ROOT/'main.tf').write_text('# other\n'))

    def test_changed_release(self): self.refused('REVIEWED_RELEASE_CHANGED_REPLAN_REQUIRED', lambda: self.world(version=9))

    def test_changed_plan(self):
        public = self.refused('INFRASTRUCTURE_PLAN_CHANGED_REVIEW_REQUIRED',
                              lambda: self.world(plans=[{'resource_changes': [task(), released(desired_count=3)]}]))
        self.assertIn('differs from the approved one', public); self.assertNotIn('The number of tasks', public)

    def test_a_task_count_that_moved_before_approve_is_named(self):
        said = 'The number of tasks of a service changed between the plan and Approve'
        public = self.refused('INFRASTRUCTURE_PLAN_CHANGED_REVIEW_REQUIRED',
                              lambda: self.world(plans=[{'resource_changes': [task(), released(2, desired_count=3)]}]))
        self.assertIn(said, public)
        self.world(plans=[ROUTINE]*2)
        public = self.refused('SERVICE_WOULD_RUN_FEWER_TASKS',
                              lambda: self.world(plans=[{'resource_changes': [task(), released(3, desired_count=2)]}]))
        self.assertIn(said, public); self.assertIn('Services that would run fewer tasks than now: 1.', public)

    def test_an_unexpected_error_is_named_in_the_private_log_only(self):
        self.prepared()
        with patch.object(helper, 'fingerprint', side_effect=ValueError('SECRET-reason')): code, public = self.run_job('apply')
        self.assertEqual(code, 1); self.assertIn('UNEXPECTED_FAILURE', public); self.assertNotIn('ValueError', public)
        saved = self.world()['saved'][job.STATE_BUCKET+'/'+job.RUNS_PREFIX+'42/apply.txt']
        self.assertTrue(saved.endswith('\nStopped: ValueError: SECRET-reason\n'), saved); self.assertNotIn('Traceback', saved)

    def test_a_change_outside_the_list_after_approval(self):
        self.refused('CHANGES_NEED_CLOUDSHELL', lambda: self.world(plans=[{'resource_changes': [task(), KMS]}]))

    def test_stops_before_the_apply_say_nothing_changed(self):
        self.assertIn('The release lease is free', self.refused('TERRAFORM_FAILED', lambda: self.world(fail='plan')))
        self.assertEqual(self.world()['lease'], {})

    def test_a_release_running_at_approve(self):
        public = self.refused('AWS_ConditionalCheckFailedException', lambda: self.world(lease={'holder': {'S': 'backend-1'}}))
        self.assertIn('A backend release holds the release lease', public)
        self.assertEqual(self.world()['lease'], {'holder': {'S': 'backend-1'}})

    def test_a_service_ecs_rolled_back_is_not_reported_as_applied(self):
        self.prepared(); self.world(after={})
        code, public = self.run_job('apply')
        self.assertEqual(code, 1, public); self.assertIn('Stopped: SERVICE_ROLLED_BACK', public); self.assertIn('did NOT finish', public)
        world = self.world()
        self.assertIn('holder', world['lease']); self.assertEqual(world['version'], 1)

    def test_cancelling_the_apply_says_part_may_be_live(self):
        self.prepared(); self.world(cancel='apply')
        code, public = self.run_job('apply')
        self.assertEqual(code, 1)
        for text in ('Stopped: CANCELLED', 'Do not re-run', 'may be live', 'still held by a Terraform run'): self.assertIn(text, public)
        self.assertIn('holder', self.world()['lease'])

    def test_a_cancelled_terraform_has_time_to_save_its_state(self):
        self.prepared(); self.world(cancel='apply', saving=2)
        self.assertIn('Stopped: CANCELLED', self.run_job('apply')[1])
        self.assertEqual(self.world()['stopped_well'], 1)
        self.assertIn(job.STATE_BUCKET+'/'+job.RUNS_PREFIX+'42/apply.txt', self.world()['saved'])

    def test_a_terraform_that_does_not_stop_leaves_time_for_the_log_and_the_page(self):
        self.prepared(); self.world(cancel='apply', saving=60)
        real, waited = helper.stop, []
        def timed(child, *wait):
            start = time.monotonic(); real(child, *wait); waited.append(time.monotonic()-start); self.assertIsNotNone(child.returncode)
        with patch.object(helper, 'stop', timed): code, public = self.run_job('apply')
        self.assertEqual(code, 1); self.assertIn('Stopped: CANCELLED', public)
        self.assertEqual(self.world()['stopped_well'], 0)
        self.assertEqual(helper.INTERRUPT_WAIT, 3.5); self.assertTrue(3.4 <= waited[0] < 5, waited)
        self.assertIn(job.STATE_BUCKET+'/'+job.RUNS_PREFIX+'42/apply.txt', self.world()['saved'])

    def test_the_short_wait_is_for_a_cancel_only(self):
        real, waits = subprocess.Popen.communicate, []
        for error in (subprocess.TimeoutExpired('terraform', 3600), KeyboardInterrupt()):
            def interrupted(child, *args, timeout=None, **options):
                if timeout == 3600: raise error
                waits.append(timeout); return real(child, *args, timeout=0.1, **options)
            with patch.dict(os.environ, self.env), patch.object(helper, 'INTERRUPT_WAIT', 3.5), \
                 patch.object(subprocess.Popen, 'communicate', interrupted), self.assertRaises(type(error)): helper.terraform('version')
        self.assertEqual(waits, [60, 3.5])

    def test_after_a_cancel_first_a_page_then_the_state_then_the_log(self):
        self.prepared(); self.world(cancel='apply', errored_state=True); (self.home/'summary').unlink()
        real, seen = job.save_private, []
        def watched(path, name):
            seen.append((name, (self.home/'summary').read_text() if (self.home/'summary').exists() else '')); return real(path, name)
        with patch.object(job, 'save_private', watched), patch.object(job, 'lease_now', lambda: seen.append(('lease', '')) or 'unknown'):
            self.assertEqual(self.run_job('apply')[0], 1)
        self.assertEqual([name for name, _ in seen], ['errored.tfstate', 'apply.txt', 'lease'])
        for text in ('Cancelled', 'Do not re-run', 'may be live', 'lease', 'could not save its state'): self.assertIn(text, seen[0][1])
        self.assertEqual(self.world()['saved'][job.STATE_BUCKET+'/'+job.RUNS_PREFIX+'42/errored.tfstate'], 'SECRET-state')

    def test_a_cancel_before_the_apply_says_nothing_changed(self):
        self.prepared(); self.world(cancel='plan')
        code, public = self.run_job('apply')
        self.assertEqual(code, 1); self.assertIn('## Cancelled\n\nNothing was changed.', public); self.assertNotIn('may be live', public)

    def in_a_process(self, code):
        """The scripts in a process group of their own, as a terminal or GitHub starts them."""
        setup = 'import pathlib, production_apply_job as job, production_release_infrastructure as helper\n' \
                'job.APPROVER_ID = %d; helper.ROOT = pathlib.Path(%r); job.VAR_FILE = helper.ROOT/"environments/production.tfvars"\n'
        with patch.dict(os.environ, self.env):
            return subprocess.Popen([sys.executable, '-c', setup % (APPROVER, str(helper.ROOT))+code], cwd=REPO/'infra/terraform/scripts',
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True)

    def until_running(self):
        end = time.monotonic()+30
        while not (self.home/'running').exists() and time.monotonic() < end: time.sleep(0.02)

    def test_githubs_two_signals_still_leave_a_page(self):
        self.prepared(); self.world(cancel='apply', cancel_self=False, saving=1)
        (self.home/'summary').unlink()
        child = self.in_a_process('raise SystemExit(job.main("apply"))'); self.until_running()
        child.send_signal(signal.SIGINT); time.sleep(0.5); child.send_signal(signal.SIGTERM)
        public, _ = child.communicate(timeout=30)
        self.assertEqual(child.returncode, 1, public)
        self.assertIn('Stopped: CANCELLED', (self.home/'summary').read_text()); self.assertEqual(self.world()['stopped_well'], 1)

    def test_ctrl_c_in_cloudshell_reaches_terraform_once(self):
        # A terminal interrupts the whole group. Two interrupts would make Terraform quit without saving.
        self.world(cancel='apply', cancel_self=False, saving=1)
        child = self.in_a_process('helper.terraform("apply")'); self.until_running()
        os.killpg(child.pid, signal.SIGINT)
        output, _ = child.communicate(timeout=30)
        self.assertIn('KeyboardInterrupt', output); self.assertIn('SECRET-stdout', output)
        self.assertEqual(self.world()['stopped_well'], 1)

    def test_a_cancel_while_saving_the_log_does_not_hide_the_result(self):
        self.prepared(); self.world(fail_apply=True)
        real = c.AWS.call
        def interrupted(aws, service, operation, *args, **options):
            if (service, operation) == ('s3api', 'put-object'): raise KeyboardInterrupt
            return real(aws, service, operation, *args, **options)
        with patch.object(c.AWS, 'call', interrupted): code, public = self.run_job('apply')
        self.assertEqual(code, 1)
        for text in ('TERRAFORM_FAILED', 'Do not re-run', 'could not be saved'): self.assertIn(text, public)

    def test_a_cancel_while_saving_the_state_does_not_lose_it(self):
        self.prepared(); self.world(fail_apply=True, errored_state=True)
        real, tried = c.AWS.call, []
        def interrupted(aws, service, operation, *args, **options):
            if (service, operation) == ('s3api', 'put-object'):
                tried.append(1)
                if len(tried) == 1: raise KeyboardInterrupt
            return real(aws, service, operation, *args, **options)
        with patch.object(c.AWS, 'call', interrupted): code, public = self.run_job('apply')
        self.assertEqual(code, 1); self.assertNotIn('could NOT be saved', public)
        self.assertEqual(self.world()['saved'][job.STATE_BUCKET+'/'+job.RUNS_PREFIX+'42/errored.tfstate'], 'SECRET-state')

    def test_a_failing_apply_is_reported_as_failing(self):
        self.world(fail_apply=True, errored_state=True); self.prepared()
        code, public = self.run_job('apply')
        self.assertEqual(code, 1)
        for text in ('The apply did NOT finish', 'TERRAFORM_FAILED', 'Do not re-run', 'still held by a Terraform run',
                     'If a helper apply stops part-way', 'could not save its state', 'errored.tfstate`'): self.assertIn(text, public)
        self.assertNotIn('othing was changed', public)
        world = self.world()
        self.assertIn('holder', world['lease']); self.assertEqual(world['version'], 1)
        self.assertEqual(world['saved'][job.STATE_BUCKET+'/'+job.RUNS_PREFIX+'42/errored.tfstate'], 'SECRET-state')

    def test_a_failing_apply_still_fails_when_nothing_can_be_saved(self):
        self.prepared(); self.world(fail_apply=True, errored_state=True, refuse_put=['apply.txt', 'errored.tfstate'])
        code, public = self.run_job('apply')
        self.assertEqual(code, 1); self.assertIn('could not be saved', public); self.assertIn('could NOT be saved', public)

    def test_a_damaged_manifest_never_reaches_aws(self):
        code, public = self.run_job('apply', MANIFEST='not base64!', REVIEW_SHA256='0'*64)
        self.assertEqual(code, 1); self.assertIn('UNEXPECTED_FAILURE', public); self.assertEqual(self.world()['terraform'], [])


class Prepare(JobTestCase):
    def stops(self, code, **world):
        self.world(**world)
        result, public = self.run_job('prepare')
        self.assertEqual(result, 1); self.assertIn('Stopped: '+code, public)
        self.assertFalse((self.home/'output').exists()); self.assertFalse(self.applied())
        return public

    def test_changes_for_cloudshell_are_counted_never_named(self):
        gone = row('module.old.aws_s3_bucket.SECRET', 'aws_s3_bucket', ['delete'], {'bucket': 'SECRET'})
        public = self.stops('CHANGES_NEED_CLOUDSHELL', plans=[{'resource_changes': [*KEPT, service(desired_count=2), KMS, gone]}])
        self.assertIn('Changes that need CloudShell: 2 (not listed', public)
        # After a rollback, CloudShell would start the failed version again. So first the reasons.
        self.assertIn('The reasons are at the end of the private file named on this page. Read them before anyone applies this commit from CloudShell.', public)
        for name in ('aws_kms_key', 'aws_s3_bucket', 'module.old'): self.assertNotIn(name, public)
        self.assertEqual(self.world()['lease'], {})
        saved = self.world()['saved'][job.STATE_BUCKET+'/'+job.RUNS_PREFIX+'42/plan.txt']
        self.assertIn('Not for this job: module.data.aws_kms_key.SECRET: this type or action is not on the list', saved)
        self.assertIn('Stopped: ReleaseError: CHANGES_NEED_CLOUDSHELL', saved)

    def test_a_plan_that_would_stop_tasks_says_why(self):
        public = self.stops('SERVICE_WOULD_RUN_FEWER_TASKS', plans=[{'resource_changes': [service(2, desired_count=1)]}])
        for text in ('Services that would run fewer tasks than now: 1.', 'Autoscaling may have added tasks', 'start a new run'):
            self.assertIn(text, public)
        self.assertNotIn(SERVICE, public)

    def test_a_service_on_an_older_revision_is_named_on_the_page(self):
        said = SERVICE+': desired_count, task_definition, an older revision runs now, so what the newer one changed comes back too, unless this plan removes it\n'
        handover = ' '.join((REPO/'infra/DEVOPS_HANDOVER.md').read_text().split())
        self.assertIn('`'+job.OLDER_RUNS+'`', handover)
        self.assertNotIn('older revision', self.prepared())
        self.world(plans=[{'resource_changes': [task(), released(1, REVISION+'3', desired_count=2)]}])
        self.assertIn(said, self.prepared())

    def test_only_an_output_changes(self):
        self.world(plans=[{'output_changes': {'SECRET': {'actions': ['update']}, 'same': {'actions': ['no-op']}}}])
        code, public = self.run_job('prepare')
        self.assertEqual(code, 0); self.assertIn('Output values that change: 1\n', public)
        self.assertIn('Nothing to apply. No approval is needed. Only output values change', public)

    def test_a_failing_check_is_named_as_such(self):
        self.assertNotIn('checks that fail', self.prepared())
        checks = [{'address': {'to_display': 'check.SECRET'}, 'status': status} for status in ('pass', 'fail', 'error', 'unknown')]
        for plan in ({**ROUTINE, 'checks': checks}, {'checks': checks}):
            self.world(plans=[plan])
            self.assertIn('Terraform checks that fail: 2.', self.run_job('prepare')[1])

    def test_nothing_to_apply_needs_no_approval(self):
        self.world(plans=[{'resource_changes': [{**KMS, 'change': {'actions': ['no-op']}}]}])
        code, public = self.run_job('prepare')
        self.assertEqual(code, 0); self.assertIn('Nothing to apply', public)
        self.assertEqual((self.home/'output').read_text(), 'outcome=empty\n')

    def test_a_release_in_progress(self):
        self.stops('AWS_ConditionalCheckFailedException', lease={'holder': {'S': 'backend-1'}})
        self.assertEqual(self.world()['lease'], {'holder': {'S': 'backend-1'}})

    def test_a_plan_that_never_ran_does_not_look_empty(self):
        for world in ({'fail': 'plan'}, {'lease': {'holder': {'S': 'backend-1'}}}):
            public = self.stops('', **world)
            self.assertIn('No complete plan was made', public)
            for text in ('Changes this job may make', 'Full plan'): self.assertNotIn(text, public)

    def test_no_review_while_the_lease_is_still_held(self):
        # One failed renewal makes the helper keep the lease (Lease.release).
        with patch.object(c.Lease, 'release', lambda lease, **_: None): public = self.stops('LEASE_NOT_RELEASED')
        self.assertIn('still held by a Terraform run', public); self.assertIn('holder', self.world()['lease'])

    def test_no_review_when_the_lease_cannot_be_read(self):
        with patch.object(job, 'lease_now', lambda: 'unknown'): self.stops('LEASE_NOT_RELEASED')

    def test_the_four_hours_count_from_the_start_of_the_plan(self):
        start = job.now()
        times = iter([start]+[start+job.dt.timedelta(hours=1)]*9)
        with patch.object(job, 'now', lambda: next(times)): self.prepared()
        self.assertEqual(self.env['PREPARED_AT'], start.isoformat())

    def test_the_lease_line_is_read_not_assumed(self):
        with patch.object(c.Lease, 'release', lambda lease, **_: None):
            public = self.stops('CHANGES_NEED_CLOUDSHELL', plans=[{'resource_changes': [KMS]}])
        self.assertIn('still held by a Terraform run', public); self.assertNotIn('lease is free', public)

    def test_no_review_without_the_private_copy(self):
        public = self.stops('PRIVATE_COPY_NOT_SAVED', refuse_put=['plan.txt'])
        self.assertIn('could not be saved', public); self.assertNotIn('s3://', public)

    def test_an_incomplete_plan(self): self.stops('PLAN_INCOMPLETE', plans=[{**ROUTINE, 'complete': False}])

    def test_cancelling_the_plan_frees_the_lease(self):
        self.stops('CANCELLED', cancel='plan')
        self.assertIn('dynamodb update-item', self.world()['aws']); self.assertEqual(self.world()['lease'], {})


class AllowedChanges(unittest.TestCase):
    index = index()

    def accepts(self, change, *names, beside=KEPT):
        inspection = job.Inspection()
        inspection(plan(*beside, change), self.index)
        self.assertEqual([what for _, what, address in inspection.allowed if address == change['address']], [list(names)])

    def refuses(self, *changes, beside=KEPT, **extra):
        for change in changes:
            inspection = job.Inspection()
            with self.assertRaises(c.ReleaseError, msg=change): inspection(plan(*beside, change, **extra), self.index)
            self.assertEqual([address for address, _ in inspection.refused], [change.get('address')], change)

    def test_types_and_actions(self):
        group = lambda key: row('aws_lb_target_group.x', 'aws_lb_target_group', ['update'], {key: 1}, {key: 2})
        cors = lambda actions, key='cors_rule', bucket='hid-staging-documents-1': row('aws_s3_bucket_cors_configuration.x',
            'aws_s3_bucket_cors_configuration', actions, {'bucket': bucket, key: 1}, {'bucket': bucket, key: 2})
        guard = lambda actions: row('terraform_data.x', 'terraform_data', actions, {'input': 1, 'output': 1}, {'input': 2}, {'output': True})
        self.accepts(group('health_check'), 'health_check'); self.accepts(cors(['update']), 'cors_rule')
        self.accepts(guard(['create']), 'input'); self.accepts(guard(['update']), 'input', 'output')
        self.refuses(alarm(('delete',)), alarm(('delete', 'create')), alarm(('forget',)), alarm(row_extra={'previous_address': 'old.x'}),
            alarm(('create',), row_extra={'deposed': '1'}), {**alarm(), 'address': 'x`<b>'}, group('port'), cors(['create']), cors(['delete']),
            cors(['update'], 'bucket'), cors(['update'], bucket='other'), guard(['delete']),
            *(row(kind+'.x', kind, [name], {}, {}) for name in ('create', 'update', 'delete') for kind in (
                'aws_iam_role', 'aws_iam_role_policy', 'aws_kms_key', 'aws_db_instance', 'aws_s3_bucket_policy', 'aws_backup_plan')))
        moved = alarm(); moved['change']['importing'] = {'id': 'x'}
        self.refuses(moved)

    def test_a_service_never_loses_tasks(self):
        self.accepts(service(desired_count=2), 'desired_count')
        self.refuses(service(desired_count=0), service(2, desired_count=1), service(3, desired_count=2), service(desired_count=None),
            service(tags={'a': 1}), service(network_configuration=[1]), service(enable_execute_command=True), service())
        self.accepts(service(deployment_maximum_percent=300), 'deployment_maximum_percent')
        self.refuses(service(deployment_minimum_healthy_percent=0, deployment_maximum_percent=100), service(deployment_minimum_healthy_percent=99),
            service(deployment_maximum_percent=199), service(deployment_minimum_healthy_percent=None))
        hidden = service(health_check_grace_period_seconds=1); hidden['change']['after_unknown']['desired_count'] = True
        self.refuses(hidden)

    def test_a_service_gets_only_its_own_new_task_definition(self):
        kept = KEPT[1:]
        self.accepts(released(), 'task_definition', beside=[*kept, task()])
        # After a backend release a newer revision runs than the one Terraform knows.
        self.accepts(released(revision=REVISION+'5'), 'task_definition', beside=[*kept, task()])
        # After a rollback an older one runs.
        self.accepts(released(revision=REVISION+'3'), 'task_definition', job.OLDER_RUNS, beside=[*kept, task()])
        self.refuses(released(revision='arn:other:5'), released(revision='arn'), released(revision=None), beside=[*kept, task()])
        # Without a new revision in the plan, nothing shows what the service would go to.
        for number in '35': self.refuses(service(revision=REVISION+number, task_definition=REVISION+'4'))
        self.refuses(service(task_definition='SECRET-other-family'), service(task_definition=None), released())
        self.refuses(service(task_definition='SECRET-other-family'), service(desired_count=2), beside=[*kept, task()])
        self.refuses(released(), service(desired_count=2), beside=[*kept, {**task(), 'address': TASK.replace('gateway', 'ehr-api')}])
        self.refuses({**service(desired_count=2), 'address': SERVICE.replace('gateway', 'ehr-api')})
        self.refuses(service(task_definition=None), beside=[*kept, row(TASK, 'aws_ecs_task_definition', ['no-op'], {}, {})])
        for references in ((), ('aws_ecs_task_definition.migration', 'each.key'), ('aws_ecs_task_definition.production',),
                           ('aws_ecs_task_definition.production', 'each.key', 'aws_ecs_task_definition.migration[0].arn')):
            self.refuses(released(), beside=[*kept, task()], configuration=configuration(references))
        self.refuses(released(), beside=[*kept, task()], configuration={'root_module': {}})

    def test_a_new_alarm_or_filter_never_replaces_one_of_the_same_name(self):
        new = lambda **changes: alarm(('create',), **changes)
        self.accepts(new(), *sorted(k for k, v in new()['change']['after'].items() if v), beside=[KEPT[1]])
        self.accepts(log_filter(log_group_name='/hid/y', name='kept'), 'log_group_name', 'name', 'pattern')
        self.refuses(new(alarm_name='hid-kept'), new(alarm_name=None), log_filter(name='kept'), log_filter(name=''), log_filter(log_group_name=None))
        renamed = {**alarm(threshold=2), 'address': 'aws_cloudwatch_metric_alarm.other'}
        renamed['change']['before']['alarm_name'] = renamed['change']['after']['alarm_name'] = 'hid-new'
        self.refuses(new(alarm_name='hid-new'), beside=[*KEPT, renamed])
        for change in (new(), log_filter()):
            inspection = job.Inspection()
            with self.assertRaises(c.ReleaseError): inspection(plan(*KEPT, change, {**change, 'address': change['address']+'2'}), self.index)
            self.assertEqual(len(inspection.refused), 2)

    def test_a_new_alarm_tells_only_a_topic_that_alarms_tell_now(self):
        for topic in ('arn:aws:lambda:eu-west-1:659225405023:function:x', 'arn:aws:sns:eu-west-1:111111111111:SECRET', TOPIC+'2'):
            self.refuses(*(alarm(('create',), **{'threshold': 1, key: [TOPIC, topic]}) for key in ('alarm_actions', 'ok_actions', 'insufficient_data_actions')))
        self.refuses(alarm(('create',)), beside=[])
        scaling = copy.deepcopy(KEPT[1]); scaling['change']['before']['alarm_actions'].append('arn:aws:autoscaling:x')
        self.refuses(alarm(('create',), alarm_actions=['arn:aws:autoscaling:x']), beside=[scaling])
        # Two new alarms do not vouch for each other's topic.
        new = [{**alarm(('create',), alarm_name=name, alarm_actions=[TOPIC+'2']), 'address': 'aws_cloudwatch_metric_alarm.'+name} for name in 'ab']
        inspection = job.Inspection()
        with self.assertRaises(c.ReleaseError): inspection(plan(*KEPT, *new), self.index)
        self.assertEqual(len(inspection.refused), 2)

    def test_names_that_the_role_may_not_write_are_refused(self):
        self.refuses(alarm(('create',), alarm_name='x-hid-'), alarm(('create',), alarm_name='HID-x'), log_filter(log_group_name='/aws/rds/instance/x/postgresql'),
            log_filter(log_group_name='/hid'))
        other = alarm(); other['change']['before']['alarm_name'] = other['change']['after']['alarm_name'] = 'other'
        legacy = service(desired_count=2); legacy['change']['before']['name'] = legacy['change']['after']['name'] = 'hid-staging-gateway'
        self.refuses(other, legacy)

    def test_another_aws_region_is_refused(self):
        # The provider writes the region of every resource into the plan. The role may write in one only.
        self.accepts(log_filter(region='eu-west-1'), 'log_group_name', 'name', 'pattern', 'region')
        elsewhere = alarm(); elsewhere['change']['before']['region'] = elsewhere['change']['after']['region'] = 'us-east-1'
        self.refuses(alarm(('create',), region='us-east-1'), log_filter(region='us-east-1'), log_filter(unknown={'region': True}), elsewhere)

    def test_a_new_filter_does_not_write_to_a_metric_that_an_alarm_measures(self):
        new = lambda name, space='n': log_filter(metric_transformation=[{'namespace': space, 'name': name, 'value': '0'}])
        self.accepts(new('m', 'other'), 'log_group_name', 'metric_transformation', 'name', 'pattern')
        self.refuses(new('m'))
        sums = copy.deepcopy(KEPT[1])
        sums['change']['before'] = {'alarm_name': 'hid-sum', 'metric_query': [{'expression': 'a'}, {'metric': [{'namespace': 'n', 'metric_name': 'q'}]}]}
        self.refuses(new('q'), beside=[*KEPT, sums])
        # A new alarm may come with its own filter.
        self.accepts(new('new'), 'log_group_name', 'metric_transformation', 'name', 'pattern', beside=[*KEPT, alarm(('create',), metric_name='new')])

    def test_a_new_external_data_source_is_refused(self):
        found = {'data.external.'+name for path in (REPO/'infra/terraform').rglob('*.tf') if '.terraform' not in path.parts
                 for name in re.findall(r'^data "external" "(\w+)"', path.read_text(), re.M)}
        self.assertEqual(found, job.EXTERNAL)
        programs = lambda *names: {'root_module': {'resources': [{'address': name, 'mode': 'data', 'type': 'external'} for name in names]}}
        job.Inspection()(plan(configuration=programs(*job.EXTERNAL)), self.index)
        inspection = job.Inspection()
        with self.assertRaisesRegex(c.ReleaseError, 'CHANGES_NEED_CLOUDSHELL'):
            inspection(plan(configuration=programs(*job.EXTERNAL, 'data.external.SECRET')), self.index)
        self.assertEqual([address for address, _ in inspection.refused], ['data.external.SECRET'])

    def test_a_plan_that_would_run_a_program_is_refused(self):
        program = {'provisioners': [{'type': 'local-exec', 'expressions': {'command': {'constant_value': 'SECRET'}}}]}
        inspection = job.Inspection()
        with self.assertRaisesRegex(c.ReleaseError, 'CHANGES_NEED_CLOUDSHELL'): inspection(plan(configuration=configuration(**program)), self.index)
        self.assertEqual(inspection.refused, [('module.application.module.inner.terraform_data.x', 'it has a provisioner, which runs a program')])
        for missing in ({}, None, {'root_module': None}):
            with self.assertRaisesRegex(c.ReleaseError, 'PLAN_INCOMPLETE'): job.Inspection()(plan(configuration=missing), self.index)

    def test_an_alarm_keeps_what_it_measures_and_whom_it_tells(self):
        self.accepts(alarm(), 'threshold'); self.accepts(alarm(period=5, treat_missing_data='x'), 'period', 'treat_missing_data')
        self.refuses(alarm(actions_enabled=False), alarm(alarm_actions=[]), alarm(alarm_actions=['other']), alarm(ok_actions=[]),
            alarm(metric_name='other'), alarm(namespace='other'), alarm(dimensions={}), alarm(metric_query=[1]), alarm(tags={'a': 1}),
            alarm(('create',), alarm_actions=[]), alarm(('create',), actions_enabled=False))
        hidden = alarm(); hidden['change']['after_unknown'] = {'threshold': True}
        self.refuses(hidden)

    def test_a_log_filter_may_be_added_but_not_changed(self):
        self.accepts(log_filter(unknown={'id': True}), 'log_group_name', 'name', 'pattern')
        self.refuses(log_filter(('update',)), log_filter(('delete',)), log_filter(unknown={'pattern': True}))

    def test_a_task_definition_changes_only_its_released_image_and_environment(self):
        self.accepts(task(), 'gateway image')
        self.accepts(task(cpu='512'), 'cpu', 'gateway image')
        self.accepts(task(OLD_RELEASED), 'gateway image')
        self.accepts(task(old=OLD_RELEASED), 'a new revision, no setting differs')
        environment = [{'name': 'KEPT', 'value': 'SECRET-1'}, {'name': 'LIMIT', 'value': ''}, {'name': 'ADDED', 'value': 'x'}]
        self.accepts(task(containers(environment=environment)), 'gateway image', 'gateway environment (ADDED, LIMIT)')
        self.accepts(task(containers(environment=[])), 'gateway image', 'gateway environment (KEPT, LIMIT)')
        self.accepts(task(containers(environment=[{'name': 'KEPT', 'value': 'SECRET-1'}, {'name': 'LIMIT'}])), 'gateway image', 'gateway environment (LIMIT)')
        for changes in ({'command': ['x']}, {'entryPoint': ['x']}, {'user': '0'}, {'secrets': []}, {'mountPoints': []}, {'privileged': True},
                        {'secrets': [{'name': 'TOKEN', 'valueFrom': 'other'}]}, {'mountPoints': [{'containerPath': '/x', 'sourceVolume': 'y'}]},
                        {'healthCheck': {'command': ['CMD', 'x']}}, {'environmentFiles': [{'value': 'x'}]}, {'readonlyRootFilesystem': True},
                        {'logConfiguration': {'logDriver': 'awslogs', 'options': {}}}, {'essential': False}, {'Command': ['x']}, {'unheardOf': 1},
                        {'environment': environment*2}, {'environment': [{'name': '`<b>', 'value': 'x'}]}, {'environment': 'x'}):
            self.refuses(task(containers(**changes)))
        for changes in ({'image': 'x'}, {'user': '0'}, {'command': ['x']}, {'environment': []}): self.refuses(task(containers(agent=changes)))
        kept = task(); kept['change']['before']['skip_destroy'] = kept['change']['after']['skip_destroy'] = False
        self.refuses(kept)
        main, agent = containers()
        self.refuses(task([main]), task([main, agent, {**main, 'name': 'extra'}]), task([main, main]), task([]), task([main, {**agent, 'name': 'other'}]),
            task(containers(uri=image('gateway', 'b'))), task(containers(uri=image('ehr-api'))), task(container_definitions='SECRET not JSON'),
            task(container_definitions=None), task(skip_destroy=False), task(task_role_arn='other'), task(family='other'), task(volume=[]),
            task(volume=[{'name': 'workload-tokens', 'host_path': '/'}]), task(network_mode='host'), task(pid_mode='host'), task(enable_fault_injection=True, unknown={'enable_fault_injection': False}))

    def test_a_migration_task_uses_the_released_migration_image(self):
        for name in ('database-migration', 'identity-promotion'):
            alone = lambda uri: containers(name, uri)[:1]
            old = alone('SECRET-old')
            self.accepts(task(alone(self.index['migration_image_uri']), old), name+' image')
            self.refuses(task(alone(image('database-migration', 'b')), old), task(alone(image('gateway')), old))
        self.refuses(task(containers('other', image('gateway'))[:1], containers('other', 'SECRET-old')[:1]))

    def test_a_one_off_task_may_only_get_a_new_image(self):
        for name in ('database-migration', 'identity-promotion'):
            new = lambda **changes: containers(name, self.index['migration_image_uri'], **changes)[:1]
            old = containers(name, 'SECRET-old')[:1]
            kept = old[0]['environment']
            self.accepts(task(new(), old), name+' image')
            self.refuses(task(new(environment=[*kept, {'name': 'ADDED', 'value': 'x'}]), old), task(new(environment=kept[:1]), old),
                task(new(environment=[{**kept[0], 'value': 'x'}, kept[1]]), old), task(new(), new(environment=[])),
                task(new(), old, cpu='512'), task(new(), old, memory='2048'))

    def test_a_variable_that_steers_the_runtime_is_refused(self):
        kept = containers()[0]['environment']
        for name in ('NODE_OPTIONS', 'NODE_PATH', 'NODE_EXTRA_CA_CERTS', 'NODE_TLS_REJECT_UNAUTHORIZED', 'NODE_ENV', 'LD_PRELOAD', 'LD_LIBRARY_PATH',
                     'HTTP_PROXY', 'https_proxy', 'All_Proxy', 'NO_PROXY', 'AWS_ENDPOINT_URL', 'AWS_ENDPOINT_URL_S3', 'AWS_CONTAINER_CREDENTIALS_FULL_URI',
                     'node_options', 'Ld_Preload', 'NGINX_ENVSUBST_OUTPUT_DIR', 'OPENSSL_CONF', 'SSL_CERT_FILE', 'PATH'):
            there = containers(environment=[*kept, {'name': name, 'value': 'x'}])
            self.refuses(task(there), task(old=there), task(containers(environment=[*kept, {'name': name, 'value': 'y'}]), there))
            self.accepts(task(there, there), 'a new revision, no setting differs')
        for name in ('TRUST_PROXY_CIDRS', 'GATEWAY_TRUSTED_PROXY_CIDR', 'SENTRY_RELEASE_PATH', 'BUILD_NODE_LIMIT'):
            self.accepts(task(containers(environment=[*kept, {'name': name, 'value': 'x'}])), 'gateway image', 'gateway environment ('+name+')')

    def test_what_the_approver_cannot_see_yet_is_refused(self):
        for name in ('container_definitions', 'task_role_arn', 'cpu'): self.refuses(task(unknown={name: True}))
        self.refuses(task(unknown={'volume': [{'host_path': True}]}))

    def test_rows_it_does_not_recognise_are_refused(self):
        same = {'actions': ['no-op'], 'before': {}, 'after': {}}
        self.refuses({**alarm(), 'mode': 'ephemeral'}, {k: v for k, v in alarm().items() if k != 'mode'}, {**alarm(), 'mode': 'data'},
            {**KMS, 'mode': 'new', 'change': same}, {**KMS, 'change': {**same, 'actions': ['read']}}, {**KMS, 'change': {**same, 'actions': []}},
            {**KMS, 'change': {**same, 'actions': ['no-op', 'other']}}, {'address': 'x', 'mode': 'managed', 'change': {}})
        inspection = job.Inspection()
        inspection(plan({**KMS, 'change': same}, {**KMS, 'mode': 'data', 'change': {**same, 'actions': ['read']}}), self.index)
        self.assertEqual((inspection.allowed, inspection.refused), ([], []))

    def test_moves_imports_and_actions_are_refused_even_without_a_change(self):
        same = {**KMS, 'change': {'actions': ['no-op']}}
        for changed in (plan({**same, 'previous_address': 'x'}), plan(action_invocations=[{}]), plan(deferred_action_invocations=[{}]),
                        plan({**same, 'change': {'actions': ['no-op'], 'importing': {'id': 'x'}}})):
            with self.assertRaisesRegex(c.ReleaseError, 'CHANGES_NEED_CLOUDSHELL'): job.Inspection()(changed, self.index)

    def test_the_aws_role_covers_exactly_these_types(self):
        roles = (REPO/'infra/github-apply/main.tf').read_text()
        block = roles[roles.index('  change_writes = {\n'):roles.index('\n  }\n', roles.index('  change_writes = {\n'))]
        self.assertEqual(set(re.findall(r'^    (\w+)\s+= \[', block, re.M)), set(job.CHANGES))
        # The start of the names that the role may write, by type.
        limits = {}
        for kind, rules in re.findall(r'^    (\w+)\s+= \[\n(.*?)^    \]$', block, re.M | re.S):
            for text in re.findall(r'Resource\s+= "arn:[^"]*?(?::log-group:|:alarm:|:service/hid-production/|:s3:::)([^"]+)"', rules):
                limits.setdefault(kind, set()).add(text)
        self.assertEqual(re.search(r'arn_suffix\s+= "([^:"]+):', roles).group(1), c.REGION)
        self.assertEqual(limits, {kind: {prefix+'*'} for kind, (_, prefix) in job.WRITABLE.items()})
        for environment in (job.PLAN_ENVIRONMENT, job.APPLY_ENVIRONMENT): self.assertIn('"'+environment+'"', roles)
        for key, arn in job.ROLES.items():
            self.assertEqual(arn.rsplit('/', 1)[1], 'hid-production-infrastructure-'+key.split('_')[0].lower())
        self.assertIn('"hid-production-infrastructure-${each.key}"', roles)
        for name in (job.STATE_BUCKET, job.STATE_KEY, job.RUNS_PREFIX): self.assertIn(name, roles)

    def test_only_fixed_codes_are_public(self):
        for error, code in ((c.ReleaseError('AWS_AccessDenied'), 'AWS_AccessDenied'), (c.ReleaseError('SECRET value'), 'UNEXPECTED_FAILURE'),
                            (ValueError('PLAIN'), 'UNEXPECTED_FAILURE'), (KeyboardInterrupt(), 'CANCELLED')):
            self.assertEqual(job.public_code(error), code)


class WorkflowShape(unittest.TestCase):
    called, caller = CALLED.read_text(), CALLER.read_text()

    def jobs(self, text):
        parts = re.split(r'^  ([\w-]+):\n', text[text.index('\njobs:\n'):], flags=re.M)
        return dict(zip(parts[1::2], parts[2::2]))

    def test_only_a_manual_run_reaches_the_cloud_jobs(self):
        code = re.sub(r'^\s*#.*$', '', self.called+self.caller, flags=re.M)
        self.assertNotIn('pull_request_target', code)
        self.assertEqual(re.findall(r'^  (\w+):$', self.called[self.called.index('\non:\n'):self.called.index('\npermissions:')], re.M), ['workflow_call'])
        jobs = self.jobs(self.caller)
        self.assertEqual(set(jobs), {'validate', 'apply-roles', 'production'})
        self.assertIn("    if: github.event_name == 'workflow_dispatch'\n", jobs['production'])
        self.assertIn('uses: ./.github/workflows/production-infrastructure.yml', jobs['production'])
        self.assertIn('    concurrency:\n      group: production-infrastructure\n      cancel-in-progress: false\n', jobs['production'])
        for name in ('validate', 'apply-roles'):
            for word in ('id-token', 'secrets.', 'environment:', 'configure-aws'): self.assertNotIn(word, jobs[name])

    def test_gate_first_then_plan_then_approval(self):
        jobs = self.jobs(self.called)
        self.assertEqual(list(jobs), ['gate', 'prepare', 'apply'])
        for word in ('environment:', 'id-token', 'configure-aws'): self.assertNotIn(word, jobs['gate'])
        self.assertIn('    needs: gate\n', jobs['prepare']); self.assertIn('    environment: production-infrastructure-plan\n', jobs['prepare'])
        self.assertIn("    needs: prepare\n    if: needs.prepare.outputs.outcome == 'ready'\n", jobs['apply'])
        self.assertIn('    environment: production-infrastructure-apply\n', jobs['apply'])
        self.assertLess(jobs['apply'].index('production_apply_job.py check'), jobs['apply'].index('configure-aws-credentials'))
        self.assertIn('env.PLAN_ROLE_ARN', jobs['prepare']); self.assertIn('env.APPLY_ROLE_ARN', jobs['apply'])

    def test_time_limits_and_release_settings(self):
        limits = {name: re.search(r'timeout-minutes: (\d+)', text).group(1) for name, text in self.jobs(self.called).items()}
        self.assertEqual(limits, {'gate': '10', 'prepare': '45', 'apply': '110'})
        handover = (REPO/'infra/DEVOPS_HANDOVER.md').read_text()
        for name in ('RELEASE_BUCKET', 'RELEASE_KMS_KEY_ARN', 'RELEASE_LEASE_TABLE'):
            value = re.search('^  '+name+r': (\S+)$', self.called, re.M).group(1)
            self.assertIn('$env:'+name+' = "'+value+'"', handover)

    def test_nothing_public_beside_the_script(self):
        for word in ('upload-artifact', 'actions/cache', 'secrets.', 'continue-on-error', 'always()', 'set -x'): self.assertNotIn(word, self.called)
        for line in re.findall(r'^\s*(?:- )?run: (?!\|)(.*)$', self.called, re.M):
            self.assertRegex(line, r'^exec python scripts/production_apply_job\.py (gate|prepare|check|apply)$')
        self.assertNotRegex(self.called, r'(?m)^\s*terraform ')
        self.assertNotRegex(self.caller, r'terraform (plan|apply|destroy)')

    def test_actions_are_pinned(self):
        for line in re.findall(r'uses: (\S+)', self.called+self.caller):
            self.assertRegex(line, r'^\./\.github/workflows/production-infrastructure\.yml$|@[0-9a-f]{40}$')


if __name__ == '__main__': unittest.main()
