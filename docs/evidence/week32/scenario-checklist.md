<!--
============================================================================
FILE:        docs/evidence/week32/scenario-checklist.md
PURPOSE:     Map operations acceptance scenarios to actual evidence.
OWNER:       Fraud Investigation Engineering
SINCE:       week-32
RELATED:     context.md, curriculum week 32
NOTES:
  - Human review remains pending; executable checks determine technical status.
============================================================================
-->

# Scenario checklist

| Scenario                                  | Evidence / status                                                                    |
| ----------------------------------------- | ------------------------------------------------------------------------------------ |
| Complete correlated investigation         | tempo-trace.json and lifecycle-audit.json; real Temporal restart, fixture model/MFA  |
| Actual local model usage                  | native-usage.json; real Qwen provider counts and explicit cost assumptions           |
| Slow operation and provider failure       | OperationalDemoTest: 1.2-second HTTP 503 protocol fixture                            |
| Alert firing and recovery                 | alert-timeline.json, actual Prometheus API transitions                               |
| Dashboard, target and rules ready         | operational-checks.json from actual monitoring APIs                                  |
| Sensitive exception content absent        | TelemetryPrivacyTest and collector allowlist; stored trace capture rejects sentinels |
| Bounded dimensions and parent propagation | SDK privacy test and actual audit trace comparison                                   |
| Full clean reconstructed regression       | Passed: 104 tests, four optional skips; see verification.json                        |
| Human review                              | reviewed                                                                             |
| Cloud deployment / long-window SLO        | pending                                                                              |
