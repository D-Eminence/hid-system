import datetime, hashlib, importlib.util, io, json, pathlib, tarfile, tempfile, unittest
from unittest import mock
spec = importlib.util.spec_from_file_location('assessment', pathlib.Path(__file__).with_name('assess-staging-runtime.py'))
a = importlib.util.module_from_spec(spec)
spec.loader.exec_module(a)

class AssessmentGuards(unittest.TestCase):
    def exercise(self, mutate=lambda policy, scan, metadata: None, changed_binary=False, affected_import=False, production=False, imports=None):
        with tempfile.TemporaryDirectory() as directory:
            root=pathlib.Path(directory); (root/'security').mkdir()
            binary=b'\x7fELF'+b'fixture native binary'
            policy={'expires_at':(datetime.datetime.now(datetime.timezone.utc)+datetime.timedelta(days=1)).isoformat(),
                    'elf_inventory':{'notification-worker':{'nodejs/bin/node':hashlib.sha256(binary).hexdigest()}},
                    'findings':[{'id':'CVE-ASSESSMENT','packages':['libc6'],'versions':{'libc6':'exact'},
                                 'justification':'vulnerable_code_not_in_execute_path','rationale':'fixture'}]}
            scan={'matches':[{'vulnerability':{'id':'CVE-ASSESSMENT','severity':'High'},
                              'artifact':{'name':'libc6','version':'exact','purl':'pkg:deb/libc6@exact'}}]}
            metadata={'Id':'sha256:'+'a'*64,'Architecture':'arm64','Os':'linux'}
            mutate(policy,scan,metadata)
            selected=root/'security'/('override-runtime-assessment.json' if production else 'production-runtime-assessment.json')
            selected.write_text(json.dumps(policy))
            def docker(*args):
                return json.dumps([metadata]) if args[1:3]==('image','inspect') else 'fixture-container'
            def export(args,**kwargs):
                if args[1]=='export':
                    payload=binary+b'changed' if changed_binary else binary
                    with tarfile.open(args[3],'w') as archive:
                        member=tarfile.TarInfo('nodejs/bin/node');member.size=len(payload)
                        archive.addfile(member,io.BytesIO(payload))
            with mock.patch.object(a,'ROOT',root),mock.patch.object(a,'run',docker),mock.patch.object(a.subprocess,'run',export),\
                    mock.patch.object(a,'elf_imports',return_value=imports if imports is not None else (['strfmon'] if affected_import else [])):
                a.assess('notification-worker','fixture-image',scan,root/'evidence',
                         policy_file=selected if production else None,
                         author='HID production assessment' if production else 'HID staging runtime assessment')
            receipt=json.loads((root/'evidence/runtime-assessment.json').read_text())
            self.assertEqual(receipt['image_id'],metadata['Id'])
            self.assertEqual(receipt['raw_high_matches'],1)
            self.assertEqual(receipt['policy_sha256'],hashlib.sha256(selected.read_bytes()).hexdigest())
            self.assertEqual(json.loads((root/'evidence/runtime.vex.json').read_text())['author'],
                             'HID production assessment' if production else 'HID staging runtime assessment')

    def test_exact_reviewed_image_passes(self): self.exercise()
    def test_policy_file_override_is_exact_and_does_not_fall_back_to_policy_path(self): self.exercise(production=True)
    def test_every_component_uses_the_production_policy(self):
        for component in ('identity-api','ehr-api','lab-api','pharmacy-api','ocr-api','ocr-worker','outreach-api',
                          'notification-api','notification-worker','event-dispatcher','support-api','database-migration'):
            self.assertEqual(a.policy_path(component), a.ROOT/'security/production-runtime-assessment.json')
    def test_native_drift_blocks(self):
        with self.assertRaisesRegex(RuntimeError,'inventory changed'):self.exercise(changed_binary=True)
    def test_affected_import_blocks(self):
        with self.assertRaisesRegex(RuntimeError,'execution path'):self.exercise(affected_import=True)
    def test_catopen_import_blocks(self):
        with self.assertRaisesRegex(RuntimeError,'Affected glibc function'):self.exercise(imports=['setlocale','catopen'])
    def test_locale_query_and_wide_char_imports_pass(self): self.exercise(imports=['setlocale','wcrtomb','wcsnrtombs'])
    def test_zlib_gz_write_import_blocks(self):
        for name in ('gzwrite','gzprintf','gzdopen','gzclearerr'):
            with self.subTest(name=name), self.assertRaisesRegex(RuntimeError,'zlib gzFile'):self.exercise(imports=['deflate',name])
    def test_zlib_stream_imports_pass(self): self.exercise(imports=['compress','deflate','inflateInit_','uncompress'])
    def test_proposed_findings_are_not_admitted(self):
        def propose(p,s,m):
            p['proposed_findings']={'findings':[dict(p['findings'][0],id='CVE-PROPOSED')]}
            s['matches'][0]['vulnerability'].update(id='CVE-PROPOSED')
        with self.assertRaisesRegex(RuntimeError,'Unassessed'):self.exercise(propose)
    def test_finding_pending_owner_approval_blocks(self):
        def pending(p,s,m):
            p['findings'][0]['rationale']='fixture. Owner approval: PENDING OWNER APPROVAL.'
        with self.assertRaisesRegex(RuntimeError,'CVE-ASSESSMENT awaits owner approval'):self.exercise(pending)
        with self.assertRaisesRegex(RuntimeError,'awaits owner approval'):self.exercise(pending,production=True)
    def test_unmatched_pending_finding_does_not_admit_or_block_others(self):
        def other_pending(p,s,m):
            p['findings'].append(dict(p['findings'][0],id='CVE-PENDING',rationale='PENDING OWNER APPROVAL'))
        self.exercise(other_pending)
    def test_unknown_advisory_blocks(self):
        with self.assertRaisesRegex(RuntimeError,'Unassessed'):self.exercise(lambda p,s,m:s['matches'][0]['vulnerability'].update(id='CVE-NEW'))
    def test_changed_package_version_blocks(self):
        with self.assertRaisesRegex(RuntimeError,'Unassessed'):self.exercise(lambda p,s,m:s['matches'][0]['artifact'].update(version='changed'))
    def test_critical_never_suppressed(self):
        with self.assertRaisesRegex(RuntimeError,'Unassessed'):self.exercise(lambda p,s,m:s['matches'][0]['vulnerability'].update(severity='Critical'))
    def test_expired_assessment_blocks(self):
        with self.assertRaisesRegex(RuntimeError,'expired'):self.exercise(lambda p,s,m:p.update(expires_at='2020-01-01T00:00:00+00:00'))
    def test_unexpired_per_finding_expiry_passes(self):
        future=(datetime.datetime.now(datetime.timezone.utc)+datetime.timedelta(hours=1)).isoformat()
        self.exercise(lambda p,s,m:p['findings'][0].update(expires_at=future))
        self.exercise(lambda p,s,m:p['findings'][0].update(expires_at=future),production=True)
    def test_expired_per_finding_expiry_blocks_only_that_finding(self):
        def expire(p,s,m):
            p['findings'][0]['expires_at']='2020-01-01T00:00:00+00:00'
        with self.assertRaisesRegex(RuntimeError,'Finding assessment expired for CVE-ASSESSMENT'):self.exercise(expire)
        with self.assertRaisesRegex(RuntimeError,'Finding assessment expired'):self.exercise(expire,production=True)
        def other_expired(p,s,m):
            p['findings'].append(dict(p['findings'][0],id='CVE-OTHER',expires_at='2020-01-01T00:00:00+00:00'))
        self.exercise(other_expired)
    def test_malformed_per_finding_expiry_blocks(self):
        for value in ('2099-01-01T00:00:00','not-a-date',None):
            with self.subTest(value=value), self.assertRaisesRegex(RuntimeError,'Finding assessment expired'):
                self.exercise(lambda p,s,m:p['findings'][0].update(expires_at=value))
    def test_per_finding_expiry_boundary(self):
        at=datetime.datetime(2026,12,1,tzinfo=datetime.timezone.utc)
        self.assertTrue(a.finding_current('2026-12-01T00:00:00+00:00',at-datetime.timedelta(seconds=1)))
        self.assertFalse(a.finding_current('2026-12-01T00:00:00+00:00',at))
    def test_other_platform_blocks(self):
        with self.assertRaisesRegex(RuntimeError,'ARM64'):self.exercise(lambda p,s,m:m.update(Architecture='amd64'))

if __name__=='__main__':unittest.main()
