-- Migration (2026-11-28) : sollicitations entre services (passerelle).
-- Depuis une tuile (AO ou demande Exploitation), un service en sollicite un
-- autre ; tout le service cible la voit, le premier qui accepte crée une
-- tuile dans son pipeline, ou la refuse avec un motif.
--
-- À exécuter dans le SQL Editor Supabase AVANT de publier la nouvelle
-- version de crm.html (sinon le chargement échoue : table inconnue).

begin;

create table public.sollicitations (
  id text primary key default gen_random_uuid()::text,
  source_ao_id text references public.aos (id) on delete set null,
  -- Nom de la tuile d'origine, figé : le service cible ne voit pas forcément
  -- l'AO / la demande d'origine (RLS par service).
  source_nom text not null default '',
  contrat_id text references public.contrats (id) on delete set null,
  from_service text not null default '',
  to_service text not null default '',
  objet text not null default '',
  message text not null default '',
  statut text not null default 'En attente'
    constraint sollicitations_statut_check check (statut in ('En attente', 'Acceptée', 'Refusée', 'Annulée')),
  reponse text not null default '',
  created_by text not null default '',
  created_at timestamptz not null default now(),
  traitee_par text not null default '',
  traitee_le timestamptz,
  ao_cree_id text references public.aos (id) on delete set null,
  last_modified timestamptz not null default now(),
  modified_by text not null default ''
);

create or replace function public.sollicitation_visible(s_from text, s_to text, s_created_by text)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select
    public.can_see_all()
    or coalesce((select service from public.profiles where id = auth.uid()), '{}'::text[])
       && array[s_from, s_to]
    or coalesce((select display_name from public.profiles where id = auth.uid()), '') = s_created_by;
$$;

alter table public.sollicitations enable row level security;

create policy sollicitations_select on public.sollicitations
  for select to authenticated
  using (public.sollicitation_visible(from_service, to_service, created_by));

create policy sollicitations_insert on public.sollicitations
  for insert to authenticated
  with check (public.can_write());

create policy sollicitations_update on public.sollicitations
  for update to authenticated
  using (public.can_write() and public.sollicitation_visible(from_service, to_service, created_by))
  with check (public.can_write() and public.sollicitation_visible(from_service, to_service, created_by));

create policy sollicitations_delete on public.sollicitations
  for delete to authenticated
  using (public.can_write() and public.sollicitation_visible(from_service, to_service, created_by));


-- Temps réel (notification instantanée du service cible).
alter publication supabase_realtime add table public.sollicitations;

