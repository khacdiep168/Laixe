-- Schema Backend Cộng Đồng Giao Thông Việt Nam (Supabase + PostGIS)
-- Hướng dẫn: Chạy script này trong SQL Editor của dự án Supabase,
-- sau đó chạy app với:
-- flutter run --dart-define=SUPABASE_URL=https://<id>.supabase.co --dart-define=SUPABASE_ANON_KEY=<key>

create extension if not exists postgis;

create table if not exists public.traffic_reports (
  id text primary key,
  type smallint not null,                 -- 0: camera, 1: speedLimit, 2: trafficJam, 3: accident, 4: flood
  lat double precision not null,
  lon double precision not null,
  geom geography(point, 4326) generated always as (
    st_setsrid(st_makepoint(lon, lat), 4326)::geography
  ) stored,
  speed integer,                          -- giới hạn tốc độ (km/h) nếu type = 1
  note text default '',
  up integer not null default 1,          -- số lượt xác nhận "Vẫn còn"
  down integer not null default 0,        -- số lượt báo "Đã hết"
  at timestamptz not null default now()
);

create index if not exists idx_traffic_reports_geom
  on public.traffic_reports using gist (geom);

alter table public.traffic_reports enable row level security;

-- Cho phép mọi tài xế đọc báo cáo đang còn hiệu lực
create policy "Public read active reports"
  on public.traffic_reports for select
  using (down < 2 or down < up);

-- Cho phép gửi báo cáo mới
create policy "Public insert reports"
  on public.traffic_reports for insert
  with check (true);

-- Hàm RPC xác nhận chéo (tránh ghi đè trực tiếp cột up/down)
create or replace function public.vote_traffic_report(
  report_id text,
  is_confirm boolean
) returns void
language plpgsql
security definer
as $$
begin
  if is_confirm then
    update public.traffic_reports set up = up + 1 where id = report_id;
  else
    update public.traffic_reports set down = down + 1 where id = report_id;
  end if;
end;
$$;
