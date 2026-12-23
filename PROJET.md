# CRM AO — Suivi des appels d'offres · Veolia Nouvelle-Aquitaine

Document de cadrage pour la construction de l'outil avec Claude Code.
À lire en premier avant d'écrire du code.

---

## 1. Objectif

Construire un outil interne léger de suivi des appels d'offres (AO), partagé
entre deux personnes (Mathis + un collègue) de l'agence Nouvelle-Aquitaine.

L'outil remplace un workflow Notion existant (bases « Pipeline » et « Todo ») en
l'enrichissant : pipeline plus riche, système de rappels, gestion de contacts,
et reporting sur les AO.

**Ce que l'outil doit apporter, par ordre de priorité :**
1. Rappels / relances (échéances de remise, tâches, relances manuelles).
2. Reporting / statistiques sur les AO (taux de réussite, montants, répartition).
3. Vue pipeline plus riche que le Notion actuel.

---

## 2. Contraintes fortes (à respecter absolument)

- **Postes de travail = Chromebook (ChromeOS).** Pas de Python ni d'installation
  locale possible sur les postes pro. L'outil DOIT être une application web qui
  tourne entièrement dans le navigateur.
- **Doit aussi tourner sur Windows** (travail depuis la maison). Une app web pure
  répond nativement à ce besoin.
- **Gratuit.** Aucune dépendance à un service payant.
- **Partagé à deux.** Mathis fait les évolutions ; les deux tiennent les données
  à jour.
- **Pas d'email.** Les comptes Veolia bloquent l'envoi de mails automatiques.
  Les rappels passent donc par l'affichage dans l'app, pas par mail.
- **Données = AO publics.** Aucune donnée personnelle ni confidentielle.

---

## 3. Architecture cible

Application web **full-navigateur**, en un seul fichier HTML autonome
(`crm.html`) contenant la structure, le style et la logique.

**Principe clé : la couche de stockage est ISOLÉE du reste de l'application.**

L'app ne parle jamais directement au stockage. Elle passe par une interface
unique (un « adaptateur de stockage ») avec quatre opérations :

```
  load()        -> renvoie toutes les données
  save(data)    -> enregistre toutes les données
  subscribe(cb) -> notifie quand les données changent (pour le temps réel)
  meta()        -> infos de version / dernière modif (anti-conflit)
```

Derrière cette interface, on peut brancher plusieurs implémentations SANS
toucher au reste de l'app :

- **`LocalStorageAdapter`** : données dans le navigateur + export / import
  JSON manuel. Utilisé pour démarrer le projet ; reste dans le fichier comme
  secours / dev hors ligne, mais n'est plus l'adaptateur actif.
- **`SupabaseAdapter`** (actif depuis le 2026-09-09) : base PostgreSQL en
  ligne (projet Supabase perso, gratuit), Auth + Realtime natifs, RLS pour
  l'accès différencié par service (voir §4.1 et §9). Schéma versionné dans
  `supabase/schema.sql`.
- **`GoogleDriveAdapter`** : abandonné — le RDV DSI Veolia du 2026-09 a
  confirmé que l'accès à l'API Google Drive via compte pro n'est pas jouable
  en l'état. On part sur l'hébergement externe (Supabase) à la place.

> L'adaptateur actif se bascule à un seul endroit dans `crm.html`
> (`const storageAdapter = ...`), sans toucher au reste de l'app — c'est tout
> l'intérêt de cette interface.

---

## 4. Schéma de données (FIGÉ)

Trois entités : **AO**, **Tâches**, **Contacts**. Les rappels sont toujours
rattachés à l'une de ces entités (pas d'entité rappel autonome).

### 4.1 AO (appel d'offres)

Repris du Pipeline Notion existant, enrichi.

| Champ | Type | Notes |
|---|---|---|
| `id` | identifiant unique | généré automatiquement |
| `nom_projet` | texte | titre de l'AO |
| `type_client` | liste | Habitat, Collectivité, Santé, Enseignement, Tertiaire, Autre |
| `assigne_a` | multi-personnes | ajouté à l'étape 5 (affichage et filtre par personne sur les cartes Kanban, §5.2). Modifié le 2026-11-11 : tableau comme pour les tâches (`supabase/migrate_ao_assignes.sql`), soi-même coché par défaut à la création |
| `phase` | liste | voir valeurs ci-dessous |
| `type` | liste | Appel d'offres, Renouvellement, Avenant, Sollicitation directe, Proposition travaux |
| `priorite` | liste | ajouté le 2026-11-11 (`supabase/migrate_ao_priorite.sql`) : Haute, Moyenne, Basse ou vide. Colore les cartes du pipeline (liseré + pastille), et sert de filtre (volontairement aucun tri par priorité) |
| `type_marche` | multi-liste | Depuis le 2026-11-13, même liste que les prestations des contrats (§11, `PRESTATION_OPTIONS` dans crm.html) : P1, P2, P3, P5, PFI, R1, R2, CPE. Une ancienne valeur hors liste reste affichée cochée dans la fiche |
| `service` | multi-liste | ajouté le 2026-09-09 : Commerce, Travaux — pilote la visibilité par service (§9). Vide = visible par tout le monde (migration douce des AO existants). Depuis le 2026-11-13, plus de champ dans la fiche : un nouvel AO prend le service de l'onglet du pipeline (Commerce pour un avenant lancé depuis un contrat), un AO existant garde le sien ; le service est rappelé dans l'en-tête de la fiche |
| `syndic_id` | relation | ajouté le 2026-11-13 (`supabase/migrate_syndic.sql`), remplace le maître d'ouvrage : vers une entreprise « Syndic / Gestionnaire ». Champ affiché seulement si `type_client` = Habitat, vidé à l'enregistrement sinon. `maitre_ouvrage_id` reste en base (historique), plus lu ni écrit |
| `valeur_estimee` | nombre | en € depuis le 2026-11-13 (`supabase/migrate_valeur_euros.sql`, existant × 1000) ; avant : `valeur_estimee_keur` en k€, conservé en base mais plus lu ni écrit |
| `amo` | texte | assistance à maîtrise d'ouvrage |
| `concurrence` | texte | concurrents identifiés |
| `date_remise` | date | date limite de remise de l'offre |
| `date_visite` | date | visite éventuelle |
| `date_prise_effet` | date | prise d'effet du contrat |
| `duree_contrat_mois` | nombre | ajouté le 2026-11-12 (`supabase/migrate_ao_contrat.sql`) : durée du futur contrat, reprise comme durée du contrat créé quand l'AO est gagné |
| `date_entree_etude` | date | ajouté le 2026-10-07 : posée automatiquement à la première sortie de la phase "A venir", reste modifiable à la main. Alimente le plan de charge (§10) |
| `created_at` | date-heure | ajouté le 2026-11-27 (`supabase/migrate_ao_created_at.sql`, existant = date de dernière modification) : posée par la base à la création, sert au tri « plus récents d'abord » de la recherche d'AO |
| `lieu` | texte | localisation |
| `notes` | texte long | |
| `fichiers` | liste de liens | liens vers livrables (résumé de lecture, mémoire technique…) |
| `resultat` | liste | En cours, Gagné, Perdu, Abandonné |
| `motif_categorie` | liste | ajouté ultérieurement : Prix, Technique, Mauvais environnement, Autre — saisie obligatoire via pop-up quand l'AO passe en Perdu (Kanban), alimente le graphe Reporting |
| `motif` | texte | détail libre facultatif du motif de perte |
| `rappel` | rappel | date + type de déclenchement (voir §4.4) |
| `contacts_lies` | relation | vers un ou plusieurs Contacts |
| `taches_liees` | relation | vers une ou plusieurs Tâches |

