-- DoggoCollector — Supabase schema
--
-- Mirrors the app's SwiftData models EXCEPT dog pictures, photo details,
-- posters and Live Photo movies (lean backup, decision #51 — the free plan
-- has to hold ~50k monthly users for a year), which stay local + in the user's
-- own iCloud/Photos. The one exception is people who chose to share dog photos
-- for training (v6, at the end). Medical-record attachments (vet PDFs, photos
-- of documents) DO upload, to the private `medical-records` Storage bucket.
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

-- ═══════════════════════════════════════════════════════════════════════════
-- v6 (2026-12-27): dog photos and descriptions people CHOSE to share, to train
-- our own model later. Nothing lands here without a yes, and the database
-- enforces that itself: no yes on file (from any of the person's devices), no
-- upload. Turning it off, or deleting the account, deletes all of it. The app
-- never sends names, phone numbers or places. Safe to re-run.
--
-- Storage is capped at 600 MB of the free plan's 1 GB, which medical files
-- share. When it's full the app quietly stops sending.
-- ═══════════════════════════════════════════════════════════════════════════

-- The person's answer, stamped by the server. Written only through
-- set_training_consent.
create table if not exists public.training_consent (
    user_id          uuid primary key references auth.users (id) on delete cascade,
    enabled          boolean not null,
    -- Which version of the question they saw (TrainingShare.wordingVersion).
    wording_version  integer not null,
    decided_at       timestamptz not null default now()
);
alter table public.training_consent enable row level security;

-- One row per dog: its shared photos, the owner's words, the phone's guess.
create table if not exists public.training_dogs (
    user_id            uuid not null default auth.uid() references auth.users (id) on delete cascade,
    dog_id             uuid not null,
    -- [{"id", "path", "width", "height", "guess"}], at most 4.
    photos             jsonb not null default '[]',
    -- What the owner typed or corrected; null when they never did.
    owner_description  text check (char_length(owner_description) <= 500),
    -- '' when they removed a collar the phone had claimed.
    owner_collar       text check (char_length(owner_collar) <= 100),
    owner_breed        text check (char_length(owner_breed) <= 100),
    -- What the phone came up with by itself, kept apart from the above.
    guess              jsonb,
    updated_at         timestamptz not null default now(),
    primary key (user_id, dog_id),
    check (jsonb_typeof(photos) = 'array' and jsonb_array_length(photos) <= 4)
);
alter table public.training_dogs enable row level security;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('training-photos', 'training-photos', false, 500000, array['image/jpeg'])
on conflict (id) do update
    set public = excluded.public, file_size_limit = excluded.file_size_limit,
        allowed_mime_types = excluded.allowed_mime_types;

-- 'unset' (never answered), 'off', 'full' (yes, but no space left) or 'open'.
create or replace function public.training_share_state() returns text
language sql stable security definer set search_path = '' as $$
    select case
        when c.enabled is null then 'unset'
        when not c.enabled then 'off'
        when (select coalesce(sum((o.metadata ->> 'size')::bigint), 0)
              from storage.objects o where o.bucket_id = 'training-photos') >= 600000000 then 'full'
        else 'open'
    end
    from (select (select t.enabled from public.training_consent t where t.user_id = auth.uid()) as enabled) c
$$;
revoke all on function public.training_share_state() from public, anon;
grant execute on function public.training_share_state() to authenticated;

create or replace function public.set_training_consent(is_on boolean, wording integer) returns void
language plpgsql security definer set search_path = '' as $$
begin
    if auth.uid() is null then raise exception 'not signed in'; end if;
    insert into public.training_consent (user_id, enabled, wording_version)
    values (auth.uid(), is_on, wording)
    on conflict (user_id) do update
        set enabled = excluded.enabled, wording_version = excluded.wording_version, decided_at = now();
end $$;
revoke all on function public.set_training_consent(boolean, integer) from public, anon;
grant execute on function public.set_training_consent(boolean, integer) to authenticated;

-- Seeing and deleting your own is always allowed; adding needs a yes.
drop policy if exists "see own training dogs" on public.training_dogs;
create policy "see own training dogs" on public.training_dogs
    for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists "delete own training dogs" on public.training_dogs;
create policy "delete own training dogs" on public.training_dogs
    for delete to authenticated using (user_id = (select auth.uid()));
drop policy if exists "add own training dogs" on public.training_dogs;
create policy "add own training dogs" on public.training_dogs
    for insert to authenticated
    with check (user_id = (select auth.uid()) and (select public.training_share_state()) in ('open', 'full'));
drop policy if exists "change own training dogs" on public.training_dogs;
create policy "change own training dogs" on public.training_dogs
    for update to authenticated using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()) and (select public.training_share_state()) in ('open', 'full'));

-- Files live under "<user_id>/<photo_id>.jpg".
drop policy if exists "see own training photos" on storage.objects;
create policy "see own training photos" on storage.objects
    for select to authenticated
    using (bucket_id = 'training-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "delete own training photos" on storage.objects;
create policy "delete own training photos" on storage.objects
    for delete to authenticated
    using (bucket_id = 'training-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists "add own training photos" on storage.objects;
create policy "add own training photos" on storage.objects
    for insert to authenticated
    with check (bucket_id = 'training-photos' and (storage.foldername(name))[1] = (select auth.uid())::text
                and (select public.training_share_state()) = 'open');
drop policy if exists "replace own training photos" on storage.objects;
create policy "replace own training photos" on storage.objects
    for update to authenticated
    using (bucket_id = 'training-photos' and (storage.foldername(name))[1] = (select auth.uid())::text)
    with check (bucket_id = 'training-photos' and (storage.foldername(name))[1] = (select auth.uid())::text
                and (select public.training_share_state()) = 'open');

-- Account deletion now refuses to run while shared photos are still in
-- Storage: once the account is gone, nobody could tell whose they were or
-- delete them. The app removes the files first.
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
declare uid uuid := auth.uid();
begin
    if uid is null then raise exception 'not signed in'; end if;
    if exists (select 1 from storage.objects o
               where o.bucket_id = 'training-photos' and (storage.foldername(o.name))[1] = uid::text) then
        raise exception 'shared photos not deleted yet';
    end if;
    delete from auth.users where id = uid;
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

notify pgrst, 'reload schema';
