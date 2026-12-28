"""The GitHub job that applies infra/terraform after the owner presses Approve.

.github/workflows/production-infrastructure.yml calls this in one run:
  gate     no AWS: every switch and GitHub setting is as required, else stop
  prepare  AWS plan role: plan with the release helper, publish a safe summary
  check    no AWS, after Approve: gate again, the recorded approval, the plan's age
  apply    AWS apply role: the helper re-plans, compares with the approved plan, applies

The repository is public, so its logs and summaries are too. Everything Terraform and
the helper print goes to a private file, stored only in the private state bucket. The
log gets fixed sentences, failure codes, counts, and the address, action and changed
setting names of the changes it allows, all declared in this public repository.

The lease, release index, source hash, second plan and fingerprint comparison are all
production_release_infrastructure.py's own. infra/DEVOPS_HANDOVER.md: "GitHub apply job".
"""
import base64
import contextlib
import datetime as dt
import json
import os
import pathlib
import re
import signal
import sys
import tempfile
import production_release_infrastructure as helper
from production_deployment_core import (ACCOUNT, AWS, OWNER_ID, REGION, GitHub, Lease, ReleaseError, canonical, now,
                                        require, sha, timestamp)

# The GitHub user ID of the one person whose Approve counts. None keeps the job off.
# Set it, in a reviewed pull request, only once that account is used by the owner alone:
# GitHub proves which account pressed Approve, never which person (handover, step 1).
APPROVER_ID = None

REPOSITORY, REPOSITORY_ID, BRANCH = 'D-Eminence/hid-system', '1317340803', 'dev'
PLAN_ENVIRONMENT = 'production-infrastructure-plan'
APPLY_ENVIRONMENT = 'production-infrastructure-apply'
ROLES = {'PLAN_ROLE_ARN': 'arn:aws:iam::'+ACCOUNT+':role/hid-production-infrastructure-plan',
         'APPLY_ROLE_ARN': 'arn:aws:iam::'+ACCOUNT+':role/hid-production-infrastructure-apply'}
STATE_BUCKET = 'health-identity-tfstate-a9a5ea0aaedf638c8a164acb43'
STATE_KEY = 'health-identity/production/terraform.tfstate'
RUNS_PREFIX = 'health-identity/production/apply-runs/'
VAR_FILE = helper.ROOT/'environments/production.tfvars'
PLAN_VALID = dt.timedelta(hours=4)

# The only changes this job may make: resource type -> action -> the arguments that may
# differ (None: any). Everything else is refused at plan time and stays in CloudShell.
# infra/github-apply/main.tf grants the matching AWS writes; a test compares the two.
# Not here on purpose: what an alarm measures and whom it tells, and what a log filter counts.
CHANGES = {
    'aws_cloudwatch_log_metric_filter': {'create': None},
    'aws_cloudwatch_metric_alarm': {'create': None, 'update': {'threshold', 'comparison_operator', 'statistic', 'period',
        'evaluation_periods', 'datapoints_to_alarm', 'treat_missing_data', 'alarm_description'}},
    'aws_ecs_service': {'update': {'task_definition', 'desired_count', 'health_check_grace_period_seconds',
        'deployment_minimum_healthy_percent', 'deployment_maximum_percent'}},
    'aws_ecs_task_definition': {'replace': {'container_definitions', 'cpu', 'memory'}},
    'aws_lb_target_group': {'update': {'health_check', 'deregistration_delay'}},
    'aws_s3_bucket_cors_configuration': {'update': {'cors_rule'}},
    'terraform_data': {'create': None, 'update': {'input', 'output'}},
}
# The only arguments whose new value may be "known after apply": AWS or Terraform fills them in.
FILLED_IN = {'arn', 'arn_without_revision', 'id', 'revision', 'enable_fault_injection', 'task_definition', 'output',
             'evaluate_low_sample_count_percentiles', 'apply_on_transformed_logs'}
# AWS overwrites an alarm or a log filter when a new one has the same name.
NAMES = {'aws_cloudwatch_metric_alarm': ('alarm_name',), 'aws_cloudwatch_log_metric_filter': ('log_group_name', 'name')}
# The names the apply role may write start like this, in infra/github-apply/main.tf too (a test compares them).
# Any other name would pass Approve and then stop the apply half-way.
WRITABLE = {'aws_cloudwatch_metric_alarm': ('alarm_name', 'hid-'), 'aws_cloudwatch_log_metric_filter': ('log_group_name', '/hid/'),
            'aws_ecs_service': ('name', 'hid-production-'), 'aws_s3_bucket_cors_configuration': ('bucket', 'hid-staging-documents-')}
