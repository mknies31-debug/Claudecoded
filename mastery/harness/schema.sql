-- Minimal harness core. Postgres 16 tested. Patterns cited in HARNESS-MASTERY-BRIEF.md.
create table tasks (
  id          bigserial primary key,
  idem_key    text not null unique,          -- client-chosen, per Stripe idempotent-request pattern
  intent      jsonb not null,
  intent_hash text not null,                 -- same key + different hash = reject (Stripe behavior)
  state       text not null default 'queued'
              check (state in ('queued','running','awaiting_confirm','done','failed','dead')),
  attempts    int  not null default 0,       -- doubles as the fencing token
  max_attempts int not null default 3,
  locked_by   text,
  lease_until timestamptz,
  run_at      timestamptz not null default now(),
  budget_usd  numeric(10,4) not null default 0.25,
  result      jsonb,
  created_at  timestamptz not null default now()
);
create index on tasks (state, run_at);

-- enqueue: idempotent. Returns existing row on replay, raises on key reuse with different intent.
create function enqueue(p_key text, p_intent jsonb) returns tasks language plpgsql as $$
declare h text := md5(p_intent::text); r tasks;
begin
  insert into tasks(idem_key,intent,intent_hash) values (p_key,p_intent,h)
    on conflict (idem_key) do nothing returning * into r;
  if r.id is null then
    select * into r from tasks where idem_key = p_key;
    if r.intent_hash <> h then raise exception 'idempotency key reused with different intent'; end if;
  end if;
  return r;
end $$;

-- claim: SKIP LOCKED + lease. Also reclaims running tasks whose lease expired (crash recovery).
create function claim(p_worker text, p_lease interval default '60 seconds') returns tasks language plpgsql as $$
declare r tasks;
begin
  select * into r from tasks
   where ( (state='queued' and run_at <= now())
        or (state='running' and lease_until < now()) )
     and attempts < max_attempts
   order by run_at, id limit 1
   for update skip locked;
  if r.id is null then return null; end if;
  update tasks set state='running', attempts=attempts+1, locked_by=p_worker,
         lease_until = now()+p_lease where id=r.id returning * into r;
  return r;
end $$;

-- heartbeat: false means the lease was lost; the worker must stop.
create function heartbeat(p_id bigint, p_worker text, p_attempt int, p_lease interval default '60 seconds')
returns boolean language sql as $$
  with u as (update tasks set lease_until=now()+p_lease
             where id=p_id and locked_by=p_worker and attempts=p_attempt and state='running' returning 1)
  select exists(select 1 from u) $$;

-- finish: fenced by (worker, attempt). A stale worker cannot overwrite a newer attempt.
create function finish(p_id bigint, p_worker text, p_attempt int, p_state text, p_result jsonb)
returns boolean language sql as $$
  with u as (update tasks set state=p_state, result=p_result, lease_until=null
             where id=p_id and locked_by=p_worker and attempts=p_attempt and state='running' returning 1)
  select exists(select 1 from u) $$;

-- janitor: expired lease with attempts exhausted -> dead (visible, never silently lost)
create function janitor() returns int language sql as $$
  with u as (update tasks set state='dead', lease_until=null
             where state='running' and lease_until < now() and attempts >= max_attempts returning 1)
  select count(*)::int from u $$;

-- effect journal: one row per external write, keyed. Replay returns the saved response.
create table effects (
  idem_key text primary key, task_id bigint references tasks(id),
  kind text not null, request_hash text not null,
  status text not null default 'started' check (status in ('started','succeeded')),
  response jsonb, created_at timestamptz not null default now()
);
-- begin_effect returns: 'new' (go do it), 'replay' (already succeeded, use saved response),
-- 'unknown' (started, never confirmed: must VERIFY with readback before retrying)
create function begin_effect(p_key text, p_task bigint, p_kind text, p_hash text) returns text language plpgsql as $$
declare e effects;
begin
  insert into effects(idem_key,task_id,kind,request_hash) values (p_key,p_task,p_kind,p_hash)
    on conflict do nothing returning * into e;
  if e.idem_key is not null then return 'new'; end if;
  select * into e from effects where idem_key=p_key;
  if e.request_hash <> p_hash then raise exception 'effect key reused with different request'; end if;
  return case e.status when 'succeeded' then 'replay' else 'unknown' end;
end $$;

-- cost ledger + budget gate
create table ledger (
  id bigserial primary key, task_id bigint references tasks(id),
  kind text not null check (kind in ('model','tool')), label text not null,
  tokens_in int, tokens_out int, usd numeric(10,6) not null, ts timestamptz not null default now()
);
create function spend(p_task bigint, p_kind text, p_label text, p_usd numeric) returns boolean language plpgsql as $$
declare spent numeric; cap numeric;
begin
  select budget_usd into cap from tasks where id=p_task for update;   -- serialize spenders per task
  select coalesce(sum(usd),0) into spent from ledger where task_id=p_task;
  if spent + p_usd > cap then return false; end if;                   -- refuse BEFORE the call
  insert into ledger(task_id,kind,label,usd) values (p_task,p_kind,p_label,p_usd);
  return true;
end $$;
