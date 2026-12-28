# Health ID DevOps handover

Last updated: 22 October 2026. Runtime baseline was checked again on 22 October;
read back current cloud state before any release. Resource identifiers and secret
references below are configuration, not secret values. Do not put credentials,
patient data, Terraform state or deployment plans in Git.

## 1. Repositories and release branches

| Purpose | Repository | Branch |
| --- | --- | --- |
| Infrastructure source for handover | D-Eminence/hid-system | dev |
| Approved backend release source | D-Eminence/hid-system | staging-novu-ci-20261005 |
| Frontend release source | D-Eminence/health | main |

This guide and the selected infrastructure source belong on dev. Backend main is
not the approved production build source. Changing branches requires reviewing
application/database compatibility and updating workflow triggers and admissions.

Backend and frontend source live on their respective branches/repositories;
copying the infrastructure branch does not copy application changes between them.

## 2. Production URLs

| Application | URL |
| --- | --- |
| Public website | https://healthidentitydirectory.com |
| Patient sign-in | https://app.healthidentitydirectory.com/sign-in |
| Patient registration | https://app.healthidentitydirectory.com/enroll |
| Patient records | https://app.healthidentitydirectory.com/records |
| Administration | https://admin.healthidentitydirectory.com/admin/sign-in |
| Hospital/provider | https://ehr.healthidentitydirectory.com/provider |
| Laboratory | https://lab.healthidentitydirectory.com |
| Pharmacy | https://pharmacy.healthidentitydirectory.com |
| Health ID Migrate | https://migrate.healthidentitydirectory.com |
| Outreach | https://outreach.healthidentitydirectory.com |
| Backend API | https://api.healthidentitydirectory.com |

www redirects to the public website, preserving path and query.

## 3. Architecture and ownership

- AWS account: `659225405023`; region: `eu-west-1`.
- ECS Fargate cluster: `hid-production`. Twelve services are named
  `hid-production-<component>`: gateway, identity-api, ehr-api, lab-api,
  pharmacy-api, ocr-api, ocr-worker, outreach-api, notification-api,
  notification-worker, event-dispatcher and support-api.
- Cloudflare hosts eight frontend Workers: `hid-admin-production`,
  `hid-web-production`, `hid-ehr-production`, `hid-lab-production`,
  `hid-pharmacy-production`, `hid-ocr-production`,
  `hid-outreach-production` and `hid-public-production`.
- Cloudflare account: `20c809ffe35ccb2c240d19a664dff97a`.
- Frontend Workers proxy same-origin API requests to the AWS API ingress.
  TLS, origin authentication, WAF, CORS, cookies, CSRF and Turnstile form part
  of the request path; preserve their exact host/action configuration.
- RDS PostgreSQL stores application data; clinical files are in S3. The record
  assistant uses patient-authorized retrieval with pgvector, Titan embeddings
  through Bedrock, and Claude generation through the direct Anthropic API.
- CloudWatch, account audit configuration, alarms and backup resources are
  defined in Terraform. Operational alerts use
  `operations@healthidentitydirectory.com`.

### Retained staging names are production dependencies

The old staging stack was promoted, retaining the database, files, network,
load balancers, secrets, IAM, ECR and workload identity infrastructure. Some
physical names therefore still contain staging. Production images are stored
under ECR repositories such as `staging/hid/identity-api`; this does not make
their running tasks staging tasks.

The gateway uses the retained Cloud Map namespace `services.staging.hid`.
Production services maintain ten discovery registrations through ECS. Preserve
these registrations and workload issuer/subject configuration. Healthy ALB
targets alone do not prove gateway upstream discovery works.

The workload issuer (`hid-staging-workload-issuer`) reads its caller policy
when the Lambda loads and accepts one to eight callers. Six ECS task roles are
callers: identity-api, ehr-api, lab-api, pharmacy-api, ocr-api and
outreach-api. support-api is one more while `enable_support_bot` is on (it is
in production), for the support chat Health ID check below, and the document
scanner bridge is one more while document scanning is on: with both, there are
exactly eight, which fills the limit. The limit was six until these callers
were needed. A policy over the limit makes the issuer fail at load and stops
every service-to-service token, so the limit is always raised in its own
reviewed apply, and a new caller only arrives in a later one.
`tests/workload-issuer-cap.tftest.hcl` keeps the planned policy at eight or
fewer, and the issuer Lambda refuses to plan more. A ninth caller needs
another limit raise, applied on its own first.

The old `hid-staging` ECS cluster/services have been retired. There is currently
no separate disposable staging stack. Do not apply the historical staging
inputs against the retained production resources. Creating an independent
staging environment requires separate state, ownership and data isolation.

### Capacity

`production_capacity` in `environments/production.tfvars` holds the fewest and
most tasks of each service that needs more than the usual one to two (owner,
28 December 2026, for many sign-ups at once):

| Service | Fewest | Most |
| --- | --- | --- |
| identity-api, gateway | 2 | 6 |
| ehr-api | 2 | 4 |
| ocr-worker | 1 | 4 |
| every other service | 1 | 2 |

- **Change it there, not in the AWS console.** An apply puts back whatever
  this file says.
- **Never plan or apply a tree without `production_capacity`:** it takes this
  room away. That is `dev` until this change is merged there, so merge it
  straight after its apply. The CI production plan reads its settings from the
  `TFVARS` secret, so add both settings there too, or ignore its scaling lines.
- **Quiet size:** 15 tasks, 4.75 vCPU and 9.5 GiB, sidecars included (it was
  12 tasks, 3.75 vCPU and 7.5 GiB).
- **Database connections:** all services at their most may open 152. The plan
  refuses more than `production_connection_budget` (152), which itself may not
  pass the database's emergency budget of 180. The usual budget is 120, and
  the connections alarm still fires above 102: when it does, look at the
  database before raising anything.
- **A release or apply can double the connections.** Every service it changes
  starts its new tasks before the old ones stop, all services at the same
  time: up to 132 from the quiet size, and up to 304 with every service at its
  most, which is more than this database allows. Start one only when
  `DatabaseConnections` is below 90 and services are at their fewest tasks.
  The connections alarm may ring during one.
- **Never apply during a busy event.** An apply sets each service back to its
  fewest tasks before scaling raises it again.
- `hid-production-<service>-running-tasks` alarms when a service has fewer
  tasks than its fewest.
- identity-api and ehr-api run each background sweep in every task, so one bad
  round can count twice in `hid-staging-<sweep>-failing`.

## 4. Terraform setup and state

| Path | Purpose |
| --- | --- |
| `infra/bootstrap/` | State backend bootstrap |
| `infra/account/` | Account audit / CloudTrail configuration |
| `infra/github-builds/` | GitHub build identity and permissions |
| `infra/github-apply/` | The two AWS roles of the GitHub apply job (not applied yet) |
| `infra/terraform/` | Main application infrastructure root |
| `infra/terraform/environments/production.tfvars` | Current production inputs |
| `infra/terraform/modules/` | Infrastructure modules and runtime helpers |
| `infra/terraform/tests/` | Terraform and supporting tests |

Each Terraform root has its own state ownership. Do not initialize the account,
bootstrap or GitHub build roots with the application state key.

Use an authorized AWS role/profile, AWS CLI v2, Python 3, Node 22 and Terraform
with S3 native lockfile support (1.10 or newer). Keep the committed provider
lockfile, and never run `init` on this root without `-lockfile=readonly`:
without it, a state someone has tampered with can name its own provider, which
`plan` would then run with your credentials. The local operator profile was `hid-softbridge`; another engineer
should use their own authorized credentials.

From the repository root, in PowerShell:

```powershell
$env:AWS_PROFILE = "hid-softbridge" # substitute your authorized profile
aws sts get-caller-identity
Set-Location infra/terraform
terraform init -reconfigure -lockfile=readonly `
  -backend-config="bucket=health-identity-tfstate-a9a5ea0aaedf638c8a164acb43" `
  -backend-config="key=health-identity/production/terraform.tfstate" `
  -backend-config="region=eu-west-1" `
  -backend-config="encrypt=true" `
  -backend-config="use_lockfile=true"
terraform fmt -check -recursive
terraform validate
$env:RELEASE_BUCKET = "hid-staging-releases-659225405023-eu-west-1"
$env:RELEASE_KMS_KEY_ARN = "arn:aws:kms:eu-west-1:659225405023:key/2d4e52a0-14fb-4165-921a-f78b95f4b710"
$env:RELEASE_LEASE_TABLE = "hid-staging-deployment-leases"
$env:TF_VAR_cloudflare_origin_secret = (aws secretsmanager get-secret-value --secret-id /hid/staging/cloudflare-origin --region eu-west-1 --output json | ConvertFrom-Json).SecretString
python scripts/production_release_infrastructure.py plan --var-file environments/production.tfvars --manifest private-release-review.json
```

Confirm STS reports the expected account before initialization. The retained
application state lineage is `e7b001cb-6fa9-dad1-c2d0-858eb9aba0d3`. Stop if the
backend is empty, ownership differs, or a routine release proposes replacing
the database/network or replaying promotion. Do not migrate state to a fresh
key or restore an old state snapshot as a normal deployment step.

Current production inputs retain `promote_existing_staging=true`,
`activate_production_runtime=true` and `ecs_migration_phase="retired"`.
These are established ownership settings, not instructions to rerun cutover.

Review the generated plan and private review manifest. Apply only its accepted SHA256; the helper reacquires the lease, resolves current images and regenerates the saved plan before mutation:

```powershell
python scripts/production_release_infrastructure.py apply --var-file environments/production.tfvars --manifest private-release-review.json --accepted-review-sha256 "<reviewed manifest SHA256>"
```

Deployment plans and review manifests can contain sensitive operational data.
Store them privately and exclude them from Git. The reviewed production tfvars
are tracked configuration; secret values must remain outside those files.
Remove TF_VAR_cloudflare_origin_secret from the operator shell after use.

### GitHub apply job (off)

**Off, and nothing in AWS or GitHub settings exists for it yet.** Until every
step under "Owner: one-time setup" is done, all applies stay in CloudShell with
the helper above.

What it is for: someone else prepares a plan, the owner presses **Approve**, and
GitHub runs it. Nobody gets AWS keys.

1. `gate`: checks every switch and setting. It has no AWS access.
2. `prepare`: plans with the same helper, using a role that cannot change the
   stack, and shows a short list of the changes.
3. The run waits for Approve.
4. `apply`: checks the approval, plans again, stops if anything differs from the
   approved plan, and then applies.

| File | Purpose |
| --- | --- |
| `.github/workflows/terraform.yml` | Starts it, by hand only |
| `.github/workflows/production-infrastructure.yml` | The three jobs |
| `infra/terraform/scripts/production_apply_job.py` | Every check, and what may be shown |
| `infra/github-apply/` | The two AWS roles, with their own state |

#### What it may change

Routine changes only:

- **Task definitions:** a new revision whose image is the one in the release
  index, or whose environment variables, CPU or memory change. The page names the
  variables, never their values. Any other change is refused: the set of
  containers, command, entry point, user, secrets, mounts, volumes, roles, and
  anything on `workload-token-agent`. Also refused is a variable that the runtime
  itself obeys and that can make a container run other code or call another
  address: every name that starts with `NODE_`, `NGINX_`, `LD_`, `OPENSSL_`,
  `SSL_CERT_` or `AWS_` or ends with `_PROXY`, and `PATH`.
- **The two one-off tasks**, `database-migration` and `identity-promotion`: a new
  image from the release index, and nothing else.
- **Services:** a new revision of the service's own task definition, made in the
  same plan. Never another task definition, or a revision made earlier: the plan
  does not show what is in that one. Also the grace period, *higher* rollout
  limits, and *more* tasks. A plan that would leave a service with fewer tasks than it has now is refused:
  autoscaling may have added them, and Terraform would take them away. Wait until
  the count is back, or apply from CloudShell if the lower count is wanted. A
  higher count in `production.tfvars` normally needs CloudShell too, because it
  also changes the service's scaling target, which this job may not touch.
- **Alarms:** new ones that notify only a topic that existing alarms notify; on
  existing ones the threshold, periods, statistic, comparison, missing-data rule
  and description. Not what an alarm measures, whom it tells, or whether it is on.
- **Log metric filters:** new ones only.
- A new alarm or filter may not have the name of another one: AWS would replace
  that one, while the plan only says `create`. A new filter may not write to a
  metric that an alarm measures now.
- Only names that the apply role may write: alarms named `hid-...`, and filters
  on log groups under `/hid/`. The database's own log group is not one of them.
- Target group health checks and deregistration delay, document upload CORS, and
  Terraform's own guard records.

Everything else is refused when planning and stays in CloudShell: any deletion,
anything on IAM, KMS, the database, bucket policies, backups, networks, Lambda or
new services, a value that is "known after apply" where the approver should see
it, a provisioner or a new `external` data source (both run a program), and
anything the script does not recognise. One such change in the plan stops
the whole run; the end of the private `plan.txt` lists each one with the reason.
Widening the list needs a reviewed change to both `CHANGES` (and `WRITABLE`, for
names) in the script and
`change_writes` in `infra/github-apply/main.tf`, and then the owner's CloudShell
apply of that root.

The monitoring apply that is waiting now (it creates an IAM role, a secret and a
parameter) cannot use this job. It stays in CloudShell.

#### What the approval covers

- The commit must be the newest on `dev`, at the start and again after Approve.
- The review manifest's SHA-256, the release index version, the source files and
  `production.tfvars` must be the ones planned. The helper checks them.
- The second plan must have the same fingerprint as the first.
- Approve within 4 hours of the plan. A run cannot be re-run: start a new one.

This repository is public. The page shows the address, action and changed setting
names of the changes above, and only a count of everything else: naming a
refused change or a drifted resource could point at a weakness. The full plan and apply log, with values, are
in the private, encrypted, versioned state bucket, under
`health-identity/production/apply-runs/<run id>/`. The two roles can write there
but not read it.

#### Owner: one-time setup

Do these in order. Stop at the first one you cannot do.

1. **Make sure the `D-Eminence` GitHub account is used by you alone.** The rest
   is worth nothing otherwise. GitHub records which *account* pressed Approve,
   not which person, and this account owns the repository, so whoever can use it
   can also change the reviewer, unlock `dev` and edit the workflow.
   - Change the password. Turn on a passkey or two-factor sign-in that only you
     hold. Sign out all other sessions.
   - Delete its personal access tokens, SSH keys and app authorisations that you
     do not use yourself. Remove GitHub Apps installed on the repository that may
     change its settings and that you do not need.
   - Give each teammate and each agent its own account, added as a collaborator.
     Pull requests and runs must then come from those: you cannot approve your
     own.

   A separate reviewer account is **not** a substitute: anyone else who can use
   `D-Eminence` could remove that reviewer.
2. **Lock `dev`** with a repository *ruleset* (not a classic protection rule; the
   job cannot see those).
   - First merge the pull request that adds this job, still switched off. Then
     merge or close the other open pull requests to `dev`, or have them opened
     again from someone else's account. After the lock you cannot merge one that
     `D-Eminence` opened: it needs your review, and you cannot approve your own.
   - Require a pull request with 1 approval and code owner review, **dismiss stale
     approvals when new commits are pushed** (otherwise a commit added after your
     review merges on your old approval), block force pushes, and restrict
     deletions. Leave the bypass list **empty**, also for the owner. The job
     cannot read the bypass list, so check it yourself.
   - Do not require the `validate` check: it runs only for infrastructure changes.
   - Only `dev` needs this rule for the job. Do not copy it to the branch that
     backend releases run from: no open pull request that `D-Eminence` opened
     could then be merged there.
   - `dev` must also match what is live, including the monitoring apply and
     `production_capacity`, before the first run.
3. **Set the approver**, in a new pull request to `dev`:
   1. A teammate opens it **from their own account**. It sets `APPROVER_ID` in
      `production_apply_job.py` to your numeric GitHub user ID
      (`https://api.github.com/users/<login>`, field `id`) and puts the same
      number in `test_ships_switched_off` in `test_production_apply_job.py`. The
      checks fail until both agree.
   2. You check the number, and approve the pull request at its last commit. A
      later push needs a new approval. Do not push to it yourself.
   3. Merge it. If GitHub does not let you, the pull request is not approved as
      the lock asks: do not loosen the lock or add a bypass.
4. **Create two GitHub environments**, `production-infrastructure-plan` and
   `production-infrastructure-apply`. For both: deployment branch `dev` only, and
   "Allow administrators to bypass" off. For `-apply` also: you as the only
   required reviewer, and "Prevent self-review" on.
5. **Clear out old runs on `dev`.** A re-run uses the workflow of its *old*
   commit, and AWS cannot tell it from a new run, so code pushed to `dev` before
   the lock could still ask for the plan role. Read what is on `dev` now, then
   list its runs:

   ```bash
   gh api --paginate 'repos/D-Eminence/hid-system/actions/runs?branch=dev&per_page=100' \
     --jq '.workflow_runs[] | [.id, .created_at, .event, .path] | @tsv'
   ```

   Delete every run started before the lock, whatever its name
   (`gh api -X DELETE repos/D-Eminence/hid-system/actions/runs/<id>`), or wait
   until it is over 30 days old, when GitHub no longer re-runs it. Do not create
   the roles while one is left.
