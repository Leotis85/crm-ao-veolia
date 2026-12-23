-- Migration : le secteur des comptes devient un simple filtre (2026-12-23).
--
-- Lève la restriction d'accès par secteur posée par migrate_secteurs.sql :
-- tout membre Exploitation voit de nouveau les demandes de tous les secteurs
-- (pas de besoin de confidentialité). profiles.secteur est conservé : il
-- précoche le filtre secteur du suivi d'exploitation et de la contrathèque.
-- Les policies et save_crm_data appellent toujours ces fonctions, qui
-- renvoient désormais vrai. Ré-exécutable sans danger.
--
-- À exécuter dans le SQL Editor Supabase (avant ou après la publication de
-- crm.html : l'app fonctionne dans les deux cas).

create or replace function public.ao_secteur_ok(p_ao_id text)
returns boolean
language sql
immutable
as $$
  -- Plus de restriction par secteur depuis le 2026-12-23
  -- (migrate_secteurs_filtre.sql) : le secteur du compte ne fait que
  -- précocher le filtre du suivi d'exploitation, chacun peut voir les autres.
  select true;
$$;

create or replace function public.sollicitation_secteur_ok(s_from text, s_to text, s_contrat_id text)
returns boolean
language sql
immutable
as $$
  -- Plus de restriction par secteur depuis le 2026-12-23 (voir ao_secteur_ok).
  select true;
$$;
