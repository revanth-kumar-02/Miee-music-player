-- Migration: Add preferred_languages column to public.profiles
-- Idempotent: safe to re-run without altering existing profile rows.

alter table public.profiles
  add column if not exists preferred_languages jsonb default '[]'::jsonb;
