-- =====================================================================
--  Accès personnels (07/12/2026) — https://volley83.fr/acces/
--
--  Chaque personne extérieure au Comité a SON accès : adresse mail + mot de
--  passe qu'elle choisit elle-même grâce à un lien reçu par mail (7 jours).
--  Aucun mot de passe n'est écrit dans un mail. « Mot de passe oublié » :
--  nouveau lien (24 h). Les clubs gardent leur n° de club + mot de passe.
--
--  Rôles donnés par le Comité (Espace Comité › Accès personnels) :
--    frm_officiels : responsable des formations d'officiels (arbitre, marqueur)
--    verif_open    : vérificateur des licenciés OPEN et M15 · M18 4x4 (en construction)
--    ris           : signalement des infractions sportives (page /ris/)
--    cde           : encadrement des stages CDE, fiches bilan (page /cde/, sql/stages/supabase-cde-fiches.sql)
--  Accès entraîneur : créé par le club dans son espace club du Comité
--    (table acc_clubs) → suivi des licenciés en stage et tournois du week-end.
--
--  Vérificateurs RIS : les personnes de Facturation › RIS qui ont une adresse
--  mail sont reprises (rôle ris). Leur ancien code marche jusqu'au 31/12/2026.
--
--  À lancer dans Supabase › SQL Editor (coller tout › Run), APRÈS
--  sql/espace-club/supabase-espace-club.sql (version du 07/12/2026).
--  Prérequis déjà installés : facturation, espace club, demandes de
--  modification (file des mails mail_file), formations, stages.
--  Relançable sans risque : rien n'est supprimé, aucun mail n'est envoyé.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

do $$ begin
  if to_regprocedure('ecl_get(text)') is null or pg_get_functiondef('ecl_get(text)'::regprocedure) not like '%entraineur%' then
    raise exception 'Lance d''abord sql/espace-club/supabase-espace-club.sql (version du 7 décembre), puis ce script.';
  end if;
  if to_regclass('public.mail_file') is null then
    raise exception 'La file des mails (mail_file) manque : lance d''abord sql/espace-club/supabase-modifications.sql.';
  end if;
end $$;

-- ---------- Tables ----------
create table if not exists acc_personnes (
  id                 bigint generated always as identity primary key,
  nom                text not null,
  email              text not null,
  roles              text[] not null default '{}',     -- frm_officiels, verif_open, ris
  actif              boolean not null default true,
  mdp_hash           text,                             -- null tant que l'accès n'est pas activé
  cree_le            timestamptz not null default now(),
  lien_envoye_le     timestamptz,
  active_le          timestamptz,
  derniere_connexion timestamptz
);
create unique index if not exists acc_personnes_email on acc_personnes (lower(email));

-- Entraîneurs : une ligne par club (créée par le club dans son espace)
create table if not exists acc_clubs (
  personne_id bigint not null references acc_personnes(id) on delete cascade,
  club        text not null references fac_clubs(code) on update cascade on delete cascade,
  cree_le     timestamptz not null default now(),
  primary key (personne_id, club)
);
-- « Gère les tournois reçus » (case cochée par le club, 11/12/2026) : l'entraîneur voit les tournois et plateaux organisés par le club
alter table acc_clubs add column if not exists tournois boolean not null default false;

create table if not exists acc_liens (               -- liens d'activation / de nouveau mot de passe (seul le hachage est gardé)
  hash        text primary key,
  personne_id bigint not null references acc_personnes(id) on delete cascade,
  type        text not null check (type in ('activation', 'reinit')),
  expire_le   timestamptz not null,
  utilise_le  timestamptz
);
create table if not exists acc_sessions (
  jeton       text primary key,
  personne_id bigint not null references acc_personnes(id) on delete cascade,
  expire_le   timestamptz not null
);
create table if not exists acc_essais (
  cle text not null,          -- adresse mail (connexion), 'oubli:<mail>' ou 'club:<sigle>' (mails envoyés par un club)
  ok  boolean not null,
  le  timestamptz not null default now()
);
create index if not exists acc_essais_le on acc_essais (le);

alter table acc_personnes enable row level security;
alter table acc_clubs     enable row level security;
alter table acc_liens     enable row level security;
alter table acc_sessions  enable row level security;
alter table acc_essais    enable row level security;
revoke all on acc_personnes, acc_clubs, acc_liens, acc_sessions, acc_essais from anon, authenticated;

-- Vérificateurs RIS reliés à leur accès personnel
alter table fac_saisisseurs add column if not exists personne_id bigint references acc_personnes(id) on delete set null;
-- Sessions de l'espace club ouvertes par un entraîneur (aussi dans supabase-espace-club.sql)
alter table ecl_sessions add column if not exists entraineur bigint;

