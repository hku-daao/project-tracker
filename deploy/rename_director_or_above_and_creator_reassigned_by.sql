-- TEST only. Renames the staff flag and records who replaced an inactive creator.
-- director_or_above keeps the existing true/false values (Ken LEE stays true).

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'staff'
      AND column_name = 'can_create_on_behalf'
  ) THEN
    ALTER TABLE public.staff
      RENAME COLUMN can_create_on_behalf TO director_or_above;
  ELSIF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'staff'
      AND column_name = 'director_or_above'
  ) THEN
    ALTER TABLE public.staff
      ADD COLUMN director_or_above boolean NOT NULL DEFAULT false;
  END IF;
END $$;

ALTER TABLE public.project
  ADD COLUMN IF NOT EXISTS creator_reassigned_by text;

ALTER TABLE public.task
  ADD COLUMN IF NOT EXISTS creator_reassigned_by text;

ALTER TABLE public.subtask
  ADD COLUMN IF NOT EXISTS creator_reassigned_by text;

ALTER TABLE public.subproject
  ADD COLUMN IF NOT EXISTS creator_reassigned_by uuid;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'subproject_creator_reassigned_by_fkey'
  ) THEN
    ALTER TABLE public.subproject
      ADD CONSTRAINT subproject_creator_reassigned_by_fkey
      FOREIGN KEY (creator_reassigned_by) REFERENCES public.staff(id);
  END IF;
END $$;
