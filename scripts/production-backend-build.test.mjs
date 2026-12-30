import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync,mkdtempSync,mkdirSync,copyFileSync,rmSync,existsSync,statSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,posix} from 'node:path';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {execFileSync} from 'node:child_process';
import {selectComponents,componentConfig,components,assertScan,runtimePolicyPath,assertPublicationContext,assertAssessmentBinding,assertGatewayVex,gatewayVexPath,
  gatewayBoundFiles,gatewayBoundFileHashes,loadGatewayVex,componentsForPath,changedPaths,selectChanged,maxChangedPaths,
  outsideTestInputs,releasedBase,releaseBranch,selectionOutputs,workflowPath,gatewayInputsChanged,isGatewayInput} from './production-backend-build.mjs';

test('publication accepts only the approved Novu backend branch and exact repository context',()=>{
  const env={GITHUB_REPOSITORY:'D-Eminence/hid-system',GITHUB_REPOSITORY_ID:'1317340803',
    GITHUB_REPOSITORY_OWNER_ID:'182018869',GITHUB_EVENT_NAME:'push',GITHUB_REF:'refs/heads/staging-novu-ci-20261005'};
  assert.doesNotThrow(()=>assertPublicationContext(env));
  for(const [key,value] of [['GITHUB_REF','refs/heads/main'],['GITHUB_REF','refs/heads/staging'],
    ['GITHUB_EVENT_NAME','pull_request'],['GITHUB_REPOSITORY_ID','999'],['GITHUB_REPOSITORY_OWNER_ID','999']]) {
    assert.throws(()=>assertPublicationContext({...env,[key]:value}),/Publication context rejected/);
  }
});
test('production workflow edits rebuild every backend component',()=>{
  assert.deepEqual(selectComponents(['.github/workflows/production-backend-images.yml']),components);
  assert.deepEqual(selectComponents(['.github/workflows/production-backend-rollback.yml']),components);
});
test('production EHR and migration use the independent production inventory policy',()=>{
  assert.equal(runtimePolicyPath('ehr-api'),'security/production-runtime-assessment.json');
  assert.equal(runtimePolicyPath('database-migration'),'security/production-runtime-assessment.json');
});
test('production Identity and workers do not inherit staging assessment policies',()=>{
  assert.equal(runtimePolicyPath('identity-api'),'security/production-runtime-assessment.json');
  assert.equal(runtimePolicyPath('notification-worker'),'security/production-runtime-assessment.json');
  assert.equal(runtimePolicyPath('database-migration'),'security/production-runtime-assessment.json');
});
test('frontend-only changes do not build backend images',()=>assert.deepEqual(selectComponents(['apps/web/src/App.tsx']),[]));
test('Novu worker changes select only its image',()=>assert.deepEqual(selectComponents(['services/notification-worker/src/worker.ts']),['notification-worker']));
test('scoped Novu dispatch builds only worker and migration',()=>assert.deepEqual(selectComponents([],'novu-update'),['notification-worker','database-migration']));
test('scoped admin correction builds only Identity and migration',()=>assert.deepEqual(selectComponents([],'admin-update'),['identity-api','database-migration']));
test('patient chat release builds exactly its three APIs and compatible migration runner',()=>assert.deepEqual(selectComponents([],'patient-chat-update'),['identity-api','ehr-api','lab-api','database-migration']));
test('production policy edits rebuild every component for fresh native verification',()=>assert.deepEqual(selectComponents(['security/production-runtime-assessment.json']),components));
test('a migration with its ledger entry rebuilds only the migration runner and the changed services',()=>assert.deepEqual(
  selectComponents(['scripts/verify-migration-ledger.mjs','services/ehr-api/database/migrations/0095_example.sql','services/identity-api/src/app.module.ts',
    'release/config/components.json','config/production-schema-compatibility.json','docs/DATABASE.md']),
  // identity-api, ocr-api, ocr-worker and outreach-api specs read every migration (see outsideTestInputs).
  ['identity-api','ehr-api','ocr-api','ocr-worker','outreach-api','database-migration']));
test('build, evidence and deployment controller scripts rebuild and redeploy every component',()=>{
  for(const p of ['scripts/production_deployment.py','scripts/production_deployment_core.py','scripts/production-deployment.mjs',
    'scripts/verify-production-approval.py','scripts/production_release_compatibility.py','scripts/production-backend-build.mjs',
    'scripts/production-backend-build.test.mjs','scripts/install-production-scanners.mjs','scripts/assess-production-runtime.py',
    'scripts/assess-staging-runtime.py','package.json','.dockerignore','.gitattributes'])
    assert.deepEqual(selectComponents([p]),components,p);
});
test('the Node image check and the node-runtime contract it reads rebuild and re-check every component',()=>{
  for(const p of ['scripts/check-node-image.mjs','scripts/verify-node-runtime-base.mjs'])
    assert.deepEqual(selectComponents([p]),components,p);
  // Its test runs in the select job on every run and selects no image.
  assert.deepEqual(selectComponents(['scripts/tests/check-node-image.test.mjs']),[]);
});
test('an unknown path under scripts/ or packages/ selects all 13 components',()=>{
  assert.equal(components.length,13);
  for(const p of ['scripts/new-helper.mjs','scripts/attestation.mjs','scripts/apply-something.py','scripts/run-container-database-acceptance.sh',
    'scripts/newdir/tool.mjs','scripts/verify-prebaseline-git.sh','packages/new-shared/src/index.ts','packages/README.md'])
    assert.deepEqual(selectComponents([p]),components,p);
});
test('a pure docs/ or scripts/tests/ change selects no component',()=>{
  assert.deepEqual(selectComponents(['docs/INTERFACE_CONTRACT.md','docs/EHR_PLANNED_CONTRACT.md']),[]);
  assert.deepEqual(selectComponents(['scripts/tests/hid-lab-codes.test.mjs','scripts/tests/fixtures/a.json']),[]);
  assert.deepEqual(selectComponents(['docs/INTERFACE_CONTRACT.md','scripts/tests/hid-lab-codes.test.mjs']),[]);
});
test('docs/codes selects the migration image, which carries it for the governed catalogue load (ORD-7)',()=>{
  for(const p of ['docs/codes/catalog-approvals.json','docs/codes/hid-lab-codes.json','docs/codes/hid-medicines.json',
    'docs/codes/hid-lab-tests.json'])
    assert.deepEqual(selectComponents([p]),['database-migration'],p);
  assert.deepEqual(selectComponents(['docs/INTERFACE_CONTRACT.md','docs/codes/hid-lab-codes.json','scripts/tests/hid-lab-codes.test.mjs']),
    ['database-migration']);
});
test('scripts and packages that no image or production build uses select no component',()=>{
  for(const p of ['scripts/tuf-staging-migration-rehearsal.mjs','scripts/staging-backend-build.mjs','scripts/verify-container-platform.mjs',
    'scripts/verify-platform-graph.mjs','scripts/test_production_deployment_core.py','scripts/assess_production_runtime_test.py',
    'scripts/staging-backend-build.test.mjs','packages/ui/src/Button.tsx','packages/offline/src/index.ts','packages/telemetry/src/index.ts',
    'packages/identity-browser-client/src/index.ts','security/npm-audit-exceptions.json','security/staging-ehr-runtime-assessment.json',
    'security/node-22.23.5-runtime-evidence.json','security/STAGING_NOVU_RUNTIME_ASSESSMENT.md','.github/workflows/tuf-local-gates.yml',
    'release/config/components.json','infra/terraform/main.tf','tools/tuf-release/go.mod','README.md','config/production-schema-compatibility.json'])
    assert.deepEqual(selectComponents([p]),[],p);
});
test('paths that match no rule, and unknown services or security files, select all 13 components',()=>{
  for(const p of ['Makefile','new-top-level/x.json','config/new.json','services/new-service/src/main.ts','security/new-policy.json',
    '"quoted/\\303\\251.txt"','','/etc/passwd','services/ehr-api/../../x'])
    assert.deepEqual(selectComponents([p]),components,JSON.stringify(p));
});
test('shared server packages select their consumers and the migration runner',()=>{
  assert.deepEqual(selectComponents(['packages/server-telemetry/src/index.ts']),components.filter(c=>c!=='gateway'));
  assert.deepEqual(selectComponents(['packages/api-client/package.json']),
    ['ehr-api','lab-api','pharmacy-api','ocr-api','outreach-api','database-migration']);
});
test('closed fail-open gaps: workload token agent, ehr-api package files and Dockerfile',()=>{
  assert.deepEqual(selectComponents(['services/workload-token-agent/src/agent.mjs']),['identity-api']);
  for(const p of ['services/ehr-api/package.json','services/ehr-api/package-lock.json','services/ehr-api/Dockerfile'])
    assert.deepEqual(selectComponents([p]),['ehr-api','database-migration'],p);
  assert.deepEqual(selectComponents(['scripts/local-environment.mjs']),['database-migration']);
});
test('ehr-api and lab-api build inputs select the migration rehearsal that runs their built output',()=>{
  for(const p of ['services/ehr-api/src/main.ts','services/ehr-api/src/ehr/patient-records/patient-evidence.service.ts',
    'services/ehr-api/tsconfig.build.json','services/ehr-api/nest-cli.json'])
    assert.deepEqual(selectComponents([p]),['ehr-api','database-migration'],p);
  for(const p of ['services/lab-api/src/lab/patient-results.service.ts','services/lab-api/src/new-file.ts',
    'services/lab-api/package.json','services/lab-api/package-lock.json','services/lab-api/tsconfig.json','services/lab-api/Dockerfile'])
    assert.deepEqual(selectComponents([p]),['lab-api','database-migration'],p);
  // Jest specs and the test/ directory are not compiled into dist or copied into the migration image.
  assert.deepEqual(selectComponents(['services/ehr-api/src/main.spec.ts']),['ehr-api']);
  assert.deepEqual(selectComponents(['services/lab-api/src/lab/lab.service.spec.ts']),['lab-api']);
  assert.deepEqual(selectComponents(['services/ehr-api/test/fixtures/legacy-identity.sample.json']),['ehr-api']);
  // Other services are not built by the rehearsal.
  assert.deepEqual(selectComponents(['services/pharmacy-api/src/main.ts']),['pharmacy-api']);
});
test('every .dockerignore, including a per-Dockerfile one, rebuilds every component',()=>{
  for(const c of components){
    const {dockerfile}=componentConfig(c);
    assert.deepEqual(selectComponents([`${dockerfile}.dockerignore`]),components,`${dockerfile}.dockerignore`);
  }
  for(const p of ['.dockerignore','services/ehr-api/Dockerfile.dockerignore','gateway/Dockerfile.dockerignore','apps/web/.dockerignore'])
    assert.deepEqual(selectComponents([p]),components,p);
});
test('files that service tests read from outside the service select the reading service',()=>{
  const cases=[
    ['services/ehr-api/database/migrations/0120_x.sql',['identity-api','ehr-api','ocr-api','ocr-worker','outreach-api','database-migration']],
    ['services/ehr-api/database/runtime-grants.sql',['ehr-api','ocr-worker','outreach-api','database-migration']],
    ['services/ehr-api/database/tests/schema.integration.sql',['ehr-api','ocr-worker','outreach-api','database-migration']],
    ['services/ehr-api/test/fixtures/order-route-cannot-complete-reasons.sql',['ehr-api','lab-api','pharmacy-api']],
    ['services/ehr-api/src/ehr/patient-records/patient-evidence.policy.ts',['ehr-api','lab-api','database-migration']],
    ['services/ehr-api/test/fixtures/national-sensitive-lab-tests.json',['ehr-api','lab-api']],
    ['services/ehr-api/test/fixtures/national-ordinary-lab-tests.json',['ehr-api','lab-api']],
    ['services/ehr-api/test/fixtures/sensitive-test-names-7-dec-2026.json',['ehr-api','lab-api']],
    ['services/ehr-api/test/database/registration-case-list.integration.sql',['identity-api','ehr-api']],
    ['services/ehr-api/test/database/own-password-and-name.integration.sql',['identity-api','ehr-api']],
    ['services/ehr-api/test/database/registration-second-approval.integration.sql',['identity-api','ehr-api']],
    ['services/ehr-api/test/database/outreach-sensitive-follow-ups.integration.sql',['ehr-api','outreach-api']],
    ['services/ocr-worker/src/reading/contract.ts',['ocr-api','ocr-worker']],
    ['services/ocr-worker/package.json',['ocr-worker']],
    ['services/identity-api/src/identity/dto/authorize-outreach.dto.ts',['identity-api','outreach-api']],
    ['services/identity-api/src/identity/dto/support-health-id-matches.dto.ts',['identity-api','support-api']],
    ['gateway/nginx.conf.template',['outreach-api','gateway']],
    ['gateway/proxy-headers.conf',['gateway']],
    ['infra/aws/runtime/workload-issuer/issuer.mjs',['identity-api']],
    ['infra/aws/runtime/other/x.mjs',[]],
  ];
  for(const [p,expected] of cases) assert.deepEqual(selectComponents([p]),components.filter(c=>expected.includes(c)),p);
  // A reader never narrows a rule that already selects all 13.
  assert.deepEqual(selectComponents(['services/ehr-api/database/migrations/../../x']),components);
});
test('a migration PR with its ledger and rehearsal scripts no longer rebuilds all 13',()=>assert.deepEqual(selectComponents([
  'scripts/verify-migration-ledger.mjs','scripts/tuf-staging-migration-rehearsal.mjs','services/ehr-api/database/migrations/0137_example.sql',
  'services/ehr-api/database/runtime-grants.sql','services/identity-api/src/app.module.ts','release/migration/manifest.json']),
  ['identity-api','ehr-api','ocr-api','ocr-worker','outreach-api','database-migration']));
