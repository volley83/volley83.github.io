-- =====================================================================
--  Formations du Comité du Var (commencé le 30/11/2026, pas encore en ligne)
--
--  2 thèmes, 4 formations (chacune peut avoir plusieurs sessions par saison) :
--  - Entraîneurs : DRE 1 – Certificat d'Animateur Volley (dre1) ;
--                  DRE 2 – Module 2 « Accueil et formation des jeunes » (dre2)
--  - Officiels   : Arbitre départemental et arbitre jeune (arbitre) ;
--                  Marqueur officiel (marqueur, 2 sessions par saison)
--
--  Inscription en ligne (remplace les Google Forms), espace Comité (liste,
--  colonnes à compléter à la main, export Excel, paiement HelloAsso coché à la
--  main, bouton « Facturer la formation »), accès « responsable » en simple
--  consultation des inscrits des formations d'officiels.
--  Facturation (formation prise en charge par le club) :
--   - club du Var : une ligne par stagiaire dans le bordereau brouillon de la
--     saison (créé s'il n'y en a pas), source « formation:<id> » ;
--   - club hors Var : une facture « hors clubs » (fac_factures) par club.
--
--  À lancer dans Supabase › SQL Editor (coller tout › Run), après les scripts
--  facturation et espace club. Relançable sans risque.
-- =====================================================================

create table if not exists frm_formations (
  id               bigint generated always as identity primary key,
  saison           text not null,                 -- 2026-2027
  type             text not null check (type in ('dre1', 'dre2', 'arbitre', 'marqueur')),
  titre            text not null,                 -- « Formation de marqueur officiel – 1re session »
  session          text,                          -- « Session 1 – septembre » (facultatif)
  description      text,                          -- présentation (texte, lignes « * » = puces)
  dates            text,                          -- dates et lieux (texte libre)
  jours_choix      text[] not null default '{}',  -- journée(s) au choix proposée(s) à l'inscription
  date_debut       date,                          -- 1re date de la formation (facturation, tri)
  date_limite      date,                          -- dernier jour d'inscription
  prix             numeric(8,2) not null default 0,
  places           int,                           -- maximum (facultatif)
  min_inscrits     int,                           -- en dessous, la formation ne démarre pas (affiché)
  helloasso_url    text,                          -- paiement des stagiaires dont le club ne prend pas en charge
  presentation_url text,                          -- PDF de présentation
  ouvert           boolean not null default true, -- inscriptions ouvertes
  visible          boolean not null default true, -- affichée sur la page publique
  facture_le       timestamptz,
  created_at       timestamptz not null default now()
);
-- « Formation en cours · inscriptions closes » (demande du 01/12/2026) ; à l'ajout de la colonne, DRE 1, DRE 2 et arbitre 2026-2027 passent en cours
do $$ begin
  if not exists (select 1 from information_schema.columns where table_name = 'frm_formations' and column_name = 'en_cours') then
    alter table frm_formations add column en_cours boolean not null default false;
    update frm_formations set en_cours = true, ouvert = false where saison = '2026-2027' and type in ('dre1', 'dre2', 'arbitre');
  end if;
end $$;

