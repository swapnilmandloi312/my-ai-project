# Recovery and dependency evidence

Run [observatory-recovery-dependencies.sql](observatory-recovery-dependencies.sql) with an authorized read-only operations connection. It returns aggregate counts only, not task identities, job inputs, or receipt details. Save the query revision, UTC event cutoff and graph read time alongside results.

## Terminal recovery

- The seven-day event cohort contains one reason-coded terminal failure per authorized evidence job. Matching job and attempt identifiers link the recorded failure transition to its diagnostic event; generic retries and authority cancellations are excluded. An absence of classified rows is not evidence that no failures occurred.
- Recovery must be traceable through the failed job's diagnosis, the explicit prerequisite edge and the validation checkpoint. Revalidate source job and event identities, matching tool/category and inputs, valid leased output, strictly later success, and matching independent scheduled receipt. A receipt shared by multiple diagnoses in the cohort is excluded from the numerator for all those diagnoses.
- The 24-hour recovery rate uses all terminal failures with a full 24 hours of observation, including unmatched ones. The numerator additionally requires a matching receipt within 24 hours of the reason-coded failure and an attributable validation checkpoint by the reporting cutoff. A null rate is insufficient denominator; an observed zero is no qualifying recovery among present matured cases. It does not establish that recovery automation caused any later success.

## Dependencies

- Organizational task edges are a current snapshot. A prerequisite whose task is marked completed is a state observation, not proof that a downstream task was released or executed. The graph has no revision timeline in this report; do not interpret the event cutoff as historical graph reconstruction.
- The execution cohort counts the first retained start event of each authorized child job within seven days. An upstream-first observation requires a linked parent in the same workspace, a matching leased deliverable, an attributable successful transition, and strict timestamp ordering before the child start. Missing ordering evidence is not proof the scheduler bypassed a gate. No starts means a null ordering rate.
- Job approval/service linkage is an eligibility filter, not reconstruction of every historical authority state. Results depend on retained events and unchanged identity links. No spending, human involvement, application quality, or causal system improvement is inferred.

## Acceptance

- With a missing workspace, both coverage labels indicate that it does not exist and both rates are null.
- Compare an actual workspace's graph counts with its edge register; missing links plus the two prerequisite state counts equal the recorded edges.
- Verify an isolated fixture with correct and mismatched attempts, two matured failures and one still inside the horizon, one verified recovery, another link pointed at a different job's success event, and two starts with only one ordered upstream success. Only the exact-identity pair counts. A variant that points both recovery validations at the same valid receipt must count neither as uniquely verified. Keep fixture results out of production acceptance.
