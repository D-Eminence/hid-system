import copy
import datetime
import importlib.util
import pathlib
import unittest

spec=importlib.util.spec_from_file_location('production_assessment',pathlib.Path(__file__).with_name('assess-production-runtime.py'))
a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)

class ProductionAssessmentTests(unittest.TestCase):
    def inputs(self):
        source='a'*40;component='notification-worker';image='hid-ci/'+component+':'+source
        now=datetime.datetime.now(datetime.timezone.utc)
        policy={'schema':'hid.production-runtime-assessment-policy/v1',
                'assessed_at':(now-datetime.timedelta(hours=1)).isoformat(),
                'expires_at':(now+datetime.timedelta(days=7)).isoformat(),
                'elf_inventory':{component:{'nodejs/bin/node':'reviewed-native-hash'}}}
        scan={'descriptor':{'version':'0.120.0'},'matches':[],
              'distro':{'name':'debian','version':'13'},'source':{'target':{'userInput':image}}}
        metadata={'Os':'linux','Architecture':'arm64','Id':'sha256:'+'b'*64,
                  'Config':{'Labels':{'org.opencontainers.image.revision':source}}}
        return [component,image,scan,metadata,policy,source]

    def test_exact_inputs_pass(self):a.validate_inputs(*self.inputs())

    def test_drift_denied(self):
        changes=[(0,'ehr-api'),(1,'hid-ci/notification-worker:'+'c'*40),(5,'c'*40)]
        for index,value in changes:
            with self.subTest(index=index):
                args=self.inputs();args[index]=value
                with self.assertRaises(RuntimeError):a.validate_inputs(*args)
        mutations=[lambda p:p[3].update(Architecture='amd64'),lambda p:p[3].update(Os='windows'),
                   lambda p:p[3].update(Id='mutable-image-tag'),
                   lambda p:p[3]['Config']['Labels'].update({'org.opencontainers.image.revision':'d'*40}),
                   lambda p:p[2]['source']['target'].update(userInput='hid-ci/foreign:other'),
                   lambda p:p[2]['distro'].update(version='12'),lambda p:p[2]['distro'].update(name='alpine'),
                   lambda p:p[2].pop('matches'),lambda p:p[2]['descriptor'].pop('version'),
                   lambda p:p[2].update(ignoredMatches=[{'vulnerability':{'severity':'High'}}]),
                   lambda p:p[4].update(schema='hid.staging-runtime-assessment-policy/v1'),
                   lambda p:p[4].update(expires_at='2020-01-01T00:00:00+00:00'),
                   lambda p:p[4].update(expires_at='2099-01-01T00:00:00+00:00'),
                   lambda p:p[4].update(assessed_at='2099-01-01T00:00:00+00:00')]
        for index,mutate in enumerate(mutations):
            with self.subTest(mutation=index):
                args=copy.deepcopy(self.inputs());mutate(args)
                with self.assertRaises(RuntimeError):a.validate_inputs(*args)

    def test_per_finding_expiry_must_be_valid_and_within_policy(self):
        def with_expiry(value):
            args=self.inputs()
            args[4]['findings']=[{'id':'CVE-OTHER'},{'id':'CVE-EXPIRING','expires_at':value}]
            return args
        now=datetime.datetime.now(datetime.timezone.utc)
        a.validate_inputs(*with_expiry((now+datetime.timedelta(days=3)).isoformat()))
        # An already-past per-finding expiry does not block other findings here; native.assess refuses its matches.
        a.validate_inputs(*with_expiry((now-datetime.timedelta(days=1)).isoformat()))
        for value in ((now+datetime.timedelta(days=8)).isoformat(),'2026-12-01T00:00:00','not-a-date',None):
            with self.subTest(value=value), self.assertRaises(RuntimeError):a.validate_inputs(*with_expiry(value))

    def test_committed_policy_renews_the_assessment_and_the_five_libssl3t64_findings_to_2027_01_02_q303(self):
        import json
        policy=json.loads(a.POLICY.read_text())
        expiring={f['id']:f['expires_at'] for f in policy['findings'] if 'expires_at' in f}
        # Q303 A (2026-12-03): renewed for 30 days from the re-check; the five keep the policy's own expiry, never later.
        self.assertEqual(expiring,{'CVE-2026-107493':'2027-01-02T00:00:00+00:00','CVE-2026-124709':'2027-01-02T00:00:00+00:00',
                                  'CVE-2026-84786':'2027-01-02T00:00:00+00:00','CVE-2026-121482':'2027-01-02T00:00:00+00:00',
                                  'CVE-2026-107494':'2027-01-02T00:00:00+00:00'})
        self.assertEqual(policy['assessed_at'],'2026-12-03T00:00:00+00:00')
        self.assertEqual(policy['expires_at'],'2027-01-02T00:00:00+00:00')
        span=datetime.datetime.fromisoformat(policy['expires_at'])-datetime.datetime.fromisoformat(policy['assessed_at'])
        self.assertLessEqual(span,datetime.timedelta(days=30))
        for f in policy['findings']:
            if 'expires_at' in f:
                for text in ('Rechecked 2026-12-01','Q297 A','Rechecked 2026-12-03','Q303 A'):self.assertIn(text,f['rationale'])
        # A Debian fix has shipped for these two (libc6 2.41-12+deb13u5): retired by repinning, not renewed again.
        for f in policy['findings']:
            if f['id'] in ('CVE-2026-5435','CVE-2026-19499'):
                self.assertIn('2.41-12+deb13u5',f['rationale']);self.assertIn('not renewed again',f['rationale'])
        self.assertIn('"Q297 A: renew the five libssl3t64 entries in production-runtime-assessment.json to 2026-12-12 after re-review."',policy['review_basis'])
        self.assertIn('"Approve renewing the production runtime assessment, its five libssl3t64 exceptions and the gateway OpenVEX for up to 30 days from a fresh re-check (Q303 A), renewable the same way each month until a permanent fix ships."',policy['review_basis'])

if __name__=='__main__':unittest.main()