create table if not exists frm_inscriptions (
  id              bigint generated always as identity primary key,
  formation_id    bigint not null references frm_formations(id) on delete cascade,
  nom             text not null,
  prenom          text not null,
  date_naissance  date,
  licence         text,
  email           text,
  telephone       text,
  club_code       text,                          -- sigle d'un club du Var (fac_clubs) ; null = hors Var
  club_nom        text,                          -- nom du club (hors Var : saisi par la personne)
  club_adresse    text,                          -- hors Var : adresse de facturation du club
  club_email      text,                          -- hors Var : mail de facturation du club
  prise_en_charge boolean not null default false,-- formation payée par le club (facturé directement)
  taille          text,                          -- polo (marqueur) ou tee-shirt (entraîneurs)
  coupe           text,                          -- marqueur : 'unisexe' ou 'femme'
  jour_choisi     text,                          -- journée au choix
  commentaire     text,
  -- à compléter par le Comité
  licence_arb     text,                          -- OUI / NON
  marqueur        text,                          -- arbitre : NON / OUI / OUI -V3
  notes           text,
  paye            boolean not null default false,-- payé sur HelloAsso (coché à la main)
  paye_le         date,
  annule          boolean not null default false,
  facture         text,                          -- « Bordereau n° 3 » / « Facture n° 12 »
  created_at      timestamptz not null default now()
);
create index if not exists frm_inscriptions_f on frm_inscriptions(formation_id);
-- Personne qui remplit le formulaire (souvent un responsable du club ; question des Google Forms)
alter table frm_inscriptions add column if not exists inscrit_par text;
alter table frm_inscriptions add column if not exists inscrit_par_email text;
-- Entraîneurs (DRE) : questions des Google Forms
alter table frm_inscriptions add column if not exists equipes text;      -- équipe(s) entraînée(s) dans la saison
alter table frm_inscriptions add column if not exists experience text;   -- nombre de saisons d'encadrement (et catégories)
-- Présence (demande du 11/12/2026) : present / present_nf (présent non facturé, cas particuliers) /
--   absent_nj (absent non excusé, facturé comme présent) / absent_exc (absent excusé, non facturé)
alter table frm_inscriptions add column if not exists presence text;
alter table frm_inscriptions drop constraint if exists frm_inscriptions_presence_check;
alter table frm_inscriptions add constraint frm_inscriptions_presence_check check (presence in ('present', 'present_nf', 'absent_nj', 'absent_exc'));
-- Nombre de stagiaires saisi à la main (formations sans inscription en ligne) : taux de réponse du questionnaire
alter table frm_formations add column if not exists nb_stagiaires int;

alter table frm_formations   enable row level security;
alter table frm_inscriptions enable row level security;
revoke all on frm_formations, frm_inscriptions from anon, authenticated;

-- ---------- Outils ----------
create or replace function frm_is_admin(pwd text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from private_config where key = 'admin_password' and value = pwd);
$$;
-- Responsable des formations d'officiels : accès personnel (rôle frm_officiels, sql/acces/supabase-acces.sql)
create or replace function frm_is_resp(pwd text) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare ok boolean := false;
begin
  if to_regprocedure('acc_a_role(text,text)') is not null then
    execute 'select acc_a_role($1, ''frm_officiels'')' into ok using pwd;
  end if;
  return coalesce(ok, false);
end $$;
create or replace function frm_libelle(t text) returns text
language sql immutable as $$
  select case t when 'dre1' then 'DRE 1 – Certificat d''Animateur Volley' when 'dre2' then 'DRE 2 – Module 2 « Accueil et formation des jeunes »'
    when 'arbitre' then 'Arbitre départemental et arbitre jeune' when 'marqueur' then 'Marqueur officiel' else t end;
$$;
create or replace function frm_theme(t text) returns text
language sql immutable as $$ select case when t in ('dre1', 'dre2') then 'entraineurs' else 'officiels' end; $$;

create or replace function frm_formation_json(f frm_formations, avec_nb boolean) returns jsonb
language sql stable security definer set search_path = public as $$
  select to_jsonb(f) || jsonb_build_object('theme', frm_theme(f.type), 'libelle', frm_libelle(f.type))
    || case when avec_nb then jsonb_build_object('inscrits', (select count(*) from frm_inscriptions i where i.formation_id = f.id and not i.annule)) else '{}'::jsonb end;
$$;

-- ---------- Public ----------
create or replace function frm_public() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'formations', (select coalesce(jsonb_agg(frm_formation_json(f, true) - 'facture_le' order by f.date_debut nulls last, f.id), '[]')
                     from frm_formations f where f.visible
                      -- toutes les formations visibles de la saison en cours (même commencées ou presque terminées, demande de Clément du 30/11)
                      and f.saison >= case when extract(month from current_date) >= 8 then extract(year from current_date)::int || '-' || (extract(year from current_date)::int + 1)
                                           else (extract(year from current_date)::int - 1) || '-' || extract(year from current_date)::int end),
    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'nom', nom) order by nom), '[]') from fac_clubs where actif and code <> 'GSD'));
$$;

