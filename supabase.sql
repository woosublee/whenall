-- WhenAll: Supabase SQL Editor에 통째로 붙여 넣고 Run

create table if not exists public.meetings (
  id          text primary key check (id ~ '^[a-z0-9]{8,16}$'),
  title       text not null check (char_length(title) between 1 and 60),
  start_date  date not null,
  days        smallint[] not null,
  start_min   smallint not null check (start_min between 0 and 1440),
  end_min     smallint not null check (end_min between 0 and 1440),
  step        smallint not null check (step in (30, 60, 1440)),   -- 1440 = 날짜 단위(하루 한 칸)
  organizer   text,
  created_at  timestamptz not null default now(),
  check (end_min > start_min),
  constraint meetings_days_check check (array_length(days, 1) between 1 and (case when step = 1440 then 60 else 31 end))   -- 날짜 단위는 60일, 시간 단위는 31일
);

create table if not exists public.responses (
  meeting_id  text not null references public.meetings(id) on delete cascade,
  name        text not null check (char_length(name) between 1 and 20),
  bits        text not null check (char_length(bits) <= 2000),
  token       text not null,               -- 본인 브라우저만 고칠 수 있게 하는 값, 외부에서 읽을 수 없음
  updated_at  timestamptz not null default now(),
  primary key (meeting_id, name)
);

-- 이미 만든 표에도 날짜 단위를 허용
alter table public.meetings drop constraint if exists meetings_step_check;
alter table public.meetings add constraint meetings_step_check check (step in (30, 60, 1440));

-- 날짜 단위는 후보 날짜 60일까지
alter table public.meetings drop constraint if exists meetings_days_check;
alter table public.meetings add constraint meetings_days_check check (array_length(days, 1) between 1 and (case when step = 1440 then 60 else 31 end));

alter table public.meetings  enable row level security;
alter table public.responses enable row level security;

drop policy if exists "read meetings"   on public.meetings;
drop policy if exists "create meetings" on public.meetings;
drop policy if exists "read responses"  on public.responses;
create policy "read meetings"   on public.meetings  for select to anon using (true);
create policy "create meetings" on public.meetings  for insert to anon with check (organizer is null);
create policy "read responses"  on public.responses for select to anon using (true);

revoke all on public.meetings  from anon, authenticated;
revoke all on public.responses from anon, authenticated;
grant select, insert on public.meetings to anon;
grant select (meeting_id, name, bits, updated_at) on public.responses to anon;   -- token 열은 읽기 불가

-- 응답 저장: 같은 이름은 처음 저장한 브라우저(token)만 고칠 수 있음
create or replace function public.save_response(p_meeting text, p_name text, p_bits text, p_token text)
returns text language plpgsql security definer set search_path = public as $$
declare cur text;
begin
  if char_length(p_token) < 16 then raise exception 'bad token'; end if;
  select token into cur from responses where meeting_id = p_meeting and name = p_name;
  if cur is not null and cur <> p_token then return 'name_taken'; end if;
  insert into responses (meeting_id, name, bits, token, updated_at)
  values (p_meeting, p_name, p_bits, p_token, now())
  on conflict (meeting_id, name) do update set bits = excluded.bits, updated_at = now();
  update meetings set organizer = p_name where id = p_meeting and organizer is null;
  return 'ok';
end $$;

-- 내 응답 지우기
create or replace function public.delete_response(p_meeting text, p_name text, p_token text)
returns text language plpgsql security definer set search_path = public as $$
begin
  delete from responses where meeting_id = p_meeting and name = p_name and token = p_token;
  return case when found then 'ok' else 'not_found' end;
end $$;

revoke all on function public.save_response(text, text, text, text) from public;
revoke all on function public.delete_response(text, text, text) from public;
grant execute on function public.save_response(text, text, text, text) to anon;
grant execute on function public.delete_response(text, text, text) to anon;
