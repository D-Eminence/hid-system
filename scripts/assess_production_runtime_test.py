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

    def test_committed_policy_deb13u6_repin(self):
        import hashlib,json,re
        policy=json.loads(a.POLICY.read_text())
        # 2026-12-14: the base moves to the 2026-12-09 digest (libc6 2.41-12+deb13u6, Node 22.24.0). The images still
        # drop libssl3t64, libzstd1 and zlib1g in the node-runtime stage (Q304 A).
        self.assertEqual(policy['base_digest'],'sha256:18cfb30cddc42315df630272b093422e18cc692168fc5c0d46b201a1735c250b')
        self.assertEqual(policy['node_source']['node_version'],'22.24.0')
        # Renewed 2026-12-27 under Q303 A from a fresh re-check: at most 30 days.
        self.assertEqual(policy['assessed_at'],'2026-12-27T00:00:00+00:00')
        self.assertEqual(policy['expires_at'],'2027-01-26T00:00:00+00:00')
        span=datetime.datetime.fromisoformat(policy['expires_at'])-datetime.datetime.fromisoformat(policy['assessed_at'])
        self.assertLessEqual(span,datetime.timedelta(days=30))
        # CVE-2026-84243 and CVE-2026-136270 are fixed in libc6 2.41-12+deb13u6 and removed, not renewed. CVE-2026-146837
        # and CVE-2026-146838 (no Debian 13 fix) are on deb13u6 and renewed to 2027-01-26; the GCC entries keep 14.2.0-19.
        gcc={p:'14.2.0-19' for p in ('gcc-14-base','libgcc-s1','libgomp1','libstdc++6')}
        libc6={'libc6':'2.41-12+deb13u6'}
        carried={'CVE-2026-146837':'2027-01-26T00:00:00+00:00','CVE-2026-146838':'2027-01-26T00:00:00+00:00'}
        self.assertEqual({f['id']:f['versions'] for f in policy['findings']},
                         {'CVE-2026-95619':gcc,'CVE-2026-102010':gcc,**{cve:libc6 for cve in carried}})
        for f in policy['findings']:
            self.assertEqual(sorted(f['packages']),sorted(f['versions']))
            self.assertIn(policy['base_digest'],f['rationale'])
            self.assertIn('libc6-deb13u6-runtime-evidence.json',f['rationale'])
            self.assertIn('Rechecked 2026-12-27 for the renewal to 2027-01-26 (libc6-deb13u6-recheck-runtime-evidence.json)',f['rationale'])
            if f['id'] in carried:
                self.assertEqual(f['expires_at'],carried[f['id']])
                self.assertEqual(f['justification'],'vulnerable_code_not_in_execute_path')
            else:
                self.assertNotIn('expires_at',f)
                self.assertIn('Rechecked 2026-12-03 under Q304 A',f['rationale'])
                self.assertIn('Rechecked 2026-12-14 for the repin',f['rationale'])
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
        # Every cited base evidence file is the committed one, byte for byte (Node 22.23.4, zlib deb13u1, Node 22.23.5,
        # the deb13u5 repin and recheck, the deb13u6 repin and its 2026-12-27 recheck).
        evidence_files=[n for n in policy['native_evidence_provenance'] if n.endswith('-runtime-evidence.json')]
        self.assertEqual(evidence_files,['node-22.23.4-runtime-evidence.json','zlib-deb13u1-runtime-evidence.json',
                                         'node-22.23.5-runtime-evidence.json','libc6-deb13u5-runtime-evidence.json',
                                         'libc6-deb13u5-recheck-runtime-evidence.json','libc6-deb13u6-runtime-evidence.json',
                                         'libc6-deb13u6-recheck-runtime-evidence.json'])
        for name in evidence_files:
            digest=policy['native_evidence_provenance'][name]
            self.assertEqual(hashlib.sha256((a.ROOT/'security'/name).read_bytes()).hexdigest(),digest,name)
        evidence=json.loads((a.ROOT/'security/libc6-deb13u5-runtime-evidence.json').read_text())
        recheck=json.loads((a.ROOT/'security/libc6-deb13u5-recheck-runtime-evidence.json').read_text())
        repin=json.loads((a.ROOT/'security/libc6-deb13u6-runtime-evidence.json').read_text())
        self.assertEqual(repin['base_digest'],policy['base_digest'])
        # The deb13u5 evidence describes the previous base, the one this repin replaces.
        self.assertEqual(evidence['base_digest'],repin['previous_base_digest'])
        self.assertEqual(recheck['base_digest'],repin['previous_base_digest'])
        self.assertEqual(repin['elf_diff']['elf_count'],277)
        # Exactly these eight base ELFs change (node and seven libc6 ELFs); an evidence file that omits one, or adds
        # another, fails here, and every other base ELF hash is the previous base's.
        lib='usr/lib/aarch64-linux-gnu/'
        self.assertEqual(set(repin['elf_diff']['changed']),
                         {'nodejs/bin/node',lib+'libc.so.6',lib+'ld-linux-aarch64.so.1',lib+'libmvec.so.1',
                          lib+'gconv/IBM1390.so',lib+'gconv/IBM1399.so',lib+'gconv/ISO-2022-CN-EXT.so',lib+'gconv/UHC.so'})
        self.assertEqual(repin['elf_diff']['added'],[]);self.assertEqual(repin['elf_diff']['removed'],[])
        for path,change in repin['elf_diff']['changed'].items():
            self.assertEqual(base[path],change['sha256'],path)
        self.assertEqual(base['nodejs/bin/node'],repin['node_binary']['sha256'])
        self.assertEqual(sorted(repin['findings']),sorted(carried))
        approval='"Approve removing the unused OpenSSL, zlib and zstd libraries from the backend images and moving to the newer base, re-checked before release (Q304 A)"'
        self.assertIn(approval,evidence['owner_approval'])
        # Approval lock. No entry may still await approval (the gate also refuses those), and Q304 A covers only the
        # GCC findings it was given for: it was about removing OpenSSL, zlib and zstd, not these libc6 advisories.
        for f in policy['findings']:
            self.assertNotIn('PENDING OWNER APPROVAL',f['rationale'],f['id'])
            (self.assertNotIn if f['id'] in carried else self.assertIn)(approval,f['rationale'],f['id'])
        # The 2026-12-09 deb13u5 entries were approved under Q305 A; that record stays in review_basis and in the recheck evidence.
        q305_marker='OWNER APPROVAL for CVE-2026-136270, CVE-2026-146837 and CVE-2026-146838: '
        self.assertEqual(policy['review_basis'].count(q305_marker),1)
        q305=re.match(r'[^"]*("[^"]+ \(Q(\d+) [A-Z]\)")',policy['review_basis'].split(q305_marker,1)[1])
        self.assertIsNotNone(q305)
        self.assertEqual(int(q305.group(2)),305)
        self.assertIn(q305.group(1),recheck['owner_approval'])
        # The entries carried to deb13u6 need their own verbatim approval: a quoted decision later than Q305, recorded in
        # review_basis under the marker naming the two ids and the new version, and the same quote in each of the two
        # rationales and in the deb13u6 evidence. No earlier quoted decision (Q305 A, Q304 A or any other) may be reused.
        marker='OWNER APPROVAL for CVE-2026-146837 and CVE-2026-146838 on libc6 2.41-12+deb13u6: '
        self.assertEqual(policy['review_basis'].count(marker),1)
        before,after=policy['review_basis'].split(marker,1)
        self.assertNotIn('PENDING OWNER APPROVAL',policy['review_basis'])
        quote=re.match(r'[^"]*("[^"]+ \(Q(\d+) [A-Z]\)")',after)
        self.assertIsNotNone(quote,'no quoted owner decision after the marker')
        self.assertGreater(int(quote.group(2)),305)
        older={int(n) for n in re.findall(r'\bQ(\d+) [A-Z]\b',before)}
        self.assertNotIn(int(quote.group(2)),older)
        self.assertNotIn(quote.group(1),before)
        self.assertNotEqual(quote.group(1),approval)
        self.assertNotEqual(quote.group(1),q305.group(1))
        for f in policy['findings']:
            if f['id'] in carried:
                self.assertIn('Owner approval: '+quote.group(1),f['rationale'],f['id'])
                self.assertNotIn(q305.group(1),f['rationale'],f['id'])
        self.assertIn(quote.group(1),repin['owner_approval'])
        # The 2026-12-27 renewal carries the two libc6 entries past the date Q306 A gave them, so it needs its own quoted
        # decision, later than Q306, in review_basis, in both rationales and in the recheck evidence. The recheck
        # describes this same base and the same ELFs.
        self.assertEqual(int(quote.group(2)),306)
        renewal=json.loads((a.ROOT/'security/libc6-deb13u6-recheck-runtime-evidence.json').read_text())
        self.assertEqual(renewal['base_digest'],policy['base_digest'])
        self.assertEqual(set(renewal['inventory']['components']),set(inventory))
        for component,row in renewal['inventory']['components'].items():
            self.assertEqual((row['equal'],row['mismatch'],row['missing'],row['extra']),(277,[],[],[]),component)
        marker='OWNER APPROVAL for renewing CVE-2026-146837 and CVE-2026-146838 on libc6 2.41-12+deb13u6 past 2 Jan 2027: '
        self.assertEqual(policy['review_basis'].count(marker),1)
        before,after=policy['review_basis'].split(marker,1)
        renewed=re.match(r'[^"]*("[^"]+ \(Q(\d+) [A-Z]\)")',after)
        self.assertIsNotNone(renewed,'no quoted owner decision for the renewal')
        self.assertGreater(int(renewed.group(2)),306)
        self.assertNotIn(int(renewed.group(2)),{int(n) for n in re.findall(r'\bQ(\d+) [A-Z]\b',before)})
        self.assertNotIn(renewed.group(1),before)
        for f in policy['findings']:
            if f['id'] in carried:
                self.assertIn('Owner approval for the renewal: '+renewed.group(1),f['rationale'],f['id'])
        self.assertIn(renewed.group(1),renewal['owner_approval'])
        self.assertNotIn('PENDING OWNER APPROVAL',renewal['owner_approval'])
        self.assertIn('"Q297 A: renew the five libssl3t64 entries in production-runtime-assessment.json to 2026-12-12 after re-review."',policy['review_basis'])
        self.assertIn('"Approve renewing the production runtime assessment, its five libssl3t64 exceptions and the gateway OpenVEX for up to 30 days from a fresh re-check (Q303 A), renewable the same way each month until a permanent fix ships."',policy['review_basis'])
        self.assertIn('OWNER APPROVAL: D-Eminence, verbatim in the coordinator\'s chat on 2026-12-03: '+approval,policy['review_basis'])

if __name__=='__main__':unittest.main()
