-- Migration (2026-11-27) : refonte des rôles.
--   admin     : voit tout, écrit partout, gère les comptes (Mathis)
--   direction : voit tout, écrit partout (Aingel)
--   membre    : voit son ou ses services, écrit ce qu'il voit (ex « user »)
--   visiteur  : voit tout, n'écrit rien (autres agences Veolia)
--
-- Changements :
--   - profiles.role : 'user' -> 'membre', nouvelles valeurs direction / visiteur.
--   - AO : visibles par admin / direction / visiteur, sinon selon le service.
--   - Tâches : plus de passe-droit admin ; chacun voit ses tâches et celles
--     des AO qu'il voit (les tâches personnelles des autres restent privées).
--   - Écriture (policies + save_crm_data) refusée aux visiteurs.
--   - Aingel passe en direction.
--
-- À exécuter dans le SQL Editor Supabase AVANT de publier la nouvelle
-- version de crm.html.

begin;

-- ---- Rôles ----
alter table public.profiles drop constraint if exists profiles_role_check;
update public.profiles set role = 'membre' where role = 'user';
alter table public.profiles alter column role set default 'membre';
alter table public.profiles add constraint profiles_role_check
  check (role in ('admin', 'direction', 'membre', 'visiteur'));

update public.profiles set role = 'direction'
where id in (select id from auth.users where email = 'aingel.arbaud@veolia.com');

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, display_name, role, service)
  values (new.id, split_part(new.email, '@', 1), 'membre', '{}');
  return new;
end;
$$;

-- Rôles (2026-11-27, migrate_roles.sql) :
--   admin     : voit tout, écrit partout, gère les comptes (Mathis)
--   direction : voit tout, écrit partout (Aingel)
--   membre    : voit son ou ses services (profiles.service), écrit ce qu'il voit
--   visiteur  : voit tout, n'écrit RIEN (accès de démonstration, autres agences)
-- Les tâches sans AO restent personnelles pour tout le monde (admin compris).
create or replace function public.current_app_role()
returns text
language sql
security definer
stable
set search_path = public
as $$
  select coalesce((select role from public.profiles where id = auth.uid()), '');
$$;

-- Voit les données de tous les services.
create or replace function public.can_see_all()
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select public.current_app_role() in ('admin', 'direction', 'visiteur');
$$;

-- A le droit d'écrire (tout sauf visiteur ; un compte sans profil non plus).
create or replace function public.can_write()
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select public.current_app_role() in ('admin', 'direction', 'membre');
$$;

create or replace function public.ao_visible(ao_service text[])
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select
    public.can_see_all()
    or ao_service is null
    or array_length(ao_service, 1) is null
    or ao_service && coalesce(
      (select service from public.profiles where id = auth.uid()),
      '{}'::text[]
    );
$$;

-- Une tâche est visible par ses assignés, et (depuis
-- migrate_taches_par_ao.sql, 2026-11-12) par toute personne qui voit l'AO
-- auquel elle est liée : on retrouve toutes les tâches d'un projet sur sa
-- fiche, assignées à quelqu'un d'autre ou à personne. Une tâche sans AO
-- reste personnelle.
create or replace function public.tache_visible(t_assigne_a text[], t_ao_lie text)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  -- Depuis migrate_roles.sql (2026-11-27), plus de passe-droit admin : la
  -- direction / l'admin voient les tâches des AO (via ao_visible), pas les
  -- tâches personnelles des autres.
  select
    coalesce(
      (select display_name from public.profiles where id = auth.uid()),
      ''
    ) = any(t_assigne_a)
    or (
      t_ao_lie is not null
      and exists (select 1 from public.aos a where a.id = t_ao_lie and public.ao_visible(a.service))
    );
$$;

-- ---- Policies : écriture refusée aux visiteurs ----
drop policy if exists entreprises_all on public.entreprises;
drop policy if exists contacts_all on public.contacts;
drop policy if exists contrats_all on public.contrats;
drop policy if exists aos_insert on public.aos;
drop policy if exists aos_update on public.aos;
drop policy if exists aos_delete on public.aos;
drop policy if exists taches_insert on public.taches;
drop policy if exists taches_update on public.taches;
drop policy if exists taches_delete on public.taches;
-- (relance possible du script)
drop policy if exists entreprises_select on public.entreprises;
drop policy if exists entreprises_insert on public.entreprises;
drop policy if exists entreprises_update on public.entreprises;
drop policy if exists entreprises_delete on public.entreprises;
drop policy if exists contacts_select on public.contacts;
drop policy if exists contacts_insert on public.contacts;
drop policy if exists contacts_update on public.contacts;
drop policy if exists contacts_delete on public.contacts;
drop policy if exists contrats_select on public.contrats;
drop policy if exists contrats_insert on public.contrats;
drop policy if exists contrats_update on public.contrats;
drop policy if exists contrats_delete on public.contrats;

-- Lecture par tous, écriture réservée à can_write() (pas les visiteurs).
create policy entreprises_select on public.entreprises
  for select to authenticated
  using (true);

create policy entreprises_insert on public.entreprises
  for insert to authenticated
  with check (public.can_write());

create policy entreprises_update on public.entreprises
  for update to authenticated
  using (public.can_write())
  with check (public.can_write());

create policy entreprises_delete on public.entreprises
  for delete to authenticated
  using (public.can_write());

-- Lecture par tous, écriture réservée à can_write() (pas les visiteurs).
create policy contacts_select on public.contacts
  for select to authenticated
  using (true);

create policy contacts_insert on public.contacts
  for insert to authenticated
  with check (public.can_write());

create policy contacts_update on public.contacts
  for update to authenticated
  using (public.can_write())
  with check (public.can_write());

create policy contacts_delete on public.contacts
  for delete to authenticated
  using (public.can_write());

-- Lecture par tous, écriture réservée à can_write() (pas les visiteurs).
create policy contrats_select on public.contrats
  for select to authenticated
  using (true);

create policy contrats_insert on public.contrats
  for insert to authenticated
  with check (public.can_write());

create policy contrats_update on public.contrats
  for update to authenticated
  using (public.can_write())
  with check (public.can_write());

create policy contrats_delete on public.contrats
  for delete to authenticated
  using (public.can_write());

create policy aos_insert on public.aos
  for insert to authenticated
  with check (public.can_write());

create policy aos_update on public.aos
  for update to authenticated
  using (public.can_write() and public.ao_visible(service))
  with check (public.can_write() and public.ao_visible(service));

create policy aos_delete on public.aos
  for delete to authenticated
  using (public.can_write() and public.ao_visible(service));

create policy taches_insert on public.taches
  for insert to authenticated
  with check (public.can_write());

create policy taches_update on public.taches
  for update to authenticated
  using (public.can_write() and public.tache_visible(assigne_a, ao_lie))
  with check (public.can_write() and public.tache_visible(assigne_a, ao_lie));

create policy taches_delete on public.taches
  for delete to authenticated
  using (public.can_write() and public.tache_visible(assigne_a, ao_lie));

-- ---- save_crm_data : refus global pour les visiteurs ----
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

-- Vérification : rôles et services de chacun.
select display_name, role, service from public.profiles order by display_name;
