-- CURRENT CHANGE ONLY; previous increments are replaced, never appended.

-- BASE_COMMIT: 5ac4f6e64e134c7925e3536964b64dbdbce12170

-- Requires the maintained database at that commit (or this increment already applied).

-- Historical upgrades belong in Git history, not in this execution file.

BEGIN;

DO $baseline$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.proname='points_admin_set_wheel_probabilities_v2'
  AND pg_get_function_identity_arguments(p.oid)='p_config jsonb'
  AND md5(replace(replace(prosrc,E'\r\n',E'\n'),E'\r',E'\n')) IN ('959cf4e5a5f4f6dbcacf05e57422e793','a878961008ab3f62982c031996b29303')) THEN
  RAISE EXCEPTION 'Database baseline differs for points_admin_set_wheel_probabilities_v2; apply/verify preceding changes first';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.proname='points_get_wheel_totals'
  AND pg_get_function_identity_arguments(p.oid)=''
  AND md5(replace(replace(prosrc,E'\r\n',E'\n'),E'\r',E'\n')) IN ('ead65a8d39f77b51d1acb25bc85e9936','3927a5ef76d6a08ced4735934f323a06')) THEN
  RAISE EXCEPTION 'Database baseline differs for points_get_wheel_totals; apply/verify preceding changes first';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.proname='points_redeem_cash'
  AND pg_get_function_identity_arguments(p.oid)=''
  AND md5(replace(replace(prosrc,E'\r\n',E'\n'),E'\r',E'\n')) IN ('440b7fcbe97eff5a2e2e8236d2b5886c','b85634b36b320beeba0df1f717436882')) THEN
  RAISE EXCEPTION 'Database baseline differs for points_redeem_cash; apply/verify preceding changes first';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.proname='points_notifications_get_todos'
  AND pg_get_function_identity_arguments(p.oid)='p_before text'
  AND md5(replace(replace(prosrc,E'\r\n',E'\n'),E'\r',E'\n')) IN ('ae9933470f74e50344ae1ac0f176b04c','946b5fc41fd1811a936ce4b3286235a8')) THEN
  RAISE EXCEPTION 'Database baseline differs for points_notifications_get_todos; apply/verify preceding changes first';
 END IF;
END
$baseline$;

CREATE TABLE IF NOT EXISTS "public"."points_play_state" (
  "id" integer NOT NULL,
  "inventory" jsonb DEFAULT '{}'::jsonb NOT NULL,
  "pending" jsonb,
  "claimed" date,
  "letter" text,
  "sent" date,
  "opened" boolean DEFAULT false NOT NULL,
  CONSTRAINT "points_play_state_pkey" PRIMARY KEY (id)
);

ALTER TABLE "public"."points_play_state" ENABLE ROW LEVEL SECURITY;

ALTER TABLE "public"."points_play_state" OWNER TO "postgres";

REVOKE ALL ON TABLE "public"."points_play_state" FROM PUBLIC, "anon", "authenticated", "postgres", "service_role";

GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, MAINTAIN ON TABLE "public"."points_play_state" TO "postgres";

CREATE TABLE IF NOT EXISTS "public"."points_play_operations" (
  "operation_id" uuid NOT NULL,
  "actor" text NOT NULL,
  "request" jsonb NOT NULL,
  "response" jsonb NOT NULL,
  CONSTRAINT "points_play_operations_pkey" PRIMARY KEY (operation_id)
);

ALTER TABLE "public"."points_play_operations" ENABLE ROW LEVEL SECURITY;

ALTER TABLE "public"."points_play_operations" OWNER TO "postgres";

REVOKE ALL ON TABLE "public"."points_play_operations" FROM PUBLIC, "anon", "authenticated", "postgres", "service_role";

GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, MAINTAIN ON TABLE "public"."points_play_operations" TO "postgres";

CREATE OR REPLACE FUNCTION public.points_get_play()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.points_play_state; cfg public.points_wheel_probability_v2;
  first_day timestamptz:=date_trunc('month',now() AT TIME ZONE 'Asia/Shanghai') AT TIME ZONE 'Asia/Shanghai';
  admin boolean:=coalesce(public.points_is_admin(),false); stats jsonb;