-- p = {formation_id, nom, prenom, date_naissance, licence, email, telephone, club_code | (club_nom, club_adresse, club_email),
--      prise_en_charge, taille, coupe, jour_choisi, commentaire, inscrit_par, inscrit_par_email}
create or replace function frm_inscrire(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare f frm_formations; v_id bigint; cc text := nullif(upper(trim(p->>'club_code')), ''); cn text; pec boolean := coalesce((p->>'prise_en_charge')::boolean, false); t text;
begin
  select * into f from frm_formations where id = nullif(p->>'formation_id', '')::bigint and visible;
  if f.id is null then raise exception 'Formation inconnue'; end if;
  if not f.ouvert or (f.date_limite is not null and current_date > f.date_limite) then raise exception 'Les inscriptions à cette formation sont closes'; end if;
  if f.places is not null and (select count(*) from frm_inscriptions where formation_id = f.id and not annule) >= f.places then raise exception 'Cette formation est complète'; end if;
  if coalesce(trim(p->>'nom'), '') = '' or coalesce(trim(p->>'prenom'), '') = '' then raise exception 'Indiquez le nom et le prénom'; end if;
  -- officiels : date de naissance et licence ; entraîneurs : équipes entraînées et expérience (questions des Google Forms)
  if f.type in ('arbitre', 'marqueur') and nullif(p->>'date_naissance', '') is null then raise exception 'Indiquez la date de naissance'; end if;
  if f.type in ('arbitre', 'marqueur') and coalesce(trim(p->>'licence'), '') = '' then raise exception 'Indiquez le numéro de licence'; end if;
  if f.type in ('dre1', 'dre2') and (coalesce(trim(p->>'equipes'), '') = '' or coalesce(trim(p->>'experience'), '') = '') then
    raise exception 'Indiquez les équipes entraînées et le nombre de saisons d''encadrement'; end if;
  if coalesce(trim(p->>'email'), '') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Adresse mail invalide'; end if;
  if coalesce(trim(p->>'telephone'), '') = '' then raise exception 'Indiquez un numéro de téléphone'; end if;
  if coalesce(trim(p->>'inscrit_par'), '') = '' then raise exception 'Indiquez le nom de la personne qui remplit le formulaire'; end if;
  if coalesce(trim(p->>'inscrit_par_email'), '') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Adresse mail de la personne qui remplit le formulaire invalide'; end if;
  if cc is not null then
    select nom into cn from fac_clubs where code = cc and actif;
    if cn is null then raise exception 'Club inconnu'; end if;
  else
    cn := nullif(trim(p->>'club_nom'), '');
    if cn is null then raise exception 'Indiquez le nom de votre club'; end if;
    if pec and (coalesce(trim(p->>'club_adresse'), '') = '' or coalesce(trim(p->>'club_email'), '') = '') then
      raise exception 'Formation prise en charge par le club : indiquez l''adresse et le mail de facturation du club'; end if;
  end if;
  if f.type in ('marqueur', 'dre1', 'dre2') and coalesce(trim(p->>'taille'), '') = '' then raise exception 'Indiquez la taille'; end if;
  if cardinality(f.jours_choix) > 0 and coalesce(trim(p->>'jour_choisi'), '') = '' then raise exception 'Choisissez la journée'; end if;
  if exists (select 1 from frm_inscriptions where formation_id = f.id and not annule and lower(nom) = lower(trim(p->>'nom'))
              and lower(prenom) = lower(trim(p->>'prenom')) and date_naissance is not distinct from nullif(p->>'date_naissance', '')::date) then
    raise exception 'Cette personne est déjà inscrite à cette formation'; end if;
  if (select count(*) from frm_inscriptions where created_at > now() - interval '1 hour') > 60 then raise exception 'Trop d''inscriptions en peu de temps : réessayez plus tard'; end if;

  insert into frm_inscriptions (formation_id, nom, prenom, date_naissance, licence, email, telephone, club_code, club_nom, club_adresse, club_email,
                                prise_en_charge, taille, coupe, jour_choisi, commentaire, inscrit_par, inscrit_par_email, equipes, experience)
  values (f.id, upper(trim(p->>'nom')), initcap(lower(trim(p->>'prenom'))), nullif(p->>'date_naissance', '')::date, nullif(left(trim(p->>'licence'), 20), ''),
          lower(trim(p->>'email')), left(trim(p->>'telephone'), 20), cc, left(cn, 120),
          case when cc is null then nullif(left(trim(p->>'club_adresse'), 300), '') end, case when cc is null then nullif(lower(left(trim(p->>'club_email'), 120)), '') end,
          pec, nullif(left(trim(p->>'taille'), 10), ''), nullif(p->>'coupe', ''), nullif(left(trim(p->>'jour_choisi'), 120), ''), nullif(left(trim(p->>'commentaire'), 1000), ''),
          left(trim(p->>'inscrit_par'), 120), lower(left(trim(p->>'inscrit_par_email'), 120)),
          nullif(left(trim(p->>'equipes'), 1000), ''), nullif(left(trim(p->>'experience'), 300), ''))
  returning id into v_id;

  -- Confirmation par mail (file des mails automatiques, si elle est installée)
  if to_regclass('public.mail_file') is not null and to_regprocedure('mod_html(text)') is not null then
    t := 'Bonjour ' || initcap(lower(trim(p->>'prenom'))) || E',\n\nVotre inscription à la formation « ' || f.titre || E' » est bien enregistrée.\n\n'
      || coalesce('Dates et lieux : ' || f.dates || E'\n', '') || coalesce('Journée choisie : ' || nullif(trim(p->>'jour_choisi'), '') || E'\n', '')
      || 'Club : ' || cn || E'\n'
      || case when pec then E'Frais de formation : pris en charge par votre club, qui sera facturé directement par le Comité.\n'
              else 'Frais de formation : ' || replace(to_char(f.prix, 'FM999990.00'), '.', ',') || ' €, à régler en ligne'
                   || coalesce(' sur HelloAsso :' || E'\n' || f.helloasso_url, ' (le lien de paiement vous sera envoyé)') || E'\n' end
      || E'\nVous recevrez ensuite directement le lien de connexion et les informations complémentaires sur la formation.';
    t := t || E'\n\nSportivement,\n\nComité du Var de Volley-Ball\nhttps://volley83.fr\n\n(Mail envoyé automatiquement par le site du Comité.)';
    -- au stagiaire, et en copie à la personne qui a rempli le formulaire si c'est quelqu'un d'autre
    insert into mail_file (a, cci, sujet, texte, html) values (lower(trim(p->>'email')),
      nullif(lower(trim(p->>'inscrit_par_email')), lower(trim(p->>'email'))), 'Inscription : ' || f.titre, t, mod_html(t));
  end if;
  return jsonb_build_object('id', v_id, 'helloasso_url', case when not pec then f.helloasso_url end, 'prix', f.prix);
end $$;

-- ---------- Comité ----------
create or replace function frm_admin_get(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not frm_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return jsonb_build_object(
    'formations', (select coalesce(jsonb_agg(frm_formation_json(f, true) order by f.saison desc, f.date_debut nulls last, f.id), '[]') from frm_formations f),
    'inscriptions', (select coalesce(jsonb_agg(to_jsonb(i) order by i.created_at), '[]') from frm_inscriptions i),
    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'nom', nom, 'email', email) order by nom), '[]') from fac_clubs where actif),
    'resp_mdp', exists (select 1 from private_config where key = 'frm_responsable'));
