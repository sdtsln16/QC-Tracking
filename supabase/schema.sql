-- =====================================================================
-- QC-Tracking SaaS · Supabase kurulum şeması (SQL Editor'de tek seferde çalıştırın)
-- Çoklu şirket (multi-tenant) · Row Level Security · Abonelik kontrolü
-- =====================================================================
create extension if not exists pgcrypto;
set check_function_bodies = off;

-- ---------- 1) ŞİRKETLER ve PROFİLLER ----------
create table if not exists public.companies (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  expires_at timestamptz,                         -- abonelik bitişi (null = süresiz)
  max_users int not null default 5 check (max_users > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  company_id uuid references public.companies(id) on delete cascade,
  email text,
  full_name text not null default '',
  role text not null default 'Kullanıcı',         -- super_admin | company_admin | görev unvanı
  perms jsonb not null default '{}'::jsonb,       -- {"welds":"Yazma","mats":"Okuma","wps":"Yok",...}
  created_at timestamptz not null default now(),
  constraint profiles_company_chk check (role = 'super_admin' or company_id is not null)
);
create index if not exists profiles_company_idx on public.profiles(company_id);

-- ---------- 2) YARDIMCI FONKSİYONLAR (RLS tarafından kullanılır) ----------
create or replace function public.my_company_id() returns uuid
language sql stable security definer set search_path = public as
$$ select company_id from public.profiles where id = auth.uid() $$;

create or replace function public.is_super_admin() returns boolean
language sql stable security definer set search_path = public as
$$ select coalesce((select role = 'super_admin' from public.profiles where id = auth.uid()), false) $$;

create or replace function public.is_company_admin() returns boolean
language sql stable security definer set search_path = public as
$$ select coalesce((select role = 'company_admin' from public.profiles where id = auth.uid()), false) $$;

-- Şirket aboneliği geçerli mi? (aktif ve süresi dolmamış)
create or replace function public.company_active(cid uuid) returns boolean
language sql stable security definer set search_path = public as
$$ select exists (select 1 from public.companies c
                  where c.id = cid and c.is_active and (c.expires_at is null or c.expires_at > now())) $$;

-- Kullanıcının modül yetkisi: company_admin = Yazma, süper admin = Yok (şirket verisine erişemez)
create or replace function public.perm(m text) returns text
language sql stable security definer set search_path = public as
$$ select case when p.role = 'company_admin' then 'Yazma'
               when p.role = 'super_admin'   then 'Yok'
               else coalesce(p.perms ->> m, 'Okuma') end
   from public.profiles p where p.id = auth.uid() $$;

revoke all on function public.my_company_id(), public.is_super_admin(), public.is_company_admin(),
  public.company_active(uuid), public.perm(text) from public, anon;
grant execute on function public.my_company_id(), public.is_super_admin(), public.is_company_admin(),
  public.company_active(uuid), public.perm(text) to authenticated;

-- ---------- 3) TETİKLEYİCİ FONKSİYONLAR ----------
create or replace function public.touch_updated() returns trigger language plpgsql as
$$ begin new.updated := now(); return new; end $$;

create or replace function public.forbid_company_change() returns trigger language plpgsql as
$$ begin
  if new.company_id is distinct from old.company_id then
    raise exception 'company_id değiştirilemez';
  end if;
  return new;
end $$;

-- Maksimum kullanıcı limiti (veritabanı seviyesinde)
create or replace function public.enforce_max_users() returns trigger
language plpgsql security definer set search_path = public as
$$ begin
  if new.role <> 'super_admin' and
     (select count(*) from public.profiles where company_id = new.company_id) >=
     (select max_users from public.companies where id = new.company_id) then
    raise exception 'Kullanıcı limiti doldu';
  end if;
  return new;
end $$;
drop trigger if exists profiles_max_users on public.profiles;
create trigger profiles_max_users before insert on public.profiles
  for each row execute function public.enforce_max_users();

