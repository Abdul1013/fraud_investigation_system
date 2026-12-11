<!--
============================================================================
FILE:        docs/evidence/week29/verification.md
PURPOSE:     Record committed-baseline and actual durable recovery verification.
OWNER:       Fraud Investigation Engineering
SINCE:       week-29
RELATED:     context.md, curriculum week 29
NOTES:
  - Keep measured results separate from fixtures and pending human review.
============================================================================
-->
# Week 29 verification

Committed Week 28 baseline: 87 discovered, 86 passed, no failures/errors, one optional
native-model test skipped. Existing uncommitted ingestion fixes were not required.

Focused durable recovery suite: five tests passed against actual isolated PostgreSQL
and Temporal CLI containers. Model outputs and verified step-up were explicit fixtures.

| Scenario | Proof |
| --- | --- |
| Worker and service restart | Same persisted workflow resumed its human wait; completed model calls did not repeat |
| Duplicate outbox delivery | Stable workflow ID with duplicate rejection; one simulator effect |
| Retry | One transient provider failure retried successfully; committed response reused |
| Revocation and exhausted retries | No model call with revoked delegation; three transient attempts then safe failure |
| Cancellation | Reservation released without a simulator action |
| Operation-key conflict | Changed proposal input with the same key rejected |
| History privacy/replay | Payload data decoded and checked for private sentinels/tokens; SDK replayer accepted the history |

Initial tests found wrapped cancellation cleanup and restart-readiness problems; both
were fixed and rerun. Spring-managed cache eviction closes the test context before its
containers, avoiding background polling of removed databases.

Full clean reconstructed-source verification passed: **92 discovered, 91 passed, zero
failures/errors, one optional native-model test skipped**. Source was reconstructed
from the committed baseline plus the selected patch; existing ingestion fixes and the
unrelated concurrently added document were absent.
No cloud service, real account action, human review, commit or tag was performed.
