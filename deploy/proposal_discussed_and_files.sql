-- Test-site follow-up for proposals: meeting summary, solution records,
-- and proposal files and links on the shared attachment tables.

alter table public.proposal_meeting
  add column if not exists summary text not null default '';

alter table public.proposal_solution
  alter column solution_record set default 'Suggested';

update public.proposal_solution
  set solution_record = 'Suggested'
  where solution_record = 'Noted';

update public.proposal_solution
  set solution_record = 'In discussion'
  where solution_record = 'Not able to take up';

alter table public.file_attachment
  drop constraint if exists file_attachment_entity_type_check;
alter table public.file_attachment
  add constraint file_attachment_entity_type_check
  check (entity_type = any (array[
    'project'::text,
    'task'::text,
    'subtask'::text,
    'subproject'::text,
    'proposal'::text
  ]));

alter table public.url_attachment
  drop constraint if exists url_attachment_entity_type_check;
alter table public.url_attachment
  add constraint url_attachment_entity_type_check
  check (entity_type = any (array[
    'project'::text,
    'task'::text,
    'subtask'::text,
    'subproject'::text,
    'proposal'::text
  ]));

notify pgrst, 'reload schema';
