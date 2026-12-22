-- DoggoCollector — Supabase schema
--
-- Mirrors the app's SwiftData models EXCEPT dog pictures, photo details,
-- posters and Live Photo movies (lean backup, decision #51 — the free plan
-- has to hold ~50k monthly users for a year), which never leave the device (they stay local + in the user's own
-- iCloud/Photos). Medical-record attachments (vet PDFs, photos of documents)
-- DO upload, to the private `medical-records` Storage bucket.
--
-- Every table is owned per-user via `user_id` and locked down with row-level
-- security: a signed-in user can read and write only their own rows. Ids are
-- the app's own UUIDs, so an upload is an idempotent upsert.
--
-- Safe to re-run: every statement is IF NOT EXISTS / OR REPLACE / DROP-then-
-- CREATE for policies.

-- ─── Profiles ──────────────────────────────────────────────────────────────
create table if not exists public.profiles (
    id          uuid primary key references auth.users (id) on delete cascade,
    username    text not null default '',
    created_at  timestamptz not null default now(),
    updated_at  timestamptz not null default now()
);

-- ─── Dogs (CaughtDog, minus imageData / live-photo movies) ────────────────
create table if not exists public.dogs (
    id                          uuid primary key,
    user_id                     uuid not null default auth.uid() references auth.users (id) on delete cascade,
    name                        text not null default '',
    breed_label                 text not null default '',
    traits                      text[] not null default '{}',
    caught_at                   timestamptz not null,
    location_label              text not null default '',
    -- Already coarsened on device to ~3 decimal places (~100m).
    latitude                    double precision not null default 0,
    longitude                   double precision not null default 0,
    serial_number               integer not null default 0,
    is_favorite                 boolean not null default false,
    is_ward                     boolean not null default false,
    pledged_at                  timestamptz,
    ward_status                 text not null default 'active',
    sterilization               text not null default 'unknown',
    dietary_profile             text,
    behavioral_quirks           text,
    sex                         text,
    shelter_pass_issued_at      timestamptz,
    assigned_clinic_name        text,
    assigned_clinic_phone       text,
    assigned_clinic_address     text,
    assigned_clinic_distance_m  double precision,
    assigned_clinic_latitude    double precision,
    assigned_clinic_longitude   double precision,
    classified_breed_raw        text,
    breed_confidence            double precision,
    breed_user_edited           boolean not null default false,
    received_via_handover       boolean not null default false,
    handover_offer_url          text,
    updated_at                  timestamptz not null default now()
);
create index if not exists dogs_user_id_idx on public.dogs (user_id);

-- ─── Care log ─────────────────────────────────────────────────────────────
create table if not exists public.care_entries (
    id           uuid primary key,
    user_id      uuid not null default auth.uid() references auth.users (id) on delete cascade,
    dog_id       uuid not null references public.dogs (id) on delete cascade,
    type         text not null,
    note         text not null default '',
    "timestamp"  timestamptz not null,
    schedule_id  uuid,
    updated_at   timestamptz not null default now()
);
create index if not exists care_entries_dog_id_idx on public.care_entries (dog_id);

-- ─── Medications ──────────────────────────────────────────────────────────
create table if not exists public.medication_schedules (
    id               uuid primary key,
    user_id          uuid not null default auth.uid() references auth.users (id) on delete cascade,
    dog_id           uuid not null references public.dogs (id) on delete cascade,
    drug_name        text not null default '',
    dosage           text not null default '',
    frequency_hours  integer not null default 12,
    start_date       timestamptz not null,
    end_date         timestamptz,
    notes            text,
    updated_at       timestamptz not null default now()
);
create index if not exists medication_schedules_dog_id_idx on public.medication_schedules (dog_id);

-- ─── Medical records + attachments ────────────────────────────────────────
create table if not exists public.medical_records (
    id                    uuid primary key,
    user_id               uuid not null default auth.uid() references auth.users (id) on delete cascade,
    dog_id                uuid not null references public.dogs (id) on delete cascade,
    record_type           text not null default 'Other',
    date                  timestamptz not null,
    notes                 text,
    linked_care_entry_id  uuid,
    updated_at            timestamptz not null default now()
);
create index if not exists medical_records_dog_id_idx on public.medical_records (dog_id);

create table if not exists public.medical_attachments (
    id            uuid primary key,
    user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
    record_id     uuid not null references public.medical_records (id) on delete cascade,
    filename      text not null default 'attachment',
    is_pdf        boolean not null default false,
    sort_index    integer not null default 0,
    -- "<user_id>/<attachment_id>.<ext>" in the medical-records bucket.
    storage_path  text,
    updated_at    timestamptz not null default now()
);
create index if not exists medical_attachments_record_id_idx on public.medical_attachments (record_id);