**Valeurs de `phase`** (reprises du Notion, ordre du pipeline) :
`A venir` → `Étude` → `Finalisation` → `🤝 Négociation` →
`⏳ En attente de réponse` → `✅ Gagné` / `❌ Perdu` / `🚫 Abandonné`

Depuis le 2026-11-11, chaque onglet de service a ses propres colonnes
(`PIPELINE_PHASES_BY_SERVICE` dans crm.html) et `Finalisation` est supprimée
(ses AO repassent en `Étude`) :
- **Commerce** : A venir → A faire → Étude → Négociation → En attente de réponse →
  Gagné / Perdu / Abandonné
- **Travaux** : A venir → A faire → Étude → En attente de réponse → Exécution →
  Facturé / Fini (id `gagne`) / Perdu / Abandonné. Depuis le 2026-11-13,
  `Exécution` compte comme **En cours** (plus comme Gagné) : l'AO reste dans
  le plan de charge et ne devient Gagné qu'en « Facturé / Fini ». Champs
  `date_debut_exe` / `date_fin_exe` (`supabase/migrate_dates_execution.sql`),
  affichés dans la fiche pour le service Travaux ; le début est posé
  automatiquement au passage en Exécution (modifiable).
  **La contrathèque ne concerne que le Commerce** : un AO Travaux gagné
  (« Facturé / Fini ») ne propose pas de créer de contrat, et sa fiche masque
  Prestations, Prise d'effet, Durée contrat et le lien vers un contrat (un
  avenant Travaux n'a pas à être rattaché à un contrat). Les valeurs déjà
  saisies sont conservées.

Colonne `A faire` (id `a_faire`, ajoutée le 2026-11-11) entre `A venir` et
`Étude` : `A venir` = AO pas encore sortis (veille), `A faire` = travail
demandé mais pas encore démarré (avenants, sollicitations…). Comme `A venir`,
elle ne compte pas comme charge : `date_entree_etude` n'est posée qu'à la
sortie des deux, et le Reporting les exclut toutes les deux.

### 4.2 Tâches

Repris du Todo Notion existant, enrichi.

