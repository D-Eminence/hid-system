import contextlib
import copy
import io
import json
import os
import pathlib
import re
import tempfile
import threading
import time
import unittest
from unittest.mock import Mock, patch
import production_deployment_core as c
import production_deployment as b
from test_production_deployment_core import ctx, image, index


class FakeAWS:
    def account(self): pass


# Synthetic seed files as the checkout holds them: the deploy tool reads each asked one's version and sha256.
SEED_FILES={'hid-medicines.json':json.dumps({'format':'hid-catalog-seed/1','kind':'medicine','version':'2026.1','items':[]}),
            'hid-lab-tests.json':json.dumps({'format':'hid-catalog-seed/1','kind':'lab_test','version':'2026.1','items':[]})}
SEED_SHA={name:c.sha(text.encode()) for name,text in SEED_FILES.items()}


class FakeLease:
    def __init__(self,*args,**kwargs): self.released=None; self.reads=0
    def acquire(self): return self
    def assert_owned(self): self.reads+=1
    def release(self,reconciled=True): self.released=reconciled


class BackendControllerTests(unittest.TestCase):
    def test_definition_accepts_only_production_components_and_retained_migration(self):
        aws = unittest.mock.Mock()
        aws.call.return_value = {'taskDefinition': {'verified': True}}
        ecs = b.ECS(aws, FakeLease())
        prefix = 'arn:aws:ecs:'+c.REGION+':'+c.ACCOUNT+':task-definition/'
        for family in ['hid-production-'+name for name in c.COMPONENTS]+['hid-staging-database-migration']:
            self.assertEqual(ecs.definition(prefix+family+':1'), {'verified': True})
        aws.reset_mock()
        for arn in [prefix+'hid-staging-gateway:1', prefix+'hid-production-unknown:1',
                    prefix+'hid-production-gateway:0', (prefix+'hid-production-gateway:1').replace(c.ACCOUNT, '999999999999')]:
            with self.assertRaisesRegex(c.ReleaseError, 'FOREIGN_TASK_DEFINITION'):
                ecs.definition(arn)
        aws.call.assert_not_called()

    def test_bootstrap_rollback_receipt_requires_verified_inventory(self):
        store = unittest.mock.Mock()
        receipt = {'kind': 'backend', 'status': 'success', 'operation': 'bootstrap-inventory',
                   'deployment_performed': False, 'inventory_manifest_sha256': 'a'*64}
        store.read.return_value = (receipt, {'VersionId': 'v1'})
        release = 'backend-bootstrap-'+'b'*24
        self.assertEqual(b.rollback_receipt(store, release)[0], receipt)
        receipt['deployment_performed'] = True
        with self.assertRaisesRegex(c.ReleaseError, 'VERIFIED_BOOTSTRAP'):
            b.rollback_receipt(store, release)

    def execute(self, failure=False, alert_failure=False, loss=False, components=('identity-api',), waves=None,
                events=None, pending_before=0, output=None, catalog=None, catalog_failure=None, migration_failure=None,
                seed_files=None, catalog_aws=None, lease=None, rollback_failure=None, trace=None, migrate_hook=None,
                prepare_failure=None, prepare_delay=0, changed_since_prepare=(), gateway_inputs=None, candidate_hook=None,
                index_hook=None, refused=None, rollback=None):
        baseline=index()
        if index_hook: index_hook(baseline)
        state={n:brow.copy() for n,brow in baseline['backend'].items()}
        real_ecs=b.ECS
        physical=lambda:{n:{k:r[k] for k in ('image_uri','task_definition','config_sha256')} for n,r in state.items()}
        objects={c.INDEX_KEY:copy.deepcopy(baseline)}; calls=[]; lease=FakeLease() if lease is None else lease
        events=[] if events is None else events
        # trace (optional) carries every event plus when migrate() returned or raised and when a prepare finished.
        migrating=threading.Event()
        def record(item,traced_only=False):
            if not traced_only: events.append(item)
            if trace is not None: trace.append(item)
        class FakeStore:
            def __init__(self,*args): pass
            def read(self,key,version=None): return copy.deepcopy(objects[key]),{'ETag':'prior','VersionId':'v1'}
            def put(self,key,value,etag=None):
                if '/intent-' in key: record(('intent',value['component']))
                objects[key]=copy.deepcopy(value); return {'ETag':'next','VersionId':'v2'}
        class FakeECS:
            def __init__(self,*args): self.migration_checks=None; self.catalog_checks=None; self.catalog_not_tried=[]
            def snapshot(self): return physical()
            def prepare(self,targets):
                # Beside the migration (off the main thread), the fake records its work once migrate() has started,
                # so the event order stays the same from run to run.
                if threading.current_thread() is not threading.main_thread(): migrating.wait(5)
                record(('prepare',list(targets)))
                if prepare_delay: time.sleep(prepare_delay)
                if prepare_failure is not None: raise prepare_failure
                record(('prepare-done',list(targets)),traced_only=True)
                return {name:{'family':name} for name in targets},len(targets)+1
            def confirm_prepared(self,names):
                record(('confirm',list(names)),traced_only=True)
                if set(names)&set(changed_since_prepare): raise c.ReleaseError('LIVE_DEFINITION_CHANGED_SINCE_PREPARE')
            def register_prepared(self,name,payload):
                assert payload=={'family':name}
                record(('register',name)); return baseline['backend'][name]['task_definition'][:-1]+'2'
            def migrate(self,uri,contract,settings,release_id):
                record(('migrate',None)); migrating.set()
                if migrate_hook: migrate_hook()
                if migration_failure:
                    record(('migrate-raised',None),traced_only=True); raise c.ReleaseError(migration_failure)
                record(('migrate-returned',None),traced_only=True)
                self.migration_checks=({'pending_before':0,'plan_after':'skipped','reason':b.SKIPPED_PLAN_AFTER,'tasks':1}
                    if not pending_before else {'pending_before':pending_before,'plan_after':'ran','tasks':4})
                return baseline['migration_task_definition'][:-1]+'2'
            def load_catalog(self,arn,network,release_id,seeds):
                record(('catalog',list(seeds)))
                assert arn==baseline['migration_task_definition'][:-1]+'2' and network==baseline['migration_network']
                if catalog_aws is not None:
                    # The real catalogue phase against a stand-in for the loader's tasks and logs.
                    real=real_ecs(catalog_aws,lease)
                    try: return real.load_catalog(arn,network,release_id,seeds)
                    finally: self.catalog_checks=real.catalog_checks; self.catalog_not_tried=real.catalog_not_tried
                loaded=[{'kind':kind,'status':'loaded','version':seed['version'],'file_sha256':seed['file_sha256'],
                    'approvals_sha256':'f'*64,'items':1,'replaced':None} for kind,seed in seeds.items()]
                # A failure stops at the last seed: the ones before it were loaded, each in its own transaction.
                self.catalog_checks=loaded[:-1] if catalog_failure else loaded
                if catalog_failure: raise c.ReleaseError(catalog_failure)
            def update(self,name,arn):
                calls.append((name,arn)); state[name]['task_definition']=arn
                state[name]['image_uri']=image(name,'b' if arn.endswith(':2') else 'a')
                if arn.endswith(':2') and failure:
                    if loss: lease.assert_owned=lambda:c.require(False,'LEASE_LOST')
                    raise c.ReleaseError('HEALTH_CHECK_FAILED')
                lease.assert_owned()
            def update_all(self,targets):
                record(('update_all',list(targets)))
                if waves is not None: waves.append(list(targets))
                # The restore of the prior revisions fails: the rollback cannot be confirmed.
                if rollback_failure and targets and not any(arn.endswith(':2') for arn in targets.values()):
                    raise c.ReleaseError(rollback_failure)
                for name,arn in targets.items(): self.update(name,arn)
            def definition(self,arn): return {'containerDefinitions':[{'name':'database-migration','image':image('database-migration')}]}
        # rollback (optional): (release id, its complete.json receipt); the run is then a rollback-mode deploy to it.
        extra={'gateway_inputs':gateway_inputs} if gateway_inputs is not None else {}
        if rollback is not None:
            rollback_id,old=rollback
            objects['production/releases/'+rollback_id+'/complete.json']=copy.deepcopy(old)
            extra['rollback_ref']={'release_id':rollback_id,'version_id':'v1','sha256':c.sha(c.canonical(old))}
        candidate=c.make_candidate(ctx(),list(components),{n:{'image_uri':old['after'][n]['image_uri'] if rollback else image(n,'b'),
            'publication_sha256':'d'*64} for n in components},{'select':'success'},**extra)
        if candidate_hook: candidate=candidate_hook(candidate)
        with tempfile.TemporaryDirectory() as folder:
            root=pathlib.Path(folder); c.atomic_json(root/'release/candidate.json',candidate)
            # The checkout's seed files, which the migration image carries (catalog_seeds reads them).
            (root/'docs/codes').mkdir(parents=True)
            for name,text in (SEED_FILES if seed_files is None else seed_files).items(): (root/'docs/codes'/name).write_text(text)
            env={'EXPECTED_CANDIDATE_SHA256':c.file_sha(root/'release/candidate.json'),
                 'RELEASE_CONFIG_JSON':json.dumps({'account':c.ACCOUNT,'region':c.REGION,'migration_network':baseline['migration_network']})}
            if catalog is not None: env['CATALOG_LOAD']=catalog
            with patch.dict(os.environ,env),patch.multiple(b,ROOT=root,AWS=FakeAWS,Store=FakeStore,
                    ECS=FakeECS,Lease=lambda *args:lease,context=lambda kind:ctx()),patch.object(b,'GitHub',autospec=True) as gh,patch.object(b,'notify') as notify,\
                    contextlib.redirect_stdout(output if output is not None else io.StringIO()):
                gh.return_value.assert_approval.return_value={'reviewer_ids':[9]}
                if catalog is None: os.environ.pop('CATALOG_LOAD',None)
                if alert_failure: notify.side_effect=c.ReleaseError('SNS_DENIED')
                if refused:
                    with self.assertRaisesRegex(c.ReleaseError,refused): b.deploy()
                elif prepare_failure is not None and not migration_failure:
                    with self.assertRaises(type(prepare_failure)): b.deploy()
                elif failure or alert_failure or catalog_failure or migration_failure or rollback_failure or changed_since_prepare:
                    with self.assertRaises(c.ReleaseError): b.deploy()
                else: b.deploy(*(('rollback',rollback[0]) if rollback is not None else ()))
        return baseline,state,objects,calls,lease

    def test_partial_failure_restores_prior_revision_and_inventory(self):
        baseline,state,objects,calls,lease=self.execute(failure=True)
        self.assertEqual(state,baseline['backend']); self.assertTrue(lease.released)
        self.assertEqual(len(calls),2); self.assertEqual(objects[c.INDEX_KEY],baseline)
        self.assertTrue(any(k.endswith('/failed.json') for k in objects))

    def test_lease_loss_prevents_restore_and_keeps_recovery_lock(self):
        baseline,state,objects,calls,lease=self.execute(failure=True,loss=True)
        self.assertFalse(lease.released); self.assertEqual(len(calls),1)
        self.assertEqual(objects[c.INDEX_KEY],baseline)

    def test_success_preserves_unchanged_component_provenance(self):
        baseline,state,objects,calls,lease=self.execute()
        current=objects[c.INDEX_KEY]
        self.assertEqual(current['backend']['identity-api']['source_commit'],'a'*40)
        self.assertEqual(current['backend']['identity-api']['publication_sha256'],'d'*64)
        self.assertEqual(current['backend']['ehr-api'],baseline['backend']['ehr-api'])
        self.assertTrue(lease.released)

    def test_services_roll_out_together_and_the_gateway_after_them(self):
        waves=[]
        baseline,state,objects,calls,lease=self.execute(components=('gateway','ehr-api','identity-api'),waves=waves)
        self.assertEqual(waves,[['identity-api','ehr-api'],['gateway']]); self.assertTrue(lease.released)
        self.assertTrue(all(state[n]['task_definition'].endswith(':2') for n in ('gateway','ehr-api','identity-api')))
        self.assertEqual(state['lab-api'],baseline['backend']['lab-api'])

    def test_a_failed_wave_restores_every_service_it_started(self):
        waves=[]
        baseline,state,objects,calls,lease=self.execute(failure=True,components=('ehr-api','identity-api'),waves=waves)
        self.assertEqual(waves[0],['identity-api','ehr-api']); self.assertEqual(state,baseline['backend'])
        self.assertEqual(waves[-1],['ehr-api','identity-api']); self.assertTrue(lease.released)

    def test_alert_failure_reports_failure_without_rolling_back_healthy_release(self):
        baseline,state,objects,calls,lease=self.execute(alert_failure=True)
        self.assertEqual(len(calls),1); self.assertTrue(lease.released)
        self.assertTrue(objects[c.INDEX_KEY]['backend']['identity-api']['task_definition'].endswith(':2'))

    def test_discovery_requires_current_task_addresses_not_retired_registrations(self):
        aws=FakeAWS();aws.call=lambda *args,**kwargs:{'Instances':[{'Attributes':{'AWS_INSTANCE_IPV4':'10.0.0.9'}}]}
        ecs=b.ECS(aws,FakeLease())
        service={'serviceRegistries':[{'registryArn':'arn:aws:servicediscovery:'+c.REGION+':'+c.ACCOUNT+':service/srv-fixture'}]}
        tasks=[{'attachments':[{'details':[{'name':'privateIPv4Address','value':'10.0.0.8'}]}]}]
        with self.assertRaisesRegex(c.ReleaseError,'DISCOVERY_REGISTRATION_MISSING'):ecs.verify_discovery(service,tasks)
        tasks[0]['attachments'][0]['details'][0]['value']='10.0.0.9'
        ecs.verify_discovery(service,tasks)
        with self.assertRaisesRegex(c.ReleaseError,'NETWORK_ADDRESSES_REQUIRED'):ecs.verify_discovery(service,[{}])

    def test_circuit_breaker_restoring_old_revision_is_not_success(self):
        ecs=b.ECS(FakeAWS(),FakeLease()); old={'taskDefinition':'old','desiredCount':1,'runningCount':0,'pendingCount':1,'deployments':[{'rolloutState':'IN_PROGRESS'}]}
        expected=dict(old,taskDefinition='new'); settled=dict(old,pendingCount=0,deployments=[{'rolloutState':'COMPLETED'}])
        with patch.object(ecs,'service',side_effect=[expected,settled]),patch.object(b.time,'sleep'):
            with self.assertRaisesRegex(c.ReleaseError,'ROLLED_BACK'): ecs.healthy('identity-api','new')

    def test_update_all_starts_every_rollout_before_waiting_for_any(self):
        class RecordingAWS(FakeAWS):
            def __init__(self): self.calls=[]
            def call(self,service,operation,body,mutation=False): self.calls.append((operation,body['service'])); return {}
        aws=RecordingAWS(); ecs=b.ECS(aws,FakeLease()); looks=[]
        answers={'identity-api':[None,('service','definition')],'ehr-api':[('service','definition')]}
        def look(component,expected,seen):
            looks.append(component); return answers[component].pop(0),True
        with patch.object(ecs,'look',side_effect=look),patch.object(b.time,'sleep') as sleep:
            ecs.update_all({'identity-api':'arn:identity:2','ehr-api':'arn:ehr:2'})
        self.assertEqual(aws.calls,[('update-service','hid-production-identity-api'),('update-service','hid-production-ehr-api')])
        self.assertEqual(sorted(looks[:2]),['ehr-api','identity-api']); self.assertEqual(looks[2:],['identity-api'])
        self.assertEqual(sleep.call_count,1)

    def test_update_all_times_out_while_any_rollout_is_unhealthy(self):
        class QuietAWS(FakeAWS):
            def call(self,*args,**kwargs): return {}
        ecs=b.ECS(QuietAWS(),FakeLease())
        clock=iter([0,0,1000])
        with patch.object(ecs,'look',side_effect=lambda component,expected,seen:(None,seen)),patch.object(b.time,'sleep'),\
                patch.object(b.time,'monotonic',side_effect=lambda:next(clock)):
            with self.assertRaisesRegex(c.ReleaseError,'ECS_HEALTH_TIMEOUT'): ecs.update_all({'identity-api':'arn:1'})

    def test_every_sweep_looks_at_every_pending_service_with_one_lease_read(self):
        class QuietAWS(FakeAWS):
            def __init__(self): self.mutations=[]
            def call(self,service,operation,body,mutation=False): self.mutations.append((operation,mutation)); return {}
        lease=FakeLease(); aws=QuietAWS(); ecs=b.ECS(aws,lease); sweeps=[]; lock=threading.Lock()
        # identity-api settles on sweep 1, ehr-api on sweep 2, lab-api on sweep 3.
        settles={'identity-api':1,'ehr-api':2,'lab-api':3}; looked={n:0 for n in settles}
        def look(component,expected,seen):
            with lock:
                looked[component]+=1
                if len(sweeps)<looked[component]: sweeps.append(set())
                sweeps[looked[component]-1].add(component)
            self.assertEqual(expected,'arn:'+component)
            return (('service','definition') if looked[component]>=settles[component] else None),True
        with patch.object(ecs,'look',side_effect=look),patch.object(b.time,'sleep') as sleep:
            ecs.update_all({n:'arn:'+n for n in settles})
        self.assertEqual(sweeps,[{'identity-api','ehr-api','lab-api'},{'ehr-api','lab-api'},{'lab-api'}])
        self.assertEqual(aws.mutations,[('update-service',True)]*3)
        # One lease read before each update-service, then one per sweep (not one per service per sweep).
        self.assertEqual(lease.reads,3+3)
        self.assertEqual([call.args for call in sleep.call_args_list],[(b.ROLLOUT_POLL_SECONDS,)]*2)
        self.assertEqual(b.ROLLOUT_POLL_SECONDS,5)

    def test_a_failing_look_in_a_sweep_fails_the_rollout(self):
        ecs=b.ECS(type('Quiet',(FakeAWS,),{'call':lambda self,*a,**k:{}})(),FakeLease())
        def look(component,expected,seen):
            if component=='ehr-api': raise c.ReleaseError('ECS_ROLLED_BACK_TO_DIFFERENT_REVISION')
            return None,seen
        with patch.object(ecs,'look',side_effect=look),patch.object(b.time,'sleep'):
            with self.assertRaisesRegex(c.ReleaseError,'ECS_ROLLED_BACK_TO_DIFFERENT_REVISION'):
                ecs.update_all({'identity-api':'arn:1','ehr-api':'arn:2','lab-api':'arn:3'})

    def test_log_delivery_delay_does_not_replay_migration(self):
        aws=FakeAWS(); aws.call=lambda *a,**k:{'events':[]}
        ecs=b.ECS(aws,FakeLease())
        with patch.object(aws,'call',side_effect=[c.ReleaseError('AWS_ResourceNotFoundException'),{'events':[]},{'events':[{'message':'0 pending migration(s)'}]}]),patch.object(b.time,'sleep'):
            self.assertEqual(len(ecs.migration_logs('task/id')),1)
        # A split delivery shows the count before every plan line; keep reading until all arrive.
        partial=[{'message':'2 pending migration(s)'},{'message':'0099_a.sql '+'a'*64}]
        with patch.object(aws,'call',side_effect=[{'events':partial},{'events':partial+[{'message':'0100_b.sql '+'b'*64}]}]),patch.object(b.time,'sleep'):
            self.assertEqual(len(ecs.migration_logs('task/id')),3)

    def test_schema_plan_dry_run_apply_and_final_plan_use_distinct_tasks(self):
        task={'family':'hid-staging-database-migration','networkMode':'awsvpc','runtimePlatform':{'cpuArchitecture':'ARM64'},
            'taskRoleArn':'arn:aws:iam::'+c.ACCOUNT+':role/hid-staging-task',
            'executionRoleArn':'arn:aws:iam::'+c.ACCOUNT+':role/hid-staging-exec',
            'containerDefinitions':[{'name':'database-migration','image':image('database-migration')}],
            'taskDefinitionArn':index()['migration_task_definition']}
        starts=[]
        class AWS:
            def call(self,service,operation,args,**kwargs):
                if operation=='register-task-definition': return {'taskDefinition':{**args,'taskDefinitionArn':task['taskDefinitionArn']}}
                if operation=='run-task':
                    starts.append(args); return {'tasks':[{'taskArn':'task/'+str(len(starts))}]}
                if operation=='describe-tasks': return {'tasks':[{'lastStatus':'STOPPED','containers':[{'exitCode':0}]}]}
                if operation=='get-log-events': return {'events':[{'message':'0 pending migration(s)'}] if len(starts)==4 else
                    [{'message':'1 pending migration(s)'},{'message':'0099_add.sql '+('a'*64)}]}
                raise AssertionError(operation)
        ecs=b.ECS(AWS(),FakeLease())
        # The declared role bootstrap file is not a migration the plan reports.
        contract={'changed':True,'files':{'services/ehr-api/database/migrations/0099_add.sql':'a'*64,
            c.RUNTIME_GRANTS:'b'*64}}
        with patch.object(ecs,'definition',return_value=task),patch.object(ecs,'protect_image'):
            ecs.migrate(image('database-migration','b'),contract,{'migration_task_definition':task['taskDefinitionArn'],
                'migration_network':index()['migration_network']},'release')
        self.assertEqual(len({r['clientToken'] for r in starts}),4)
        commands=[r['overrides']['containerOverrides'][0]['command'] for r in starts]
        self.assertEqual(commands,[['scripts/apply-migrations.mjs','--plan'],['scripts/apply-migrations.mjs','--dry-run'],
            ['scripts/apply-migrations.mjs'],['scripts/apply-migrations.mjs','--plan']])
        # A plan whose bytes differ from the declaration, or a declaration that is not reviewed, applies nothing.
        for changed in ({**contract,'files':{**contract['files'],'services/ehr-api/database/migrations/0099_add.sql':'c'*64}},
                        {'changed':False}):
            starts.clear()
            with patch.object(ecs,'definition',return_value=task),patch.object(ecs,'protect_image'):
                with self.assertRaisesRegex(c.ReleaseError,'UNREVIEWED_PENDING_MIGRATIONS'):
                    ecs.migrate(image('database-migration','b'),changed,{'migration_task_definition':task['taskDefinitionArn'],
                        'migration_network':index()['migration_network']},'release')
            self.assertEqual(len(starts),1)

