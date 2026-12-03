#!/usr/bin/env python3
# ============================================================================
# FILE: scripts/package_local_models.py
# PURPOSE: Verify and package only the immutable model aliases required by reviewed releases.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: infra/container/Dockerfile.ollama
# NOTES: No model download, secret, inference request or Git operation. The context must stay in ignored runtime storage.
# ============================================================================
import argparse,hashlib,json,os,shutil,re
from pathlib import Path
root=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser();parser.add_argument('--source-models',type=Path,required=True);parser.add_argument('--context',type=Path,required=True);args=parser.parse_args()
context=args.context.resolve();runtime=(root/'.runtime').resolve()
if not context.is_relative_to(runtime) or context==runtime or context.exists():raise SystemExit('Choose a new context directory strictly inside .runtime')
source=args.source_models.resolve();references={}
for file in sorted((root/'src/main/resources/releases').glob('release-*.json')):
    release=json.loads(file.read_text())
    for key in ['modelVersion','embeddingSpace']:
        identity=release[key];name,digest=identity.removeprefix('ollama:').rsplit('@',1);repository,tag=name.rsplit(':',1)
        if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]{0,100}',repository) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]{0,100}',tag):raise SystemExit('Only reviewed library aliases are supported')
        references[name]=(Path('manifests/registry.ollama.ai/library')/repository/tag,digest)
context.mkdir(parents=True);(context/'models/manifests').mkdir(parents=True);blobs=set();blob_sources={};verified=[]
def sha(path):
    checksum=hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda:stream.read(1048576),b''):checksum.update(block)
    return checksum.hexdigest()
def include(relative,source_relative=None):
    original=source/(source_relative or relative)
    if not original.is_file() or original.is_symlink():raise SystemExit('Missing or non-regular model artifact')
    target=context/'models'/relative;target.parent.mkdir(parents=True,exist_ok=True)
    try:os.link(original,target)
    except OSError:shutil.copyfile(original,target)
for name,(relative,digest) in references.items():
    original=source/relative
    if not original.is_file():
        # Aliases may live in Ollama's runtime catalog rather than its compatibility manifest directory.
        # Reconstruct the reviewed alias in the image from already-present content, never download another version.
        candidates=[]
        for candidate in (source/'manifests').rglob('*'):
            if not candidate.is_file() or candidate.is_symlink():continue
            parsed=json.loads(candidate.read_text())
            if sha(candidate)==digest or any(layer.get('digest')=='sha256:'+digest and layer.get('mediaType')=='application/vnd.docker.distribution.manifest.v2+json' for layer in parsed.get('layers',[])):candidates.append(candidate)
        if not candidates:raise SystemExit('Pinned model content is not present in the local store')
        original=sorted(candidates)[0]
    manifest=json.loads(original.read_text());stored=sha(original)
    if stored!=digest:
        # Ollama 0.40 retains the registry manifest as a verified layer in its local transport manifest.
        layers=[layer for layer in manifest['layers'] if layer['mediaType']=='application/vnd.docker.distribution.manifest.v2+json' and layer['digest']=='sha256:'+digest]
        registry=source/'blobs'/('sha256-'+digest)
        if len(layers)!=1 or not registry.is_file() or sha(registry)!=digest:raise SystemExit('Pinned registry manifest is unavailable or changed')
        registry_manifest=json.loads(registry.read_text())
        if registry_manifest['config']!=manifest['config'] or registry_manifest['layers']!=[layer for layer in manifest['layers'] if layer not in layers]:raise SystemExit('Local model transport differs from its pinned registry content')
    if stored==digest:
        blobs.add('sha256:'+digest)
        blob_sources['sha256:'+digest]=original
    # Native v2 aliases point directly at the verified registry manifest blob.
    repository,tag=name.rsplit(':',1);alias=context/'models/manifests-v2/ollama.com/library'/repository/tag
    alias.parent.mkdir(parents=True,exist_ok=True)
    os.symlink(os.path.relpath(context/'models/blobs'/('sha256-'+digest),alias.parent),alias)
    verified.append({'alias':name,'registryManifestSha256':digest,'storedManifestSha256':stored})
    for layer in [manifest['config'],*manifest['layers']]:
        identity=layer['digest']
        if not identity.startswith('sha256:') or len(identity)!=71:raise SystemExit('Invalid model blob identity')
        blobs.add(identity)
total=0
for identity in sorted(blobs):
    relative=Path('blobs')/identity.replace(':','-')
    original=blob_sources.get(identity,source/relative)
    if sha(original)!=identity.removeprefix('sha256:'):raise SystemExit('Model blob checksum mismatch')
    include(relative,original);total+=original.stat().st_size
os.symlink('/tmp/model-metadata',context/'models/metadata')
shutil.copyfile(root/'infra/container/Dockerfile.ollama',context/'Dockerfile')
shutil.copyfile(root/'infra/container/ollama-entrypoint.sh',context/'ollama-entrypoint.sh')
print(json.dumps({'_purpose':'Verified local model context; weights remain outside source delivery','aliases':verified,'uniqueBlobs':len(blobs),'blobBytes':total,'hardlinksUsedWhereAvailable':True,'context':str(context.relative_to(root))},indent=2))
