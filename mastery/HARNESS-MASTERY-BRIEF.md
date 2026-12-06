# HARNESS MASTERY BRIEF (living) — Claude seat, harness engineering
Started 2026-12-06. Grow this file; never restart it. Every entry ends with "CHANGES IN OUR BUILD".
Labels: VERIFIED = I read the source or ran the test (named). UNVERIFIED = I did not.

---------------------------------------------------------------
## FILING 1 — Minimal harness design for the first loop (2026-12-06)
Loop: typed intent -> queue -> one Drive read/write -> verified result.
Code + tests: mastery/harness/ (schema.sql, test.sh, gate.mjs, gate.test.mjs).

### 1. What I ran (VERIFIED by test)
- Postgres 16.15 on this container. `test.sh`: 16 of 16 pass, run twice. Node 22.23.5 `node --test gate.test.mjs`: 6 of 6 pass.
- Proven by test: idempotent enqueue (replay = one row; same key + different intent is rejected); 8 concurrent workers claimed 301 tasks, every task exactly once, no duplicates; crash recovery by lease expiry; a stale worker's heartbeat and finish are refused (fencing by attempt number); a poison task goes to `dead` after max attempts, never lost; effect journal returns new / unknown / replay; budget refuses the call BEFORE it overspends (3 x $0.10 against a $0.25 cap: yes, yes, no).
- Limits of my tests: key-reuse rejections are checked only by non-zero exit, not by message text. No test of a worker crashing mid-transaction, of clock skew, or of load beyond 8 local workers. All numbers are synthetic.

### 2. Queue pattern — sources
- VERIFIED (read): PostgreSQL SELECT docs, locking clause. SKIP LOCKED skips rows that can't be locked immediately. The docs say it gives "an inconsistent view of the data, so this is not suitable for general purpose work, but can be used to avoid lock contention with multiple consumers accessing a queue-like table." https://www.postgresql.org/docs/current/sql-select.html
- VERIFIED (read the code): graphile-worker, sql/000009.sql, the job-claim function. It selects with `for update skip locked`, filters `locked_at is null or locked_at < now - job_expiry` (default 4 hours), `attempts < max_attempts`, orders by priority, run_at, id, then sets attempts+1, locked_by, locked_at. https://github.com/graphile/worker/blob/main/sql/000009.sql . I read migration 000009 only. Later migrations may change it. add_job in 000018 defaults max_attempts to 25 (read).
- VERIFIED (read the README): pg-boss relies on SKIP LOCKED for concurrent claiming. I did NOT read its source (my fetch of its src files failed), so I cite nothing about its internals.
- WHAT I ADDED beyond graphile-worker (my design, tested above, not copied from a source): a short lease with heartbeat (60 s, not 4 hours), and a fencing token (attempts) checked on heartbeat and finish. Reason: a 4-hour lease means a crashed voice task sits dead for 4 hours; our standard is 30 seconds.
- CHANGES IN OUR BUILD: use `schema.sql` as the first queue. One Postgres, five functions. Do not build a custom queue in a Drive Doc.

### 3. Idempotency pattern — sources
- VERIFIED (read): Stripe API reference. Client generates the key (V4 UUID suggested, up to 255 chars). First request's status and body are saved and returned on retry. Keys can be pruned after 24 hours. Incoming parameters are compared to the original, and a mismatch is an error. Results are saved only once execution begins; validation failures or concurrent conflicts are not saved and can be retried. https://docs.stripe.com/api/idempotent_requests
- Our `enqueue()` and `begin_effect()` copy that contract: same key + same hash = replay, same key + different hash = reject.
- CHANGES IN OUR BUILD: the typed intent carries a client-made idempotency key from the phone. A double tap cannot make two tasks. Same for each outside write, keyed by task + step.