class LiveAWS(FakeAWS):
    """A read-only fake of the 12 live services: every call answers from a fixed per-service table."""
    prefix='arn:aws:ecs:'+c.REGION+':'+c.ACCOUNT

    def __init__(self, broken=(), delay=0.002):
        self.broken, self.delay, self.lock = dict(broken), delay, threading.Lock()
        self.calls=[]; self.inflight=0; self.peak=0

    def task(self, n): return self.prefix+':task-definition/hid-production-'+n+':7'

    def definition(self, n):
        containers=[{'name':n,'image':image(n),'healthCheck':{'command':['CMD','true']},'cpu':256}]
        if n!='gateway': containers.append({'name':'workload-token-agent','image':image('identity-api','e')})
        return {'family':'hid-production-'+n,'networkMode':'awsvpc','runtimePlatform':{'cpuArchitecture':'ARM64'},
            'taskRoleArn':'arn:aws:iam::'+c.ACCOUNT+':role/hid-staging-task',
            'executionRoleArn':'arn:aws:iam::'+c.ACCOUNT+':role/hid-staging-exec','containerDefinitions':containers}

    def answer(self, operation, body):
        if operation=='describe-services':
            n=body['services'][0].removeprefix('hid-production-')
            if self.broken.get(n)=='missing': return {'failures':[{'reason':'MISSING'}],'services':[]}
            return {'services':[{'serviceArn':self.prefix+':service/'+c.CLUSTER+'/hid-production-'+n,'status':'ACTIVE',
                'serviceName':'hid-production-'+n,'taskDefinition':self.task(n),'desiredCount':1,'runningCount':1,
                'pendingCount':0,'deployments':[{'rolloutState':'COMPLETED'}],
                'serviceRegistries':[{'registryArn':'arn:aws:servicediscovery:'+c.REGION+':'+c.ACCOUNT+':service/srv-'+n}],
                'loadBalancers':[{'targetGroupArn':'tg-'+n}]}]}
        if operation=='list-tasks': return {'taskArns':['task/'+body['serviceName']]}
        if operation=='describe-tasks':
            n=body['tasks'][0].removeprefix('task/hid-production-')
            return {'tasks':[{'taskDefinitionArn':self.task(n),'lastStatus':'RUNNING',
                'containers':[{'name':n,'image':image(n),'healthStatus':'HEALTHY'}],
                'attachments':[{'details':[{'name':'privateIPv4Address','value':'10.0.0.'+str(c.COMPONENTS.index(n))}]}]}]}
        if operation=='describe-task-definition':
            return {'taskDefinition':self.definition(body['taskDefinition'].rsplit('/',1)[1].removeprefix('hid-production-').rsplit(':',1)[0])}
        if operation=='list-instances':
            n=body['ServiceId'].removeprefix('srv-')
            return {'Instances':[{'Attributes':{'AWS_INSTANCE_IPV4':'10.0.0.'+str(c.COMPONENTS.index(n))}}]}
        if operation=='describe-target-health':
            n=body['TargetGroupArn'].removeprefix('tg-')
            return {'TargetHealthDescriptions':[{'TargetHealth':{'State':'unhealthy' if self.broken.get(n)=='unhealthy' else 'healthy'}}]}
        raise AssertionError(operation)

    def call(self, service, operation, body=None, mutation=False):
        assert not mutation
        with self.lock:
            self.calls.append(operation); self.inflight+=1; self.peak=max(self.peak,self.inflight)
        try:
            if self.delay: time.sleep(self.delay)
            return self.answer(operation, body)
        finally:
            with self.lock: self.inflight-=1


class ParallelReadTests(unittest.TestCase):
    def serial_snapshot(self, ecs):
        # The controller's previous algorithm: one service after another, through healthy().
        result={}
        for n in c.COMPONENTS:
            service=ecs.service(n)
            service,definition=ecs.healthy(n,service['taskDefinition'],deadline=30)
            container=next(x for x in definition['containerDefinitions'] if x['name']==n)
            result[n]={'image_uri':container['image'],'task_definition':service['taskDefinition'],
                'config_sha256':c.task_config_hash(definition,n)}
        return result

    def test_parallel_snapshot_matches_serial_with_one_describe_and_one_lease_read(self):
        serial_aws=LiveAWS(delay=0); serial=self.serial_snapshot(b.ECS(serial_aws,FakeLease()))
        aws=LiveAWS(); lease=FakeLease(); ecs=b.ECS(aws,lease)
        result=ecs.snapshot()
        self.assertEqual(result,serial); self.assertEqual(list(result),list(c.COMPONENTS))
        self.assertEqual(lease.reads,1)
        # The duplicate describe-services is gone; every other check is still made for all 12 services.
        self.assertEqual(serial_aws.calls.count('describe-services'),24); self.assertEqual(aws.calls.count('describe-services'),12)
        for operation in ('list-tasks','describe-tasks','describe-task-definition','list-instances','describe-target-health'):
            self.assertEqual(aws.calls.count(operation),12,operation)
        self.assertGreater(aws.peak,1); self.assertLessEqual(aws.peak,b.READ_POOL)

    def test_snapshot_fails_when_any_one_service_fails(self):
        for broken,code in (({'support-api':'unhealthy'},'LOAD_BALANCER_NOT_HEALTHY'),({'ocr-api':'missing'},'STAGING_SERVICE_MISSING'),
                            # Two failures: the error is the one of the service first in order, as with a serial snapshot.
                            ({'gateway':'missing','ehr-api':'unhealthy'},'LOAD_BALANCER_NOT_HEALTHY')):
            with self.subTest(broken=broken):
                with self.assertRaisesRegex(c.ReleaseError,code): b.ECS(LiveAWS(broken),FakeLease()).snapshot()
                with self.assertRaisesRegex(c.ReleaseError,code): self.serial_snapshot(b.ECS(LiveAWS(broken,delay=0),FakeLease()))

    def test_snapshot_still_waits_for_an_unsettled_service_then_times_out(self):
        aws=LiveAWS(delay=0); ecs=b.ECS(aws,FakeLease())
        unsettled=lambda component,expected,seen,service=None:(None,True)
        clock=iter([0,0,10,20,30])
        with patch.object(ecs,'look',side_effect=unsettled),patch.object(b.time,'sleep') as sleep,\
                patch.object(b.time,'monotonic',side_effect=lambda:next(clock)):
            with self.assertRaisesRegex(c.ReleaseError,'ECS_HEALTH_TIMEOUT'): ecs.current('identity-api')
        self.assertEqual(sleep.call_count,3)

    def test_snapshot_describes_an_unsettled_service_again_on_each_retry(self):
        # The first describe of identity-api is mid-rollout; the retry must ask ECS again, not reuse that answer.
        class Settling(LiveAWS):
            def answer(self, operation, body):
                result=super().answer(operation,body)
                if operation=='describe-services' and body['services'][0]=='hid-production-identity-api':
                    self.described=getattr(self,'described',0)+1
                    if self.described==1: result['services'][0]['deployments']=[{'rolloutState':'IN_PROGRESS'}]
                return result
        aws=Settling(delay=0); ecs=b.ECS(aws,FakeLease())
        clock=iter(range(0,1000,5))
        with patch.object(b.time,'sleep') as sleep,patch.object(b.time,'monotonic',side_effect=lambda:next(clock)):
            row=ecs.current('identity-api')
        self.assertEqual(aws.described,2); self.assertEqual(sleep.call_count,1)
        self.assertEqual(row['task_definition'],aws.task('identity-api'))
        self.assertEqual(row['image_uri'],image('identity-api'))

    def test_parallel_returns_in_order_and_waits_for_started_work_before_raising(self):
        finished=[]
        def work(n):
            if n==2: raise c.ReleaseError('SECOND')
            time.sleep(0.01); finished.append(n); return n*10
        self.assertEqual(b.parallel(lambda n:n*10,range(9),4),[n*10 for n in range(9)])
        with self.assertRaisesRegex(c.ReleaseError,'SECOND'): b.parallel(work,[0,1,2,3],4)
        self.assertEqual(sorted(finished),[0,1,3])

    def test_prepare_protects_each_image_once_before_any_registration(self):
        aws=LiveAWS(delay=0); lease=FakeLease(); ecs=b.ECS(aws,lease); protected=[]; lock=threading.Lock()
        def protect(component,uri):
            with lock: protected.append((component,uri))
        targets={n:image(n,'b') for n in ('identity-api','ehr-api','lab-api')}
        with patch.object(ecs,'protect_image',side_effect=protect):
            payloads,count=ecs.prepare(targets)
        expected={(n,image(n,'b')) for n in targets}|{(n,image(n)) for n in targets}|{('identity-api',image('identity-api','e'))}
        self.assertEqual(sorted(protected),sorted(expected)); self.assertEqual(count,len(expected))
        self.assertEqual(list(payloads),list(targets))
        for n,payload in payloads.items():
            self.assertEqual(payload,c.task_payload(aws.definition(n),n,targets[n]))
        self.assertNotIn('register-task-definition',aws.calls)
        # A failure protecting any image fails the wave before anything is registered.
        with patch.object(ecs,'protect_image',side_effect=c.ReleaseError('ROLLBACK_IMAGE_UNAVAILABLE')):
            with self.assertRaisesRegex(c.ReleaseError,'ROLLBACK_IMAGE_UNAVAILABLE'): ecs.prepare(targets)

    def test_confirm_prepared_re_reads_each_service_and_requires_the_definition_prepare_read(self):
        class Moving(LiveAWS):
            moved=set()
            def task(self,n): return self.prefix+':task-definition/hid-production-'+n+(':8' if n in self.moved else ':7')
        aws=Moving(delay=0); ecs=b.ECS(aws,FakeLease())
        names=['identity-api','ehr-api','gateway']
        with patch.object(ecs,'protect_image'): ecs.prepare({n:image(n,'b') for n in names})
        before=aws.calls.count('describe-services')
        ecs.confirm_prepared(names)
        # One describe-services per service, reads only; nothing registered.
        self.assertEqual(aws.calls.count('describe-services')-before,len(names))
        self.assertNotIn('register-task-definition',aws.calls)
        aws.moved.add('gateway')
        with self.assertRaisesRegex(c.ReleaseError,'^LIVE_DEFINITION_CHANGED_SINCE_PREPARE$'): ecs.confirm_prepared(names)
        # A service prepare() never read cannot be confirmed.
        with self.assertRaisesRegex(c.ReleaseError,'^LIVE_DEFINITION_CHANGED_SINCE_PREPARE$'): ecs.confirm_prepared(['lab-api'])

    def test_protect_pool_is_small(self):
        self.assertLessEqual(b.PROTECT_POOL,4); self.assertTrue(6<=b.READ_POOL<=8)


