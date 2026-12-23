#!/usr/bin/env python3
# ============================================================================
# FILE: scripts/release_source_digest.py
# PURPOSE: Identify the exact application build inputs independently of uncommitted Git history.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: Dockerfile
# NOTES: Source bytes only; excludes secrets, evidence, runtime downloads and model binaries.
# ============================================================================
import hashlib
from pathlib import Path
root=Path(__file__).resolve().parents[1]
names=[Path('pom.xml'),Path('Dockerfile'),Path('.dockerignore'),Path('infra/container/entrypoint.sh'),Path('infra/container/HealthProbe.java')]
names+=sorted(p.relative_to(root) for p in (root/'src/main').rglob('*') if p.is_file())
digest=hashlib.sha256()
for name in sorted(set(names)):
    digest.update(str(name).encode()+b'\0');digest.update((root/name).read_bytes());digest.update(b'\0')
print(digest.hexdigest())