test('an empty change list or more than the review limit selects all 13 components',()=>{
  assert.deepEqual(selectComponents([]),components);
  assert.deepEqual(selectComponents(undefined),components);
  assert.deepEqual(selectComponents(Array.from({length:maxChangedPaths+1},(_,i)=>`docs/${i}.md`)),components);
  assert.deepEqual(selectComponents(Array.from({length:maxChangedPaths},(_,i)=>`docs/${i}.md`)),[]);
});
test('a bad, zero or missing base, a failing diff or an empty diff selects all 13 components',()=>{
  const base='a'.repeat(40);
  const fail=()=>{throw Error('fatal: bad object');};
  for(const b of [undefined,'','0'.repeat(40),'abc','A'.repeat(40),'g'.repeat(40),`${base}\n`])
    assert.deepEqual(selectChanged(b,()=>'docs/a.md\0'),components,JSON.stringify(b));
  assert.deepEqual(selectChanged(base,fail),components);
  assert.equal(changedPaths(base,fail),null);
  assert.deepEqual(selectChanged(base,()=>''),components);
  assert.deepEqual(selectChanged(base,()=>'docs/a.md\0scripts/tests/b.test.mjs\0'),[]);
  assert.deepEqual(selectChanged(base,()=>'services/pharmacy-api/src/a.ts\0services/pharmacy-api/src/b.ts\0'),['pharmacy-api']);
});
test('renames report both paths, so moving a file out of a service still rebuilds that service',()=>{
  const repo=mkdtempSync(join(tmpdir(),'hid-select-'));
  const git=(...a)=>execFileSync('git',['-C',repo,'-c','user.name=t','-c','user.email=t@example.invalid',...a],{encoding:'utf8'});
  try{
    git('init','-q');
    mkdirSync(join(repo,'services/pharmacy-api/src'),{recursive:true});
    writeFileSync(join(repo,'services/pharmacy-api/src/helper.ts'),'export const x = 1;\n'.repeat(20));
    git('add','.');git('commit','-qm','base');
    const base=git('rev-parse','HEAD').trim();
    mkdirSync(join(repo,'docs'));
    git('mv','services/pharmacy-api/src/helper.ts','docs/helper.ts');git('commit','-qm','move');
    const diff=b=>execFileSync('git',['-C',repo,'diff','--no-renames','--name-only','-z',b,'HEAD'],{encoding:'utf8'});
    assert.deepEqual(changedPaths(base,diff).sort(),['docs/helper.ts','services/pharmacy-api/src/helper.ts']);
    assert.deepEqual(selectChanged(base,diff),['pharmacy-api']);
  }finally{rmSync(repo,{recursive:true,force:true});}
});
test('database changes also rebuild the migration runner',()=>assert.deepEqual(selectComponents(['services/ehr-api/database/migrations/0063_example.sql']),['identity-api','ehr-api','ocr-api','ocr-worker','outreach-api','database-migration']));
test('shared client changes select its five consumers and the migration runner',()=>assert.deepEqual(selectComponents(['packages/api-client/src/index.ts']),
  ['ehr-api','lab-api','pharmacy-api','ocr-api','outreach-api','database-migration']));
test('reject unknown/path-injection components',()=>assert.throws(()=>componentConfig('../production')));
test('migration uses the existing EHR repository with the migration target',()=>assert.equal(componentConfig('database-migration').target,'migration'));
test('High/Critical findings and incomplete scan reports block publication',()=>{
  assert.throws(()=>assertScan({matches:[]}));
  assert.throws(()=>assertScan({descriptor:{version:'test'},distro:{name:'debian',version:'13'},matches:[{vulnerability:{severity:'High'}}]}));
  assert.throws(()=>assertScan({descriptor:{version:'test'},matches:[]}));
  assertScan({descriptor:{version:'test'},distro:{name:'debian',version:'13'},matches:[]});
});
test('only verified not-affected VEX matches can pass; unknowns and changed packages fail',()=>{
  const m={vulnerability:{id:'CVE-2026-5435',severity:'High'},artifact:{name:'libc6',version:'assessed-version',purl:'pkg:deb/libc6@assessed-version'},
    appliedIgnoreRules:[{namespace:'vex','vex-status':'not_affected'}]};
  const expiry=new Date(Date.now()+86400000).toISOString();
  const assessment={component:'notification-worker',expires_at:expiry,native_binary_count:1,glibc_affected_imports:0,raw_high_matches:1,
    reviewed_not_affected:[{id:m.vulnerability.id,package:m.artifact.name,version:m.artifact.version,purl:m.artifact.purl}]};
  const policy={expires_at:expiry,elf_inventory:{'notification-worker':{node:'hash'}},findings:[{id:m.vulnerability.id,packages:['libc6'],versions:{libc6:'assessed-version'}}]};
  const report={descriptor:{version:'test'},distro:{name:'debian',version:'13'},matches:[],ignoredMatches:[m]};
  assertScan(report,assessment,policy);
  assert.throws(()=>assertScan(report));
  for(const alter of [x=>x.vulnerability.id='CVE-UNKNOWN',x=>x.vulnerability.severity='Critical',
    x=>x.artifact.version='different',x=>x.artifact.purl='different',x=>x.appliedIgnoreRules=[]]){
    const changed=structuredClone(report);alter(changed.ignoredMatches[0]);assert.throws(()=>assertScan(changed,assessment,policy));
  }
  assert.throws(()=>assertScan(report,{...assessment,expires_at:'2020-01-01'},policy));
  assert.throws(()=>assertScan(report,{...assessment,expires_at:'invalid'}, {...policy,expires_at:'invalid'}));
  assert.throws(()=>assertScan(report,{...assessment,glibc_affected_imports:1},policy));
  assert.throws(()=>assertScan({...report,matches:[m]},assessment,policy));
  const proposedOnly={...policy,findings:[],proposed_findings:{findings:policy.findings}};
  assert.throws(()=>assertScan(report,assessment,proposedOnly),/Unassessed/);
  const withExpiry=v=>({...policy,findings:[{...policy.findings[0],expires_at:v}]});
  assertScan(report,assessment,withExpiry(new Date(Date.now()+3600000).toISOString()));
  for(const v of [new Date(Date.now()-1).toISOString(),'invalid',null])
    assert.throws(()=>assertScan(report,assessment,withExpiry(v)),/Unassessed/);
  assertScan(report,assessment,{...policy,findings:[...policy.findings,{id:'CVE-OTHER',packages:['libc6'],versions:{libc6:'x'},expires_at:'2020-01-01T00:00:00Z'}]});
});