TOKEN_AGENT = 'workload-token-agent'
# The containers of the two one-off tasks. Only their image may change.
ONE_OFF = ('database-migration', 'identity-promotion')
# Variables that Node, nginx, the system loader, TLS or the AWS SDK obey by themselves: they
# can make a container run other code, trust another certificate or call another address.
STEERING = re.compile(r'(NODE|NGINX|LD|OPENSSL|SSL_CERT|AWS)_.*|.*_PROXY|PATH', re.IGNORECASE)
# The data sources that run a program while planning. Any other one is refused.
EXTERNAL = {'data.external.release_state', 'data.external.production_ownership'}
OLDER_RUNS = 'an older revision runs now, so what the newer one changed comes back too, unless this plan removes it'
FEWER_TASKS = 'would run fewer tasks'
ADDRESS = re.compile(r'[A-Za-z0-9_.-]+(?:\[(?:[0-9]+|"[A-Za-z0-9_.:/-]+")\][A-Za-z0-9_.-]*)*')
VARIABLE = re.compile(r'[A-Za-z_][A-Za-z0-9_]*')
PUBLIC_CODE = re.compile(r'[A-Z0-9_]+|AWS_[A-Za-z0-9]+')

HELP = {
    'APPLY_JOB_SWITCHED_OFF': 'The apply job is switched off: repository variable PRODUCTION_INFRASTRUCTURE_APPLY_ENABLED is not exactly true.',
    'UNTRUSTED_REPOSITORY': 'This is not the D-Eminence/hid-system repository.',
    'MANUAL_RUN_FROM_DEV_REQUIRED': 'Start this workflow by hand on branch dev.',
    'NEW_RUN_REQUIRED': 'Re-running is not allowed: the old plan and approval would be reused. Start a new run.',
    'COMMIT_IS_NOT_THE_TIP_OF_DEV': 'The commit given is not the newest commit on dev. Start a new run with that one.',
    'PLAN_ROLE_ARN_NOT_CONFIGURED': 'Repository variable PRODUCTION_INFRASTRUCTURE_PLAN_ROLE_ARN is missing or wrong.',
    'APPLY_ROLE_ARN_NOT_CONFIGURED': 'Repository variable PRODUCTION_INFRASTRUCTURE_APPLY_ROLE_ARN is missing or wrong.',
    'APPROVER_NOT_SET': 'APPROVER_ID is not set in production_apply_job.py.',
    'APPROVER_STARTED_THE_RUN': 'The approver may not start the run. Someone else must start it.',
    'PLAN_ENVIRONMENT_MISSING': 'GitHub environment production-infrastructure-plan does not exist.',
    'APPLY_ENVIRONMENT_MISSING': 'GitHub environment production-infrastructure-apply does not exist.',
    'ENVIRONMENT_ADMIN_BYPASS_ALLOWED': 'An environment lets administrators skip its rules.',
    'ENVIRONMENT_BRANCH_NOT_DEV_ONLY': 'An environment is not limited to branch dev.',
    'APPLY_ENVIRONMENT_REVIEWER_WRONG': 'The apply environment must have exactly one reviewer, the approver, and prevent self-review.',
    'DEV_BRANCH_NOT_LOCKED': 'Branch dev needs a ruleset: pull request with a code owner approval, stale approvals dismissed on a new push, no force push, no deletion.',
    'APPROVAL_NOT_RECORDED': 'GitHub has no approval of this run by the approver.',
    'PLAN_EXPIRED': 'The approved plan is more than 4 hours old. Start a new run.',
    'CHANGES_NEED_CLOUDSHELL': 'The plan has changes this job may not make. Nothing was changed. The reasons are at the end of the private file named on this page. '
                               'Read them before anyone applies this commit from CloudShell.',
    'SERVICE_WOULD_RUN_FEWER_TASKS': 'The plan would stop tasks that a service runs now. Nothing was changed.',
    'INFRASTRUCTURE_PLAN_CHANGED_REVIEW_REQUIRED': 'The plan made after Approve differs from the approved one.',
    'UNEXPECTED_FAILURE': 'The end of the private log names the error.',
    'PLAN_INCOMPLETE': 'Terraform did not produce a complete plan.',
    'PRIVATE_COPY_NOT_SAVED': 'The private copy could not be saved, so nobody could review the plan.',
    'AWS_ConditionalCheckFailedException': 'The release lease is held: a release or another Terraform run is in progress, or one stopped part-way.',
    'LEASE_NOT_RELEASED': 'The plan is not offered for approval, because the release lease is not confirmed free.',
    'SERVICE_ROLLED_BACK': 'A service did not start on its new version, so AWS put the old one back. That change is NOT live.',
    'INFRASTRUCTURE_RUNTIME_NOT_SETTLED': 'The services did not settle within 15 minutes of the change.',
    'LIVE_INDEX_DIFFERS': 'The running services differ from the release index. See the handover.',
    'CANCELLED': 'The run was cancelled.',
}
STATE_NOT_SAVED = '**Terraform could not save its state. Stop, and get help before anyone plans or applies.**'
LEASE_STEPS = 'steps 2 and 3 of "If a helper apply stops part-way" in infra/DEVOPS_HANDOVER.md.'
LEASES = {
    'free': 'The release lease is free.',
    'release': 'A backend release holds the release lease. Wait for it to finish.',
    'terraform': 'The release lease is still held by a Terraform run. Backend releases stop until it is released: '+LEASE_STEPS,
    'unknown': 'The release lease could not be read. Check it: '+LEASE_STEPS,
}