6. **Create the AWS roles from CloudShell**, once, from the merged commit:

   ```bash
   cd infra/github-apply
   terraform init -reconfigure -lockfile=readonly \
     -backend-config="bucket=health-identity-tfstate-a9a5ea0aaedf638c8a164acb43" \
     -backend-config="key=health-identity/github-apply/terraform.tfstate" \
     -backend-config="region=eu-west-1" -backend-config="encrypt=true" -backend-config="use_lockfile=true"
   terraform plan -out=roles.tfplan
   terraform apply roles.tfplan
   rm roles.tfplan
   ```

   Expect **9 to add, 0 to change, 0 to destroy**: two roles, and seven policies
   and attachments on them. The plan also lists the outputs `open_until` and
   `role_arns`. Stop on anything else. Both roles are created
   **closed**: AWS refuses them until you open them ("Opening the roles for one
   apply" below).
7. **Add three repository variables.** The names are
   `PRODUCTION_INFRASTRUCTURE_PLAN_ROLE_ARN` and
   `PRODUCTION_INFRASTRUCTURE_APPLY_ROLE_ARN` (from `terraform output
   role_arns`), and last `PRODUCTION_INFRASTRUCTURE_APPLY_ENABLED` = `true`.
8. **Test it.** Open the roles, and close them after the tests. First, a run
   with nothing to change: expect "Nothing to apply".
   Do this straight after a CloudShell apply of the same `dev` commit, with no
   backend release in between; otherwise the plan is not empty and the run may
   rightly say `CHANGES_NEED_CLOUDSHELL`. Then one harmless alarm change.

#### Opening the roles for one apply, and closing them

The roles stay closed between applies. The owner opens them for a few hours
before a run, and closes them after it. In CloudShell, on the newest commit of
`dev`:

```bash
cd infra/github-apply
terraform init -reconfigure -lockfile=readonly \
  -backend-config="bucket=health-identity-tfstate-a9a5ea0aaedf638c8a164acb43" \
  -backend-config="key=health-identity/github-apply/terraform.tfstate" \
  -backend-config="region=eu-west-1" -backend-config="encrypt=true" -backend-config="use_lockfile=true"
terraform plan -var open_until=$(date -u -d '+6 hours' +%Y-%m-%dT%H:%M:%SZ) -out=roles.tfplan
terraform apply roles.tfplan
rm roles.tfplan
```

Expect **0 to add, 2 to change, 0 to destroy**: the date in the trust policy of
the two roles. Under "Changes to Outputs" the plan also shows the same date as
`open_until`. Stop on anything else. Terraform refuses a date
more than 7 days ahead. The roles must still be open when the owner presses
Approve, because the apply signs in to AWS after that.

To close them, run the same block with this plan line instead, without
`open_until`:

```bash
terraform plan -out=roles.tfplan
```

Expect 0 to add, 2 to change, 0 to destroy and the `open_until` output again. Then `terraform output
open_until` shows `2000-01-01T00:00:00Z`, and AWS refuses new sessions. One
already started lasts at most 2 hours. If you forget, AWS closes them at
`open_until` by itself.

#### Using it

First open the roles (above). The coordinator then starts the run with their own
account. `terraform.yml` is not on the default branch, so GitHub shows no "Run workflow" button; the API works:

```bash
gh api repos/D-Eminence/hid-system/actions/workflows/terraform.yml/dispatches \
  -f ref=dev -f "inputs[commit]=$(git ls-remote https://github.com/D-Eminence/hid-system refs/heads/dev | cut -f1)"
```

The owner then opens the run, reads the list, checks what was merged to `dev`
since the last apply, and reads the full plan in CloudShell with the command
below. Then Review deployments, Approve. To say no, press Reject. **Never cancel
a run after Approve**: the change can be half done. Terraform gets 3.5 seconds to
save its state and free its lock, because GitHub ends the job soon after; if that
is not enough, the lock is left behind. The page then first says what to do, and
the private copies and the full report follow only if there is time. The job's time limit (110 minutes) does
the same.

```bash
aws s3 cp s3://health-identity-tfstate-a9a5ea0aaedf638c8a164acb43/health-identity/production/apply-runs/<run id>/plan.txt -
```

#### Switching it off

- Fast: delete the variable `PRODUCTION_INFRASTRUCTURE_APPLY_ENABLED`. New runs
  then stop; also reject any run already waiting for Approve. This is a switch,
  not a lock: a collaborator may be able to set it.
- In AWS: close the roles, as above. New sessions are refused at once.
- To cut off a running session as well: in the IAM console, open the role,
  "Revoke sessions". That can leave an apply half done.

#### If it fails

- **The step that signs in to AWS failed** (`configure-aws-credentials`): nothing
  was changed, and there is no report. Normally the roles are closed: open them
  (above) and start a new run.
- **It stopped before the apply, or says "Not applied: nothing was changed"**:
  the page gives the reason and who holds the release lease now. Fix it and
  start a new run. `AWS_ConditionalCheckFailedException` means the lease was
  taken: wait for the release that has it. If the page says a Terraform run
  still holds it, do steps 2 and 3 of the next section first. For
  `TERRAFORM_FAILED` and `UNEXPECTED_FAILURE`, read `plan.txt` or `apply.txt`; the
  last line names the error. If the page says the number of tasks of a service
  changed, autoscaling acted after the plan: a new run shows what is true now.
  A cancelled plan can leave
  Terraform's state lock behind: see step 4 of the next section.
- **"The apply did NOT finish"**: do not re-run. Part of it may be live, and the
  lease may still be held, which stops backend releases. Follow the next section
  in CloudShell; `apply.txt` in the private folder says how far it got.
- **`SERVICE_ROLLED_BACK`**: a service did not start on its new version and AWS
  put the old one back, so patients still have the old one. Read that service's
  log group for the cause before anyone applies it again. Terraform still wants
  the new version, so this job answers `CHANGES_NEED_CLOUDSHELL` to every plan
  until `dev` changes that service's task definition: with a fix, or by taking
  the change out. Either one makes a new revision, which the plan shows. The page
  then says `an older revision runs now, so what the newer one changed comes back
  too, unless this plan removes it`: check that this is what you want. Do it
  before the next backend release of that service. After that release the running
  revision is the newest, and the page can no longer tell. A fix somewhere else,
  such as the target group's health check, makes no new revision, so it needs
  CloudShell.
- **It names `errored.tfstate`**: Terraform changed AWS but could not save its
  record. Nobody should plan or apply until that copy has been looked at.

#### Limits

- **Terraform runs code while planning, before Approve.** The pull request review
  is what protects against bad code on `dev`; the list on the page would not show
  it.
- **The script knows only what the plan shows.** It does not see alarms or filters
  made by hand, so it cannot tell that a new one has the same name. A service's
  new revision has no number yet, so the script checks what the configuration
  refers to, not the result. The review of `dev` covers both, and the helper
  compares the running revisions after the apply.
- **Treat both roles as powerful.** They can read the state, and the apply role
  can change what production runs. That is why `open_until` exists: keep it short.
- **The apply role may hand ECS every role that this stack's task definitions
  already use, the database migration's included.** Registering a task definition
  needs that. So treat the apply role as able to reach what those roles can; the
  script's checks and the review of `dev` set the limit.
- **Keep the list of people with write access short.** They can start and cancel
  runs, and a planning run holds the release lease for some minutes.

The owner has the full list and should read it before step 1.

#### Not proven yet

No AWS call or GitHub run has tested these. A failure in the first four refuses
access or stops the plan; the fifth would show up as a stopped apply.

- AWS accepts `job_workflow_ref` for a workflow called from the same repository,
  and `aws:CurrentTime` in this trust policy.
- `ReadOnlyAccess` covers everything Terraform reads here.
- GitHub returns the environment, ruleset and approval records to the job's own
  token.
- The coordinator's token may start workflows.
- The apply role's write actions are all that Terraform needs for the listed
  changes. Test with one alarm first, then one service.
- GitHub's signals when a run is cancelled. The timing was tested with stand-ins.

### If a helper apply stops part-way

If `apply` fails once Terraform has started changing resources (for example
`TERRAFORM_FAILED`), the helper rolls nothing back and keeps the release lease
on purpose. Until the lease is released, the next helper `plan` or `apply` and
every backend release stop when they try to take it
(`AWS_ConditionalCheckFailedException`). Running the apply again does not help:
the lease is still held, and the reviewed plan no longer matches what is left
(`INFRASTRUCTURE_PLAN_CHANGED_REVIEW_REQUIRED`). Recover in the same PowerShell
session, from `infra/terraform`.

After a **GitHub run** there is no such session. Open CloudShell and make one:
check out the run's commit, type `pwsh` (CloudShell has PowerShell), and run the
section 4 setup block above, without its `AWS_PROFILE` line and without the last
line, the plan: the lease is not free yet. The commands below then work as
written; use `python3` if `python` is not found.

1. Make safe what the stopped apply left half done. For the ECR clean-up, first
   do "If the apply stops part-way" under item 2 of "AWS cost" below.
2. Make sure nothing is still running: no `terraform` or `python` process of
   the helper on your machine (`Get-Process terraform, python -ErrorAction
   SilentlyContinue`; Terraform can go on after the helper's window was closed), no
   other operator running the helper, and no unfinished
   "Terraform checks and apply" run on GitHub. Wait three
   minutes after the helper stopped: the release below refuses a lease that is
   still being renewed.
3. Read the lease. Release it only if the Terraform helper holds it
   (`terraform-` and 32 hex characters). The condition removes exactly that
   holder and generation, and only once its renewal has run out:

   ```powershell
   '{"environment":{"S":"hid-production"}}' | Set-Content -Encoding ascii lease-key.json
   $lease = (aws dynamodb get-item --table-name hid-staging-deployment-leases --key file://lease-key.json --consistent-read --region eu-west-1 --output json | ConvertFrom-Json).Item
   'holder {0}, generation {1}, status {2}, renewed until {3}' -f $lease.holder.S, $lease.generation.N, $lease.status.S, $(if ($lease.expires_at) { [datetimeoffset]::FromUnixTimeSeconds([long]$lease.expires_at.N).ToString('u') })
   if (-not $lease.holder) { 'Not held: nothing to release' } elseif ($lease.holder.S -notmatch '^terraform-[0-9a-f]{32}$') { 'STOP (held by a release or the bootstrap, not the Terraform helper)' } else {
     @{ ':h' = @{ S = $lease.holder.S }; ':g' = @{ N = $lease.generation.N }; ':now' = @{ N = [string][datetimeoffset]::UtcNow.ToUnixTimeSeconds() }; ':ready' = @{ S = 'ready' } } | ConvertTo-Json -Depth 3 -Compress | Set-Content -Encoding ascii lease-values.json
     '{"#s":"status"}' | Set-Content -Encoding ascii lease-names.json
     aws dynamodb update-item --table-name hid-staging-deployment-leases --key file://lease-key.json --update-expression 'REMOVE holder, expires_at SET #s = :ready' --condition-expression 'holder = :h AND generation = :g AND expires_at < :now' --expression-attribute-names file://lease-names.json --expression-attribute-values file://lease-values.json --return-values ALL_NEW --region eu-west-1 --output json
   }
   Remove-Item lease-key.json, lease-values.json, lease-names.json -ErrorAction SilentlyContinue
   ```

   Expect the returned item to show `status` `ready`, the same `generation` and
   no `holder`: the same release the helper makes itself after a successful
   apply. `ConditionalCheckFailedException` means the holder is still renewing
   the lease or another run has taken it: go back to step 2, and never remove a
   holder whose renewal has not run out. On `STOP`, do not touch the lease: a
   backend release holds it and its own recovery applies.
4. Plan again with the helper above and review the new plan. It shows only what
   the stopped apply did not finish; what it finished shows no change. If the
   plan says `Error acquiring the state lock`, the stopped run left Terraform's
   state lock behind: after step 2, run `terraform force-unlock <lock ID from
   the message>` and plan again. If the helper stops with `LIVE_INDEX_DIFFERS`,
   the stopped apply changed a running service: report it, and do not edit the
   release index by hand. After `SERVICE_ROLLED_BACK`, find out first why the
   service would not start (its log group, `/hid/staging/<service>`): the same
   change would only roll back again. That service is back on its recorded
   revision, so leave it out of the `--expect-drift` list in step 5. Otherwise apply the new review manifest's SHA256 as
   usual.
5. `LIVE_INDEX_DIFFERS` after a stopped apply has one reviewed recovery, the
   helper's `reconcile` mode. It is the apply's own last step run on its own:
   it changes no infrastructure, needs neither Terraform nor the origin secret,
   and records only rows the stopped apply moved forward. It refuses unless the
   lease is free, every service has settled, no application image changed,
   each differing service is a newer revision of the same task definition
   family, and the differing set is exactly the `--expect-drift` list. The
   migration task definition is checked against the index; only if the stopped
   apply replaced it, add `--expect-drift migration` and name the new revision
   with `--migration-task-definition <ARN>` (from `terraform output -raw
   migration_task_definition_arn`). Run it in the same shell as the stopped
   apply (for the production CloudShell, from `infra/terraform`), with the
   three `RELEASE_` variables still set:

   ```bash
   python3 scripts/production_release_infrastructure.py reconcile --expect-drift ocr-worker
   ```

   The first run is a dry run: it prints `"status": "dry-run"`, the exact
   `before` and `after` rows and a `drift_sha256`, and writes nothing. Review
   those rows (task definition and configuration hash only; the image must be
   unchanged), then run the same command with
   `--accepted-drift-sha256 <drift_sha256>`. It writes the index only if
   nothing moved since the dry run, with the index's ETag, reads it back and
   releases the lease. If the write or the read-back fails, or the lease is
   lost just before the write, it keeps the lease: recover as in step 3. Then
   plan again: the plan should pass the index check and show no change from
   the stopped apply. The owner approves each use. Still never edit
   `production/current.json` by hand.

### Emergency contacts

The owner approved production delivery on 24 October 2026 for every patient
(`emergency_contact_pilot_account_ids = []`), and asked for it without waiting
for an infrastructure apply. The backend (hid-system `staging-novu-ci-20261005`
#109, #112 and #113) therefore switched delivery on through the code defaults:
both services treat an absent `EMERGENCY_CONTACT_DELIVERY_ENABLED` as on, and
Identity dispatches alerts every 60 s by default. Production's task definitions
did not set these keys, so delivery is on without any apply.

This Terraform always writes the flag explicitly, because only `"false"` turns
a service off:

| Switch | Renders on notification-api | Renders on identity-api |
| --- | --- | --- |
| both on (`production.tfvars` today) | `EMERGENCY_CONTACT_DELIVERY_ENABLED=true` | `EMERGENCY_CONTACT_DELIVERY_ENABLED=true`, `EMERGENCY_CONTACT_CHANNELS` (`email` on `email-brevo`), `PATIENT_LIFECYCLE_SWEEP_SECONDS` |
| identity off | `true` | `EMERGENCY_CONTACT_DELIVERY_ENABLED=false` |
| both off | `EMERGENCY_CONTACT_DELIVERY_ENABLED=false` | `EMERGENCY_CONTACT_DELIVERY_ENABLED=false` |

- The next routine apply from dev adds the "on" keys above to both services'
  task definitions. It changes no behaviour: they match the code defaults. The
  plan replaces `aws_ecs_task_definition.production["<service>"]` and the
  retained `aws_ecs_task_definition.workload["<service>"]` and updates
  `aws_ecs_service.production["<service>"]` in place for identity-api and
  notification-api, with no image change. The `emergency_contacts` output
  shows the switch state.
- After an apply, list the keys by name only:

  ```powershell
  foreach ($service in "notification-api", "identity-api") {
    $td = aws ecs describe-services --cluster hid-production --services "hid-production-$service" --region eu-west-1 --query "services[0].taskDefinition" --output text
    aws ecs describe-task-definition --task-definition $td --region eu-west-1 --output text `
      --query "taskDefinition.containerDefinitions[?name=='$service'] | [0].environment[?starts_with(name, 'EMERGENCY_CONTACT_') || name == 'PATIENT_LIFECYCLE_SWEEP_SECONDS'].name"
  }
  ```

  Unauthenticated, `GET https://app.healthidentitydirectory.com/api/v1/identity/me/emergency-contacts/availability`
  must return 401, not a 5xx; a patient session receives
  `{"delivery":true,"channels":["email"]}`.
- Off switch: identity first, then notification, each as its own reviewed
  commit to `environments/production.tfvars` on dev. Commit
  `emergency_contact_delivery_enabled = false`, plan and apply from that commit
  (only identity-api changes, to `EMERGENCY_CONTACT_DELIVERY_ENABLED=false`),
  and push it to dev before the apply or straight after it. Then do the same
  with `emergency_contact_notification_enabled = false`. Never apply the off
  switch from a local edit, a copy of the file or an older commit: dev would
  still say on, and the next routine apply from dev would switch delivery back
  on. Terraform refuses identity delivery while notification-api's is off.
  Without an apply, the backend's own off switch is a release that flips
  Identity's default back.
- While identity delivery is off, emergency access still records an alert for
  each verified contact. Each expires unsent 24 h after the access began;
  switching delivery back on within that window sends the pending alerts late.
- Stored contacts are encrypted with `NIN_ENCRYPTION_KEY_B64` under
  `NIN_KEY_VERSION` (`aws-v1`) and matched with `OTP_HMAC_KEY_B64`. Changing
  `NIN_KEY_VERSION` or the NIN encryption key makes every stored contact
  unreadable; rotating `OTP_HMAC_KEY_B64` breaks contact matching and pending
  verification codes. Do not rotate them without a re-encryption plan.

### Web push (B6)

Patient phone and computer notifications ship with the backend
(hid-system `staging-novu-ci-20261005` `ef81b4f`) but stay off until this
Terraform switch is applied: both services treat absent `WEB_PUSH_` keys as off,
and with `web_push_enabled = false` (the default) the plan changes no task
definition. These steps are the owner's runbook from contract B6 section 13,
which is in neither repository.

0. Generate the VAPID key pair once, on the owner's own computer (Node 22,
   PowerShell or bash; nothing is downloaded):

   ```sh
   node -e "const c=require('node:crypto');const j=c.generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey.export({format:'jwk'});console.log('PUBLIC  (production.tfvars web_push_vapid_public_key): '+Buffer.concat([Buffer.from([4]),Buffer.from(j.x,'base64url'),Buffer.from(j.y,'base64url')]).toString('base64url'));console.log('PRIVATE (Secrets Manager webPushVapidPrivateKey only): '+j.d)"
   ```

   It prints an 87-character PUBLIC key and a 43-character PRIVATE key. The
   PRIVATE value goes only into Secrets Manager (step 1), never into Git,
   tfvars, a ticket, chat or a CLI argument. Close the terminal after copying.
1. Store the private key first. Secrets Manager, account `659225405023`,
   `eu-west-1`: `/hid/staging/notification-provider` (production's
   notification-api secret; the staging name is retained), add the key
   `webPushVapidPrivateKey` with the 43-character PRIVATE key from step 0 and
   change nothing else. Never put the private key in Git, tfvars, a ticket,
   chat or a CLI argument. Identity never receives it.
2. Only then, in a reviewed commit on dev, replace the commented web push block
   in `environments/production.tfvars` with:

   ```hcl
   web_push_enabled          = true
   web_push_vapid_public_key = "<the 87-character PUBLIC key>"
   web_push_subject          = "mailto:support@healthidentitydirectory.com"
   ```

   Terraform refuses `web_push_enabled = true` without a public key.
3. From that commit, plan and apply exactly as above: `python
   scripts/production_release_infrastructure.py plan --var-file
   environments/production.tfvars --manifest private-release-review.json`,
   review, then `apply ... --accepted-review-sha256 "<sha256>"`. The plan should
   only replace the task definitions of identity-api and notification-api
   (`WEB_PUSH_VAPID_PUBLIC_KEY` and `WEB_PUSH_SUBJECT` on both, the secret
   `WEB_PUSH_VAPID_PRIVATE_KEY` from `webPushVapidPrivateKey` on
   notification-api only) and update their services in place, with no image
   change.
4. Check it is on, names only:

   ```powershell
   foreach ($service in "notification-api", "identity-api") {
     $td = aws ecs describe-services --cluster hid-production --services "hid-production-$service" --region eu-west-1 --query "services[0].taskDefinition" --output text
     aws ecs describe-task-definition --task-definition $td --region eu-west-1 --output text `
       --query "taskDefinition.containerDefinitions[?name=='$service'] | [0].[environment[?starts_with(name, 'WEB_PUSH_')].name, secrets[?starts_with(name, 'WEB_PUSH_')].name]"
   }
   ```

   Expect notification-api `WEB_PUSH_VAPID_PUBLIC_KEY`, `WEB_PUSH_SUBJECT` and
   the secret `WEB_PUSH_VAPID_PRIVATE_KEY`; identity-api the two environment
   names. CloudWatch `/hid/staging/notification-api` and
   `/hid/staging/identity-api` each log `Web push is on (keyId=...)` with the
   same key id. A patient sees "Notifications on this device" in Settings; with
   it on, a test clinician's access request reaches the phone as "Health ID /
   You have a new notification." within about 1-3 minutes.
- Off switch: commit `web_push_enabled = false` on dev, plan and apply as
  above. Identity's web push routes answer 404 (the website hides the section)
  and nothing is sent; subscriptions are erased as their sign-ins end. Remove
  `webPushVapidPrivateKey` from the secret only after that apply, never while
  `web_push_enabled = true`.
- Rotation makes every browser subscription useless until the patient next
  visits Settings; do it only if the private key is exposed (steps 0 to 3
  again with a new pair).

### Staff features

Four staff features are built into the live images (hid-system
staging-novu-ci-20261005; backend Release I at e822557e and the gateway at
d669dc7e at the time of writing; the release helper resolves the live images
from the release index) and are off unless their setting is written. Their
migrations are on live (0124 and 0125, then Release A 0128-0137 and Release B
0140).
`environments/production.tfvars` turns them on; no other environment does.
Off writes nothing into the container, so turning one off again is the same as
never having turned it on.

| Terraform input | Container setting | Services | What staff get |
| --- | --- | --- | --- |
| `staff_facility_selection_mode = "keep"` (off, keep or ask) | `STAFF_FACILITY_SELECTION_MODE` | identity-api | A staff member with more than one facility keeps the one they chose after a reload, a new tab or a refresh, instead of being moved back to their primary facility (0129). `ask` also asks at sign-in; not used yet. |
| `own_work_patient_card_enabled = true` | `OWN_WORK_PATIENT_CARD_ENABLED` | lab-api, pharmacy-api | The patient's name, sex, date of birth and Health ID ending on this facility's own lab requests and prescriptions, each shown in the patient's access history (0124, 0133 D4). |
| `prescription_dispensing_details_enabled = true` | `PRESCRIPTION_DISPENSING_DETAILS_ENABLED` | ehr-api, pharmacy-api | Prescribers can add strength, form, duration, quantity to dispense and priority to a new prescription; the pharmacy sees them on its own work (0125). |
| `staff_open_patient_enabled = true` | `STAFF_OPEN_PATIENT_ENABLED` | identity-api | SX-8: the patient a staff sign-in has open is kept across a reload, for at most 8 hours, at one facility, granting nothing (0140, on live since Release B). With it on, identity-api refuses to start while `auth.session_open_patient` or its grants are missing. |
| none (follows `ocr_ai_us_processing_approved` and the AI settings) | `OCR_AI_MODE` | ocr-api | ocr-api gets the same reading mode as ocr-worker (`claude` in production, from the shared `local.ocr_ai_mode`), so it can tell an AI reading that failed and may be reused. It never calls Claude and gets no key, egress or permission. |

Plan and apply exactly as in section 4 (`production_release_infrastructure.py
plan`, review, then `apply --accepted-review-sha256`), together with the
department go-live below: one plan covers both. See "Department go-live" for
the expected plan. With the mode or
SX-8 on, identity-api refuses to start if `auth.session_facility_selection`,
`auth.session_open_patient` or their grants are missing; ECS then rolls the service back by itself (circuit
breaker), so read `/hid/staging/identity-api` and follow "If a helper apply
stops part-way". Off switch: as for the department go-live below (commit the
default, `"off"` or `false`, with the pinned test, then plan and apply).

### Department go-live

The owner's go-live decision of 2 December 2026 puts Appointments, Billing and
the Emergency department board on in production, with Q-APPT-1 to Q-APPT-7
and Q-ED-1 to Q-ED-7 confirmed as A; the clinical go-live checklists follow
after go-live. The same decision is the standing rule: what is built and safe
is switched on in production once built. The migrations are on live (0155 and
0156 in Release H; 0157-0164 in Release I). Each switch is a Terraform input,
off by default; off writes nothing into the container (the service then
answers as before go-live), on writes exactly `"true"`.
`environments/production.tfvars` turns them on; no other environment does.

| Terraform input | Container setting | Services | What changes |
| --- | --- | --- | --- |
| `appointments_enabled = true` | `APPOINTMENTS_ENABLED` | identity-api, ehr-api (together) | Appointment booking, clinics, check-in and the call list; reminders by inbox, push and email (0155, 0156). SMS reminders stay off (Q-APPT-3 A): before the apply, read the platform control `appointment_sms_reminders_enabled` in the admin console and turn it off if it is on, because the `email-brevo` profile cannot send SMS. A booking grants no chart access. |
| `commercial_billing_enabled = true` | `COMMERCIAL_BILLING_ENABLED` | ehr-api, pharmacy-api (together) | Patient billing: payment settings, price lists, bills, payments, receipts and end of day, and pharmacy stock billing (pharmacy-api derives stock billing from it) (0157-0162). A real facility bills only once it has saved payment settings and a price list; emergency and unknown patients are always served. The sealed QA and demo facilities were already on. |
| `ed_board_enabled = true` | `ED_BOARD_ENABLED` | ehr-api | The emergency department board, attendances, five-level triage and disposition (0163, 0164; triage scale since 0135), for every facility at once. |

Held, with no Terraform variable on purpose, so no tfvars line can turn them
on (tests check that no container gets them):

| Service setting | Services | Gate |
| --- | --- | --- |
| `PRESCRIPTION_REFILLS_ENABLED` | ehr-api, pharmacy-api | Q158: the clinical lead's countersign of the ORD-12 sign-off, a refills screen in the staff sites, and written acceptance of the work-list cost. Once a refill is recorded pharmacy-api cannot go back below the refills-aware image. |
| `COMMERCIAL_PAY_BEFORE_ENABLED` | ehr-api | BILL-3: the clinical lead's signature (payment could hold back medicines or lab work). |
| `COMMERCIAL_ONLINE_PAYMENT_ENABLED` | ehr-api | Not built: no Paystack secret reader (links answer 404 even when on). Then BILL-14 legal, DPO and owner approval and each facility's Paystack account. |
| `OFFLINE_ESCROW_ENABLED`, `OFFLINE_ESCROW_KEYS` | ehr-api | Q280 B: DPO and legal approval of the offline drafts and a pilot facility named by the owner. No escrow key secret exists, and ehr-api refuses to start with the switch on and no valid keys. |

Built Terraform switches still off, awaiting the owner's decision:
`enable_backup_plan` (AWS Backup vault and plan: a cost and retention
decision) and `enable_cost_governance` (AWS budgets: check the account's
existing budgets first; needs `cost_notification_email`).

#### Expected plan

Before planning, confirm the workload issuer's caller limit raise (six to
eight, hid-system #171, on `dev` since 4 November) is already applied: it is
applied on its own (section 3 and "Support chat Health ID check"). If this
plan shows `module.application.aws_lambda_function.workload_issuer[0]` with a
new code hash, #171 is not applied: stop, do not apply this plan, and apply
#171 on its own first.

Plan and apply as in section 4. With this branch's changes (staff features,
ocr-api reading mode and department go-live), the plan replaces two task
definitions per service for five services (the `hid-staging-<service>` and
`hid-production-<service>` families, both built from the same container
environment) and updates those five services in place, with no image change:

| Service | New environment names |
| --- | --- |
| identity-api | `STAFF_FACILITY_SELECTION_MODE`, `STAFF_OPEN_PATIENT_ENABLED`, `APPOINTMENTS_ENABLED` |
| ehr-api | `PRESCRIPTION_DISPENSING_DETAILS_ENABLED`, `APPOINTMENTS_ENABLED`, `COMMERCIAL_BILLING_ENABLED`, `ED_BOARD_ENABLED` |
| lab-api | `OWN_WORK_PATIENT_CARD_ENABLED` |
| pharmacy-api | `OWN_WORK_PATIENT_CARD_ENABLED`, `PRESCRIPTION_DISPENSING_DETAILS_ENABLED`, `COMMERCIAL_BILLING_ENABLED` |
| ocr-api | `OCR_AI_MODE` |

Nothing else comes from this branch: no database, network, IAM, secret or
image change. Other changes in the same plan come from dev commits not yet
applied (for example the target-group health-check interval, the OCR source
deletion permission and alarm, and the error alerts); review them as part of
the same plan rather than rejecting the plan for them.

The support chat Health ID check (hid-system #210, on `dev` since 11
November) has no apply record, and production has `enable_support_bot =
true`. If it is not applied yet, this plan also shows exactly what step 2 of
that section's apply order lists: the issuer Lambda's caller policy with
support-api added, a `request-workload-tokens` policy on the support-api task
role, new revisions of both support-api task definitions (sidecar, volume and
three `IDENTITY_*` keys), and `IDENTITY_SUPPORT_CALLER_SUBJECT` as one more
name on identity-api's task definitions. Review those against that section;
with #171 confirmed applied they may go in this apply (the running images
ignore the new keys), and the support-api backend release (its step 3) follows
afterwards as that section says. Any other support-api, issuer or IAM change
is not expected: stop and report it. Before planning, an
optional drift check reads the live environment names of the five services
(names only):

```powershell
foreach ($s in 'identity-api','ehr-api','lab-api','pharmacy-api','ocr-api') {
  $td = aws ecs describe-services --cluster hid-production --services "hid-production-$s" --region eu-west-1 --query "services[0].taskDefinition" --output text
  "$s $td"
  aws ecs describe-task-definition --task-definition $td --region eu-west-1 --output text --query "taskDefinition.containerDefinitions[?name=='$s'].environment[].name"
}
```

#### Post-apply check

The helper stops with `SERVICE_ROLLED_BACK` if the ECS circuit breaker put an old
revision back. Still check each of identity-api, ehr-api, lab-api, pharmacy-api
and ocr-api after the apply:

1. The rollout finished on the new revision: `rolloutState` is `COMPLETED`
   and the running task definition is the revision the apply registered.

   ```powershell
   foreach ($s in 'identity-api','ehr-api','lab-api','pharmacy-api','ocr-api') {
     aws ecs describe-services --cluster hid-production --services "hid-production-$s" --region eu-west-1 --output text `
       --query "services[0].[serviceName, taskDefinition, deployments[?status=='PRIMARY'] | [0].rolloutState, runningCount, desiredCount]"
   }
   ```

   `FAILED`, or a task definition older than the apply's, means ECS rolled
   back: read the service's log group (`/hid/staging/<service>`), follow "If
   a helper apply stops part-way" and report it.
2. The running revision carries the new environment names (names only), with
   the drift-check loop above: each service lists the names in the expected
   plan table.
3. Live probes, signed in as a staff member at a real facility (not a sealed
   QA or demo facility, where billing was already on). Send each route its
   required query, or validation answers `400` before the switch is checked
   and the probe proves nothing:
   - the appointment day list `GET /api/v1/ehr/appointments?day=<today,
     YYYY-MM-DD>` on the EHR API, and the identity call list
     `GET /api/v1/identity/appointment-call-list?day=<today, YYYY-MM-DD>`,
     no longer answer `503 APPOINTMENTS_NOT_AVAILABLE` (both check the switch
     before purpose of use or the member's role). A `400` saying `day must be
     a date` means the query was missing or wrong, not that the switch is on;
   - the billing settings route `GET /api/v1/commercial/payment-settings`,
     signed in as a member who holds `billing.bill.read` at that facility,
     no longer answers `404 BILLING_NOT_AVAILABLE`. ehr-api checks the
     billing role before the switch, so `403 BILLING_NOT_ALLOWED` proves
     nothing about the switch: repeat the probe as a member with the role;
   - the ED board `GET /api/v1/ehr/ed-board` no longer answers
     `503 ED_BOARD_NOT_AVAILABLE`;
   - `GET /api/v1/auth/session` for a staff sign-in carries
     `facilitySelection`.

   The staff websites detect each of these at run time, so no website
   release is needed.

#### Turning a switch off

There is no runtime kill switch for these: off is a Terraform change.

1. On dev, commit `false` for the input in `environments/production.tfvars`
   and, in the same commit, change its entry in `PRODUCTION` in
   `tests/test_production_staff_features.py` and the matching assertions in
   `tests/staff-features.tftest.hcl` (the tests pin the production values, so
   CI fails until they agree).
2. Plan and apply as in section 4; the plan replaces only the task
   definitions that lose the setting (both families, `hid-staging-<service>`
   and `hid-production-<service>`, of each such service).
3. Check as above; the probe now answers the "not available" code.

Later backend releases keep whatever Terraform last registered, because a
release copies the live task definition and changes only the image. Turning
billing off after real bills exist keeps the data; the routes answer
`404 BILLING_NOT_AVAILABLE`, and the 0162 hooks keep acting at facilities
that have payment settings.

### Support chat Health ID check

The public support chat (`POST /api/v1/support/chat`, support-api, Lex) must
never pass a Health ID to Lex. The website removes the shapes it can recognise
(health PR #61); support-api also checks every message against the Health IDs
actually issued, through identity-api's internal service route
`POST /api/v1/identity/service/support/health-id-matches`, and replaces each
match with a fixed placeholder before calling Lex. The answer never shows
whether a match was found. If identity-api, the token or the check is
unavailable or slow, support-api answers `503 SUPPORT_BOT_UNAVAILABLE` (the
same as a Lex failure) and sends nothing to Lex. No candidate, message text or
match is logged anywhere; identity-api logs counts only.

Terraform wires it only while `enable_support_bot = true`; with the bot off the
plan changes nothing. With the bot on:

- support-api becomes a workload caller, subject `hid:staging:support-api` in
  production (the retained issuer namespace), for audience `hid-identity-api`
  only. Its task role may call only the issuer's `POST /token`.
- Both support-api task definitions get the `workload-token-agent` sidecar and
  the `workload-tokens` volume, exactly as outreach-api's do. support-api
  starts only after the sidecar is healthy and reads the token read-only.
- support-api gets `IDENTITY_API_URL`
  (`https://identity.internal.staging.healthidentitydirectory.com`),
  `IDENTITY_SERVICE_IDENTITY_MODE` (`jwt`) and
  `IDENTITY_SUPPORT_WORKLOAD_TOKEN_FILE`
  (`/var/run/hid/workload-tokens/identity.jwt`). No secret is added.
- identity-api gets `IDENTITY_SUPPORT_CALLER_SUBJECT`
  (`hid:staging:support-api`), the one caller its support route accepts.
- No security group rule is added: support-api already reaches the internal
  load balancer on 443 (as every internal caller does) and AWS endpoints on
  443, and it has no database access.

Apply order (each a separate reviewed plan and apply, as in section 4):

1. The issuer limit raise (six to eight) on its own, first: hid-system #171,
   on `dev`. Confirm it is applied before planning this change.
2. This change. The plan should show the issuer Lambda's caller policy (one
   more caller), a `request-workload-tokens` role policy on the support-api
   task role, and new task definition revisions for support-api (sidecar,
   volume, three environment keys) and identity-api (one environment key), with
   the services updated in place and no image change. The running images
   ignore the new keys: identity-api drops environment keys it does not know,
   and the current support-api reads none of them.
3. The backend release: identity-api with the migration that adds the match
   function (the next free number; 0102 is already used on the staging
   branch) first, then support-api with the check. A support-api with the
   check that starts without the token or the URL answers every message with
   503 and never sends text to Lex. That code (identity-api's route,
   migration 0109 numbered at merge, and support-api's check) is hid-system
   #213; until it is released this wiring changes nothing a user sees.
4. Only then merge health #61 (the support assistant's own guard, on every
   staff product site).

Check after step 2, names only:

```powershell
$td = aws ecs describe-services --cluster hid-production --services hid-production-support-api --region eu-west-1 --query "services[0].taskDefinition" --output text
aws ecs describe-task-definition --task-definition $td --region eu-west-1 --output text `
  --query "taskDefinition.containerDefinitions[].[name, join(',', environment[?starts_with(name, 'IDENTITY_') || name == 'WORKLOAD_SUBJECT'].name)]"
```

Expect `support-api` with `IDENTITY_API_URL`, `IDENTITY_SERVICE_IDENTITY_MODE`
and `IDENTITY_SUPPORT_WORKLOAD_TOKEN_FILE`, and `workload-token-agent` with
`WORKLOAD_SUBJECT`. CloudWatch `/hid/staging/support-api` (stream prefix
`workload-token-agent`) must not show `Workload token renewal unavailable`
after start-up. Off switch for the check alone: none in Terraform; roll
support-api back to the image before the check (section 8). Switching the bot
off (`enable_support_bot = false`) removes the bot, the caller and this wiring
together.

### Document upload (CORS)

Pages upload documents straight to the documents bucket
(`module.data.aws_s3_bucket.documents`, the retained `hid-staging-documents-*`
bucket) with the presigned PUT link from ehr-api. The browser asks S3 first,
so without a CORS rule every upload fails with "The document could not be
uploaded. Please try again." Terraform adds one rule
(`module.data.aws_s3_bucket_cors_configuration.documents[0]`):

- Origins: only the upload hosts the owner approved on 31 October 2026, from
  `production_hosts`: `web` (app.), `ehr`, `lab`, `pharmacy` and `ocr`
  (migrate.). Admin, outreach and the public site get none.
- PUT only, with only the headers ehr-api's `createUpload` asks for. Downloads
  open the signed link as a page and need no rule.

Before applying, read the live rule (read-only). A Terraform-managed rule
replaces any rule set by hand:

```powershell
aws s3api get-bucket-cors --bucket <documents bucket name> --region eu-west-1
```

`NoSuchCORSConfiguration` means there is none. Then plan and apply as in
section 4. The CORS rule itself is one resource to add, with no change to the
bucket. If the plan also shows other changes, they are dev commits not yet
applied (for example new task definition revisions with the same images,
which restart those services). Review them as part of the same plan, and do
not start a backend release between plan and apply, or the helper refuses.
To check afterwards, upload a fictional document at Demo Hospital
(Consultation, Documents, Upload document).

### Monitoring cost

The owner approved turning off CloudWatch Container Insights "enhanced" on the
`hid-production` cluster (about USD 104 a month; AWS budget USD 400 a month).
`ecs_container_insights` (`enhanced`, `enabled` or `disabled`) is `disabled` in
production.tfvars. Its default is `enhanced`, so the Insights level changes
only in an environment that sets it.

The 12 `hid-production-<service>-running-tasks` alarms used Container Insights'
`RunningTaskCount`, which stops when Insights is off; with missing data
treated as breaching they would all fire. The running-task alarms now read the
free `AWS/ECS` `LiveTaskCount` metric in every environment, not only
production, with the same names, thresholds (each service's task count),
Minimum over 1 minute, 3 of 3 periods, missing data breaching, and the same SNS
topic for alarm and OK. A plan with the retired staging inputs would therefore
re-point its `hid-staging-*-running-tasks` alarms too, while its Insights stays
`enhanced`; the metric works either way. `LiveTaskCount` also counts tasks
still starting or draining (30 s, 60 s for event-dispatcher), so an alarm can
fire up to about a minute later than before. Autoscaling and the other alarms
do not use Insights, and there are no dashboards.

Before applying (read-only), dry-run the new alarms on the last 3 hours of
`LiveTaskCount`, just before the apply and outside a deployment. The script
reads the 12 live alarms, whose names, services and thresholds this change
keeps, and prints one line per service:

```powershell
$n = [datetime]::UtcNow; $end = [datetimeoffset]::new($n.Year, $n.Month, $n.Day, $n.Hour, $n.Minute, 0, [timespan]::Zero).AddMinutes(-5); $start = $end.AddHours(-3)
$alarms = @((aws cloudwatch describe-alarms --alarm-name-prefix hid-production- --region eu-west-1 --output json | ConvertFrom-Json).MetricAlarms | Where-Object { $_.AlarmName -like '*-running-tasks' })
"$($alarms.Count) alarms (expect 12)"
foreach ($a in $alarms) {
  $svc = ($a.Dimensions | Where-Object { $_.Name -eq 'ServiceName' }).Value
  $rows = @(aws cloudwatch get-metric-statistics --namespace AWS/ECS --metric-name LiveTaskCount --dimensions "Name=ClusterName,Value=hid-production" "Name=ServiceName,Value=$svc" --statistics Minimum --period 60 --start-time ($start.UtcDateTime.ToString('s') + 'Z') --end-time ($end.UtcDateTime.ToString('s') + 'Z') --region eu-west-1 --query "Datapoints[].[Timestamp,Minimum]" --output text | Where-Object { $_ })
  $p = @($rows | ForEach-Object { $f = $_ -split "`t"; [pscustomobject]@{ T = [datetimeoffset]::Parse($f[0], [cultureinfo]::InvariantCulture); V = [double]$f[1] } } | Sort-Object T)
  $t = @($start.AddMinutes(-1)) + @($p | ForEach-Object T) + @($end)
  $gap = 0; for ($i = 1; $i -lt $t.Count; $i++) { $gap = [math]::Max($gap, ($t[$i] - $t[$i - 1]).TotalMinutes) }
  $low = if ($p.Count) { ($p | Measure-Object -Property V -Minimum).Minimum } else { 'none' }
  $verdict = if ($p.Count -eq 0 -or $gap -ge 4 -or $low -lt $a.Threshold) { 'STOP' } elseif ($gap -gt 1) { 'note' } else { 'ok' }
  '{0} {1}: {2} points, longest gap {3} min, lowest {4}, threshold {5}' -f $verdict, $svc, $p.Count, $gap, $low, $a.Threshold
}
```

Expected: `12 alarms (expect 12)`, then 12 lines starting `ok`, each with 180
points (one a minute), longest gap 1 min and lowest at or above the threshold.
Do not apply if there are fewer than 12 alarms or any line starts `STOP`: no
data, a gap of 4 min or more (3 missing minutes in a row, which fires the
alarm), or a minute below the threshold (look at that service first). A `note`
line (a gap of 2 or 3 min) would not have fired; record it and go on.

Expected plan from this change, all updated in place, nothing added, replaced
or destroyed: `module.application.aws_ecs_cluster.production[0]`
(containerInsights `enhanced` to `disabled`) and the 12
`module.operations.aws_cloudwatch_metric_alarm.runtime_tasks[...]` (namespace
and metric name only), plus a `container_insights` field in the
`ecs_migration_configuration` output. That is 13 resources changed in place,
0 added, 0 destroyed (`Plan: 0 to add, 13 to change, 0 to destroy` when no
other dev change is pending). The retired legacy cluster has count 0 in
production, so it is not in the plan. Plan and apply with the section 4 helper,
which reads the committed production.tfvars; other changes in the plan come
from other dev commits not yet applied.

After applying, within a few minutes all 12 alarms should be `OK` on
`AWS/ECS`/`LiveTaskCount`, and the cluster setting `disabled`:

```powershell
aws cloudwatch describe-alarms --alarm-name-prefix hid-production- --region eu-west-1 --query "MetricAlarms[?ends_with(AlarmName,'-running-tasks')].[AlarmName,StateValue,Namespace,MetricName]" --output table
aws ecs describe-clusters --clusters hid-production --include SETTINGS --region eu-west-1 --query "clusters[0].settings"
```

Stopping one service's task to see the alarm is optional: only in a
non-business window and only if the owner agrees (ECS usually replaces it
within the 3 minutes, so no alarm is not a failure). Otherwise rely on the
plan and the alarm states.

Rollback: set `ecs_container_insights = "enhanced"` and apply; Insights
restarts from then (cost returns, no data for the gap). The alarms work either
way. To re-point them to `ECS/ContainerInsights` `RunningTaskCount`, revert the
metric in `modules/operations/runtime.tf` in a second apply, once that metric
appears again, or they breach while it is missing.

Found while checking, already broken before this change and not fixed by it:
the alerts topic policy and its KMS key policy (`modules/operations/main.tf`)
let CloudWatch publish only for alarms named `hid-staging-*` (`name_prefix`),
but these 12 alarms are named `hid-production-*`. Their state changes, before
and after this change, probably never reached the alert email. This change
keeps the alarm states working; it does not fix the emails. Check first:
"Failed to execute action" entries in this history confirm it.

```powershell
aws cloudwatch describe-alarm-history --alarm-name hid-production-gateway-running-tasks --history-item-type Action --region eu-west-1
```

The fix is item 4 of "AWS cost" below, a separate commit on this branch.

### AWS cost

Further cost items the owner approved on 1 November 2026, each a reviewed
setting in this Terraform. Plan and apply them with the section 4 helper,
together with the Monitoring cost change above. The helper reads the committed
`production.tfvars`.

#### Expected plan for this branch

| Change | Resources | Action |
| --- | --- | --- |
| Monitoring cost (above) | `module.application.aws_ecs_cluster.production[0]` and 12 `module.operations.aws_cloudwatch_metric_alarm.runtime_tasks[...]` | 13 updated in place |
| 1. Bedrock endpoint in one zone | `module.ai[0].aws_vpc_endpoint.bedrock_runtime` | 1 updated in place |
| 2. ECR clean-up | 12 `module.application.aws_ecr_lifecycle_policy.workload["<service>"]` | 12 replaced (the provider cannot edit a lifecycle policy; see item 2) |
| 3. Worker scaling on dead metrics | `module.application.aws_appautoscaling_policy.ocr_backlog["ocr-worker"]` and `module.application.aws_appautoscaling_policy.outbox_backlog["event-dispatcher"]` | 2 destroyed |
| 4. Alerts from the production alarms | `module.operations.aws_kms_key.alerts` and `module.operations.aws_sns_topic_policy.alerts` | 2 updated in place (policy only) |

Total: `Plan: 12 to add, 16 to change, 14 to destroy` when no other dev change
is pending: the 12 added are the 12 replaced lifecycle policies, which with the
2 scaling policies make the 14 destroyed. The 12 replaced lifecycle policies
are the one exception to "every change in place": the AWS provider cannot
update a lifecycle policy in place (item 2), no image is touched, and the owner
accepts this before the apply. Nothing else is replaced or destroyed: no
service, task definition, database, bucket, key, topic or endpoint. Other
changes in the plan come from dev commits not yet applied; review them as part
of the same plan.

#### 1. Bedrock endpoint in one zone

The record assistant (the EHR patient-record chat) reaches Bedrock for Titan
embeddings through the interface endpoint
`module.ai[0].aws_vpc_endpoint.bedrock_runtime` (tag
`hid-staging-bedrock-runtime`). It had a network interface in both application
subnets, and each costs USD 0.011 an hour (about USD 8 a month).
`production.tfvars` now sets `bedrock_endpoint_az_count = 1`: the endpoint
keeps only the first application subnet (`hid-staging-application-0`,
eu-west-1a), where production's other interface endpoints (ECR, logs, Secrets
Manager, EventBridge, SQS, Textract) already are. The variable defaults to
null (every application subnet) and no other environment's inputs set it, so
staging (including the retired staging inputs, which share production's economy
profile) and development do not change. The endpoint policy (EHR task role
only, approved models only), its security group and private DNS do not change.

- Plan: `module.ai[0].aws_vpc_endpoint.bedrock_runtime` updated in place;
  `subnet_ids` loses the eu-west-1b subnet and `network_interface_ids` shows
  "known after apply". Nothing is replaced.
- Effect: AWS removes the eu-west-1b network interface and the endpoint's DNS
  name then answers with the eu-west-1a address only. EHR tasks in eu-west-1b
  reach it across zones (a millisecond or two; cross-zone data is USD 0.01 per
  GB each way, negligible for chat text). A chat request on a connection to the
  removed interface can fail once while it goes, so apply outside clinic
  hours. If eu-west-1a is down, the chat cannot reach Bedrock until it returns,
  as production's images, logs and secrets already depend on that zone.
- Before applying (read-only), record the endpoint as it is (two subnets, two
  interfaces, `available`):

  ```powershell
  aws ec2 describe-vpc-endpoints --filters Name=tag:Name,Values=hid-staging-bedrock-runtime --region eu-west-1 --query "VpcEndpoints[].[VpcEndpointId,State,SubnetIds,NetworkInterfaceIds]"
  ```

- After applying: the same command shows one subnet, one interface and
  `available` (AWS takes a minute or two). Then ask the record assistant about a
  fictional patient at Demo Hospital; it answers as before.
- Rollback: delete the `bedrock_endpoint_az_count` line from `production.tfvars`
  in a reviewed commit on dev and apply; the endpoint gets its eu-west-1b
  interface back in place within a few minutes.

#### 2. ECR clean-up

Each of the 12 repositories `staging/hid/<service>` has three lifecycle rules.
Rule 1 keeps every image with a `retain-` tag. Before every production
deployment the release helper tags the image the service runs and the image
that replaces it `retain-<digest hex>` (and the token agent image, and the
migration image before a migration), never removes those tags, and refuses to
deploy unless rule 1 keeps every `retain-` image. That is `protect_image` in
`scripts/production_deployment.py` on the release branch
`staging-novu-ci-20261005`; the bootstrap inventory did the same with `retain`
in `scripts/production_release_inventory.py` here. So the image each service
runs, the previous release and every earlier production release are never
expired. Rule 1 does not change. The second check below confirms the tags
before the apply.

| Rule | Before | Production from this change |
| --- | --- | --- |
| 1 | keep every `retain-` image | unchanged |
| 2 | untagged images 7 days after push | untagged images 14 days after push (`ecr_untagged_image_expiry_days = 14`) |
| 3 | any other image beyond the newest 25, at any age | any other image older than 90 days (`ecr_tagged_image_expiry_days = 90`) |

- The owner asked to keep the newest 10 releases per repository and expire
  only images older than 90 days beyond those. ECR never expires an image that
  an image index still references, and decides each image by the first rule
  its tags match, one count type per rule, so "beyond the newest 10 and older
  than 90 days" cannot be one rule. What this change does instead, in the words
  the owner is asked to accept before the apply: **every deployed release is
  kept, and every other image is kept for 90 days after push.** Every release
  stays by its `retain-` tag (all of them, not only the newest 10; trimming
  releases would need a release helper change), and rule 3 uses the age, so no
  image younger than 90 days expires. The one difference from the request: a
  build that never ran in production can expire once older than 90 days even
  if its repository has fewer than 10 newer builds. The dry run below marks
  those `note`; they are in the backup and can be rebuilt (rollback below).
- Cost: ECR storage is USD 0.10 per GB a month. Busy repositories can now keep
  more than 25 images (every build of the last 90 days); the gain is that no
  image a rollback might want is lost. The dry run totals what would go now.
- Other environments keep today's rules (the two inputs default to 7 and
  null). Terraform refuses age-based expiry where rule 1 is absent.
- Plan: the 12 `module.application.aws_ecr_lifecycle_policy.workload["<service>"]`
  "must be replaced". The AWS provider (6.66.0) cannot edit a lifecycle policy:
  for each repository it deletes the policy and puts the new one straight after,
  seconds apart. No image is touched by this. While a repository has no policy
  nothing expires, and a deployment would stop at its check of rule 1; none
  can start, because the section 4 helper holds the release lease during the
  apply. If the apply stops between a delete and a put, running it again does
  not work: follow "If the apply stops part-way" below.

Before applying, back up, check and dry-run from `infra/terraform`, in the same
PowerShell session as section 4 (it needs `$env:RELEASE_KMS_KEY_ARN`). All
three steps are read-only for ECR. First, the inventory of every repository's
images, and today's rules, to the private release bucket:

```powershell
$date = [datetime]::UtcNow.ToString('yyyy-MM-dd'); $dir = "ecr-inventory-$date"
New-Item -ItemType Directory -Force $dir | Out-Null
$repos = @((aws ecr describe-repositories --region eu-west-1 --output json | ConvertFrom-Json).repositories.repositoryName | Where-Object { $_ -like 'staging/hid/*' } | Sort-Object)
"$($repos.Count) repositories (expect 12)"
foreach ($r in $repos) {
  $n = $r -replace '/', '-'
  aws ecr describe-images --repository-name $r --region eu-west-1 --output json | Set-Content -Encoding ascii "$dir/ecr-$n-$date.json"
  aws ecr get-lifecycle-policy --repository-name $r --region eu-west-1 --query lifecyclePolicyText --output text | Set-Content -Encoding ascii "$dir/lifecycle-$n-$date.json"
}
aws s3 cp $dir "s3://hid-staging-releases-659225405023-eu-west-1/ecr-inventory/$date/" --recursive --sse aws:kms --sse-kms-key-id $env:RELEASE_KMS_KEY_ARN --region eu-west-1
aws s3 ls "s3://hid-staging-releases-659225405023-eu-west-1/ecr-inventory/$date/" --region eu-west-1
```

Expect 24 files (an `ecr-staging-hid-<service>-<date>.json` inventory and a
`lifecycle-...` rules file per repository). The inventory records every digest,
tag, push date and size. Keep the local folder until the clean-up has run.

Second, every image production runs or can roll back to must carry a
`retain-` tag: the images of the 12 running task definitions (with the token
agent), the latest migration task definition, the images in `production.tfvars`,
the release index (`production/current.json`) and every backend release receipt
in the release bucket (`production/releases/<release>/complete.json`, both its
`before` and its `after`; a rollback re-deploys a release's `after`). The tags
come from the inventory saved in the first step:

```powershell
$used = @{}
foreach ($s in (aws ecs list-services --cluster hid-production --region eu-west-1 --output json | ConvertFrom-Json).serviceArns) {
  $td = aws ecs describe-services --cluster hid-production --services $s --region eu-west-1 --query "services[0].taskDefinition" --output text
  (aws ecs describe-task-definition --task-definition $td --region eu-west-1 --output json | ConvertFrom-Json).taskDefinition.containerDefinitions.image | ForEach-Object { $used[$_] = $td }
}
$mig = aws ecs list-task-definitions --family-prefix hid-staging-database-migration --status ACTIVE --sort DESC --region eu-west-1 --query "taskDefinitionArns[0]" --output text
(aws ecs describe-task-definition --task-definition $mig --region eu-west-1 --output json | ConvertFrom-Json).taskDefinition.containerDefinitions.image | ForEach-Object { $used[$_] = $mig }
[regex]::Matches((Get-Content environments/production.tfvars -Raw), '(?m)^\s*("[a-z-]+"|migration_image_uri|production_workload_token_agent_image_uri)\s*=\s*"([^"]+@sha256:[a-f0-9]{64})"') | ForEach-Object { if (-not $used.ContainsKey($_.Groups[2].Value)) { $used[$_.Groups[2].Value] = 'production.tfvars' } }
$bucket = 'hid-staging-releases-659225405023-eu-west-1'
$add = { param($uri, $from) if ($uri -and -not $used.ContainsKey($uri)) { $used[$uri] = $from } }
$index = aws s3 cp "s3://$bucket/production/current.json" - --region eu-west-1 | Out-String | ConvertFrom-Json
if (-not $index.backend) { 'STOP (could not read production/current.json)' }
foreach ($row in @($index.backend.PSObject.Properties.Value)) { & $add $row.image_uri 'production/current.json' }
& $add $index.migration_image_uri 'production/current.json'
$receipts = @((aws s3api list-objects-v2 --bucket $bucket --prefix production/releases/ --region eu-west-1 --query "Contents[?ends_with(Key, '/complete.json')].Key" --output json | ConvertFrom-Json) | Where-Object { $_ })
$backend = 0
foreach ($k in $receipts) {
  $receipt = aws s3 cp "s3://$bucket/$k" - --region eu-west-1 | Out-String | ConvertFrom-Json
  if (-not $receipt) { "STOP (could not read $k)"; continue }
  if ($receipt.kind -ne 'backend') { continue }
  $backend++
  foreach ($side in 'after', 'before') { foreach ($row in @($receipt.$side.PSObject.Properties.Value)) { & $add $row.image_uri $k } }
}
"$backend backend release receipts read of $($receipts.Count) listed; $($used.Count) images in use or kept for rollback"
$tagsOf = @{}
foreach ($r in $repos) { foreach ($d in @((Get-Content "$dir/ecr-$($r -replace '/', '-')-$date.json" -Raw | ConvertFrom-Json).imageDetails)) { $tagsOf["$r@$($d.imageDigest)"] = @($d.imageTags) } }
foreach ($i in $used.Keys) {
  $repo, $digest = ($i -replace '^[^/]+/', '') -split '@'
  $verdict = if (-not $digest) { 'STOP (not pinned to a digest)' } elseif (-not $tagsOf.ContainsKey("$repo@$digest")) { 'STOP (not in the inventory)' } elseif (@($tagsOf["$repo@$digest"] | Where-Object { $_ -like 'retain-*' }).Count) { 'ok' } else { 'STOP (no retain- tag)' }
  "$verdict $i ($($used[$i]))"
}
```

Expect at least one backend release receipt, no `could not read` line and every
line `ok`. A `could not read` line is a receipt whose read failed (for example a
throttled S3 or KMS call), so its images were not checked: run the block again,
and if the same receipt still cannot be read, treat it as a `STOP`. On a
`STOP`, do not apply this item: drop the two `ecr_` lines from the commit (the
other items can go ahead) and report it. An image a service runs now gets its
tag at that service's next release through the helper. An earlier release's
image without the tag (for example one deployed before the helper tagged
images) is for the owner to decide: keep it as a rollback target by tagging it
`retain-<digest hex>` as the helper does, or accept that this release can no
longer be rolled back to once its image is 90 days old (it stays in the backup
and can be rebuilt). An image `not in the inventory` is already gone from ECR:
that release cannot be rolled back to today whatever this change does, and the
owner may accept that and go ahead.

Third, a dry run: ECR's lifecycle preview applies the new rules to today's
images without expiring anything or changing the live rules:

```powershell
@'
{"rules": [
  {"rulePriority": 1, "description": "Protect named live and rollback digests from lower priority cleanup",
   "selection": {"tagStatus": "tagged", "tagPrefixList": ["retain-"], "countType": "imageCountMoreThan", "countNumber": 1000000},
   "action": {"type": "expire"}},
  {"rulePriority": 2, "description": "Expire untagged build residue",
   "selection": {"tagStatus": "untagged", "countType": "sinceImagePushed", "countUnit": "days", "countNumber": 14},
   "action": {"type": "expire"}},
  {"rulePriority": 3, "description": "Expire images older than 90 days that carry no retain- tag",
   "selection": {"tagStatus": "any", "countType": "sinceImagePushed", "countUnit": "days", "countNumber": 90},
   "action": {"type": "expire"}}
]}
'@ | Set-Content -Encoding ascii ecr-new-rules.json
$inUse = @($used.Keys | ForEach-Object { ($_ -split '@')[1] }); $bytes = 0
foreach ($r in $repos) {
  $images = @((Get-Content "$dir/ecr-$($r -replace '/', '-')-$date.json" -Raw | ConvertFrom-Json).imageDetails)
  $newest = @($images | Sort-Object { [datetimeoffset]$_.imagePushedAt } -Descending | Select-Object -First 10 | ForEach-Object imageDigest)
  aws ecr start-lifecycle-policy-preview --repository-name $r --lifecycle-policy-text file://ecr-new-rules.json --region eu-west-1 | Out-Null
  do { Start-Sleep -Seconds 5; $p = aws ecr get-lifecycle-policy-preview --repository-name $r --region eu-west-1 --output json | ConvertFrom-Json } while ($p.status -eq 'IN_PROGRESS')
  foreach ($x in @($p.previewResults)) {
    $size = ($images | Where-Object imageDigest -eq $x.imageDigest | Select-Object -First 1).imageSizeInBytes; $bytes += $size
    $verdict = if ($inUse -contains $x.imageDigest -or @($x.imageTags | Where-Object { $_ -like 'retain-*' }).Count) { 'STOP' } elseif ($newest -contains $x.imageDigest) { 'note' } else { 'expire' }
    '{0} {1} {2} {3} pushed {4}, rule {5}, {6:N0} MB' -f $verdict, $r, $x.imageDigest.Substring(7, 12), (@($x.imageTags) -join ','), $x.imagePushedAt, $x.appliedRulePriority, ($size / 1MB)
  }
  '{0}: preview {1}, {2} of {3} images would expire' -f $r, $p.status, @($p.previewResults).Count, $images.Count
}
'At most {0:N1} GB, about USD {1:N2} a month' -f ($bytes / 1GB), ($bytes / 1GB * 0.10)
```

Every repository must say `preview COMPLETE`. `STOP` (an image in use, kept for
rollback or with a `retain-` tag would expire) must never appear: do not apply,
and report it.
`note` is one of the 10 newest images of its repository: older than 90 days,
never run in production, and in the backup; apply only if the owner accepts
losing it. `expire` lines are what ECR removes within a day of the apply. The
total is an upper bound, since images share layers.

After applying, every repository shows the new rules (expect
`1:imageCountMoreThan/1000000 2:sinceImagePushed/14 3:sinceImagePushed/90`):

```powershell
foreach ($r in $repos) { $rules = (aws ecr get-lifecycle-policy --repository-name $r --region eu-west-1 --query lifecyclePolicyText --output text | ConvertFrom-Json).rules; '{0}: {1}' -f $r, (($rules | ForEach-Object { '{0}:{1}/{2}' -f $_.rulePriority, $_.selection.countType, $_.selection.countNumber }) -join ' ') }
```

A day later, `aws ecr describe-images` per repository lists exactly the
inventory minus the `expire` (and accepted `note`) lines. The next backend
release runs as usual: the helper reads rule 1 before tagging.

If the apply stops part-way: a repository whose old policy was deleted before
the stop has no rules. Nothing expires there, so no image is lost, but a backend
release would refuse it (`ROLLBACK_RETENTION_POLICY_REQUIRED`), and none can
start anyway while the helper keeps the release lease. Running the apply again
does not work (section 4, "If a helper apply stops part-way"). From
`infra/terraform`:

1. Read every repository's rules:

   ```powershell
   $repos = @((aws ecr describe-repositories --region eu-west-1 --output json | ConvertFrom-Json).repositories.repositoryName | Where-Object { $_ -like 'staging/hid/*' } | Sort-Object)
   $missing = @()
   foreach ($r in $repos) {
     $out = aws ecr get-lifecycle-policy --repository-name $r --region eu-west-1 --query lifecyclePolicyText --output text 2>&1 | Out-String
     if ($LASTEXITCODE -eq 0) { '{0}: {1}' -f $r, ((($out | ConvertFrom-Json).rules | ForEach-Object { '{0}:{1}/{2}' -f $_.rulePriority, $_.selection.countType, $_.selection.countNumber }) -join ' ') } elseif ($out -match 'LifecyclePolicyNotFoundException') { '{0}: no policy' -f $r; $missing += $r } else { 'STOP {0}: could not read the policy ({1})' -f $r, $out.Trim() }
   }
   ```

   Each of the 12 lines shows the new rules
   (`1:imageCountMoreThan/1000000 2:sinceImagePushed/14 3:sinceImagePushed/90`),
   the old ones (`... 2:sinceImagePushed/7 3:imageCountMoreThan/25`, not reached
   before the stop) or `no policy`. On a `STOP` line, run it again.
2. Put the new rules on every repository with no policy. `ecr-new-rules.json`
   is the file the dry run wrote (the third check above; if it is gone, run that
   block's first command again). It holds exactly the rules Terraform puts (a
   test checks this):

   ```powershell
   foreach ($r in $missing) { aws ecr put-lifecycle-policy --repository-name $r --lifecycle-policy-text file://ecr-new-rules.json --region eu-west-1 --query repositoryName --output text }
   ```

   Run step 1 again: no repository may show `no policy`.
3. Release the lease and plan again: section 4, "If a helper apply stops
   part-way", steps 2 to 4. In the new plan, a repository whose rules you put
   back shows no change, or `will be created` with the same rules where
   Terraform had already dropped the old policy from its state (putting the
   same rules again changes nothing). A repository not reached before the stop
   still "must be replaced". The items this branch already finished show no
   change. Review that plan and apply it.

Rollback:

- Rules: delete the two `ecr_` lines from `production.tfvars` in a reviewed
  commit on dev, plan (the same 12 policies replaced, back to 7 days and the
  newest 25) and apply. In an emergency, put a repository's backed-up rules
  back at once with `aws ecr put-lifecycle-policy --repository-name <repository>
  --lifecycle-policy-text file://<folder>/lifecycle-<repository with dashes>-<date>.json --region eu-west-1`,
  then make the same Terraform change, or the next apply puts the new rules
  back.
- Images: ECR cannot restore an expired image. Rebuild it from its code
  version: its `ci-<commit>-<run>-<attempt>-<target>` tag in the inventory
  names the commit. Put that version of the service's code on the release
  branch `staging-novu-ci-20261005` in a reviewed commit and run "Production
  backend candidates" for that component (it publishes only from that branch).
  The rebuilt image has a new digest and goes through the normal release
  review. The live and previous releases never need this: they keep their
  `retain-` tags.

#### 3. Worker scaling on dead metrics

ocr-worker and event-dispatcher each had a third target tracking policy:
`ocr_backlog` on `HID/OCR` `QueueDepth` (target 10) and `outbox_backlog` on
`HID/EventDelivery` `PendingCount` (target 25). Nothing publishes those
metrics. The workers only log the values (`ocr.job.claimed` with `queueDepth`,
`event_dispatcher.backlog` with `pendingCount`, both only when they claim
work); the old CDK stack's metric filters are gone and this Terraform has
none. The 4 alarms AWS created for the two policies
(`TargetTracking-service/hid-production/hid-production-<service>-AlarmHigh-...`
and `-AlarmLow-...`) therefore sit in `INSUFFICIENT_DATA`. AWS scales a service
in only when every target tracking policy on it is ready to scale in, and a
policy without data never is: after the CPU or memory policy adds a second
task, neither service goes back to one.

This change removes the two policies (AWS deletes their 4 alarms with them)
rather than adding metric filters for those log lines. Filters would publish
only while there is work, so idle periods would still have no data and still
block scale-in, and a total backlog does not fall as tasks are added, which
target tracking needs. They would also cost USD 0.60 a month (2 custom metrics
at USD 0.30). Without the policies both services scale on CPU and memory, 1 to
2 tasks (ocr-worker 1 to 4 since 28 December 2026, section 3 "Capacity"), as every scale-out already did, and scale back in again. This saves
the 4 alarms (USD 0.40 a month) and, whenever a second task was stuck, that
task (0.5 vCPU and 1 GB on Fargate ARM, about USD 14 a month each). The
notification-worker keeps its SQS backlog policy, which AWS publishes. The
policies go in every environment; nothing publishes the metrics anywhere.

- Plan: `module.application.aws_appautoscaling_policy.ocr_backlog["ocr-worker"]`
  and `module.application.aws_appautoscaling_policy.outbox_backlog["event-dispatcher"]`
  destroyed. The services and their CPU and memory policies do not change.
- Before applying (read-only): each service shows three policies, the 4 alarms
  are in `INSUFFICIENT_DATA` and both metrics are absent. A desired count of 2
  while the service is idle is a second task stuck this way. Stop if
  `list-metrics` returns `QueueDepth` or `PendingCount` (something then
  publishes them):

  ```powershell
  foreach ($svc in "ocr-worker", "event-dispatcher") {
    aws ecs describe-services --cluster hid-production --services "hid-production-$svc" --region eu-west-1 --query "services[0].[serviceName,desiredCount,runningCount]" --output text
    aws application-autoscaling describe-scaling-policies --service-namespace ecs --resource-id "service/hid-production/hid-production-$svc" --region eu-west-1 --query "ScalingPolicies[].PolicyName" --output text
  }
  aws cloudwatch describe-alarms --alarm-name-prefix "TargetTracking-service/hid-production/" --region eu-west-1 --query "MetricAlarms[?Namespace=='HID/OCR' || Namespace=='HID/EventDelivery'].[AlarmName,StateValue]" --output table
  aws cloudwatch list-metrics --namespace HID/OCR --region eu-west-1
  aws cloudwatch list-metrics --namespace HID/EventDelivery --region eu-west-1
  ```

- After applying: the same commands show two policies per service (`-cpu`,
  `-memory`) and no `HID/` alarms. A service at 2 tasks with low CPU and memory
  returns to 1 within about half an hour (15 low minutes, then the 10-minute
  scale-in cooldown).
- Rollback: revert this commit on dev in a reviewed commit and apply; the two
  policies and their alarms come back, still without data.

#### 4. Alerts from the production alarms

The alerts topic `hid-staging-operations-alerts` is encrypted with its own KMS
key. The topic policy and the key policy let CloudWatch publish only for alarms
named `hid-staging-*` (`aws:SourceArn`, with `aws:SourceAccount` =
`659225405023`), but the 12 running-task alarms are named after the ECS cluster,
`hid-production-<service>-running-tasks`, so AWS refused their notifications
(see "Monitoring cost"). Each policy now has one more statement for CloudWatch:
the same actions (`sns:Publish`; `kms:Decrypt` and `kms:GenerateDataKey*`), the
same account condition, and `aws:SourceArn` like
`arn:aws:cloudwatch:eu-west-1:659225405023:alarm:hid-production-*-running-tasks`,
so only the hid-production cluster's running-task alarms in this account and
region. The `hid-staging-*` statements and the key's account administration
statement stay as they are. Terraform adds the statement only where the
running-task alarm names fall outside the name prefix, which is production;
elsewhere both policies stay unchanged. Every other alarm that notifies the
topic is named `hid-staging-*`.

- Plan: `module.operations.aws_kms_key.alerts` and
  `module.operations.aws_sns_topic_policy.alerts` updated in place, policy
  only. The key keeps its ID, alias and rotation; the topic and its email
  subscription do not change.
- Before applying (read-only), the alarm history shows the refused
  notifications ("Failed to execute action"):

  ```powershell
  aws cloudwatch describe-alarm-history --alarm-name hid-production-gateway-running-tasks --history-item-type Action --max-items 5 --region eu-west-1 --query "AlarmHistoryItems[].[Timestamp,HistorySummary]" --output text
  ```

  Then list every alarm that notifies the topic and print any name neither
  statement admits:

  ```powershell
  $topic = "arn:aws:sns:eu-west-1:659225405023:hid-staging-operations-alerts"
  $names = @(aws cloudwatch describe-alarms --region eu-west-1 --query "MetricAlarms[?contains(AlarmActions, '$topic') || contains(OKActions, '$topic')].AlarmName" --output json | ConvertFrom-Json)
  "$($names.Count) alarms notify the topic"
  $names | Where-Object { $_ -notlike 'hid-staging-*' -and $_ -notlike 'hid-production-*-running-tasks' }
  ```

  Expect the count line only. A name printed below it is an alarm whose
  notifications both policies still refuse after this change; the Terraform
  tests check every alarm defined here, so it was made outside this Terraform.
  Report it before applying.

- After applying, send one test alert: tell the operations mailbox first, then
  set one alarm to `ALARM` by hand. Nothing touches the service, and the alarm
  returns to `OK` at its next one-minute evaluation:

  ```powershell
  aws cloudwatch set-alarm-state --alarm-name hid-production-gateway-running-tasks --state-value ALARM --state-reason "Alert delivery test after the alerts topic policy change" --region eu-west-1
  ```

  `operations@healthidentitydirectory.com` receives an ALARM email and, about a
  minute later, an OK email, and the history command above shows
  "Successfully executed action" for both. If not, look at the topic and key
  policies (`aws sns get-topic-attributes`, `aws kms get-key-policy`) before
  anything else.
- Rollback: revert this commit on dev in a reviewed commit and apply; the
  extra statements go and these 12 alarms' notifications are refused again.

### Document virus scanning (GuardDuty)

Every uploaded clinical document stays `scan: pending` until a virus scan
writes a `clean` event bound to its exact S3 version and SHA-256. Only then can
it be opened, downloaded or sent to OCR. The owner chose GuardDuty Malware
Protection for S3 on 31 October 2026:

- D1: GuardDuty, not ClamAV.
- D2: a file GuardDuty cannot scan, for example a password-protected PDF, is
  refused (`rejected`, reason `guardduty.unsupported.<reason>`).
- D3: a clean file whose real type is PDF, JPEG, PNG or TIFF is accepted under
  that type even when it was declared as another. Any other real type is refused
  (`media.unsupported`).
- D4: S3 tag enforcement happens only after the backfill (stage 5).
- D5: no GuardDuty detector.

How it works: GuardDuty scans each new object version under `clinical/objects/`
of the retained `hid-staging-documents-*` bucket in eu-west-1. It tags the
version `GuardDutyMalwareScanStatus` and publishes the result. The rule
`hid-staging-document-scan-results` puts the result on the queue
`hid-staging-document-scan-results`. The Lambda
`hid-staging-document-scan-bridge`, in the application subnets, then:

1. gets a workload token for `hid-identity-api` as
   `hid:staging:document-scanner` (the issuer's seventh caller);
2. asks ehr-api, on the internal ALB, which document holds that version
   (`POST /api/v1/ehr/documents/scan-targets/resolve`);
3. writes the scan event (`POST /api/v1/ehr/documents/scan-events`).

The bridge has no S3 or KMS rights; ehr-api reads the first KiB itself to find
the real media type. A result that arrives before `/complete`, or during an
ehr-api outage, waits on the queue: retries start at one minute and double,
up to 42,900 s (SQS refuses a delay that ends more than 12 hours after the
receive). The 12th receive comes about 29 hours after the first, and a result
still failing then goes to `hid-staging-document-scan-results-dlq` about 41
hours after it first arrived. One exception: a result for an upload that is
still not completed on the 11th or 12th receive (about 17 hours) is
acknowledged and counted as `UploadNotCompleted`, by design. Its browser PUT
the file and never called `/complete` (a closed tab, a lost connection, an
offline client); if the upload is completed later, reconcile scans it. A
15-minute reconcile run of the same Lambda starts GuardDuty on-demand scans
for uploaded documents that have no result. It asks GuardDuty first and
records a scan as `scan_started` only once GuardDuty accepted it; a request
GuardDuty refuses or does not answer uses no attempt and is tried again on the
next run. It waits an hour between attempts and gives up after three accepted
scans with no result. Scan events are append-only, so that count never
resets. Logs are in CloudWatch `/hid/staging/document-scan-bridge`; they carry
object keys (random UUIDs), S3 version IDs, document IDs, statuses and threat
names, never patient data.

Every switch is off in `production.tfvars`, so a routine apply from dev creates
none of this. Turn the switches on in this order. Each stage is its own
reviewed commit on dev, then a plan and an apply with the guarded helper exactly
as in section 4. Do not start a backend release between plan and apply.

**Stage 0. Read-only checks (owner).**

```powershell
aws guardduty list-malware-protection-plans --region eu-west-1
aws s3api get-bucket-notification-configuration --bucket <documents bucket name> --region eu-west-1
aws events list-rules --name-prefix DO-NOT-DELETE-AmazonGuardDutyMalwareProtectionS3 --region eu-west-1
aws lambda get-account-settings --region eu-west-1 --query AccountLimit
```

Expect no plan, an empty notification configuration and no managed rule; if
any exists, stop: Terraform would take it over. The bridge reserves 2
concurrent executions, and Lambda keeps at least 100 unreserved, so
`UnreservedConcurrentExecutions` must be 102 or more (new accounts can have a
limit of 10; ask AWS for a raise first). In SQL, size the backfill with
`select status, count(*) from ehr.documents group by 1` and
`select count(*) from ehr.document_scan_events`.

**Stage 1. Backend release.** The backend PR carries migration 0101: the
scanner account `hid:staging:document-scanner` with the platform
`document_scanner` role, and the resolve and list functions. It stacks on OCR
Stage 1's 0100. The PR also carries the ehr-api `scan-targets` routes, the
media-type sniff, the SQLSTATE-to-409 mapping, and the gateway block that keeps
`/api/v1/ehr/documents/scan-(events|targets)` off the public API. The owner signs
0101. Check: `https://api.healthidentitydirectory.com/api/v1/ehr/documents/scan-events`
answers 404.

**Stage 2. Workload issuer limit, on its own.** Apply the commit that raises
the issuer's caller limit from six to eight (see section 3), and nothing else.
The plan must show only `module.application.aws_lambda_function.workload_issuer[0]`
updated in place (new code hash). Check that every workload-token-agent sidecar
stays healthy, that service-to-service calls work, and that the JWKS `kid` is
unchanged. Never combine this apply with stage 3: a seventh caller that reaches
an issuer still limited to six stops every service token.

**Stage 3. GuardDuty and the bridge, observe mode.** In `production.tfvars`:

```hcl
enable_document_malware_protection = true
enable_document_scanning           = true
```

The plan adds:

- in `module.data`: the GuardDuty plan role and its policy, the bucket
  notification (`eventbridge = true`) and `aws_guardduty_malware_protection_plan.documents[0]`
  on `clinical/objects/` with tagging on;
- in `module.application`: the bridge role, its policy and the VPC policy
  attachment, the log group, the queue, the DLQ and their policies, the two
  rules and their targets, the Lambda and its security group rules, the event
  source mapping, the reconcile schedule (disabled), two Lambda permissions and
  ten alarms `hid-staging-document-scan-*`.

The plan also updates the issuer Lambda's `WORKLOAD_CALLER_POLICY_JSON` to seven
callers. It must not change the bucket policy. After the apply, the bucket sends
all its S3 events to the default event bus; only the rule above routes any,
and only for `clinical/objects/`.

Check:

```powershell
aws guardduty get-malware-protection-plan --malware-protection-plan-id <plan id from the document_scanning output> --region eu-west-1 --query "[Status,StatusReasons]"
aws s3api head-object --bucket <documents bucket name> --key malware-protection-resource-validation-object --region eu-west-1
```

Expect `ACTIVE`. In the sealed Demo Hospital tenant upload a clean PDF, a
JPEG declared as a PDF, an EICAR test file declared as `application/pdf` and a
password-protected PDF. The EICAR file holds only the standard 68-byte
anti-virus test string from eicar.org; it is harmless. In the bridge log each
one appears as `Observe mode: scan event not written`, with `clean`
`application/pdf`; `clean` `image/jpeg` (D3); `rejected`
`guardduty.threats-found`; and `rejected` `guardduty.unsupported.<reason>` (D2).
The object tags show `NO_THREATS_FOUND` or `THREATS_FOUND`. Nothing is
written yet, so the documents stay pending.

Then commit `document_scan_bridge_mode = "write"`, plan (only the bridge
Lambda's `BRIDGE_MODE` changes) and apply. Upload the same four files again:
the clean ones show `scan: clean` and Open file and Extract with OCR appear;
the JPEG shows as `image/jpeg`; the other two show `scan rejected`.

**Stage 4. Backfill, then reconcile.** Results seen in observe mode were not
written, and documents uploaded before stage 3 never had a scan. Run the
backfill by hand, repeating until a run reports `"started":0`,
`"deferred":0`, `"failed":0` and `"listed"` below the limit of 50:

```powershell
Set-Content -NoNewline -Path reconcile.json -Value '{"action":"reconcile","olderThanSeconds":0,"limit":50}'
aws lambda invoke --function-name hid-staging-document-scan-bridge --payload fileb://reconcile.json --region eu-west-1 reconcile-out.json
Get-Content reconcile-out.json
```

If any run reports `"failed"` above 0, stop and fix the cause before running
it again: GuardDuty refused or did not answer the scan request (the
`scan-start-failed` alarm, and `access-denied` for a 403). Check the plan
status, the bridge role's `guardduty:SendObjectMalwareScan` grant, and the NAT
route to the GuardDuty API; the bridge log line `GuardDuty did not start the
scan; no attempt recorded` gives the status and code. A failed request uses no
attempt, so nothing is lost by waiting, but repeating runs only repeats the
failure.

Each run starts about 20 on-demand scans (two requests a second within the
30 s timeout, refused ones included); documents scanned in the last hour are skipped (`inProgress`) until
their result lands, usually within minutes. The list has no second page: each
run sees only the 50 oldest documents still waiting, so a run that lists 50
and starts none (all `inProgress`) means more may wait behind them. Wait about
ten minutes for those results and run it again. Documents counted as
`exhausted` keep their place at the front of the list until a person acts on
the `reconcile-exhausted` alarm (see *Clearing an exhausted document* below). A result for a key no document holds is
counted as an orphan only when ehr-api answers `DOCUMENT_NOT_FOUND`; any other
404 (a route not deployed, a wrong host) is retried and ends in the DLQ with
its alarm. The `oldest-pending` alarm fires
during the backfill because documents from 31 October have waited for days; it
clears when they are done. Only after a run with `"failed":0`, commit
`document_scan_reconcile_enabled = true`, plan (only the schedule's state
changes to `ENABLED`) and apply. Check: the stage 0 query shows no `uploaded`
document without a terminal event, except those still `initiated` (their
upload never completed; they are not scanned, and their results are
acknowledged as `UploadNotCompleted` rather than dead-lettered). The DLQ is
empty and the alarms are OK. Imported attachments under
`migration-quarantine/` stay out of scope; they keep their ClamAV evidence.

**Stage 5. Tag enforcement, only after the stage 4 check passes (D4).** Commit
`document_scan_enforce_tags = true`. The plan updates only
`module.data.aws_s3_bucket_policy.documents[0]`, adding four statements on
`clinical/objects/*`:

- reads are denied unless the version is tagged `NO_THREATS_FOUND`, except for
  GuardDuty's role and the ehr-api task role (ehr-api needs `HeadObject` at
  `/complete` before the scan, and the media sniff);
- reads of `THREATS_FOUND` versions are denied to everyone but GuardDuty;
- scan-tag writes and deletes are denied to everyone but GuardDuty;
- uploads that carry tags are denied.

Terraform refuses enforcement without GuardDuty or without the ehr-api
exemption. Check at Demo Hospital: upload, completion, Open file and an OCR job
on a clean document all work. Check with the IAM policy simulator, or a test
read with the ocr-worker role, that an untagged or `THREATS_FOUND` version is
denied.

**Alarms** (topic `hid-staging-operations-alerts`):

| Alarm | Meaning | First step |
| --- | --- | --- |
| `hid-staging-document-scan-dead-letters` | A result failed 12 times (about 41 hours of retries), or EventBridge could not deliver it. A result for an upload never completed is not sent here: it is acknowledged as `UploadNotCompleted` | Read the bridge log for that key; fix the cause; then `aws sqs start-message-move-task --source-arn <DLQ ARN> --region eu-west-1` moves the messages back |
| `...-errors` | The Lambda failed (bad configuration, reconcile listing, crash) | Bridge log |
| `...-oldest-pending` | An uploaded document has waited over an hour | Reconcile on? GuardDuty plan `ACTIVE`? |
| `...-threats-found` | GuardDuty found a threat; the document was refused, unless `threat-after-terminal` fired too | Threat name in the log; tell the facility |
| `...-threat-after-terminal` | GuardDuty found a threat in a version that already had a terminal result | Urgent: see *A threat after a terminal result* below |
| `...-access-denied` | GuardDuty could not read a version | Plan role, bucket policy, KMS |
| `...-scan-start-failed` | GuardDuty refused or did not answer an on-demand scan request. No attempt was used; the next run tries again | Bridge log `GuardDuty did not start the scan` (status, code); plan status, the bridge role's `guardduty:SendObjectMalwareScan` grant, the NAT |
| `...-reconcile-exhausted` | Three on-demand scans GuardDuty accepted gave no result | See *Clearing an exhausted document* below |
| `...-plan-status` | GuardDuty reported a plan warning or error, or failed tagging | `get-malware-protection-plan` status reasons |
| `...-event-refused` | ehr-api refused an event the bridge cannot retry, answered 404 for a document resolve had just found, or refused to record an on-demand scan attempt | Bridge log `code`; the document stays blocked. A 404 there means the database cannot see the row: check 0101's `documents_scanner_function_lock` policy and the schema owner's row-level security. While a scan attempt cannot be recorded, reconcile scans that document again on every run |

**Clearing an exhausted document.** Scan events are append-only, so a
document's three `scan_started` events never go away: reconcile never tries it
again, and it keeps its place at the front of the work list (50 exhausted
documents stop reconcile from reaching any other). First find out why no
result came: the plan status, the bridge log for that key (a refused or
dead-lettered result), and the DLQ. Then scan each one by hand, with a role
allowed `guardduty:SendObjectMalwareScan` and an AWS CLI recent enough to have
the command. The bridge log line `Three scan attempts gave no result; needs a
person` gives the `key` and `versionId`; the bucket is the documents bucket:

```powershell
Set-Content -NoNewline -Path scan-object.json -Value '{"Bucket":"<documents bucket name>","Key":"<key>","VersionId":"<versionId>"}'
aws guardduty send-object-malware-scan --s3-object file://scan-object.json --region eu-west-1
```

The result comes back by the normal path (result rule, queue, bridge). A
`clean` or `rejected` result takes the document off the list. If the result
is `failed` again, or none arrives, the document stays blocked (fail closed);
raise it with the owner.

**A threat after a terminal result.** A second scan of a version can disagree
with the first: reconcile's on-demand scan racing an automatic scan whose
result was delayed, or a re-scan after a signature update. ehr-api only says
that the version already has a terminal result, not which one, so the bridge
raises `threat-after-terminal` (and `threats-found`) and acknowledges the
result. Take the `key` and `versionId` from the bridge log line `GuardDuty
found a threat in a version that already has a terminal scan result` and list
that version's scan events:

```sql
select e.event_type, e.reason_code, e.scanner_version, e.created_at
  from ehr.document_scan_events e
  join ehr.documents d on d.id = e.document_id
 where d.storage_key = '<key>' and e.object_version_id = '<versionId>'
 order by e.created_at;
```

If the terminal event is `rejected`, the document is already blocked: with
`guardduty.threats-found` the result was a repeated delivery and nothing more
is needed; with another reason, tell the facility that the file also carries a
threat. If it is `clean`, the document can still be opened, downloaded and
sent to OCR, and the page shows it as clean. After stage 5, S3 already refuses
reads of that version, because GuardDuty has tagged it `THREATS_FOUND`. No
route withdraws a document yet (nothing sets `entered_in_error`), so treat it
as a security incident: tell the owner and the facility at once, and check
from the audit log who opened, downloaded or ran OCR on the document since its
`clean` event.

**Rollback, in reverse order**, each as its own commit and apply:
`document_scan_enforce_tags = false` first, so that S3 stops refusing untagged
reads. Then `document_scan_reconcile_enabled = false`, then
`document_scan_bridge_mode = "observe"`, then `enable_document_scanning = false`
together with `enable_document_malware_protection = false`. That last apply
removes the plan, the notification, the rules, the queues, the Lambda and the
seventh caller; the issuer limit stays at eight, which is harmless. Scan events
already written stay. New uploads stay pending again, so access fails closed.
Emergency stop without an apply: revoke the scanner's `document_scanner` row in
`auth.account_roles` (backend runbook for 0101); every scan event is then
refused.

Cost is roughly USD 2.5 to 3.5 a month at 5,000 documents and 10 GB, plus about
USD 0.40 for the backfill (list prices, not checked against billing). Ten
alarms cost USD 1.00 a month of that. The bytes are scanned by AWS inside
eu-west-1, outside the account boundary; record this in the RoPA and DPIA.

### Release-read role: image pulls for the daily rescan

The daily rescan of the images live in production (hid-system #364, workflow
`daily-image-rescan.yml` on `staging-novu-ci-20261005`) pulls each live image
from ECR. Its only AWS role is the read-only `hid-staging-github-release-read`,
the role rollback preparation already uses to read the release index. Branch
`claude/release-read-ecr-pull` adds image pulls to that role's inline policy
`staging-release-metadata-read`, and nothing else:

- `ecr:GetAuthorizationToken` on `*`. AWS has no resource-level permission for
  this action; the registry token it returns allows only what the role's own
  ECR permissions allow.
- `ecr:BatchGetImage`, `ecr:GetDownloadUrlForLayer` and
  `ecr:BatchCheckLayerAvailability` on the twelve workload repositories
  (`staging/hid/<service>` in 659225405023, eu-west-1): the same repository
  list the backend deploy role's ECR statement uses. The migration image
  (`staging/hid/ehr-api`) and the workload-token-agent sidecar
  (`staging/hid/identity-api`) are in those repositories.

Why: the first version of the rescan pulled with the build role
`hid-staging-github-ecr-build`, narrowed by a session policy. A session policy
limits only the session it is passed to: any step that reaches the job's OIDC
token can assume the build role again without it and push images. With pulls
on the release-read role, the rescan neither uses nor names a role that can
push. The release-read role keeps its trust policy (the OIDC subjects of
`staging-novu-ci-20261005` in hid-system and `main` in health) and its S3 and
KMS reads; it gains no write, delete or push action. Workflows on those two
branches can now pull the backend images as well as read the release metadata.
`tests/production-automation.tftest.hcl` and
`tests/test_production_release_read_role.py` pin the policy.

This change alone does not take push rights out of the rescan job's reach.
The build role (`infra/github-builds/main.tf`) trusts every workflow on
`staging-novu-ci-20261005` and `staging`, and the rescan job's OIDC token
carries that same branch subject, so a step taken over in the job can still
assume the build role with the token. Closing that needs the build role's
trust narrowed to its own workflows (for example by `job_workflow_ref`, so only
`production-backend-images.yml` and `staging-backend-images.yml` can assume
it), a separate change to the `infra/github-builds` root and its own state.

Apply this before #364's rescan is relied on: until then the rescan's ECR
login is refused, and the run reports itself incomplete (the tracking issue
says the rescan gave no assurance).

#### Expected plan

Plan and apply as in section 4 above. From this branch the plan shows exactly
one change: `module.application.aws_iam_role_policy.release_read[0]` updated
in place (`~`), its `policy` gaining the two ECR statements above. No resource
is added, replaced or destroyed by this branch; the role itself, its trust
policy and every other role are unchanged. Anything else in the plan comes from
dev commits not yet applied: review it as part of the same plan. Stop and
report any other change to this role or policy.

#### Post-apply check

```powershell
aws iam get-role-policy --role-name hid-staging-github-release-read --policy-name staging-release-metadata-read --query "PolicyDocument.Statement[].Action" --output json
```

The output lists the S3 reads, `kms:Decrypt`, `ecr:GetAuthorizationToken`
and the three pull actions, and no other action. The next rescan run on
`staging-novu-ci-20261005` then logs in to ECR and pulls.

### Operations health: alarms, admin System health reads, rescan status, public-site visits

Owner decision of 3 December 2026 (monitoring plan approved). Sentry keeps
crashes only; every other problem is a fixed JSON log line (codes and counts,
no patient data), a CloudWatch metric filter and an alarm on the alerts topic,
and the admin System health page reads the same alarms and metrics. Public-site
visits come from Cloudflare Web Analytics for `healthidentitydirectory.com`
only. Production names keep the `hid-staging-` prefix.

What Terraform adds (`modules/operations/ops_health.tf`,
`modules/application/ops_status.tf`):

| Alarm (all on `hid-staging-operations-alerts`) | Source | Fires when |
| --- | --- | --- |
| `hid-staging-abnormalities` | `{"event":"hid.abnormality",...}` in every service log group but the gateway; metric `Abnormalities`, no dimension (a second filter on the same lines counts `AbnormalitiesByCode`, dimension `Code`, for the admin page's breakdown; no alarm) | 3 or more in 5 minutes |
| `hid-staging-<sweep>-missed` | `{"event":"hid.sweep.completed","sweep":...}`; metric `SweepCompleted`, dimension `Sweep` | no completed run in the window (missing data breaches) |
| `hid-staging-<sweep>-failing` | `{"event":"hid.sweep.failed",...}`; metric `SweepFailures`, dimension `Sweep` | 3 (patient lifecycle), 2 (10-minute sweeps) or 1 (hourly sweeps) failures in the window |
| `hid-staging-<api>-server-problems` | `{"event":"hid.server_problem","status":5xx,"code":...}` from identity, ehr, lab, pharmacy, ocr, outreach, notification and support APIs (deliberate "switched off" 503s are not written) | 3 or more in 15 minutes |
| `hid-staging-event-delivery-failed-terminal`, `-event-dispatcher-loop-errors`, `-event-dispatcher-persistence-failures` | event-dispatcher's existing lines | 1, 3 and 1 in 5 minutes |
| `hid-staging-ocr-worker-internal-errors` | `ocr.job.failed` with `WORKER_INTERNAL_ERROR` | 1 in 5 minutes |
| `hid-staging-ocr-worker-startup-failed` | `ocr.worker.startup_failed` (code `STARTUP_FAILED` or `INVALID_CONFIGURATION`, on stderr); metric `WorkerStartupFailures` | 1 in 5 minutes |
| `hid-staging-ocr-worker-loop-errors` | `ocr.worker.loop_error`, the existing `WorkerLoopErrors` metric (no new filter) | 3 or more in 15 minutes; `hid-staging-ocr-worker-errors` keeps the 5-in-5-minutes burst |
| `hid-staging-workload-issuer-errors`, `-workload-issuer-throttles` | Lambda `hid-staging-workload-issuer` | 1 in 5 minutes |
| `hid-staging-gateway-response-time-p95` | gateway target group `TargetResponseTime` p95 | over 3 s for 15 minutes |
| `hid-staging-daily-image-rescan-missed` | `HID/Ops` `DailyImageRescanCompleted`, put by the rescan job only for a completed run (status `clean` or `findings`; an `incomplete` run puts none) | no completed rescan has reported for 36 hours, so a rescan that keeps ending incomplete also alarms after 36 hours |

Sweeps and windows (three runs, at least 10 minutes):
`consultation-draft-sweep` and `appointment-reminder-sweep` (ehr-api, 30
minutes; the second only while appointments are on), `patient-lifecycle-sweep`
(identity-api, 10 minutes), `outreach-retention-sweep` and
`verification-quota-prune` (identity-api, 3 hours). Log metrics are in
`HID/staging/Ops` (sweeps, abnormalities, abnormalities by code, server
problems), `HID/staging/Events` and `HID/staging/OCR`.

The `hid.abnormality`, `hid.sweep.*` and `hid.server_problem` lines are
written by `@hid/server-telemetry` (`ops-log.ts`) in the backend release that
also narrows Sentry to crashes (#430, branch `feature/release-monitoring`).
Before that release is deployed these alarms see nothing: coded 5xx then
still go to Sentry, and the `-server-problems` alarms are not yet coverage.
Deploy that backend release only together with, or after, apply 1 below, so
coded 5xx leave Sentry only once their alarm exists.
`tests/test_operations_log_patterns.py` feeds the writer's exact lines
through these filter patterns.

Also: the RDS event subscription `hid-staging-database-events` (failure,
failover, availability, low storage, maintenance, recovery, restoration of
`hid-staging-postgres`), EventBridge rules `hid-staging-backup-job-failed`
(vault `hid-staging-backup`, FAILED or ABORTED) and `hid-staging-aws-health`.
The AWS Health rule is in eu-west-1 and matches only events specific to this
account's resources there (`eventScopeCode` `ACCOUNT_SPECIFIC`: issues,
scheduled changes and notifications for them), not public events that affect
every customer in the region. AWS delivers global and account-wide notices
(those with no region) in us-east-1 only, so this rule does not catch them;
they stay in the AWS Health Dashboard and AWS's own emails to the account.
Each publishes as a different AWS service, so the topic and key policies get
one statement each, scoped to `aws:SourceAccount` and an `aws:SourceArn`; the
existing statements keep their order. For the rules that is the rule's ARN.
RDS publishes with the ARN of the resource the event is about, here the DB
instance (`arn:aws:rds:eu-west-1:<account>:db:hid-staging-postgres`), not the
subscription's ARN: the RDS User Guide's topic policy example for
`events.rds.amazonaws.com` scopes `aws:SourceArn` to a `db:` ARN. The RDS
statements therefore admit the instance ARN, with the subscription's ARN
(`...:es:hid-staging-database-events`) listed beside it.

Production only (`runtime_environment = production`):

- SSM parameter `/hid/production/ops/daily-image-rescan` (String, counts
  only). Terraform creates it once with a placeholder the page shows as
  `missed` and ignores its value afterwards.
- Role `hid-production-rescan-status-writer`: trust is GitHub OIDC with `sub`
  `repo:D-Eminence@182018869/hid-system@1317340803:ref:refs/heads/staging-novu-ci-20261005`,
  `ref` `refs/heads/staging-novu-ci-20261005` and `job_workflow_ref`
  `D-Eminence/hid-system/.github/workflows/daily-image-rescan.yml@refs/heads/staging-novu-ci-20261005`;
  it may only `ssm:PutParameter` on that parameter and `cloudwatch:PutMetricData`
  in namespace `HID/Ops`. Set its ARN as the hid-system Actions variable
  `RESCAN_STATUS_ROLE_ARN`; until then the workflow skips the step.
- Writer role trust, and why it can be assumed (checked 3 December 2026):
  - `sub` follows this repository's OIDC subject. GitHub's OIDC
    customization API returns the prefix
    `repo:D-Eminence@182018869/hid-system@1317340803` (recorded in hid-system
    `docs/evidence/tuf-github-protection/state.json`), and the roles that
    work today already trust it: `hid-staging-github-ecr-build`
    (`infra/github-builds/main.tf`, used by every production image build),
    the `production-backend` deploy role and `hid-staging-github-release-read`.
    The rescan job declares no `environment:`, so its subject is the
    `:ref:refs/heads/staging-novu-ci-20261005` form, the same as the build
    and release-read roles.
  - `ref` and `job_workflow_ref`: the IAM Service Authorization Reference
    lists `token.actions.githubusercontent.com:ref`,
    `:job_workflow_ref` (and `:repository`, `:repository_id`, `:workflow`,
    `:environment` and others) as condition keys of
    `sts:AssumeRoleWithWebIdentity` for this provider. AWS added these GitHub
    claim keys in early 2026 (GitHub community discussion 30633, February
    2026); before that, STS evaluated only `aud` and `sub` and a condition on
    any other claim was never true. No existing role here uses them yet (the
    release-read section above proposes `job_workflow_ref` for the build
    role).
  - GitHub puts `job_workflow_ref` in every Actions token (it is the claim
    Sigstore's Fulcio certifies as the identity of any workflow); for a job
    that calls no reusable workflow it is the workflow's own path and ref, here
    `D-Eminence/hid-system/.github/workflows/daily-image-rescan.yml@refs/heads/staging-novu-ci-20261005`.
    (hid-system's TUF readiness notes expect the claim to be absent for a
    direct job; that was never observed on a live token.)
  - Every condition is `StringEquals`, so a missing or different claim
    refuses the role: it fails closed. Only daily-image-rescan.yml on
    `staging-novu-ci-20261005` of hid-system can assume it, while any
    workflow on that branch can still assume the build and release-read
    roles.
  - The pin names a file path on a branch, not reviewed content. It is only
    as strong as the protection of `staging-novu-ci-20261005`: anyone who can
    push an edited `daily-image-rescan.yml` there can write the status
    record and the heartbeat. On 4 December 2026 the branch had no
    protection or ruleset. The owner should add a ruleset (pull request
    review with code owners for `.github/**`, no force push, no deletion);
    until then, treat the scan status as reporting what the branch's
    workflow says, not a reviewed result.
  - First-run check (owner, after `RESCAN_STATUS_ROLE_ARN` is set): run the
    workflow once by `workflow_dispatch` and confirm the step "Assume the
    status-writer role" succeeds and the parameter changes. If STS refuses
    it (`Not authorized to perform sts:AssumeRoleWithWebIdentity`), the job
    only warns and the 36-hour alarm stays in ALARM. Then remove
    `job_workflow_ref` and `ref` from the trust and keep `sub`. That is the
    same scope as the release-read role (any workflow on the branch, put
    counts in one parameter and one metric), and still fails closed for any
    other repository or branch. Do not use `StringEqualsIfExists`: it lets
    in a token that has no such claim.
- identity-api task role policies `operations-health-read` (DescribeAlarms in
  this account and region, GetMetricData, DescribeServices on
  `service/hid-production/*`, GetParameter on the rescan parameter,
  ListBackupJobs, ViewBudget, and ListMetrics for the abnormality breakdown
  below) and `release-receipts-read` (list and read `production/releases/`
  in the release bucket, not the index `production/current.json`;
  kms:Decrypt through S3). Reads only. identity-api already reaches AWS and
  `api.cloudflare.com` on 443 through the NAT gateway (its `provider_https`
  rule).
- The abnormality breakdown (which codes are behind
  `hid-staging-abnormalities`) is read from metrics, not logs. Every
  abnormality log group has a second filter on the same `hid.abnormality`
  lines: metric `AbnormalitiesByCode` in `HID/staging/Ops`, dimension `Code`
  from `$.code`. identity-api calls `cloudwatch:ListMetrics` (namespace
  `HID/staging/Ops`, metric `AbnormalitiesByCode`) for the codes and
  `GetMetricData` (Sum over the last 24 hours) for each. `ListMetrics` has no
  resource-level permission, so it is granted on `*`; it returns metric names
  and dimensions, no values and no log data. identity-api has no `logs:`
  action at all: it cannot read or query any service's log group. The codes
  are the writer's fixed constants (anything else is written as
  `INVALID_ABNORMALITY_CODE`), so each code is one custom metric and their
  number stays small. If the card shows `AWS_ACCESS_DENIED`, CloudTrail's
  `AccessDenied` event for the identity-api task role names the action and
  resource.
- Secret `/hid/production/cloudflare-analytics-read`, no value.

Sentry: ocr-worker keeps its DSN (its `STARTUP_FAILED`,
`WORKER_INTERNAL_ERROR` and claim-loop captures reach Sentry today over its
443 egress). event-dispatcher leaves `sentry_dsns` (replaces #372) in a
separate commit and a separate apply (apply 2 below); it has no 443 egress, so
its DSN never sent anything.

#### Expected plan (apply 1)

Plan through the production release helper as in section 4. From this branch:

- `module.operations`: 39 log metric filters (11 of them
  `-abnormalities-by-code`), 29 metric alarms, the RDS
  event subscription, 2 EventBridge rules and 2 targets added;
  `aws_kms_key.alerts` and `aws_sns_topic_policy.alerts` updated in place
  (three statements added at the end).
- `module.application`: the rescan parameter, writer role and its policy, the
  Cloudflare secret and the two identity-api task role policies added;
  `aws_cloudwatch_metric_alarm.notification_queue_age[0]`
  (`hid-staging-notification-queue-age`) destroyed, a duplicate of
  `hid-staging-notification-backlog-age`.
- `module.operations`: `runtime_tasks` for identity-api, gateway and ehr-api
  updated in place (threshold 1 to 2, the fewest tasks of each; section 3
  "Capacity").
- **No `aws_appautoscaling_target` change.** `production_capacity` holds the
  numbers already live. If the plan lowers a minimum or a maximum, stop: it
  would take away the room for sign-ups.

If a backend release has run since the last apply, the plan also records that
release: it replaces all 26 task definitions (the live service images from the
release index, and empty lists written differently) and updates the twelve
services, which all restart at about the same time (section 3 "Capacity" says
when that is safe). The plan of 28 December 2026 showed this. That is expected only if no `environment` or `secrets` entry
changes: this apply changes no setting, not identity-api's while the two
Cloudflare tags are empty, and nothing for Sentry. Expected totals are then
105 to add, 17 to change and 27 to destroy; without a release in between, 79,
5 and 1. Every later apply after a release shows the same extra 26 to add, 12 to
change and 26 to destroy.

Anything else comes from dev commits not yet applied: review it in the
same plan; stop and report any other change to these resources.

#### Order and checks

1. Apply 1 is this commit, the head of `feature/ops-apply1-on-dev`:
   operations health with `sentry_dsns` unchanged, dev with #405, the support
   chat alarm and the sign-up capacity. `feature/ops-health-alarms` names it
   by its hash. Do not plan the older
   `36dcabd118e3c3911ccb8477dd13f09e3a0cb0b3` or
   `8ca1e30496b2c3721937abdf7966493f68b1b35f`: both take away the room for
   sign-ups. Merge this branch into dev straight after the apply; until then
   do not plan or apply dev.
2. Prove delivery before anything leaves Sentry, not only that the alarms
   exist. Tell the operations mailbox first. Each `set-alarm-state` brings an
   ALARM email and, at the next evaluation, an OK email; nothing touches a
   service:

   ```powershell
   aws cloudwatch set-alarm-state --alarm-name hid-staging-abnormalities --state-value ALARM --state-reason "Delivery test" --region eu-west-1
   aws cloudwatch set-alarm-state --alarm-name hid-production-gateway-running-tasks --state-value ALARM --state-reason "Delivery test" --region eu-west-1
   aws cloudwatch describe-alarm-history --alarm-name hid-staging-abnormalities --history-item-type Action --max-items 5 --region eu-west-1 --query "AlarmHistoryItems[].[Timestamp,HistorySummary]" --output text
   aws cloudwatch describe-alarm-history --alarm-name hid-production-gateway-running-tasks --history-item-type Action --max-items 5 --region eu-west-1 --query "AlarmHistoryItems[].[Timestamp,HistorySummary]" --output text
   ```

   Both histories must show "Successfully executed action" for the ALARM and
   the OK. The stopped-task rule `hid-staging-service-task-stopped` cannot be
   set by hand (an EventBridge rule has no state, and `aws ecs stop-task`
   is a `UserInitiated` stop the rule ignores). Check its wiring instead:
   `aws events list-targets-by-rule --name hid-staging-service-task-stopped
   --region eu-west-1` shows the alerts topic, and `aws sns
   get-topic-attributes` shows the `ScopedEventBridgeStoppedTaskAlerts`
   statement with that rule's ARN. Its first real match is the end-to-end
   proof: an email arrives, and the `AWS/Events` metric `FailedInvocations`
   for `RuleName=hid-staging-service-task-stopped` stays 0. Until that has
   happened, keep every Sentry capture that covers a crash or startup failure
   (ocr-worker's included); apply 2 below removes nothing that sends today.
   The RDS event subscription cannot be tested by hand without a failover.
   Check that its status is `active` (`aws rds describe-event-subscriptions
   --subscription-name hid-staging-database-events --region eu-west-1 --query
   "EventSubscriptionsList[0].Status"`); RDS sets `no-permission` when the
   topic refuses it. Check that the topic and key policies show
   `ScopedRdsEventPublish` and `ScopedRdsEventAlerts` with the instance ARN.
   Its proof is the next real RDS event (the next maintenance event at the
   latest): an email arrives, the status is still `active`, the topic's
   `AWS/SNS` `NumberOfNotificationsFailed` stays 0, and CloudTrail shows no
   `AccessDenied` for `kms:GenerateDataKey` from `events.rds.amazonaws.com`.
   If any check fails, look at the topic and key policies (`aws sns
   get-topic-attributes`, `aws kms get-key-policy`) and stop.
3. The sweep, abnormality and server-problem alarms need the backend release
   that writes the lines. Before that release the `-missed` alarms go to ALARM
   (missing data breaches): deploy that release right after apply 1, or expect
   those emails.
4. Apply 2, only after step 2 shows "Successfully executed action" for both
   alarms: the commit "Production: event-dispatcher leaves Sentry". Expected
   plan: one new event-dispatcher task definition revision without
   `SENTRY_DSN` and `SENTRY_ENVIRONMENT`, its service moved to it, and nothing
   else. ocr-worker stays in `sentry_dsns`. It leaves Sentry only after an
   alarm exists for each of its three Sentry captures, and only by a later,
   explicit owner decision. Apply 1 adds the missing two:
   `hid-staging-ocr-worker-startup-failed` (`STARTUP_FAILED` at boot) and
   `hid-staging-ocr-worker-loop-errors` (claim-loop errors at a low rate),
   next to `hid-staging-ocr-worker-internal-errors` (`WORKER_INTERNAL_ERROR`)
   and the existing `hid-staging-ocr-worker-errors`. All four must have been
   applied and proven by step 2's method (`set-alarm-state`, then
   "Successfully executed action" for the ALARM and the OK) before that
   decision; the change is then one more entry removed from `sentry_dsns` and
   one ocr-worker task definition revision.
5. Rescan: #398 (the daily rescan's status step) must be on the release
   branch `staging-novu-ci-20261005` before this step; without it no run
   writes the parameter or the heartbeat, and the alarm stays in ALARM. Then
   set the hid-system Actions variable `RESCAN_STATUS_ROLE_ARN` to the writer
   role's ARN (`aws iam get-role --role-name
   hid-production-rescan-status-writer --query Role.Arn --output text`). The
   next run writes the parameter (`aws ssm get-parameter --name
   /hid/production/ops/daily-image-rescan`), and once a run completes
   (`clean` or `findings`) the 36-hour alarm goes to OK. The alarm starts in
   ALARM until the first completed report; an `incomplete` run writes the
   parameter but no heartbeat.
6. Visits: in Cloudflare create an API token with Account Analytics Read only,
   then `aws secretsmanager put-secret-value --secret-id
   /hid/production/cloudflare-analytics-read --secret-string <token>` (plain
   text, no JSON). Only then set `cloudflare_account_tag` and
   `cloudflare_web_analytics_site_tag` in `production.tfvars` and apply: that
   adds `CLOUDFLARE_ACCOUNT_TAG`, `CLOUDFLARE_WEB_ANALYTICS_SITE_TAG` and the
   secret `CLOUDFLARE_ANALYTICS_TOKEN` to identity-api. Tags set before the
   value exists stop new identity-api tasks from starting.
7. Turn off Cloudflare Web Analytics automatic setup for `app.`, `ehr.`,
   `lab.`, `pharmacy.`, `migrate.`, `outreach.` and `admin.` in the Cloudflare
   dashboard (it sends page addresses, including record ids, to Cloudflare);
   keep it only on `healthidentitydirectory.com`.

Rollback: revert this branch's operations-health commits on dev and apply. Keep
the commit "Production: keep the sign-up capacity set by hand on 18 December",
and check that the plan changes no `aws_appautoscaling_target`. The alarms, rule,
subscription, grants and statements go; the parameter and the secret are
deleted (the secret after its 30-day recovery window).

## 5. Build flow and deployment controls

### What runs automatically

Backend `production-backend-images.yml` runs for matching source paths pushed
to `staging-novu-ci-20261005`, relevant pull requests, or manual dispatch.
Its component selection builds affected services, runs configured checks and
scans, then publishes admitted ARM64 images to ECR. An unrelated documentation
push does not necessarily build an image. Pull request checks do not constitute
an approved production publication.

Frontend `production-frontends.yml` runs on main pushes, main pull requests and
manual dispatch. It checks the source, builds production frontend ZIPs and
Worker preparation metadata, and uploads Actions artifacts. Artifact names:

- `production-frontends-<commit SHA>`: build ZIPs and manifests, retained 14 days.
- `production-frontend-candidate-<run ID>-<attempt>`: candidate report, retained
  seven days for eligible main runs.

Artifact expiry does not remove a deployed Worker. Retain the exact release
artifact and metadata privately if a later manual release needs them.

### Current production release policy

Automatic production build and deployment are enabled in both repositories:
`PRODUCTION_APPROVAL_MODE=automatic` and `PRODUCTION_DEPLOYMENT_ENABLED=true`.
The exact branch restrictions and disabled admin bypass are verified for
`production-backend` and `production-frontend`. This mode requires no reviewer
approval. The policy is bound into each candidate; changing it requires a fresh
build. Remote checks, exact current source and immutable candidate verification
remain mandatory.

Successful controlled deployments:

- [Backend gateway deployment](https://github.com/D-Eminence/hid-system/actions/runs/39751158762)
- [Frontend deployment](https://github.com/D-Eminence/health/actions/runs/39752594270)

Both controllers and the infrastructure helper use one persistent DynamoDB lease
and a versioned encrypted release index. Releases cannot mutate concurrently.
Failure restores the release's recorded changes; uncertain reconciliation retains
the lease for operator recovery (for the infrastructure helper: section 4, "If a
helper apply stops part-way"). A build does not certify untested features.

Release bucket: `hid-staging-releases-659225405023-eu-west-1`. Index: `production/current.json`.
Lease table: `hid-staging-deployment-leases`. Immutable receipts and versioned
frontend archives are encrypted; physical staging names are retained deliberately.
Separate deploy roles use the exact immutable repository/environment OIDC
subjects. Rollback preparation uses a metadata read-only role, which can also
pull the workload images for the daily rescan (section 4, "Release-read role:
image pulls for the daily rescan"). Cloudflare
credentials remain in AWS Secrets Manager.

Terraform uses `enable_deployment_automation=true`,
`deployment_automation_bootstrap=false` and `enforce_release_index=true`.
The initial baseline came from actual healthy resources, original source-bound
image receipts and a coordinated frontend release at `2e3c2b2`. Both backend and
frontend healthy bootstrap receipts are preserved. Never rerun bootstrap to
bypass a compatibility or index failure.

### Later approval gates

Disable both deploy flags before changing policy. An authenticated repository
owner/admin can configure supported reviewer protection with:

```powershell
python scripts/configure_production_environments.py --configure --mode protected --github-login D-Eminence
```

Verify reviewer access and exact branch restrictions, then admit fresh candidates
before re-enabling. Automatic mode rejects reviewer/wait/custom protection rules;
protected mode requires run-bound approval. Do not mix candidate policy modes.

The infrastructure `.github/workflows/terraform.yml` validates pull requests.
Its manual run is the GitHub apply job (section 4), which is off. Its earlier
manual `plan` job is gone: it was never run, needed credentials nobody had set
up, and would have printed the full plan in this public repository's log.
Operators use the guarded helper in section 4.

## 6. Backend releases

Push to `D-Eminence/hid-system`, branch `staging-novu-ci-20261005`.
Matching paths select affected components; shared package/build/controller
changes can select all components. The workflow tests, scans and publishes
admitted ARM64 images, prepares an exact candidate, and deploys automatically to
`hid-production`. Unrelated documentation may build nothing. Manual dispatch can
select one component or an explicit supported group.

Watch the deploy job, resulting receipt and actual task/image state. Preserve
unchanged services, agents and configuration. Schema changes require the existing
exact reviewed compatibility contract and migration checks. Routine image updates
do not replay legacy import tasks.

The encrypted index is the live release authority. For infrastructure changes,
resolve and reconcile current digests/task definitions under the shared lease
using section 4. Do not directly apply stale checked-in image pins.

## 7. Frontend releases

Push to `D-Eminence/health` main. The production workflow validates/builds all
eight portals, preserves exact archives, uploads immutable Worker versions,
activates/verifies them, and records the release. Origin secrets, API settings
and domains are preserved. Frontend ZIPs contain static builds, not Docker images.
S3 release archives survive Actions artifact expiry.

`config/production-release-dependencies.json` must match current deployed source
commits for its eight declared backend services. After a backend release, update
those reviewed pins when needed before the next frontend release. Do not invent
provenance or disable this compatibility guard. Undeclared/incompatible candidates
stop before Worker mutation. Only the exact known analytics insertion is admitted
for HTML checks; arbitrary differences remain blocked.

Monitor the deploy job through live byte/deep-link verification and receipt
creation. Signed-in clinical acceptance is a separate feature check. The www
redirect is an existing separately managed Worker.

### Live source baseline at handover

| Component | Deployed source |
| --- | --- |
| Identity API | `e41a35d534cc63301fe3b10dc6931ac811a25f5f` |
| Gateway | `7bb7cdb7360faa556c186af5b363163da324fe07` |
| Other ten backend services | `844935c4e7b42da96f31d8c1229c79925f2b020f` |
| All eight frontend Workers | `c1d851d621e78fb511a3bb8df292135a36c050c7` |

Gateway task: `hid-production-gateway:4`. Image:
`659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/gateway@sha256:1178f584d25a0e5abda59dd2294d940d1b1ef4a09b4ea04ea86e083599af23bc`. Identity remains `hid-production-identity-api:4`.
No database migration accompanied activation. Keep live/rollback image retention
tags and versioned frontend archives. Do not remove `retain-<digest hex>` tags
while images are live or rollback targets.

Initial healthy rollback release IDs:

- Backend: `backend-bootstrap-847c9787da705cd2f95ce158`
- Frontend: `frontend-bootstrap-641e6e542b09e514d2e5082b`

These are verified inventory receipts, not invented GitHub build IDs. Read back
live state and compatibility before rollback. Failure recovery/lease-loss guards
have regression tests; no deliberate production outage was introduced for a
rollback drill. Exact assets, health and unsigned session checks passed; strict image guards
were verified with matching and mismatching Terraform map values. Signed-in
clinical acceptance was not repeated for this packaging/deployment activation.

## 8. Verification and rollback

After a release, check all affected paths, not only task health:

- ECS desired/running counts, deployment events, logs and actual image digests.
- ALB route destinations and target health; Cloud Map registration and gateway
  upstream connectivity. At handover: twelve stable services, eleven healthy
  target groups and ten ECS-managed discovery registrations.
- Frontend static assets, API session responses, login, logout and CSRF flow.
  An unsigned session request should remain unauthorized, not become a 5xx.
- Patient records, patient chat and provider patient access/chat using authorized
  test accounts. Confirm patient/facility separation after switching patients.
- Relevant queues, worker failures and operations alerts.

### Application rollback

Use the current approved branch and its rollback workflow:

- Backend: `production-backend-rollback.yml` in `hid-system`.
- Frontend: `production-frontend-rollback.yml` in `health`.

Select an exact prior healthy release ID from encrypted receipts. Preparation
reads immutable receipt metadata with the read-only role, creates a fresh
policy-bound candidate, then deployment rechecks live state/configuration,
secret version and compatibility under the shared lease. Frontend rollback
verifies exact archived bytes. The initial bootstrap IDs above provide first
release rollback targets. Backend rollback restores the chosen receipt's complete
backend image set; review all affected components.

Do not roll back schema or restore a database snapshot for an ordinary application
rollback. Resolve changed configuration/compatibility explicitly. If reconciliation
retains a lease, inspect its holder/generation, intent/complete/failed receipts and
live resources before recovery. Never delete a busy lease or blindly replace the
index with an old snapshot.

## 9. Secrets and integrations

Retrieve approved secrets through Secrets Manager with the appropriate role;
do not copy plaintext into Git, CLI arguments, tickets or this guide.
Existing secret paths commonly start `/hid/staging/` and are retained production
dependencies. Relevant references include QoreID, Anthropic, service database
credentials, `/hid/staging/cloudflare-deployment` and
`/hid/staging/cloudflare-origin`. Inspect Terraform for the exact service-to-secret
mapping and expected JSON field names. A secret rotation may require an ECS
redeployment or Worker binding update; storing a new value alone does not prove
all running processes use it.

- Brevo email is the selected notification channel (`email-brevo`). Termii/SMS
  is deferred. Do not re-enable SMS or send real delivery probes without an
  agreed test recipient and scope.
- Claude generation uses direct Anthropic credentials; Titan embeddings remain
  on Bedrock. Preserve the existing processing-region approval/configuration.
- QoreID NIN registration is enabled. Keep provider verification, Turnstile,
  OTP and migration readiness checks; never bypass them to open the form.
- Pierflow integration is deferred because the partner is unavailable.

## 10. Database migration and registration status

The legacy Supabase data was backed up, staged, transformed into the new
application schemas and reconciled. It was not restored over the new schemas.
Preserve imported record provenance, source identifiers, patient/account links
and medical file mappings. Imported historical information is not automatically
a newly signed clinical note or a newly verified identity.

The owner confirmed all 123 migrated patients had no NIN linked. The accepted
19 October reconciliation added 123 LEGACY_MIGRATED assurance baselines,
123 exact identity-link metadata rows, 123 attested-absent NIN crosswalk entries
and one owner attestation. No patient was marked NIN_VERIFIED and no account,
password, HID or clinical record was rewritten.

`qoreid_nin_only_enrollment_enabled=true`. The last verified availability request
was HTTP 200 with `{"open":true}` at:

`https://app.healthidentitydirectory.com/api/v1/identity/patient-enrollments/availability`

NIN crosswalk, contact lookup and combined registration readiness all passed.
Invalid Turnstile proof remained rejected before provider work. A real-person
signup, QoreID request and verification email were not performed during that
validation; do not describe the complete registration journey as tested then.

To close registration, review and apply a scoped change setting the NIN-only
flag false, then verify availability. Keep the truthful owner attestation and
mapping metadata; later registrations or NIN bindings may depend on them.

### Validation observation

The final production frontend build/deploy and full CI passed on their first
attempt. The separate staging artifact workflow passed on its second attempt
following an intermittent OCR field-focus test failure. No UI assertions were
weakened. Investigate that test if it recurs; a retry is not a feature acceptance
check.

## 11. Handover acceptance and remaining work

- The reviewed infrastructure source and this guide are published to dev.
  Historical migration/debug tooling, local evidence, plans, exports, caches
  and credentials are excluded from the handover publication.
- Transfer private release receipts, migration attestations, backup inventory
  and recovery evidence through an approved restricted channel. These are not
  included in this Git guide. Local tmp folders must not be the only retained
  copy after the original workstation is handed over.
- Verify the receiving engineer's AWS, Cloudflare and repository access, alert
  ownership, current state access and rollback materials.
- Automatic application deployment is activated. Required-reviewer approval can
  be configured later through the supported protected mode. Termii and Pierflow
  remain deferred.
- Independent staging can be created later with isolated state and a suitably
  protected test database. Do not point disposable tests at production data or
  apply the historical staging inputs as an independent environment.

No infrastructure apply, application release or automatic deployment activation
is authorized or performed merely by publishing this document.