GOOD_POLICY={'rules':[{'rulePriority':1,'selection':{'tagStatus':'tagged','tagPrefixList':['retain-'],
    'countType':'imageCountMoreThan','countNumber':9999999},'action':{'type':'expire'}},
    {'rulePriority':2,'selection':{'tagStatus':'untagged','countType':'sinceImagePushed','countUnit':'days','countNumber':14},
     'action':{'type':'expire'}}]}
BAD_POLICIES={
    'no retention rule':{'rules':GOOD_POLICY['rules'][1:]},
    'retention rule not first':{'rules':[dict(GOOD_POLICY['rules'][0],rulePriority=2),dict(GOOD_POLICY['rules'][1],rulePriority=1)]},
    'retention rule by age':{'rules':[{**GOOD_POLICY['rules'][0],'selection':{**GOOD_POLICY['rules'][0]['selection'],
        'countType':'sinceImagePushed'}}]},
    'retention rule too small':{'rules':[{**GOOD_POLICY['rules'][0],'selection':{**GOOD_POLICY['rules'][0]['selection'],
        'countNumber':999999}}]},
    'two retention rules':{'rules':[GOOD_POLICY['rules'][0],dict(GOOD_POLICY['rules'][0],rulePriority=3)]},
}


class RetentionAWS(LiveAWS):
    """LiveAWS plus ECR: lifecycle policies per repository and retention tags per image, recorded per call."""
    def __init__(self, retained=(), policies=None, lost_tags=(), missing=(), **kwargs):
        super().__init__(**kwargs)
        self.tags={uri:{'retain-'+uri.split('@sha256:')[1]} for uri in retained}
        self.policies=policies or {}; self.lost_tags=set(lost_tags); self.missing=set(missing)
        self.ecr=[]; self.wrong_mutation=False

    @staticmethod
    def uri(body):
        digest=body['imageIds'][0]['imageDigest'] if 'imageIds' in body else body['imageDigest']
        return c.ACCOUNT+'.dkr.ecr.'+c.REGION+'.amazonaws.com/'+body['repositoryName']+'@'+digest

    def call(self, service, operation, body=None, mutation=False):
        if service!='ecr': return super().call(service,operation,body,mutation)
        with self.lock:
            if mutation!=(operation=='put-image'): self.wrong_mutation=True
            self.ecr.append((operation,body['repositoryName'],None if operation=='get-lifecycle-policy' else self.uri(body)))
            if operation=='get-lifecycle-policy':
                return {'lifecyclePolicyText':json.dumps(self.policies.get(body['repositoryName'],GOOD_POLICY))}
            uri=self.uri(body)
            if operation=='describe-images':
                return {'imageDetails':[] if uri in self.missing else [{'imageTags':sorted(self.tags.get(uri,()))}]}
            if operation=='batch-get-image': return {'images':[{'imageManifest':'{"manifest":"'+uri+'"}'}]}
            if operation=='put-image':
                assert body['imageTag']=='retain-'+uri.split('@sha256:')[1] and body['imageManifest']=='{"manifest":"'+uri+'"}'
                if uri not in self.lost_tags: self.tags.setdefault(uri,set()).add(body['imageTag'])
                return {}
        raise AssertionError(operation)

    def per_image(self, uri): return [op for op,_,found in self.ecr if found==uri]
    def policy_reads(self, repository): return sum(1 for op,repo,_ in self.ecr if op=='get-lifecycle-policy' and repo==repository)


class RetentionTests(unittest.TestCase):
    """Item 1: each repository's lifecycle policy is checked once per release, with the same rule; an image whose first
    describe-images already shows its retain- tag needs no second read; every other image keeps the full sequence."""
    REPOSITORIES=sorted({'staging/hid/'+n for n in c.COMPONENTS})

    def release_images(self):
        # A full release as the controller protects it: the migration image (migrate), then every service's new and
        # current image and the token agent's image (the services wave and the gateway wave).
        new={n:image(n,'b') for n in c.COMPONENTS}; current={n:image(n) for n in c.COMPONENTS}
        return new,current,image('identity-api','e'),image('database-migration','f')

    def test_each_repository_policy_is_read_once_and_a_retained_image_costs_one_read(self):
        new,current,agent,migration=self.release_images()
        # The current images and the token agent were retained by earlier releases; this release's images were not.
        aws=RetentionAWS(retained=[*current.values(),agent],delay=0.001); lease=FakeLease(); ecs=b.ECS(aws,lease)
        ecs.protect_image('database-migration',migration)
        services={n:new[n] for n in c.COMPONENTS if n!='gateway'}
        _,services_count=ecs.prepare(services); _,gateway_count=ecs.prepare({'gateway':new['gateway']})
        self.assertEqual((services_count,gateway_count),(2*len(services)+1,2))
        self.assertFalse(aws.wrong_mutation)
        # One policy read per repository for the whole release (12 repositories; the migration image shares ehr-api's).
        for repository in self.REPOSITORIES: self.assertEqual(aws.policy_reads(repository),1,repository)
        self.assertEqual(sum(1 for op,_,_ in aws.ecr if op=='get-lifecycle-policy'),12)
        # Already retained: the one describe-images is the readback. Not yet retained: read, copy, tag, read back.
        for uri in [*current.values(),agent]: self.assertEqual(aws.per_image(uri),['describe-images'],uri)
        for uri in [*new.values(),migration]:
            self.assertEqual(aws.per_image(uri),['describe-images','batch-get-image','put-image','describe-images'],uri)
            self.assertIn('retain-'+uri.split('@sha256:')[1],aws.tags[uri])
        # A lease read before every put-image, as before; nothing was registered.
        self.assertEqual(lease.reads,len(new)+1)
        self.assertNotIn('register-task-definition',aws.calls)

    def test_a_policy_read_is_shared_by_images_protected_side_by_side(self):
        # Many images of one repository protected at once still read its policy once.
        uris=[image('identity-api',d) for d in '0123456789abcdef']
        aws=RetentionAWS(delay=0.002); ecs=b.ECS(aws,FakeLease())
        b.parallel(lambda uri:ecs.protect_image('identity-api',uri),uris,b.PROTECT_POOL)
        self.assertEqual(aws.policy_reads('staging/hid/identity-api'),1)
        self.assertTrue(all(aws.per_image(u)==['describe-images','batch-get-image','put-image','describe-images'] for u in uris))

    def test_a_bad_retention_policy_still_fails_for_any_repository(self):
        for name,policy in BAD_POLICIES.items():
            for component in (*c.COMPONENTS,'database-migration'):
                with self.subTest(policy=name,component=component):
                    repository='staging/hid/'+('ehr-api' if component=='database-migration' else component)
                    other='lab-api' if component!='lab-api' else 'ocr-api'
                    aws=RetentionAWS(retained=[image(component)],policies={repository:policy},delay=0)
                    ecs=b.ECS(aws,FakeLease())
                    # Another repository's good policy, already checked in this release, does not carry over.
                    ecs.protect_image(other,image(other,'b'))
                    for uri in (image(component,'b'),image(component)):
                        with self.assertRaisesRegex(c.ReleaseError,'^ROLLBACK_RETENTION_POLICY_REQUIRED$'):
                            ecs.protect_image(component,uri)
                    # A failed check is not remembered: each image asks again, and none is read, copied or tagged.
                    self.assertEqual(aws.policy_reads(repository),2)
                    self.assertFalse([op for op,repo,_ in aws.ecr if repo==repository and op!='get-lifecycle-policy'])

    def test_a_bad_policy_fails_the_whole_wave_before_any_registration(self):
        new,current,agent,_=self.release_images()
        for repository in self.REPOSITORIES:
            with self.subTest(repository=repository):
                aws=RetentionAWS(retained=[*current.values(),agent],policies={repository:BAD_POLICIES['no retention rule']},delay=0)
                ecs=b.ECS(aws,FakeLease())
                with self.assertRaisesRegex(c.ReleaseError,'ROLLBACK_RETENTION_POLICY_REQUIRED'):
                    ecs.prepare({n:new[n] for n in c.COMPONENTS if n!='gateway'})
                    ecs.prepare({'gateway':new['gateway']})
                self.assertNotIn('register-task-definition',aws.calls)

    def test_the_tag_must_still_be_read_back_after_tagging(self):
        uri=image('ehr-api','b')
        # put-image answered but the tag is not there on the second read.
        aws=RetentionAWS(lost_tags=[uri],delay=0); ecs=b.ECS(aws,FakeLease())
        with self.assertRaisesRegex(c.ReleaseError,'IMAGE_RETENTION_READBACK_FAILED'): ecs.protect_image('ehr-api',uri)
        self.assertEqual(aws.per_image(uri),['describe-images','batch-get-image','put-image','describe-images'])
        # An image ECR does not hold is refused before anything is copied or tagged.
        aws=RetentionAWS(missing=[uri],delay=0); ecs=b.ECS(aws,FakeLease())
        with self.assertRaisesRegex(c.ReleaseError,'ROLLBACK_IMAGE_UNAVAILABLE'): ecs.protect_image('ehr-api',uri)
        self.assertEqual(aws.per_image(uri),['describe-images'])
        # Only an exact retain-<digest> tag counts as retained: another image's tag is not this image's readback.
        aws=RetentionAWS(delay=0); aws.tags[uri]={'retain-'+'c'*64,'latest'}; ecs=b.ECS(aws,FakeLease())
        ecs.protect_image('ehr-api',uri)
        self.assertEqual(aws.per_image(uri),['describe-images','batch-get-image','put-image','describe-images'])