# ---- What may be public ----

def say(*lines):
    text = '\n'.join(lines)+'\n'
    print(text, flush=True)
    if os.environ.get('GITHUB_STEP_SUMMARY'):
        with open(os.environ['GITHUB_STEP_SUMMARY'], 'a', encoding='utf-8') as summary: summary.write(text+'\n')


def public_code(error):
    if isinstance(error, KeyboardInterrupt): return 'CANCELLED'
    if isinstance(error, ReleaseError) and PUBLIC_CODE.fullmatch(str(error)): return str(error)
    return 'UNEXPECTED_FAILURE'


def explain(code):
    return '**Stopped: '+code+'**'+(' - '+HELP[code] if code in HELP else '')


@contextlib.contextmanager
def private_output(path):
    """Send everything this process and its children print to a private file."""
    sys.stdout.flush(); sys.stderr.flush()
    kept = os.dup(1), os.dup(2)
    target = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        os.dup2(target, 1); os.dup2(target, 2)
        yield
    finally:
        sys.stdout.flush(); sys.stderr.flush()
        os.dup2(kept[0], 1); os.dup2(kept[1], 2)
        for descriptor in (*kept, target): os.close(descriptor)


# ---- Which changes the job may make ----

def has_unknown(value):
    # after_unknown keeps the shape of known lists and blocks ([{}], [false]); only true is unknown.
    if isinstance(value, dict): value = list(value.values())
    return any(map(has_unknown, value)) if isinstance(value, list) else value is True


class Refused(Exception):
    """Why a change is not for this job. For the private log: it may name resources."""


def allow(condition, reason):
    if not condition: raise Refused(reason)


def filled(value):
    """The value without the empty settings that AWS adds, so that only real differences are left."""
    if isinstance(value, dict):
        return {k: v for k, v in ((k, filled(v)) for k, v in value.items()) if v not in (None, '', [], {})}
    return [filled(v) for v in value] if isinstance(value, list) else value


def by_name(rows):
    rows = rows or []
    allow(len({r['name'] for r in rows}) == len(rows), 'a name is used twice')
    return {r['name']: r for r in rows}


def container_changes(before, after, index, resized):
    """What differs inside the containers. Only a released image and environment variables may.
    `resized`: the other settings of the task definition that change (cpu, memory)."""
    old, new = by_name(json.loads(before)), by_name(json.loads(after))
    allow(new and set(old) == set(new), 'the set of containers changes')
    images = {name: r['image_uri'] for name, r in index['backend'].items()}
    images |= dict.fromkeys(ONE_OFF, index['migration_image_uri'])
    found = []
    for name in sorted(new):
        was, now_is = filled(old[name]), filled(new[name])
        if name == TOKEN_AGENT:
            allow(was == now_is, 'the token agent changes')
            continue
        allow(name in images and now_is.get('image') == images[name], 'the image is not the one in the release index')
        differs = {k for k in {*was, *now_is}-{'environment'} if was.get(k) != now_is.get(k)}
        allow(differs <= {'image'}, 'the container changes: '+', '.join(sorted(differs)))
        if differs: found.append(name+' image')
        # Compared as written: an empty value is still a change.
        was, now_is = by_name(old[name].get('environment')), by_name(new[name].get('environment'))
        names = sorted(k for k in {*was, *now_is} if was.get(k) != now_is.get(k))
        allow(all(map(VARIABLE.fullmatch, names)), 'a variable name is not valid')
        allow(not any(map(STEERING.fullmatch, names)), 'a variable that steers the runtime changes: '+', '.join(names))
        allow(name not in ONE_OFF or not (names or resized), 'only the image of a one-off task may change')
        if names: found.append(name+' environment ('+', '.join(names)+')')
    return found


