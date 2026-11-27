-- Solution record names, and the solution date is no longer stored as a choice.
-- Expected completion is the latest due date of the linked tasks and sub-tasks.

update public.proposal_solution
  set solution_record = 'Drafted'
  where solution_record in ('', 'Noted', 'Suggested');

update public.proposal_solution
  set solution_record = 'Reviewing'
  where solution_record in ('In discussion', 'Not able to take up');

update public.proposal_solution
  set solution_record = 'Chosen'
  where solution_record = 'Agreed';

update public.proposal_solution
  set solution_record = 'Set aside'
  where solution_record = 'Closed';

update public.proposal_solution
  set solution_date = null;

alter table public.proposal_solution
  alter column solution_record set default 'Drafted';

update public.proposal
  set answer_date_wanted = '',
      answer_date_developed = ''
  where answer_date_wanted <> ''
     or answer_date_developed <> '';