| Champ | Type | Notes |
|---|---|---|
| `id` | identifiant unique | |
| `tache` | texte | intitulé |
| `statut` | liste | Pas commencé, En cours, Terminé. Depuis la refonte ToDo du 2026-11-11, l'interface n'utilise plus qu'une case à cocher (Terminé / Pas commencé) ; « En cours » n'est plus proposé |
| `date_debut` | date | ajouté ultérieurement, facultatif : si renseignée, la tâche s'étale sur plusieurs jours dans le calendrier ToDo (barre continue) — `echeance` reste la date de fin |
| `echeance` | date | date de fin / échéance (seule date utilisée pour le tri, les rappels et les autres écrans si `date_debut` est vide) |
| `assigne_a` | multi-personnes | modifié le 2026-09-29 : tableau, pas un texte simple. Le 2026-11-11 (refonte ToDo) il avait été masqué ; **réintroduit le 2026-11-12** : cases « Assigné à » dans le formulaire (soi-même coché par défaut), pour assigner une tâche à quelqu'un d'autre (ex. le directeur qui assigne des tâches sur un AO). Au moins une personne obligatoire ; hors admin, se décocher demande confirmation (on perd l'accès, RLS §9) |
| `priorite` | liste | Normale, Haute (= flag rouge / critique) |
| `notes` | texte | retiré du formulaire le 2026-11-27 (peu utilisé) : le champ ne s'affiche plus que pour une tâche qui a déjà des notes ; colonne conservée |
| `rappel` | rappel | date + déclenchement (voir §4.4) |
| `sous_taches` | liste | ajouté le 2026-11-11 (`supabase/migrate_sous_taches.sql`) : `[{id, texte, fait}]`, simples lignes à cocher portées par la tâche |
| `ao_lie` | relation | vers l'AO parent |

### 4.3 Contacts (nouvelle entité)

| Champ | Type | Notes |
|---|---|---|
| `id` | identifiant unique | |
| `nom` | texte | |
| `fonction` | texte | rôle / poste |
| `organisme` | texte | structure (peut recouper `nom_client` d'un AO) |
| `categorie` | liste | ajouté le 2026-11-11 (`supabase/migrate_contact_categorie.sql`) : Client, Prospect, AMO / Bureau d'études, Partenaire / Sous-traitant, Fournisseur, Interne Veolia, Autre, ou vide (liste `CONTACT_CATEGORIES` dans crm.html) |
| `telephone` | texte | |
| `email` | texte | |
| `adresse` | texte | |
| `notes` | texte | |
| `rappel` | rappel | ex. « relancer le 15 » |
| `ao_lies` | relation | vers un ou plusieurs AO |

### 4.3 bis Entreprises (ajouté le 2026-11-12, `supabase/migrate_entreprises.sql`)

Référentiel unique des organismes, pour ne plus avoir de noms en champ libre
un peu partout. **Un seul rôle par entreprise** (Actia Concept = toujours
syndic, Soconer = toujours AMO / BE).

| Champ | Type | Notes |
|---|---|---|
| `id` | identifiant unique | |
| `nom` | texte | |
| `role` | liste | Syndic / Gestionnaire, AMO / BE, Partenaire / Sous-traitant, Fournisseur, Interne Veolia, Autre (`ENTREPRISE_ROLES` dans crm.html). « Maître d'ouvrage » supprimé le 2026-11-13 : les entreprises et contacts qui l'avaient sont passés sans rôle / sans catégorie |
| `notes` | texte | |

Liens : `contacts.entreprise_id`, `aos.syndic_id` (ex `maitre_ouvrage_id`), `aos.amo_id` (et
plus tard les contrats). Un contact rattaché prend le rôle de son entreprise
comme catégorie ; sans entreprise il garde sa propre `categorie`. Les
anciennes colonnes texte (`aos.amo`, `contacts.organisme`) sont conservées :
la migration a créé une entreprise par valeur distincte (variantes de
casse / accents / espaces regroupées) et rattaché AO et contacts.
Plus de lien direct contact <-> AO (2026-11-12) : la fiche AO affiche les
contacts de son syndic et de son AMO ; les colonnes
`contacts.ao_lies` / `aos.contacts_lies` restent en base mais ne sont plus
modifiées. Écran : Contacts > vue **Entreprises** (tuiles par rôle, fiche avec ses
contacts et les AO où elle intervient) ; fiche AO : listes déroulantes
« Syndic » (client Habitat uniquement) et « AMO / BE » (avec création à la volée).

### 4.3 ter Contrats — contrathèque (ajouté le 2026-11-12, `supabase/migrate_contrats.sql`)

Un contrat par affaire, **nommé comme l'affaire** (ex. « Résidence Les
Arènes »), pas comme le pouvoir adjudicateur, qui n'est qu'un lien (peut
changer).

| Champ | Type | Notes |
|---|---|---|
| `nom` | texte | nom de l'affaire |
| `type_client` | liste | ajouté le 2026-11-13 : comme pour les AO (repris de l'AO d'origine), vide possible |
| `syndic_id`, `amo_id` | relation | vers entreprises ; syndic affiché seulement si `type_client` = Habitat (remplace `maitre_ouvrage_id` le 2026-11-13) |
| `secteur` | liste | découpage de l'agence : B1, B2, B3 (reporting) |
| `prestations` | multi-liste | P1, P2, P3, P5, PFI, R1, R2, CPE |
| `statut` | liste | Actif, Terminé, Résilié |
| `date_debut`, `duree_mois`, `date_fin` | date / nombre | fin = y compris reconductions déjà prévues |
| `reconduction`, `duree_reconduction_mois` | liste / nombre | Tacite, Expresse, Non |
| `alerte_mois` | nombre | défaut 6 (12 avant le 2026-11-13, contrats existants à 12 passés à 6 par `supabase/migrate_alerte_6_mois.sql`) : la renégociation apparaît N mois avant l'échéance |
| `montant` | nombre | **CA annuel** P1/P2/P3 en € (depuis le 2026-11-16 : référence = colonne « CA P1/P2/P3 /an » de la feuille BDD ; le « CA » du Portefeuille, un autre chiffre, n'est plus importé). Affiché « CA annuel » |
| `lien` | texte | dossier Drive |
| `ao_origine_id` | relation | AO dont il est issu |
| `avenants` | liste | `[{id, date, prestations, statut, lien, notes, ao_id}]` |
| `notes` | texte | bloc-notes |

**Prochaine échéance** (calculée, `contratProchaineEcheance`) : date de fin
(ou début + durée) ; si tacite reconduction et date passée, on ajoute la
durée de reconduction jusqu'à tomber dans le futur ; échéance passée sans
moyen de la recalculer = « À vérifier ». Écran Contrathèque (liste triée
par **nom d'affaire**, filtres statut / secteur / prestation) + fiche pleine
page avec bouton Enregistrer ; les fiches entreprise listent aussi leurs
contrats. **2026-12-03 : la notion « À renégocier » et ses alertes sont
supprimées** (filtre, compteur 🔔, badges, champ « Alerte (mois avant) » de
la fiche, KPI du reporting Exploitation) ; la liste n'est plus triée par
échéance. La colonne `alerte_mois` reste en base, plus lue ni écrite.

**Liens pipeline ↔ contrathèque (2026-11-12, `supabase/migrate_ao_contrat.sql`)** :
- `aos.contrat_id` : contrat auquel se rattache un AO de type Avenant
  (obligatoire, création bloquée sans) ou Renouvellement. Choisir le
  contrat reprend son syndic / AMO si l'AO n'en a pas.
- AO passé en Gagné (barre de phases ou glisser-déposer) :
  Avenant → proposé à l'ajout dans l'historique d'avenants du contrat ;
  Renouvellement rattaché → ouvre le contrat pour mettre ses dates à jour ;
  autre AO → propose de créer le contrat, pré-rempli et **nommé comme
  l'AO** (`contratPresetFromAO`), avec `ao_origine_id`.
- Fiche contrat : liste des AO liés + « Lancer un avenant dans le
  pipeline » (AO Avenant créé en « A faire », rattaché au contrat).

**Renégociations (2026-11-12)** : le bloc « Renégociations à venir » de
l'accueil a été retiré le 2026-11-13 (illisible) ; les contrats à
renégocier restaient dans la Contrathèque (filtre supprimé le 2026-12-03,
voir plus haut). Bouton « Lancer le renouvellement » (bandeau de la fiche contrat)
qui crée l'AO « Renouvellement » en « A venir », même nom d'affaire,
rattaché au contrat, prise d'effet = lendemain de l'échéance ; tant que cet
AO est en cours, le contrat est marqué « Renouvellement en cours » et le
bouton ouvre l'AO existant. Plan de charge : section « Renégociations »
(barre de l'ouverture de l'alerte à l'échéance ; orange à lancer, bleu en
cours). Aucune colonne en base : tout est calculé.

**Import de la contrathèque (2026-11-12)** : bouton « Importer… » de
l'onglet Contrathèque. Lit dans le navigateur, sans rien envoyer avant
validation, trois CSV : export Contrathèque (obligatoire : contrats de base
« Actif » + leurs avenants), feuille Portefeuille (durées, reconductions,
date de fin, montant ; rapprochement par nom, préfixe toléré) et feuille
Commerce 2027 (renouvellements → AO « Renouvellement » rattachés au contrat,
développement → AO, colonne « A venir », % / CA projeté / commentaire en
notes). Aperçu éditable (cocher / décocher, nom de l'affaire, syndic,
statut) avec alertes : contrat remplacé par un plus récent
(importé en Terminé), doublon probable (décoché), noté résilié dans le
portefeuille, absent du portefeuille, déjà présent (décoché). Type de client proposé Habitat
pour les résidences / copropriétés (RES, SDC, ASL, RC) ; syndic à saisir
(inconnu des fichiers), créé comme entreprise « Syndic / Gestionnaire »
s'il manque. Colonnes « Type de client » et « Syndic » dans la feuille de
reprise. Jonzac Énergies Vertes exclu.
Les fichiers ne sont jamais dans le dépôt (public).

### 4.4 Rappel (mécanisme, pas une entité) — SUPPRIMÉ de l'interface le 2026-11-11

> Jamais utilisé en pratique : cloche, panneau « Rappels actifs » de l'accueil
> et champs Rappel des fiches AO / tâche / contact retirés. La colonne
> `rappel` reste en base (données existantes conservées, plus lues ni écrites).


Un rappel est un petit objet porté par un AO, une Tâche ou un Contact :

| Champ | Type | Notes |
|---|---|---|
| `date` | date | quand le rappel se déclenche |
| `declenchement` | liste | Sur date manuelle, X jours avant échéance remise, X jours avant visite, X jours avant prise d'effet |
| `jours_avant` | nombre | si déclenchement relatif à une date de l'AO |
| `message` | texte | libellé libre du rappel |
| `actif` | booléen | rappel traité ou non |

---

## 5. Fonctionnalités à construire

### 5.1 Écran d'accueil (récap)

> **Accueil par profil (2026-12-03)** : l'accueil s'adapte aux services de
> la personne (ceux du profil, + Direction pour le rôle direction, + ceux de
> ses tuiles). Indicateurs AO (AO en cours, remises ≤ 7 j) pour Commerce /
> Travaux, indicateurs demandes (demandes en cours dont en retard,
> échéances ≤ 7 j) pour Exploitation / Direction, toujours tâches ouvertes,
> « En attente » (AO en attente de réponse + demandes en attente) et
> « Sollicitations à traiter » (adressées à moi). Agenda : + échéances des
> demandes (légende limitée aux types utiles). Bloc « Sollicitations à
> traiter ». Bandeau « Mon suivi » : une ligne par service avec ses propres
> colonnes. Bouton « + AO » / « + Demande » selon le service principal.

> Refonte du 2026-11-16 : accueil **personnel** (seulement mes AO, où je suis
> assigné, et mes tâches). Bandeau d'en-tête (bonjour + date, boutons + AO /
> + Tâche / + Contact), 4 indicateurs cliquables (AO en cours + montant,
> remises à 7 jours, tâches ouvertes / en retard, AO en attente de réponse
> dont ceux à relancer après 30 j), agenda des 14 prochains jours (remises,
> visites, prises d'effet, échéances de tâches, à cocher sur place), mes
> tâches en retard / du jour avec ajout rapide, AO en attente de réponse
> triés par ancienneté, bandeau « Mon pipeline » (nombre et montant par
> phase). Pas de renégociations sur l'accueil ni dans le plan de charge
> (retirées à la demande de Mathis, emplacement à redéfinir).
- Compteurs : AO en cours, échéances < 7 jours, tâches ouvertes, AO en attente de résultat.
- Liste des échéances proches (calcul automatique des jours restants).
- Rappels actifs du jour (issus des AO, tâches, contacts).
- Points critiques : tâches en priorité Haute (flags rouges).

### 5.2 Pipeline (onglet « Suivi agence » depuis le 2026-12-03)
- Depuis le 2026-11-11 : colonnes Gagné / Perdu / Abandonné repliées par
  défaut (clic sur l'en-tête pour déplier ; on peut toujours y déposer une
  carte repliée), code couleur par priorité (voir `priorite` §4.1).
- Vue Kanban : colonnes = phases, cartes = AO.
- Glisser-déposer des cartes entre colonnes pour changer la phase.
- Sur chaque carte : nom, client, type de marché, jours restants avant remise, assigné.
- Filtres : par type de client, par type de marché, par personne.

### 5.2 bis Fiche AO (refonte 2026-11-11)
- Clic sur un AO = fiche quasi pleine page (façon Pipedrive) : nom éditable
  en en-tête, barre de phases cliquable (Gagné / Perdu / Abandonné à droite,
  pop-up motif obligatoire pour Perdu), infos clés dans une colonne à gauche,
  grand **bloc-notes libre** (champ `notes`) à droite + mes tâches liées.
- Enregistrement automatique champ par champ (pas de bouton Enregistrer) :
  seuls les champs modifiés sont envoyés, sans contrôle de version global,
  pour que deux personnes éditant des champs différents ne s'écrasent pas.
  Un nouvel AO garde un bouton « Créer l'AO ».
- 2026-11-30 : bloc « Tâches du projet » **dès la création** d'une tuile
  (tous services), avec un champ d'ajout rapide (titre + échéance, Entrée).
  Sur une nouvelle tuile, les tâches restent en brouillon et sont créées
  avec elle (assignées à soi) ; sur une tuile existante, tout de suite.
  « + Tâche détaillée » ouvre le formulaire complet. Le bloc-notes est
  réduit (2/5 de la hauteur) au profit des tâches (3/5).

### 5.3 ToDo (deux niveaux)

Refonte du 2026-11-11 : vue **Liste** par défaut (tâches groupées En retard /
Aujourd'hui / Demain / 7 prochains jours / Plus tard / Sans échéance, puis
Terminées), case à cocher seule, sous-tâches ajoutables directement dans la
liste, champ d'ajout rapide (titre + échéance). Bouton pour basculer en vue
**Calendrier** (le calendrier mensuel existant). Plus de statut.

Formulaire de tâche (2026-11-27) : le champ « AO lié » est une **recherche**
(plus une liste déroulante, qui débordait du formulaire) : AO les plus
récents d'abord (`created_at`), chaque mot tapé doit se retrouver dans le
nom, le lieu, le syndic, l'AMO, le type de client, le service ou la phase,
sans accents ; flèches + Entrée au clavier, ✕ pour délier. Le filtre AO de
la ToDo suit le même ordre.

Tâches assignables (réintroduit le 2026-11-12) : filtre « Mes tâches »
(défaut, = celles où je suis dans `assigne_a`, y compris celles qu'on m'a
assignées) / « Tâches de X » / « Toutes les tâches » (toutes pour l'admin,
celles partagées avec moi sinon, RLS oblige). Avec « Tâches de X » choisi,
l'ajout rapide et le formulaire assignent par défaut soi-même + X. Chaque
tâche partagée affiche « 👥 avec X » (ou « 👥 X » si je n'y suis pas). L'accueil
reste sur « mes tâches ». Une tâche sans assigné n'est plus comptée comme
« mienne » : elle apparaît dans « Non assignées » (option du filtre), dans
« Toutes les tâches », et avec la mention « 👤 Non assignée ».

La fiche AO affiche **toutes les tâches du projet** (section « Tâches du
projet »), quel que soit l'assigné, avec la mention des assignés.

- Tâches rattachées à leur AO (visibles sur la fiche AO).
- Vue globale transversale, filtrable par personne, triée par échéance et priorité.
- Tâches en priorité Haute remontées en tête avec flag rouge.
- Cases à cocher pour marquer terminé.

### 5.4 Contacts
- Refonte du 2026-11-11 : une seule barre de recherche sur tous les champs
  (nom, organisme, fonction, téléphone, email, notes, nom des AO liés),
  insensible aux accents, chaque mot tapé devant apparaître quelque part ;
  accueil de l'annuaire = uniquement les catégories en tuiles (avec
  compteur) ; un clic ouvre la liste de la catégorie, avec des pastilles pour
  passer d'une catégorie à l'autre et « ← Catégories » pour revenir. Taper
  dans la recherche affiche directement les résultats, toutes catégories.
- Annuaire simple : liste + fiche détail.
- Lien vers les AO associés.
- Possibilité de poser un rappel de relance sur un contact.

### 5.5 Reporting

> Depuis le 2026-11-16, trois onglets :
> - **Commerce** / **Travaux** : les KPI des AO du service (taux de
>   réussite, montant gagné / signé, pipeline en cours, déposés, type de
>   client, motifs de perte, évolution mensuelle ; filtre par année). Un AO
>   sans service compte dans les deux. Travaux affiche en plus « En
>   exécution » et « Facturé / Fini » (montant et nombre de chantiers).
> - **Exploitation** : portefeuille de la contrathèque (contrats actifs) :
>   nombre, volume d'affaires (somme des montants), montant moyen,
>   échéances de l'année, à renégocier ; répartitions par secteur, type de
>   client, BE / AMO, année d'échéance ; top 10 des contrats.
- Taux de réussite global (gagnés / déposés).
- Montant total gagné.
- Répartition par type de marché.
- Répartition / taux de réussite par type de client.
- Évolution dans le temps (par mois).

### 5.6 Moteur de rappels — supprimé le 2026-11-11 (voir §4.4)
- Au chargement de l'app : calcule quels rappels sont actifs (date atteinte,
  ou échéance AO dans X jours).
- Affiche une cloche de notifications avec le nombre de rappels actifs.
- Les rappels s'affichent aussi dans l'écran d'accueil.
- Un rappel peut être marqué comme traité.

---

## 6. Garde-fous techniques (à imposer)

- **Aucune dépendance à un service payant.** Tout doit tourner gratuitement.
- **Aucun stockage navigateur pour l'état applicatif hors adaptateur.** Toutes les
  données passent par l'adaptateur de stockage (§3), jamais en dur ailleurs.
- **Écriture sûre.** Quand on branchera Drive : écriture atomique du JSON
  (fichier temporaire puis renommage), jamais d'écriture partielle.
- **Anti-conflit à deux.** Chaque enregistrement (AO / tâche / contact) porte un
  `last_modified` et un `modified_by`. Avant d'écraser, vérifier qu'un autre
  n'a pas modifié entre-temps ; sinon recharger et signaler.
- **Verrouillage au niveau de l'enregistrement, pas du fichier global.** Éditer
  l'AO A et l'AO B en même temps ne doit jamais créer de conflit.
- **Sauvegarde.** Prévoir un export JSON complet manuel à tout moment (filet de
  sécurité, et mécanisme de partage en phase LocalStorage).
  > Boutons Exporter / Importer (JSON complet) de l'en-tête retirés le
  > 2026-11-16 à la demande de Mathis : les données vivent dans Supabase. Il
  > reste des exports CSV ciblés (pipeline, Contacts > « Exporter CSV » :
  > personnes ou entreprises affichées).
- **Compatible Chromebook.** HTML/CSS/JS standard, aucune API non supportée par
  ChromeOS, aucune install requise.

---

## 7. Ordre de construction suggéré

1. Structure du fichier `crm.html` + interface de l'adaptateur de stockage.
2. `LocalStorageAdapter` + export / import JSON.
3. Modèle de données (AO, Tâches, Contacts) selon le §4.
4. Écran d'accueil (récap).
5. Pipeline Kanban avec glisser-déposer.
6. ToDo (globale + par AO).
7. Contacts.
8. Moteur de rappels + cloche de notifications.
9. Reporting.
10. **Fait (2026-09-09)** : `SupabaseAdapter` branché à la place du
    `LocalStorageAdapter`, sans modification du reste de l'app. Gestion des
    utilisateurs (Supabase Auth) et accès différenciés par service (RLS) mis
    en place en même temps — voir §9.

---

## 8. Historique de la décision d'hébergement

- La DSI Veolia (demande ServiceNow « VED - Demande Data ») a confirmé lors
  du RDV de début septembre 2026 que l'accès à l'API Google Drive via compte
  pro n'est pas jouable en l'état.
- Décision (2026-09-09) : abandon de la piste `GoogleDriveAdapter`, passage
  direct sur `SupabaseAdapter` (hébergement externe, compte perso gratuit).
- `LocalStorageAdapter` reste dans `crm.html` comme secours / dev hors ligne,
  mais n'est plus l'adaptateur utilisé en usage courant.

---

## 9. Utilisateurs et accès différenciés (ajouté le 2026-09-09)

L'équipe dépasse les 2 personnes historiques (5-6 personnes visées). La
gestion des comptes s'appuie sur **Supabase Auth** ; les accès sont
différenciés par **rôle** et par **service**, imposés côté serveur (RLS
Postgres, `supabase/schema.sql`), pas seulement côté interface.

- **Comptes** : créés par l'admin depuis le Dashboard Supabase
  (Authentication → Add user), avec un mot de passe temporaire défini
  directement (pas d'email d'invitation : le mailer par défaut Supabase est
  trop limité en gratuit). Un trigger crée automatiquement la ligne
  `profiles` correspondante ; l'admin complète ensuite `role` et `service`
  via le Table Editor (ou `supabase/seed_team.sql` pour plusieurs comptes
  d'un coup). Chacun peut ensuite changer son mot de passe lui-même depuis
  l'app (bouton « Mot de passe » dans le header, sans email non plus).
- **`profiles`** (nouvelle table, hors schéma JSON du §4) : `display_name`,
  `role` (`admin` | `user`), `service` (multi-valeurs, ex. Commerce/Travaux).
- **Rôle `admin`** : voit et modifie tout, sans restriction.
- **Rôle `user`** : accès filtré par service.
  - **AO** : visible si son champ `service` (§4.1) recoupe le/les service(s)
    du profil, ou si `service` est vide (AO pas encore taggé — visible par
    tous par défaut).
  - **Tâches** : **personnelles par défaut, partageables** — visibles par
    toute personne présente dans `assigne_a` (tableau, comparé au
    `display_name` du profil) et par l'admin. Depuis le 2026-11-12
    (`supabase/migrate_taches_par_ao.sql`), une tâche liée à un AO est aussi
    visible et modifiable par toute personne qui voit cet AO (assignée à
    quelqu'un d'autre ou à personne) ; une tâche sans AO reste personnelle. À la création, `assigne_a` est
    automatiquement initialisé avec soi-même ; cocher d'autres personnes dans
    le formulaire partage la tâche avec elles (elles peuvent alors la voir et
    la modifier). La liste des personnes assignables (`ASSIGNE_OPTIONS` dans
    crm.html) est chargée dynamiquement depuis `profiles`, plus besoin de la
    maintenir à la main.
  - **Contacts** : aucun filtrage, visibles par tout le monde (à revoir plus
    tard si besoin).
- La vérification d'accès est faite à la fois par les policies RLS des
  tables (accès direct à l'API) et, en écriture, explicitement dans la
  fonction `save_crm_data` (voir commentaires dans `supabase/schema.sql`).

---

### 9 bis. Refonte des rôles (2026-11-27, `supabase/migrate_roles.sql`)

Deux axes séparés : le **rôle** (ce qu'on a le droit de faire) et le
**service** (ce qui nous concerne : Commerce, Travaux, bientôt Exploitation).

| Rôle | Voit | Écrit |
|---|---|---|
| `admin` (Mathis) | tout + gestion des comptes | oui |
| `direction` (Aingel) | tout, tous services | oui |
| `membre` (ex `user`) | son ou ses services (`profiles.service`) | ce qu'il voit |
| `visiteur` (autres agences Veolia) | tout, sauf tâches personnelles | **non** |

- **Lecture seule imposée côté serveur** : `can_write()` dans toutes les
  policies d'écriture, et `save_crm_data` lève une erreur pour un visiteur.
  L'interface masque en plus boutons, glisser-déposer et champs (classe
  `body.read-only`, bandeau jaune), et `mutateData` refuse d'écrire.
- **Tâches** : plus de passe-droit admin. Chacun voit ses tâches et celles
  des AO qu'il voit ; les tâches personnelles (sans AO) des autres restent
  privées, direction et admin compris. Les visiteurs n'ont pas d'écran ToDo.
- **Écrans** : plan de charge seulement pour qui a Commerce ou Travaux
  (ou voit tout) ; onglet Reporting « Exploitation » pour le service
  Exploitation (ou qui voit tout) ; Contrathèque, Contacts : tout le monde.
  Contacts, entreprises et contrats restent communs à tous.
- **« Voir comme… »** (admin, menu de l'en-tête) : aperçu Direction /
  Visiteur / membre d'un service, données filtrées comme le ferait le
  serveur, toujours en lecture seule (tes droits réels ne changent pas).
- Les visiteurs n'apparaissent pas dans les listes d'assignés.
- Créer un visiteur : Authentication → Add user (cocher « Auto Confirm
  User »), puis `update public.profiles set role = 'visiteur', display_name
  = 'Visiteur' where id = (select id from auth.users where email = '…');`.
  Ne jamais mettre de mot de passe dans le dépôt (public).

### 9 ter. Service Exploitation (2026-11-27, `supabase/migrate_exploitation.sql`)

Une **demande client** est une ligne `aos` avec `service = {Exploitation}`
(même mécanique que les AO : fiche, tâches liées, assignés, droits par
service), toujours **rattachée à un contrat** de la contrathèque
(`contrat_id`, création bloquée sans).
- Colonnes : Nouvelle demande → En cours → En attente (client / interne) →
  Traitée / Sans suite (ids `demande_*`, `EXPLOITATION_PHASES`). Les deux
  dernières sont repliables et donnent les résultats propres « Traitée » /
  « Sans suite » : une demande ne compte jamais comme AO gagné / perdu.
- Types (`aos.type`, `DEMANDE_TYPE_OPTIONS`) : Réclamation, Dépannage /
  Intervention, Demande de devis, Question contractuelle, Autre.
- Champs : `date_demande` (du jour par défaut), `date_echeance` (souhaitée,
  pilote le badge de jours restants), `demandeur_id` (contact ; ceux des
  entreprises du contrat proposés en premier). Masqués : type de client,
  syndic, valeur, AMO, concurrence, prestations, dates d'AO, résultat.
  Contacts de la fiche = ceux du syndic / AMO du contrat.
- Pas de plan de charge ni d'onglet KPI d'AO (Reporting : onglet
  Exploitation = portefeuille de contrats). Les AO sans service
  n'apparaissent pas dans le pipeline Exploitation.
- Membres Exploitation : `profiles.service = {Exploitation}`.

### 9 ter bis. Onglet Direction (2026-12-03)

Sous-onglet « Direction » du Suivi agence (comme Commerce / Travaux /
Exploitation ; **en premier et ouvert par défaut pour le rôle direction**,
en dernier pour les autres) : pipeline
des **demandes de la direction** sur les sujets de l'agence. Même mécanique
que les demandes Exploitation (`aos` avec `service = {Direction}`,
`DEMANDE_SERVICE_CONFIG` dans crm.html) :
- Colonnes : Nouvelle demande → En cours → En attente → Terminée /
  Abandonnée (ids `direction_*`, résultats propres « Terminée » /
  « Abandonnée »).
- Types : Demande d'information, Analyse / étude, Action à mener, Point de
  suivi, Autre. Contrat facultatif, pas de demandeur client ; champs d'AO
  masqués comme pour l'Exploitation.
- Visible par admin / direction / visiteur et les membres ayant le service
  Direction ; absent du Suivi agence, du plan de charge et du reporting.
- « Direction » est un service sollicitable dans « Qui travaille
  dessus ? » (destinataires : rôle direction + service Direction), et la
  direction sollicite les autres services de la même façon.
- Aucune migration : `service` est un texte libre.

### 9 quater. Passerelle entre services : sollicitations (2026-11-28, `supabase/migrate_sollicitations.sql`)

Depuis n'importe quelle tuile (AO ou demande Exploitation), bouton
« 📨 Solliciter un service » dans l'en-tête de la fiche (déplacé le
2026-11-30, il était en bas de la colonne de gauche) : service cible, objet,
message. Table `sollicitations` (source_ao_id + source_nom figé, contrat_id,
from_service, to_service, objet, message, statut En attente / Acceptée /
Refusée / Annulée, reponse, created_by, traitee_par / traitee_le,
ao_cree_id).
- **Notification** : bouton 📨 de l'en-tête avec le nombre de sollicitations
  en attente pour mon / mes services (temps réel) ; liste Reçues / Envoyées.
- **Tout le service cible** la voit ; le premier qui **accepte** choisit le
  type et le nom : une tuile est créée dans son pipeline (« A faire », ou
  « Nouvelle demande » pour l'Exploitation), assignée à lui, rattachée au
  même contrat, message en bloc-notes ; il est ouvert dessus. **Refuser**
  demande un motif ; l'auteur peut **annuler** tant que c'est en attente.
  Double traitement impossible (contrôle sur données fraîches).
- Visibilité (RLS `sollicitation_visible`) : les deux services concernés,
  l'auteur, et qui voit tout. Le service cible ne voit pas forcément la
  tuile d'origine (d'où `source_nom`).
- Fiche AO : bloc « Sollicitations » (envoyées depuis la tuile, avec leur
  statut, et « Issue d'une sollicitation de… » sur la tuile créée).
- **Bloc-notes partagé** (2026-11-30, `supabase/migrate_notes_partagees.sql`) :
  les deux tuiles d'une sollicitation acceptée ont le **même bloc-notes**.
  À l'acceptation, les deux textes sont fusionnés (origine puis tuile
  créée) ; ensuite toute modification est recopiée par trigger côté base
  (`sync_notes_partagees`, SECURITY DEFINER), sans que chaque service voie
  la tuile de l'autre (choix de Mathis : pas de visibilité croisée).
  Édition simultanée des deux côtés : le dernier enregistrement l'emporte.
  La fiche l'indique (« 🔗 Bloc-notes partagé avec … »).
- **« Qui travaille dessus ? »** (2026-12-03, `supabase/migrate_solli_destinataires.sql`) :
  un seul bloc en haut de la fiche remplace les cases « Assignés » et le
  bouton « Solliciter ». Personnes du service de la tuile = assignés
  (comme avant, limité aux gens de ce service). Autres services : cocher =
  ouvrir la fenêtre de sollicitation (destinataires + objet + message) ;
  l'état s'affiche à côté (⏳ en attente → destinataires, ✅ acceptée par…,
  ❌ refusée : motif) ; décocher une sollicitation en attente l'annule.
  Utilisable dès la création de la tuile (envoyée avec « Créer l'AO »).
- **Destinataires** (`sollicitations.destinataires`) : une ou plusieurs
  personnes du service cible (vide = tout le service). Seules elles sont
  notifiées (📨) et la voient par défaut dans « Reçues » (case pour voir
  celles des collègues). **Réaffecter** : changer les destinataires tant
  que c'est en attente (depuis la fiche ou la liste) ; après acceptation,
  le service cible réaffecte sa propre tuile (ses assignés).
- Pas encore : fil de discussion façon chat (prévu plus tard).

### 9 quinquies. Agenda commun Google Agenda (2026-12-03)

Abonnement iCal, sans API Google (la DSI l'avait refusée pour Drive) :
Google Agenda → « Autres agendas » → « À partir de l'URL » (testé OK sur
un compte Veolia). Contenu (choix de Mathis) : **remises d'offre et visites
des AO en cours**, agenda **commun** à l'équipe (option `&service=Commerce`
/ `Travaux`). Événements sur la journée, titre « Remise – Nom (Service) »,
assignés et lieu en description. Google rafraîchit à son rythme (souvent
plusieurs heures) ; lecture seule.
- Fonction Supabase `supabase/functions/agenda/index.ts` (Deno), déployée
  **sous le nom `calendar`** (URL `…/functions/v1/calendar`),
  depuis le Dashboard (Edge Functions → Via Editor), **« Enforce JWT
  Verification » décoché** (Google n'envoie pas d'en-tête). Lit la base avec
  la clé service_role fournie automatiquement.
- Jeton secret dans `agenda_config` (`supabase/migrate_agenda.sql`) :
  lisible par l'équipe (pas les visiteurs), régénérable par l'admin.
- App : bouton « 📅 Agenda » de l'en-tête (adresses à copier + marche à
  suivre ; « Régénérer les adresses » pour l'admin).

### 9 sexies. Secteurs des comptes (2026-12-21, `supabase/migrate_secteurs.sql`)

Pour étendre l'Exploitation aux secteurs de l'agence : `profiles.secteur`
(B1, B2, B3… un ou plusieurs ; **vide = pas de restriction**), protégé comme
le rôle et le service (un utilisateur ne peut pas changer le sien).
- **Ne restreint que le suivi d'exploitation** : un membre qui a des
  secteurs ne voit que les demandes Exploitation dont le **contrat** est dans
  un de ses secteurs, ainsi que leurs tâches et les sollicitations
  Exploitation correspondantes. Contrat absent ou sans secteur : visible par
  tous. Imposé côté serveur (`ao_secteur_ok`, `sollicitation_secteur_ok`,
  policies `aos_*`, `tache_visible`, `save_crm_data`).
- **Contrathèque visible en entier**, avec le filtre Secteur présélectionné
  sur le secteur du compte quand il n'en a qu'un. AO Commerce / Travaux,
  contacts, entreprises, reporting : inchangés. Admin, direction, visiteur
  voient tout.
- Le secteur s'affiche à côté du nom dans l'en-tête ; « Voir comme » propose
  « membre Exploitation B1 / B2 / B3 ».
- **Pipeline Exploitation par secteur** (2026-12-23) : sous l'onglet
  Exploitation du Suivi agence, boutons « Tous les secteurs · B1 · B2 · B3 »
  (+ « Sans secteur » s'il y en a), avec le nombre de demandes en cours.
  Secteur d'une demande = celui de son contrat. Bascule pour qui n'est pas
  limité (direction, admin, visiteur, membre sans secteur ; « Tous » par
  défaut) et pour un membre à plusieurs secteurs (entre les siens) ; un
  membre limité à un seul secteur voit juste « Secteur B1 ». En vue « Tous »,
  une pastille rappelle le secteur sur chaque carte.
- Donner un secteur : `update public.profiles set secteur = '{B1}' where
  display_name = 'Prénom';` (plusieurs : `'{B1,B2}'`, retirer : `'{}'`).

## 10. Plan de charge (ajouté le 2026-10-07)

Nouvel écran "Plan de charge" (nav principale) : un Gantt horizontal par
service (Commerce / Travaux), une barre par AO `En cours` dont
`date_entree_etude` ET `date_remise` sont renseignées (voir §4.1). Fenêtre
glissante d'environ un an (2 mois passés → 10 mois à venir) ; chaque service
a ses propres lanes (algorithme glouton déjà utilisé pour les tâches
multi-jours du calendrier ToDo) pour éviter que des AO qui se chevauchent
dans le temps se superposent visuellement. Un AO sans `date_entree_etude`
n'apparaît pas sur le Gantt tant qu'elle n'est pas renseignée.

**Refonte du 2026-11-11** : le Gantt à barres libres est remplacé par un
tableau par service, plus lisible. Une ligne par AO (nom, date de remise,
assignés et liseré de priorité dans une colonne à gauche), une colonne par
semaine (numéros ISO, regroupés par mois) sur la même fenêtre glissante
(2 mois passés → 10 à venir). Les cases sont remplies de la semaine d'entrée
en étude à celle de la remise (case finale plus foncée), la semaine en cours
est surlignée en rouge. Les colonnes se partagent la largeur de l'écran :
toute la fenêtre est visible sans défilement horizontal. Lignes triées par
date de remise ; les AO en cours sans les deux dates sont comptés sous le
tableau.

**Exécution Travaux (2026-11-13)** : sur la même ligne que l'étude, la
période d'exécution (`date_debut_exe` → `date_fin_exe`) est remplie d'une
autre couleur (violet, légende sous le tableau Travaux). Une ligne s'affiche
dès qu'une des deux périodes est complète ; une exécution sans date de fin
n'est pas tracée. Lignes triées par fin de la première période.

## 11. Travail futur demandé, pas commencé

**Contrathèque (en cours, validé le 2026-11-12)** — remplace l'idée
d'« onglet Client ». Ordre : 1. entreprises (fait) ; 2. table + onglet
Contrathèque (fait) (nom de l'affaire en premier, syndic / AMO en
champs) ; 3. AO gagné → contrat (titre de l'AO conservé), AO Avenant
rattaché obligatoirement à un contrat (fait) ; 4. renégociations (alerte 6 mois (12 jusqu'au 2026-11-13)
avant échéance par défaut, prochaine échéance recalculée pour les tacites
reconductions, AO de renouvellement en un clic, lignes dans le plan de
charge — fait) ; 5. import CSV dans l'app (contrathèque + portefeuille + feuille
Commerce 2027), jamais de données dans le dépôt (public) — fait. Secteurs
B1/B2/B3 = découpage de l'agence, champ des contrats pour le reporting.
Jonzac Énergies Vertes reste hors import.

Lors du même retour (2026-10-07), deux autres besoins ont été exprimés mais
mis en attente par Mathis ("dans un premier temps" = plan de charge
d'abord) :
- **Onglet Client** : suivi des infos/échéances du contrat en cours, lié au
  Pipeline (probablement : un AO Gagné devient un client suivi dans le
  temps). Aucune spécification détaillée encore donnée.
- **Onglet Prospection froide** : suivi des partenaires/futurs clients
  démarchés, en amont d'un AO formel. Aucune spécification détaillée encore
  donnée.