def judge(row, index):
    """(action, names of what changes) if this job may make the change, else Refused."""
    change = row['change']
    allow(row.get('mode') == 'managed' and not (row.get('previous_address') or row.get('deposed') or change.get('importing')),
          'moved, imported or not a managed resource')
    actions = change['actions']
    name = 'replace' if sorted(actions) == ['create', 'delete'] else actions[0] if len(actions) == 1 else None
    allowed = CHANGES.get(row.get('type'), {})
    allow(name in allowed and ADDRESS.fullmatch(row['address']), 'this type or action is not on the list')
    before, after, unknown = (change.get(side) or {} for side in ('before', 'after', 'after_unknown'))
    hidden = {k for k in unknown if has_unknown(unknown[k])}
    allow(hidden <= FILLED_IN, 'known only after the apply: '+', '.join(sorted(hidden-FILLED_IN)))
    differs = {k for k in {*before, *after}-hidden if filled({k: before.get(k)}) != filled({k: after.get(k)})}
    if name == 'update': differs |= hidden
    allow(allowed[name] is None or differs <= allowed[name], 'other settings change: '+', '.join(sorted(differs-(allowed[name] or set()))))
    allow(after.get('region') in (None, REGION), 'the AWS role of this job may write only in '+REGION)
    if row['type'] in WRITABLE:
        key, prefix = WRITABLE[row['type']]
        allow((after.get(key) or '').startswith(prefix), 'the AWS role of this job may not write that name')
    if row['type'] == 'aws_cloudwatch_metric_alarm':
        allow(after.get('actions_enabled') is True and after.get('alarm_actions'), 'the alarm would tell nobody')
    if row['type'] == 'aws_ecs_service':
        allow(after['desired_count'] >= before['desired_count'], FEWER_TASKS)
        allow(all(after[k] >= before[k] for k in ('deployment_minimum_healthy_percent', 'deployment_maximum_percent')),
              'a lower rollout limit can stop the only task before the new one runs')
    if name != 'replace':
        allow(differs, 'no difference was recognised')
        return name, sorted(differs)
    # skip_destroy: the old revision stays in AWS, so this only adds a revision.
    allow(before.get('skip_destroy') is True and after.get('skip_destroy') is True, 'the old revision would be removed')
    resized = sorted(differs-{'container_definitions'})
    inside = container_changes(before['container_definitions'], after['container_definitions'], index, resized)
    return name, resized+inside or ['a new revision, no setting differs']


def configured(module, path=''):
    """Address, without keys -> resource, from the configuration that the plan was made of."""
    found = {path+row['address']: row for row in module.get('resources') or []}
    for name, call in (module.get('module_calls') or {}).items(): found |= configured(call['module'], path+'module.'+name+'.')
    return found


def watched(rows):
    """(namespace, name) of every metric that an alarm measures now."""
    alarms = [r['change'].get('before') or {} for r in rows if r.get('type') == 'aws_cloudwatch_metric_alarm']
    queries = [metric for alarm in alarms for query in alarm.get('metric_query') or [] for metric in query.get('metric') or []]
    return {(metric.get('namespace'), metric.get('metric_name')) for metric in alarms+queries}