class ReleaseOverlapTests(unittest.TestCase):
    """Item 1: both waves are prepared (reads and image retention only) beside the migration plan task. Nothing is
    registered, recorded as intent or updated until migrate() has returned; a failed migration registers nothing."""
    execute=BackendControllerTests.execute
    RELEASE=('gateway','ehr-api','identity-api','database-migration')
    MUTATIONS=('register','intent','update_all')

    def wait_for(self, trace, count, kind='prepare-done', seconds=5):
        end=time.monotonic()+seconds
        while time.monotonic()<end and sum(1 for t in trace if t[0]==kind)<count: time.sleep(0.005)

    def test_both_waves_are_prepared_while_the_migration_runs(self):
        trace=[]; during=[]
        def migration_running():
            # The plan task is still running: let both waves' preparation finish now, then look.
            self.wait_for(trace,2); during.append(list(trace))
        events=[]
        self.execute(components=self.RELEASE,events=events,trace=trace,migrate_hook=migration_running)
        self.assertIn(('prepare-done',['identity-api','ehr-api']),during[0])
        self.assertIn(('prepare-done',['gateway']),during[0])
        self.assertFalse([t for t in during[0] if t[0] in self.MUTATIONS])
        returned=trace.index(('migrate-returned',None))
        self.assertFalse([t for t in trace[:returned] if t[0] in self.MUTATIONS])
        # The prepared payloads are used as they are: nothing is prepared again after the migration.
        self.assertEqual(events[3:],[('register','identity-api'),('intent','identity-api'),('register','ehr-api'),
            ('intent','ehr-api'),('update_all',['identity-api','ehr-api']),('register','gateway'),('intent','gateway'),
            ('update_all',['gateway'])])

    def test_a_failed_migration_registers_nothing_and_waits_for_the_preparation(self):
        trace=[]
        class TraceLease(FakeLease):
            def release(self,reconciled=True): trace.append(('release',reconciled)); super().release(reconciled)
        lease=TraceLease(); events=[]
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,trace=trace,lease=lease,
            migration_failure='MIGRATION_FAILED',prepare_delay=0.05)
        self.assertFalse([t for t in events if t[0] in ('register','intent')]); self.assertEqual(calls,[])
        self.assertEqual([t for t in events if t[0]=='update_all'],[('update_all',[])])
        self.assertEqual(state,baseline['backend']); self.assertEqual(objects[c.INDEX_KEY],baseline)
        self.assertEqual(next(v for k,v in objects.items() if k.endswith('/failed.json'))['error_code'],'MIGRATION_FAILED')
        # The preparation beside the migration finished (and was discarded) before the lease was given up.
        released=trace.index(('release',True))
        self.assertEqual([t for t in trace[:released] if t[0]=='prepare-done'],
            [('prepare-done',['identity-api','ehr-api']),('prepare-done',['gateway'])])
        self.assertTrue(lease.released)

    def test_a_preparation_error_fails_the_release_before_any_service_changes(self):
        for error,code in ((c.ReleaseError('ROLLBACK_RETENTION_POLICY_REQUIRED'),'ROLLBACK_RETENTION_POLICY_REQUIRED'),
                           (RuntimeError('thread failed'),'CONTROLLER_FAILED')):
            with self.subTest(code=code):
                trace=[]; events=[]
                baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,trace=trace,
                    prepare_failure=error,catalog='medicine')
                # The migration ran to its end; the error surfaces once it returned, like a prepare failure today,
                # and the catalogue phase (which would only follow a release that can go on) is not started.
                self.assertIn(('migrate-returned',None),trace)
                self.assertNotIn(('catalog',['medicine']),events)
                self.assertFalse([t for t in events if t[0] in ('register','intent')]); self.assertEqual(calls,[])
                self.assertEqual([t for t in events if t[0]=='update_all'],[('update_all',[])])
                # The index keeps every service as it was and, as after any failure once the migration ran, pins
                # the migration definition this release registered.
                self.assertEqual(state,baseline['backend']); self.assertEqual(objects[c.INDEX_KEY]['backend'],baseline['backend'])
                self.assertEqual(objects[c.INDEX_KEY]['migration_task_definition'],baseline['migration_task_definition'][:-1]+'2')
                self.assertEqual(next(v for k,v in objects.items() if k.endswith('/failed.json'))['error_code'],code)
                self.assertTrue(lease.released)

    def test_a_preparation_error_behind_a_failed_migration_is_logged_and_the_migration_error_raised(self):
        for error,code in ((c.ReleaseError('ROLLBACK_RETENTION_POLICY_REQUIRED'),'ROLLBACK_RETENTION_POLICY_REQUIRED'),
                           (RuntimeError('thread failed'),'CONTROLLER_FAILED')):
            with self.subTest(code=code):
                output=io.StringIO(); events=[]
                baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,output=output,
                    migration_failure='MIGRATION_FAILED',prepare_failure=error)
                lines=[json.loads(line) for line in output.getvalue().splitlines() if line.startswith('{')]
                logged=[line for line in lines if 'preparation_error' in line]
                self.assertEqual(len(logged),1)
                self.assertEqual(set(logged[0]),{'release_id','preparation_error'})
                self.assertEqual(logged[0]['preparation_error'],code); self.assertTrue(logged[0]['release_id'])
                # What is raised and recorded does not change: the migration's error, nothing registered.
                self.assertEqual(next(v for k,v in objects.items() if k.endswith('/failed.json'))['error_code'],'MIGRATION_FAILED')
                self.assertFalse([t for t in events if t[0] in ('register','intent')]); self.assertEqual(calls,[])
                self.assertEqual(state,baseline['backend'])

    def test_a_failed_migration_alone_logs_no_preparation_error(self):
        output=io.StringIO()
        self.execute(components=self.RELEASE,output=output,migration_failure='MIGRATION_FAILED')
        self.assertNotIn('preparation_error',output.getvalue())

    def test_each_wave_prepared_beside_the_migration_is_confirmed_live_just_before_it_registers(self):
        trace=[]
        self.execute(components=self.RELEASE,trace=trace)
        mutations=[t for t in trace if t[0] in ('confirm','register','update_all')]
        self.assertEqual(mutations,[('confirm',['identity-api','ehr-api']),('register','identity-api'),('register','ehr-api'),
            ('update_all',['identity-api','ehr-api']),('confirm',['gateway']),('register','gateway'),('update_all',['gateway'])])
        # Without the migration each wave is prepared just before it registers, so there is nothing to confirm.
        trace=[]
        self.execute(components=('gateway','ehr-api','identity-api'),trace=trace)
        self.assertNotIn('confirm',[t[0] for t in trace])

    def test_a_live_definition_changed_during_the_migration_fails_before_that_wave_registers(self):
        events=[]
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,changed_since_prepare=('gateway',))
        # The services wave went out; the gateway was never registered, and the services were restored.
        self.assertIn(('update_all',['identity-api','ehr-api']),events)
        self.assertNotIn(('register','gateway'),events); self.assertNotIn(('intent','gateway'),events)
        self.assertEqual(state,baseline['backend']); self.assertEqual(objects[c.INDEX_KEY]['backend'],baseline['backend'])
        self.assertEqual(next(v for k,v in objects.items() if k.endswith('/failed.json'))['error_code'],
            'LIVE_DEFINITION_CHANGED_SINCE_PREPARE')
        events=[]
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,
            changed_since_prepare=('identity-api',))
        self.assertFalse([t for t in events if t[0] in ('register','intent')]); self.assertEqual(calls,[])

    def test_without_the_migration_each_wave_is_prepared_just_before_it_registers(self):
        events=[]
        self.execute(components=('gateway','ehr-api','identity-api'),events=events)
        self.assertEqual(events,[('prepare',['identity-api','ehr-api']),('register','identity-api'),('intent','identity-api'),
            ('register','ehr-api'),('intent','ehr-api'),('update_all',['identity-api','ehr-api']),
            ('prepare',['gateway']),('register','gateway'),('intent','gateway'),('update_all',['gateway'])])


class GatewayWaveTests(unittest.TestCase):
    """Item 2 (owner, 17 Dec 2026): when the approved candidate says the gateway's own inputs (gateway/** and the gateway
    VEX) are unchanged since the diffed base, the gateway rolls out in the services wave with every gate it had; when
    they changed, or on any doubt, it keeps today's sequential wave after the services."""
    execute=BackendControllerTests.execute
    # The fixture index records 'c'*40 as every component's source commit: the live gateway was built from the base.
    UNCHANGED={'gateway_inputs_changed':False,'gateway_inputs_base':'c'*40}
    CHANGED={'gateway_inputs_changed':True,'gateway_inputs_base':'e'*40}
    SERVICES=('gateway','ehr-api','identity-api')
    MUTATIONS=('register','intent','update_all')

    def test_unchanged_gateway_config_rolls_out_in_the_services_wave_with_the_same_gates(self):
        waves=[]; events=[]; output=io.StringIO()
        baseline,state,objects,calls,lease=self.execute(components=self.SERVICES,waves=waves,events=events,output=output,
            gateway_inputs=self.UNCHANGED)
        self.assertEqual(waves,[['identity-api','ehr-api','gateway']])
        # Prepared (reads, image retention) with the wave, then registered with an intent record before any update.
        self.assertEqual(events,[('prepare',['identity-api','ehr-api','gateway']),('register','identity-api'),
            ('intent','identity-api'),('register','ehr-api'),('intent','ehr-api'),('register','gateway'),('intent','gateway'),
            ('update_all',['identity-api','ehr-api','gateway'])])
        self.assertTrue(all(state[n]['task_definition'].endswith(':2') and state[n]['image_uri']==image(n,'b')
                            for n in self.SERVICES))
        current=objects[c.INDEX_KEY]
        self.assertEqual(current['backend']['gateway']['source_commit'],'a'*40)
        self.assertEqual(current['backend']['gateway']['publication_sha256'],'d'*64)
        receipt=next(v for k,v in objects.items() if k.endswith('/complete.json'))
        self.assertIs(receipt['candidate']['gateway_inputs_changed'],False)
        self.assertEqual(receipt['after']['gateway']['task_definition'],state['gateway']['task_definition'])
        self.assertTrue(lease.released)
        names=[DeployPhaseTests.LINE.match(line).group(1) for line in output.getvalue().splitlines() if line.startswith('deploy-phase ')]
        self.assertNotIn('register-gateway',names); self.assertNotIn('rollout-gateway',names)
        self.assertRegex(output.getvalue(),r' phase=register-services .* gateway=1 images=4 services=3\n')

    def test_unchanged_gateway_config_beside_the_migration_is_prepared_and_confirmed_with_the_services(self):
        trace=[]; events=[]
        self.execute(components=ReleaseOverlapTests.RELEASE,trace=trace,events=events,gateway_inputs=self.UNCHANGED)
        returned=trace.index(('migrate-returned',None))
        self.assertIn(('prepare-done',['identity-api','ehr-api','gateway']),trace)
        self.assertFalse([t for t in trace[:returned] if t[0] in self.MUTATIONS])
        self.assertEqual([t for t in trace if t[0] in ('confirm','register','update_all')],
            [('confirm',['identity-api','ehr-api','gateway']),('register','identity-api'),('register','ehr-api'),
             ('register','gateway'),('update_all',['identity-api','ehr-api','gateway'])])
        # A gateway definition changed outside the release during the migration still fails before anything registers.
        events=[]
        baseline,state,objects,calls,lease=self.execute(components=ReleaseOverlapTests.RELEASE,events=events,
            changed_since_prepare=('gateway',),gateway_inputs=self.UNCHANGED)
        self.assertFalse([t for t in events if t[0] in ('register','intent')]); self.assertEqual(calls,[])
        self.assertEqual(state,baseline['backend'])
        self.assertEqual(next(v for k,v in objects.items() if k.endswith('/failed.json'))['error_code'],
            'LIVE_DEFINITION_CHANGED_SINCE_PREPARE')

    def test_a_failure_in_the_joint_wave_restores_the_gateway_with_the_services(self):
        waves=[]
        baseline,state,objects,calls,lease=self.execute(failure=True,components=self.SERVICES,waves=waves,
            gateway_inputs=self.UNCHANGED)
        self.assertEqual(waves[0],['identity-api','ehr-api','gateway'])
        self.assertEqual(waves[-1],['gateway','ehr-api','identity-api'])
        self.assertEqual(state,baseline['backend']); self.assertEqual(objects[c.INDEX_KEY]['backend'],baseline['backend'])
        self.assertTrue(lease.released)

    def test_changed_gateway_config_keeps_the_sequential_gateway_wave(self):
        for inputs in (self.CHANGED,None):
            with self.subTest(inputs=inputs):
                waves=[]; events=[]; output=io.StringIO()
                self.execute(components=self.SERVICES,waves=waves,events=events,output=output,gateway_inputs=inputs)
                self.assertEqual(waves,[['identity-api','ehr-api'],['gateway']])
                self.assertEqual(events,[('prepare',['identity-api','ehr-api']),('register','identity-api'),('intent','identity-api'),
                    ('register','ehr-api'),('intent','ehr-api'),('update_all',['identity-api','ehr-api']),
                    ('prepare',['gateway']),('register','gateway'),('intent','gateway'),('update_all',['gateway'])])
                self.assertIn(' phase=register-gateway ',output.getvalue()); self.assertNotIn('gateway=1',output.getvalue())

    def test_an_index_without_the_gateways_source_commit_keeps_the_sequential_wave(self):
        def drop(value): del value['backend']['gateway']['source_commit']
        def malformed(value): value['backend']['gateway']['source_commit']='not-a-commit'
        for hook in (drop,malformed):
            with self.subTest(hook=hook.__name__):
                waves=[]
                self.execute(components=self.SERVICES,waves=waves,gateway_inputs=self.UNCHANGED,index_hook=hook)
                self.assertEqual(waves,[['identity-api','ehr-api'],['gateway']])

    def test_a_live_gateway_built_from_another_commit_keeps_the_sequential_wave(self):
        # The candidate proved gateway/** and the VEX unchanged since its base, but the index says the live gateway was
        # built from another commit (an older release, a rollback): its config may differ, so it keeps its own wave.
        def other(value): value['backend']['gateway']['source_commit']='e'*40
        waves=[]
        self.execute(components=self.SERVICES,waves=waves,gateway_inputs=self.UNCHANGED,index_hook=other)
        self.assertEqual(waves,[['identity-api','ehr-api'],['gateway']])

    def test_after_a_rollback_an_unchanged_candidate_keeps_the_sequential_wave(self):
        # Release P (gateway built and deployed from P = ctx's 'a'*40), then a rollback to an older healthy release whose
        # gateway was built from 'f'*40, then a push whose select/candidate diff from releasedBase = P finds no gateway
        # change. The live gateway is the rolled-back one, so the gateway keeps its own wave.
        released={'gateway_inputs_changed':False,'gateway_inputs_base':'a'*40}
        def start_from(value):
            def hook(index_value): index_value.clear(); index_value.update(copy.deepcopy(value))
            return hook
        _,_,objects,_,_=self.execute(components=self.SERVICES,gateway_inputs=self.CHANGED)
        after_p=objects[c.INDEX_KEY]
        self.assertEqual(after_p['backend']['gateway']['source_commit'],'a'*40)
        # Control: straight after P, the same candidate puts the gateway in the services wave.
        waves=[]
        self.execute(components=self.SERVICES,waves=waves,gateway_inputs=released,index_hook=start_from(after_p))
        self.assertEqual(waves,[['identity-api','ehr-api','gateway']])
        old={'schema':'hid.release-receipt/v1','kind':'backend','status':'success',
             'after':{n:dict(row,image_uri=image(n,'b'),source_commit='f'*40) for n,row in after_p['backend'].items()}}
        _,_,objects,_,_=self.execute(components=c.COMPONENTS,rollback=('backend-41-1-'+'0'*16,old),index_hook=start_from(after_p))
        rolled_back=objects[c.INDEX_KEY]
        self.assertEqual(rolled_back['backend']['gateway']['source_commit'],'f'*40)
        waves=[]
        self.execute(components=self.SERVICES,waves=waves,gateway_inputs=released,index_hook=start_from(rolled_back))
        self.assertEqual(waves,[['identity-api','ehr-api'],['gateway']])

    def test_a_rollback_keeps_the_sequential_wave_even_if_its_candidate_said_unchanged(self):
        # The validator refuses an unchanged decision on a rollback; the deploy does not rely on that alone.
        old={'schema':'hid.release-receipt/v1','kind':'backend','status':'success',
             'after':{n:dict(row,image_uri=image(n,'b')) for n,row in index()['backend'].items()}}
        waves=[]
        with patch.object(c,'gateway_decision',lambda candidate:candidate['gateway_inputs_changed']):
            _,_,objects,_,_=self.execute(components=c.COMPONENTS,waves=waves,gateway_inputs=self.UNCHANGED,
                                         rollback=('backend-41-1-'+'0'*16,old))
        receipt=next(v for k,v in objects.items() if k.endswith('/complete.json') and v.get('candidate'))
        self.assertEqual(receipt['candidate']['operation'],'rollback')
        self.assertIs(receipt['candidate']['gateway_inputs_changed'],False)
        self.assertEqual(waves[-1],['gateway']); self.assertNotIn('gateway',waves[0])

    def test_a_release_without_the_gateway_is_unchanged(self):
        waves=[]
        self.execute(components=('ehr-api','identity-api'),waves=waves,gateway_inputs=self.UNCHANGED)
        self.assertEqual(waves,[['identity-api','ehr-api']])

    def test_a_candidate_without_a_valid_gateway_decision_is_refused_before_approval(self):
        def rehash(value):
            body={k:v for k,v in value.items() if k!='release_id'}
            return dict(body,release_id=value['release_id'][:-16]+c.sha(c.canonical(body))[:16])
        hooks={'missing':lambda v:rehash({k:x for k,x in v.items() if k!='gateway_inputs_changed'}),
               'string':lambda v:rehash(dict(v,gateway_inputs_changed='false')),
               'no base':lambda v:rehash(dict(v,gateway_inputs_base=None)),
               'edited after hashing':lambda v:dict(v,gateway_inputs_changed=False)}
        for name,hook in hooks.items():
            with self.subTest(name=name):
                events=[]
                baseline,state,objects,calls,lease=self.execute(components=self.SERVICES,events=events,
                    gateway_inputs=self.UNCHANGED if name!='edited after hashing' else self.CHANGED,candidate_hook=hook,
                    refused='GATEWAY_INPUTS_DECISION|CANDIDATE_CONTENT_CHANGED')
                self.assertEqual(events,[]); self.assertEqual(calls,[]); self.assertIsNone(lease.released)
                self.assertEqual(objects,{c.INDEX_KEY:baseline})


