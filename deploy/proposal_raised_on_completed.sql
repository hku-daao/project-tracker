-- Raised-on stage uses Completed where it used Closed.
-- Raised-by stage stays Closed.

update public.proposal
  set raised_on_record = 'Completed'
  where raised_on_record = 'Closed';