def judge_beside(row, rows, resources):
    """Refuse what an allowed row shows only next to the rest of the plan. Returns what the page must add."""
    kind, change = row['type'], row['change']
    after = change.get('after') or {}
    if kind in NAMES and change['actions'] == ['create']:
        others = [r['change'] for r in rows if r is not row and r.get('type') == kind]
        name = [after.get(key) for key in NAMES[kind]]
        allow(all(name) and name not in [[(other.get('after') or {}).get(key) for key in NAMES[kind]] for other in others],
              'it has no name, or the name of another one, which it would replace')
        if kind == 'aws_cloudwatch_metric_alarm':
            topics = {arn for other in others for arn in (other.get('before') or {}).get('alarm_actions') or [] if arn.startswith('arn:aws:sns:')}
            told = [arn for key in ('alarm_actions', 'ok_actions', 'insufficient_data_actions') for arn in after.get(key) or []]
            allow(set(told) <= topics, 'it tells something else than a topic that alarms tell now')
        else:
            written = {(metric['namespace'], metric['name']) for metric in after.get('metric_transformation') or []}
            allow(not written & watched(rows), 'it writes to a metric that an alarm measures now')
    if kind == 'aws_ecs_service':
        # A service runs the task definition with its own name and key, never another one or an old revision.
        address = row['address'].replace('aws_ecs_service.', 'aws_ecs_task_definition.', 1)
        task = next((r['change'] for r in rows if r.get('address') == address), None)
        allow(task, 'its task definition is not in the plan')
        running = change['before']['task_definition']
        if change['after_unknown'].get('task_definition'):
            service = resources.get(re.sub(r'\[[^]]*]', '', row['address'])) or {}
            used = service.get('expressions', {}).get('task_definition', {}).get('references')
            allow(sorted(task['actions']) == ['create', 'delete'], 'its new revision is unknown, but its task definition does not change')
            allow(sorted(used or []) == ['aws_ecs_task_definition.'+service['name'], 'each.key'], 'it uses another task definition')
            # The plan compares with the last revision Terraform made. After a rollback that is not the running one.
            (family, _, last), (running_family, _, number) = task['before']['arn'].rpartition(':'), running.rpartition(':')
            allow(family == running_family, 'it runs another task definition now')
            if int(number) < int(last): return [OLDER_RUNS]
        else:
            arn = (task.get('after') or {}).get('arn')
            allow(arn and after.get('task_definition') == arn, 'it uses another task definition')
            # It then runs another one than Terraform's last: AWS or a release put it there.
            allow(running == arn, 'it would go to a revision made earlier, whose content this plan does not show')
    return []


class Inspection:
    """Sees the plan inside the helper, before it writes a manifest or applies."""
    def __init__(self):
        self.allowed, self.refused, self.drift, self.outputs, self.failed_checks = [], [], 0, 0, 0
        self.counts = None  # a hash of every service's live task count
        self.seen = self.passed = False  # a complete plan was seen; and every change in it is allowed

    def __call__(self, plan, index):
        require(not plan.get('errored') and plan.get('complete', True) and not plan.get('deferred_changes'), 'PLAN_INCOMPLETE')
        module = (plan.get('configuration') or {}).get('root_module')
        require(module is not None, 'PLAN_INCOMPLETE')
        resources = configured(module)
        self.seen, self.drift = True, len(plan.get('resource_drift') or [])
        self.outputs = sum(row.get('actions') != ['no-op'] for row in (plan.get('output_changes') or {}).values())
        self.failed_checks = sum(row.get('status') not in ('pass', 'unknown') for row in plan.get('checks') or [])
        rows = plan.get('resource_changes') or []
        self.counts = sha(canonical({row['address']: (row['change'].get('before') or {}).get('desired_count')
                                     for row in rows if row.get('type') == 'aws_ecs_service'}))
        for row in rows:
            actions = row.get('change', {}).get('actions')
            moved = row.get('previous_address') or row.get('deposed') or row.get('change', {}).get('importing')
            if not moved and (row.get('mode'), actions) in (('managed', ['no-op']), ('data', ['no-op']), ('data', ['read'])): continue
            try:
                name, what = judge(row, index)
                self.allowed.append((name, what+judge_beside(row, rows, resources), row['address']))
            except Refused as reason: self.refused.append((row.get('address'), str(reason)))
            except (KeyError, TypeError, ValueError, AttributeError): self.refused.append((row.get('address'), 'not recognised'))
        # The resource rows do not show these two, and the second plan and the apply run them with the apply role.
        self.refused += [(address, 'a new external data source, which runs a program') for address, r in resources.items()
                         if r.get('type') == 'external' and address not in EXTERNAL]
        self.refused += [(address, 'it has a provisioner, which runs a program') for address, r in resources.items() if 'provisioners' in r]
        self.refused += [('an action', 'actions are not on the list')
                         for key in ('action_invocations', 'deferred_action_invocations') for _ in plan.get(key) or []]
        only_tasks = all(reason == FEWER_TASKS for _, reason in self.refused)
        require(not self.refused, 'SERVICE_WOULD_RUN_FEWER_TASKS' if only_tasks else 'CHANGES_NEED_CLOUDSHELL')
        self.passed = True

    def fewer_tasks(self):
        count = sum(reason == FEWER_TASKS for _, reason in self.refused)
        return ['', 'Services that would run fewer tasks than now: '+str(count)+'. Autoscaling may have added tasks since the last apply, '
                'and this apply would take them away. Wait until the count is back, then start a new run. '
                'If the lower count is wanted, it needs CloudShell.'] if count else []

    def lines(self):
        if not self.seen: return ['No complete plan was made, so there are no changes to show.']
        listed = ['    '+name.ljust(8)+address+': '+', '.join(what) for name, what, address in sorted(self.allowed, key=lambda row: row[2])]
        return ['Changes this job may make: '+str(len(self.allowed)), '', *listed, '',
                'Changes that need CloudShell: '+str(len(self.refused))+' (not listed here, because this page is public)', *self.fewer_tasks(), '',
                'Output values that change: '+str(self.outputs), '',
                *(['**Terraform checks that fail: '+str(self.failed_checks)+'.** The full plan says which. Read it before you decide.', '']
                  if self.failed_checks else []),
                'Resources changed outside Terraform since the last apply: '+str(self.drift)+' (not listed here)']