BEGIN
  SELECT * INTO s FROM public.points_play_state WHERE id=1;
  SELECT * INTO cfg FROM public.points_wheel_probability_v2 WHERE id=1;
  IF admin THEN
    SELECT jsonb_build_object('won',coalesce(sum(cash_delta),0),'count',count(*),
      'paid',(SELECT coalesce(sum(amount),0) FROM public.points_withdrawals WHERE status='settled' AND settled_at>=first_day),
      'due',(SELECT coalesce(sum(amount),0) FROM public.points_withdrawals WHERE status='pending'))
      INTO stats FROM public.points_wheel_logs WHERE action='spin_win' AND created_at>=first_day;
  END IF;
  RETURN jsonb_build_object('inventory',coalesce(s.inventory,'{}'::jsonb),'pending',s.pending,
    'available',s.claimed IS DISTINCT FROM public.points_shop_current_week_start(),
    'letter',CASE WHEN admin OR s.opened THEN s.letter END,'opened',s.opened,
    'sent',s.sent=public.points_shop_current_week_start(),'stats',stats,
    'odds',jsonb_build_object('10',cfg.p10,'20',cfg.p20,'30',cfg.p30,'50',cfg.p50,'60',cfg.p60,'80',cfg.p80,'100',cfg.p100));
END
$function$;

ALTER FUNCTION "public"."points_get_play"() OWNER TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_get_play"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_get_play"() TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_get_play"() TO "anon";

GRANT EXECUTE ON FUNCTION "public"."points_get_play"() TO "authenticated";