-- ---------- Outils ----------
create or replace function acc_is_admin(pwd text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(pwd, '') <> '' and exists (select 1 from private_config where key = 'admin_password' and value = pwd);
$$;

create or replace function acc_role_libelle(r text) returns text
language sql immutable as $$
  select case r when 'frm_officiels' then 'Responsable des formations d''officiels (arbitre, marqueur)'
                when 'verif_open'    then 'Vérificateur des licenciés OPEN et M15 · M18 4x4'
                when 'ris'           then 'Signalement des infractions sportives (RIS)'
                when 'cde'           then 'Encadrement des stages du Centre Départemental (CDE)' else r end;
$$;

create or replace function acc_norm_mail(m text) returns text
language sql immutable as $$ select lower(trim(coalesce(m, ''))); $$;

-- Personne connectée (session valide, accès actif) ; null sinon
create or replace function acc_personne(p_jeton text) returns acc_personnes
language sql stable security definer set search_path = public as $$
  select p.* from acc_sessions s join acc_personnes p on p.id = s.personne_id
   where s.jeton = p_jeton and s.expire_le > now() and p.actif and p.mdp_hash is not null;
$$;

-- La session donne-t-elle ce rôle ? (à utiliser dans toute fonction réservée à un rôle)
create or replace function acc_a_role(p_jeton text, p_role text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select p_role = any(p.roles) from acc_personne(p_jeton) p where p.id is not null), false);
$$;

-- Mail par la file mail_file (envoyée par le script Google toutes les 5 minutes)
create or replace function acc_mail(p_a text, p_sujet text, p_texte text) returns void
language plpgsql security definer set search_path = public as $$
declare t text := p_texte || E'\n\nSportivement,\n\nComité du Var de Volley-Ball\nhttps://volley83.fr\n\n(Mail envoyé automatiquement par le site du Comité. Pour toute question : contact@volley83.fr)';
begin
  insert into mail_file (a, sujet, texte, html) values (p_a, p_sujet, t, mod_html(t));
end $$;

-- Mail d'un accès créé par un club (14/12/2026) : le pied de mail renvoie vers le club, pas vers le Comité,
-- car c'est le club qui sait pourquoi il a ouvert cet accès à son entraîneur.
create or replace function acc_club_contact(p_club text) returns text
language sql stable security definer set search_path = public as $$
  select nullif(string_agg(distinct lower(e), ' ou '), '')
    from fac_clubs f, regexp_split_to_table(coalesce(f.email, ''), '[,;\s]+') e
   where f.code = p_club and e ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$';
$$;

create or replace function acc_mail_club(p_a text, p_sujet text, p_texte text, p_club text) returns void
language plpgsql security definer set search_path = public as $$
declare k text := acc_club_contact(p_club);
        t text := p_texte || E'\n\nSportivement,\n\nComité du Var de Volley-Ball\nhttps://volley83.fr\n\n(Mail envoyé automatiquement par le site du Comité. Pour toute question sur cet accès, adressez-vous à votre club'
          || coalesce(' : ' || k, '') || '.)';
begin
  insert into mail_file (a, sujet, texte, html) values (p_a, p_sujet, t, mod_html(t));
end $$;

-- Ce à quoi la personne a accès, en clair (pour les mails)
create or replace function acc_acces_texte(p acc_personnes) returns text
language sql stable security definer set search_path = public as $$
  select string_agg('- ' || x, E'\n') from (
    select acc_role_libelle(r) as x from unnest(p.roles) r
    union all
    select 'Espace club du Comité de ' || f.nom || ' (accès entraîneur : suivi des licenciés en stage, tournois du week-end)'
      from acc_clubs k join fac_clubs f on f.code = k.club where k.personne_id = p.id) t;
$$;