-- ---------- 4) VERİ TABLOLARI (hepsinde company_id zorunlu) ----------
create table if not exists public.welds (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company_id() references public.companies(id) on delete cascade,
  line text not null default '', iso text not null default '', fluid text not null default '',
  spool text not null default '', joint text not null default '', wtype text not null default '',
  od text not null default '', sch text not null default '', thk text not null default '',
  stok1 text not null default '', heat1 text not null default '', item1 text not null default '',
  stok2 text not null default '', heat2 text not null default '', item2 text not null default '',
  wps text not null default '', welder text not null default '',
  fit date, wd date,
  vt text not null default '', ndt_req text not null default '', ndt text not null default '',
  "by" text not null default '', updated timestamptz not null default now(), created_at timestamptz not null default now()
);
create table if not exists public.mats (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company_id() references public.companies(id) on delete cascade,
  stock text not null default '', heat text not null default '', item text not null default '',
  od text not null default '', sch text not null default '', thk text not null default '',
  grade text not null default '', std text not null default '', mtc text not null default '',
  qty text not null default '', unit text not null default '', recv date,
  "by" text not null default '', updated timestamptz not null default now(), created_at timestamptz not null default now()
);
create table if not exists public.welders (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company_id() references public.companies(id) on delete cascade,
  wid text not null default '', name text not null default '', cert text not null default '',
  proc text not null default '', exp date,
  "by" text not null default '', updated timestamptz not null default now(), created_at timestamptz not null default now()
);
create table if not exists public.wps (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company_id() references public.companies(id) on delete cascade,
  no text not null default '', std text not null default '', pqr text not null default '',
  proc text not null default '', pm text not null default '', st text not null default 'Onaylı',
  "by" text not null default '', updated timestamptz not null default now(), created_at timestamptz not null default now()
);
create table if not exists public.iso (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company_id() references public.companies(id) on delete cascade,
  iso text not null default '', rev text not null default '', line text not null default '',
  fluid text not null default '', cls text not null default '', note text not null default '',
  "by" text not null default '', updated timestamptz not null default now(), created_at timestamptz not null default now()
);
create table if not exists public.fluids (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company_id() references public.companies(id) on delete cascade,
  code text not null default '', name text not null default '', phase text not null default '',
  pr text not null default '', tp text not null default '', cat text not null default '',
  "by" text not null default '', updated timestamptz not null default now(), created_at timestamptz not null default now()
);
create table if not exists public.flg (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company_id() references public.companies(id) on delete cascade,
  no text not null default '', iso text not null default '', line text not null default '',
  type text not null default '', size text not null default '', rating text not null default '',
  face text not null default '', grade text not null default '', heat text not null default '',
  gasket text not null default '', bolt text not null default '', torque numeric,
  st text not null default 'Bekliyor', date date,
  "by" text not null default '', updated timestamptz not null default now(), created_at timestamptz not null default now()
);
create table if not exists public.ofl (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company_id() references public.companies(id) on delete cascade,
  tag text not null default '', line text not null default '', iso text not null default '',
  size text not null default '', rating text not null default '', face text not null default '',
  tap text not null default '', bore text not null default '', plate text not null default '',
  cert text not null default '', st text not null default 'Sipariş', date date,
  "by" text not null default '', updated timestamptz not null default now(), created_at timestamptz not null default now()
);
create table if not exists public.ll (                -- Line Listesi
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company_id() references public.companies(id) on delete cascade,
  line text not null default '', fluid text not null default '', pid text not null default '',
  pt_from text not null default '', pt_to text not null default '', size text not null default '',
  cls text not null default '', mat text not null default '', ins text not null default '',
  dp text not null default '', dt text not null default '', tp text not null default '',
  tm text not null default '', pwht text not null default '',
  rt numeric, ut numeric, pt numeric, mt numeric,
  "by" text not null default '', updated timestamptz not null default now(), created_at timestamptz not null default now()
);
create table if not exists public.ndt (               -- NDT Takip
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null default public.my_company_id() references public.companies(id) on delete cascade,
  rep text not null default '', line text not null default '', spool text not null default '',
  joint text not null default '', method text not null default 'RT', date date,
  res text not null default 'Bekliyor', op text not null default '', note text not null default '',
  "by" text not null default '', updated timestamptz not null default now(), created_at timestamptz not null default now()
);

-- ---------- 5) INDEXLER (şirket içi benzersizlik + sık sorgular) ----------
create unique index if not exists welds_uq    on public.welds   (company_id, line, spool, joint) where joint <> '';
create unique index if not exists mats_uq     on public.mats    (company_id, stock)   where stock <> '';
create unique index if not exists welders_uq  on public.welders (company_id, wid)     where wid <> '';
create unique index if not exists wps_uq      on public.wps     (company_id, no)      where no <> '';
create unique index if not exists iso_uq      on public.iso     (company_id, iso)     where iso <> '';
create unique index if not exists fluids_uq   on public.fluids  (company_id, code)    where code <> '';
create unique index if not exists flg_uq      on public.flg     (company_id, no)      where no <> '';
create unique index if not exists ofl_uq      on public.ofl     (company_id, tag)     where tag <> '';
create unique index if not exists ll_uq       on public.ll      (company_id, line)    where line <> '';
create unique index if not exists ndt_uq      on public.ndt     (company_id, rep)     where rep <> '';
create index if not exists welds_line_idx on public.welds (company_id, line);
create index if not exists welds_stok_idx on public.welds (company_id, stok1);
create index if not exists ndt_line_idx   on public.ndt   (company_id, line);