CREATE OR REPLACE FUNCTION public.points_play(p_action text, p_payload jsonb, p_operation_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  s public.points_play_state; w public.points_wheel_state; receipt public.points_play_operations;
  who text:=coalesce(auth.uid()::text,'guest'); req jsonb:=jsonb_build_array(p_action,p_payload);
  code text:=coalesce(p_payload->>'code','plain'); choices text[]:=ARRAY['heart','duo','stars'];
  item boolean:=code=ANY(choices); n integer; delta integer; result jsonb:='{}';
  r integer; second integer; prize integer; base integer; label text; note text;
  current_week date:=public.points_shop_current_week_start();
BEGIN
  IF p_operation_id IS NULL OR jsonb_typeof(p_payload) IS DISTINCT FROM 'object' OR p_action IS NULL THEN
    RAISE EXCEPTION 'Invalid request' USING errcode='22023';
  END IF;
  IF p_action IN ('adjust','letter') THEN
    IF NOT coalesce(public.points_is_admin(),false) THEN RAISE EXCEPTION 'Admin only' USING errcode='42501'; END IF;
  ELSIF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'Guest only' USING errcode='42501'; END IF;
  INSERT INTO public.points_play_state(id) VALUES(1) ON CONFLICT DO NOTHING;
  SELECT * INTO s FROM public.points_play_state WHERE id=1 FOR UPDATE;
  SELECT * INTO receipt FROM public.points_play_operations WHERE operation_id=p_operation_id;
  IF FOUND THEN
    IF who<>receipt.actor OR receipt.request<>req THEN RAISE EXCEPTION 'Operation conflict' USING errcode='22023'; END IF;
    RETURN receipt.response;
  END IF;
  n:=coalesce((s.inventory->>code)::integer,0);
  IF p_action='letter' THEN
    note:=btrim(coalesce(p_payload->>'text',''));
    IF length(note) NOT BETWEEN 1 AND 160 OR s.sent=current_week THEN RAISE EXCEPTION 'Letter unavailable'; END IF;
    s.letter:=note; s.sent:=current_week; s.opened:=false;
  ELSIF p_action='adjust' AND item THEN
    delta:=(p_payload->>'delta')::integer;
    IF delta IS NULL OR delta NOT IN (-1,1) OR n+delta NOT BETWEEN 0 AND 999 THEN RAISE EXCEPTION 'Invalid count'; END IF;
    s.inventory:=jsonb_set(s.inventory,ARRAY[code],to_jsonb(n+delta));
  ELSIF p_action='gift' THEN
    IF s.claimed=current_week THEN RAISE EXCEPTION 'Already claimed'; END IF;
    code:=choices[1+public.points_secure_roll_10000()%3];
    s.claimed:=current_week;
    s.inventory:=jsonb_set(s.inventory,ARRAY[code],to_jsonb(coalesce((s.inventory->>code)::integer,0)+1));
    result:=jsonb_build_object('gift',code);
  ELSIF p_action='buy' AND code='wheel_ticket' THEN
    PERFORM public.points_redeem_wheel_chance();
    INSERT INTO public.points_shop_purchase_logs(item_code,price,week_start) VALUES(code,10,current_week);
  ELSIF p_action IN ('spin','resolve') THEN
    SELECT * INTO STRICT w FROM public.points_wheel_state WHERE id=1 FOR UPDATE;
    IF p_action='spin' THEN
      IF s.pending IS NOT NULL OR w.spin_chances<1 OR (code<>'plain' AND NOT item) OR (item AND n<1) THEN
        RAISE EXCEPTION 'Spin unavailable'; END IF;
      r:=public.points_secure_roll_10000();
      IF code='duo' THEN
        IF coalesce(p_payload->>'side','') NOT IN ('moon','sun') THEN RAISE EXCEPTION 'Choose envelope'; END IF;
        second:=public.points_secure_roll_10000();
        IF p_payload->>'side'='sun' THEN r:=second; END IF;
      END IF;
      base:=public.points_wheel_prize_for_roll(r); prize:=base;
      IF base IS NULL THEN RAISE EXCEPTION 'Missing probability'; END IF;
      IF item AND (code<>'heart' OR base IN (20,30)) THEN
        s.inventory:=jsonb_set(s.inventory,ARRAY[code],to_jsonb(n-1));
      END IF;
      IF code='heart' AND base IN (20,30) THEN
        s.pending:=jsonb_build_object('id',p_operation_id,'prize',base,'roll',r,'before',w.spin_chances);
      END IF;
      label:=CASE code WHEN 'duo' THEN '命运双签' WHEN 'stars' THEN '星光寻宝' ELSE '幸运转盘' END;
      UPDATE public.points_wheel_state SET spin_chances=spin_chances-1,updated_at=now() WHERE id=1;
    ELSE
      IF s.pending IS NULL OR (p_payload->>'id') IS DISTINCT FROM (s.pending->>'id') OR
         coalesce(p_payload->>'choice','') NOT IN ('keep','risk') THEN RAISE EXCEPTION 'Decision expired'; END IF;
      r:=(s.pending->>'roll')::integer; base:=(s.pending->>'prize')::integer;
      w.spin_chances:=(s.pending->>'before')::integer;
      s.pending:=NULL; prize:=base; label:='心跳时刻 · 收下原奖';
      IF p_payload->>'choice'='risk' THEN
        prize:=CASE WHEN public.points_secure_roll_10000()<5000 THEN 10 ELSE base*2-10 END;
        label:='心跳时刻 · 原奖 ¥'||base;
      ELSE
        s.inventory:=jsonb_set(s.inventory,'{heart}',to_jsonb(coalesce((s.inventory->>'heart')::integer,0)+1));
      END IF;
    END IF;
    result:=jsonb_build_object('prize',prize,'roll',r,'pending',s.pending);
    IF s.pending IS NULL THEN
      UPDATE public.points_wheel_state SET cash_balance=cash_balance+prize,updated_at=now() WHERE id=1;
      INSERT INTO public.points_wheel_logs(action,prize_amount,roll,chance_delta,chance_before,chance_after,cash_delta,cash_before,cash_after,reason)
        VALUES('spin_win',prize,r,-1,w.spin_chances,w.spin_chances-1,prize,w.cash_balance,w.cash_balance+prize,label||' · ¥'||prize);
      IF s.letter IS NOT NULL AND NOT s.opened THEN
        s.opened:=true; result:=result||jsonb_build_object('letter',s.letter);
      END IF;
    END IF;
  ELSE RAISE EXCEPTION 'Invalid action' USING errcode='22023'; END IF;
  UPDATE public.points_play_state SET inventory=s.inventory,pending=s.pending,claimed=s.claimed,letter=s.letter,sent=s.sent,opened=s.opened WHERE id=1;
  INSERT INTO public.points_play_operations VALUES(p_operation_id,who,req,result);
  RETURN result;
END
$function$;

ALTER FUNCTION "public"."points_play"(p_action text, p_payload jsonb, p_operation_id uuid) OWNER TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_play"(p_action text, p_payload jsonb, p_operation_id uuid) FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_play"(p_action text, p_payload jsonb, p_operation_id uuid) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_play"(p_action text, p_payload jsonb, p_operation_id uuid) TO "anon";

GRANT EXECUTE ON FUNCTION "public"."points_play"(p_action text, p_payload jsonb, p_operation_id uuid) TO "authenticated";

REVOKE ALL ON FUNCTION "public"."points_admin_adjust_shop_inventory"(p_item_code text, p_delta integer) FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_admin_adjust_shop_inventory"(p_item_code text, p_delta integer) TO "postgres";

CREATE OR REPLACE FUNCTION public.points_admin_set_wheel_probabilities_v2(p_config jsonb)
 RETURNS TABLE(amount integer, probability_bp integer, probability_percent numeric, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v10 integer;
  v20 integer;
  v30 integer;
  v50 integer;
  v60 integer;
  v80 integer;
  v100 integer;
  v_sum integer;
  v_key_count integer;
  v_before jsonb;
  v_after jsonb;
  v_now timestamptz := clock_timestamp();
begin
  if not coalesce(public.points_is_admin(), false) then
    raise exception 'Admin only' using errcode = '42501';
  end if;

  if p_config is null or jsonb_typeof(p_config) <> 'object' then
    raise exception 'Probability config must be a JSON object'
      using errcode = '22023';
  end if;

  /* 用官方 jsonb_object_keys() 统计对象 key 数，替代旧版错误的对象长度调用。 */
  select count(*)::integer
    into v_key_count
  from pg_catalog.jsonb_object_keys(p_config);

  if v_key_count <> 7
     or not (p_config ? '10')
     or not (p_config ? '20')
     or not (p_config ? '30')
     or not (p_config ? '50')
     or not (p_config ? '60')
     or not (p_config ? '80')
     or not (p_config ? '100') then
    raise exception 'Probability config must contain exactly 10,20,30,50,60,80,100'
      using errcode = '22023';
  end if;

  /* JSON null 不允许进入后面的整数计算。 */
  if (p_config ->> '10')  is null
     or (p_config ->> '20')  is null
     or (p_config ->> '30')  is null
     or (p_config ->> '50')  is null
     or (p_config ->> '60')  is null
     or (p_config ->> '80')  is null
     or (p_config ->> '100') is null then
    raise exception 'Every probability must be a non-null integer basis-point value'
      using errcode = '22023';
  end if;

  begin
    v10  := (p_config ->> '10')::integer;
    v20  := (p_config ->> '20')::integer;
    v30  := (p_config ->> '30')::integer;
    v50  := (p_config ->> '50')::integer;
    v60  := (p_config ->> '60')::integer;
    v80  := (p_config ->> '80')::integer;
    v100 := (p_config ->> '100')::integer;
  exception
    when invalid_text_representation or numeric_value_out_of_range then
      raise exception 'Every probability must be an integer basis-point value'
        using errcode = '22023';
  end;

  if least(v10, v20, v30, v50, v60, v80, v100) < 0
     or greatest(v10, v20, v30, v50, v60, v80, v100) > 10000 then
    raise exception 'Each probability must be between 0 and 10000'
      using errcode = '22023';
  end if;

  v_sum := v10 + v20 + v30 + v50 + v60 + v80 + v100;
  if v_sum <> 10000 then
    raise exception 'Probability sum must equal 10000, got %', v_sum
      using errcode = '22023';
  end if;

  /* 保底 singleton；正常情况下 id=1 已存在。 */
  insert into public.points_wheel_probability_v2 (
    id, p10, p20, p30, p50, p60, p80, p100, updated_at, updated_by
  ) values (
    1, 1500, 3500, 3000, 900, 600, 300, 200, v_now, null
  )
  on conflict (id) do nothing;

  select jsonb_build_object(
           '10', c.p10,
           '20', c.p20,
           '30', c.p30,
           '50', c.p50,
           '60', c.p60,
           '80', c.p80,
           '100', c.p100
         )
    into v_before
  from public.points_wheel_probability_v2 c
  where c.id = 1
  for update;

  if v_before is null then
    raise exception 'Probability singleton not found'
      using errcode = 'P0001';
  end if;

  v_after := jsonb_build_object(
    '10', v10,
    '20', v20,
    '30', v30,
    '50', v50,
    '60', v60,
    '80', v80,
    '100', v100
  );

  update public.points_wheel_probability_v2 c
     set p10 = v10,
         p20 = v20,
         p30 = v30,
         p50 = v50,
         p60 = v60,
         p80 = v80,
         p100 = v100,
         updated_at = v_now,
         updated_by = auth.uid()
   where c.id = 1;

  if v_before is distinct from v_after then
    insert into public.points_wheel_probability_logs_v2 (
      before_config,
      after_config,
      created_at,
      changed_by
    ) values (
      v_before,
      v_after,
      v_now,
      auth.uid()
    );
  end if;

  return query
  select
    x.amount,
    x.probability_bp,
    x.probability_bp::numeric / 100,
    v_now
  from (
    values
      (1, 10,  v10),
      (2, 20,  v20),
      (3, 30,  v30),
      (4, 50,  v50),
      (5, 60,  v60),
      (6, 80,  v80),
      (7, 100, v100)
  ) as x(sort_order, amount, probability_bp)
  order by x.sort_order;
end;
$function$;

CREATE OR REPLACE FUNCTION public.points_get_wheel_totals()
 RETURNS TABLE(total_won bigint, total_settled bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select
    coalesce((
      select sum(greatest(coalesce(l.cash_delta,0),0))::bigint
      from public.points_wheel_logs l
      where l.action='spin_win'
    ),0::bigint),
    coalesce((
      select sum(greatest(coalesce(w.amount,0),0))::bigint
      from public.points_withdrawals w
      where w.status='settled'
    ),0::bigint);
$function$;

CREATE OR REPLACE FUNCTION public.points_redeem_cash()
 RETURNS TABLE(score numeric, spin_chances integer, cash_balance integer, redeemed_cash integer, score_updated_at timestamp with time zone, wheel_updated_at timestamp with time zone, score_log_id bigint, wheel_log_id bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  RAISE EXCEPTION 'Cash redemption retired' USING errcode='42501';
END
$function$;

REVOKE ALL ON FUNCTION "public"."points_redeem_cash"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_redeem_cash"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_activate_challenge_v2"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_activate_challenge_v2"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_activate_lucky100"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_activate_lucky100"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_activate_lucky100_v2"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_activate_lucky100_v2"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_claim_weekly_mystery_box"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_claim_weekly_mystery_box"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_open_free_mystery_box"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_open_free_mystery_box"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_open_mystery_box"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_open_mystery_box"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_prepare_spin_v2"(p_item_code text, p_param integer, p_activate_potion boolean, p_activate_challenge boolean) FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_prepare_spin_v2"(p_item_code text, p_param integer, p_activate_potion boolean, p_activate_challenge boolean) TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_purchase"(p_item_code text) FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_purchase"(p_item_code text) TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_purchase_v2"(p_item_code text) FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_purchase_v2"(p_item_code text) TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_resolve_pending_spin_v2"(p_choice text) FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_resolve_pending_spin_v2"(p_choice text) TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_set_equipped"(p_item_code text) FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_set_equipped"(p_item_code text) TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_set_selection_v2"(p_item_code text, p_param integer) FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_set_selection_v2"(p_item_code text, p_param integer) TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_spin_wheel"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_spin_wheel"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_shop_spin_wheel_v2"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_shop_spin_wheel_v2"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."points_spin_wheel"() FROM PUBLIC, "anon", "authenticated", "postgres";

GRANT EXECUTE ON FUNCTION "public"."points_spin_wheel"() TO "postgres";

CREATE OR REPLACE FUNCTION public.points_notifications_get_todos(p_before text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE actor text:=points_notice.actor(); administrator boolean:=actor LIKE 'admin:%';
 cursor_data jsonb:=p_before::jsonb; entries jsonb; total bigint; BEGIN
 WITH todos AS (
  SELECT 'withdrawal:'||w.id AS key,w.id::text AS target,'withdrawals'::text AS route,'提现'::text AS category,
   '提现 ¥'||w.amount AS title,'待兑现'::text AS status,'确认实际兑现后完成申请'::text AS body,w.requested_at AS at
  FROM public.points_withdrawals w WHERE administrator AND w.status='pending' AND w.hidden_at IS NULL
 ), page AS (
  SELECT * FROM todos WHERE p_before IS NULL OR (at,key)<((cursor_data->>'at')::timestamptz,cursor_data->>'id')
  ORDER BY at DESC,key DESC LIMIT 31
 )
 SELECT (SELECT count(*) FROM todos),coalesce(jsonb_agg(jsonb_build_object('id',key,'target',target,'route',route,'category',category,'title',title,'status',status,'body',body,'at',at) ORDER BY at DESC,key DESC),'[]') INTO total,entries FROM page;
 RETURN jsonb_build_object('admin',administrator,'total',total,'items',
  (SELECT coalesce(jsonb_agg(x ORDER BY n),'[]') FROM jsonb_array_elements(entries) WITH ORDINALITY e(x,n) WHERE n<=30),
  'more',jsonb_array_length(entries)>30,'cursor',CASE WHEN jsonb_array_length(entries)>30 THEN jsonb_build_object('at',entries->29->>'at','id',entries->29->>'id')::text END);
END $function$;

INSERT INTO public.points_wheel_probability_v2(id,p10,p20,p30,p50,p60,p80,p100)
VALUES(1,1500,3500,3000,900,600,300,200) ON CONFLICT(id) DO NOTHING;

DO $wheel$
DECLARE previous jsonb; recommended jsonb:='{"10":1500,"20":3500,"30":3000,"50":900,"60":600,"80":300,"100":200}';
BEGIN
  SELECT jsonb_build_object('10',p10,'20',p20,'30',p30,'50',p50,'60',p60,'80',p80,'100',p100)
    INTO previous FROM public.points_wheel_probability_v2 WHERE id=1 FOR UPDATE;
  -- The same release initializes play_state once. Preserve later administrator edits on replay.
  IF previous IS NOT NULL AND previous<>recommended AND NOT EXISTS (
    SELECT 1 FROM public.points_play_state WHERE id=1
  ) THEN
    UPDATE public.points_wheel_probability_v2 SET p10=1500,p20=3500,p30=3000,p50=900,p60=600,p80=300,p100=200,
      updated_by=NULL,updated_at=now() WHERE id=1;
    INSERT INTO public.points_wheel_probability_logs_v2(before_config,after_config) VALUES(previous,recommended);
  END IF;
END $wheel$;

DO $retire$
DECLARE prior public.points_shop_pending_spin; w public.points_wheel_state;
BEGIN
  SELECT * INTO w FROM public.points_wheel_state WHERE id=1 FOR UPDATE;
  SELECT * INTO prior FROM public.points_shop_pending_spin WHERE id=1 FOR UPDATE;
  IF FOUND THEN
    IF w.id IS NULL THEN RAISE EXCEPTION 'Missing wheel state'; END IF;
    UPDATE public.points_wheel_state SET cash_balance=cash_balance+prior.initial_prize,updated_at=now() WHERE id=1;
    INSERT INTO public.points_wheel_logs(action,prize_amount,roll,chance_delta,chance_before,chance_after,cash_delta,cash_before,cash_after,reason)
    VALUES('spin_win',prior.initial_prize,prior.initial_roll,-1,prior.chance_before,prior.chance_before-1,prior.initial_prize,w.cash_balance,w.cash_balance+prior.initial_prize,'旧版待决定抽奖 · 原奖到账');
    DELETE FROM public.points_shop_pending_spin WHERE id=1;
  END IF;
  UPDATE public.points_shop_inventory SET quantity=0 WHERE quantity>0;
  UPDATE public.points_shop_state SET equipped_one_shot=NULL,equipped_param=NULL,lucky100_remaining=0,
    challenge_active=false,challenge_spins_done=0,challenge_hits=0 WHERE id=1;
  INSERT INTO public.points_play_state(id,claimed)
  VALUES(1,(SELECT max(week_start) FROM public.points_shop_weekly_feature WHERE discount_claimed_at IS NOT NULL))
  ON CONFLICT DO NOTHING;
END $retire$;

NOTIFY pgrst,'reload schema';

COMMIT;
