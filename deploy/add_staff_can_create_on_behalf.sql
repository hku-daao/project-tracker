-- Test database. A staff member with this flag may create a project,
-- sub-project, task, or sub-task in someone else's name.
ALTER TABLE public.staff
  ADD COLUMN IF NOT EXISTS can_create_on_behalf boolean NOT NULL DEFAULT false;