-- ---------- 6) ROW LEVEL SECURITY ----------
-- Şirket verisi: yalnızca kendi company_id'si; yazma = modül yetkisi 'Yazma' + abonelik geçerli
do $$
declare t text;
begin
  foreach t in array array['welds','mats','welders','wps','iso','fluids','flg','ofl','ll','ndt'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create index if not exists %I on public.%I (company_id)', t || '_company_idx', t);
    execute format('drop trigger if exists %I on public.%I', t || '_touch', t);
    execute format('create trigger %I before update on public.%I for each row execute function public.touch_updated()', t || '_touch', t);
    execute format('drop trigger if exists %I on public.%I', t || '_fcc', t);
    execute format('create trigger %I before update on public.%I for each row execute function public.forbid_company_change()', t || '_fcc', t);

    execute format('drop policy if exists %I on public.%I', t || '_sel', t);
    execute format($f$create policy %I on public.%I for select to authenticated
      using (company_id = public.my_company_id() and public.perm(%L) <> 'Yok')$f$, t || '_sel', t, t);

    execute format('drop policy if exists %I on public.%I', t || '_ins', t);
    execute format($f$create policy %I on public.%I for insert to authenticated
      with check (company_id = public.my_company_id() and public.company_active(company_id) and public.perm(%L) = 'Yazma')$f$, t || '_ins', t, t);

    execute format('drop policy if exists %I on public.%I', t || '_upd', t);
    execute format($f$create policy %I on public.%I for update to authenticated
      using (company_id = public.my_company_id() and public.company_active(company_id) and public.perm(%L) = 'Yazma')
      with check (company_id = public.my_company_id() and public.company_active(company_id) and public.perm(%L) = 'Yazma')$f$, t || '_upd', t, t, t);

    execute format('drop policy if exists %I on public.%I', t || '_del', t);
    execute format($f$create policy %I on public.%I for delete to authenticated
      using (company_id = public.my_company_id() and public.company_active(company_id) and public.perm(%L) = 'Yazma')$f$, t || '_del', t, t);
  end loop;
end $$;

-- Şirketler: süper admin hepsini yönetir; diğerleri yalnızca kendi şirketini görür
alter table public.companies enable row level security;
drop policy if exists companies_sel on public.companies;
create policy companies_sel on public.companies for select to authenticated
  using (public.is_super_admin() or id = public.my_company_id());
drop policy if exists companies_all on public.companies;
create policy companies_all on public.companies for all to authenticated
  using (public.is_super_admin()) with check (public.is_super_admin());

-- Profiller: kendi profili / şirket admini kendi şirketinin kullanıcıları / süper admin hepsi.
-- Ekleme, güncelleme, silme istemciden KAPALI: yalnızca Edge Function (service role) yapar.
alter table public.profiles enable row level security;
drop policy if exists profiles_sel on public.profiles;
create policy profiles_sel on public.profiles for select to authenticated
  using (id = auth.uid()
         or public.is_super_admin()
         or (public.is_company_admin() and company_id = public.my_company_id()));

-- anon rolünün hiçbir tabloya erişimi olmasın
revoke all on all tables in schema public from anon;

-- ---------- 7) REALTIME ----------
do $$
declare t text;
begin
  foreach t in array array['welds','mats','welders','wps','iso','fluids','flg','ofl','ll','ndt','profiles','companies'] loop
    begin
      execute format('alter publication supabase_realtime add table public.%I', t);
    exception when others then null;   -- zaten ekliyse geç
    end;
  end loop;
end $$;

-- ---------- 8) SÜPER ADMİN (SİSTEM SAHİBİ) ----------
-- ADIM 1: Dashboard > Authentication > Users > "Add user" ile kendi e-posta + şifrenizle kullanıcı oluşturun.
-- ADIM 2: Aşağıdaki e-postayı kendi e-postanızla değiştirip bu bloğu çalıştırın.
insert into public.profiles (id, email, full_name, role)
select id, email, 'Sistem Sahibi', 'super_admin' from auth.users
where email = 'SENIN-EPOSTAN@ornek.com'
on conflict (id) do update set role = 'super_admin', company_id = null;

-- ÖNERİ: Authentication > Providers > Email bölümünde "Allow new users to sign up" seçeneğini KAPATIN.
-- Kullanıcıları yalnızca admin-users Edge Function oluşturur.
