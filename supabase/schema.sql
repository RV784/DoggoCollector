-- DoggoCollector — Supabase schema
--
-- Mirrors the app's SwiftData models EXCEPT dog pictures and Live Photo
-- movies, which never leave the device (they stay local + in the user's own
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

-- ─── Dog photos: metadata only, never the image ───────────────────────────
create table if not exists public.dog_photos (
    id              uuid primary key,
    user_id         uuid not null default auth.uid() references auth.users (id) on delete cascade,
    dog_id          uuid not null references public.dogs (id) on delete cascade,
    date_taken      timestamptz not null,
    caption         text,
    is_cover        boolean not null default false,
    sort_index      integer not null default 0,
    has_live_photo  boolean not null default false,
    updated_at      timestamptz not null default now()
);
create index if not exists dog_photos_dog_id_idx on public.dog_photos (dog_id);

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

-- ─── Posters ──────────────────────────────────────────────────────────────
create table if not exists public.posters (
    id              uuid primary key,
    user_id         uuid not null default auth.uid() references auth.users (id) on delete cascade,
    dog_id          uuid not null references public.dogs (id) on delete cascade,
    created_at      timestamptz not null,
    purpose         text not null,
    accent_index    integer not null default 0,
    layout          text not null,
    hero_photo_id   uuid,
    number_visible  boolean not null default true,
    chips           jsonb,
    content         jsonb,
    updated_at      timestamptz not null default now()
);
create index if not exists posters_dog_id_idx on public.posters (dog_id);

-- ─── Row-level security: own rows only ────────────────────────────────────
alter table public.profiles             enable row level security;
alter table public.dogs                 enable row level security;
alter table public.dog_photos           enable row level security;
alter table public.care_entries         enable row level security;
alter table public.medication_schedules enable row level security;
alter table public.medical_records      enable row level security;
alter table public.medical_attachments  enable row level security;
alter table public.posters              enable row level security;

drop policy if exists "own profile" on public.profiles;
create policy "own profile" on public.profiles
    for all to authenticated
    using (id = (select auth.uid())) with check (id = (select auth.uid()));

do $$
declare t text;
begin
    foreach t in array array['dogs','dog_photos','care_entries','medication_schedules',
                             'medical_records','medical_attachments','posters']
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