# ---- GitHub checks, before any AWS access ----

def environment(github, name, missing):
    try: settings = github.get('environments/'+name)
    except ReleaseError as error:
        if str(error) == 'GITHUB_HTTP_404': raise ReleaseError(missing) from None
        raise
    require(settings.get('can_admins_bypass') is False, 'ENVIRONMENT_ADMIN_BYPASS_ALLOWED')
    require(settings.get('deployment_branch_policy') == {'protected_branches': False, 'custom_branch_policies': True},
            'ENVIRONMENT_BRANCH_NOT_DEV_ONLY')
    rows = github.get('environments/'+name+'/deployment-branch-policies?per_page=100').get('branch_policies', [])
    require([(r.get('name'), r.get('type', 'branch')) for r in rows] == [(BRANCH, 'branch')], 'ENVIRONMENT_BRANCH_NOT_DEV_ONLY')
    return settings


def switches():
    """The locks that need no GitHub call. Every mode checks them first."""
    env = os.environ.get
    require(env('APPLY_ENABLED') == 'true', 'APPLY_JOB_SWITCHED_OFF')
    require(env('GITHUB_REPOSITORY') == REPOSITORY and env('GITHUB_REPOSITORY_ID') == REPOSITORY_ID
            and env('GITHUB_REPOSITORY_OWNER_ID') == OWNER_ID, 'UNTRUSTED_REPOSITORY')
    require(env('GITHUB_EVENT_NAME') == 'workflow_dispatch' and env('GITHUB_REF') == 'refs/heads/'+BRANCH,
            'MANUAL_RUN_FROM_DEV_REQUIRED')
    require(re.fullmatch(r'[1-9][0-9]*', env('GITHUB_RUN_ID', '')) and env('GITHUB_RUN_ATTEMPT') == '1', 'NEW_RUN_REQUIRED')
    require(re.fullmatch(r'[0-9a-f]{40}', env('COMMIT', '')) and env('COMMIT') == env('GITHUB_SHA'), 'COMMIT_IS_NOT_THE_TIP_OF_DEV')
    for name, arn in ROLES.items(): require(env(name) == arn, name+'_NOT_CONFIGURED')
    require(isinstance(APPROVER_ID, int), 'APPROVER_NOT_SET')
    require(env('GITHUB_ACTOR_ID') != str(APPROVER_ID), 'APPROVER_STARTED_THE_RUN')


def gate():
    switches()
    github = GitHub(REPOSITORY)
    environment(github, PLAN_ENVIRONMENT, 'PLAN_ENVIRONMENT_MISSING')
    rules = [r for r in environment(github, APPLY_ENVIRONMENT, 'APPLY_ENVIRONMENT_MISSING').get('protection_rules', [])
             if r.get('type') == 'required_reviewers']
    require(len(rules) == 1 and rules[0].get('prevent_self_review') is True
            and [(r.get('type'), r.get('reviewer', {}).get('id')) for r in rules[0].get('reviewers', [])] == [('User', APPROVER_ID)],
            'APPLY_ENVIRONMENT_REVIEWER_WRONG')
    rules = github.get('rules/branches/'+BRANCH)
    reviews = [r.get('parameters') or {} for r in rules if r.get('type') == 'pull_request']
    # Dismissal: otherwise a commit pushed after the owner's review merges on the old approval.
    require({'non_fast_forward', 'deletion'} <= {r.get('type') for r in rules}
            and any(r.get('require_code_owner_review') is True and r.get('dismiss_stale_reviews_on_push') is True
                    and r.get('required_approving_review_count', 0) >= 1 for r in reviews), 'DEV_BRANCH_NOT_LOCKED')
    require(github.get('branches/'+BRANCH).get('commit', {}).get('sha') == os.environ['COMMIT'], 'COMMIT_IS_NOT_THE_TIP_OF_DEV')
    return github


