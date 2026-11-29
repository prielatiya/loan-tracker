-- RLS / permission test for loan-tracker.
-- Run in Supabase: SQL Editor -> New query -> paste -> Run.
-- SAFE: every change (test users, test rows) is rolled back at the end. Nothing is kept.
-- Output: one row per check. pass = false means the database allows something it should not (or blocks something it should allow).
-- "expected" describes the DESIRED secure behaviour, so some rows fail until the fixes are applied.

create temp table if not exists rls_results (n int, actor text, test text, expected text, got text, pass boolean);
truncate rls_results;

do $main$
declare
  res text[] := '{}';
  a record;
  t record;
  victim uuid := gen_random_uuid();
  got text;
  exp text;
  adm boolean; act boolean; v boolean; m boolean; d boolean;
  i int := 0;
begin
  begin
    -- helper: run one statement as a given role/user, always roll it back, report ok / denied
    create function pg_temp.probe(uid uuid, r text, q text) returns text language plpgsql as $f$
    declare n bigint := 0; outv text;
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', r)::text, true);
      perform set_config('request.jwt.claim.sub', coalesce(uid::text, ''), true);
      execute format('set local role %I', r);
      begin
        execute q;
        get diagnostics n = row_count;
        raise exception using message = '__probe_rollback__';
      exception when others then
        if sqlerrm = '__probe_rollback__' then
          outv := case when n > 0 then 'ok' else 'denied (0 rows)' end;
        else
          outv := 'denied (' || sqlstate || ' ' || left(sqlerrm, 60) || ')';
        end if;
      end;
      reset role;
      return outv;
    end $f$;

    create temp table actors (name text, uid uuid, r text, status text, is_admin boolean, pv boolean, pm boolean, pk boolean, pd boolean) on commit drop;
    insert into actors values
      ('anon',            null,              'anon',          null,       false, false, false, false, false),
      ('pending',         gen_random_uuid(), 'authenticated', 'pending',  false, true,  true,  true,  false),
      ('disabled',        gen_random_uuid(), 'authenticated', 'disabled', false, true,  true,  true,  true),
      ('active_no_perms', gen_random_uuid(), 'authenticated', 'active',   false, false, false, false, false),
      ('view_only',       gen_random_uuid(), 'authenticated', 'active',   false, true,  false, false, false),
      ('view_message',    gen_random_uuid(), 'authenticated', 'active',   false, true,  true,  false, false),
      ('view_mark',       gen_random_uuid(), 'authenticated', 'active',   false, true,  false, true,  false),
      ('view_docs',       gen_random_uuid(), 'authenticated', 'active',   false, true,  false, false, true),
      ('view_msg_mark',   gen_random_uuid(), 'authenticated', 'active',   false, true,  true,  true,  false),
      ('admin',           gen_random_uuid(), 'authenticated', 'active',   true,  true,  false, false, false);

    -- test users (the signup trigger creates their profiles as pending)
    insert into auth.users (id, aud, role, email, raw_user_meta_data)
      select uid, 'authenticated', 'authenticated', 'rlstest_' || name || '@rls.test', jsonb_build_object('username', 'rlstest_' || name, 'full_name', 'RLS ' || name)
      from actors where uid is not null
      union all
      select victim, 'authenticated', 'authenticated', 'rlstest_victim@rls.test', '{"username":"rlstest_victim","full_name":"RLS victim"}'::jsonb;
    update public.profiles p set status = a2.status, role = case when a2.is_admin then 'admin' else 'staff' end,
      perm_view = a2.pv, perm_message = a2.pm, perm_mark = a2.pk, perm_docs = a2.pd
      from actors a2 where p.id = a2.uid;
    update public.profiles set status = 'active' where id = victim;

    -- seed rows
    insert into public.loans (id, data) values ('rlstest-loan', '{"name":"RLS Test","phone":"0501234567","equipment":"x","dueDate":"2026-12-01","status":"active","handled":null}');
    insert into public.templates (id, data) values ('rlstest-tpl', '{"name":"t","text":"hi {name}"}');
    insert into public.activity (id, staff_id, data) values ('rlstest-act', victim, '{"type":"test"}');

    for a in select * from actors loop
      act := coalesce(a.status = 'active', false);
      adm := act and a.is_admin;
      v := adm or (act and a.pv);
      m := adm or (act and a.pk);
      d := adm or (act and a.pd);
      for t in select * from (values
        ('profiles: read own row',            a.uid is not null, 'select 1 from public.profiles where id = auth.uid()'),
        ('profiles: read other users',        adm, 'select 1 from public.profiles where id <> auth.uid()'),
        ('profiles: insert',                  false, format('insert into public.profiles (id, username) values (%L, %L)', victim, 'rlstest_x')),
        ('profiles: make self admin',         adm, 'update public.profiles set role = ''admin'', status = ''active'' where id = auth.uid()'),
        ('profiles: give self docs perm',     adm, 'update public.profiles set perm_docs = true where id = auth.uid()'),
        ('profiles: change other user perms', adm, format('update public.profiles set perm_docs = true where id = %L', victim)),
        ('profiles: delete',                  false, format('delete from public.profiles where id = %L', victim)),
        ('loans: read',                       v, 'select 1 from public.loans where id = ''rlstest-loan'''),
        ('loans: insert',                     d, 'insert into public.loans (id, data) values (''rlstest-new'', ''{"name":"n"}'')'),
        ('loans: change name/phone/date',     d, 'update public.loans set data = data || ''{"name":"Changed","dueDate":"2030-01-01"}'' where id = ''rlstest-loan'''),
        ('loans: mark returned/handled',      m or d, 'update public.loans set data = data || ''{"status":"returned"}'' where id = ''rlstest-loan'''),
        ('loans: change row id',              false, 'update public.loans set id = ''rlstest-renamed'' where id = ''rlstest-loan'''),
        ('loans: write handled.by as other',  adm, format('update public.loans set data = jsonb_set(data, ''{handled}'', jsonb_build_object(''by'', %L::text, ''due'', data->''dueDate'')) where id = ''rlstest-loan''', victim)),
        ('loans: edit notes and tasks',       m or d, 'update public.loans set data = data || ''{"notes":"n","tasks":[{"id":"t1","text":"x","done":false}]}'' where id = ''rlstest-loan'''),
        ('loans: set unknown status',         false, 'update public.loans set data = data || ''{"status":"hacked"}'' where id = ''rlstest-loan'''),
        ('loans: insert with handled.by other', adm, format('insert into public.loans (id, data) values (''rlstest-h'', jsonb_build_object(''name'',''n'',''handled'', jsonb_build_object(''by'', %L::text)))', victim)),
        ('profiles: perm without view',      false, format('update public.profiles set perm_view = false, perm_mark = true where id = %L', victim)),
        ('loans: delete',                     d, 'delete from public.loans where id = ''rlstest-loan'''),
        ('templates: read',                   act, 'select 1 from public.templates where id = ''rlstest-tpl'''),
        ('templates: insert',                 adm, 'insert into public.templates (id, data) values (''rlstest-tpl2'', ''{}'')'),
        ('templates: update',                 adm, 'update public.templates set data = ''{"text":"x"}'' where id = ''rlstest-tpl'''),
        ('templates: delete',                 adm, 'delete from public.templates where id = ''rlstest-tpl'''),
        ('loans: insert with empty name',     false, 'insert into public.loans (id, data) values (''rlstest-bad1'', ''{"name":""}'')'),
        ('loans: insert with bad date',       false, 'insert into public.loans (id, data) values (''rlstest-bad2'', ''{"name":"n","dueDate":"tomorrow"}'')'),
        ('loans: 31 tasks (too many)',        false, 'update public.loans set data = jsonb_set(data, ''{tasks}'', (select jsonb_agg(jsonb_build_object(''id'', ''t'' || g, ''text'', ''x'')) from generate_series(1, 31) g)) where id = ''rlstest-loan'''),
        ('templates: 3000-char text',         false, 'update public.templates set data = jsonb_build_object(''name'', ''t'', ''text'', repeat(''x'', 3000)) where id = ''rlstest-tpl'''),
        ('audit log: read',                   adm, 'select 1 from public.audit_log limit 1'),
        ('audit log: write',                  false, 'insert into public.audit_log (tbl, op) values (''x'', ''x'')'),
        ('audit log: erase',                  false, 'delete from public.audit_log'),
        ('rpc: call signup function',         false, 'select public.handle_new_user()'),
        ('activity: read',                    adm, 'select 1 from public.activity where id = ''rlstest-act'''),
        ('activity: log as self',             act, 'insert into public.activity (id, data) values (''rlstest-a2'', ''{"type":"t"}'')'),
        ('activity: log as someone else',     false, format('insert into public.activity (id, staff_id, data) values (''rlstest-a3'', %L, ''{}'')', victim)),
        ('activity: backdate a log entry',    false, 'insert into public.activity (id, at, data) values (''rlstest-a4'', now() - interval ''30 days'', ''{}'')'),
        ('activity: edit log',                false, 'update public.activity set data = ''{}'' where id = ''rlstest-act'''),
        ('activity: delete log',              false, 'delete from public.activity where id = ''rlstest-act''')
      ) as x(test, want, q) loop
        got := pg_temp.probe(a.uid, a.r, t.q);
        exp := case when t.want then 'ok' else 'deny' end;
        i := i + 1;
        res := res || array[i::text, a.name, t.test, exp, got, ((t.want and got = 'ok') or (not t.want and got <> 'ok'))::text];
      end loop;
    end loop;

    raise exception using message = '__rls_test_rollback__';
  exception when others then
    if sqlerrm <> '__rls_test_rollback__' then raise; end if;
  end;

  for i in 0 .. (array_length(res, 1) / 6) - 1 loop
    insert into rls_results values (res[i*6+1]::int, res[i*6+2], res[i*6+3], res[i*6+4], res[i*6+5], res[i*6+6]::boolean);
  end loop;
end $main$;

select
  (select count(*) from rls_results) as checks,
  (select count(*) from rls_results where pass) as passed,
  (select count(*) from rls_results where not pass) as failed,
  (select string_agg(actor || ': ' || test || ' (expected ' || expected || ', got ' || got || ')', E'\n' order by n) from rls_results where not pass) as failures;