-- Envoie un lien d'activation (7 jours) ou de nouveau mot de passe (24 h). Un seul lien valable à la fois.
-- p_contexte : 'ris' (reprise des vérificateurs), 'club:<sigle>' (ajout par un club) ou null
create or replace function acc_envoyer_lien(p_id bigint, p_type text, p_contexte text default null) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare p acc_personnes; l text := encode(gen_random_bytes(24), 'hex'); u text; t text; s text; club text;
begin
  select * into p from acc_personnes where id = p_id;
  if p.id is null or not p.actif then return; end if;
  delete from acc_liens where personne_id = p.id and utilise_le is null;
  insert into acc_liens (hash, personne_id, type, expire_le)
  values (encode(digest(l, 'sha256'), 'hex'), p.id, p_type, now() + case when p_type = 'activation' then interval '7 days' else interval '24 hours' end);
  u := 'https://volley83.fr/acces/#' || case when p_type = 'activation' then 'activer/' else 'reinit/' end || l;
  if p_type = 'activation' then
    if p_contexte like 'club:%' then
      select nom into club from fac_clubs where code = substr(p_contexte, 6);
      s := 'Votre accès entraîneur – ' || coalesce(club, 'Comité du Var de Volley-Ball');
      t := 'Bonjour ' || p.nom || E',\n\n' || coalesce(club, 'Votre club') || ' vous a ouvert un accès entraîneur à son espace club, sur le site du Comité du Var de Volley-Ball. '
        || E'Vous y trouverez :\n- le suivi des licenciés du club en stage (Centre Départemental, beach-volley, stages d''été) et le document des points travaillés après chaque stage ;\n- les tournois du week-end, avec l''inscription de vos équipes.';
      if exists (select 1 from acc_clubs k where k.personne_id = p.id and k.club = substr(p_contexte, 6) and k.tournois) then
        t := left(t, -1) || E' ;\n- les tournois et plateaux organisés par le club, dont il vous a confié la gestion : équipes inscrites, documents à imprimer, saisie du classement et des résultats.';
      end if;
    else
      s := 'Votre accès personnel au site du Comité du Var de Volley-Ball';
      t := 'Bonjour ' || p.nom || E',\n\nLe Comité du Var de Volley-Ball vous a ouvert un accès personnel sur son site :\n' || coalesce(acc_acces_texte(p), '');
      if p_contexte = 'ris' then
        t := t || E'\n\nCet accès remplace le code personnel que vous utilisiez pour signaler les infractions sportives. Ce code fonctionnera encore jusqu''au 31 décembre 2026.';
      end if;
    end if;
    t := t || E'\n\nPour activer votre accès et choisir votre mot de passe, ouvrez ce lien (valable 7 jours) :\n' || u
      || E'\n\nEnsuite, connectez-vous sur https://volley83.fr/acces/ avec votre adresse mail (' || p.email || ') et votre mot de passe.';
  else
    s := 'Nouveau mot de passe – site du Comité du Var de Volley-Ball';
    t := 'Bonjour ' || p.nom || E',\n\nVous avez demandé un nouveau mot de passe pour votre accès au site du Comité du Var de Volley-Ball. Ouvrez ce lien (valable 24 heures) pour le choisir :\n'
      || u || E'\n\nSi vous n''avez rien demandé, ignorez ce mail : votre mot de passe actuel reste valable.';
  end if;
  if p_type = 'activation' and p_contexte like 'club:%' then perform acc_mail_club(p.email, s, t, substr(p_contexte, 6));
  else perform acc_mail(p.email, s, t); end if;
  update acc_personnes set lien_envoye_le = now() where id = p.id;
end $$;

-- Mail d'information quand un accès est ajouté à une personne déjà activée (pas de lien)
create or replace function acc_mail_ajout(p_id bigint, p_quoi text) returns void
language plpgsql security definer set search_path = public as $$
declare p acc_personnes;
begin
  select * into p from acc_personnes where id = p_id;
  if p.id is null or not p.actif or p.mdp_hash is null then return; end if;
  perform acc_mail(p.email, 'Nouvel accès sur le site du Comité du Var de Volley-Ball',
    'Bonjour ' || p.nom || E',\n\nUn nouvel accès a été ajouté à votre compte :\n- ' || p_quoi
    || E'\n\nConnectez-vous comme d''habitude sur https://volley83.fr/acces/ avec votre adresse mail et votre mot de passe.');
end $$;

-- Même mail, quand c'est un club qui ajoute l'accès (pied de mail vers le club)
create or replace function acc_mail_ajout(p_id bigint, p_quoi text, p_club text) returns void
language plpgsql security definer set search_path = public as $$
declare p acc_personnes;
begin
  select * into p from acc_personnes where id = p_id;
  if p.id is null or not p.actif or p.mdp_hash is null then return; end if;
  perform acc_mail_club(p.email, 'Nouvel accès sur le site du Comité du Var de Volley-Ball',
    'Bonjour ' || p.nom || E',\n\nUn nouvel accès a été ajouté à votre compte :\n- ' || p_quoi
    || E'\n\nConnectez-vous comme d''habitude sur https://volley83.fr/acces/ avec votre adresse mail et votre mot de passe.', p_club);
end $$;

-- Rôle ris : la personne a toujours une ligne dans fac_saisisseurs (ses signalements y sont rattachés)
create or replace function acc_lier_saisisseur(p_id bigint) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare p acc_personnes; sid bigint; c text;
begin
  select * into p from acc_personnes where id = p_id;
  if p.id is null or not ('ris' = any(p.roles)) then return; end if;
  select id into sid from fac_saisisseurs where personne_id = p.id order by actif desc, id limit 1;
  if sid is null then
    select id into sid from fac_saisisseurs where personne_id is null and acc_norm_mail(email) = acc_norm_mail(p.email) order by actif desc, id limit 1;
  end if;
  if sid is null then
    loop
      c := 'P' || upper(encode(gen_random_bytes(6), 'hex'));   -- code interne, jamais transmis
      exit when not exists (select 1 from fac_saisisseurs where code = c);
    end loop;
    insert into fac_saisisseurs (nom, email, code, actif) values (p.nom, p.email, c, true) returning id into sid;
  end if;
  update fac_saisisseurs set personne_id = p.id, nom = p.nom, email = p.email, actif = true where id = sid;
