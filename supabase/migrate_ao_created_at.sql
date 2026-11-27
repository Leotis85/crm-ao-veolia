-- Migration ciblée (2026-11-27) : date de création des AO, pour trier la
-- recherche d'AO (formulaire de tâche) du plus récent au plus ancien.
--   - Les AO existants n'avaient pas de date de création : on prend leur
--     date de dernière modification (approximation).
--   - Les nouveaux AO la reçoivent automatiquement (default now()) :
--     save_crm_data ne l'écrit pas, rien d'autre à changer.
--
-- Peut être exécutée à tout moment : sans elle, crm.html trie par date de
-- dernière modification.

begin;

alter table public.aos add column if not exists created_at timestamptz;

update public.aos set created_at = last_modified where created_at is null;

alter table public.aos alter column created_at set default now();
alter table public.aos alter column created_at set not null;

commit;
