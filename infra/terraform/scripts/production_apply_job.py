"""The GitHub job that applies infra/terraform after the owner presses Approve.

.github/workflows/production-infrastructure.yml calls this in one run:
  gate     no AWS: every switch and GitHub setting is as required, else stop
  prepare  AWS plan role: plan with the release helper, publish a safe summary
  check    no AWS, after Approve: gate again, the recorded approval, the plan's age
  apply    AWS apply role: the helper re-plans, compares with the approved plan, applies

The repository is public, so its logs and summaries are too. Everything Terraform and
the helper print goes to a private file, stored only in the private state bucket. The
log gets fixed sentences, failure codes, counts, and the address and action of the
change types in CHANGES, whose resources are declared in this public repository.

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
import sys
import tempfile
import production_release_infrastructure as helper
from production_deployment_core import (ACCOUNT, AWS, OWNER_ID, GitHub, Lease, ReleaseError, now,
                                        require, timestamp)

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
CHANGES = {
    'aws_cloudwatch_log_metric_filter': {'create': None, 'update': None},
    'aws_cloudwatch_metric_alarm': {'create': None, 'update': None},
    'aws_ecs_service': {'update': {'task_definition', 'desired_count', 'health_check_grace_period_seconds',
        'deployment_minimum_healthy_percent', 'deployment_maximum_percent'}},
    'aws_ecs_task_definition': {'replace': None},
    'aws_lb_target_group': {'update': {'health_check', 'deregistration_delay'}},
    'aws_s3_bucket_cors_configuration': {'update': None},
    'terraform_data': {'create': None, 'update': None},
}
# A new task definition revision must keep who it runs as and how it is isolated.
TASK_IDENTITY = ('family', 'task_role_arn', 'execution_role_arn', 'network_mode', 'pid_mode', 'ipc_mode')
ADDRESS = re.compile(r'[A-Za-z0-9_.-]+(?:\[(?:[0-9]+|"[A-Za-z0-9_.:/-]+")\][A-Za-z0-9_.-]*)*')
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
    'CHANGES_NEED_CLOUDSHELL': 'The plan has changes this job may not make. Nothing was changed. The owner applies this commit from CloudShell.',
    'PLAN_INCOMPLETE': 'Terraform did not produce a complete plan.',
    'PRIVATE_COPY_NOT_SAVED': 'The private copy could not be saved, so nobody could review the plan.',
    'AWS_ConditionalCheckFailedException': 'The release lease is held: a release or another Terraform run is in progress, or one stopped part-way.',
    'LEASE_NOT_RELEASED': 'The plan is not offered for approval, because the release lease is not confirmed free.',
    'SERVICE_ROLLED_BACK': 'A service did not start on its new version, so AWS put the old one back. That change is NOT live.',
    'INFRASTRUCTURE_RUNTIME_NOT_SETTLED': 'The services did not settle within 15 minutes of the change.',
    'LIVE_INDEX_DIFFERS': 'The running services differ from the release index. See the handover.',
    'CANCELLED': 'The run was cancelled.',
}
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


def action(row):
    """The change's action if this job may make it, else None."""
    change = row['change']
    if row.get('previous_address') or row.get('deposed') or change.get('importing'): return None
    actions = change['actions']
    name = 'replace' if sorted(actions) == ['create', 'delete'] else actions[0] if len(actions) == 1 else None
    allowed = CHANGES.get(row.get('type'), {})
    if name not in allowed or not ADDRESS.fullmatch(row['address']): return None
    before, after = change.get('before') or {}, change.get('after') or {}
    unknown = change.get('after_unknown') or {}
    differs = {k for k in {*before, *after, *unknown} if has_unknown(unknown.get(k)) or before.get(k) != after.get(k)}
    if name == 'replace':
        # skip_destroy: the old revision stays in AWS, so this only adds a revision.
        if before.get('skip_destroy') is not True or after.get('skip_destroy') is not True: return None
        if differs & set(TASK_IDENTITY): return None
    if name == 'update':
        if differs & {'tags', 'tags_all'}: return None
        if allowed[name] is not None and not differs <= allowed[name]: return None
    return name