end $$;

-- ---------- Connexion de la personne ----------
create or replace function acc_ouvrir_session(p_id bigint) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare j text := encode(gen_random_bytes(24), 'hex');
begin
  delete from acc_sessions where expire_le < now();
  insert into acc_sessions (jeton, personne_id, expire_le) values (j, p_id, now() + interval '30 days');
  update acc_personnes set derniere_connexion = now() where id = p_id;
  return j;
end $$;

create or replace function acc_moi(p_jeton text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare p acc_personnes := acc_personne(p_jeton);
begin
  if p.id is null then raise exception 'Session expirée : reconnectez-vous'; end if;
  return jsonb_build_object('nom', p.nom, 'email', p.email,
    'roles', (select coalesce(jsonb_agg(jsonb_build_object('code', r, 'libelle', acc_role_libelle(r))), '[]') from unnest(p.roles) r),
    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', f.code, 'nom', f.nom) order by f.nom), '[]')
                from acc_clubs k join fac_clubs f on f.code = k.club where k.personne_id = p.id and f.actif));
end $$;

-- Pas d'exception en cas d'échec (elle annulerait l'enregistrement de l'essai raté)
create or replace function acc_login(p_email text, p_mdp text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare m text := acc_norm_mail(p_email); p acc_personnes; j text;
begin
  delete from acc_essais where le < now() - interval '1 day';
  if (select count(*) from acc_essais where not ok and cle = m and le > now() - interval '15 minutes') >= 8
     or (select count(*) from acc_essais where not ok and cle not like '%:%' and le > now() - interval '15 minutes') >= 60 then
    return jsonb_build_object('erreur', 'Trop d''essais : réessayez dans un quart d''heure');
  end if;
  select * into p from acc_personnes where lower(email) = m;
  if p.id is null or not p.actif or p.mdp_hash is null or p.mdp_hash <> crypt(coalesce(p_mdp, ''), p.mdp_hash) then
    insert into acc_essais (cle, ok) values (m, false);
    if p.id is not null and p.actif and p.mdp_hash is null then
      return jsonb_build_object('erreur', 'Votre accès n''est pas encore activé : utilisez le lien reçu par mail, ou « Mot de passe oublié » pour en recevoir un nouveau.');
    end if;
    return jsonb_build_object('erreur', 'Adresse mail ou mot de passe incorrect');
  end if;
  insert into acc_essais (cle, ok) values (m, true);
  j := acc_ouvrir_session(p.id);
  return jsonb_build_object('jeton', j) || acc_moi(j);
end $$;

create or replace function acc_logout(p_jeton text) returns void
language sql security definer set search_path = public as $$
  delete from acc_sessions where jeton = p_jeton;
$$;

create or replace function acc_mdp(p_jeton text, p_ancien text, p_nouveau text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare p acc_personnes := acc_personne(p_jeton);
begin
  if p.id is null then raise exception 'Session expirée : reconnectez-vous'; end if;
  if p.mdp_hash <> crypt(coalesce(p_ancien, ''), p.mdp_hash) then raise exception 'Mot de passe actuel incorrect'; end if;
  if length(coalesce(p_nouveau, '')) < 8 then raise exception 'Le nouveau mot de passe doit faire au moins 8 caractères'; end if;
  update acc_personnes set mdp_hash = crypt(p_nouveau, gen_salt('bf')) where id = p.id;
  delete from acc_sessions where personne_id = p.id and jeton <> p_jeton;
end $$;

-- Mot de passe oublié : même réponse que l'adresse existe ou non
create or replace function acc_oubli(p_email text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m text := acc_norm_mail(p_email); p acc_personnes;
begin
  if (select count(*) from acc_essais where cle = 'oubli:' || m and le > now() - interval '1 hour') < 3 then
    insert into acc_essais (cle, ok) values ('oubli:' || m, true);
    select * into p from acc_personnes where lower(email) = m and actif;
    if p.id is not null then
      perform acc_envoyer_lien(p.id, case when p.mdp_hash is null then 'activation' else 'reinit' end);
    end if;
  end if;
  return jsonb_build_object('message', 'Si cette adresse correspond à un accès, un mail vient d''être envoyé avec un lien pour choisir votre mot de passe. Pensez à regarder dans les indésirables.');
end $$;

create or replace function acc_lien_info(p_lien text) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare l acc_liens; p acc_personnes;
begin
  select * into l from acc_liens where hash = encode(digest(coalesce(p_lien, ''), 'sha256'), 'hex');
  if l.hash is null then return jsonb_build_object('erreur', 'Ce lien n''est pas valable. Il a peut-être été remplacé par un lien plus récent.'); end if;
  if l.utilise_le is not null then return jsonb_build_object('erreur', 'Ce lien a déjà servi. Connectez-vous avec votre mot de passe, ou utilisez « Mot de passe oublié ».'); end if;
  if l.expire_le < now() then return jsonb_build_object('erreur', 'Ce lien a expiré. Utilisez « Mot de passe oublié » pour en recevoir un nouveau.'); end if;
  select * into p from acc_personnes where id = l.personne_id;
  if not p.actif then return jsonb_build_object('erreur', 'Cet accès a été désactivé par le Comité.'); end if;
  return jsonb_build_object('type', l.type, 'nom', p.nom, 'email', p.email);
end $$;

create or replace function acc_definir_mdp(p_lien text, p_mdp text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare i jsonb := acc_lien_info(p_lien); l acc_liens; j text;
begin
  if i ? 'erreur' then raise exception '%', i->>'erreur'; end if;
  if length(coalesce(p_mdp, '')) < 8 then raise exception 'Le mot de passe doit faire au moins 8 caractères'; end if;
  select * into l from acc_liens where hash = encode(digest(p_lien, 'sha256'), 'hex');
  update acc_liens set utilise_le = now() where hash = l.hash;
  update acc_personnes set mdp_hash = crypt(p_mdp, gen_salt('bf')), active_le = coalesce(active_le, now()) where id = l.personne_id;
  delete from acc_sessions where personne_id = l.personne_id;
  j := acc_ouvrir_session(l.personne_id);
  return jsonb_build_object('jeton', j) || acc_moi(j);
end $$;

-- Entraîneur : ouvre une session de l'espace club du Comité (suivi des stages et tournois du week-end)
create or replace function acc_ecl_entrer(p_jeton text, p_club text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare p acc_personnes := acc_personne(p_jeton); f fac_clubs; j text := encode(gen_random_bytes(24), 'hex');
begin
  if p.id is null then raise exception 'Session expirée : reconnectez-vous'; end if;
  select f2.* into f from acc_clubs k join fac_clubs f2 on f2.code = k.club where k.personne_id = p.id and k.club = p_club and f2.actif;
  if f.code is null then raise exception 'Vous n''avez pas d''accès entraîneur pour ce club'; end if;
  delete from ecl_sessions where expire_le < now();
  insert into ecl_sessions (jeton, club, expire_le, entraineur) values (j, f.code, now() + interval '30 days', p.id);
  return jsonb_build_object('jeton', j, 'club', f.code, 'nom', f.nom);
end $$;

-- ---------- Le club gère ses entraîneurs (espace club du Comité) ----------
create or replace function acc_club_entraineurs(p_jeton text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c text := ecl_club(p_jeton);   -- session du club (ou aperçu Comité) ; refusé aux accès organisateur et entraîneur
begin
  return (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nom', p.nom, 'email', p.email, 'actif', p.actif,
            'active_le', p.active_le, 'lien_envoye_le', p.lien_envoye_le, 'derniere_connexion', p.derniere_connexion, 'ajoute_le', k.cree_le,
            'tournois', k.tournois)
            order by p.nom), '[]')
            from acc_clubs k join acc_personnes p on p.id = k.personne_id where k.club = c);
end $$;

-- p = {action:'ajouter', nom, email} | {action:'renvoyer', id} | {action:'retirer', id} | {action:'tournois', id, valeur}
create or replace function acc_club_entraineur(p_jeton text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton); a text := p->>'action'; m text := acc_norm_mail(p->>'email'); n text := trim(coalesce(p->>'nom', ''));
        pid bigint := nullif(p->>'id', '')::bigint; pr acc_personnes; f fac_clubs;
begin
  select * into f from fac_clubs where code = c;
  if a in ('ajouter', 'renvoyer') then
    if (select count(*) from acc_essais where cle = 'club:' || c and le > now() - interval '1 day') >= 20 then
      raise exception 'Trop de mails envoyés aujourd''hui pour votre club : réessayez demain';
    end if;
  end if;
  if a = 'ajouter' then
    if n = '' then raise exception 'Indiquez le nom de l''entraîneur'; end if;
    if m !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Adresse mail incorrecte'; end if;
    if (select count(*) from acc_clubs where club = c) >= 40 then raise exception 'Nombre maximum d''entraîneurs atteint (40)'; end if;
    select * into pr from acc_personnes where lower(email) = m;
    if pr.id is null then
      insert into acc_personnes (nom, email) values (n, m) returning * into pr;
    elsif not pr.actif then
      raise exception 'Cette adresse a un accès désactivé par le Comité : écrivez à contact@volley83.fr';
    end if;
    if exists (select 1 from acc_clubs where personne_id = pr.id and club = c) then raise exception 'Cet entraîneur a déjà un accès pour votre club'; end if;
    insert into acc_clubs (personne_id, club) values (pr.id, c);
    insert into acc_essais (cle, ok) values ('club:' || c, true);
    if pr.mdp_hash is null then perform acc_envoyer_lien(pr.id, 'activation', 'club:' || c);
    else perform acc_mail_ajout(pr.id, 'Espace club du Comité de ' || f.nom || ' (accès entraîneur : suivi des licenciés en stage, tournois du week-end)', c); end if;
    return jsonb_build_object('id', pr.id, 'deja_active', pr.mdp_hash is not null);
  end if;
  if not exists (select 1 from acc_clubs where personne_id = pid and club = c) then raise exception 'Entraîneur introuvable'; end if;
  select * into pr from acc_personnes where id = pid;
  if a = 'renvoyer' then
    if pr.mdp_hash is not null then raise exception 'Cet accès est déjà activé : en cas d''oubli, l''entraîneur utilise « Mot de passe oublié »'; end if;
    insert into acc_essais (cle, ok) values ('club:' || c, true);
    perform acc_envoyer_lien(pid, 'activation', 'club:' || c);
    return '{}'::jsonb;
  elsif a = 'tournois' then
    -- mail à l'entraîneur quand le club lui confie la gestion des tournois reçus (case cochée, pas décochée)
    if coalesce((p->>'valeur')::boolean, false) and pr.actif
       and exists (select 1 from acc_clubs where personne_id = pid and club = c and not tournois) then
      perform acc_mail_club(pr.email, 'Gestion des tournois reçus – ' || f.nom,
        'Bonjour ' || pr.nom || E',\n\n' || f.nom || E' vous a confié la gestion des tournois et plateaux qu''il organise. Dans son espace club du Comité, vous trouverez désormais pour chacun :\n- les équipes inscrites ;\n- les documents à imprimer ;\n- la saisie du classement et des résultats.\n\n'
        || case when pr.mdp_hash is null
             then 'Activez d''abord votre accès avec le lien reçu par mail. S''il n''est plus valable, demandez à votre club de vous le renvoyer.'
             else 'Connectez-vous comme d''habitude sur https://volley83.fr/acces/ avec votre adresse mail et votre mot de passe.' end, c);
    end if;
    update acc_clubs set tournois = coalesce((p->>'valeur')::boolean, false) where personne_id = pid and club = c;
    return '{}'::jsonb;
  elsif a = 'retirer' then
    delete from acc_clubs where personne_id = pid and club = c;
    delete from ecl_sessions where club = c and entraineur = pid;
    -- plus aucun accès : le compte est supprimé
    delete from acc_personnes where id = pid and cardinality(roles) = 0 and not exists (select 1 from acc_clubs where personne_id = pid);
    return '{}'::jsonb;
  end if;
  raise exception 'Action inconnue';
end $$;

-- ---------- Gestion par le Comité (Espace Comité › Accès personnels) ----------
create or replace function acc_admin_get(pwd text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not acc_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return jsonb_build_object(
    'personnes', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nom', p.nom, 'email', p.email, 'roles', to_jsonb(p.roles), 'actif', p.actif,
                    'cree_le', p.cree_le, 'lien_envoye_le', p.lien_envoye_le, 'active_le', p.active_le, 'derniere_connexion', p.derniere_connexion,
                    'lien_valable', exists (select 1 from acc_liens l where l.personne_id = p.id and l.utilise_le is null and l.expire_le > now()),
                    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', k.club, 'nom', f.nom, 'ajoute_le', k.cree_le) order by f.nom), '[]')
                                from acc_clubs k join fac_clubs f on f.code = k.club where k.personne_id = p.id)) order by p.nom), '[]')
                  from acc_personnes p),
    -- anciens codes RIS pas encore reliés à un accès personnel
    'saisisseurs', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'nom', s.nom, 'email', s.email) order by s.nom), '[]')
                      from fac_saisisseurs s where s.actif and s.personne_id is null),
    'roles', (select jsonb_agg(jsonb_build_object('code', r, 'libelle', acc_role_libelle(r))) from unnest(array['frm_officiels', 'ris', 'verif_open', 'cde']) r));
