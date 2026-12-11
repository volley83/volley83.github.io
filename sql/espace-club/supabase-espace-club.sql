-- =====================================================================
--  Espace club : connexion permanente des clubs du Comité du Var
--  Identifiant = n° de club FFVB (fac_clubs.numero), mot de passe créé par
--  le Comité (le club peut le changer ensuite).
--  Le club y retrouve : les tournois qu'il organise (OPEN, M15/M18 4x4,
--  plateaux Pitchoun') et l'accès à sa fiche de l'annuaire.
--
--  À lancer dans Supabase › SQL Editor (coller tout › Run).
--  Relançable sans risque : rien n'est supprimé.
--  Prérequis : scripts facturation (fac_clubs), championnats, clubs, Pitchoun'.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------- Tables ----------
create table if not exists ecl_comptes (
  club             text primary key references fac_clubs(code) on update cascade on delete cascade,
  mdp_hash         text,                      -- mot de passe chiffré (bcrypt), jamais en clair
  mdp_cree_le      timestamptz,               -- dernier mot de passe créé par le Comité
  mdp_change_le    timestamptz,               -- dernier changement par le club lui-même
  envoye_le        timestamptz,               -- identifiants envoyés par mail
  derniere_connexion timestamptz
);
-- Accès organisateur : 2e mot de passe du club, qui n'ouvre que les tournois et plateaux qu'il organise
alter table ecl_comptes add column if not exists mdp_orga_hash text;
alter table ecl_comptes add column if not exists mdp_orga_cree_le timestamptz;

create table if not exists ecl_sessions (
  jeton     text primary key,
  club      text not null references fac_clubs(code) on update cascade on delete cascade,
  cree_le   timestamptz not null default now(),
  expire_le timestamptz not null,
  apercu    boolean not null default false   -- session « Voir son espace » du Comité (lecture seule)
);
alter table ecl_sessions add column if not exists apercu boolean not null default false;
alter table ecl_sessions add column if not exists orga boolean not null default false;   -- session « accès organisateur »
-- Session « accès entraîneur » (07/12/2026) : ouverte depuis l'accès personnel d'un entraîneur (acc_personnes.id) ;
-- elle ne donne que le suivi des licenciés en stage et les tournois du week-end (voir sql/acces/supabase-acces.sql)
alter table ecl_sessions add column if not exists entraineur bigint;

create table if not exists ecl_essais (       -- tentatives de connexion (limite anti-robot)
  id      bigint generated always as identity primary key,
  numero  text,
  ok      boolean not null default false,
  le      timestamptz not null default now()
);
create index if not exists ecl_essais_le on ecl_essais(le);

alter table ecl_comptes  enable row level security;
alter table ecl_sessions enable row level security;
alter table ecl_essais   enable row level security;
revoke all on ecl_comptes, ecl_sessions, ecl_essais from anon, authenticated;

-- ---------- Outils ----------
create or replace function ecl_is_admin(pwd text) returns boolean
language sql security definer set search_path = public as $$
  select exists (select 1 from private_config where key = 'admin_password' and value = pwd);
$$;

-- Nom simplifié pour comparer « Vidauban Volley-Ball » et « VIDAUBAN VOLLEY BALL »
create or replace function ecl_norm(t text) returns text
language sql immutable as $$
  select regexp_replace(lower(translate(coalesce(t, ''),
    'àâäáãéèêëíîïóôöõúùûüçÀÂÄÁÃÉÈÊËÍÎÏÓÔÖÕÚÙÛÜÇ', 'aaaaaeeeeiiiioooouuuucAAAAAEEEEIIIIOOOOUUUUC')), '[^a-z0-9]', '', 'g');
$$;

-- n° de club sans espaces ni zéros de tête : « 0839914 » = « 839914 »
create or replace function ecl_num(t text) returns text
language sql immutable as $$
  select nullif(ltrim(regexp_replace(coalesce(t, ''), '\D', '', 'g'), '0'), '');
$$;

