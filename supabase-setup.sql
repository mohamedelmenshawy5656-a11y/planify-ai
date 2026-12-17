-- ============================================================
-- خططلي — إعداد الترتيب العالمي على Supabase
-- الصق الملف كله في: Supabase ← SQL Editor ← New query ← Run
-- (آمن لو شغلته أكتر من مرة)
-- ============================================================
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.players (
  id          uuid primary key,
  secret_hash text not null,
  name        text not null check (char_length(name) between 2 and 20),
  grp         text check (grp is null or grp ~ '^[A-Z0-9-]{3,16}$'),
  streak      int  not null default 0 check (streak between 0 and 3650),
  best_streak int  not null default 0 check (best_streak between 0 and 3650),
  minutes     int  not null default 0 check (minutes between 0 and 600000),
  min_credit  numeric not null default 30,
  inc_day     date not null default current_date,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists players_streak_idx  on public.players (streak desc, minutes desc);
create index if not exists players_best_idx    on public.players (best_streak desc, minutes desc);
create index if not exists players_minutes_idx on public.players (minutes desc);
create index if not exists players_grp_idx     on public.players (grp);

-- الجدول مقفول تماماً: مفيش قراءة ولا كتابة مباشرة من المتصفح، كل حاجة بتعدي من الدوال تحت
alter table public.players enable row level security;
revoke all on public.players from anon, authenticated;

-- ---------- تسجيل/تحديث الإحصائيات (فيها حماية من الغش) ----------
create or replace function public.rank_sync(
  p_id uuid, p_secret text, p_name text, p_grp text,
  p_streak int, p_best int, p_minutes int)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare
  r public.players%rowtype; h text; nm text; g text;
  inc int; ns int; nb int; credit numeric; want int; claim int;
begin
  if p_id is null or p_secret is null or char_length(p_secret) < 24 then
    raise exception 'bad_request';
  end if;
  h  := encode(digest(p_secret, 'sha256'), 'hex');
  nm := left(btrim(replace(regexp_replace(coalesce(p_name,''), '[[:cntrl:]<>&"`\\]', '', 'g'), '''', '')), 20);
  if char_length(nm) < 2 then raise exception 'bad_name'; end if;
  g := nullif(upper(regexp_replace(coalesce(p_grp,''), '[^A-Za-z0-9-]', '', 'g')), '');
  if g is not null and (char_length(g) < 3 or char_length(g) > 16) then raise exception 'bad_group'; end if;

  select * into r from public.players where id = p_id for update;
  if not found then
    -- أول تسجيل: بنبدأ من حد أقصى 30 يوم استريك و50 ساعة (ممنوع حد يسجّل برقم ضخم)، وبعدها الزيادة بتكون بسرعة الوقت الحقيقي بس
    insert into public.players (id, secret_hash, name, grp, streak, best_streak, minutes)
    values (p_id, h, nm, g,
      least(greatest(coalesce(p_streak,0),0), 30),
      least(greatest(coalesce(p_best,0), coalesce(p_streak,0), 0), 30),
      least(greatest(coalesce(p_minutes,0),0), 3000));
  else
    if r.secret_hash <> h then raise exception 'forbidden'; end if;
    -- الاستريك: مينفعش يزيد أكتر من عدد الأيام اللي عدّت من آخر زيادة
    inc := greatest(0, current_date - r.inc_day);
    ns  := least(greatest(coalesce(p_streak,0),0), r.streak + inc, 3650);
    nb  := least(greatest(r.best_streak, ns, least(greatest(coalesce(p_best,0),0), r.best_streak + inc)), 3650);
    -- دقايق التركيز: مينفعش تزيد أسرع من الوقت الحقيقي (رصيد بيتجمع مع الوقت)
    credit := least(r.min_credit + extract(epoch from (now() - r.updated_at)) / 60.0, 2880);
    want   := greatest(0, least(coalesce(p_minutes,0), 600000) - r.minutes);
    claim  := least(want, floor(credit))::int;
    update public.players set
      name = nm, grp = g, streak = ns, best_streak = nb,
      minutes = r.minutes + claim, min_credit = credit - claim,
      inc_day = case when ns > r.streak then current_date else r.inc_day end,
      updated_at = now()
    where id = p_id;
  end if;
  return json_build_object('ok', true);
end $$;

-- ---------- قايمة الترتيب ----------
create or replace function public.rank_top(
  p_kind text, p_grp text, p_me uuid, p_limit int default 50)
returns table (pos int, name text, streak int, best_streak int, minutes int, me boolean)
language sql stable security definer set search_path = public as $$
  with f as (
    select * from public.players
    where (nullif(upper(p_grp),'') is null or grp = upper(p_grp))
      and (p_kind <> 'streak'  or (streak > 0 and updated_at > now() - interval '2 days'))
      and (p_kind <> 'best'    or best_streak > 0)
      and (p_kind <> 'minutes' or minutes > 0)
  )
  select (rank() over (order by
            case p_kind when 'best' then best_streak when 'minutes' then minutes else streak end desc,
            minutes desc))::int as pos,
         f.name, f.streak, f.best_streak, f.minutes, (f.id = p_me) as me
  from f
  order by pos, f.created_at
  limit least(greatest(coalesce(p_limit,50),1),100)
$$;

-- ---------- ترتيبي أنا ----------
create or replace function public.rank_pos(p_kind text, p_grp text, p_id uuid)
returns table (pos int, total int)
language plpgsql stable security definer set search_path = public as $$
declare mv int; mm int;
begin
  select case p_kind when 'best' then best_streak when 'minutes' then minutes else streak end, minutes
    into mv, mm from public.players where id = p_id;
  if not found then return; end if;
  return query
  select (1 + count(*) filter (where
            (case p_kind when 'best' then best_streak when 'minutes' then minutes else streak end) > mv
            or ((case p_kind when 'best' then best_streak when 'minutes' then minutes else streak end) = mv and minutes > mm)))::int,
         count(*)::int
  from public.players
  where (nullif(upper(p_grp),'') is null or grp = upper(p_grp))
    and (p_kind <> 'streak'  or (streak > 0 and updated_at > now() - interval '2 days'))
    and (p_kind <> 'best'    or best_streak > 0)
    and (p_kind <> 'minutes' or minutes > 0);
end $$;

-- ---------- حذف بياناتي ----------
create or replace function public.rank_delete(p_id uuid, p_secret text)
returns json language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from public.players
   where id = p_id and secret_hash = encode(digest(coalesce(p_secret,''), 'sha256'), 'hex');
  return json_build_object('ok', true);
end $$;

revoke all on function public.rank_sync(uuid,text,text,text,int,int,int) from public;
revoke all on function public.rank_top(text,text,uuid,int)               from public;
revoke all on function public.rank_pos(text,text,uuid)                   from public;
revoke all on function public.rank_delete(uuid,text)                     from public;
grant execute on function public.rank_sync(uuid,text,text,text,int,int,int) to anon, authenticated;
grant execute on function public.rank_top(text,text,uuid,int)               to anon, authenticated;
grant execute on function public.rank_pos(text,text,uuid)                   to anon, authenticated;
grant execute on function public.rank_delete(uuid,text)                     to anon, authenticated;