end $$;

-- p = {id?, nom, email, roles[], saisisseur_id?} (création / modification)
--   | {id, action:'actif', actif} | {id, action:'envoyer'} | {id, action:'supprimer'} | {id, action:'retirer_club', club}
create or replace function acc_admin_personne(pwd text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare pid bigint := nullif(p->>'id', '')::bigint; a text := coalesce(p->>'action', 'enregistrer'); m text := acc_norm_mail(p->>'email');
        rs text[]; avant acc_personnes; pr acc_personnes; sid bigint := nullif(p->>'saisisseur_id', '')::bigint; nouv text[];
begin
  if not acc_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if pid is not null then select * into avant from acc_personnes where id = pid; if avant.id is null then raise exception 'Accès introuvable'; end if; end if;
  if a = 'enregistrer' then
    if coalesce(trim(p->>'nom'), '') = '' then raise exception 'Indiquez le nom'; end if;
    if m !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Adresse mail incorrecte'; end if;
    select coalesce(array_agg(distinct r), '{}') into rs from jsonb_array_elements_text(coalesce(p->'roles', '[]')) r
     where r in ('frm_officiels', 'verif_open', 'ris', 'cde');
    if exists (select 1 from acc_personnes where lower(email) = m and id is distinct from pid) then
      raise exception 'Cette adresse a déjà un accès : modifiez-le plutôt';
    end if;
    if pid is null then
      insert into acc_personnes (nom, email, roles) values (trim(p->>'nom'), m, rs) returning id into pid;
    else
      update acc_personnes set nom = trim(p->>'nom'), email = m, roles = rs where id = pid;
    end if;
    if sid is not null then update fac_saisisseurs set personne_id = pid where id = sid and personne_id is null; end if;
    perform acc_lier_saisisseur(pid);
    update fac_saisisseurs set actif = false where personne_id = pid and not ('ris' = any(rs));   -- rôle ris retiré
    select * into pr from acc_personnes where id = pid;
    -- rôle ajouté à une personne déjà activée : simple mail d'information
    select array_agg(r) into nouv from unnest(rs) r where avant.id is not null and not (r = any(avant.roles));
    if pr.mdp_hash is not null and nouv is not null then
      perform acc_mail_ajout(pid, (select string_agg(acc_role_libelle(r), E'\n- ') from unnest(nouv) r));
    end if;
    return jsonb_build_object('id', pid);
  end if;
  if a = 'actif' then
    update acc_personnes set actif = coalesce((p->>'actif')::boolean, true) where id = pid;
    if not coalesce((p->>'actif')::boolean, true) then
      delete from acc_sessions where personne_id = pid; delete from ecl_sessions where entraineur = pid;
    end if;
  elsif a = 'envoyer' then
    if avant.mdp_hash is null then perform acc_envoyer_lien(pid, 'activation', case when 'ris' = any(avant.roles) then 'ris' end);
    else perform acc_envoyer_lien(pid, 'reinit'); end if;
  elsif a = 'retirer_club' then
    delete from acc_clubs where personne_id = pid and club = p->>'club';
    delete from ecl_sessions where entraineur = pid and club = p->>'club';
  elsif a = 'supprimer' then
    update fac_saisisseurs set actif = false where personne_id = pid;   -- ses signalements restent
    delete from ecl_sessions where entraineur = pid;
    delete from acc_personnes where id = pid;
  else raise exception 'Action inconnue';
  end if;
  return jsonb_build_object('id', pid);
end $$;

-- Envoi groupé du lien d'activation : personnes actives, pas encore activées, sans lien en cours de validité
create or replace function acc_admin_envoyer_groupe(pwd text, p_role text) returns int
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  if not acc_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  for r in select p.id, p.roles from acc_personnes p
            where p.actif and p.mdp_hash is null and (p_role is null or p_role = any(p.roles))
              and not exists (select 1 from acc_liens l where l.personne_id = p.id and l.utilise_le is null and l.expire_le > now())
  loop
    perform acc_envoyer_lien(r.id, 'activation', case when 'ris' = any(r.roles) then 'ris' end);
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------- Signalement des infractions (page /ris/) ----------
-- Accès personnel avec le rôle ris ; l'ancien code personnel est accepté jusqu'au 31/12/2026 inclus.
-- (même définition dans sql/facturation/supabase-facturation.sql)
create or replace function fac_signal_qui(p_code text) returns fac_saisisseurs
language plpgsql stable security definer set search_path = public as $$
declare u fac_saisisseurs; pid bigint;
begin
  if to_regclass('public.acc_sessions') is not null and length(coalesce(p_code, '')) > 20 then
    execute 'select p.id from acc_sessions s join acc_personnes p on p.id = s.personne_id
              where s.jeton = $1 and s.expire_le > now() and p.actif and p.mdp_hash is not null and ''ris'' = any(p.roles)'
      into pid using p_code;
    if pid is not null then
      select * into u from fac_saisisseurs where actif and personne_id = pid order by id limit 1;
      return u;
    end if;
    return null;
  end if;
  if now() < timestamptz '2027-01-01 00:00:00 Europe/Paris' then
    select * into u from fac_saisisseurs where actif and upper(code) = upper(trim(p_code));
  end if;
  return u;
end $$;

-- ---------- Formations : responsable des formations d'officiels ----------
-- (même définition dans sql/formations/supabase-formations.sql) ; l'ancien mot de passe commun n'est plus accepté
create or replace function frm_is_resp(pwd text) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare ok boolean := false;
begin
  if to_regprocedure('acc_a_role(text,text)') is not null then
    execute 'select acc_a_role($1, ''frm_officiels'')' into ok using pwd;
  end if;
  return coalesce(ok, false);
end $$;
delete from private_config where key = 'frm_responsable';

-- ---------- Suivi des licenciés en stage : ouvert aussi aux entraîneurs ----------
-- (dernière version, identique à sql/stages/supabase-non-reponse.sql du 08/12 : remplaçants « tard », date limite personnelle)
create or replace function ecl_stages(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_suivi(p_jeton);
begin
  return (select coalesce(jsonb_agg(x order by x->>'date_debut' desc), '[]') from (
    select jsonb_build_object(
      'id', s.id, 'titre', s.titre, 'type', coalesce(s.type, 'cde'), 'inscription', coalesce(s.inscription, false),
      'date_debut', s.date_debut, 'date_fin', s.date_fin, 'lieu', s.lieu, 'date_limite', s.date_limite,
      'termine', coalesce(s.date_fin, s.date_debut) < current_date,
      'points_url', case when coalesce(s.date_fin, s.date_debut) < current_date then s.points_url end,
      'enfants', (select jsonb_agg(jsonb_build_object('nom', e.nom, 'prenom', e.prenom, 'sexe', e.sexe, 'statut', v.statut, 'reponse', v.reponse, 'non_reponse', coalesce(v.non_reponse, false), 'tard', s.date_limite is not null and v.created_at::date > s.date_limite, 'limite', case when s.date_limite is null then null when v.created_at::date > s.date_limite then v.created_at::date + 7 else s.date_limite end,
                                                      'rang', v.rang_attente, 'jours', v.jours)
                                   order by v.statut, v.rang_attente, e.nom, e.prenom)
                    from stg_convocations v join stg_enfants e on e.id = v.enfant_id
                   where v.stage_id = s.id and stg_club_de(e.club) = c)) as x
      from stg_stages s
     where s.actif and coalesce(s.date_fin, s.date_debut) >= ecl_debut_saison()
       and exists (select 1 from stg_convocations v join stg_enfants e on e.id = v.enfant_id
                    where v.stage_id = s.id and stg_club_de(e.club) = c)) t);
end $$;

-- ---------- Reprise des vérificateurs RIS qui ont une adresse mail (aucun mail envoyé ici) ----------
do $$
declare s record; pid bigint;
begin
  for s in select * from fac_saisisseurs where actif and personne_id is null and acc_norm_mail(email) ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' order by id loop
    select id into pid from acc_personnes where lower(email) = acc_norm_mail(s.email);
    if pid is null then
      insert into acc_personnes (nom, email, roles) values (s.nom, acc_norm_mail(s.email), array['ris']) returning id into pid;
    else
      update acc_personnes set roles = array(select distinct unnest(roles || array['ris'])) where id = pid;
    end if;
    if not exists (select 1 from fac_saisisseurs where personne_id = pid) then
      update fac_saisisseurs set personne_id = pid where id = s.id;
    end if;
  end loop;
end $$;

-- ---------- Droits ----------
revoke execute on function acc_is_admin(text), acc_personne(text), acc_a_role(text, text), acc_mail(text, text, text), acc_acces_texte(acc_personnes),
  acc_envoyer_lien(bigint, text, text), acc_mail_ajout(bigint, text), acc_mail_ajout(bigint, text, text), acc_club_contact(text), acc_mail_club(text, text, text, text), acc_lier_saisisseur(bigint), acc_ouvrir_session(bigint),
  fac_signal_qui(text), frm_is_resp(text)
  from public, anon, authenticated;
grant execute on function
  acc_login(text, text), acc_logout(text), acc_moi(text), acc_mdp(text, text, text), acc_oubli(text),
  acc_lien_info(text), acc_definir_mdp(text, text), acc_ecl_entrer(text, text),
  acc_club_entraineurs(text), acc_club_entraineur(text, jsonb),
  acc_admin_get(text), acc_admin_personne(text, jsonb), acc_admin_envoyer_groupe(text, text),
  ecl_stages(text)
to anon, authenticated;

-- Bilan
select (select count(*) from acc_personnes where 'ris' = any(roles)) as verificateurs_ris_repris,
       (select count(*) from fac_saisisseurs where actif and personne_id is null) as codes_ris_sans_adresse_mail;