class Inspection:
    """Sees the plan inside the helper, before it writes a manifest or applies."""
    def __init__(self):
        self.allowed, self.refused, self.drift = [], 0, 0
        self.seen = self.passed = False  # a complete plan was seen; and every change in it is allowed

    def __call__(self, plan):
        require(not plan.get('errored') and plan.get('complete', True) and not plan.get('deferred_changes'), 'PLAN_INCOMPLETE')
        self.seen, self.drift = True, len(plan.get('resource_drift') or [])
        for row in plan.get('resource_changes', []):
            moved = row.get('previous_address') or row['change'].get('importing')
            if row.get('mode') != 'managed' or (row['change']['actions'] == ['no-op'] and not moved): continue
            name = action(row)
            if name: self.allowed.append((name, row['address']))
            else: self.refused += 1
        self.refused += len(plan.get('action_invocations') or [])
        require(not self.refused, 'CHANGES_NEED_CLOUDSHELL')
        self.passed = True

    def lines(self):
        if not self.seen: return ['No complete plan was made, so there are no changes to show.']
        listed = ['    '+name.ljust(8)+address for name, address in sorted(self.allowed, key=lambda row: row[1])]
        return ['Changes this job may make: '+str(len(self.allowed)), '', *listed, '',
                'Changes that need CloudShell: '+str(self.refused)+' (not listed here, because this page is public)', '',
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
    except (Exception, KeyboardInterrupt) as error: failure = public_code(error)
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
        say(*lines, '', 'Nothing to apply. No approval is needed.')
        output(outcome='empty')
        return 0
    reviewed = json.loads(manifest.read_text())
    say(*lines, '', 'Review SHA-256: `'+helper.file_sha(manifest)+'`', '', 'Release index version: `'+reviewed['index_version_id']+'`', '',
        'Approve before: '+(started+PLAN_VALID).strftime('%Y-%m-%d %H:%M UTC'), '',
        '**Before you press Approve:** read the full plan, and check what was merged to dev since the last apply. '
        'This page shows what changes, not the values. After Approve, never cancel the run.')
    output(outcome='ready', review_sha256=helper.file_sha(manifest), prepared_at=started.isoformat(),
           manifest=base64.b64encode(manifest.read_bytes()).decode())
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
    except (Exception, KeyboardInterrupt) as error: failure = public_code(error)
    saved = transcript.is_file() and save_private(transcript, 'apply.txt')
    log = 'Full log (private, owner only): '+('`'+private_name('apply.txt')+'`' if saved else 'could not be saved')
    if failure is None:
        say('## Applied', '', str(len(inspect.allowed))+' approved changes were applied and the release index is up to date.', '', log)
        return 0
    lease = LEASES[lease_now()]
    # The helper changes something only after the inspection passed and the plan matched the approved one.
    if not inspect.passed or failure == 'INFRASTRUCTURE_PLAN_CHANGED_REVIEW_REQUIRED':
        lines = ['## Not applied: nothing was changed', '', explain(failure), '', log, '', lease, '', 'Fix the cause, then start a new run.']
    else:
        lines = ['## The apply did NOT finish', '', explain(failure), '', log, '',
                 '- **Do not re-run this.** Part of the change may be live.', '- '+lease,
                 '- Follow "If a helper apply stops part-way" in infra/DEVOPS_HANDOVER.md, in CloudShell.']
    if broken.is_file():
        kept = save_private(broken, 'errored.tfstate')
        lines += ['- **Terraform could not save its state. Stop, and get help before anyone plans or applies.** '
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
        with tempfile.TemporaryDirectory(dir=os.environ.get('RUNNER_TEMP')) as folder:
            return {'prepare': prepare, 'apply': apply}[mode](pathlib.Path(folder))
    except (Exception, KeyboardInterrupt) as error:
        say(explain(public_code(error)))
        return 1


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1]) if sys.argv[1:] in (['gate'], ['prepare'], ['check'], ['apply']) else 2)