end $$;

-- p = {id?, saison, type, titre, session, description, dates, jours_choix[], date_debut, date_limite, prix, places, min_inscrits,
--      helloasso_url, presentation_url, ouvert, visible} ; {id, supprimer:true}
create or replace function frm_admin_formation(pwd text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare fid bigint := nullif(p->>'id', '')::bigint;
begin
  if not frm_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if coalesce((p->>'supprimer')::boolean, false) then
    if exists (select 1 from frm_inscriptions where formation_id = fid) then raise exception 'Cette formation a des inscrits : décochez plutôt « visible »'; end if;
    delete from frm_formations where id = fid; return fid; end if;
  if coalesce(trim(p->>'titre'), '') = '' then raise exception 'Indiquez le titre'; end if;
  if fid is null then
    insert into frm_formations (saison, type, titre) values (p->>'saison', p->>'type', trim(p->>'titre')) returning id into fid;
  end if;
  update frm_formations set
    saison = coalesce(nullif(p->>'saison', ''), saison), type = coalesce(nullif(p->>'type', ''), type), titre = trim(p->>'titre'),
    session = nullif(trim(p->>'session'), ''), description = nullif(trim(p->>'description'), ''), dates = nullif(trim(p->>'dates'), ''),
    jours_choix = coalesce((select array_agg(trim(x)) from jsonb_array_elements_text(coalesce(p->'jours_choix', '[]')) x where trim(x) <> ''), '{}'),
    date_debut = nullif(p->>'date_debut', '')::date, date_limite = nullif(p->>'date_limite', '')::date,
    prix = coalesce(nullif(replace(p->>'prix', ',', '.'), '')::numeric, 0), places = nullif(p->>'places', '')::int, min_inscrits = nullif(p->>'min_inscrits', '')::int,
    helloasso_url = nullif(trim(p->>'helloasso_url'), ''), presentation_url = nullif(trim(p->>'presentation_url'), ''),
    ouvert = coalesce((p->>'ouvert')::boolean, true), visible = coalesce((p->>'visible')::boolean, true),
    en_cours = coalesce((p->>'en_cours')::boolean, en_cours),
    nb_stagiaires = case when p ? 'nb_stagiaires' then nullif(p->>'nb_stagiaires', '')::int else nb_stagiaires end
  where id = fid;
  return fid;
end $$;

-- Mise à jour d'une inscription : champs envoyés seulement (colonnes du Comité ou correction des données)
create or replace function frm_admin_inscription(pwd text, p_id bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not frm_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if coalesce((p->>'supprimer')::boolean, false) then delete from frm_inscriptions where id = p_id; return; end if;
  update frm_inscriptions i set
    nom = case when p ? 'nom' then upper(trim(p->>'nom')) else nom end,
    prenom = case when p ? 'prenom' then trim(p->>'prenom') else prenom end,
    date_naissance = case when p ? 'date_naissance' then nullif(p->>'date_naissance', '')::date else date_naissance end,
    licence = case when p ? 'licence' then nullif(trim(p->>'licence'), '') else licence end,
    email = case when p ? 'email' then nullif(lower(trim(p->>'email')), '') else email end,
    telephone = case when p ? 'telephone' then nullif(trim(p->>'telephone'), '') else telephone end,
    club_code = case when p ? 'club_code' then nullif(upper(trim(p->>'club_code')), '') else club_code end,
    club_nom = case when p ? 'club_code' and nullif(p->>'club_code', '') is not null then (select nom from fac_clubs where code = upper(trim(p->>'club_code')))
                    when p ? 'club_nom' then nullif(trim(p->>'club_nom'), '') else club_nom end,
    club_adresse = case when p ? 'club_adresse' then nullif(trim(p->>'club_adresse'), '') else club_adresse end,
    club_email = case when p ? 'club_email' then nullif(trim(p->>'club_email'), '') else club_email end,
    prise_en_charge = case when p ? 'prise_en_charge' then (p->>'prise_en_charge')::boolean else prise_en_charge end,
    taille = case when p ? 'taille' then nullif(trim(p->>'taille'), '') else taille end,
    coupe = case when p ? 'coupe' then nullif(p->>'coupe', '') else coupe end,
    jour_choisi = case when p ? 'jour_choisi' then nullif(trim(p->>'jour_choisi'), '') else jour_choisi end,
    licence_arb = case when p ? 'licence_arb' then nullif(p->>'licence_arb', '') else licence_arb end,
    marqueur = case when p ? 'marqueur' then nullif(p->>'marqueur', '') else marqueur end,
    inscrit_par = case when p ? 'inscrit_par' then nullif(trim(p->>'inscrit_par'), '') else inscrit_par end,
    notes = case when p ? 'notes' then nullif(trim(p->>'notes'), '') else notes end,
    paye = case when p ? 'paye' then (p->>'paye')::boolean else paye end,
    paye_le = case when p ? 'paye' then case when (p->>'paye')::boolean then coalesce(nullif(p->>'paye_le', '')::date, i.paye_le, current_date) end
                   when p ? 'paye_le' then nullif(p->>'paye_le', '')::date else paye_le end,
    annule = case when p ? 'annule' then (p->>'annule')::boolean else annule end,
    presence = case when p ? 'presence' then nullif(p->>'presence', '') else presence end
  where id = p_id;
  -- Absent excusé ou présent non facturé, déjà facturé : la ligne est retirée du bordereau tant qu'il est en préparation (brouillon)
  if p->>'presence' in ('absent_exc', 'present_nf') then
    if exists (select 1 from fac_lignes l join fac_bordereaux b on b.id = l.bordereau_id where l.source = 'formation:' || p_id and b.statut = 'brouillon') then
      delete from fac_lignes l using fac_bordereaux b where b.id = l.bordereau_id and l.source = 'formation:' || p_id and b.statut = 'brouillon';
      update frm_inscriptions set facture = null where id = p_id;
    end if;
  end if;
end $$;

create or replace function frm_admin_resp_mdp(pwd text, p_mdp text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not frm_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if coalesce(trim(p_mdp), '') = '' then delete from private_config where key = 'frm_responsable'; return; end if;
  if length(trim(p_mdp)) < 6 then raise exception 'Mot de passe trop court (6 caractères au moins)'; end if;
  if trim(p_mdp) = (select value from private_config where key = 'admin_password') then raise exception 'Choisissez un mot de passe différent de celui du Comité'; end if;
  insert into private_config (key, value) values ('frm_responsable', trim(p_mdp)) on conflict (key) do update set value = excluded.value;
end $$;

-- Facturation des stagiaires dont le club prend en charge la formation (non annulés, ni absents excusés ni présents non facturés, pas encore facturés)
create or replace function frm_admin_facturer(pwd text, p_formation bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare f frm_formations; a fac_articles; b fac_bordereaux; i frm_inscriptions; nb_var int := 0; nb_ext int := 0; g record; fid bigint; n int; lst jsonb := '[]';
begin
  if not frm_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select * into f from frm_formations where id = p_formation;
  if f.id is null then raise exception 'Formation inconnue'; end if;

  -- Article de la formation (code comptable et désignation modifiables dans Facturation › Articles)
  select * into a from fac_articles where cle = 'formation_' || f.type;
  if a.id is null then
    insert into fac_articles (designation, prix, unite, categorie, cle) values (upper('Formation ' || frm_libelle(f.type)), f.prix, 'stagiaire', 'Formations', 'formation_' || f.type)
    returning * into a;
  end if;

  -- Clubs du Var : ligne dans le bordereau brouillon le plus récent de la saison (créé si besoin)
  if exists (select 1 from frm_inscriptions where formation_id = f.id and prise_en_charge and not annule and coalesce(presence, '') not in ('absent_exc', 'present_nf') and facture is null and club_code is not null) then
    select * into b from fac_bordereaux where saison = f.saison and statut = 'brouillon' order by numero desc limit 1;
    if b.id is null then
      insert into fac_bordereaux (saison, numero, date, titre) values (f.saison, (select coalesce(max(numero), 0) + 1 from fac_bordereaux where saison = f.saison), current_date, 'Formations')
      returning * into b;
    end if;
    for i in select * from frm_inscriptions where formation_id = f.id and prise_en_charge and not annule and coalesce(presence, '') not in ('absent_exc', 'present_nf') and facture is null and club_code is not null order by club_code, nom loop
      if not exists (select 1 from fac_lignes where source = 'formation:' || i.id) then
        insert into fac_lignes (bordereau_id, club, article_id, date_ligne, code_compta, designation, precisions, quantite, prix, source, ordre)
        values (b.id, i.club_code, a.id, coalesce(f.date_debut, current_date), a.code_compta, coalesce(a.designation, f.titre), i.prenom || ' ' || i.nom || ' – ' || f.titre,
                1, f.prix, 'formation:' || i.id, 500);
      end if;
      update frm_inscriptions set facture = 'Bordereau n° ' || b.numero where id = i.id;
      nb_var := nb_var + 1;
    end loop;
  end if;

  -- Clubs hors Var : une facture « hors clubs » par club
  for g in select lower(club_nom) k, min(club_nom) club_nom, min(club_adresse) club_adresse, min(club_email) club_email,
                  jsonb_agg(jsonb_build_object('date', coalesce(f.date_debut, current_date), 'code_compta', a.code_compta, 'designation', coalesce(a.designation, f.titre),
                                               'precisions', prenom || ' ' || nom || ' – ' || f.titre, 'quantite', 1, 'prix', f.prix) order by nom) lignes,
                  array_agg(id) ids
             from frm_inscriptions where formation_id = f.id and prise_en_charge and not annule and coalesce(presence, '') not in ('absent_exc', 'present_nf') and facture is null and club_code is null
            group by lower(club_nom) loop
    n := (select coalesce(max(numero), 0) + 1 from fac_factures where saison = f.saison and type = 'facture');
    insert into fac_factures (saison, type, numero, date, client_nom, client_adresse, client_email, objet, lignes, statut)
    values (f.saison, 'facture', n, current_date, g.club_nom, g.club_adresse, g.club_email, f.titre, g.lignes, 'brouillon') returning id into fid;
    update frm_inscriptions set facture = 'Facture n° ' || n where id = any(g.ids);
    nb_ext := nb_ext + cardinality(g.ids);
    lst := lst || jsonb_build_object('club', g.club_nom, 'numero', n, 'stagiaires', cardinality(g.ids));
  end loop;

  update frm_formations set facture_le = now() where id = f.id;
  return jsonb_build_object('clubs_var', nb_var, 'bordereau', b.numero, 'hors_var', nb_ext, 'factures', lst);
end $$;

-- ---------- Responsable des formations d'officiels (consultation seulement) ----------
create or replace function frm_resp_get(p_mdp text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not frm_is_resp(p_mdp) then raise exception 'Mot de passe incorrect'; end if;
  return jsonb_build_object(
    'formations', (select coalesce(jsonb_agg(frm_formation_json(f, true) - 'helloasso_url' - 'facture_le' order by f.date_debut nulls last, f.id), '[]')
                     from frm_formations f where f.type in ('arbitre', 'marqueur') and f.saison >= (select max(saison) from frm_formations) ),
    'inscriptions', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'formation_id', i.formation_id, 'nom', i.nom, 'prenom', i.prenom,
                       'date_naissance', i.date_naissance, 'licence', i.licence, 'email', i.email, 'telephone', i.telephone, 'club_nom', i.club_nom,
                       'prise_en_charge', i.prise_en_charge, 'taille', i.taille, 'coupe', i.coupe, 'jour_choisi', i.jour_choisi,
                       'commentaire', i.commentaire, 'equipes', i.equipes, 'experience', i.experience, 'inscrit_par', i.inscrit_par, 'inscrit_par_email', i.inscrit_par_email,
                       'created_at', i.created_at) order by i.nom, i.prenom), '[]')
                       from frm_inscriptions i join frm_formations f on f.id = i.formation_id
                      where f.type in ('arbitre', 'marqueur') and not i.annule));
end $$;

-- ---------- Formations de la saison 2026-2027 (créées une seule fois, si la table est vide ; à compléter dans l'Espace Comité) ----------
insert into frm_formations (saison, type, titre, description, dates, jours_choix, date_debut, prix, min_inscrits, ouvert)
select * from (values
  ('2026-2027', 'dre1', 'Certificat d''Animateur Volley – DRE 1',
   E'Les premiers pas dans le « cœur de métier » : transmettre les connaissances permettant d''animer des séances d''initiation au volley-ball en sécurité. Pas de pré-requis.\n* 30 h réparties en 4 journées + production personnelle + 20 h d''encadrement en club\n* Tee-shirt de la formation, documentation et supports de formation inclus',
   E'Dimanche 18 octobre (9h – 17h30) – Pierrefeu, gymnase Pas de la Garenne\nSamedi 24 octobre (9h – 17h30) – CREPS de Boulouris\nDimanche 8 novembre (9h – 17h30) – Le Pradet, gymnase Sébastia\n1 journée au choix : 21, 22 ou 23 décembre 2026 – CREPS de Boulouris',
   array['Lundi 21 décembre 2026', 'Mardi 22 décembre 2026', 'Mercredi 23 décembre 2026'], date '2026-10-18', 180, 5, false),
  ('2026-2027', 'dre2', 'Accueil et formation des jeunes – DRE 2 Module 2',
   E'Accueillir des jeunes (9 à 13 ans) au sein de l''école de volley, diriger un groupe, connaître les formes jouées du 1x1 au 4x4. Pas de pré-requis.\n* 12 h réparties en 2 modules + la validation finale (participer à l''organisation d''un plateau Pitchoun'')\n* Tee-shirt de la formation, documentation et supports de formation inclus',
   E'Dimanche 6 décembre 2026 (9h – 17h) – Hyères, gymnase de Costebelle\n1 journée au choix au CRE : mardi 29 décembre 2026 ou mercredi 24 février 2027',
   array['Mardi 29 décembre 2026', 'Mercredi 24 février 2027'], date '2026-12-06', 90, 5, true),
  ('2026-2027', 'arbitre', 'Formation d''arbitre départemental et d''arbitre jeune',
   E'* Partie théorique : 2 visios en soirée, de 18h30 à 20h30\n* Partie pratique en présentiel : une matinée obligatoire + deux demi-journées au choix\n* Un kit arbitre est fourni à chaque stagiaire (sifflet, cartons, jeton, manomètre…)\n* Il est obligatoire de suivre la totalité de la formation pour être certifié\n* Il faut avoir suivi la formation de marqueur, ou s''inscrire à la session de janvier\n* Il faut être licencié ARBITRE au plus tard à la fin de la formation pour être certifié\n* Majeurs : « arbitre départemental » ; mineurs : « arbitre jeune » (sélections M13 et M15, championnats départementaux M15 et M18)\n* Une personne qui suit l''ensemble de la formation peut remplir l''obligation d''arbitre de son club pour la saison en cours',
   E'Entre octobre et décembre : les dates des 2 soirées en visio sont fixées avec les inscrits par la Commission d''Arbitrage',
   '{}'::text[], null::date, 90, null::int, true),
  ('2026-2027', 'marqueur', 'Formation de marqueur officiel – 2e session',
   E'Formation conforme au Règlement Général de l''Arbitrage de la FF Volley.\n* Formation en visio sur 2 soirées, de 18h30 à 20h30\n* Un polo de marqueur est offert à chaque stagiaire\n* Il est obligatoire de suivre les 2 soirées en intégralité pour être certifié\n* Prévoir une tablette avec l''application FDME installée et à jour\n* Il faut être licencié ARBITRE à l''issue de la formation pour être certifié\n* Pas de limite d''âge : la réussite à l''examen est la seule condition (hors LNV)',
   E'Janvier 2027 : 2 soirées en visio de 18h30 à 20h30 (dates à préciser)',
   '{}'::text[], null::date, 40, null::int, true)
) v(saison, type, titre, description, dates, jours_choix, date_debut, prix, min_inscrits, ouvert)
where not exists (select 1 from frm_formations);
update frm_formations set en_cours = true, ouvert = false
 where saison = '2026-2027' and type in ('dre1', 'dre2', 'arbitre') and created_at > now() - interval '1 minute';   -- 1re installation
update frm_formations set session = 'Session 2 – janvier' where type = 'marqueur' and session is null and titre like '%2e session%';

-- ---------- Espace club ----------
-- Licenciés du club inscrits aux formations de la saison (y compris ceux qui se sont inscrits eux-mêmes),
-- avec le mode de paiement : facturé au club (pris en charge) ou payé par le stagiaire. Ni coordonnées ni paiements.
-- Nécessite l'espace club (ecl_club) : sans lui, la fonction n'est pas créée.
do $do$ begin
  if to_regprocedure('ecl_club(text)') is null then return; end if;
  execute $f$
  create or replace function ecl_formations(p_jeton text) returns jsonb
  language plpgsql security definer set search_path = public as $b$
  declare c text := ecl_club(p_jeton); s text := extract(year from ecl_debut_saison())::int || '-' || (extract(year from ecl_debut_saison())::int + 1);
  begin
    return (select coalesce(jsonb_agg(x order by x->>'date_debut' nulls last, x->>'id'), '[]') from (
      select jsonb_build_object('id', f.id, 'titre', f.titre, 'session', f.session, 'type', f.type, 'dates', f.dates,
               'date_debut', f.date_debut, 'en_cours', f.en_cours,
               'inscrits', (select jsonb_agg(jsonb_build_object('nom', i.nom, 'prenom', i.prenom, 'prise_en_charge', i.prise_en_charge,
                              'facture', i.facture is not null, 'inscrit_le', i.created_at) order by i.nom, i.prenom)
                              from frm_inscriptions i where i.formation_id = f.id and i.club_code = c and not i.annule)) as x
        from frm_formations f
       where f.saison = s and exists (select 1 from frm_inscriptions i where i.formation_id = f.id and i.club_code = c and not i.annule)) t);
  end $b$;
  $f$;
  execute 'grant execute on function ecl_formations(text) to anon';
end $do$;

-- ---------- Droits ----------
revoke execute on function frm_is_admin(text), frm_is_resp(text) from public, anon, authenticated;
grant execute on function frm_public(), frm_inscrire(jsonb), frm_admin_get(text), frm_admin_formation(text, jsonb),
  frm_admin_inscription(text, bigint, jsonb), frm_admin_resp_mdp(text, text), frm_admin_facturer(text, bigint), frm_resp_get(text) to anon;
