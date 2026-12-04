-- Jalankan di Supabase SQL Editor untuk mengaktifkan modul Absensi.
-- Catatan: tabel ini mengunci akses data per user/admin. Validasi lokasi dan foto
-- pada HTML tetap merupakan pemeriksaan sisi browser; untuk anti-spoofing yang kuat,
-- validasi final perlu dipindahkan ke server/Edge Function.

create or replace function public.is_attendance_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.app_users au
    where au.user_id = auth.uid()
      and au.role = 'admin'
      and coalesce(au.active, true) = true
  );
$$;

create table if not exists public.attendance_settings (
  id smallint primary key check (id = 1),
  latitude double precision not null,
  longitude double precision not null,
  radius_m integer not null default 50 check (radius_m between 10 and 500),
  address text,
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);

create table if not exists public.attendance_records (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  user_name text not null,
  work_date date not null,
  check_in_at timestamptz,
  check_out_at timestamptz,
  photo_in_path text,
  photo_out_path text,
  latitude_in double precision,
  longitude_in double precision,
  accuracy_in double precision,
  distance_in_m integer,
  latitude_out double precision,
  longitude_out double precision,
  accuracy_out double precision,
  distance_out_m integer,
  created_at timestamptz not null default now(),
  unique (user_id, work_date),
  constraint attendance_checkout_after_checkin
    check (check_out_at is null or check_in_at is not null)
);

alter table public.attendance_settings enable row level security;
alter table public.attendance_records enable row level security;

drop policy if exists "attendance settings readable by authenticated" on public.attendance_settings;
create policy "attendance settings readable by authenticated"
on public.attendance_settings for select to authenticated
using (true);

drop policy if exists "attendance settings manageable by admin" on public.attendance_settings;
create policy "attendance settings manageable by admin"
on public.attendance_settings for all to authenticated
using (public.is_attendance_admin())
with check (public.is_attendance_admin());

drop policy if exists "attendance records readable by owner or admin" on public.attendance_records;
create policy "attendance records readable by owner or admin"
on public.attendance_records for select to authenticated
using (user_id = auth.uid() or public.is_attendance_admin());

drop policy if exists "attendance records insert by owner" on public.attendance_records;
create policy "attendance records insert by owner"
on public.attendance_records for insert to authenticated
with check (user_id = auth.uid());

drop policy if exists "attendance records update by owner or admin" on public.attendance_records;
create policy "attendance records update by owner or admin"
on public.attendance_records for update to authenticated
using (user_id = auth.uid() or public.is_attendance_admin())
with check (user_id = auth.uid() or public.is_attendance_admin());

-- Bucket foto absensi bersifat PRIVATE.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('attendance-photos', 'attendance-photos', false, 5242880, array['image/jpeg'])
on conflict (id) do update set
  public = false,
  file_size_limit = 5242880,
  allowed_mime_types = array['image/jpeg'];

drop policy if exists "attendance photo upload own folder" on storage.objects;
create policy "attendance photo upload own folder"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'attendance-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists "attendance photo read own or admin" on storage.objects;
create policy "attendance photo read own or admin"
on storage.objects for select to authenticated
using (
  bucket_id = 'attendance-photos'
  and (
    (storage.foldername(name))[1] = auth.uid()::text
    or public.is_attendance_admin()
  )
);

drop policy if exists "attendance photo delete own or admin" on storage.objects;
create policy "attendance photo delete own or admin"
on storage.objects for delete to authenticated
using (
  bucket_id = 'attendance-photos'
  and (
    (storage.foldername(name))[1] = auth.uid()::text
    or public.is_attendance_admin()
  )
);
