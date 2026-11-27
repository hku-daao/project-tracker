-- Raised-by stage: Requested, Resting, Withdrawn, Closed.
-- Raised-on stage: Received, Studying, Can take up, Working on it,
-- Cannot take up, Completed.

alter table public.proposal
  alter column raised_on_record set default 'Received';

update public.proposal
  set raised_by_record = 'Requested'
  where raised_by_record in ('Noted', 'In discussion', 'Taken up');

update public.proposal
  set raised_on_record = 'Received'
  where raised_on_record in ('Noted', 'Proposed');

update public.proposal
  set raised_on_record = 'Studying'
  where raised_on_record = 'In discussion';

update public.proposal
  set raised_on_record = 'Cannot take up'
  where raised_on_record = 'Not able to take up';

notify pgrst, 'reload schema';
