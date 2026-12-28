-- NoteFlow Web Reader: Supabase Schema, Private Storage Bucket, and Strict RLS
-- Apply via Supabase SQL Editor or MCP apply_migration.

begin;

-- 1. Metadata table for synced NoteFlow notebooks
create table if not exists public.noteflow_cloud_notebooks (
  user_id uuid not null references auth.users(id) on delete cascade,
  notebook_id text not null,
  title text not null,
  folder_name text,
  page_count integer not null default 0 check (page_count >= 0),
  audio_count integer not null default 0 check (audio_count >= 0),
  content_hash text not null default '',
  html_path text not null,
  audio_manifest jsonb not null default '[]'::jsonb check (jsonb_typeof(audio_manifest) = 'array'),
  is_trashed boolean not null default false,
  updated_at timestamptz not null default now(),
  constraint noteflow_cloud_notebooks_pkey primary key (user_id, notebook_id),
  constraint noteflow_cloud_notebooks_notebook_id_nonempty check (char_length(btrim(notebook_id)) > 0),
  constraint noteflow_cloud_notebooks_html_path_nonempty check (char_length(btrim(html_path)) > 0)
);

comment on table public.noteflow_cloud_notebooks is
  'Synced NoteFlow notebooks for the private Web Reader PWA.';
comment on column public.noteflow_cloud_notebooks.audio_manifest is
  'JSON array of [{clipId, pageIndex, storagePath, mimeType, durationMs, title}].';

-- Covering partial index for library listing (active notebooks ordered by recency per user)
create index if not exists idx_noteflow_cloud_notebooks_active_updated
  on public.noteflow_cloud_notebooks (user_id, updated_at desc)
  where is_trashed = false;

-- Least-privilege table grants: no anon or PUBLIC access
revoke all on table public.noteflow_cloud_notebooks from public, anon;
grant select, insert, update, delete on table public.noteflow_cloud_notebooks to authenticated, service_role;

-- Strict Row-Level Security on public.noteflow_cloud_notebooks
alter table public.noteflow_cloud_notebooks enable row level security;

drop policy if exists "noteflow_cloud_notebooks_select_own" on public.noteflow_cloud_notebooks;
create policy "noteflow_cloud_notebooks_select_own"
  on public.noteflow_cloud_notebooks
  for select
  to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists "noteflow_cloud_notebooks_insert_own" on public.noteflow_cloud_notebooks;
create policy "noteflow_cloud_notebooks_insert_own"
  on public.noteflow_cloud_notebooks
  for insert
  to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists "noteflow_cloud_notebooks_update_own" on public.noteflow_cloud_notebooks;
create policy "noteflow_cloud_notebooks_update_own"
  on public.noteflow_cloud_notebooks
  for update
  to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

drop policy if exists "noteflow_cloud_notebooks_delete_own" on public.noteflow_cloud_notebooks;
create policy "noteflow_cloud_notebooks_delete_own"
  on public.noteflow_cloud_notebooks
  for delete
  to authenticated
  using ((select auth.uid()) = user_id);

-- 2. Private Storage bucket for rendered notebook HTML and audio clips
insert into storage.buckets (id, name, public)
values ('noteflow-reader', 'noteflow-reader', false)
on conflict (id) do update
set public = false;

-- Strict Row-Level Security on storage.objects for bucket 'noteflow-reader'
-- Enforces path prefix `<auth.uid()>/...` for authenticated users only.
drop policy if exists "noteflow_reader_objects_select_own" on storage.objects;
create policy "noteflow_reader_objects_select_own"
  on storage.objects
  for select
  to authenticated
  using (
    bucket_id = 'noteflow-reader'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "noteflow_reader_objects_insert_own" on storage.objects;
create policy "noteflow_reader_objects_insert_own"
  on storage.objects
  for insert
  to authenticated
  with check (
    bucket_id = 'noteflow-reader'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "noteflow_reader_objects_update_own" on storage.objects;
create policy "noteflow_reader_objects_update_own"
  on storage.objects
  for update
  to authenticated
  using (
    bucket_id = 'noteflow-reader'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  )
  with check (
    bucket_id = 'noteflow-reader'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "noteflow_reader_objects_delete_own" on storage.objects;
create policy "noteflow_reader_objects_delete_own"
  on storage.objects
  for delete
  to authenticated
  using (
    bucket_id = 'noteflow-reader'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

commit;
