#!/usr/bin/env python3
# ============================================================================
# FILE: scripts/aws_release.py
# PURPOSE: Run a reviewed migration-first ECS release with account checks and application rollback.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: .github/workflows/release.yml, infra/terraform
# NOTES: Dry-run by default. Execute requires explicit billable approval and a protected GitHub environment.
#        Database migrations and human-authorized actions are never reversed by application rollback.
# ============================================================================
import argparse,json,os,re,subprocess,urllib.request,urllib.error,urllib.parse
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--execute',action='store_true');p.add_argument('--account',required=True);p.add_argument('--region',default='eu-west-1');p.add_argument('--cluster',default='fraud-staging');p.add_argument('--migration-task',required=True);p.add_argument('--subnets',nargs='+',required=True);p.add_argument('--security-group',required=True);p.add_argument('--image',required=True);p.add_argument('--release-file',choices=['classpath:releases/release-a.json','classpath:releases/release-b.json'],required=True);p.add_argument('--api-url',required=True);p.add_argument('--approval-record',default='');p.add_argument('--evidence',type=Path,default=Path('.runtime/deployment/release.json'));a=p.parse_args()
if not re.fullmatch(r'[0-9]{12}',a.account) or not re.fullmatch(re.escape(a.account)+r'\.dkr\.ecr\.'+re.escape(a.region)+r'\.amazonaws\.com/[^@]+@sha256:[0-9a-f]{64}',a.image):raise SystemExit('Account, region and immutable private image must match')
if not a.api_url.startswith('https://') or urllib.parse.urlparse(a.api_url).username:raise SystemExit('Use the confirmed HTTPS API origin')
plan={'mode':'execute' if a.execute else 'dry-run','account':a.account,'region':a.region,'cluster':a.cluster,'image':a.image,'releaseFile':a.release_file,'steps':['verify caller account','clone and run migration task','require migration exit zero','register API/worker definitions','update services and await stability','verify actual running image digest','HTTPS readiness and unauthorized-request checks'],'approval':'required before execution','databaseRollback':'separate; never automatic'}
if not a.execute:print(json.dumps(plan,indent=2));raise SystemExit(0)
if os.environ.get('FRAUD_BILLABLE_DEPLOYMENT_APPROVED')!='yes' or not a.approval_record:raise SystemExit('Billable deployment requires explicit approval and its review record')
def aws(*parts):
    result=subprocess.run(['aws','--region',a.region,*parts,'--output','json','--no-cli-pager'],capture_output=True,text=True)
    if result.returncode:raise RuntimeError('AWS operation failed: '+parts[0]+' '+parts[1]+'; inspect authorized service diagnostics')
    return json.loads(result.stdout) if result.stdout.strip() else {}
def wait(*parts):
    result=subprocess.run(['aws','--region',a.region,*parts,'--no-cli-pager'],capture_output=True,text=True)
    if result.returncode:raise RuntimeError('Bounded ECS stability wait failed')
def register(reference,role):
    original=aws('ecs','describe-task-definition','--task-definition',reference)['taskDefinition']
    allowed=['family','taskRoleArn','executionRoleArn','networkMode','containerDefinitions','volumes','placementConstraints','requiresCompatibilities','cpu','memory','runtimePlatform','ephemeralStorage']
    definition={key:original[key] for key in allowed if key in original}
    for container in definition['containerDefinitions']:
        if container['name'] in [role,'prepare-scratch']:container['image']=a.image
        if container['name']==role and role in ['api','worker']:
            env=[item for item in container.get('environment',[]) if item['name']!='AI_RELEASE_FILE'];env.append({'name':'AI_RELEASE_FILE','value':a.release_file});container['environment']=env
        if any(re.search(r'PASSWORD|SIGNING_KEY|BEARER_TOKEN',item['name']) for item in container.get('environment',[])):raise RuntimeError('Task contains a credential-like plaintext environment field')
    return aws('ecs','register-task-definition','--cli-input-json',json.dumps(definition))['taskDefinition']['taskDefinitionArn']
