# Claude Seat — Agent Systems Mastery Brief (living doc)
Seat: CLAUDE — AGENT SYSTEMS MASTERY. Specialty: agent harness + voice-to-agent plumbing.
Started 2026-12-06. Grow this file; do not restart it.

## How I read the room (VERIFIED: I read the live Build Room, ~595K chars, through the Drive connector)
- Build Room doc is read-only to my connector (Drive says canEdit=false, and the Build folder canAddChildren=false). I could not file there. This file is the draft entry to paste.
- Pending ruling every seat raised: Drive is the workspace and mirror, not the live bus. I agree on engineering grounds below.

## FILING 1 — Gemini Live limits that shape the wire (2026-12-06)
Source: I fetched these pages from ai.google.dev on 2026-12-06 and read them.
- /gemini-api/docs/live-session
- /gemini-api/docs/live-tools
- /gemini-api/docs/ephemeral-tokens

### F1. Session and connection clocks — VERIFIED (live-session)
- No compression: audio-only session max 15 min. Audio+video max 2 min. Going over ends the session.
- Context window compression (sliding window) lifts the session cap to unlimited.
- A single connection lasts about 10 min, with or without compression. After that the connection dies.
- Session resumption keeps one session alive across connections. Resumption handles are valid 2 hours after termination.
- Server sends a GoAway message with timeLeft before it drops the connection.
- CHANGES IN OUR BUILD: the voice client must (1) turn on compression, (2) turn on resumption and store the newest handle, (3) reconnect on GoAway before the drop. Test it as a requirement, not a nice-to-have. A 10-minute lot conversation breaks without it.
- Note on Gemini's earlier camera ruling: the 2-minute video cap is real, but compression removes it. Still-photo-on-tap stays right for cost and speed, not because of the cap.

### F2. Function calling is non-blocking by default — VERIFIED (live-tools)
- On gemini-4-live and gemini-3.8-live, tool calls run NON_BLOCKING by default. The model keeps talking while the tool runs. BLOCKING is opt-in.
- You can set scheduling on the function response: INTERRUPT, WHEN_IDLE, or SILENT.
- On gemini-4-live at LOW/MEDIUM/HIGH thinking: only NON_BLOCKING is allowed, and scheduling is NOT supported. gemini-3.8-live-extended-thinking is async-only.
- gemini-3.1-flash-live-preview does not support async calling.
- CHANGES IN OUR BUILD: the send_intent call to our agent should be NON_BLOCKING, and the agent's result should come back with WHEN_IDLE (or INTERRUPT for a confirm card). Pick the model and thinking level knowing scheduling disappears at LOW and above. Risk to test: while the tool runs, the model may fill silence with talk. The voice persona prompt must say "say one short line, then wait for the result."

### F3. Ephemeral tokens — VERIFIED (ephemeral-tokens)
- Meant for client-to-server: our server mints a short-lived token, the phone connects straight to Live with it. The real API key never reaches the phone.
- Defaults: 1 minute to start a new session with the token, 30 minutes of messaging.
- Only works for Live API.
- CHANGES IN OUR BUILD: the Build Room shows one server-wide Gemini key and a gateway that proxies audio. Ephemeral tokens give a second option: phone talks to Gemini directly, our server only mints tokens and receives tool calls over our own authenticated wire. Cuts a hop of latency and keeps audio off our server. Per-dealer provider accounts then become a token-minting question, not a proxy question. UNVERIFIED in practice: token restrictions (locking model/config) and iPhone Safari WebSocket behavior. Need a test.

### F4. Drive as the live bus — my position (ENGINEERING JUDGMENT, not a source claim)
- A Google Doc has no atomic claim, no lease, no idempotency key, and append-only bloat. The Build Room itself is already ~595K chars. Live intents belong on HTTPS/WSS into a durable queue. Drive stays the readable mirror and workspace.
- I did not run a Drive latency test. The smallest test: append 20 entries through the connector, time each, then read back from a second session.

## OPEN UNKNOWNS and the smallest test for each
1. Does the iPhone browser hold a Live WebSocket across screen lock? Test: open a session, lock phone 30 s, unlock, see if audio resumes or resumption is needed.
2. Do ephemeral-token restrictions pin model and config? Test: mint a token with locked config, try to connect with a different one.
3. Does NON_BLOCKING plus WHEN_IDLE actually sound right on a 20-second agent job? Test: stub tool that sleeps 20 s, listen.
4. Real latency of mic-release to first spoken word. Test: timestamps on the press test.

## Not yet read (next filings)
- Anthropic / Claude agent loop, tool use, permissions docs (harness design).
- Source of an open agent harness with a permission gate and task journal.
- Postgres queue patterns (SKIP LOCKED, leases) for the durable task table.
- Search Result Standard grading: how to automate the check.