class GatewayDecisionTests(unittest.TestCase):
    """The candidate job re-checks the select job's gateway decision against its own full-history checkout."""
    def repo(self):
        folder=tempfile.TemporaryDirectory(); self.addCleanup(folder.cleanup); root=pathlib.Path(folder.name)
        git=lambda *a: c.git('-c','user.name=t','-c','user.email=t@example.invalid',*a,cwd=root)
        git('init','-q')
        for name,text in (('gateway/nginx.conf.template','server {}\n'),(b.GATEWAY_VEX,'{}\n'),
                          ('services/ehr-api/src/a.ts','1\n'),('docs/a.md','a\n')):
            (root/name).parent.mkdir(parents=True,exist_ok=True); (root/name).write_text(text)
        git('add','.'); git('commit','-qm','base')
        return root,git,git('rev-parse','HEAD')

    def commit(self, root, git, name, text='changed\n'):
        (root/name).parent.mkdir(parents=True,exist_ok=True); (root/name).write_text(text)
        git('add','--',name); git('commit','-qm','change')

    def decide(self, root, changed, base):
        env={k:v for k,v in (('GATEWAY_INPUTS_CHANGED',changed),('GATEWAY_INPUTS_BASE',base)) if v is not None}
        return b.gateway_inputs(env,root)

    def test_unchanged_gateway_inputs_are_confirmed_against_the_select_jobs_base(self):
        root,git,base=self.repo()
        self.commit(root,git,'services/ehr-api/src/a.ts'); self.commit(root,git,'docs/a.md')
        self.assertEqual(self.decide(root,'false',base),{'gateway_inputs_changed':False,'gateway_inputs_base':base})
        # An empty diff is no change either.
        self.assertEqual(self.decide(root,'false',git('rev-parse','HEAD'))['gateway_inputs_changed'],False)

    def test_any_change_to_the_gateway_or_its_vex_keeps_the_sequential_wave(self):
        for name in ('gateway/nginx.conf.template','gateway/new-route.conf',b.GATEWAY_VEX):
            with self.subTest(name=name):
                root,git,base=self.repo(); self.commit(root,git,name)
                self.assertEqual(self.decide(root,'false',base),{'gateway_inputs_changed':True,'gateway_inputs_base':None})
        # A file moved out of gateway/ changes the gateway's inputs too (renames report both paths).
        root,git,base=self.repo(); git('mv','gateway/nginx.conf.template','docs/nginx.conf.template'); git('commit','-qm','move')
        self.assertIs(self.decide(root,'false',base)['gateway_inputs_changed'],True)
        # Paths that only look like the gateway's are not its inputs.
        for name in ('services/gateway/a.ts','gatewayx/a','security/gateway-runtime.vex.json.md','docs/gateway/a.md'):
            with self.subTest(name=name):
                root,git,base=self.repo(); self.commit(root,git,name)
                self.assertIs(self.decide(root,'false',base)['gateway_inputs_changed'],False)

    def test_any_doubt_keeps_the_sequential_wave(self):
        root,git,base=self.repo(); self.commit(root,git,'docs/a.md')
        sequential={'gateway_inputs_changed':True,'gateway_inputs_base':None}
        # Only the exact answer "false" from the select job, with a usable base, is checked further.
        for changed in (None,'','true','False','FALSE','0','no',' false','false\n'):
            with self.subTest(changed=changed): self.assertEqual(self.decide(root,changed,base),sequential)
        # A missing, malformed, all-zero or unknown base, or one that is not an ancestor of HEAD.
        unrelated=git('commit-tree','HEAD^{tree}','-m','unrelated root')
        for bad in (None,'','0'*40,'abc',base.upper(),base+'\n',base[:39],'f'*40,unrelated):
            with self.subTest(base=bad): self.assertEqual(self.decide(root,'false',bad),sequential)
        # A git failure (not a repository).
        with tempfile.TemporaryDirectory() as empty:
            self.assertEqual(b.gateway_inputs({'GATEWAY_INPUTS_CHANGED':'false','GATEWAY_INPUTS_BASE':base},pathlib.Path(empty)),
                             sequential)

    def test_the_candidate_records_the_checked_decision(self):
        root,git,base=self.repo(); self.commit(root,git,'services/ehr-api/src/a.ts')
        head=git('rev-parse','HEAD')
        evidence=root/'release-evidence/production-digest-gateway/gateway'; evidence.mkdir(parents=True)
        for name in ('sbom.spdx.json','grype.json','grype.raw.json'): (evidence/name).write_text(name)
        receipt={'component':'gateway','source_commit':head,'run_id':'42','run_attempt':'1',
            'image_uri':image('gateway','b'),'digest':'sha256:'+'b'*64,'architecture':'arm64','os':'linux',
            'high_critical_findings':0,'deployment_authorized':False,'assessment_sha256':None,'vex_sha256':None,
            **{key:c.file_sha(evidence/name) for key,name in (('sbom_sha256','sbom.spdx.json'),('scan_sha256','grype.json'),
                                                             ('raw_scan_sha256','grype.raw.json'))}}
        (evidence/'publication.json').write_text(json.dumps(receipt))
        def make(changed, base):
            env={'SELECTED_COMPONENTS':json.dumps({'component':['gateway']}),'BASE_SHA':base,
                 'GATEWAY_INPUTS_CHANGED':changed,'GATEWAY_INPUTS_BASE':base}
            with patch.dict(os.environ,env),patch.object(b,'ROOT',root),patch.object(b,'context',lambda kind:dict(ctx(),source_commit=head)):
                os.environ.pop('GITHUB_OUTPUT',None); os.environ.pop('GITHUB_STEP_SUMMARY',None)
                with contextlib.redirect_stdout(io.StringIO()): b.candidate()
            value=json.loads((root/'release/candidate.json').read_text())
            c.validate_candidate(value,dict(ctx(),source_commit=head))
            return value
        value=make('false',base)
        self.assertIs(value['gateway_inputs_changed'],False); self.assertEqual(value['gateway_inputs_base'],base)
        self.assertIs(make('true',base)['gateway_inputs_changed'],True)
        # The select job said unchanged but the gateway changed since its base: the candidate keeps the sequential wave.
        self.commit(root,git,'gateway/nginx.conf.template'); head=git('rev-parse','HEAD')
        receipt['source_commit']=head; (evidence/'publication.json').write_text(json.dumps(receipt))
        value=make('false',base)
        self.assertIs(value['gateway_inputs_changed'],True); self.assertIsNone(value['gateway_inputs_base'])


class MigrationPlanTests(unittest.TestCase):
    def migrate(self, pending_before):
        task={'family':'hid-staging-database-migration','networkMode':'awsvpc','runtimePlatform':{'cpuArchitecture':'ARM64'},
            'taskRoleArn':'arn:aws:iam::'+c.ACCOUNT+':role/hid-staging-task',
            'executionRoleArn':'arn:aws:iam::'+c.ACCOUNT+':role/hid-staging-exec',
            'containerDefinitions':[{'name':'database-migration','image':image('database-migration')}],
            'taskDefinitionArn':index()['migration_task_definition']}
        starts=[]
        class AWS:
            def call(self,service,operation,args,**kwargs):
                if operation=='register-task-definition': return {'taskDefinition':{**args,'taskDefinitionArn':task['taskDefinitionArn']}}
                if operation=='run-task':
                    starts.append(args['overrides']['containerOverrides'][0]['command']); return {'tasks':[{'taskArn':'task/'+str(len(starts))}]}
                if operation=='describe-tasks': return {'tasks':[{'lastStatus':'STOPPED','containers':[{'exitCode':0}]}]}
                if operation=='get-log-events':
                    if len(starts)==1 and pending_before: return {'events':[{'message':'1 pending migration(s)'},{'message':'0099_add.sql '+'a'*64}]}
                    return {'events':[{'message':'0 pending migration(s)'}]}
                raise AssertionError(operation)
        ecs=b.ECS(AWS(),FakeLease())
        contract={'changed':True,'files':{'services/ehr-api/database/migrations/0099_add.sql':'a'*64}}
        with patch.object(ecs,'definition',return_value=task),patch.object(ecs,'protect_image'):
            ecs.migrate(image('database-migration','b'),contract,{'migration_task_definition':task['taskDefinitionArn'],
                'migration_network':index()['migration_network']},'release')
        return starts,ecs.migration_checks

    def test_plan_after_is_skipped_only_when_plan_before_found_nothing_pending(self):
        starts,checks=self.migrate(0)
        self.assertEqual(starts,[['scripts/apply-migrations.mjs','--plan']])
        self.assertEqual(checks,{'pending_before':0,'plan_after':'skipped','reason':'PLAN_BEFORE_FOUND_ZERO_PENDING','tasks':1})
        starts,checks=self.migrate(1)
        self.assertEqual(starts[-1],['scripts/apply-migrations.mjs','--plan']); self.assertEqual(len(starts),4)
        self.assertEqual(checks,{'pending_before':1,'plan_after':'ran','tasks':4})


class DeployPhaseTests(unittest.TestCase):
    execute=BackendControllerTests.execute
    LINE=re.compile(r'deploy-phase \d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ phase=([a-z-]+) phase_s=\d+\.\d elapsed_s=\d+\.\d( [a-z_]+=\d+)*')

    def phase_lines(self, output):
        return [line for line in output.getvalue().splitlines() if line.startswith('deploy-phase ')]

    def test_registration_keeps_register_intent_order_per_service_before_rollout(self):
        events=[]
        self.execute(components=('gateway','ehr-api','identity-api','database-migration'),events=events)
        # Both waves are prepared beside the migration; registration and intent follow it, wave by wave.
        self.assertEqual(events,[('migrate',None),('prepare',['identity-api','ehr-api']),('prepare',['gateway']),
            ('register','identity-api'),('intent','identity-api'),('register','ehr-api'),('intent','ehr-api'),
            ('update_all',['identity-api','ehr-api']),
            ('register','gateway'),('intent','gateway'),('update_all',['gateway'])])

    def test_skipped_plan_after_is_recorded_in_the_receipt_and_log(self):
        output=io.StringIO()
        baseline,state,objects,calls,lease=self.execute(components=('identity-api','database-migration'),output=output)
        receipt=next(v for k,v in objects.items() if k.endswith('/complete.json'))
        self.assertEqual(receipt['migration_checks'],{'pending_before':0,'plan_after':'skipped',
            'reason':'PLAN_BEFORE_FOUND_ZERO_PENDING','tasks':1})
        self.assertIn('"migration_plan_after": "skipped", "reason": "PLAN_BEFORE_FOUND_ZERO_PENDING"',output.getvalue())
        self.assertIn(' phase=migration ',output.getvalue())
        output=io.StringIO()
        baseline,state,objects,calls,lease=self.execute(components=('identity-api','database-migration'),pending_before=2,output=output)
        receipt=next(v for k,v in objects.items() if k.endswith('/complete.json'))
        self.assertEqual(receipt['migration_checks']['plan_after'],'ran'); self.assertNotIn('migration_plan_after',output.getvalue())
        # Releases without the migration runner carry no migration record.
        baseline,state,objects,calls,lease=self.execute()
        self.assertNotIn('migration_checks',next(v for k,v in objects.items() if k.endswith('/complete.json')))

    def test_phase_lines_carry_only_names_seconds_and_counts(self):
        for kwargs in ({'components':('gateway','ehr-api','identity-api','database-migration')},{'failure':True}):
            output=io.StringIO()
            self.execute(output=output,**kwargs)
            lines=self.phase_lines(output)
            self.assertTrue(lines)
            for line in lines:
                self.assertRegex(line,'^'+self.LINE.pattern+'$')
                # No release id, account, image, digest, ARN, component or other free text.
                for forbidden in (c.ACCOUNT,'sha256','arn:','backend-','-api','=gateway','@','/'):
                    self.assertNotIn(forbidden,line)
            names=[self.LINE.match(line).group(1) for line in lines]
            self.assertTrue(set(names)<=b.PHASES)
            if kwargs.get('failure'): self.assertIn('rollback-snapshot',names)
            else: self.assertEqual(names,['approval','lease','snapshot-before','receipt-started','migration','register-services',
                'rollout-services','register-gateway','rollout-gateway','snapshot-after','index-and-receipt','notify'])

    def test_phase_marks_drop_free_text_and_never_raise(self):
        written=[]; phases=b.Phases(out=lambda line,flush:written.append(line))
        for bad in ({'phase':'patient Ada'},{'phase':'lease','note':'text'},{'phase':'lease','count':1.5},{'phase':'lease','Bad':1},
                    {'phase':'migration','plan_after_skipped':True}):
            phase=bad.pop('phase')
            self.assertFalse(phases.mark(phase,**bad))
        self.assertEqual(written,[])
        self.assertTrue(phases.mark('lease',services=12)); self.assertRegex(written[0],r' phase=lease .* services=12$')
        # A failed write, a broken clock or a malformed migration record never fails the release.
        self.assertFalse(b.Phases(out=lambda line,flush:(_ for _ in ()).throw(OSError('closed'))).mark('lease'))
        broken=b.Phases(clock=iter([0]).__next__,out=lambda line,flush:written.append(line))
        self.assertFalse(broken.mark('lease'))
        for checks in (None,{},{'plan_after':'skipped'},{'plan_after':'ran','pending_before':'x','tasks':1}):
            phases.migration('backend-1-1-'+'a'*16,checks)
        self.assertEqual(len(written),1)
        phases.migration('backend-1-1-'+'a'*16,{'pending_before':0,'plan_after':'skipped','reason':b.SKIPPED_PLAN_AFTER,'tasks':1})
        self.assertEqual(len(written),3); self.assertIn('"migration_plan_after": "skipped"',written[1])
        self.assertRegex(written[2],r' phase=migration .* pending_before=0 plan_after_skipped=1 tasks=1$')

    def test_a_dropped_phase_line_never_rolls_back_a_healthy_release(self):
        # Every phase name unknown, or every line failing to build: the release still succeeds and is not rolled back.
        broken_clock=Mock(); broken_clock.datetime.now.side_effect=RuntimeError('clock')
        for patches in ({'PHASES':frozenset()},{'datetime':broken_clock}):
            with self.subTest(patches=list(patches)),patch.multiple(b,**patches):
                baseline,state,objects,calls,lease=self.execute(components=('identity-api','database-migration'))
                self.assertTrue(any(k.endswith('/complete.json') for k in objects))
                self.assertFalse(any(k.endswith('/failed.json') for k in objects))
                self.assertEqual(objects[c.INDEX_KEY]['backend_release'],next(iter(v for k,v in objects.items()
                    if k.endswith('/complete.json')))['candidate']['release_id'])
                self.assertEqual(len(calls),1); self.assertTrue(lease.released)



