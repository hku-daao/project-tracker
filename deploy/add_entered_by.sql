-- Test database. create_by stays the person the item is created for.
-- entered_by is the person who pressed Create. Existing rows were created
-- by that same person, so entered_by is filled from create_by.

ALTER TABLE public.project
  ADD COLUMN IF NOT EXISTS entered_by text;

ALTER TABLE public.task
  ADD COLUMN IF NOT EXISTS entered_by text;

ALTER TABLE public.subtask
  ADD COLUMN IF NOT EXISTS entered_by text;

ALTER TABLE public.subproject
  ADD COLUMN IF NOT EXISTS entered_by uuid;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'subproject_entered_by_fkey'
  ) THEN
    ALTER TABLE public.subproject
      ADD CONSTRAINT subproject_entered_by_fkey
      FOREIGN KEY (entered_by) REFERENCES public.staff (id);
  END IF;
END $$;

UPDATE public.project
SET entered_by = create_by
WHERE entered_by IS NULL
  AND create_by IS NOT NULL
  AND btrim(create_by) <> '';

UPDATE public.task
SET entered_by = create_by
WHERE entered_by IS NULL
  AND create_by IS NOT NULL
  AND btrim(create_by) <> '';

UPDATE public.subtask
SET entered_by = create_by
WHERE entered_by IS NULL
  AND create_by IS NOT NULL
  AND btrim(create_by) <> '';

UPDATE public.subproject
SET entered_by = create_by
WHERE entered_by IS NULL
  AND create_by IS NOT NULL;
