-- Migration (2026-12-03) : agenda commun pour Google Agenda (abonnement
-- iCal servi par la fonction supabase/functions/agenda).
-- Une seule ligne : le jeton secret qui protège l'adresse de l'agenda.
--   - lisible par l'équipe (can_write : pas les visiteurs), pour afficher
--     l'adresse dans l'app ;
--   - modifiable par l'admin seulement (régénérer l'adresse en cas de fuite).
--
-- Peut être exécutée à tout moment (crm.html gère son absence).

begin;

create table if not exists public.agenda_config (
  id boolean primary key default true constraint agenda_config_singleton check (id),
  token text not null default encode(gen_random_bytes(18), 'hex'),
  updated_at timestamptz not null default now()
);

insert into public.agenda_config (id) values (true) on conflict (id) do nothing;

alter table public.agenda_config enable row level security;

drop policy if exists agenda_config_select on public.agenda_config;
create policy agenda_config_select on public.agenda_config
  for select to authenticated
  using (public.can_write());

drop policy if exists agenda_config_update on public.agenda_config;
create policy agenda_config_update on public.agenda_config
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

commit;
