-- Migration (2026-11-30) : bloc-notes partagé entre les deux tuiles d'une
-- sollicitation acceptée (la tuile d'origine et celle créée dans l'autre
-- service). Les deux tuiles ont le MÊME bloc-notes : ce qui est écrit d'un
-- côté apparaît de l'autre.
--
-- Chaque service ne peut ni lire ni écrire la tuile de l'autre (RLS par
-- service, inchangé) : la recopie est faite côté base par des triggers
-- SECURITY DEFINER, sans ouvrir aucun droit supplémentaire.
--   - À l'acceptation : les deux bloc-notes sont fusionnés (texte d'origine,
--     puis celui de la tuile créée, qui contient le message de la
--     sollicitation) et écrits sur les deux tuiles.
--   - Ensuite : toute modification du bloc-notes d'une tuile est recopiée
--     sur les tuiles liées (de proche en proche si plusieurs sollicitations).
-- Édition simultanée des deux côtés : le dernier enregistrement l'emporte.
--
-- Peut être exécutée à tout moment (crm.html fonctionne avec ou sans).

begin;

-- Tuiles liées à une tuile par une sollicitation acceptée (dans les deux sens).
create or replace function public.aos_notes_liees(p_ao_id text)
returns setof text
language sql
security definer
stable
set search_path = public
as $$
  select ao_cree_id from public.sollicitations
  where statut = 'Acceptée' and source_ao_id = p_ao_id and ao_cree_id is not null
  union
  select source_ao_id from public.sollicitations
  where statut = 'Acceptée' and ao_cree_id = p_ao_id and source_ao_id is not null;
$$;

-- Recopie du bloc-notes vers les tuiles liées. La condition "is distinct
-- from" arrête la propagation : une tuile déjà à jour n'est pas réécrite,
-- donc pas de boucle.
create or replace function public.sync_notes_partagees()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.aos set
    notes = new.notes,
    last_modified = now(),
    modified_by = new.modified_by
  where id in (select public.aos_notes_liees(new.id))
    and notes is distinct from new.notes;
  return null;
end;
$$;

drop trigger if exists sync_notes_partagees_trigger on public.aos;
create trigger sync_notes_partagees_trigger
  after update of notes on public.aos
  for each row
  when (old.notes is distinct from new.notes)
  execute function public.sync_notes_partagees();

-- Fusion des deux bloc-notes (texte d'origine, puis celui de la tuile
-- créée, qui contient le message de la sollicitation), écrite sur les deux.
create or replace function public.fusion_notes(p_source text, p_cree text, p_by text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  notes_source text;
  notes_cree text;
  fusion text;
begin
  select coalesce(notes, '') into notes_source from public.aos where id = p_source;
  select coalesce(notes, '') into notes_cree from public.aos where id = p_cree;
  if notes_source is null or notes_cree is null or notes_source = notes_cree then
    return;
  end if;
  fusion := case
    when notes_source = '' then notes_cree
    when notes_cree = '' then notes_source
    else notes_source || E'\n\n' || notes_cree
  end;
  -- La tuile créée d'abord : le trigger de recopie met alors l'origine à
  -- jour, et le second update ne trouve plus rien à changer.
  update public.aos set notes = fusion, last_modified = now(), modified_by = p_by
  where id = p_cree and notes is distinct from fusion;
  update public.aos set notes = fusion, last_modified = now(), modified_by = p_by
  where id = p_source and notes is distinct from fusion;
end;
$$;

-- À l'acceptation (ao_cree_id posé) : fusion des deux bloc-notes.
create or replace function public.fusion_notes_acceptation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.statut <> 'Acceptée' or new.ao_cree_id is null or new.source_ao_id is null then
    return null;
  end if;
  if tg_op = 'UPDATE' and old.ao_cree_id is not distinct from new.ao_cree_id
     and old.statut = new.statut then
    return null;
  end if;
  perform public.fusion_notes(new.source_ao_id, new.ao_cree_id, new.modified_by);
  return null;
end;
$$;

drop trigger if exists fusion_notes_acceptation_trigger on public.sollicitations;
create trigger fusion_notes_acceptation_trigger
  after insert or update of statut, ao_cree_id on public.sollicitations
  for each row
  execute function public.fusion_notes_acceptation();

-- Sollicitations déjà acceptées avant cette migration : fusion unique, pour
-- que la première modification d'un côté n'écrase pas le texte de l'autre.
do $$
declare
  r record;
begin
  for r in
    select source_ao_id, ao_cree_id, modified_by from public.sollicitations
    where statut = 'Acceptée' and source_ao_id is not null and ao_cree_id is not null
    order by created_at
  loop
    perform public.fusion_notes(r.source_ao_id, r.ao_cree_id, r.modified_by);
  end loop;
end;
$$;

commit;
