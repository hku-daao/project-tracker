-- Proposal bookkeeping: one request, people on two sides, solutions, comments,
-- and meeting summaries. The creator is the raised-by representative.

create table if not exists public.proposal (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  request text not null default '',
  created_by uuid references public.staff (id) on delete set null,
  raised_on_representative uuid references public.staff (id) on delete set null,
  date_wanted date,
  answer_date_wanted text not null default '',
  date_developed_deployed date,
  answer_date_developed text not null default '',
  agreed_date date,
  raised_by_record text not null default 'Requested',
  raised_on_record text not null default 'Received',
  created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now()
);

create table if not exists public.proposal_member (
  id uuid primary key default gen_random_uuid(),
  proposal_id uuid not null references public.proposal (id) on delete cascade,
  side text not null check (side in ('raised_by', 'raised_on')),
  staff_id uuid not null references public.staff (id) on delete cascade,
  unique (proposal_id, side, staff_id)
);

create table if not exists public.proposal_comment (
  id uuid primary key default gen_random_uuid(),
  proposal_id uuid not null references public.proposal (id) on delete cascade,
  body text not null,
  created_by uuid references public.staff (id) on delete set null,
  created_at timestamp with time zone not null default now()
);

create table if not exists public.proposal_meeting (
  id uuid primary key default gen_random_uuid(),
  proposal_id uuid not null references public.proposal (id) on delete cascade,
  meeting_date date not null,
  summary text not null default '',
  raised_by_agreement text not null default '',
  raised_on_agreement text not null default '',
  combined_agreement text not null default '',
  created_by uuid references public.staff (id) on delete set null,
  created_at timestamp with time zone not null default now()
);

create table if not exists public.proposal_meeting_action (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.proposal_meeting (id) on delete cascade,
  body text not null,
  sort_order integer not null default 0
);

create table if not exists public.proposal_solution (
  id uuid primary key default gen_random_uuid(),
  proposal_id uuid not null references public.proposal (id) on delete cascade,
  plan text not null default '',
  solution_record text not null default 'Drafted',
  solution_date date,
  sort_order integer not null default 0
);

create table if not exists public.proposal_solution_link (
  id uuid primary key default gen_random_uuid(),
  solution_id uuid not null references public.proposal_solution (id) on delete cascade,
  task_id uuid references public.task (id) on delete set null,
  subtask_id uuid references public.subtask (id) on delete set null,
  label text not null default ''
);

create index if not exists proposal_updated_idx
  on public.proposal (updated_at desc);

create index if not exists proposal_member_proposal_idx
  on public.proposal_member (proposal_id);

create index if not exists proposal_comment_proposal_idx
  on public.proposal_comment (proposal_id, created_at);

create index if not exists proposal_meeting_proposal_idx
  on public.proposal_meeting (proposal_id, meeting_date);

create index if not exists proposal_solution_proposal_idx
  on public.proposal_solution (proposal_id, sort_order);

grant select, insert, update, delete
  on public.proposal,
     public.proposal_member,
     public.proposal_comment,
     public.proposal_meeting,
     public.proposal_meeting_action,
     public.proposal_solution,
     public.proposal_solution_link
  to anon, authenticated;

notify pgrst, 'reload schema';