def check():
    github = gate()
    age = now()-timestamp(os.environ.get('PREPARED_AT', ''))
    require(dt.timedelta(0) <= age <= PLAN_VALID, 'PLAN_EXPIRED')
    history = github.get('actions/runs/'+os.environ['GITHUB_RUN_ID']+'/approvals')
    require(any(r.get('state') == 'approved' and r.get('user', {}).get('id') == APPROVER_ID
                and any(e.get('name') == APPLY_ENVIRONMENT for e in r.get('environments', [])) for r in history),
            'APPROVAL_NOT_RECORDED')


# ---- AWS ----

def run_helper(mode, transcript, manifest, inspect, accepted=None):
    """`terraform init` with the handover's state settings, then the release helper."""
    # Only for a cancel: GitHub interrupts the run, signals again after 7.5 seconds and kills it 2.5 seconds
    # later. The log and the page still have to be written after this wait.
    helper.INTERRUPT_WAIT = 3.5
    os.environ.update(TF_IN_AUTOMATION='1', TF_INPUT='0', TF_CLI_ARGS_plan='-no-color', TF_CLI_ARGS_apply='-no-color')
    with private_output(transcript):
        aws = AWS(); aws.account()
        helper.terraform('init', '-input=false', '-no-color', '-lockfile=readonly', '-backend-config=bucket='+STATE_BUCKET,
            '-backend-config=key='+STATE_KEY, '-backend-config=region=eu-west-1', '-backend-config=encrypt=true',
            '-backend-config=use_lockfile=true')
        secret = aws.call('secretsmanager', 'get-secret-value', {'SecretId': '/hid/staging/cloudflare-origin'})
        os.environ['TF_VAR_cloudflare_origin_secret'] = secret['SecretString']
        try: helper.run(mode, VAR_FILE, manifest, accepted, inspect)
        finally: os.environ.pop('TF_VAR_cloudflare_origin_secret', None)


def note(transcript, inspect, error):
    """End the private log with what stopped the run: the helper and Terraform do not print it."""
    with open(transcript, 'a', encoding='utf-8') as log:
        for address, reason in inspect.refused: log.write('\nNot for this job: '+str(address)+': '+reason)
        log.write('\nStopped: '+type(error).__name__+': '+str(error)+'\n')


def private_name(name): return 's3://'+STATE_BUCKET+'/'+RUNS_PREFIX+os.environ['GITHUB_RUN_ID']+'/'+name


def save_private(path, name):
    """Encrypted, versioned, write-only for these roles. True if it was saved."""
    try:
        AWS().call('s3api', 'put-object', {'Bucket': STATE_BUCKET, 'Key': RUNS_PREFIX+os.environ['GITHUB_RUN_ID']+'/'+name,
            'ServerSideEncryption': 'AES256', 'IfNoneMatch': '*', 'ExpectedBucketOwner': ACCOUNT},
            mutation=True, extra=['--body', str(path)])
        return True
    except (Exception, KeyboardInterrupt): return False  # a late cancel must not hide the result


def lease_now():
    """Who holds the release lease. Read, not assumed: the helper keeps it after a failed renewal."""
    try:
        aws = AWS()
        item = aws.call('dynamodb', 'get-item', {**Lease(aws, 'reader')._args(), 'ConsistentRead': True}).get('Item', {})
    except (Exception, KeyboardInterrupt): return 'unknown'
    holder = item.get('holder', {}).get('S', '')
    return 'free' if not holder else 'terraform' if holder.startswith('terraform-') else 'release'


def prepare(folder):
    transcript, manifest, inspect, failure = folder/'plan.txt', folder/'review.json', Inspection(), None
    started = now()
    try: run_helper('plan', transcript, manifest, inspect)
    except (Exception, KeyboardInterrupt) as error: failure = public_code(error); note(transcript, inspect, error)
    saved, lease = transcript.is_file() and save_private(transcript, 'plan.txt'), lease_now()
    if not saved: failure = failure or 'PRIVATE_COPY_NOT_SAVED'
    if lease in ('terraform', 'unknown'): failure = failure or 'LEASE_NOT_RELEASED'
    commit = os.environ['COMMIT']
    lines = ['## Production infrastructure plan', '', 'Commit: https://github.com/'+REPOSITORY+'/commit/'+commit, '', *inspect.lines(), '',
             ('Full plan with values' if inspect.seen else 'Log')+' (private, owner only): '
             +('`'+private_name('plan.txt')+'`' if saved else 'could not be saved')]
    if failure:
        say(*lines, '', explain(failure), '', LEASES[lease])
        return 1
    if not inspect.allowed:
        say(*lines, '', 'Nothing to apply. No approval is needed.'
            +(' Only output values change, which changes nothing in AWS. The next apply records them.' if inspect.outputs else ''))
        output(outcome='empty')
        return 0
    reviewed = json.loads(manifest.read_text())
    say(*lines, '', 'Review SHA-256: `'+helper.file_sha(manifest)+'`', '', 'Release index version: `'+reviewed['index_version_id']+'`', '',
        'Approve before: '+(started+PLAN_VALID).strftime('%Y-%m-%d %H:%M UTC'), '',
        '**Before you press Approve:** read the full plan, and check what was merged to dev since the last apply. '
        'This page names the settings that change, not their values. After Approve, never cancel the run.')
    output(outcome='ready', review_sha256=helper.file_sha(manifest), prepared_at=started.isoformat(),
           task_counts=inspect.counts, manifest=base64.b64encode(manifest.read_bytes()).decode())
    return 0