### 4. Gate pattern — sources
- VERIFIED (read): Google ADK callbacks doc. `before_tool_callback` returning a dict "skips the execution of the actual tool function"; the dict becomes the tool result. Stated use: "validating tool arguments, applying policy restrictions." https://google.github.io/adk-docs/callbacks/
- VERIFIED (read): Claude Agent SDK permissions doc. Evaluation order: hooks, then deny rules, then ask rules. Deny rules apply even in bypassPermissions mode and even if a hook said allow. A hook that returns allow does not skip deny or ask rules. https://docs.claude.com/en/docs/agent-sdk/permissions
- VERIFIED (read): ADK safety doc lists in-tool guardrails, identity and authorization, and callbacks as layers. https://google.github.io/adk-docs/safety/
- `gate.mjs` (tested, mine): risk is a required property at tool definition, frozen; unknown tool is denied; deny list beats approvals; a commit-class tool passes only with a human yes bound to that exact call key.
- CHANGES IN OUR BUILD: the Build Room already says the app must not decide what needs a yes. `gate.mjs` agrees: the tool's own code declares its risk, and the model never does. `gate.js` placeholder tool names (send_price, place_hold) should be replaced by real registry entries with a risk class.

### 5. The one Drive read/write — sources
- VERIFIED (read): Drive API files.generateIds returns IDs "which can be provided in create or copy requests." Per the Drive uploads guide: "You can safely retry uploads with pre-generated IDs if there's an indeterminate server error or timeout. If the file action is successful, subsequent retries return a 409 Conflict ... and duplicate files aren't created." https://developers.google.com/workspace/drive/api/guides/manage-uploads
- VERIFIED (read), the catch: pre-generated IDs are NOT supported for Google Workspace files, except folders and drive-sdk. So the Drive write cannot be a native Google Doc with this trick.
- VERIFIED (read): files resource. md5Checksum and sha256Checksum are populated only for files with binary content, not Docs Editors files. headRevisionId is likewise binary-content only. https://developers.google.com/workspace/drive/api/reference/rest/v3/files
- VERIFIED (read): Drive quota is measured in units. Per-minute limits: 1,000,000 units per project and 325,000 per user per project. The page says the daily 1 TiB egress limit is not enforced yet. https://developers.google.com/workspace/drive/api/guides/limits . I did not work out units per call.
- DESIGN (mine, UNVERIFIED in practice): write the result as a plain .json or .md file with a pre-generated ID. Read it back by file ID and compare md5Checksum with the hash we computed before upload. A match is the verification evidence. If the write times out, retry with the same ID: success or 409 both mean "check by readback," never "write again."
- CHANGES IN OUR BUILD: the first loop writes a plain file into the Smart Room folder, not an edit to a Doc. The human-readable mirror (a Doc) is a second, separate step that can fail without losing the result. This also settles the "Drive as bus" argument for this loop: Drive is only the destination.
- ALSO NOTE (VERIFIED from this session): my Drive connector reports canEdit=false on the Build Room and canAddChildren=false on the Build folder. Whatever credentials the server uses, the folder permission must be granted to that identity first.

### 6. Ledger pattern
- `spend()` (mine, tested): locks the task row, sums the ledger, refuses if the next charge would pass budget_usd, otherwise inserts. Refusal happens before the model or tool call.
- UNVERIFIED: no vendor price table read yet. The $0.25 default is a placeholder, not a number from a source. Per-model cost must come from the vendor's pricing page when we pick the model.
- CHANGES IN OUR BUILD: every model call and tool call writes a ledger row. A task over budget stops and says so. Model routing by job class waits until the ledger has real rows.

### 7. Minimal loop, step by step
1. Phone sends {idem_key, intent}. Server calls enqueue(). Replay-safe.
2. Worker calls claim(), starts a heartbeat every 20 s. Heartbeat false = stop at once.
3. Worker asks the reasoning model for the next tool call. spend() first.
4. gate(call): allow / deny / needs_confirm. A needs_confirm call parks the task in awaiting_confirm. (State exists in schema; the confirm path is NOT built or tested yet.)
5. begin_effect() before any outside write. 'unknown' means verify first.
6. Drive write with pre-generated ID, then readback by md5Checksum.
7. finish() with the evidence in `result`: file ID, hash, timestamps, ledger total.
8. Janitor runs on a timer.

### 8. Not done, named plainly
- No real model call, no real Drive call, no HTTP layer, no heartbeat loop, no confirm queue. The design is tested at the database and gate level only.
- Not read yet: pg-boss source, Temporal, Inngest, LangGraph checkpointing, OpenHands, Stagehand, browser-use, MCP spec, any post-mortems. These are next.

---------------------------------------------------------------
## NEXT FILINGS (queue)
2. Crash-injection test through a real Drive write (needs credentials).
3. Browser automation: Stagehand and browser-use code and published success rates.
4. Files-first memory and skill capture.
5. Model routing and cost per job class, once real ledger rows exist.