test('production applicability cannot transfer between images, sources, components or raw reports',()=>{
  const source='a'.repeat(40),image='sha256:'+'b'.repeat(64),raw='c'.repeat(64);
  const assessment={assessment_scope:'production',component:'ehr-api',source_commit:source,image_id:image,raw_scan_sha256:raw};
  assertAssessmentBinding(assessment,'ehr-api',source,image,raw);
  for(const change of [{assessment_scope:'staging'},{component:'identity-api'},
    {source_commit:'d'.repeat(40)},{image_id:'sha256:'+'e'.repeat(64)},{raw_scan_sha256:'f'.repeat(64)}])
    assert.throws(()=>assertAssessmentBinding({...assessment,...change},'ehr-api',source,image,raw));
});

const gatewayPurl=n=>`pkg:apk/alpine/${n}@3.5.9-r2?arch=aarch64&distro=alpine-3.24.2&upstream=openssl`;
// As grype 0.120.0 reported them in run 46631453936: NVD CPE matches with fix state unknown.
const gatewayMatch=(id,n='libssl3',status='not_affected')=>({vulnerability:{id,severity:'High',namespace:'nvd:cpe',fix:{versions:[],state:'unknown'}},
  artifact:{name:n,version:'3.5.9-r2',type:'apk',purl:gatewayPurl(n)},appliedIgnoreRules:[{namespace:'vex','vex-status':status}]});
// What each committed statement covers, by CVE.
const gatewayStatements={'CVE-2026-120664':[['libcrypto3','libssl3'],'3.5.10-r0','openssl'],
  'CVE-2026-157324':[['busybox','busybox-binsh','ssl_client'],'1.37.0-r35','busybox']};
const committedPurl=(n,version,origin)=>`pkg:apk/alpine/${n}@${version}?arch=aarch64&distro=alpine-3.24.2${n===origin?'':`&upstream=${origin}`}`;
// What grype reports for the committed statements (run 52766698895): NVD CPE matches, suppressed with the statement's own status.
const committedMatches=vex=>vex.statements.flatMap(s=>{const [names,version,origin]=gatewayStatements[s.vulnerability.name];
  return names.map(n=>{const m=gatewayMatch(s.vulnerability.name,n,s.status);m.artifact={...m.artifact,version,purl:committedPurl(n,version,origin)};return m;});});