def output(**values):
    with open(os.environ['GITHUB_OUTPUT'], 'a', encoding='utf-8') as target:
        for key, value in values.items(): target.write(key+'='+value+'\n')


def apply(folder):
    transcript, manifest, inspect, failure = folder/'apply.txt', folder/'review.json', Inspection(), None
    broken = helper.ROOT/'errored.tfstate'
    try:
        manifest.write_bytes(base64.b64decode(os.environ.get('MANIFEST', ''), validate=True))
        run_helper('apply', transcript, manifest, inspect, os.environ.get('REVIEW_SHA256', ''))
    except (Exception, KeyboardInterrupt) as error: failure = public_code(error); note(transcript, inspect, error)
    # The helper changes something only after the inspection passed and the plan matched the approved one.
    unchanged = not inspect.passed or failure == 'INFRASTRUCTURE_PLAN_CHANGED_REVIEW_REQUIRED'
    if failure == 'CANCELLED':
        # GitHub ends the job seconds after a cancel, and every AWS call takes some of them. So this comes first.
        say('## Cancelled', '', 'Nothing was changed.' if unchanged else '**Do not re-run this.** Part of the change may be live.', '',
            *([STATE_NOT_SAVED, ''] if broken.is_file() else []), 'The release lease may still be held. Check it: '+LEASE_STEPS, '',
            'The full report follows, if GitHub leaves enough time.')
    # The only record of what Terraform changed, so a second try if a cancel cuts the first one off.
    kept = broken.is_file() and any(save_private(broken, 'errored.tfstate') for _ in range(2))
    saved = transcript.is_file() and save_private(transcript, 'apply.txt')
    log = 'Full log (private, owner only): '+('`'+private_name('apply.txt')+'`' if saved else 'could not be saved')
    if failure is None:
        say('## Applied', '', str(len(inspect.allowed))+' approved changes were applied and the release index is up to date.', '', log)
        return 0
    lease = LEASES[lease_now()]
    if unchanged:
        moved = inspect.seen and inspect.counts != os.environ.get('TASK_COUNTS')
        lines = ['## Not applied: nothing was changed', '', explain(failure), *inspect.fewer_tasks(),
                 *(['', 'The number of tasks of a service changed between the plan and Approve. Autoscaling does that.'] if moved else []),
                 '', log, '', lease, '', 'Fix the cause, then start a new run.']
    else:
        lines = ['## The apply did NOT finish', '', explain(failure), '', log, '',
                 '- **Do not re-run this.** Part of the change may be live.', '- '+lease,
                 '- Follow "If a helper apply stops part-way" in infra/DEVOPS_HANDOVER.md, in CloudShell.']
    if broken.is_file():
        lines += ['- '+STATE_NOT_SAVED+' '
                  +('Its copy: `'+private_name('errored.tfstate')+'`' if kept else 'Its copy could NOT be saved and is lost with this machine.')]
    say(*lines)
    return 1


def main(mode):
    try:
        if mode in ('gate', 'check'):
            {'gate': gate, 'check': check}[mode]()
            say('All '+mode+' checks passed.')
            return 0
        switches()
        # GitHub's second signal: use the 2.5 seconds that are left to finish the page.
        signal.signal(signal.SIGTERM, lambda *_: None)
        with tempfile.TemporaryDirectory(dir=os.environ.get('RUNNER_TEMP')) as folder:
            return {'prepare': prepare, 'apply': apply}[mode](pathlib.Path(folder))
    except (Exception, KeyboardInterrupt) as error:
        say(explain(public_code(error)))
        return 1


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1]) if sys.argv[1:] in (['gate'], ['prepare'], ['check'], ['apply']) else 2)