class CatalogPhaseTests(unittest.TestCase):
    """ORD-7's governed catalogue load (Rahman's review of #319, point 1): opt-in, after the migrations, on the
    migration task definition, refusals stopping the release with the loader's own line."""
    execute=BackendControllerTests.execute
    RELEASE=('identity-api','database-migration')

    def receipt(self, objects, name='complete.json'):
        return next(v for k,v in objects.items() if k.endswith('/'+name))

    def test_not_asked_the_release_is_unchanged_and_no_catalogue_task_runs(self):
        runs=[]
        for value in (None,'','none'):
            events=[]; output=io.StringIO()
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,catalog=value,output=output)
            receipt=self.receipt(objects)
            self.assertNotIn('catalog_checks',receipt); self.assertNotIn('catalog',output.getvalue())
            receipt.pop('candidate')
            runs.append((events,receipt,state,calls))
        self.assertEqual(runs[0][0],[('migrate',None),('prepare',['identity-api']),('register','identity-api'),
            ('intent','identity-api'),('update_all',['identity-api'])])
        self.assertEqual(runs[1],runs[0]); self.assertEqual(runs[2],runs[0])

    def test_asked_it_runs_after_the_migrations_and_before_any_service(self):
        events=[]; output=io.StringIO()
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,catalog='lab_test,medicine',
            output=output,pending_before=2)
        # The wave was prepared beside the migration (reads and image retention only); the catalogue loads before
        # any service is registered.
        self.assertEqual(events[:4],[('migrate',None),('prepare',['identity-api']),('catalog',['medicine','lab_test']),
            ('register','identity-api')])
        self.assertEqual([k['kind'] for k in self.receipt(objects)['catalog_checks']],['medicine','lab_test'])
        self.assertEqual(self.receipt(objects)['migration_checks']['plan_after'],'ran')
        self.assertIn(' phase=catalog ',output.getvalue()); self.assertIn(' seeds=2',output.getvalue())
        # A migration that fails runs no catalogue task.
        events=[]
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,catalog='medicine',
            migration_failure='MIGRATION_FAILED')
        # (The failure path's restore has no service to restore: update_all of nothing. The wave prepared beside the
        # migration is discarded.)
        self.assertEqual(events,[('migrate',None),('prepare',['identity-api']),('update_all',[])])
        self.assertEqual(self.receipt(objects,'failed.json')['error_code'],'MIGRATION_FAILED')

    def test_a_loader_refusal_stops_the_release_before_any_service_changes(self):
        events=[]
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,catalog='medicine',
            catalog_failure='CATALOG_LOAD_REFUSED')
        self.assertEqual(events,[('migrate',None),('prepare',['identity-api']),('catalog',['medicine']),('update_all',[])])
        self.assertEqual(state,baseline['backend']); self.assertEqual(calls,[])
        self.assertEqual(self.receipt(objects,'failed.json')['error_code'],'CATALOG_LOAD_REFUSED')
        self.assertNotIn('catalog_checks',self.receipt(objects,'failed.json'))
        self.assertEqual(objects[c.INDEX_KEY]['backend'],baseline['backend'])
        # The lab tests refused after the medicines loaded: the failed receipt names the version that stays loaded.
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine,lab_test',
            catalog_failure='CATALOG_LOAD_REFUSED')
        self.assertEqual([k['kind'] for k in self.receipt(objects,'failed.json')['catalog_checks']],['medicine'])

    def test_the_request_is_checked_before_the_release_starts(self):
        evidence={'identity-api':{},'database-migration':{}}
        self.assertEqual(b.catalog_request(None,'deploy',evidence),[])
        self.assertEqual(b.catalog_request('lab_test,medicine','deploy',evidence),['medicine','lab_test'])
        for value in ('all','medicine,medicine','medicine;lab_test','Medicine','medicine, lab_test','diagnosis'):
            with self.assertRaisesRegex(c.ReleaseError,'INVALID_CATALOG_LOAD_REQUEST'): b.catalog_request(value,'deploy',evidence)
        for mode,found in (('rollback',evidence),('deploy',{'identity-api':{}})):
            with self.assertRaisesRegex(c.ReleaseError,'CATALOG_LOAD_NEEDS_MIGRATION_IMAGE'): b.catalog_request('medicine',mode,found)
        # Through deploy(): refused before the lease, so nothing is written and no task runs.
        events=[]
        baseline,state,objects,calls,lease=self.execute(events=events,catalog='medicine',migration_failure='UNUSED')
        self.assertEqual(events,[]); self.assertEqual(list(objects),[c.INDEX_KEY]); self.assertIsNone(lease.released)

    SEEDS={'medicine':{'version':'2026.1','file_sha256':'1'*64},'lab_test':{'version':'2026.1','file_sha256':'2'*64}}

    def seeds(self, *kinds): return {kind:self.SEEDS[kind] for kind in kinds}

    def loader_aws(self, exit_code, lines, log_error=None, on_stopped=None):
        """A stand-in for the loader's tasks and logs. log_error: the error each log read raises (throttling, say);
        on_stopped: called when the task is seen stopped (to lose the lease then, say). aws.seen holds a copy of
        the ECS's catalog_checks at each log read, once aws.ecs is set. exit_code and lines may each be a dict by
        seed kind (the medicines load, then the lab tests do not)."""
        starts=[]; reads=[]
        def kind():
            return 'medicine' if starts[-1]['overrides']['containerOverrides'][0]['command'][-1].endswith('hid-medicines.json') else 'lab_test'
        class AWS:
            ecs=None; seen=[]
            def call(self,service,operation,args,**kwargs):
                if operation=='run-task':
                    starts.append(args); return {'tasks':[{'taskArn':'arn:task/'+str(len(starts))}]}
                if operation=='describe-tasks':
                    if on_stopped: on_stopped()
                    code=exit_code[kind()] if isinstance(exit_code,dict) else exit_code
                    return {'tasks':[{'lastStatus':'STOPPED','containers':[{'exitCode':code}]}]}
                if operation=='get-log-events':
                    reads.append(args)
                    if self.ecs is not None: self.seen.append(copy.deepcopy(self.ecs.catalog_checks))
                    if log_error: raise c.ReleaseError(log_error)
                    return {'events':[{'message':line.replace('KIND',kind())}
                                      for line in (lines[kind()] if isinstance(lines,dict) else lines)]}
                raise AssertionError(operation)
        aws=AWS(); aws.reads=reads; aws.seen=[]
        return aws,starts

    @contextlib.contextmanager
    def clock(self):
        """No real waiting: each look at the clock is 10 seconds on, so a 90-second wait for a log line ends after 8 reads."""
        ticks=iter(range(0,10**6,10))
        with patch.object(b.time,'sleep'),patch.object(b.time,'monotonic',side_effect=lambda:next(ticks)): yield

    def test_each_seed_loads_on_the_migration_definition_with_the_loaders_command(self):
        loaded=json.dumps({'status':'loaded','kind':'KIND','version':'2026.1','fileSha256':'e'*64,'approvalsSha256':'f'*64,
            'items':145,'newRetiredIds':[],'replaced':None,'heldBack':13},separators=(',',':'))
        aws,starts=self.loader_aws(0,['some other line',loaded])
        ecs=b.ECS(aws,FakeLease())
        with self.clock(): ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine','lab_test'))
        self.assertEqual([r['overrides']['containerOverrides'] for r in starts],[
            [{'name':'database-migration','command':['scripts/load-catalog.mjs','--seed','/app/docs/codes/hid-medicines.json']}],
            [{'name':'database-migration','command':['scripts/load-catalog.mjs','--seed','/app/docs/codes/hid-lab-tests.json']}]])
        self.assertEqual({r['taskDefinition'] for r in starts},{'arn:migration:2'})
        self.assertEqual(len({r['clientToken'] for r in starts}),2)
        self.assertTrue(all(r['enableExecuteCommand'] is False and r['networkConfiguration']=={'awsvpcConfiguration':index()['migration_network']}
            for r in starts))
        self.assertEqual(ecs.catalog_checks,[{'kind':kind,'status':'loaded','version':'2026.1','file_sha256':'e'*64,
            'approvals_sha256':'f'*64,'items':145,'replaced':None} for kind in ('medicine','lab_test')])

    def test_a_refusal_ends_with_the_loaders_line_and_stops_at_that_seed(self):
        line=('load-catalog: no sign-off names this file\'s sha256 '+'e'*64+'; nothing loaded')
        aws,starts=self.loader_aws(2,[line])
        ecs=b.ECS(aws,FakeLease()); output=io.StringIO()
        with self.clock(),contextlib.redirect_stdout(output):
            with self.assertRaisesRegex(c.ReleaseError,'CATALOG_LOAD_REFUSED'):
                ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine','lab_test'))
        self.assertEqual(len(starts),1)
        self.assertEqual(json.loads(output.getvalue()),{'release_id':'release','catalog_load':'refused','kind':'medicine',
            'exit_codes':[2],'message':line})
        busy='load-catalog: ehr.catalog_versions or another catalogue load stayed busy for 5 seconds; nothing loaded; run the release again at a quieter time'
        aws,starts=self.loader_aws(2,[busy]); ecs=b.ECS(aws,FakeLease()); output=io.StringIO()
        with self.clock(),contextlib.redirect_stdout(output):
            with self.assertRaisesRegex(c.ReleaseError,'CATALOG_LOAD_REFUSED'):
                ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('lab_test'))
        self.assertEqual(json.loads(output.getvalue())['message'],busy)

    def test_a_database_refusal_from_0149_stops_the_release_with_its_message(self):
        # 0149's trigger refused the load (55000): the loader's refusal line, exit 2, as the deploy tool shows it.
        line='load-catalog: the database refused the load: CATALOG_ID_CHANGED: MED-00001 (55000); nothing loaded'
        aws,starts=self.loader_aws(2,[line]); output=io.StringIO()
        with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,'CATALOG_LOAD_REFUSED'):
            b.ECS(aws,FakeLease()).load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine'))
        self.assertEqual(json.loads(output.getvalue())['message'],line)

    def test_any_non_zero_exit_prints_the_loaders_last_line(self):
        cases=(
            # exit 1: the loader's own failure line, even with other lines after it in the log.
            (1,['starting','load-catalog: connect ECONNREFUSED 10.0.0.5:5432 (ECONNREFUSED); nothing loaded','INFO trailing'],
             'CATALOG_LOAD_FAILED','load-catalog: connect ECONNREFUSED 10.0.0.5:5432 (ECONNREFUSED); nothing loaded'),
            # A crash with no loader line: the log's last line, after waiting for one.
            (137,['Killed','   '],'CATALOG_LOAD_FAILED','Killed'),
            # No exit code (the container never ran) and no log at all.
            (None,[],'CATALOG_LOAD_FAILED',None),
        )
        for exit_code,lines,error,message in cases:
            with self.subTest(exit_code=exit_code):
                aws,starts=self.loader_aws(exit_code,lines); output=io.StringIO()
                with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,error):
                    b.ECS(aws,FakeLease()).load_catalog('arn:migration:2',index()['migration_network'],'release',
                        self.seeds('medicine','lab_test'))
                self.assertEqual(json.loads(output.getvalue()),{'release_id':'release','catalog_load':'failed','kind':'medicine',
                    'exit_codes':[exit_code],'message':message})
                self.assertEqual(len(starts),1,'stops at that seed')
                # It waited for the loader's line only when none came (90 seconds of reads, never a second task).
                self.assertEqual(len(aws.reads),1 if exit_code==1 else 8)

    def test_a_load_without_its_evidence_line_is_still_named_as_loaded(self):
        for lines in ([],['{"status":"loaded",broken}'],['{"status":"loaded","kind":"KIND"}'],
                      ['{"status":"loaded","kind":"KIND","version":"2026.1","fileSha256":"x","approvalsSha256":"'+'f'*64+'","items":1,"replaced":null}'],
                      ['{"status":"loaded","kind":"other","version":"2026.1","fileSha256":"'+'e'*64+'","approvalsSha256":"'+'f'*64+'","items":1,"replaced":null}'],
                      # Every field but "replaced" (round 3 of #319, point 3): missing, never a KeyError.
                      ['{"status":"loaded","kind":"KIND","version":"2026.1","fileSha256":"'+'e'*64+'","approvalsSha256":"'+'f'*64+'","items":1}']):
            with self.subTest(lines=lines):
                aws,starts=self.loader_aws(0,lines); ecs=b.ECS(aws,FakeLease()); output=io.StringIO()
                with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,'^CATALOG_LOAD_EVIDENCE_MISSING$'):
                    ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine','lab_test'))
                self.assertEqual(ecs.catalog_checks,[{'kind':'medicine','status':'loaded','version':'2026.1','file_sha256':'1'*64,
                    'evidence':'evidence line missing'}])
                self.assertEqual(json.loads(output.getvalue()),{'release_id':'release','catalog_load':'loaded','kind':'medicine',
                    'version':'2026.1','file_sha256':'1'*64,'evidence':'evidence line missing'})
                self.assertEqual(len(starts),1,'the lab tests are not loaded after it')

    def test_through_the_release_a_missing_evidence_line_fails_with_its_code_and_the_receipt_names_the_seed(self):
        loaded=json.dumps({'status':'loaded','kind':'KIND','version':'2026.1','fileSha256':'e'*64,'approvalsSha256':'f'*64,
            'items':145,'newRetiredIds':[],'replaced':None,'heldBack':13},separators=(',',':'))
        for lines in ([],['{"status":"loaded",broken}']):
            with self.subTest(lines=lines):
                aws,starts=self.loader_aws(0,lines); events=[]; output=io.StringIO()
                with self.clock():
                    baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,catalog='medicine',
                        catalog_aws=aws,catalog_failure='expected',output=output)
                failed=self.receipt(objects,'failed.json')
                self.assertEqual(failed['error_code'],'CATALOG_LOAD_EVIDENCE_MISSING')
                self.assertEqual(failed['catalog_checks'],[{'kind':'medicine','status':'loaded','version':'2026.1',
                    'file_sha256':SEED_SHA['hid-medicines.json'],'evidence':'evidence line missing'}])
                self.assertEqual(events,[('migrate',None),('prepare',['identity-api']),('catalog',['medicine']),('update_all',[])])
                self.assertEqual(state,baseline['backend']); self.assertEqual(calls,[])
                # The operator's next step: dispatch again with no catalogue load (loading it again would be refused).
                lines=[json.loads(l) for l in output.getvalue().splitlines() if l.startswith('{')]
                self.assertIn({'release_id':self.receipt(objects,'started.json')['candidate']['release_id'],
                    'catalog_loaded_before_failure':[{'kind':'medicine','version':'2026.1'}],
                    'next':'dispatch the release again with catalog_load none'},lines)
        # With its evidence line, the same release succeeds and the receipt records the loader's own figures.
        aws,starts=self.loader_aws(0,[loaded])
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine,lab_test',catalog_aws=aws)
        self.assertEqual([(k['kind'],k['status'],k['file_sha256'],k['items']) for k in self.receipt(objects)['catalog_checks']],
            [('medicine','loaded','e'*64,145),('lab_test','loaded','e'*64,145)])

    def test_the_evidence_line_must_carry_every_field_the_receipt_records(self):
        line={'status':'loaded','kind':'medicine','version':'2026.1','fileSha256':'e'*64,'approvalsSha256':'f'*64,'items':1,'replaced':None}
        self.assertEqual(b.catalog_outcome(json.dumps(line),'medicine'),{'kind':'medicine','status':'loaded','version':'2026.1',
            'file_sha256':'e'*64,'approvals_sha256':'f'*64,'items':1,'replaced':None})
        self.assertEqual(b.catalog_outcome(json.dumps({**line,'replaced':'2025.9'}),'medicine')['replaced'],'2025.9')
        for field in ('status','kind','version','fileSha256','approvalsSha256','items','replaced'):
            with self.subTest(missing=field):
                self.assertIsNone(b.catalog_outcome(json.dumps({k:v for k,v in line.items() if k!=field}),'medicine'))

    def test_a_load_is_named_as_loaded_before_its_log_is_read(self):
        loaded=json.dumps({'status':'loaded','kind':'KIND','version':'2026.1','fileSha256':'e'*64,'approvalsSha256':'f'*64,
            'items':145,'newRetiredIds':[],'replaced':None,'heldBack':13},separators=(',',':'))
        aws,starts=self.loader_aws(0,[loaded]); ecs=b.ECS(aws,FakeLease()); aws.ecs=ecs
        with self.clock(): ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine'))
        self.assertEqual(aws.seen,[[{'kind':'medicine','status':'loaded','version':'2026.1','file_sha256':'1'*64,
            'evidence':'evidence pending'}]],'named as loaded as soon as the task exited 0')
        self.assertEqual(ecs.catalog_checks,[{'kind':'medicine','status':'loaded','version':'2026.1','file_sha256':'e'*64,
            'approvals_sha256':'f'*64,'items':145,'replaced':None}],'then the loader\'s own figures')

    def test_a_load_whose_log_cannot_be_read_is_still_named_as_loaded(self):
        unreadable={'kind':'medicine','status':'loaded','version':'2026.1','file_sha256':'1'*64,'evidence':'evidence unreadable'}
        printed={'release_id':'release','catalog_load':'loaded','kind':'medicine','version':'2026.1','file_sha256':'1'*64,
            'evidence':'evidence unreadable'}
        # get-log-events throttled (the CLI's own retries spent): the error stands, the seed is named as loaded.
        aws,starts=self.loader_aws(0,[],log_error='AWS_ThrottlingException'); ecs=b.ECS(aws,FakeLease()); output=io.StringIO()
        with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,'^AWS_ThrottlingException$'):
            ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine','lab_test'))
        self.assertEqual(ecs.catalog_checks,[unreadable]); self.assertEqual(json.loads(output.getvalue()),printed)
        self.assertEqual(len(starts),1,'the lab tests are not loaded after it')
        # The lease check before the log read fails (the lease lost once the task has stopped): the same.
        lease=FakeLease(); lost=lambda:setattr(lease,'assert_owned',lambda:c.require(False,'LEASE_LOST'))
        aws,starts=self.loader_aws(0,[],on_stopped=lost); ecs=b.ECS(aws,lease); output=io.StringIO()
        with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,'^LEASE_LOST$'):
            ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine'))
        self.assertEqual(ecs.catalog_checks,[unreadable]); self.assertEqual(json.loads(output.getvalue()),printed)
        self.assertEqual(aws.reads,[],'the log was never read')

    def test_through_the_release_an_unreadable_log_still_names_the_seed_and_the_next_step(self):
        aws,starts=self.loader_aws(0,[],log_error='AWS_ThrottlingException'); events=[]; output=io.StringIO()
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,catalog='medicine',
                catalog_aws=aws,catalog_failure='expected',output=output)
        failed=self.receipt(objects,'failed.json')
        self.assertEqual(failed['error_code'],'AWS_ThrottlingException')
        self.assertEqual(failed['catalog_checks'],[{'kind':'medicine','status':'loaded','version':'2026.1',
            'file_sha256':SEED_SHA['hid-medicines.json'],'evidence':'evidence unreadable'}])
        self.assertEqual(state,baseline['backend']); self.assertEqual(calls,[]); self.assertTrue(lease.released)
        lines=[json.loads(l) for l in output.getvalue().splitlines() if l.startswith('{')]
        self.assertIn({'release_id':self.receipt(objects,'started.json')['candidate']['release_id'],
            'catalog_loaded_before_failure':[{'kind':'medicine','version':'2026.1'}],
            'next':'dispatch the release again with catalog_load none'},lines)

    RECONCILE_FIRST=('reconcile this release first (it ended unreconciled and keeps the deployment lease), '
                     'then dispatch the release again with catalog_load none')

    def test_an_unreconciled_release_after_a_load_says_to_reconcile_first(self):
        def next_steps(output):
            return [l['next'] for l in (json.loads(x) for x in output.getvalue().splitlines() if x.startswith('{'))
                    if 'catalog_loaded_before_failure' in l]
        # The lease lost while the services roll out, after the medicines loaded: nothing restored, no failed receipt.
        output=io.StringIO()
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine',failure=True,loss=True,output=output)
        self.assertFalse(lease.released); self.assertFalse(any(k.endswith('/failed.json') for k in objects))
        self.assertEqual(next_steps(output),[self.RECONCILE_FIRST])
        # A rollback that cannot be confirmed (the restore of the prior revisions fails): the same step.
        output=io.StringIO()
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine',failure=True,
            rollback_failure='ECS_HEALTH_TIMEOUT',output=output)
        self.assertFalse(lease.released); self.assertFalse(any(k.endswith('/failed.json') for k in objects))
        self.assertEqual(next_steps(output),[self.RECONCILE_FIRST])
        # The lease lost after the loader's task stopped, before its log was read: named as loaded, reconcile first.
        lease=FakeLease(); lost=lambda:setattr(lease,'assert_owned',lambda:c.require(False,'LEASE_LOST'))
        aws,starts=self.loader_aws(0,[],on_stopped=lost); output=io.StringIO()
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine',catalog_aws=aws,
                catalog_failure='expected',lease=lease,output=output)
        self.assertFalse(lease.released); self.assertFalse(any(k.endswith('/failed.json') for k in objects))
        lines=[json.loads(l) for l in output.getvalue().splitlines() if l.startswith('{')]
        self.assertIn({'release_id':self.receipt(objects,'started.json')['candidate']['release_id'],'catalog_load':'loaded',
            'kind':'medicine','version':'2026.1','file_sha256':SEED_SHA['hid-medicines.json'],'evidence':'evidence unreadable'},lines)
        self.assertEqual(next_steps(output),[self.RECONCILE_FIRST])
        # Reconciled (restored and recorded), the step is the plain one.
        output=io.StringIO()
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine',failure=True,output=output)
        self.assertTrue(lease.released); self.assertEqual(next_steps(output),['dispatch the release again with catalog_load none'])

    # The loader's line when its COMMIT was sent and no reply came (round 4 of #319, point 1), word for word as
    # scripts/tests/catalog-seeds.test.mjs has the loader print it.
    COMMIT_UNKNOWN=('load-catalog: the connection was lost during commit, so the load may have committed; ask for the same '
                    'load again to settle it (it loads, or is refused as already loaded)')

    @staticmethod
    def settle(kind):
        return ('dispatch the release again with catalog_load '+kind+' to settle it (it loads, or is refused as already '
                'loaded; once refused, dispatch again with catalog_load none)')

    UNKNOWN_CHECK={'kind':'medicine','status':'outcome unknown','version':'2026.1','file_sha256':'1'*64}

    def unknown_printed(self, exit_code, **detail):
        return {'release_id':'release','catalog_load':'outcome unknown','kind':'medicine','version':'2026.1','file_sha256':'1'*64,
                'exit_codes':[exit_code],**detail}

    def test_a_commit_that_lost_its_connection_names_the_seed_as_outcome_unknown(self):
        aws,starts=self.loader_aws(3,['starting',self.COMMIT_UNKNOWN,'INFO trailing']); ecs=b.ECS(aws,FakeLease())
        output=io.StringIO()
        with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,'^CATALOG_LOAD_OUTCOME_UNKNOWN$'):
            ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine','lab_test'))
        self.assertEqual(ecs.catalog_checks,[self.UNKNOWN_CHECK])
        self.assertEqual(json.loads(output.getvalue()),self.unknown_printed(3,message=self.COMMIT_UNKNOWN))
        self.assertEqual(len(starts),1,'the lab tests are not loaded after it')
        self.assertEqual(ecs.catalog_not_tried,['lab_test'])
        self.assertEqual(len(aws.reads),1)
        # The commit line under exit 1 (the loader gives it exit 3; never expected): still outcome unknown, the safe side.
        aws,starts=self.loader_aws(1,['starting',self.COMMIT_UNKNOWN]); ecs=b.ECS(aws,FakeLease()); output=io.StringIO()
        with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,'^CATALOG_LOAD_OUTCOME_UNKNOWN$'):
            ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine'))
        self.assertEqual(ecs.catalog_checks,[self.UNKNOWN_CHECK])
        self.assertEqual(json.loads(output.getvalue()),self.unknown_printed(1,message=self.COMMIT_UNKNOWN))
        # Any other failure line stays "failed", nothing loaded (the loader's line says so).
        line='load-catalog: terminating connection due to administrator command (57P01); nothing loaded'
        aws,starts=self.loader_aws(1,[line]); ecs=b.ECS(aws,FakeLease()); output=io.StringIO()
        with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,'^CATALOG_LOAD_FAILED$'):
            ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine'))
        self.assertEqual(ecs.catalog_checks,[]); self.assertEqual(json.loads(output.getvalue())['message'],line)

    def test_exit_3_is_outcome_unknown_without_the_log(self):
        # Named as outcome unknown as soon as the task exited 3, before its log is read (round 5 of #319).
        aws,starts=self.loader_aws(3,[self.COMMIT_UNKNOWN]); ecs=b.ECS(aws,FakeLease()); aws.ecs=ecs
        with self.clock(),contextlib.redirect_stdout(io.StringIO()),self.assertRaisesRegex(c.ReleaseError,'^CATALOG_LOAD_OUTCOME_UNKNOWN$'):
            ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine'))
        self.assertEqual(aws.seen,[[self.UNKNOWN_CHECK]],'named before the first log read')
        # The log read throttled (the CLI's own retries spent): still outcome unknown, with that code, and the printed
        # line says why the loader's line is missing. The lab tests are not started after it.
        aws,starts=self.loader_aws(3,[],log_error='AWS_ThrottlingException'); ecs=b.ECS(aws,FakeLease()); output=io.StringIO()
        with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,'^CATALOG_LOAD_OUTCOME_UNKNOWN$'):
            ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine','lab_test'))
        self.assertEqual(ecs.catalog_checks,[self.UNKNOWN_CHECK])
        self.assertEqual(json.loads(output.getvalue()),self.unknown_printed(3,message=None,log_error='AWS_ThrottlingException'))
        self.assertEqual(len(starts),1); self.assertEqual(len(aws.reads),1,'one read, which failed: no retry of the task')
        # The lease check before the read fails (the lease lost once the task stopped): never read, still outcome unknown.
        lease=FakeLease(); lost=lambda:setattr(lease,'assert_owned',lambda:c.require(False,'LEASE_LOST'))
        aws,starts=self.loader_aws(3,[self.COMMIT_UNKNOWN],on_stopped=lost); ecs=b.ECS(aws,lease); output=io.StringIO()
        with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,'^CATALOG_LOAD_OUTCOME_UNKNOWN$'):
            ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine'))
        self.assertEqual(ecs.catalog_checks,[self.UNKNOWN_CHECK]); self.assertEqual(aws.reads,[])
        self.assertEqual(json.loads(output.getvalue()),self.unknown_printed(3,message=None,log_error='LEASE_LOST'))
        # The line never delivered (90 seconds of reads, never a second task): still outcome unknown, with the log's
        # last line, or none.
        for lines,message in (([],None),(['starting'],'starting')):
            with self.subTest(lines=lines):
                aws,starts=self.loader_aws(3,lines); ecs=b.ECS(aws,FakeLease()); output=io.StringIO()
                with self.clock(),contextlib.redirect_stdout(output),self.assertRaisesRegex(c.ReleaseError,'^CATALOG_LOAD_OUTCOME_UNKNOWN$'):
                    ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',self.seeds('medicine'))
                self.assertEqual(ecs.catalog_checks,[self.UNKNOWN_CHECK])
                self.assertEqual(json.loads(output.getvalue()),self.unknown_printed(3,message=message))
                self.assertEqual(len(aws.reads),8); self.assertEqual(len(starts),1)
        # Through the release, with the log unreadable: the failed receipt still names the seed with that code, and the
        # step that settles it is printed.
        aws,starts=self.loader_aws(3,[],log_error='AWS_ThrottlingException'); output=io.StringIO()
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine',catalog_aws=aws,
                catalog_failure='expected',output=output)
        failed=self.receipt(objects,'failed.json')
        self.assertEqual(failed['error_code'],'CATALOG_LOAD_OUTCOME_UNKNOWN')
        self.assertEqual(failed['catalog_checks'],[{'kind':'medicine','status':'outcome unknown','version':'2026.1',
            'file_sha256':SEED_SHA['hid-medicines.json']}])
        self.assertEqual(state,baseline['backend']); self.assertEqual(calls,[]); self.assertTrue(lease.released)
        lines=[json.loads(l) for l in output.getvalue().splitlines() if l.startswith('{')]
        self.assertIn({'release_id':self.receipt(objects,'started.json')['candidate']['release_id'],
            'catalog_outcome_unknown':[{'kind':'medicine','version':'2026.1'}],'next':self.settle('medicine')},lines)

    def test_the_loader_and_the_tool_agree_on_the_unknown_outcome(self):
        # The loader's exit code and line for a commit with no reply, as catalog-load.mjs declares them.
        source=(b.ROOT/'services/ehr-api/scripts/catalog-load.mjs').read_text()
        self.assertEqual(int(re.search(r"export const COMMIT_UNKNOWN_EXIT = (\d+);",source).group(1)),b.CATALOG_COMMIT_UNKNOWN_EXIT)
        self.assertEqual(b.CATALOG_COMMIT_UNKNOWN_EXIT,3)
        line=re.search(r"export const COMMIT_UNKNOWN_LINE = '([^']*)'\s*\+\s*'([^']*)';",source)
        self.assertEqual(line.group(1)+line.group(2),self.COMMIT_UNKNOWN)
        self.assertTrue(b.CATALOG_COMMIT_UNKNOWN.fullmatch(self.COMMIT_UNKNOWN))
        self.assertIn('process.exit(COMMIT_UNKNOWN_EXIT)',(b.ROOT/'services/ehr-api/scripts/load-catalog.mjs').read_text())

    def test_through_the_release_an_unknown_outcome_is_in_the_failed_receipt_with_the_step_that_settles_it(self):
        aws,starts=self.loader_aws(3,[self.COMMIT_UNKNOWN]); events=[]; output=io.StringIO()
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,catalog='medicine',
                catalog_aws=aws,catalog_failure='expected',output=output)
        failed=self.receipt(objects,'failed.json')
        self.assertEqual(failed['error_code'],'CATALOG_LOAD_OUTCOME_UNKNOWN')
        self.assertEqual(failed['catalog_checks'],[{'kind':'medicine','status':'outcome unknown','version':'2026.1',
            'file_sha256':SEED_SHA['hid-medicines.json']}])
        self.assertEqual(events,[('migrate',None),('prepare',['identity-api']),('catalog',['medicine']),('update_all',[])])
        self.assertEqual(state,baseline['backend']); self.assertEqual(calls,[]); self.assertTrue(lease.released)
        release_id=self.receipt(objects,'started.json')['candidate']['release_id']
        lines=[json.loads(l) for l in output.getvalue().splitlines() if l.startswith('{')]
        self.assertIn({'release_id':release_id,'catalog_outcome_unknown':[{'kind':'medicine','version':'2026.1'}],
            'next':self.settle('medicine')},lines)
        # The medicines loaded, then the lab tests' commit lost its connection: both named, and only the lab tests are
        # asked for again (the medicines would be refused as already loaded).
        loaded=json.dumps({'status':'loaded','kind':'medicine','version':'2026.1','fileSha256':'e'*64,'approvalsSha256':'f'*64,
            'items':1616,'newRetiredIds':[],'replaced':None,'heldBack':4},separators=(',',':'))
        aws,starts=self.loader_aws({'medicine':0,'lab_test':3},{'medicine':[loaded],'lab_test':[self.COMMIT_UNKNOWN]})
        output=io.StringIO()
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine,lab_test',
                catalog_aws=aws,catalog_failure='expected',output=output)
        failed=self.receipt(objects,'failed.json')
        self.assertEqual(failed['error_code'],'CATALOG_LOAD_OUTCOME_UNKNOWN')
        self.assertEqual(failed['catalog_checks'],[
            {'kind':'medicine','status':'loaded','version':'2026.1','file_sha256':'e'*64,'approvals_sha256':'f'*64,'items':1616,
             'replaced':None},
            {'kind':'lab_test','status':'outcome unknown','version':'2026.1','file_sha256':SEED_SHA['hid-lab-tests.json']}])
        lines=[json.loads(l) for l in output.getvalue().splitlines() if l.startswith('{')]
        self.assertIn({'release_id':self.receipt(objects,'started.json')['candidate']['release_id'],
            'catalog_loaded_before_failure':[{'kind':'medicine','version':'2026.1'}],
            'catalog_outcome_unknown':[{'kind':'lab_test','version':'2026.1'}],'next':self.settle('lab_test')},lines)
        # Unreconciled (the lease lost once the loader's line was read, so the rollback cannot be recorded): reconcile first.
        lease=FakeLease(); aws,starts=self.loader_aws(3,[self.COMMIT_UNKNOWN])
        lease.assert_owned=lambda:c.require(not aws.reads,'LEASE_LOST'); output=io.StringIO()
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine',catalog_aws=aws,
                catalog_failure='expected',lease=lease,output=output)
        self.assertFalse(lease.released); self.assertFalse(any(k.endswith('/failed.json') for k in objects))
        lines=[json.loads(l) for l in output.getvalue().splitlines() if l.startswith('{')]
        self.assertIn({'release_id':self.receipt(objects,'started.json')['candidate']['release_id'],
            'catalog_outcome_unknown':[{'kind':'medicine','version':'2026.1'}],
            'next':'reconcile this release first (it ended unreconciled and keeps the deployment lease), then '
                   +self.settle('medicine')},lines)

    def test_the_step_names_every_seed_asked_for_and_not_tried(self):
        # medicine,lab_test asked for, and the medicines' commit lost its connection: the lab tests were never started,
        # so the step asks for both, the medicines first (round 5 of #319, point b). Once the medicines are refused as
        # already loaded, that release stops before the lab tests, so the step says to ask for the lab tests alone then.
        aws,starts=self.loader_aws(3,[self.COMMIT_UNKNOWN]); output=io.StringIO()
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine,lab_test',catalog_aws=aws,
                catalog_failure='expected',output=output)
        self.assertEqual(len(starts),1)
        failed=self.receipt(objects,'failed.json')
        self.assertEqual(failed['error_code'],'CATALOG_LOAD_OUTCOME_UNKNOWN')
        self.assertEqual([k['kind'] for k in failed['catalog_checks']],['medicine'])
        release_id=self.receipt(objects,'started.json')['candidate']['release_id']
        settle_then_load=('dispatch the release again with catalog_load medicine,lab_test to settle medicine and load lab_test '
            '(medicine loads, or is refused as already loaded; once refused, dispatch again with catalog_load lab_test)')
        lines=[json.loads(l) for l in output.getvalue().splitlines() if l.startswith('{')]
        self.assertIn({'release_id':release_id,'catalog_outcome_unknown':[{'kind':'medicine','version':'2026.1'}],
            'catalog_not_tried':[{'kind':'lab_test','version':'2026.1'}],'next':settle_then_load},lines)
        # Unreconciled: reconcile first, then the same step.
        lease=FakeLease(); aws,starts=self.loader_aws(3,[self.COMMIT_UNKNOWN])
        lease.assert_owned=lambda:c.require(not aws.reads,'LEASE_LOST'); output=io.StringIO()
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine,lab_test',catalog_aws=aws,
                catalog_failure='expected',lease=lease,output=output)
        self.assertFalse(lease.released)
        steps=[l['next'] for l in (json.loads(x) for x in output.getvalue().splitlines() if x.startswith('{')) if 'next' in l]
        self.assertEqual(steps,['reconcile this release first (it ended unreconciled and keeps the deployment lease), then '
            +settle_then_load])
        # The medicines loaded without their evidence line, so the phase stopped there: the lab tests were never tried,
        # so the step asks for them rather than for none.
        aws,starts=self.loader_aws(0,[]); output=io.StringIO()
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine,lab_test',catalog_aws=aws,
                catalog_failure='expected',output=output)
        lines=[json.loads(l) for l in output.getvalue().splitlines() if l.startswith('{')]
        self.assertIn({'release_id':self.receipt(objects,'started.json')['candidate']['release_id'],
            'catalog_loaded_before_failure':[{'kind':'medicine','version':'2026.1'}],
            'catalog_not_tried':[{'kind':'lab_test','version':'2026.1'}],
            'next':'dispatch the release again with catalog_load lab_test to load what this release did not try'},lines)
        # The lab tests tried and refused after the medicines loaded: nothing untried, the step is the plain one.
        line='load-catalog: no sign-off names this file\'s sha256 '+'e'*64+'; nothing loaded'
        loaded=json.dumps({'status':'loaded','kind':'medicine','version':'2026.1','fileSha256':'e'*64,'approvalsSha256':'f'*64,
            'items':1616,'newRetiredIds':[],'replaced':None,'heldBack':4},separators=(',',':'))
        aws,starts=self.loader_aws({'medicine':0,'lab_test':2},{'medicine':[loaded],'lab_test':[line]}); output=io.StringIO()
        with self.clock():
            baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,catalog='medicine,lab_test',catalog_aws=aws,
                catalog_failure='expected',output=output)
        self.assertEqual(len(starts),2)
        lines=[json.loads(l) for l in output.getvalue().splitlines() if l.startswith('{')]
        self.assertIn({'release_id':self.receipt(objects,'started.json')['candidate']['release_id'],
            'catalog_loaded_before_failure':[{'kind':'medicine','version':'2026.1'}],
            'next':'dispatch the release again with catalog_load none'},lines)
        # The step on its own: in load order; the lease lost before a seed's task starts leaves it untried.
        seeds=self.seeds('medicine','lab_test')
        unknown={'kind':'medicine','status':'outcome unknown','version':'2026.1','file_sha256':'1'*64}
        self.assertEqual(b.catalog_next_step(seeds,[unknown],['lab_test']),({'catalog_outcome_unknown':[{'kind':'medicine','version':'2026.1'}],
            'catalog_not_tried':[{'kind':'lab_test','version':'2026.1'}]},settle_then_load))
        self.assertEqual(b.catalog_next_step(seeds,[unknown],[])[1],self.settle('medicine'))
        self.assertIsNone(b.catalog_next_step(seeds,[],['medicine','lab_test']))
        # (The lease lost once the medicines' evidence line was read: the check before the lab tests' task fails.)
        lease=FakeLease(); aws,starts=self.loader_aws(0,[loaded]); ecs=b.ECS(aws,lease)
        lease.assert_owned=lambda:c.require(not aws.reads,'LEASE_LOST')
        with self.clock(),contextlib.redirect_stdout(io.StringIO()),self.assertRaisesRegex(c.ReleaseError,'^LEASE_LOST$'):
            ecs.load_catalog('arn:migration:2',index()['migration_network'],'release',seeds)
        self.assertEqual([k['status'] for k in ecs.catalog_checks],['loaded']); self.assertEqual(ecs.catalog_not_tried,['lab_test'])
        self.assertEqual(len(starts),1)

    def test_the_seeds_asked_for_are_read_from_the_checkout_before_the_release_starts(self):
        with tempfile.TemporaryDirectory() as folder:
            root=pathlib.Path(folder); (root/'docs/codes').mkdir(parents=True)
            for name,text in SEED_FILES.items(): (root/'docs/codes'/name).write_text(text)
            with patch.object(b,'ROOT',root):
                self.assertEqual(b.catalog_seeds(['medicine','lab_test']),{
                    'medicine':{'version':'2026.1','file_sha256':SEED_SHA['hid-medicines.json']},
                    'lab_test':{'version':'2026.1','file_sha256':SEED_SHA['hid-lab-tests.json']}})
                self.assertEqual(b.catalog_seeds([]),{})
                for text in ('{"kind":"lab_test","version":"2026.1"}','{"kind":"medicine"}','not json','[]'):
                    (root/'docs/codes/hid-medicines.json').write_text(text)
                    with self.assertRaisesRegex(c.ReleaseError,'CATALOG_SEED_MISSING'): b.catalog_seeds(['medicine'])
                (root/'docs/codes/hid-medicines.json').unlink()
                with self.assertRaisesRegex(c.ReleaseError,'CATALOG_SEED_MISSING'): b.catalog_seeds(['medicine'])
        # Through deploy(): a seed missing from the checkout (so from the image) is refused before the lease.
        events=[]
        baseline,state,objects,calls,lease=self.execute(components=self.RELEASE,events=events,catalog='medicine',
            seed_files={'hid-lab-tests.json':SEED_FILES['hid-lab-tests.json']},migration_failure='UNUSED')
        self.assertEqual(events,[]); self.assertEqual(list(objects),[c.INDEX_KEY]); self.assertIsNone(lease.released)

    def test_the_migration_image_carries_what_the_catalogue_phase_loads(self):
        dockerfile=(b.ROOT/'services/ehr-api/Dockerfile').read_text()
        migration=dockerfile[dockerfile.index(' AS migration'):dockerfile.index(' AS runtime')]
        runtime=dockerfile[dockerfile.index(' AS runtime'):]
        # Exactly the four files the loader reads, by name (a seed file's "[n]" pattern copies nothing until it is signed).
        self.assertRegex(migration,r'\nWORKDIR /app\n[\s\S]*\nCOPY --chown=65532:65532 docs/codes/catalog-approvals\.json '
            r'docs/codes/hid-lab-codes\.json docs/codes/hid-medicines\.jso\[n\] docs/codes/hid-lab-tests\.jso\[n\] \./docs/codes/\n')
        # No other COPY in any stage takes anything from docs/.
        self.assertEqual([line for line in dockerfile.splitlines() if line.startswith('COPY') and 'docs' in line],
            ['COPY --chown=65532:65532 docs/codes/catalog-approvals.json docs/codes/hid-lab-codes.json docs/codes/hid-medicines.jso[n] '
             'docs/codes/hid-lab-tests.jso[n] ./docs/codes/'])
        self.assertNotIn('docs/',runtime)
        self.assertEqual(b.CATALOG_SEEDS,{'medicine':'/app/docs/codes/hid-medicines.json','lab_test':'/app/docs/codes/hid-lab-tests.json'})
        # The deploy tool reads the same files from its checkout, by the same names.
        self.assertEqual({pathlib.PurePosixPath(seed).name for seed in b.CATALOG_SEEDS.values()},{'hid-medicines.json','hid-lab-tests.json'})
        # load-catalog.mjs (at /app/services/ehr-api/scripts) reads its approvals and Wave 0 codes from /app/docs/codes.
        loader=(b.ROOT/'services/ehr-api/scripts/load-catalog.mjs').read_text()
        self.assertIn("path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../docs/codes')",loader)
        self.assertEqual(os.path.normpath('/app/services/ehr-api/scripts/../../../docs/codes'),'/app/docs/codes')
        self.assertTrue(all(pathlib.PurePosixPath(seed).parent==pathlib.PurePosixPath('/app/docs/codes') for seed in b.CATALOG_SEEDS.values()))
        for name in ('catalog-approvals.json','hid-lab-codes.json'): self.assertTrue((b.ROOT/'docs/codes'/name).is_file())

if __name__=='__main__': unittest.main()