const committedNow=Date.parse('2026-12-30T12:00:00Z');
test('gateway VEX edits rebuild only the gateway',()=>assert.deepEqual(selectComponents([gatewayVexPath]),['gateway']));
test('committed gateway VEX covers only the two reviewed findings on the installed Alpine packages and expires by 2027-01-26',()=>{
  const vex=JSON.parse(readFileSync(new URL('../'+gatewayVexPath,import.meta.url)));
  assert.ok(Date.parse(vex.hid_expires_at)<=Date.parse('2027-01-26T00:00:00Z'));
  assert.deepEqual(vex.statements.map(s=>s.vulnerability.name).sort(),Object.keys(gatewayStatements));
  const dockerfile=readFileSync(join(repoRoot,'gateway/Dockerfile'),'utf8');
  for(const s of vex.statements){
    const [names,version,origin]=gatewayStatements[s.vulnerability.name];
    assert.equal(s.status,'not_affected');assert.equal(s.justification,'vulnerable_code_not_in_execute_path');
    assert.deepEqual(s.products.map(p=>p['@id']).sort(),names.map(n=>committedPurl(n,version,origin)).sort());
    // Each statement names the exact version the image installs, so a new package version needs a new review.
    for(const n of names) assert.ok(dockerfile.includes(`'${n}=${version}'`),n);
  }
  // Both rest on this: no TLS or QUIC, no TLS upstream, no dynamic module, no busybox-extras (the only package with httpd).
  const code=p=>readFileSync(join(repoRoot,p),'utf8').replace(/^\s*#.*$/gm,'');
  const nginx=code('gateway/nginx.conf.template')+code('gateway/proxy-headers.conf');
  assert.deepEqual(nginx.match(/\blisten\s[^;]*;/g),['listen 3000;']);
  assert.doesNotMatch(nginx,/https:\/\/|\b(load_module|ssl_\w+|proxy_ssl_\w+|quic)\b/);
  const upstreams=[...code('gateway/Dockerfile').matchAll(/\b\w+_UPSTREAM=(\S+)/g)].map(m=>m[1]);
  assert.equal(upstreams.length,7);
  for(const u of upstreams) assert.match(u,/^http:\/\//);
  assert.doesNotMatch(dockerfile,/busybox-extras/);
  const reviewed=committedMatches(vex);
  assert.deepEqual(vex.hid_bound_files,gatewayBoundFileHashes());
  assert.equal(reviewed.length,5);
  assertGatewayVex(reviewed,vex,committedNow);
  assert.throws(()=>assertGatewayVex(reviewed,vex,Date.parse('2027-01-26T00:00:00Z')),/unexpired gateway OpenVEX/);
  // Neither statement covers another version, another package or another finding.
  for(const m of reviewed) for(const alter of [x=>x.artifact.purl=x.artifact.purl.replace(x.artifact.version,`${x.artifact.version}0`),
    x=>x.artifact.purl=x.artifact.purl.replace(/alpine\/[\w-]+@/,'alpine/other@'),x=>x.vulnerability.id='CVE-2026-99999',x=>x.vulnerability.severity='Critical']){
    const changed=structuredClone(m);alter(changed);assert.throws(()=>assertGatewayVex([changed],vex,committedNow),/Unassessed/);
  }
});
test('gateway VEX suppresses only exact, High, VEX-applied Alpine package matches',()=>{
  const now=Date.now(),vex={'@context':'https://openvex.dev/ns/v0.2.0',timestamp:new Date(now-86400000).toISOString(),
    hid_expires_at:new Date(now+86400000).toISOString(),hid_bound_files:gatewayBoundFileHashes(),statements:[{vulnerability:{name:'CVE-2026-84786'},
    products:[{'@id':gatewayPurl('libssl3')}],status:'not_affected',justification:'vulnerable_code_not_in_execute_path'}]};
  const report={descriptor:{version:'test'},distro:{name:'alpine',version:'3.24.2'},matches:[],ignoredMatches:[gatewayMatch('CVE-2026-84786')]};
  assertScan(report,null,null,vex);
  assert.throws(()=>assertScan(report),/runtime assessment required/);
  for(const alter of [x=>x.vulnerability.id='CVE-2026-95691',x=>x.vulnerability.severity='Critical',
    x=>x.artifact.purl=gatewayPurl('libcrypto3'),x=>x.artifact.purl=x.artifact.purl.replace('3.5.9-r2','3.5.9-r1'),
    x=>x.artifact.purl=x.artifact.purl.replace('alpine-3.24.2','alpine-3.25.0'),x=>x.artifact.type='deb',x=>x.appliedIgnoreRules=[]]){
    const changed=structuredClone(report);alter(changed.ignoredMatches[0]);assert.throws(()=>assertScan(changed,null,null,vex),/Unassessed/);
  }
  for(const change of [{hid_expires_at:new Date(now-1).toISOString()},{hid_expires_at:undefined},
    {timestamp:new Date(now-40*86400000).toISOString(),hid_expires_at:new Date(now+86400000).toISOString()},
    {'@context':'https://openvex.dev/ns/v0.0.1'},{statements:[{...vex.statements[0],status:'affected'}]},
    {statements:[{...vex.statements[0],justification:'inline_mitigations_already_exist'}]},
    {hid_bound_files:undefined},{hid_bound_files:{...vex.hid_bound_files,'gateway/Dockerfile':'0'.repeat(64)}},
    {hid_bound_files:{...vex.hid_bound_files,'gateway/README.md':'0'.repeat(64)}},
    {statements:[{...vex.statements[0],status:'fixed'}]},{statements:[{...vex.statements[0],status:'under_investigation'}]}])
    assert.throws(()=>assertScan(report,null,null,{...vex,...change}));
  // A 'fixed' statement suppresses only a match grype applied as 'fixed', and carries no justification.
  const fixedStatement={vulnerability:{name:'CVE-2026-84786'},products:[{'@id':gatewayPurl('libssl3')}],status:'fixed'};
  const fixedReport={...report,ignoredMatches:[gatewayMatch('CVE-2026-84786','libssl3','fixed')]};
  assertScan(fixedReport,null,null,{...vex,statements:[fixedStatement]});
  assert.throws(()=>assertScan(report,null,null,{...vex,statements:[fixedStatement]}),/Unassessed/);
  assert.throws(()=>assertScan(fixedReport,null,null,vex),/Unassessed/);
  assert.throws(()=>assertScan(fixedReport,null,null,{...vex,statements:[{...fixedStatement,justification:'vulnerable_code_not_in_execute_path'}]}),/Unassessed/);
  assert.throws(()=>assertScan({...fixedReport,ignoredMatches:[{...fixedReport.ignoredMatches[0],appliedIgnoreRules:[]}]},null,null,{...vex,statements:[fixedStatement]}),/Unassessed/);
  // A 'fixed' statement never overrides Alpine's own data: only an nvd:cpe match whose fix state is not not-fixed/wont-fix.
  for(const alter of [x=>{x.vulnerability.namespace='alpine:distro:alpine:3.24';x.vulnerability.fix={versions:[],state:'not-fixed'};},
    x=>{x.vulnerability.namespace='alpine:distro:alpine:3.24';x.vulnerability.fix={versions:['3.5.9-r3'],state:'fixed'};},
    x=>{delete x.vulnerability.namespace;},x=>{x.vulnerability.fix.state='not-fixed';},x=>{x.vulnerability.fix.state='wont-fix';}]){
    const changed=structuredClone(fixedReport);alter(changed.ignoredMatches[0]);
    assert.throws(()=>assertScan(changed,null,null,{...vex,statements:[fixedStatement]}),/Unassessed/);
  }
  // ... while not_affected statements are unchanged by the match's namespace.
  const alpineNs=structuredClone(report);alpineNs.ignoredMatches[0].vulnerability.namespace='alpine:distro:alpine:3.24';
  assertScan(alpineNs,null,null,vex);
  // A 'fixed' statement suppresses only libssl3 or libcrypto3, even when it names another apk package's exact purl.
  for(const n of ['openssl','musl','libxml2']){
    const purl=gatewayPurl(n),other={...fixedStatement,products:[{'@id':purl}]};
    const changed=structuredClone(fixedReport);Object.assign(changed.ignoredMatches[0].artifact,{name:n,purl});
    assert.throws(()=>assertScan(changed,null,null,{...vex,statements:[other]}),/Unassessed/,n);
  }
  assertScan({...report,ignoredMatches:[gatewayMatch('CVE-2026-84786','libcrypto3','fixed')]},null,null,
    {...vex,statements:[{...fixedStatement,products:[{'@id':gatewayPurl('libcrypto3')}]}]});
  assert.throws(()=>assertScan({...report,matches:[gatewayMatch('CVE-2026-84786')]},null,null,vex),/block publication/);
});
test('only the gateway scan applies the committed VEX, and it keeps --fail-on high',()=>{
  for(const workflow of ['production-backend-images.yml','staging-backend-images.yml']){
    const text=readFileSync(new URL(`../.github/workflows/${workflow}`,import.meta.url),'utf8');
    assert.ok(text.includes(`if [ "$scan_status" -eq 2 ] && [ "$COMPONENT" = 'gateway' ]; then`),workflow);
    assert.equal(text.split('--vex security/gateway-runtime.vex.json --output json --fail-on high').length,2,workflow);
    assert.ok(/elif \[ "\$scan_status" -eq 2 \]; then\n\s+python3 scripts\/assess-(production|staging)-runtime\.py/.test(text),workflow);
    assert.ok(text.includes("'security/gateway-runtime.vex.json'"),workflow);
  }
});

const repoRoot=fileURLToPath(new URL('../',import.meta.url));
const gatewayFixture=()=>{
  const root=mkdtempSync(join(tmpdir(),'hid-gateway-vex-'));
  mkdirSync(join(root,'gateway'));mkdirSync(join(root,'security'));
  for(const p of [...gatewayBoundFiles,gatewayVexPath]) copyFileSync(join(repoRoot,p),join(root,p));
  return root;
};
test('the gateway VEX is bound to the gateway Dockerfile, nginx template and proxy headers it was reviewed against',()=>{
  const now=committedNow;
  for(const changed of gatewayBoundFiles){
    const root=gatewayFixture();
    try{
      const vex=JSON.parse(readFileSync(join(root,gatewayVexPath)));
      const reviewed=committedMatches(vex);
      assertGatewayVex(reviewed,vex,now,root);
      writeFileSync(join(root,changed),readFileSync(join(root,changed),'utf8')+'\n# changed\n');
      assert.throws(()=>assertGatewayVex(reviewed,vex,now,root),/Gateway changed since its OpenVEX was reviewed/,changed);
      rmSync(join(root,changed));
      assert.throws(()=>assertGatewayVex(reviewed,vex,now,root),/bound files missing/,changed);
    }finally{rmSync(root,{recursive:true,force:true});}
  }
});
test('the gateway VEX is read only for a gateway scan with ignored High rows; a clean scan needs no file',()=>{
  const root=gatewayFixture();
  try{
    const clean={descriptor:{version:'test'},distro:{name:'alpine',version:'3.24.2'},matches:[],ignoredMatches:[]};
    const suppressed={...clean,ignoredMatches:[gatewayMatch('CVE-2026-84786')]};
    const lowOnly={...clean,ignoredMatches:[{...gatewayMatch('CVE-2026-84786'),vulnerability:{id:'CVE-2026-84786',severity:'Medium'}}]};
    assert.deepEqual(loadGatewayVex('gateway',null,suppressed,root),JSON.parse(readFileSync(join(root,gatewayVexPath))));
    assert.equal(loadGatewayVex('ehr-api',null,suppressed,root),null);
    assert.equal(loadGatewayVex('gateway',{component:'gateway'},suppressed,root),null);
    assert.equal(loadGatewayVex('gateway',null,clean,root),null);
    rmSync(join(root,gatewayVexPath));
    for(const scan of [clean,lowOnly,{...clean,ignoredMatches:undefined}]){
      const vex=loadGatewayVex('gateway',null,scan,root);
      assert.equal(vex,null);
      assertScan(scan,null,null,vex);
    }
    assert.equal(loadGatewayVex('gateway',null,suppressed,root),null);
    assert.throws(()=>assertScan(suppressed,null,null,loadGatewayVex('gateway',null,suppressed,root)),/runtime assessment required/);
  }finally{rmSync(root,{recursive:true,force:true});}
});
test('pack copies the committed gateway VEX into the gateway build evidence',()=>{
  for(const script of ['production-backend-build.mjs','staging-backend-build.mjs']){
    const text=readFileSync(new URL(script,import.meta.url),'utf8');
    assert.ok(text.includes("if(gatewayIgnored) writeFileSync(`${directory}/gateway-runtime.vex.json`,readFileSync(gatewayVexPath));"),script);
    assert.ok(text.includes('const gatewayVex=loadGatewayVex(c,assessment,scan);'),script);
  }
});

// The release candidate step re-checks every published scan (scripts/production-deployment.mjs).
// It must admit the gateway exactly as the build step did: the committed VEX, bound by hash.
test('the release candidate step admits the gateway scan only with the committed, hash-bound VEX',async()=>{
  const {validatePublication}=await import('./production-deployment.mjs');
  const vexFile=join(repoRoot,gatewayVexPath);
  const vex=JSON.parse(readFileSync(vexFile));
  const ignored=committedMatches(vex);
  const dir=mkdtempSync(join(tmpdir(),'hid-candidate-gw-'));
  const write=(receipt,scan)=>{writeFileSync(join(dir,'publication.json'),JSON.stringify(receipt));writeFileSync(join(dir,'grype.json'),JSON.stringify(scan));};
  const scan={descriptor:{version:'test'},distro:{name:'alpine',version:'3.24.2'},matches:[],ignoredMatches:ignored};
  const sha=createHash('sha256').update(readFileSync(vexFile)).digest('hex');
  const realNow=Date.now; Date.now=()=>committedNow;
  try {
    write({component:'gateway',assessment_sha256:null,vex_sha256:sha},scan);
    assert.equal(validatePublication(dir,repoRoot).component,'gateway');
    write({component:'gateway',assessment_sha256:null,vex_sha256:'0'.repeat(64)},scan);
    assert.throws(()=>validatePublication(dir,repoRoot),/ASSESSMENT_BINDING_DIFFERS/);
    write({component:'gateway',assessment_sha256:null,vex_sha256:sha},{...scan,ignoredMatches:[...ignored,gatewayMatch('CVE-2026-99999')]});
    assert.throws(()=>validatePublication(dir,repoRoot));
    write({component:'identity-api',assessment_sha256:null,vex_sha256:null},scan);
    assert.throws(()=>validatePublication(dir,repoRoot),/runtime assessment required/i);
    write({component:'gateway',assessment_sha256:null,vex_sha256:null},{...scan,ignoredMatches:[]});
    assert.equal(validatePublication(dir,repoRoot).component,'gateway');
  } finally { Date.now=realNow; }
});

// The Grype database downloads in the background while tests and the image
// build run. The scan must still wait for it, refuse any exit code but 0, keep
// grype's default database age check and record the database status.
test('the background Grype database download is waited for, required to succeed and recorded before the scan',()=>{
  const text=readFileSync(new URL('../.github/workflows/production-backend-images.yml',import.meta.url),'utf8');
  const at=s=>{const i=text.indexOf(s);assert.ok(i>=0,s);assert.equal(text.indexOf(s,i+1),-1,`${s} appears once`);return i;};
  const install=at('run: node scripts/install-production-scanners.mjs');
  const start=at('- name: Start the Grype vulnerability database download in the background');
  const tests=at('- name: Locked service tests and type checks');
  const require_=at('- name: Require the Grype database download to have succeeded and record its status');
  const scan=at('- name: Scan exact runtime and verify production-specific applicability');
  assert.ok(install<start&&start<tests&&tests<require_&&require_<scan);
  const startStep=text.slice(start,tests), requireStep=text.slice(require_,scan);
  assert.ok(startStep.includes('if "$1" db update; then code=0; else code=$?; fi'));
  assert.ok(startStep.includes('mv "$2/exit-code.partial" "$2/exit-code"'));
  assert.ok(requireStep.includes('if [ "$code" != 0 ]; then'));
  assert.ok(requireStep.includes("GRYPE_DB_VALIDATE_AGE: 'true'"));
  assert.ok(requireStep.includes('grype db status --output json > "$BUILD_EVIDENCE_DIR/grype-db-status.json"'));
  assert.ok(text.slice(scan).includes("GRYPE_DB_VALIDATE_AGE: 'true'"));
  assert.ok(!/MAX_ALLOWED_BUILT_AGE|max-allowed-built-age|VALIDATE_AGE: '?false|validate-age/i.test(text));
});

// The staging workflow no longer runs on pull requests, so the production PR
// check runs the staging selection and scan guard tests and also starts when
// the staging workflow file changes.
test('the production PR check runs the staging script tests and watches the staging workflow',()=>{
  const text=readFileSync(new URL('../.github/workflows/production-backend-images.yml',import.meta.url),'utf8');
  const staging=readFileSync(new URL('../.github/workflows/staging-backend-images.yml',import.meta.url),'utf8');
  const pr=text.slice(text.indexOf('  pull_request:'),text.indexOf('  push:'));
  assert.ok(pr.includes("'.github/workflows/staging-backend-images.yml'"));
  const select=text.slice(text.indexOf('- name: Verify retained database and workload source compatibility'),text.indexOf('- id: matrix'));
  // Q304 A: the image workflow itself holds every Dockerfile to the node-runtime contract.
  for(const command of ['node --test scripts/production-backend-build.test.mjs','node --test scripts/staging-backend-build.test.mjs',
    'node --test scripts/tests/node-runtime-base.test.mjs','node --test scripts/tests/check-node-image.test.mjs',
    "python3 -m unittest discover -s scripts -p 'assess*runtime_test.py'"]) assert.ok(select.includes(command),command);
  const stagingSelect=staging.slice(staging.indexOf('- name: Check component selection and scan guards'),staging.indexOf('- id: matrix'));
  for(const command of ['node --test scripts/tests/node-runtime-base.test.mjs','node --test scripts/tests/check-node-image.test.mjs'])
    assert.ok(stagingSelect.includes(command),`staging: ${command}`);
  assert.ok(!/^\s*pull_request:/m.test(staging));
});
// Q304 A follow-up: the build job checks every Node image against node-runtime built from
// the same Dockerfile, right after the build and before anything scans or packs it, and
// keeps the report when the job fails. pack saves the image only with a passed report for
// its image ID, the receipt hashes the report, and publish re-checks both.
test('every Node image is checked against node-runtime right after its build',()=>{
  const check=['      - name: Verify the Node image against node-runtime',
    "        if: matrix.component != 'gateway'",
    '        run: node scripts/check-node-image.mjs "$COMPONENT" "hid-ci/$COMPONENT:$GITHUB_SHA"',''].join('\n');
  const report='build-evidence/${{ matrix.component }}/node-image-check.json';
  for(const [file,script] of [['production-backend-images.yml','production-backend-build.mjs'],['staging-backend-images.yml','staging-backend-build.mjs']]){
    const text=readFileSync(new URL(`../.github/workflows/${file}`,import.meta.url),'utf8');
    const build=['      - name: Build ARM64 image without cloud credentials',`        run: node scripts/${script} build "$COMPONENT"`,''].join('\n');
    assert.equal(text.split(check).length,2,`${file}: the check step appears once`);
    assert.equal(text.split(build).length,2,`${file}: the build step appears once`);
    // The step ends at its run line (the next line starts the next step), and nothing in
    // the workflow may fail without failing its job.
    assert.ok(text.includes(build+check+'      - name: '),`${file}: the check is the step right after the build, and the whole of it`);
    assert.ok(!/continue-on-error/.test(text),`${file}: no step or job continues on error`);
    assert.ok(text.indexOf(check)<text.indexOf('syft "docker:hid-ci/$COMPONENT:$GITHUB_SHA"'),`${file}: the check runs before the SBOM`);
    assert.ok(text.indexOf(check)<text.indexOf(`run: node scripts/${script} pack "$COMPONENT"`),`${file}: the check runs before pack`);
    const upload=text.slice(text.indexOf('        if: failure()\n        with:'));
    assert.ok(upload.slice(0,upload.indexOf('retention-days')).includes(report),`${file}: a failed job keeps the check's report`);
    const digest=text.slice(text.indexOf('-digest-${{ matrix.component }}'));
    assert.ok(digest.slice(0,digest.indexOf('retention-days')).includes(report),`${file}: the digest evidence keeps the check's report`);
    const source=readFileSync(new URL(script,import.meta.url),'utf8');
    const bind='if(nodeImage) assertPassedCheck(JSON.parse(readFileSync(nodeImageCheck)),c,local,image.Id);';
    assert.ok(source.includes("const nodeImage=nodeImageComponents.includes(c), nodeImageCheck=`${directory}/node-image-check.json`;"),script);
    const pack=source.slice(source.indexOf("if(mode==='pack')"),source.indexOf("if(mode!=='publish')"));
    const publish=source.slice(source.indexOf("if(mode!=='publish')"));
    assert.ok(pack.indexOf(bind)>0&&pack.indexOf(bind)<pack.indexOf("run('docker',['save'"),`${script}: pack binds the passed check before it saves the image`);
    assert.ok(pack.includes('node_image_check_sha256:nodeImage?hashFile(nodeImageCheck):null'),`${script}: the receipt hashes the report`);
    assert.ok(publish.includes("if(receipt.node_image_check_sha256!==(nodeImage?hashFile(nodeImageCheck):null)) throw Error('Image check evidence changed in transfer');"),
      `${script}: publish re-hashes the report`);
    assert.ok(publish.indexOf(bind)>publish.indexOf("throw Error('Loaded image mismatch')")&&publish.indexOf(bind)<publish.indexOf("run('docker',['push'"),
      `${script}: publish re-checks the report against the loaded image before it pushes`);
  }
});
// Coverage guard for the changed-path selector. Each production image's inputs are
// the non --from COPY sources of the stages its target reaches (FROM <stage> and
// COPY --from=<stage>). A stage that is reached only through COPY --from of paths
// under /app/packages/ contributes only its packages/ sources: the migration target
// takes only the built packages from the ehr-api build stage, never the ehr-api app.
const trackedFiles=p=>execFileSync('git',['-C',repoRoot,'ls-files','--',p],{encoding:'utf8'}).split('\n').filter(Boolean);
function dockerStages(file){
  const text=readFileSync(join(repoRoot,file),'utf8').replace(/\\\r?\n/g,' ');
  const stages=[];
  for(const raw of text.split(/\r?\n/)){
    const line=raw.trim();
    const from=line.match(/^FROM\s+(?:--\S+\s+)*(\S+)(?:\s+AS\s+(\S+))?/i);
    if(from){stages.push({name:from[2]??String(stages.length),base:from[1],copies:[],mounts:[]});continue;}
    // RUN --mount=...,from=<stage or image>: that stage is an input of this one (Q304 A's node-runtime
    // mounts the pinned busybox read-only); its own context COPY sources count like a FROM base.
    const mount=line.match(/^RUN\s+((?:--\S+\s+)*)/i);
    if(mount){
      assert.ok(stages.length,`${file}: RUN before FROM`);
      for(const flag of mount[1].split(/\s+/).filter(f=>f.startsWith('--mount='))){
        const from=flag.slice(8).split(',').find(o=>o.startsWith('from='));
        if(from) stages.at(-1).mounts.push(from.slice(5));
      }
      continue;
    }
    const copy=line.match(/^(COPY|ADD)\s+(.*)$/i);
    if(!copy) continue;
    assert.ok(stages.length,`${file}: COPY before FROM`);
    let args=copy[2].trim(), flags=[];
    while(args.startsWith('--')){const [flag,...rest]=args.split(/\s+/);flags.push(flag);args=rest.join(' ');}
    const parts=args.startsWith('[')?JSON.parse(args):args.split(/\s+/);
    const fromStage=flags.find(f=>f.startsWith('--from='))?.slice(7)??null;
    stages.at(-1).copies.push({fromStage,sources:parts.slice(0,-1)});
  }
  return stages;
}
function imageInputs(file,target){
  const stages=dockerStages(file), byName=new Map(stages.map(s=>[s.name,s]));
  assert.ok(byName.has(target),`${file}: missing target ${target}`);
  const scope=new Map([[target,'all']]), queue=[target];
  const reach=(name,how)=>{
    if(!byName.has(name)) return;
    if(scope.get(name)==='all'||scope.get(name)===how) return;
    scope.set(name,how==='all'||scope.has(name)?'all':how);queue.push(name);
  };
  while(queue.length){
    const stage=byName.get(queue.shift());
    reach(stage.base,'all');
    for(const m of stage.mounts) reach(m,'all');
    for(const c of stage.copies) if(c.fromStage!==null)
      reach(c.fromStage,c.sources.every(s=>s.startsWith('/app/packages/'))?'packages':'all');
  }
  const inputs=new Set([file]);
  for(const [name,how] of scope) for(const c of byName.get(name).copies) if(c.fromStage===null)
    for(const s of c.sources) if(how==='all'||s.startsWith('packages/')) inputs.add(s);
  return inputs;
}
test('every production Dockerfile COPY source selects the component that copies it',()=>{
  let checked=0;
  for(const c of components){
    const {dockerfile,target}=componentConfig(c);
    for(const source of imageInputs(dockerfile,target)){
      // A one-name pattern ("docs/codes/hid-medicines.jso[n]", an ORD-7 seed file not yet signed) is that one path,
      // copied once it is committed: the path selects the component whether or not it is tracked yet.
      const name=source.replace(/\[([^\]\\])\]$/,'$1');
      if(name!==source&&!trackedFiles(name).length){
        assert.ok(selectComponents([name]).includes(c),`${name} is copied into ${c} once committed but does not select it`);checked++;continue;
      }
      const files=trackedFiles(name);
      assert.ok(files.length,`${c}: ${source} is not tracked`);
      // A directory source also stands for any file added under it later.
      const isFile=files.length===1&&files[0]===name;
      for(const p of [isFile?name:`${name}/new-file`,...files]){
        assert.ok(selectComponents([p]).includes(c),`${p} is copied into ${c} but does not select it`);checked++;
      }
    }
  }
  assert.ok(checked>500,`only ${checked} image input files checked`);
});
test('the image input parser sees the inputs that the selector map relies on',()=>{
  const migration=imageInputs('services/ehr-api/Dockerfile','migration');
  for(const p of ['scripts/local-environment.mjs','services/ehr-api/database','services/ehr-api/scripts','services/ehr-api/package.json',
    'packages/api-client','packages/server-telemetry/src','services/ehr-api/Dockerfile']) assert.ok(migration.has(p),p);
  // ORD-7: exactly the four catalogue files, by name (the seed files by their one-name pattern until signed).
  assert.deepEqual([...migration].filter(p=>p.startsWith('docs/')),['docs/codes/catalog-approvals.json','docs/codes/hid-lab-codes.json',
    'docs/codes/hid-medicines.jso[n]','docs/codes/hid-lab-tests.jso[n]']);
  assert.deepEqual([...imageInputs('services/ehr-api/Dockerfile','runtime')].filter(p=>p.startsWith('docs/')),[]);
  assert.ok(!migration.has('services/ehr-api/src'));
  assert.ok(imageInputs('services/ehr-api/Dockerfile','runtime').has('services/ehr-api/src'));
  assert.ok(imageInputs('services/identity-api/Dockerfile','runtime').has('services/workload-token-agent/src'));
  assert.ok(imageInputs('gateway/Dockerfile','runtime').has('gateway/nginx.conf.template'));
  // Q304 A: the runtime and migration targets reach node-runtime, and node-runtime mounts the busybox stage.
  for(const c of components.filter(c=>c!=='gateway')){
    const {dockerfile,target}=componentConfig(c), stages=dockerStages(dockerfile), byName=new Map(stages.map(s=>[s.name,s]));
    assert.equal(byName.get(target).base,'node-runtime',c);
    assert.deepEqual(byName.get('node-runtime').mounts,['distroless-busybox'],c);
    assert.match(byName.get('distroless-busybox').base,/^gcr\.io\/distroless\/static-debian13@sha256:[a-f0-9]{64}$/,c);
    assert.deepEqual(stages.flatMap(s=>s.mounts),['distroless-busybox'],c);
  }
});

// Every scripts/ path the production workflows run, with the modules those scripts
// import, must select the components whose job runs it. Steps in the build job that
// are limited to one component belong to that component; everything else (select,
// publish, candidate, deploy, rollback) runs for every release and belongs to all.
// Test files that the select job runs are verified on every run and are exempt, but
// the modules they import are not.
const testFile=p=>/^scripts\/(test_[^/]+\.py|[^/]+_test\.py|(?:tests\/)?[^/]+\.test\.mjs)$/.test(p);
function workflowSteps(file){
  const steps=[];let job=null,inJobs=false,step=null;
  for(const line of readFileSync(join(repoRoot,file),'utf8').split('\n')){
    if(/^jobs:\s*$/.test(line)){inJobs=true;continue;}
    if(!inJobs) continue;
    const j=line.match(/^  ([\w-]+):\s*$/);
    if(j){job=j[1];step=null;continue;}
    if(/^      - /.test(line)){step={job,condition:null,text:''};steps.push(step);}
    if(!step) continue;
    const condition=line.match(/^        if:\s*(.*)$/);
    if(condition) step.condition=condition[1].trim();
    step.text+=line.replace(/^\s*(?:- )?name:.*$/,'')+'\n';
  }
  return steps;
}
function stepOwners(step){
  if(step.job!=='build'||!step.condition||step.condition==='failure()') return components;
  const eq=[...step.condition.matchAll(/matrix\.component == '([\w-]+)'/g)].map(m=>m[1]);
  const ne=[...step.condition.matchAll(/matrix\.component != '([\w-]+)'/g)].map(m=>m[1]);
  assert.ok(eq.length+ne.length&&!(eq.length&&ne.length)&&!/\|\|/.test(step.condition),`unparsed condition: ${step.condition}`);
  return eq.length?eq:components.filter(c=>!ne.includes(c));
}
function stepScripts(text){
  const found=new Set();
  for(const m of text.matchAll(/(?<![\w./-])((?:services\/[\w-]+\/)?scripts\/[\w./-]+)/g)) found.add(m[1]);
  for(const m of text.matchAll(/unittest discover -s scripts -p '([^']+)'/g)){
    const pattern=new RegExp('^scripts/'+m[1].replace(/[.]/g,'\\.').replace(/\*/g,'[^/]*')+'$');
    const matches=trackedFiles('scripts').filter(p=>pattern.test(p));
    assert.ok(matches.length,`no tests match ${m[1]}`);matches.forEach(p=>found.add(p));
  }
  return found;
}
// A require of a service's built output (services/<c>/dist/...) is a read of the
// whole service build: every src file that tsconfig.build.json compiles and the
// files that configure the build. It is followed to services/<c>/src and those
// files, never dropped. Relative JavaScript imports must exist; Python import
// guesses that are not repository files are standard library modules.
const buildConfig=['package.json','package-lock.json','tsconfig.json','tsconfig.build.json','nest-cli.json'];
function builtSource(f){
  const m=f.match(/^(services\/[\w-]+)\/dist\//);
  if(!m) return [f];
  return [`${m[1]}/src`,...buildConfig.map(n=>`${m[1]}/${n}`).filter(x=>existsSync(join(repoRoot,x)))];
}
function scriptImports(p){
  if(!existsSync(join(repoRoot,p))||statSync(join(repoRoot,p)).isDirectory()) return [];
  const text=readFileSync(join(repoRoot,p),'utf8'), dir=p.slice(0,p.lastIndexOf('/')), found=[];
  if(p.endsWith('.mjs')||p.endsWith('.js'))
    for(const m of text.matchAll(/(?:from\s+|import\s*\(\s*|require\(\s*)['"](\.{1,2}\/[^'"]+)['"]/g)){
      for(const f of builtSource(join(dir,m[1]))){
        assert.ok(existsSync(join(repoRoot,f)),`${p} imports ${m[1]}, which is not in the repository`);found.push(f);
      }
    }
  if(p.endsWith('.py')){
    const guesses=[];
    for(const m of text.matchAll(/^\s*(?:from\s+([\w]+)\s+import|import\s+([\w]+))/gm)) guesses.push(`${dir}/${m[1]??m[2]}.py`);
    for(const m of text.matchAll(/['"](?:scripts\/)?([\w.-]+\.py)['"]/g)) guesses.push(`${dir}/${m[1]}`);
    found.push(...guesses.filter(f=>existsSync(join(repoRoot,f))));
  }
  return found;
}
// A directory owner stands for every compiled file in it now and any file added later.
const ownedFiles=p=>statSync(join(repoRoot,p)).isDirectory()
  ?[...trackedFiles(p).filter(f=>!f.endsWith('.spec.ts')),`${p}/new-file.ts`]:[p];
test('every scripts/ path the production workflows run selects the components that run it',()=>{
  const owners=new Map();
  const add=(p,cs)=>{const prev=owners.get(p)??new Set();const size=prev.size;cs.forEach(c=>prev.add(c));owners.set(p,prev);return prev.size!==size;};
  const queue=[];
  // Paths a step runs directly, or that such a path imports. A module reached
  // only through a test file is exercised by that test on every run of the
  // workflow and is never itself run by a release step, so it needs no image.
  const direct=new Set();
  for(const file of ['.github/workflows/production-backend-images.yml','.github/workflows/production-backend-rollback.yml'])
    for(const step of workflowSteps(file)) for(const p of stepScripts(step.text)){
      if(!testFile(p)) direct.add(p);
      if(add(p,stepOwners(step))) queue.push(p);
    }
  while(queue.length){
    const p=queue.shift();
    for(const i of scriptImports(p)){
      const grew=direct.has(p)&&!direct.has(i);
      if(direct.has(p)) direct.add(i);
      if(add(i,[...owners.get(p)])||grew) queue.push(i);
    }
  }
  for(const p of ['scripts/production-backend-build.mjs','scripts/verify-migration-ledger.mjs','scripts/production_deployment_core.py',
    'scripts/assess-staging-runtime.py','services/ehr-api/scripts/test-patient-evidence-runtime.mjs','scripts/test_production_deployment_ecs.py',
    'services/ehr-api/scripts/lab-work-list-runtime-checks.mjs','services/ehr-api/src','services/lab-api/src','services/lab-api/tsconfig.build.json'])
    assert.ok(owners.has(p),`workflow parser missed ${p}`);
  assert.deepEqual([...owners.get('scripts/verify-migration-ledger.mjs')],['database-migration']);
  assert.deepEqual([...owners.get('services/ehr-api/src')],['database-migration']);
  assert.deepEqual([...owners.get('services/lab-api/src')],['database-migration']);
  for(const [p,cs] of owners){
    assert.ok(existsSync(join(repoRoot,p)),`workflow runs missing ${p}`);
    if(testFile(p)||!direct.has(p)) continue;
    for(const f of ownedFiles(p)){
      const selected=selectComponents([f]);
      for(const c of cs) assert.ok(selected.includes(c),`${f} runs for ${c} but does not select it`);
    }
  }
});

// Every file that a service's tests read or import from outside the service must
// select that service, so that a change to the file runs those tests. The
// identity-api job also runs the workload token agent tests. Reads are found from
// relative path literals and from join/resolve calls built from __dirname and
// string literals (also through a const that holds such a call). Files under
// services/<c>/scripts/ are runtime verifiers that the service jobs do not run:
// the ones the migration step runs are covered by the workflow test above, and
// the rest run in the TUF staging rehearsal.
const testReader=p=>{
  const dir=p.split('/')[1];
  if(dir==='workload-token-agent') return 'identity-api';
  return components.includes(dir)&&!['gateway','database-migration'].includes(dir)?dir:null;
};
// Literals that look like paths but are never read as files.
const notReadLiterals=new Set(['services/workload-token-agent/test/agent.test.mjs ../../outside']);
function outsideReads(file){
  const text=readFileSync(join(repoRoot,file),'utf8'), dir=posix.dirname(file), service=file.split('/').slice(0,2).join('/');
  const names=new Map([['__dirname',dir],['import.meta.dirname',dir]]), found=new Set();
  const literal=a=>/^(['"])([^'"$`]*)\1$/.exec(a)?.[2];
  const evaluate=args=>{
    const parts=args.split(',').map(a=>a.trim());
    let value=names.get(parts[0]);
    if(value===undefined) return null;
    for(const a of parts.slice(1)){const l=literal(a); if(l===undefined) break; value=posix.join(value,l);}
    return posix.normalize(value);
  };
  for(const m of text.matchAll(/const\s+(\w+)\s*=\s*(?:path\.)?(?:join|resolve)\(([^()]*)\)/g)){
    const v=evaluate(m[2]); if(v) names.set(m[1],v);
  }
  for(const m of text.matchAll(/(?:path\.)?(?:join|resolve)\(([^()]*)\)/g)){const v=evaluate(m[1]); if(v) found.add(v);}
  for(const m of text.matchAll(/['"`]((?:\.\.\/)+[^'"`$]*)['"`]/g))
    if(!notReadLiterals.has(`${file} ${m[1]}`)) found.add(posix.normalize(posix.join(dir,m[1])));
  return [...found].map(p=>p.replace(/\/$/,'')).filter(p=>p!==service&&!p.startsWith(`${service}/`));
}
test('every file a service test reads from outside the service selects that service',()=>{
  const reads=new Map();
  for(const file of trackedFiles('services')){
    const reader=testReader(file);
    if(!reader||!/\.(?:ts|mts|js|mjs|cjs)$/.test(file)||/^services\/[\w-]+\/scripts\//.test(file)) continue;
    for(const target of outsideReads(file)) reads.set(`${file} -> ${target}`,{reader,target});
  }
  for(const known of ['services/identity-api/src/auth/product-gate.spec.ts -> services/ehr-api/database/migrations',
    'services/outreach-api/src/database/runtime-function-grants.spec.ts -> services/ehr-api/database/migrations',
    'services/outreach-api/src/database/runtime-function-grants.spec.ts -> services/ehr-api/database/runtime-grants.sql',
    'services/ocr-api/src/ocr/reading/reading-versions.spec.ts -> services/ocr-worker/src',
    'services/ocr-worker/src/database-privileges.spec.ts -> services/ehr-api/database/runtime-grants.sql',
    'services/outreach-api/src/outreach/health-id-unclaimed.spec.ts -> gateway/nginx.conf.template',
    'services/outreach-api/src/outreach/sensitive-follow-ups.spec.ts -> services/ehr-api/test/database/outreach-sensitive-follow-ups.integration.sql',
    'services/workload-token-agent/test/issuer.test.mjs -> infra/aws/runtime/workload-issuer/issuer.mjs',
    'services/lab-api/src/lab/lab-order-route-cannot-complete.spec.ts -> services/ehr-api/test/fixtures/order-route-cannot-complete-reasons.sql',
    'services/lab-api/src/lab/patient-results.query.spec.ts -> services/ehr-api/src/ehr/patient-records/patient-evidence.policy.ts',
    'services/lab-api/src/lab/patient-results.query.spec.ts -> services/ehr-api/test/fixtures/national-sensitive-lab-tests.json',
    'services/lab-api/src/lab/patient-results.query.spec.ts -> services/ehr-api/test/fixtures/national-ordinary-lab-tests.json',
    'services/lab-api/src/lab/patient-results.query.spec.ts -> services/ehr-api/test/fixtures/sensitive-test-names-7-dec-2026.json'])
    assert.ok(reads.has(known),`test read scanner missed ${known}`);
  for(const [key,{reader,target}] of reads){
    assert.ok(existsSync(join(repoRoot,target)),`${key}: not in the repository`);
    for(const f of statSync(join(repoRoot,target)).isDirectory()?[...trackedFiles(target),`${target}/new-file`]:[target])
      assert.ok(selectComponents([f]).includes(reader),`${key}: ${f} does not select ${reader}`);
  }
});
test('the workflow starts for every outside file a service test reads',()=>{
  const text=readFileSync(join(repoRoot,'.github/workflows/production-backend-images.yml'),'utf8');
  for(const [p] of outsideTestInputs){
    const root=p.split('/')[0];
    assert.ok(['services','gateway'].includes(root)||text.split(`'${p}**'`).length===3,`${p} is missing from the workflow paths`);
  }
});


// Push selection base: the commit of the last run that deployed (or built nothing).
const pushEnv={GITHUB_EVENT_NAME:'push',GITHUB_REF:`refs/heads/${releaseBranch}`,GITHUB_RUN_ID:'900'};
const sha=n=>String(n).repeat(40).slice(0,40);
const run=(id,head,extra={})=>({id,run_attempt:1,head_sha:head,head_branch:releaseBranch,event:'push',status:'completed',
  conclusion:'success',path:workflowPath,...extra});
const deployedJobs=[{name:'select',conclusion:'success'},{name:'build (lab-api)',conclusion:'success'},
  {name:'publish (lab-api)',conclusion:'success'},{name:'candidate',conclusion:'success'},{name:'deploy',conclusion:'success'}];
const publishedOnlyJobs=deployedJobs.map(j=>j.name==='deploy'?{...j,conclusion:'skipped'}:j);
const emptyJobs=[{name:'select',conclusion:'success'},{name:'build',conclusion:'skipped'},{name:'verify-publisher',conclusion:'skipped'},
  {name:'publish',conclusion:'skipped'},{name:'candidate',conclusion:'skipped'},{name:'deploy',conclusion:'skipped'}];
// The listing is asked for without a status filter: GitHub's status-filtered listing has left out finished,
// successful runs (run 48105312375, which deployed 0e506f02, was missing from it when run 48298055754 selected).
const fakeApi=(runs,jobs)=>async suffix=>{
  if(suffix.startsWith('actions/workflows/')){
    assert.equal(suffix,`actions/workflows/production-backend-images.yml/runs?branch=${releaseBranch}&event=push&per_page=100`);
    return {workflow_runs:runs};
  }
  const m=suffix.match(/^actions\/runs\/(\d+)\/attempts\/1\/jobs\?per_page=100$/);
  assert.ok(m,suffix);
  return {jobs:jobs[m[1]]};
};
const always=()=>true;
test('a push compares with the last run that deployed, so cancelled and failed runs are not lost',async()=>{
  // A cancelled, failed or unfinished run in between is passed over without reading its jobs,
  // so its changes stay inside the diff from the last deployed commit.
  assert.equal(await releasedBase(pushEnv,fakeApi([run(800,sha(1)),run(700,sha(2))],{800:deployedJobs,700:deployedJobs}),always),sha(1));
  for(const extra of [{conclusion:'failure'},{conclusion:'cancelled'},{conclusion:'skipped'},{conclusion:null,status:'in_progress'},
    {conclusion:null,status:'queued'},{conclusion:'success',status:'in_progress'},{conclusion:'failure',status:'completed'}]){
    assert.equal(await releasedBase(pushEnv,fakeApi([run(850,sha(3),extra),run(800,sha(1))],{800:deployedJobs}),always),sha(1),
      JSON.stringify(extra));
  }
  // A run that published without deploying is passed over; one that built nothing is a valid base.
  assert.equal(await releasedBase(pushEnv,fakeApi([run(800,sha(1)),run(700,sha(2))],{800:publishedOnlyJobs,700:deployedJobs}),always),sha(2));
  assert.equal(await releasedBase(pushEnv,fakeApi([run(800,sha(1))],{800:emptyJobs}),always),sha(1));
  // The current run is never its own base.
  assert.equal(await releasedBase(pushEnv,fakeApi([run(900,sha(3)),run(800,sha(1))],{800:deployedJobs}),always),sha(1));
});
test('the push base fails closed to every component on any doubt',async()=>{
  const ok=fakeApi([run(800,sha(1))],{800:deployedJobs});
  const cases=[
    ['pull request event',{...pushEnv,GITHUB_EVENT_NAME:'pull_request'},ok,always],
    ['workflow_dispatch',{...pushEnv,GITHUB_EVENT_NAME:'workflow_dispatch'},ok,always],
    ['other branch',{...pushEnv,GITHUB_REF:'refs/heads/main'},ok,always],
    ['API error',pushEnv,async()=>{throw Error('500');},always],
    ['no runs',pushEnv,fakeApi([],{}),always],
    ['unexpected answer',pushEnv,async()=>({}),always],
    ['jobs missing',pushEnv,fakeApi([run(800,sha(1))],{}),always],
    ['select did not succeed',pushEnv,fakeApi([run(800,sha(1))],{800:deployedJobs.filter(j=>j.name!=='select')}),always],
    ['only published runs',pushEnv,fakeApi([run(800,sha(1))],{800:publishedOnlyJobs}),always],
    ['not an ancestor of HEAD',pushEnv,ok,()=>false],
    ['malformed sha',pushEnv,fakeApi([run(800,'abc')],{800:deployedJobs}),always],
    ['other workflow',pushEnv,fakeApi([run(800,sha(1),{path:'.github/workflows/other.yml'})],{800:deployedJobs}),always],
    ['other branch run',pushEnv,fakeApi([run(800,sha(1),{head_branch:'main'})],{800:deployedJobs}),always],
    ['only a failed run listed',pushEnv,fakeApi([run(800,sha(1),{conclusion:'failure'})],{800:deployedJobs}),always],
    ['only an unfinished run listed',pushEnv,fakeApi([run(800,sha(1),{status:'in_progress',conclusion:null})],{800:deployedJobs}),always],
    ['failed run then other workflow',pushEnv,fakeApi([run(850,sha(3),{conclusion:'failure'}),
      run(800,sha(1),{path:'.github/workflows/other.yml'})],{800:deployedJobs}),always],
    ['failed run on another branch',pushEnv,fakeApi([run(850,sha(3),{conclusion:'failure',head_branch:'main'}),run(800,sha(1))],
      {800:deployedJobs}),always],
    ['failed run then not an ancestor',pushEnv,fakeApi([run(850,sha(3),{conclusion:'failure'}),run(800,sha(1))],{800:deployedJobs}),
      ()=>false],
  ];
  for(const [name,env,api,ancestor] of cases){
    const base=await releasedBase(env,api,ancestor);
    assert.equal(base,null,name);
    assert.deepEqual(selectChanged(base,()=>'docs/a.md\0'),components,name);
  }
});
test('a deployed run the status-filtered listing left out is still the base (runs 48105312375 and 48298055754)',async()=>{
  // As GitHub answered the unfiltered listing: run 908 (this run, in progress), run 896 (deployed 0e506f02),
  // run 879 (deployed d4879bb9). The status-filtered listing went from 908 straight to 879.
  const current={...pushEnv,GITHUB_RUN_ID:'48298055754'};
  const listing=[run(48298055754,sha(9),{status:'in_progress',conclusion:null}),run(48105312375,sha(1)),run(47852912921,sha(2))];
  const jobs={48105312375:deployedJobs,47852912921:deployedJobs};
  assert.equal(await releasedBase(current,fakeApi(listing,jobs),always),sha(1));
});
test('the select job reads the push base from the Actions API, not from the previous push',()=>{
  const text=readFileSync(join(repoRoot,'.github/workflows/production-backend-images.yml'),'utf8');
  const select=text.slice(text.indexOf('\n  select:\n'),text.indexOf('\n  build:\n'));
  assert.ok(/permissions:\n\s+contents: read\n\s+actions: read\n/.test(select));
  assert.ok(select.includes('BASE_SHA: ${{ github.event.pull_request.base.sha }}\n'));
  assert.ok(!select.includes('github.event.before'));
});
test('the select job hands its push base to the candidate, and nothing otherwise',()=>{
  const matrix=JSON.stringify({component:['ehr-api','database-migration']});
  assert.equal(selectionOutputs(matrix,sha(1),pushEnv),`matrix=${matrix}\nhas_changes=true\nreleased_base=${sha(1)}\n`);
  for(const [name,base,env] of [['no released base',null,pushEnv],['pull request base',sha(1),{...pushEnv,GITHUB_EVENT_NAME:'pull_request'}],
    ['dispatch',sha(1),{...pushEnv,GITHUB_EVENT_NAME:'workflow_dispatch'}],['malformed',`${sha(1)}\nmatrix=x`,pushEnv],['zero',sha(0),pushEnv]])
    assert.ok(selectionOutputs(matrix,base,env).endsWith('\nreleased_base=\n'),name);
  assert.equal(selectionOutputs(JSON.stringify({component:[]}),sha(1),pushEnv).split('\n')[1],'has_changes=false');
});
test('the candidate gets the push\'s before as its base and the released base beside it',()=>{
  const text=readFileSync(join(repoRoot,'.github/workflows/production-backend-images.yml'),'utf8');
  const select=text.slice(text.indexOf('\n  select:\n'),text.indexOf('\n  build:\n'));
  assert.ok(select.includes('released_base: ${{ steps.matrix.outputs.released_base }}\n'));
  const candidate=text.slice(text.indexOf('\n  candidate:\n'),text.indexOf('\n  deploy:\n'));
  assert.ok(/needs: \[select, /.test(candidate));
  assert.ok(candidate.includes('RELEASED_BASE_SHA: ${{ needs.select.outputs.released_base }}\n'));
  assert.ok(candidate.includes('EVENT_BASE_SHA: ${{ github.event.before }}\n'));
  // The released base never replaces the push's base: this push's change is always declared.
  assert.ok(candidate.includes('export BASE_SHA="${EVENT_BASE_SHA:-$(git rev-parse HEAD^)}"\n'));
  assert.ok(!/BASE_SHA="\$\{RELEASED_BASE_SHA/.test(candidate));
});
// ORD-7's catalogue phase (scripts/production_deployment.py) runs only when a dispatch chooses it: a push deploys with
// CATALOG_LOAD 'none', and the dispatch input defaults to it.
test('the deploy job asks for the catalogue load only when a dispatch chooses it',()=>{
  const text=readFileSync(join(repoRoot,'.github/workflows/production-backend-images.yml'),'utf8');
  const inputs=text.slice(text.indexOf('  workflow_dispatch:'),text.indexOf('\npermissions:'));
  assert.ok(/catalog_load:\n[^\n]*\n\s+type: choice\n\s+default: none\n\s+options: \[none, medicine, lab_test, 'medicine,lab_test'\]/.test(inputs));
  const deploy=text.slice(text.indexOf('\n  deploy:\n'));
  assert.equal(deploy.match(/CATALOG_LOAD: .*/g)?.join(),
    "CATALOG_LOAD: ${{ github.event_name == 'workflow_dispatch' && inputs.catalog_load || 'none' }}");
  assert.ok(!text.slice(0,text.indexOf('\n  deploy:\n')).includes('CATALOG_LOAD'));
});

// Item 2 (owner, 17 Dec 2026): the gateway may roll out with the services when its own inputs (gateway/** and the
// gateway VEX) are unchanged since the selection base; when they changed, or on any doubt, it keeps its own wave
// after the services. The select job decides; the candidate records it (hashed and approved); the deploy reads it
// only from the approved candidate.
const sequentialGateway={changed:true,base:null};
test('the gateway inputs are gateway/** and the gateway VEX only',()=>{
  for(const p of ['gateway/Dockerfile','gateway/nginx.conf.template','gateway/proxy-headers.conf','gateway/new/route.conf',gatewayVexPath])
    assert.equal(isGatewayInput(p),true,p);
  for(const p of ['gateway','gatewayx/a','services/gateway/a.ts','docs/gateway/a.md','security/gateway-runtime.vex.json.md',
    'security/production-runtime-assessment.json','scripts/production_deployment.py','.github/workflows/production-backend-images.yml',
    undefined,null,''])
    assert.equal(isGatewayInput(p),false,String(p));
});
test('unchanged gateway inputs since the base let the gateway roll out with the services',()=>{
  const base='a'.repeat(40);
  assert.deepEqual(gatewayInputsChanged(base,()=>'services/ehr-api/src/a.ts\0scripts/production_deployment.py\0',always),{changed:false,base});
  // An empty diff is no change either (selection still builds all 13, as before).
  assert.deepEqual(gatewayInputsChanged(base,()=>'',always),{changed:false,base});
  for(const p of ['gateway/nginx.conf.template','gateway/Dockerfile',gatewayVexPath])
    assert.deepEqual(gatewayInputsChanged(base,()=>`docs/a.md\0${p}\0`,always),{changed:true,base},p);
});
test('the gateway decision fails closed to the sequential wave on any doubt',()=>{
  const base='a'.repeat(40), clean=()=>'docs/a.md\0';
  for(const b of [undefined,null,'','0'.repeat(40),'abc','A'.repeat(40),'g'.repeat(40),`${base}\n`,base.slice(1)])
    assert.deepEqual(gatewayInputsChanged(b,clean,always),sequentialGateway,JSON.stringify(b));
  assert.deepEqual(gatewayInputsChanged(base,()=>{throw Error('fatal: bad object');},always),sequentialGateway);
  assert.deepEqual(gatewayInputsChanged(base,clean,()=>false),sequentialGateway);
  assert.deepEqual(gatewayInputsChanged(base,clean,()=>{throw Error('git missing');}),sequentialGateway);
  assert.deepEqual(gatewayInputsChanged(base,()=>undefined,always),sequentialGateway);
});
test('a file moved out of gateway/ changes the gateway inputs, read from real git history',()=>{
  const repo=mkdtempSync(join(tmpdir(),'hid-gateway-'));
  const git=(...a)=>execFileSync('git',['-C',repo,'-c','user.name=t','-c','user.email=t@example.invalid',...a],{encoding:'utf8'}).trim();
  try{
    git('init','-q');
    mkdirSync(join(repo,'gateway'));mkdirSync(join(repo,'docs'));
    writeFileSync(join(repo,'gateway/nginx.conf.template'),'server {}\n'.repeat(20));writeFileSync(join(repo,'docs/a.md'),'a\n');
    git('add','.');git('commit','-qm','base');
    const base=git('rev-parse','HEAD');
    const diff=b=>execFileSync('git',['-C',repo,'diff','--no-renames','--name-only','-z',b,'HEAD'],{encoding:'utf8'});
    const ancestor=sha=>{try{execFileSync('git',['-C',repo,'merge-base','--is-ancestor',sha,'HEAD'],{stdio:'ignore'});return true;}catch{return false;}};
    writeFileSync(join(repo,'docs/a.md'),'b\n');git('commit','-qam','docs');
    assert.deepEqual(gatewayInputsChanged(base,diff,ancestor),{changed:false,base});
    git('mv','gateway/nginx.conf.template','docs/nginx.conf.template');git('commit','-qm','move');
    assert.deepEqual(gatewayInputsChanged(base,diff,ancestor),{changed:true,base});
    // A base on another line of history is not an ancestor of HEAD.
    const unrelated=git('commit-tree','HEAD^{tree}','-m','unrelated root');
    assert.deepEqual(gatewayInputsChanged(unrelated,diff,ancestor),sequentialGateway);
  }finally{rmSync(repo,{recursive:true,force:true});}
});
test('the select job writes the gateway decision for the run it selected',()=>{
  const folder=mkdtempSync(join(tmpdir(),'hid-select-output-'));
  const select=env=>{
    const output=join(folder,'output');writeFileSync(output,'');
    const clean={...process.env};for(const k of ['GITHUB_EVENT_NAME','BASE_SHA','REQUESTED_COMPONENT','GITHUB_TOKEN','GITHUB_REF'])delete clean[k];
    execFileSync(process.execPath,[join(repoRoot,'scripts/production-backend-build.mjs'),'matrix'],
      {cwd:repoRoot,env:{...clean,GITHUB_OUTPUT:output,...env},stdio:['ignore','pipe','pipe']});
    return Object.fromEntries(readFileSync(output,'utf8').trim().split('\n').map(l=>[l.slice(0,l.indexOf('=')),l.slice(l.indexOf('=')+1)]));
  };
  try{
    // A dispatch names its components and has no base: the gateway keeps its own wave.
    let out=select({GITHUB_EVENT_NAME:'workflow_dispatch',REQUESTED_COMPONENT:'gateway'});
    assert.equal(out.matrix,'{"component":["gateway"]}');
    assert.equal(out.gateway_inputs_changed,'true');assert.equal(out.gateway_inputs_base,'');
    // A known ancestor base whose diff leaves the gateway inputs alone (here HEAD itself: an empty diff).
    const head=execFileSync('git',['-C',repoRoot,'rev-parse','HEAD'],{encoding:'utf8'}).trim();
    out=select({GITHUB_EVENT_NAME:'pull_request',REQUESTED_COMPONENT:'changed',BASE_SHA:head});
    assert.equal(out.gateway_inputs_changed,'false');assert.equal(out.gateway_inputs_base,head);
    // A push without the Actions API (no token) has no base.
    out=select({GITHUB_EVENT_NAME:'push',REQUESTED_COMPONENT:'changed',GITHUB_REF:`refs/heads/${releaseBranch}`});
    assert.equal(out.gateway_inputs_changed,'true');assert.equal(out.gateway_inputs_base,'');
  }finally{rmSync(folder,{recursive:true,force:true});}
});
test('the gateway decision passes from select to the candidate, and the deploy reads it only from the approved candidate',()=>{
  const text=readFileSync(join(repoRoot,'.github/workflows/production-backend-images.yml'),'utf8');
  const select=text.slice(text.indexOf('\n  select:\n'),text.indexOf('\n  build:\n'));
  assert.ok(select.includes('      gateway_inputs_changed: ${{ steps.matrix.outputs.gateway_inputs_changed }}\n'));
  assert.ok(select.includes('      gateway_inputs_base: ${{ steps.matrix.outputs.gateway_inputs_base }}\n'));
  // select checks out the full history, which the diff needs.
  assert.ok(/fetch-depth: 0\n/.test(select));
  const candidate=text.slice(text.indexOf('\n  candidate:\n'),text.indexOf('\n  deploy:\n'));
  assert.ok(candidate.includes('          GATEWAY_INPUTS_CHANGED: ${{ needs.select.outputs.gateway_inputs_changed }}\n'));
  assert.ok(candidate.includes('          GATEWAY_INPUTS_BASE: ${{ needs.select.outputs.gateway_inputs_base }}\n'));
  assert.ok(/needs: \[select, build, publish\]/.test(candidate)&&/fetch-depth: 0\n/.test(candidate));
  const deploy=text.slice(text.indexOf('\n  deploy:\n'));
  assert.ok(!/gateway_inputs|GATEWAY_INPUTS/.test(deploy));
  const rollback=readFileSync(join(repoRoot,'.github/workflows/production-backend-rollback.yml'),'utf8');
  assert.ok(!/gateway_inputs|GATEWAY_INPUTS/.test(rollback));
});
