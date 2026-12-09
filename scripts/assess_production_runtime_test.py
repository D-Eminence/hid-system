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

    def test_committed_policy_q304_newer_base_without_openssl_zlib_zstd(self):
        import hashlib,json,re
        policy=json.loads(a.POLICY.read_text())
        # Q304 A (2026-12-03): the base moves to the 2026-11-25 digest and the images drop libssl3t64, libzstd1 and zlib1g.
        self.assertEqual(policy['base_digest'],'sha256:ac59d472876898dec74a0299bda277f68805a6db49236f46157ed2c330b2db34')
        # The Q303 A window is kept: assessed no later than the first build, at most 30 days.
        self.assertEqual(policy['assessed_at'],'2026-12-03T00:00:00+00:00')
        self.assertEqual(policy['expires_at'],'2027-01-02T00:00:00+00:00')
        span=datetime.datetime.fromisoformat(policy['expires_at'])-datetime.datetime.fromisoformat(policy['assessed_at'])
        self.assertLessEqual(span,datetime.timedelta(days=30))
        # The three Q304 A findings remain, at the versions the new base ships; the nine libssl3t64 entries are removed
        # (the package is gone) and CVE-2026-5435 and CVE-2026-19499 are retired (fixed in libc6 2.41-12+deb13u5).
        gcc={p:'14.2.0-19' for p in ('gcc-14-base','libgcc-s1','libgomp1','libstdc++6')}
        libc6={'libc6':'2.41-12+deb13u5'}
        # 2026-12-09: CVE-2026-136270 (Debian fix exists; expires 2026-12-23), CVE-2026-146837 and CVE-2026-146838
        # (wont-fix; expire with the policy, 2027-01-02) on the same libc6.
        added={'CVE-2026-136270':'2026-12-23T00:00:00+00:00','CVE-2026-146837':'2027-01-02T00:00:00+00:00',
               'CVE-2026-146838':'2027-01-02T00:00:00+00:00'}
        self.assertEqual({f['id']:f['versions'] for f in policy['findings']},
                         {'CVE-2026-95619':gcc,'CVE-2026-102010':gcc,'CVE-2026-84243':libc6,
                          **{cve:libc6 for cve in added}})
        for f in policy['findings']:
            self.assertEqual(sorted(f['packages']),sorted(f['versions']))
            self.assertIn('sha256:ac59d472876898dec74a0299bda277f68805a6db49236f46157ed2c330b2db34',f['rationale'])
            if f['id'] in added:
                self.assertEqual(f['expires_at'],added[f['id']])
                self.assertEqual(f['justification'],'vulnerable_code_not_in_execute_path')
                self.assertIn('libc6-deb13u5-recheck-runtime-evidence.json',f['rationale'])
            else:
                self.assertNotIn('expires_at',f)
                self.assertIn('Rechecked 2026-12-03 under Q304 A',f['rationale'])
        # No reviewed ELF belongs to a removed package; every component has the 277 base ELFs, plus the
        # eight Argon2 prebuilds for the three images that carry argon2.
        inventory=policy['elf_inventory']
        base=None
        for component,entries in inventory.items():
            for path in entries:
                self.assertNotRegex(path,r'(^|/)(lib(ssl|crypto|z|zstd)\.so|engines-3/)')
            own={k:v for k,v in entries.items() if not k.startswith('app/')}
            self.assertEqual(len(own),277,component)
            base=base or own;self.assertEqual(own,base,component)
            self.assertEqual(len(entries)-len(own),8 if component in ('identity-api','ehr-api','database-migration') else 0,component)
        self.assertEqual(len(inventory),12)
        # Every cited base evidence file is the committed one, byte for byte (Node 22.23.4, zlib deb13u1, Node 22.23.5, this repin).
        evidence_files=[n for n in policy['native_evidence_provenance'] if n.endswith('-runtime-evidence.json')]
        self.assertEqual(evidence_files,['node-22.23.4-runtime-evidence.json','zlib-deb13u1-runtime-evidence.json',
                                         'node-22.23.5-runtime-evidence.json','libc6-deb13u5-runtime-evidence.json',
                                         'libc6-deb13u5-recheck-runtime-evidence.json'])
        for name in evidence_files:
            digest=policy['native_evidence_provenance'][name]
            self.assertEqual(hashlib.sha256((a.ROOT/'security'/name).read_bytes()).hexdigest(),digest,name)
        evidence=json.loads((a.ROOT/'security/libc6-deb13u5-runtime-evidence.json').read_text())
        self.assertEqual(evidence['base_digest'],policy['base_digest'])
        self.assertEqual(evidence['elf_diff']['elf_count'],277)
        recheck=json.loads((a.ROOT/'security/libc6-deb13u5-recheck-runtime-evidence.json').read_text())
        self.assertEqual(recheck['base_digest'],policy['base_digest'])
        self.assertEqual(sorted(recheck['findings']),sorted(added))
        approval='"Approve removing the unused OpenSSL, zlib and zstd libraries from the backend images and moving to the newer base, re-checked before release (Q304 A)"'
        self.assertIn(approval,evidence['owner_approval'])
        # Approval lock. No entry may still await approval (the gate also refuses those), and Q304 A covers only the
        # three findings it was given for: it was about removing OpenSSL, zlib and zstd, not these libc6 advisories.
        for f in policy['findings']:
            self.assertNotIn('PENDING OWNER APPROVAL',f['rationale'],f['id'])
            (self.assertNotIn if f['id'] in added else self.assertIn)(approval,f['rationale'],f['id'])
        # The 2026-12-09 entries need their own verbatim approval: a quoted decision later than Q304, recorded in
        # review_basis under the marker naming the three ids, and the same quote in each rationale and in the evidence.
        marker='OWNER APPROVAL for CVE-2026-136270, CVE-2026-146837 and CVE-2026-146838: '
        self.assertEqual(policy['review_basis'].count(marker),1)
        self.assertNotIn('PENDING OWNER APPROVAL',policy['review_basis'])
        quote=re.match(r'[^"]*("[^"]+ \(Q(\d+) [A-Z]\)")',policy['review_basis'].split(marker,1)[1])
        self.assertIsNotNone(quote,'no quoted owner decision after the marker')
        self.assertGreater(int(quote.group(2)),304)
        self.assertNotEqual(quote.group(1),approval)
        for f in policy['findings']:
            if f['id'] in added:self.assertIn('Owner approval: '+quote.group(1),f['rationale'],f['id'])
        self.assertIn(quote.group(1),recheck['owner_approval'])
        self.assertIn('"Q297 A: renew the five libssl3t64 entries in production-runtime-assessment.json to 2026-12-12 after re-review."',policy['review_basis'])
        self.assertIn('"Approve renewing the production runtime assessment, its five libssl3t64 exceptions and the gateway OpenVEX for up to 30 days from a fresh re-check (Q303 A), renewable the same way each month until a permanent fix ships."',policy['review_basis'])
        self.assertIn('OWNER APPROVAL: D-Eminence, verbatim in the coordinator\'s chat on 2026-12-03: '+approval,policy['review_basis'])

if __name__=='__main__':unittest.main()