-- Code aléatoire sans caractères ambigus (O/0, I/1, L)
create or replace function ecl_code(n int) returns text
language sql volatile as $$
  select string_agg(substr('ABCDEFGHJKMNPQRSTUVWXYZ23456789', 1 + floor(random() * 31)::int, 1), '') from generate_series(1, n);
$$;

-- Début de la saison en cours (1er août)
create or replace function ecl_debut_saison() returns date
language sql stable as $$
  select make_date(extract(year from current_date)::int - case when extract(month from current_date) < 8 then 1 else 0 end, 8, 1);
$$;

-- Club de la session (erreur si la session n'existe plus)
-- Club de la session, toutes sessions (y compris « accès organisateur ») : seulement pour ecl_get
-- Fin de l'accès organisateur (remplacé par les accès entraîneurs « Gère les tournois reçus », décidé le 11/12/2026)
create or replace function ecl_orga_fin() returns timestamptz language sql immutable as $$ select '2026-12-14 12:00 Europe/Paris'::timestamptz $$;

create or replace function ecl_club_tout(p_jeton text) returns text
language plpgsql security definer set search_path = public as $$
declare c text;
begin
  if now() >= ecl_orga_fin() and exists (select 1 from ecl_sessions where jeton = p_jeton and orga) then
    raise exception 'L''accès organisateur a été remplacé le 14 décembre 2026 par les accès entraîneurs : demandez au club de vous ouvrir un accès entraîneur avec la case « Gère les tournois reçus ».';
  end if;
  select club into c from ecl_sessions where jeton = p_jeton and expire_le > now();
  if c is null then raise exception 'Session expirée : reconnectez-vous'; end if;
  return c;
end $$;

-- Club de la session : refusé pour l'accès organisateur et l'accès entraîneur (factures, demandes, mot de passe…)
create or replace function ecl_club(p_jeton text) returns text
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_tout(p_jeton);
begin
  if exists (select 1 from ecl_sessions where jeton = p_jeton and orga) then
    raise exception 'Accès organisateur : réservé aux tournois que vous organisez';
  end if;
  if exists (select 1 from ecl_sessions where jeton = p_jeton and entraineur is not null) then
    raise exception 'Accès entraîneur : réservé au suivi des licenciés en stage et aux tournois du week-end';
  end if;
  return c;
end $$;

-- Club de la session pour le suivi des licenciés en stage : club, aperçu Comité ou entraîneur (pas l'accès organisateur)
create or replace function ecl_club_suivi(p_jeton text) returns text
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_tout(p_jeton);
begin
  if exists (select 1 from ecl_sessions where jeton = p_jeton and orga) then
    raise exception 'Accès organisateur : réservé aux tournois que vous organisez';
  end if;
  return c;
end $$;

-- Club de la session, pour une action qui écrit : refusée en aperçu Comité (voir supabase-apercu.sql)
create or replace function ecl_club_ecrit(p_jeton text) returns text
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club(p_jeton);
begin
  if exists (select 1 from ecl_sessions where jeton = p_jeton and apercu) then
    raise exception 'Aperçu Comité : lecture seule, rien n''est envoyé au nom du club';
  end if;
  return c;
end $$;

-- Ce plateau Pitchoun' est-il organisé par ce club ? (nom, autres noms ou adresse mail)
create or replace function ecl_pitchoun_du_club(p_org text, p_email text, f fac_clubs) returns boolean
language sql stable as $$
  select ecl_norm(p_org) <> '' and (
           ecl_norm(p_org) = ecl_norm(f.nom)
        or ecl_norm(p_org) in (select ecl_norm(a) from unnest(string_to_array(coalesce(f.alias, ''), ',')) a where trim(a) <> '')
        or exists (select 1 from clb_clubs k where k.code = f.code and ecl_norm(k.nom) = ecl_norm(p_org)))
      or (coalesce(trim(p_email), '') <> '' and lower(trim(p_email)) in
          (select lower(trim(e)) from unnest(string_to_array(coalesce(f.email, ''), ',')) e where trim(e) <> ''));
$$;

-- ---------- Club ----------
-- Connexion : n° de club + mot de passe → jeton de session (90 jours)
create or replace function ecl_login(p_numero text, p_mdp text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare f fac_clubs; k ecl_comptes; j text; n text := ecl_num(p_numero); o boolean := false;
begin
  delete from ecl_essais where le < now() - interval '1 day';
  delete from ecl_sessions where expire_le < now();
  if (select count(*) from ecl_essais where not ok and numero = n and le > now() - interval '15 minutes') >= 8
     or (select count(*) from ecl_essais where not ok and le > now() - interval '15 minutes') >= 60 then
    return jsonb_build_object('erreur', 'Trop d''essais : réessayez dans un quart d''heure');
  end if;
  select * into f from fac_clubs where actif and ecl_num(numero) = n limit 1;
  if f.code is not null then select * into k from ecl_comptes where club = f.code; end if;
  if f.code is not null and (k.mdp_hash is null or k.mdp_hash <> crypt(coalesce(p_mdp, ''), k.mdp_hash))
     and k.mdp_orga_hash is not null and k.mdp_orga_hash = crypt(coalesce(p_mdp, ''), k.mdp_orga_hash) then
    o := true;   -- mot de passe « accès organisateur »
    if now() >= ecl_orga_fin() then return jsonb_build_object('erreur', 'L''accès organisateur a été remplacé le 14 décembre 2026 par les accès entraîneurs : demandez au club de vous ouvrir un accès entraîneur avec la case « Gère les tournois reçus ».'); end if;
  elsif f.code is null or k.mdp_hash is null or k.mdp_hash <> crypt(coalesce(p_mdp, ''), k.mdp_hash) then
    -- pas d'exception ici : elle annulerait l'enregistrement de l'essai raté (limite anti-robot)
    insert into ecl_essais (numero, ok) values (n, false);
    return jsonb_build_object('erreur', 'N° de club ou mot de passe incorrect');
  end if;
  insert into ecl_essais (numero, ok) values (n, true);
  j := encode(gen_random_bytes(24), 'hex');
  insert into ecl_sessions (jeton, club, expire_le, orga) values (j, f.code, now() + interval '90 days', o);
  if not o then update ecl_comptes set derniere_connexion = now() where club = f.code; end if;
  return jsonb_build_object('jeton', j, 'club', f.code, 'nom', f.nom, 'orga', o);
end $$;

create or replace function ecl_logout(p_jeton text) returns void
language sql security definer set search_path = public as $$
  delete from ecl_sessions where jeton = p_jeton;
$$;

-- Changement du mot de passe par le club (les autres sessions sont fermées)
create or replace function ecl_mdp(p_jeton text, p_ancien text, p_nouveau text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare c text := ecl_club_ecrit(p_jeton); h text;
begin
  select mdp_hash into h from ecl_comptes where club = c;
  if h is null or h <> crypt(coalesce(p_ancien, ''), h) then raise exception 'Mot de passe actuel incorrect'; end if;
  if length(coalesce(p_nouveau, '')) < 8 then raise exception 'Le nouveau mot de passe doit faire au moins 8 caractères'; end if;
  update ecl_comptes set mdp_hash = crypt(p_nouveau, gen_salt('bf')), mdp_change_le = now() where club = c;
  delete from ecl_sessions where club = c and jeton <> p_jeton and not orga and entraineur is null;   -- accès organisateur et entraîneurs restent ouverts
end $$;

-- Accès organisateur, géré par le club : 'nouveau' (mot de passe renvoyé une seule fois en clair) ou 'supprimer'
create or replace function ecl_orga_mdp(p_jeton text, p_action text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare c text := ecl_club_ecrit(p_jeton); m text;
begin
  if p_action = 'nouveau' then
    if now() >= ecl_orga_fin() then raise exception 'L''accès organisateur n''existe plus : ouvrez un accès entraîneur avec la case « Gère les tournois reçus ».'; end if;
    m := ecl_code(4) || '-' || ecl_code(4);
    update ecl_comptes set mdp_orga_hash = crypt(m, gen_salt('bf')), mdp_orga_cree_le = now() where club = c;
    delete from ecl_sessions where club = c and orga;
    return jsonb_build_object('mdp', m);
  elsif p_action = 'supprimer' then
    update ecl_comptes set mdp_orga_hash = null, mdp_orga_cree_le = null where club = c;
    delete from ecl_sessions where club = c and orga;
    return '{}'::jsonb;
  end if;
  raise exception 'Action inconnue';
end $$;

-- Tout ce que voit le club connecté
create or replace function ecl_get(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_tout(p_jeton); f fac_clubs; d date := ecl_debut_saison(); r record; pit jsonb := '[]';
        o boolean := exists (select 1 from ecl_sessions where jeton = p_jeton and orga);
        e bigint := (select entraineur from ecl_sessions where jeton = p_jeton); n text; gt boolean := false;
begin
  select * into f from fac_clubs where code = c;

  -- Accès entraîneur : ni compte, ni fiche ; tournois et plateaux organisés seulement si le club a coché « Gère les tournois reçus »
  if e is not null then
    if to_regclass('public.acc_personnes') is not null then execute 'select nom from acc_personnes where id = $1' into n using e; end if;
    if to_regclass('public.acc_clubs') is not null then
      begin execute 'select coalesce(tournois, false) from acc_clubs where personne_id = $1 and club = $2' into gt using e, c;
      exception when undefined_column then gt := false; end;
    end if;
    if not coalesce(gt, false) then
      return jsonb_build_object('club', jsonb_build_object('code', f.code, 'nom', f.nom, 'numero', f.numero),
                                'orga', false, 'entraineur', coalesce(n, 'Entraîneur'), 'tournois', '[]'::jsonb, 'plateaux', '[]'::jsonb);
    end if;
  end if;

  -- Tournois OPEN / M15-M18 4x4 de la saison : un code club recevant est créé s'il manque
  update chp_tournois t set code_orga = t.competition || '-' || ecl_code(4)
   where t.organisateur = c and t.date >= d and coalesce(t.code_orga, '') = '';

  -- Plateaux Pitchoun' de la saison organisés par le club (si le Pitchoun' est installé)
  if to_regclass('public.pitchoun_plateaux') is not null and to_regclass('public.pitchoun_codes') is not null then
    for r in execute 'select id from pitchoun_plateaux where date >= $1 and ecl_pitchoun_du_club(organisateur, email, $2)' using d, f loop
      execute 'insert into pitchoun_codes (plateau_id, code) select $1, ''PIT-'' || ecl_code(4)
               where not exists (select 1 from pitchoun_codes where plateau_id = $1)' using r.id;
    end loop;
    execute $q$
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', p.id, 'date', p.date, 'heure', p.heure, 'lieu', p.lieu, 'ville', p.ville,
               'date_limite', p.date_limite, 'statut', coalesce(p.statut, 'ouvert'),
               'code', (select k.code from pitchoun_codes k where k.plateau_id = p.id),
               'nb_enfants', (select count(*) from pitchoun_inscriptions i where i.plateau_id = p.id),
               'nb_clubs', (select count(distinct i.club) from pitchoun_inscriptions i where i.plateau_id = p.id)
             ) order by p.date), '[]')
        from pitchoun_plateaux p
       where p.date >= $1 and ecl_pitchoun_du_club(p.organisateur, p.email, $2)$q$
      into pit using d, f;
  end if;

  return jsonb_build_object(
    'club', jsonb_build_object('code', f.code, 'nom', f.nom, 'numero', f.numero),
    'orga', o,   -- accès organisateur : seulement les tournois et plateaux
    'entraineur', case when e is not null then coalesce(n, 'Entraîneur') end,
    'gere_tournois', e is not null,
    'compte', case when not o and e is null then (select jsonb_build_object('mdp_change_le', k.mdp_change_le, 'mdp_cree_le', k.mdp_cree_le,
                 'orga_cree_le', k.mdp_orga_cree_le) from ecl_comptes k where k.club = c) end,
    'fiche', case when o or e is not null then null else (select jsonb_build_object('acces', k.acces, 'publiee', k.fiche is not null, 'en_attente', k.proposition is not null,
                                        'publie_le', k.publie_le, 'propose_le', k.propose_le)
                from clb_clubs k where k.code = c) end,
    'tournois', (select coalesce(jsonb_agg(jsonb_build_object(
                   'id', t.id, 'competition', t.competition, 'nom', p.nom, 'famille', p.famille, 'numero', t.numero,
                   'date', t.date, 'heure', t.heure, 'lieu', t.lieu, 'ville', t.ville, 'statut', t.statut,
                   'date_limite', t.date_limite, 'code', t.code_orga,
                   'nb_equipes', (select coalesce(sum(i.nb_equipes), 0) from chp_inscriptions i where i.tournoi_id = t.id),
                   'nb_clubs', (select count(distinct i.club) from chp_inscriptions i where i.tournoi_id = t.id)
                 ) order by t.date, p.ordre), '[]')
                 from chp_tournois t join chp_competitions p on p.code = t.competition
                where t.organisateur = c and t.date >= d),
    'plateaux', pit
  );
end $$;

-- Facturation du club : bordereaux ENVOYÉS seulement (jamais les brouillons), ses lignes et ses paiements,
-- au même format que fac_admin_get pour que la page dessine exactement la même facture que le Comité.
create or replace function ecl_factures(p_jeton text, p_saison text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club(p_jeton); s text;
begin
  s := coalesce(nullif(p_saison, ''),
                (select max(b.saison) from fac_bordereaux b where b.statut = 'envoye'
                   and exists (select 1 from fac_lignes l where l.bordereau_id = b.id and l.club = c)),
                extract(year from ecl_debut_saison())::int || '-' || (extract(year from ecl_debut_saison())::int + 1));
  return jsonb_build_object(
    'saison', s,
    'saisons', (select coalesce(jsonb_agg(distinct b.saison), '[]') from fac_bordereaux b
                 where b.statut = 'envoye' and exists (select 1 from fac_lignes l where l.bordereau_id = b.id and l.club = c)),
    'clubs', (select jsonb_agg(jsonb_build_object('code', f.code, 'nom', f.nom, 'numero', f.numero, 'adresse', f.adresse)) from fac_clubs f where f.code = c),
    'reglages', (select coalesce(jsonb_object_agg(r.cle, r.valeur), '{}') from fac_reglages r
                  where r.cle in ('emetteur', 'mentions', 'banque', 'mention_tva')),
    'bordereaux', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'saison', b.saison, 'numero', b.numero, 'date', b.date,
                     'titre', b.titre, 'statut', b.statut) order by b.numero), '[]')
                   from fac_bordereaux b where b.saison = s and b.statut = 'envoye'
                     and exists (select 1 from fac_lignes l where l.bordereau_id = b.id and l.club = c)),
    'lignes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'bordereau_id', l.bordereau_id, 'club', l.club, 'date_ligne', l.date_ligne,
                 'code_compta', l.code_compta, 'designation', l.designation, 'precisions', l.precisions, 'quantite', l.quantite, 'prix', l.prix)
                 order by l.bordereau_id, l.ordre, l.id), '[]')
               from fac_lignes l join fac_bordereaux b on b.id = l.bordereau_id
              where l.club = c and b.saison = s and b.statut = 'envoye'),
    'paiements', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'club', p.club, 'bordereau_id', p.bordereau_id, 'date', p.date,
                    'montant', p.montant, 'mode', p.mode) order by p.date nulls first, p.id), '[]')
                  from fac_paiements p where p.club = c and p.saison = s)
  );