-- Remplace save_crm_data : gère payload.sollicitations.
create or replace function public.save_crm_data(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  caller_name text;
  conflicts jsonb := '[]'::jsonb;
  forbidden jsonb := '[]'::jsonb;
  row_data jsonb;
  row_id text;
  expected timestamptz;
  affected int;
  table_name text;
begin
  -- Visiteur (ou compte sans profil) : lecture seule, aucune écriture
  -- (2026-11-27, migrate_roles.sql). Contrôle côté serveur, l'interface
  -- masque en plus les boutons.
  if not public.can_write() then
    raise exception 'Accès en lecture seule : modification refusée.'
      using errcode = '42501';
  end if;

  select display_name into caller_name from public.profiles where id = auth.uid();
  caller_name := coalesce(caller_name, '');

  -- ---- entreprises (créations/modifications en premier : un AO ou un
  -- contact enregistré dans le même appel peut référencer une entreprise
  -- qui vient d'être créée ; suppressions en dernier, voir plus bas) ----
  for row_data in select * from jsonb_array_elements(coalesce(payload->'entreprises'->'upsert', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;

    if expected is null then
      insert into public.entreprises (id, nom, role, notes, last_modified, modified_by)
      values (
        coalesce(row_id, gen_random_uuid()::text),
        coalesce(row_data->>'nom', ''), coalesce(row_data->>'role', ''),
        coalesce(row_data->>'notes', ''), now(), caller_name
      );
    else
      update public.entreprises set
        nom = coalesce(row_data->>'nom', ''),
        role = coalesce(row_data->>'role', ''),
        notes = coalesce(row_data->>'notes', ''),
        last_modified = now(),
        modified_by = caller_name
      where id = row_id and last_modified = expected;

      get diagnostics affected = row_count;
      if affected = 0 then
        conflicts := conflicts || jsonb_build_object('table', 'entreprises', 'id', row_id);
      end if;
    end if;
  end loop;

  -- ---- aos ----
  for row_data in select * from jsonb_array_elements(coalesce(payload->'aos'->'upsert', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;

    -- Le contrôle d'accès porte sur la ligne EXISTANTE (pas sur le service
    -- qu'on est en train d'écrire) : une création est toujours permise, une
    -- modification/suppression exige que la ligne actuelle en base soit déjà
    -- visible par l'appelant (même règle que la lecture, ao_visible()).
    if expected is not null and not exists (
      select 1 from public.aos where id = row_id and public.ao_visible(service)
    ) then
      forbidden := forbidden || jsonb_build_object('table', 'aos', 'id', row_id);
      continue;
    end if;

    if expected is null then
      insert into public.aos (
        id, nom_projet, type_client, priorite, syndic_id, amo_id, contrat_id, assigne_a, phase, type, type_marche, service,
        valeur_estimee, amo, concurrence, date_remise, date_visite, date_prise_effet, duree_contrat_mois,
        date_entree_etude, date_debut_exe, date_fin_exe,
        date_demande, date_echeance, demandeur_id,
        lieu, notes, fichiers, resultat, motif_categorie, motif, rappel,
        contacts_lies, taches_liees, last_modified, modified_by
      ) values (
        coalesce(row_id, gen_random_uuid()::text),
        coalesce(row_data->>'nom_projet', ''), coalesce(row_data->>'type_client', 'Habitat'),
        coalesce(row_data->>'priorite', ''),
        nullif(row_data->>'syndic_id', ''), nullif(row_data->>'amo_id', ''),
        nullif(row_data->>'contrat_id', ''),
        public.jsonb_text_array_lenient(row_data->'assigne_a'), coalesce(row_data->>'phase', 'a_venir'),
        coalesce(row_data->>'type', 'Appel d''offres'),
        coalesce((select array(select jsonb_array_elements_text(row_data->'type_marche'))), '{}'),
        coalesce((select array(select jsonb_array_elements_text(row_data->'service'))), '{}'),
        nullif(row_data->>'valeur_estimee', '')::numeric,
        coalesce(row_data->>'amo', ''), coalesce(row_data->>'concurrence', ''),
        nullif(row_data->>'date_remise', '')::date, nullif(row_data->>'date_visite', '')::date,
        nullif(row_data->>'date_prise_effet', '')::date,
        nullif(row_data->>'duree_contrat_mois', '')::integer,
        nullif(row_data->>'date_entree_etude', '')::date,
        nullif(row_data->>'date_debut_exe', '')::date, nullif(row_data->>'date_fin_exe', '')::date,
        nullif(row_data->>'date_demande', '')::date, nullif(row_data->>'date_echeance', '')::date,
        nullif(row_data->>'demandeur_id', ''),
        coalesce(row_data->>'lieu', ''), coalesce(row_data->>'notes', ''),
        coalesce((select array(select jsonb_array_elements_text(row_data->'fichiers'))), '{}'),
        coalesce(row_data->>'resultat', 'En cours'), coalesce(row_data->>'motif_categorie', ''),
        coalesce(row_data->>'motif', ''), row_data->'rappel',
        coalesce((select array(select jsonb_array_elements_text(row_data->'contacts_lies'))), '{}'),
        coalesce((select array(select jsonb_array_elements_text(row_data->'taches_liees'))), '{}'),
        now(), caller_name
      );
    else
      update public.aos set
        nom_projet = coalesce(row_data->>'nom_projet', ''),
        type_client = coalesce(row_data->>'type_client', 'Habitat'),
        priorite = coalesce(row_data->>'priorite', ''),
        syndic_id = nullif(row_data->>'syndic_id', ''),
        amo_id = nullif(row_data->>'amo_id', ''),
        contrat_id = nullif(row_data->>'contrat_id', ''),
        assigne_a = public.jsonb_text_array_lenient(row_data->'assigne_a'),
        phase = coalesce(row_data->>'phase', 'a_venir'),
        type = coalesce(row_data->>'type', 'Appel d''offres'),
        type_marche = coalesce((select array(select jsonb_array_elements_text(row_data->'type_marche'))), '{}'),
        service = coalesce((select array(select jsonb_array_elements_text(row_data->'service'))), '{}'),
        valeur_estimee = nullif(row_data->>'valeur_estimee', '')::numeric,
        amo = coalesce(row_data->>'amo', ''),
        concurrence = coalesce(row_data->>'concurrence', ''),
        date_remise = nullif(row_data->>'date_remise', '')::date,
        date_visite = nullif(row_data->>'date_visite', '')::date,
        date_prise_effet = nullif(row_data->>'date_prise_effet', '')::date,
        duree_contrat_mois = nullif(row_data->>'duree_contrat_mois', '')::integer,
        date_entree_etude = nullif(row_data->>'date_entree_etude', '')::date,
        date_debut_exe = nullif(row_data->>'date_debut_exe', '')::date,
        date_fin_exe = nullif(row_data->>'date_fin_exe', '')::date,
        date_demande = nullif(row_data->>'date_demande', '')::date,
        date_echeance = nullif(row_data->>'date_echeance', '')::date,
        demandeur_id = nullif(row_data->>'demandeur_id', ''),
        lieu = coalesce(row_data->>'lieu', ''),
        notes = coalesce(row_data->>'notes', ''),
        fichiers = coalesce((select array(select jsonb_array_elements_text(row_data->'fichiers'))), '{}'),
        resultat = coalesce(row_data->>'resultat', 'En cours'),
        motif_categorie = coalesce(row_data->>'motif_categorie', ''),
        motif = coalesce(row_data->>'motif', ''),
        rappel = row_data->'rappel',
        contacts_lies = coalesce((select array(select jsonb_array_elements_text(row_data->'contacts_lies'))), '{}'),
        taches_liees = coalesce((select array(select jsonb_array_elements_text(row_data->'taches_liees'))), '{}'),
        last_modified = now(),
        modified_by = caller_name
      where id = row_id and last_modified = expected;

      get diagnostics affected = row_count;
      if affected = 0 then
        conflicts := conflicts || jsonb_build_object('table', 'aos', 'id', row_id);
      end if;
    end if;
  end loop;

  for row_data in select * from jsonb_array_elements(coalesce(payload->'aos'->'delete', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;

    if not exists (select 1 from public.aos where id = row_id and public.ao_visible(service)) then
      forbidden := forbidden || jsonb_build_object('table', 'aos', 'id', row_id);
      continue;
    end if;

    delete from public.aos where id = row_id and last_modified = expected;
    get diagnostics affected = row_count;
    if affected = 0 then
      conflicts := conflicts || jsonb_build_object('table', 'aos', 'id', row_id);
    end if;
  end loop;

  -- ---- contrats (après les aos : ao_origine_id peut viser un AO créé
  -- dans le même appel) ----
  for row_data in select * from jsonb_array_elements(coalesce(payload->'contrats'->'upsert', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;

    if expected is null then
      insert into public.contrats (
        id, nom, type_client, syndic_id, amo_id, secteur, prestations, statut,
        date_debut, duree_mois, date_fin, reconduction, duree_reconduction_mois,
        alerte_mois, montant, lien, ao_origine_id, avenants, notes,
        last_modified, modified_by
      ) values (
        coalesce(row_id, gen_random_uuid()::text),
        coalesce(row_data->>'nom', ''), coalesce(row_data->>'type_client', ''),
        nullif(row_data->>'syndic_id', ''), nullif(row_data->>'amo_id', ''),
        coalesce(row_data->>'secteur', ''),
        public.jsonb_text_array_lenient(row_data->'prestations'),
        coalesce(nullif(row_data->>'statut', ''), 'Actif'),
        nullif(row_data->>'date_debut', '')::date, nullif(row_data->>'duree_mois', '')::integer,
        nullif(row_data->>'date_fin', '')::date, coalesce(row_data->>'reconduction', ''),
        nullif(row_data->>'duree_reconduction_mois', '')::integer,
        coalesce(nullif(row_data->>'alerte_mois', '')::integer, 6),
        nullif(row_data->>'montant', '')::numeric, coalesce(row_data->>'lien', ''),
        nullif(row_data->>'ao_origine_id', ''),
        case when jsonb_typeof(row_data->'avenants') = 'array' then row_data->'avenants' else '[]'::jsonb end,
        coalesce(row_data->>'notes', ''),
        now(), caller_name
      );
    else
      update public.contrats set
        nom = coalesce(row_data->>'nom', ''),
        type_client = coalesce(row_data->>'type_client', ''),
        syndic_id = nullif(row_data->>'syndic_id', ''),
        amo_id = nullif(row_data->>'amo_id', ''),
        secteur = coalesce(row_data->>'secteur', ''),
        prestations = public.jsonb_text_array_lenient(row_data->'prestations'),
        statut = coalesce(nullif(row_data->>'statut', ''), 'Actif'),
        date_debut = nullif(row_data->>'date_debut', '')::date,
        duree_mois = nullif(row_data->>'duree_mois', '')::integer,
        date_fin = nullif(row_data->>'date_fin', '')::date,
        reconduction = coalesce(row_data->>'reconduction', ''),
        duree_reconduction_mois = nullif(row_data->>'duree_reconduction_mois', '')::integer,
        alerte_mois = coalesce(nullif(row_data->>'alerte_mois', '')::integer, 6),
        montant = nullif(row_data->>'montant', '')::numeric,
        lien = coalesce(row_data->>'lien', ''),
        ao_origine_id = nullif(row_data->>'ao_origine_id', ''),
        avenants = case when jsonb_typeof(row_data->'avenants') = 'array' then row_data->'avenants' else '[]'::jsonb end,
        notes = coalesce(row_data->>'notes', ''),
        last_modified = now(),
        modified_by = caller_name
      where id = row_id and last_modified = expected;

      get diagnostics affected = row_count;
      if affected = 0 then
        conflicts := conflicts || jsonb_build_object('table', 'contrats', 'id', row_id);
      end if;
    end if;
  end loop;

  for row_data in select * from jsonb_array_elements(coalesce(payload->'contrats'->'delete', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;
    delete from public.contrats where id = row_id and last_modified = expected;
    get diagnostics affected = row_count;
    if affected = 0 then
      conflicts := conflicts || jsonb_build_object('table', 'contrats', 'id', row_id);
    end if;
  end loop;

  -- ---- sollicitations (après aos / contrats : une acceptation crée l'AO
  -- cible et met à jour la sollicitation dans le même appel) ----
  for row_data in select * from jsonb_array_elements(coalesce(payload->'sollicitations'->'upsert', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;

    if expected is not null and not exists (
      select 1 from public.sollicitations
      where id = row_id and public.sollicitation_visible(from_service, to_service, created_by)
    ) then
      forbidden := forbidden || jsonb_build_object('table', 'sollicitations', 'id', row_id);
      continue;
    end if;

    if expected is null then
      insert into public.sollicitations (
        id, source_ao_id, source_nom, contrat_id, from_service, to_service, objet, message,
        statut, reponse, created_by, traitee_par, traitee_le, ao_cree_id, last_modified, modified_by
      ) values (
        coalesce(row_id, gen_random_uuid()::text),
        nullif(row_data->>'source_ao_id', ''), coalesce(row_data->>'source_nom', ''),
        nullif(row_data->>'contrat_id', ''),
        coalesce(row_data->>'from_service', ''), coalesce(row_data->>'to_service', ''),
        coalesce(row_data->>'objet', ''), coalesce(row_data->>'message', ''),
        coalesce(nullif(row_data->>'statut', ''), 'En attente'), coalesce(row_data->>'reponse', ''),
        caller_name, coalesce(row_data->>'traitee_par', ''),
        nullif(row_data->>'traitee_le', '')::timestamptz, nullif(row_data->>'ao_cree_id', ''),
        now(), caller_name
      );
    else
      update public.sollicitations set
        source_ao_id = nullif(row_data->>'source_ao_id', ''),
        source_nom = coalesce(row_data->>'source_nom', ''),
        contrat_id = nullif(row_data->>'contrat_id', ''),
        objet = coalesce(row_data->>'objet', ''),
        message = coalesce(row_data->>'message', ''),
        statut = coalesce(nullif(row_data->>'statut', ''), 'En attente'),
        reponse = coalesce(row_data->>'reponse', ''),
        traitee_par = coalesce(row_data->>'traitee_par', ''),
        traitee_le = nullif(row_data->>'traitee_le', '')::timestamptz,
        ao_cree_id = nullif(row_data->>'ao_cree_id', ''),
        last_modified = now(),
        modified_by = caller_name
      where id = row_id and last_modified = expected;

      get diagnostics affected = row_count;
      if affected = 0 then
        conflicts := conflicts || jsonb_build_object('table', 'sollicitations', 'id', row_id);
      end if;
    end if;
  end loop;

  for row_data in select * from jsonb_array_elements(coalesce(payload->'sollicitations'->'delete', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;

    if not exists (
      select 1 from public.sollicitations
      where id = row_id and public.sollicitation_visible(from_service, to_service, created_by)
    ) then
      forbidden := forbidden || jsonb_build_object('table', 'sollicitations', 'id', row_id);
      continue;
    end if;

    delete from public.sollicitations where id = row_id and last_modified = expected;
    get diagnostics affected = row_count;
    if affected = 0 then
      conflicts := conflicts || jsonb_build_object('table', 'sollicitations', 'id', row_id);
    end if;
  end loop;

  -- ---- taches ----
  for row_data in select * from jsonb_array_elements(coalesce(payload->'taches'->'upsert', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;

    -- Comme pour aos : contrôle sur la ligne existante, pas sur la nouvelle
    -- valeur d'assigne_a. Une création est toujours permise.
    if expected is not null and not exists (
      select 1 from public.taches where id = row_id and public.tache_visible(assigne_a, ao_lie)
    ) then
      forbidden := forbidden || jsonb_build_object('table', 'taches', 'id', row_id);
      continue;
    end if;

    if expected is null then
      insert into public.taches (
        id, tache, statut, date_debut, echeance, assigne_a, priorite, notes,
        rappel, sous_taches, ao_lie, last_modified, modified_by
      ) values (
        coalesce(row_id, gen_random_uuid()::text),
        coalesce(row_data->>'tache', ''), coalesce(row_data->>'statut', 'Pas commencé'),
        nullif(row_data->>'date_debut', '')::date, nullif(row_data->>'echeance', '')::date,
        coalesce((select array(select jsonb_array_elements_text(row_data->'assigne_a'))), '{}'),
        coalesce(row_data->>'priorite', 'Normale'),
        coalesce(row_data->>'notes', ''), row_data->'rappel',
        coalesce(row_data->'sous_taches', '[]'::jsonb),
        nullif(row_data->>'ao_lie', ''), now(), caller_name
      );
    else
      update public.taches set
        tache = coalesce(row_data->>'tache', ''),
        statut = coalesce(row_data->>'statut', 'Pas commencé'),
        date_debut = nullif(row_data->>'date_debut', '')::date,
        echeance = nullif(row_data->>'echeance', '')::date,
        assigne_a = coalesce((select array(select jsonb_array_elements_text(row_data->'assigne_a'))), '{}'),
        priorite = coalesce(row_data->>'priorite', 'Normale'),
        notes = coalesce(row_data->>'notes', ''),
        rappel = row_data->'rappel',
        sous_taches = coalesce(row_data->'sous_taches', '[]'::jsonb),
        ao_lie = nullif(row_data->>'ao_lie', ''),
        last_modified = now(),
        modified_by = caller_name
      where id = row_id and last_modified = expected;

      get diagnostics affected = row_count;
      if affected = 0 then
        conflicts := conflicts || jsonb_build_object('table', 'taches', 'id', row_id);
      end if;
    end if;
  end loop;

  for row_data in select * from jsonb_array_elements(coalesce(payload->'taches'->'delete', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;

    if not exists (select 1 from public.taches where id = row_id and public.tache_visible(assigne_a, ao_lie)) then
      forbidden := forbidden || jsonb_build_object('table', 'taches', 'id', row_id);
      continue;
    end if;

    delete from public.taches where id = row_id and last_modified = expected;
    get diagnostics affected = row_count;
    if affected = 0 then
      conflicts := conflicts || jsonb_build_object('table', 'taches', 'id', row_id);
    end if;
  end loop;

  -- ---- contacts (pas de filtrage d'accès) ----
  for row_data in select * from jsonb_array_elements(coalesce(payload->'contacts'->'upsert', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;

    if expected is null then
      insert into public.contacts (
        id, nom, fonction, organisme, categorie, entreprise_id, telephone, email, adresse, notes,
        rappel, ao_lies, last_modified, modified_by
      ) values (
        coalesce(row_id, gen_random_uuid()::text),
        coalesce(row_data->>'nom', ''), coalesce(row_data->>'fonction', ''),
        coalesce(row_data->>'organisme', ''), coalesce(row_data->>'categorie', ''),
        nullif(row_data->>'entreprise_id', ''),
        coalesce(row_data->>'telephone', ''),
        coalesce(row_data->>'email', ''), coalesce(row_data->>'adresse', ''),
        coalesce(row_data->>'notes', ''), row_data->'rappel',
        coalesce((select array(select jsonb_array_elements_text(row_data->'ao_lies'))), '{}'),
        now(), caller_name
      );
    else
      update public.contacts set
        nom = coalesce(row_data->>'nom', ''),
        fonction = coalesce(row_data->>'fonction', ''),
        organisme = coalesce(row_data->>'organisme', ''),
        categorie = coalesce(row_data->>'categorie', ''),
        entreprise_id = nullif(row_data->>'entreprise_id', ''),
        telephone = coalesce(row_data->>'telephone', ''),
        email = coalesce(row_data->>'email', ''),
        adresse = coalesce(row_data->>'adresse', ''),
        notes = coalesce(row_data->>'notes', ''),
        rappel = row_data->'rappel',
        ao_lies = coalesce((select array(select jsonb_array_elements_text(row_data->'ao_lies'))), '{}'),
        last_modified = now(),
        modified_by = caller_name
      where id = row_id and last_modified = expected;

      get diagnostics affected = row_count;
      if affected = 0 then
        conflicts := conflicts || jsonb_build_object('table', 'contacts', 'id', row_id);
      end if;
    end if;
  end loop;

  for row_data in select * from jsonb_array_elements(coalesce(payload->'contacts'->'delete', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;
    delete from public.contacts where id = row_id and last_modified = expected;
    get diagnostics affected = row_count;
    if affected = 0 then
      conflicts := conflicts || jsonb_build_object('table', 'contacts', 'id', row_id);
    end if;
  end loop;

  for row_data in select * from jsonb_array_elements(coalesce(payload->'entreprises'->'delete', '[]'::jsonb))
  loop
    row_id := row_data->>'id';
    expected := nullif(row_data->>'expected_last_modified', '')::timestamptz;
    delete from public.entreprises where id = row_id and last_modified = expected;
    get diagnostics affected = row_count;
    if affected = 0 then
      conflicts := conflicts || jsonb_build_object('table', 'entreprises', 'id', row_id);
    end if;
  end loop;

  update public.app_meta set last_modified = now(), modified_by = caller_name where id = true;

  return jsonb_build_object('conflicts', conflicts, 'forbidden', forbidden, 'last_modified', now());
end;
$$;

grant execute on function public.save_crm_data(jsonb) to authenticated;

commit;