-- ─── Row-level security: own rows only ────────────────────────────────────
alter table public.profiles             enable row level security;
alter table public.dogs                 enable row level security;
alter table public.care_entries         enable row level security;
alter table public.medication_schedules enable row level security;
alter table public.medical_records      enable row level security;
alter table public.medical_attachments  enable row level security;

drop policy if exists "own profile" on public.profiles;
create policy "own profile" on public.profiles
    for all to authenticated
    using (id = (select auth.uid())) with check (id = (select auth.uid()));

do $$
declare t text;
begin
    foreach t in array array['dogs','care_entries','medication_schedules',
                             'medical_records','medical_attachments']
    loop
        execute format('drop policy if exists "own rows" on public.%I', t);
        execute format(
            'create policy "own rows" on public.%I for all to authenticated
               using (user_id = (select auth.uid()))
               with check (user_id = (select auth.uid()))', t);
    end loop;
end $$;

-- ─── Storage: private bucket for medical attachments ──────────────────────
insert into storage.buckets (id, name, public)
values ('medical-records', 'medical-records', false)
on conflict (id) do nothing;

-- Objects live under "<user_id>/…"; each user touches only their own folder.
drop policy if exists "own medical files" on storage.objects;
create policy "own medical files" on storage.objects
    for all to authenticated
    using (bucket_id = 'medical-records' and (storage.foldername(name))[1] = (select auth.uid())::text)
    with check (bucket_id = 'medical-records' and (storage.foldername(name))[1] = (select auth.uid())::text);

-- ═══════════════════════════════════════════════════════════════════════════
-- v2 (2026-10-02): profile details and real account deletion. Safe to
-- re-run on top of v1. (Its events table and change log were removed again
-- in v3 — see below.)
-- ═══════════════════════════════════════════════════════════════════════════

-- ─── Profile: who the user is, on what, with which settings ──────────────
alter table public.profiles
    add column if not exists email                text,
    add column if not exists auth_provider        text,
    add column if not exists app_version          text,
    add column if not exists app_build            text,
    add column if not exists os_version           text,
    add column if not exists device_model         text,
    add column if not exists locale               text,
    add column if not exists timezone             text,
    add column if not exists last_seen_at         timestamptz,
    -- Coarsened on device (~100m), same rule as dogs.
    add column if not exists last_latitude        double precision,
    add column if not exists last_longitude       double precision,
    add column if not exists location_permission  text,
    add column if not exists notifications        text,
    add column if not exists neighborhood_share   boolean,
    add column if not exists save_to_photos       boolean,
    add column if not exists live_photos          boolean,
    add column if not exists guardian_unlocked    boolean,
    add column if not exists dog_count            integer,
    add column if not exists ward_count           integer,
    add column if not exists photo_count          integer;

-- ─── Account deletion: removes the auth user, cascading to every table ────
-- Storage files are removed by the app first (Storage objects can't be
-- deleted from SQL).
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
declare uid uuid := auth.uid();
begin
    if uid is null then raise exception 'not signed in'; end if;
    delete from auth.users where id = uid;
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

-- ═══════════════════════════════════════════════════════════════════════════
-- v3 (2026-10-02): lean backup for the free plan. Removes what v1/v2 created
-- and the app no longer sends. Safe to re-run.
-- ═══════════════════════════════════════════════════════════════════════════
do $$
declare t text;
begin
    foreach t in array array['profiles','dogs','care_entries','medication_schedules',
                             'medical_records','medical_attachments']
    loop
        execute format('drop trigger if exists log_changes on public.%I', t);
    end loop;
end $$;
drop function if exists public.log_data_change();
drop table if exists public.data_changes;
drop table if exists public.posters;
drop table if exists public.dog_photos;
-- Events moved to Firebase Analytics (decision #52).
drop table if exists public.events;

-- ═══════════════════════════════════════════════════════════════════════════
-- v4 (2026-10-02): clear the backups of accounts unused for 6 months, so the
-- free plan's 500 MB doesn't fill with people who left (decision #53).
-- The ACCOUNT and its profile row stay (a returning user signs straight back
-- in); only the backed-up data goes. The app notices a long gap and
-- re-uploads everything (SupabaseSync.fullResendAfter, 150 days).
-- Medical files in Storage aren't removed here (Storage can't be deleted
-- from SQL) — they only exist for users without iCloud.
-- ═══════════════════════════════════════════════════════════════════════════
create extension if not exists pg_cron with schema pg_catalog;

create or replace function public.purge_inactive_backups() returns integer
language plpgsql security definer set search_path = public as $$
declare cleared integer;
begin
    with stale as (
        select u.id
        from auth.users u
        left join public.profiles p on p.id = u.id
        where greatest(coalesce(p.last_seen_at, '-infinity'),
                       coalesce(u.last_sign_in_at, '-infinity'),
                       u.created_at) < now() - interval '6 months'
    )
    -- Dogs cascade to care entries, medications, records and attachments.
    delete from public.dogs d using stale where d.user_id = stale.id;
    get diagnostics cleared = row_count;
    -- The scheduler's own run log would otherwise grow forever too.
    delete from cron.job_run_details where end_time < now() - interval '14 days';
    return cleared;
end $$;
revoke all on function public.purge_inactive_backups() from public, anon, authenticated;

-- Daily at 03:30 UTC. Re-running replaces the job of the same name.
select cron.schedule('purge-inactive-backups', '30 3 * * *', 'select public.purge_inactive_backups()');

-- ═══════════════════════════════════════════════════════════════════════════
-- v5 (2026-12-22, decision #56): rows are keyed PER ACCOUNT, not globally.
-- Row ids are minted on the device, so two accounts used on one phone (Apple
-- one day, Google the next) hold the same dogs with the same ids. With `id`
-- alone as the key, the second account's upload hit the first account's row
-- and RLS rejected the whole batch. Key = (user_id, id) everywhere, and
-- children reference their parent within the same account.
-- Safe to re-run: skipped once dogs already has the two-column key.
-- ═══════════════════════════════════════════════════════════════════════════
do $$
begin
    if (select array_length(conkey, 1) from pg_constraint
        where conrelid = 'public.dogs'::regclass and contype = 'p') = 1 then
        alter table public.care_entries         drop constraint care_entries_dog_id_fkey;
        alter table public.medication_schedules drop constraint medication_schedules_dog_id_fkey;
        alter table public.medical_records      drop constraint medical_records_dog_id_fkey;
        alter table public.medical_attachments  drop constraint medical_attachments_record_id_fkey;

        alter table public.dogs                 drop constraint dogs_pkey,                 add primary key (user_id, id);
        alter table public.care_entries         drop constraint care_entries_pkey,         add primary key (user_id, id);
        alter table public.medication_schedules drop constraint medication_schedules_pkey, add primary key (user_id, id);
        alter table public.medical_records      drop constraint medical_records_pkey,      add primary key (user_id, id);
        alter table public.medical_attachments  drop constraint medical_attachments_pkey,  add primary key (user_id, id);

        alter table public.care_entries         add constraint care_entries_dog_fkey
            foreign key (user_id, dog_id) references public.dogs (user_id, id) on delete cascade;
        alter table public.medication_schedules add constraint medication_schedules_dog_fkey
            foreign key (user_id, dog_id) references public.dogs (user_id, id) on delete cascade;
        alter table public.medical_records      add constraint medical_records_dog_fkey
            foreign key (user_id, dog_id) references public.dogs (user_id, id) on delete cascade;
        alter table public.medical_attachments  add constraint medical_attachments_record_fkey
            foreign key (user_id, record_id) references public.medical_records (user_id, id) on delete cascade;
    end if;
end $$;

-- Indexes for the new keys (dogs_user_id_idx is covered by the primary key).
drop index if exists public.dogs_user_id_idx;
drop index if exists public.care_entries_dog_id_idx;
drop index if exists public.medication_schedules_dog_id_idx;
drop index if exists public.medical_records_dog_id_idx;
drop index if exists public.medical_attachments_record_id_idx;
create index if not exists care_entries_dog_idx         on public.care_entries (user_id, dog_id);
create index if not exists medication_schedules_dog_idx on public.medication_schedules (user_id, dog_id);
create index if not exists medical_records_dog_idx      on public.medical_records (user_id, dog_id);
create index if not exists medical_attachments_rec_idx  on public.medical_attachments (user_id, record_id);

-- The 6-month cleanup now also counts session refreshes (the app does one
-- whenever it opens with an expired token), so an account in daily use is
-- never "inactive" just because its app version doesn't report last_seen_at.
create or replace function public.purge_inactive_backups() returns integer
language plpgsql security definer set search_path = public as $$
declare cleared integer;
begin
    with stale as (
        select u.id
        from auth.users u
        left join public.profiles p on p.id = u.id
        where greatest(coalesce(p.last_seen_at, '-infinity'),
                       coalesce(u.last_sign_in_at, '-infinity'),
                       coalesce((select max(greatest(s.updated_at, s.refreshed_at at time zone 'utc'))
                                 from auth.sessions s where s.user_id = u.id), '-infinity'),
                       u.created_at) < now() - interval '6 months'
    )
    delete from public.dogs d using stale where d.user_id = stale.id;
    get diagnostics cleared = row_count;
    delete from cron.job_run_details where end_time < now() - interval '14 days';
    return cleared;
end $$;
revoke all on function public.purge_inactive_backups() from public, anon, authenticated;

-- PAUSED until a real phone has synced with the current build. Re-enable:
--   select cron.alter_job((select jobid from cron.job where jobname = 'purge-inactive-backups'), active := true);
select cron.alter_job((select jobid from cron.job where jobname = 'purge-inactive-backups'), active := false);
notify pgrst, 'reload schema';