end $$;

-- ---------- Comité ----------
-- Liste des clubs et état de leur accès
create or replace function ecl_admin_get(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
            'code', f.code, 'nom', f.nom, 'numero', f.numero, 'email', f.email,
            'acces', k.mdp_hash is not null, 'mdp_cree_le', k.mdp_cree_le, 'orga_cree_le', k.mdp_orga_cree_le, 'mdp_change_le', k.mdp_change_le,
            'envoye_le', k.envoye_le, 'derniere_connexion', k.derniere_connexion
          ) order by f.ordre, f.nom), '[]')
          from fac_clubs f left join ecl_comptes k on k.club = f.code
         where f.actif);
end $$;

-- p_action : 'nouveau' (crée un mot de passe, renvoyé une seule fois en clair), 'envoye' (mail envoyé), 'supprimer' (accès coupé)
create or replace function ecl_admin_acces(pwd text, p_club text, p_action text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare m text;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if not exists (select 1 from fac_clubs where code = p_club) then raise exception 'Club inconnu'; end if;
  if p_action = 'nouveau' then
    if coalesce((select ecl_num(numero) from fac_clubs where code = p_club), '') = '' then
      raise exception 'Ce club n''a pas de n° de club dans la Facturation (onglet Clubs) : ajoutez-le d''abord';
    end if;
    m := ecl_code(4) || '-' || ecl_code(4);
    insert into ecl_comptes (club, mdp_hash, mdp_cree_le) values (p_club, crypt(m, gen_salt('bf')), now())
    on conflict (club) do update set mdp_hash = excluded.mdp_hash, mdp_cree_le = now(), mdp_change_le = null;
    delete from ecl_sessions where club = p_club and not apercu;
    return jsonb_build_object('mdp', m);
  elsif p_action = 'envoye' then
    update ecl_comptes set envoye_le = now() where club = p_club;
  elsif p_action = 'supprimer' then
    delete from ecl_comptes where club = p_club;
    delete from ecl_sessions where club = p_club and not apercu;
  else
    raise exception 'Action inconnue';
  end if;
  return '{}'::jsonb;
end $$;

-- ---------- Droits ----------
revoke execute on function ecl_is_admin(text), ecl_club(text), ecl_club_tout(text), ecl_club_ecrit(text), ecl_club_suivi(text), ecl_code(int), ecl_pitchoun_du_club(text, text, fac_clubs)
  from public, anon, authenticated;
grant execute on function
  ecl_login(text, text),
  ecl_logout(text),
  ecl_mdp(text, text, text),
  ecl_orga_mdp(text, text),
  ecl_get(text),
  ecl_factures(text, text),
  ecl_admin_get(text),
  ecl_admin_acces(text, text, text)
to anon;

-- Contrôle : clubs sans n° de club (ils ne pourront pas se connecter)
select code, nom, numero from fac_clubs where actif and ecl_num(numero) is null;

-- Bandeau « Tournois de ce week-end » : équipes / enfants inscrits par le club (demande du 04/12/2026)
-- {tournois: {id_tournoi: nb d'équipes du club}, plateaux: {id_plateau: nb d'enfants du club}}
create or replace function ecl_weekend(p_jeton text, p_du date, p_au date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c text := ecl_club_tout(p_jeton); f fac_clubs; t jsonb; p jsonb := '{}';
begin
  select * into f from fac_clubs where code = c;
  select coalesce(jsonb_object_agg(x.tournoi_id::text, x.n), '{}') into t from (
    select i.tournoi_id, sum(i.nb_equipes)::int n from chp_inscriptions i join chp_tournois tt on tt.id = i.tournoi_id
     where tt.date between p_du and p_au and i.club = c group by i.tournoi_id) x;
  if to_regclass('public.pitchoun_inscriptions') is not null and to_regclass('public.pitchoun_plateaux') is not null and to_regclass('public.pitchoun_clubs') is not null then
    execute $q$
      select coalesce(jsonb_object_agg(x.plateau_id::text, x.n), '{}') from (
        select i.plateau_id, count(*)::int n from pitchoun_inscriptions i join pitchoun_plateaux pl on pl.id = i.plateau_id
         where pl.date between $1 and $2
           and (i.club = $3.code
                or ecl_pitchoun_du_club((select k.nom from pitchoun_clubs k where k.code = i.club), null, $3))
         group by i.plateau_id) x$q$
      into p using p_du, p_au, f;
  end if;
  return jsonb_build_object('tournois', t, 'plateaux', p);
end $$;
grant execute on function ecl_weekend(text, date, date) to anon, authenticated;