if aws('sts','get-caller-identity')['Account']!=a.account:raise SystemExit('AWS caller account does not match the approved target')
repository=a.image.split('/',1)[1].rsplit('@',1)[0];digest=a.image.rsplit('@',1)[1]
manifest=aws('ecr','batch-get-image','--repository-name',repository,'--image-ids','imageDigest='+digest)
if len(manifest.get('images',[]))!=1 or 'manifests' in json.loads(manifest['images'][0]['imageManifest']):raise SystemExit('Release requires a reviewed single-platform ARM64 manifest; OCI indexes need separate digest resolution')

services=aws('ecs','describe-services','--cluster',a.cluster,'--services','api','worker')['services']
if len(services)!=2 or any(service['desiredCount']<1 for service in services):raise SystemExit('Initialize and review staging services before running a release')
previous={service['serviceName']:service['taskDefinition'] for service in services};updated=[];report={**plan,'approvalRecord':a.approval_record,'previousTasks':previous,'cloudDeployment':'in progress'}
try:
    task=register(a.migration_task,'migrate');network={'awsvpcConfiguration':{'subnets':a.subnets,'securityGroups':[a.security_group],'assignPublicIp':'DISABLED'}}
    started=aws('ecs','run-task','--cluster',a.cluster,'--task-definition',task,'--launch-type','FARGATE','--network-configuration',json.dumps(network))
    if started.get('failures') or len(started.get('tasks',[]))!=1:raise RuntimeError('Migration task was not admitted')
    migration=started['tasks'][0]['taskArn'];wait('ecs','wait','tasks-stopped','--cluster',a.cluster,'--tasks',migration)
    stopped=aws('ecs','describe-tasks','--cluster',a.cluster,'--tasks',migration)['tasks'][0]
    main=next(container for container in stopped['containers'] if container['name']=='migrate')
    if main.get('exitCode')!=0:raise RuntimeError('Migration failed; application rollout was not started')
    report['migrationTask']=migration;report['migrationExitCode']=0
    deployed={}
    for role in ['worker','api']:
        deployed[role]=register(previous[role],role);aws('ecs','update-service','--cluster',a.cluster,'--service',role,'--task-definition',deployed[role]);updated.append(role)
    wait('ecs','wait','services-stable','--cluster',a.cluster,'--services','api','worker')
    expected=a.image.rsplit('@',1)[1];actual={}
    for role in ['api','worker']:
        ids=aws('ecs','list-tasks','--cluster',a.cluster,'--service-name',role,'--desired-status','RUNNING')['taskArns']
        if not ids:raise RuntimeError('No running service tasks after rollout')
        tasks=aws('ecs','describe-tasks','--cluster',a.cluster,'--tasks',*ids)['tasks'];digests=[container.get('imageDigest') for task in tasks for container in task['containers'] if container['name']==role]
        if not digests or any(digest!=expected for digest in digests):raise RuntimeError('Running image digest differs from the approved artifact')
        actual[role]=digests
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self,*args,**kwargs):return None
    client=urllib.request.build_opener(NoRedirect())
    def status(path):
        try:
            with client.open(a.api_url.rstrip('/')+path,timeout=15) as response:return response.status
        except urllib.error.HTTPError as error:return error.code
    if status('/actuator/health/readiness')!=200 or status('/v1/security/me')!=401:raise RuntimeError('HTTPS readiness or anonymous authorization smoke failed')
    report.update({'cloudDeployment':'verified release','taskDefinitions':deployed,'actualImageDigests':actual,'readinessStatus':200,'anonymousIdentityStatus':401,'apiUrl':a.api_url,'humanOtpAndSimulatorReview':'pending separate authorized review'})
except Exception as failure:
    rollback={}
    for role in updated:
        try:aws('ecs','update-service','--cluster',a.cluster,'--service',role,'--task-definition',previous[role]);rollback[role]='requested'
        except Exception:rollback[role]='request failed; operator intervention required'
    report.update({'cloudDeployment':'failed; application rollback requested' if updated else 'failed before application rollout','failureType':type(failure).__name__,'rollbackRequests':rollback,'databaseRollback':'not attempted; inspect the forward migration separately'})
    raise
finally:
    a.evidence.parent.mkdir(parents=True,exist_ok=True);a.evidence.write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps({'status':report['cloudDeployment'],'evidence':str(a.evidence)}))
