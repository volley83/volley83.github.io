-- =====================================================================
--  Demandes de modification des tournois des championnats jeunes (M11 à M18)
--  depuis l'espace club, et mails automatiques envoyés par le Gmail du Comité.
--
--  Règles décidées avec Clément (30/11/2026) :
--  - tout club qui a une équipe dans le tournoi peut demander (date, horaire,
--    gymnase, commentaire) ; le Comité aussi, depuis son accès ;
--  - tous les autres clubs du tournoi répondent (accepter / refuser) dans les 7 jours ;
--    sans réponse au bout de 7 jours (au plus tard le vendredi 14 h précédant le
--    tournoi, pour que tout soit réglé avant le week-end), le club est réputé
--    d'accord (accord tacite, ajout du 30/11/2026) ;
--  - plus de demande de club à partir du jeudi 18 h précédant le tournoi ;
--  - le Comité décide ensuite (il peut trancher même en cas de refus), puis
--    reporte la modification sur le site FF Volley ;
--  - demande à moins de 10 jours (J-10) = hors délai (30 €), changement de date
--    à une date ULTÉRIEURE = report (20 €) : proposés au RIS à l'acceptation, le Comité valide.
--  - mails : file d'attente « mail_file », vidée toutes les 5 minutes par un
--    script Google installé sur volley83@gmail.com (scripts/apps-script-mails.gs).
--
--  À lancer dans Supabase › SQL Editor (coller tout › Run), APRÈS le script
--  de l'espace club. Relançable sans risque : rien n'est supprimé.
--  À la fin, le script affiche la clé à copier dans le script Google.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------- Tables ----------
create table if not exists mod_demandes (
  id           bigint generated always as identity primary key,
  saison       text not null,
  categorie    text not null,               -- « M11 FÉMININ »
  poule        text not null,               -- code FF Volley de la poule : PFD
  poule_titre  text,
  journee      text not null,               -- « Tournoi 03 »
  date_init    date not null,
  heure_init   text,
  lieu_init    text,
  date_new     date,                        -- null = inchangé
  heure_new    text,
  lieu_new     text,
  commentaire  text,
  demandeur    text not null,               -- sigle du club, ou COMITE
  clubs        text[] not null default '{}', -- clubs qui doivent répondre (tous les participants sauf le demandeur)
  statut       text not null default 'attente' check (statut in ('attente', 'acceptee', 'refusee', 'annulee')),
  hors_delai   boolean not null default false,
  report       boolean not null default false,
  motif        text,                        -- motif de la décision du Comité
  decide_le    timestamptz,
  penalites    text,                        -- pénalités envoyées au RIS (texte)
  ffvb_fait    boolean not null default false,
  ffvb_le      timestamptz,
  relance_le   timestamptz,
  cree_le      timestamptz not null default now()
);
create index if not exists mod_demandes_tournoi on mod_demandes(poule, journee);

create table if not exists mod_reponses (
  demande_id  bigint not null references mod_demandes(id) on delete cascade,
  club        text not null,
  reponse     text not null check (reponse in ('accepte', 'refuse')),
  commentaire text,
  le          timestamptz not null default now(),
  primary key (demande_id, club)
);

-- File des mails automatiques (vidée par le script Google du Gmail du Comité)
create table if not exists mail_file (
  id          bigint generated always as identity primary key,
  a           text not null,                -- destinataire(s) visibles
  cci         text,                         -- copie cachée
  sujet       text not null,
  texte       text not null,
  html        text not null,
  cree_le     timestamptz not null default now(),
  envoye_le   timestamptz,
  essais      int not null default 0,
  erreur      text
);
alter table mod_reponses add column if not exists tacite boolean not null default false;   -- accord tacite : pas de réponse dans le délai

create index if not exists mail_file_attente on mail_file(id) where envoye_le is null;

alter table mod_demandes enable row level security;
alter table mod_reponses enable row level security;
alter table mail_file    enable row level security;
revoke all on mod_demandes, mod_reponses, mail_file from anon, authenticated;

-- Clé secrète du script Google (créée une seule fois)
insert into private_config (key, value) values ('mail_cle', encode(extensions.gen_random_bytes(18), 'hex'))
on conflict (key) do nothing;

-- ---------- Outils ----------
create or replace function mod_saison(d date) returns text
language sql immutable as $$
  select case when extract(month from d) >= 8 then extract(year from d)::int || '-' || (extract(year from d)::int + 1)
              else (extract(year from d)::int - 1) || '-' || extract(year from d)::int end;
$$;

-- « samedi 12 décembre 2026 »
create or replace function mod_jour(d date) returns text
language sql immutable as $$
  select case when d is null then '' else
    (array['dimanche','lundi','mardi','mercredi','jeudi','vendredi','samedi'])[extract(dow from d)::int + 1] || ' ' ||
    extract(day from d)::int || case when extract(day from d) = 1 then 'er' else '' end || ' ' ||
    (array['janvier','février','mars','avril','mai','juin','juillet','août','septembre','octobre','novembre','décembre'])[extract(month from d)::int] || ' ' ||
    extract(year from d)::int end;
$$;

create or replace function mod_nom(c text) returns text
language sql stable security definer set search_path = public as $$
  select case when c = 'COMITE' then 'Comité du Var de Volley-Ball' else coalesce((select nom from fac_clubs where code = c), c) end;
$$;

-- Adresses des clubs (contacts généraux de la Facturation), séparées par des virgules
create or replace function mod_mails(cs text[]) returns text
language sql stable security definer set search_path = public as $$
  select string_agg(distinct lower(trim(e)), ',')
    from fac_clubs f, unnest(string_to_array(coalesce(f.email, ''), ',')) e
   where f.code = any(cs) and trim(e) like '%@%';
$$;

create or replace function mod_html(t text) returns text
language sql immutable as $$
  select '<div style="font-family: Garamond, ''EB Garamond'', ''Times New Roman'', serif; font-size: 13pt; color: #1a1a1a">'
    || regexp_replace(
         regexp_replace(replace(replace(replace(t, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'),
           '(https?://[^\s<]+)', '<a href="\1">\1</a>', 'g'),
         E'\n', '<br>', 'g')
    || '</div>';
$$;

create or replace function mail_ajouter(p_a text, p_cci text, p_sujet text, p_texte text) returns void
language plpgsql security definer set search_path = public as $$
declare t text := p_texte || E'\n\nSportivement,\n\nComité du Var de Volley-Ball\nLa Commission Sportive\nhttps://volley83.fr\n\n(Mail envoyé automatiquement par le site du Comité.)';
begin
  if coalesce(trim(p_a), '') = '' and coalesce(trim(p_cci), '') = '' then return; end if;
  insert into mail_file (a, cci, sujet, texte, html)
  values (coalesce(nullif(trim(p_a), ''), 'volley83@gmail.com'), nullif(trim(p_cci), ''), p_sujet, t, mod_html(t));
end $$;

-- Description d'une demande (pour les mails)
create or replace function mod_texte(d mod_demandes) returns text
language sql stable security definer set search_path = public as $$
  select initcap(lower(d.categorie)) || ' – ' || d.journee || coalesce(' (' || nullif(d.poule_titre, '') || ')', '') || E'\n'
    || 'Prévu : ' || mod_jour(d.date_init) || coalesce(' à ' || replace(nullif(d.heure_init, ''), ':', 'h'), '') || coalesce(', ' || nullif(d.lieu_init, ''), '') || E'\n'
    || 'Demandé : '
    || concat_ws(' ; ',
         case when d.date_new is not null then 'date → ' || mod_jour(d.date_new) end,
         case when nullif(d.heure_new, '') is not null then 'horaire → ' || replace(d.heure_new, ':', 'h') end,
         case when nullif(d.lieu_new, '') is not null then 'gymnase → ' || d.lieu_new end) || E'\n'
    || 'Demande de : ' || mod_nom(d.demandeur)
    || coalesce(E'\nMotif : ' || nullif(trim(d.commentaire), ''), '');
$$;

create or replace function mod_sujet(d mod_demandes, prefixe text) returns text
language sql stable as $$
  select prefixe || ' – ' || initcap(lower(d.categorie)) || ', ' || d.journee || ' du ' || mod_jour(d.date_init);
$$;

-- Vendredi qui précède le tournoi (samedi ou dimanche → le vendredi d'avant)
create or replace function mod_vendredi(d date) returns date
language sql immutable as $$
  select (d - 1) - ((extract(dow from d - 1)::int - 5 + 7) % 7);
$$;

-- Date limite de réponse des clubs : 7 jours après la demande, au plus tard le vendredi 14 h précédant le tournoi
create or replace function mod_echeance(d mod_demandes) returns timestamptz
language sql stable as $$
  select least(d.cree_le + interval '7 days',
               (mod_vendredi(least(d.date_init, coalesce(d.date_new, d.date_init))) + time '14:00') at time zone 'Europe/Paris');
$$;

-- Plus de demande d'un club à partir du jeudi 18 h précédant le tournoi
create or replace function mod_cloture(d date) returns timestamptz
language sql immutable as $$
  select ((mod_vendredi(d) - 1) + time '18:00') at time zone 'Europe/Paris';
$$;

-- « jeudi 3 décembre à 12h »
create or replace function mod_quand(t timestamptz) returns text
language sql stable as $$
  select mod_jour((t at time zone 'Europe/Paris')::date) || ' à ' || to_char(t at time zone 'Europe/Paris', 'HH24"h"MI');
$$;

-- Accords tacites : clubs sans réponse après l'échéance (lancé à chaque lecture et par le script Google toutes les 5 min)
create or replace function mod_echeances() returns void
language plpgsql security definer set search_path = public as $$
declare d mod_demandes; n int;
begin
  for d in select * from mod_demandes where statut = 'attente' and mod_echeance(mod_demandes) < now() loop
    insert into mod_reponses (demande_id, club, reponse, commentaire, tacite)
    select d.id, c, 'accepte', 'Sans réponse dans le délai : accord tacite', true from unnest(d.clubs) c
    on conflict (demande_id, club) do nothing;
    get diagnostics n = row_count;
    if n > 0 then perform mod_apres_reponse(d.id); end if;
  end loop;
end $$;

-- Demande vue par un club ou par le Comité
create or replace function mod_json(d mod_demandes) returns jsonb
language sql stable security definer set search_path = public as $$
  select to_jsonb(d) || jsonb_build_object(
    'demandeur_nom', mod_nom(d.demandeur), 'echeance', mod_echeance(d),
    'reponses', coalesce((select jsonb_agg(jsonb_build_object('club', c, 'nom', mod_nom(c),
                    'reponse', r.reponse, 'commentaire', r.commentaire, 'le', r.le, 'tacite', coalesce(r.tacite, false)) order by mod_nom(c))
                  from unnest(d.clubs) c left join mod_reponses r on r.demande_id = d.id and r.club = c), '[]'));
$$;

-- Après une réponse : tout le monde a accepté → mail au Comité « à valider »
create or replace function mod_apres_reponse(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare d mod_demandes;
begin
  select * into d from mod_demandes where id = p_id;
  if d.statut = 'attente' and not exists (select 1 from unnest(d.clubs) c where not exists
       (select 1 from mod_reponses r where r.demande_id = d.id and r.club = c and r.reponse = 'accepte')) then
    perform mail_ajouter('volley83@gmail.com', null, mod_sujet(d, 'À valider : modification acceptée par tous les clubs'),
      E'Tous les clubs ont accepté la demande de modification suivante'
      || case when exists (select 1 from mod_reponses r where r.demande_id = d.id and r.tacite) then
           ' (dont ' || (select string_agg(mod_nom(r.club), ', ') from mod_reponses r where r.demande_id = d.id and r.tacite) || ', sans réponse dans le délai de 7 jours : accord tacite)' else '' end
      || E' :\n\n' || mod_texte(d)
      || E'\n\nÀ valider dans l''espace club du Comité, accès Comité : https://volley83.fr/espace-club/#comite');
  end if;
end $$;

-- Création d'une demande (club ou Comité). p = {categorie, poule, poule_titre, journee, date_init, heure_init, lieu_init,
--   date_new, heure_new, lieu_new, commentaire, clubs: [sigles de tous les clubs du tournoi]}
drop function if exists mod_creer(text, jsonb);   -- remplacée par la version à 3 paramètres (30/11/2026)
-- p_sans_mail : demande du Comité validée tout de suite (un seul mail, celui de la décision)
create or replace function mod_creer(p_demandeur text, p jsonb, p_sans_mail boolean default false) returns bigint
language plpgsql security definer set search_path = public as $$
declare d mod_demandes; tous text[]; v_id bigint; di date := (p->>'date_init')::date; dn date := nullif(p->>'date_new', '')::date;
begin
  select coalesce(array_agg(distinct upper(trim(x))), '{}') into tous from jsonb_array_elements_text(coalesce(p->'clubs', '[]')) x where trim(x) <> '';
  if p_demandeur <> 'COMITE' and not (p_demandeur = any(tous)) then raise exception 'Votre club n''a pas d''équipe dans ce tournoi'; end if;
  if di is null or coalesce(p->>'poule', '') = '' or coalesce(p->>'journee', '') = '' then raise exception 'Tournoi inconnu'; end if;
  if di < current_date then raise exception 'Ce tournoi est déjà passé'; end if;
  if p_demandeur <> 'COMITE' and now() >= mod_cloture(di) then
    raise exception 'Trop tard : les demandes de modification ne sont plus possibles à partir du jeudi 18 h précédant le tournoi. Contactez directement le Comité.'; end if;
  if dn is not null and dn < current_date then raise exception 'La nouvelle date est déjà passée'; end if;
  if dn = di then dn := null; end if;
  if dn is null and coalesce(trim(p->>'heure_new'), '') = '' and coalesce(trim(p->>'lieu_new'), '') = '' then
    raise exception 'Indiquez au moins une modification : date, horaire ou gymnase'; end if;
  if coalesce(trim(p->>'commentaire'), '') = '' then raise exception 'Indiquez le motif de la demande'; end if;
  if exists (select 1 from mod_demandes where poule = p->>'poule' and journee = p->>'journee' and statut = 'attente') then
    raise exception 'Une demande est déjà en cours pour ce tournoi : répondez-y ou attendez la décision du Comité'; end if;
  if p_demandeur <> 'COMITE' and (select count(*) from mod_demandes where demandeur = p_demandeur and cree_le > now() - interval '1 day') >= 10 then
    raise exception 'Trop de demandes aujourd''hui : contactez le Comité'; end if;

  insert into mod_demandes (saison, categorie, poule, poule_titre, journee, date_init, heure_init, lieu_init,
                            date_new, heure_new, lieu_new, commentaire, demandeur, clubs, hors_delai, report)
  values (mod_saison(di), left(p->>'categorie', 60), left(p->>'poule', 20), left(p->>'poule_titre', 120), left(p->>'journee', 60),
          di, nullif(left(trim(p->>'heure_init'), 10), ''), nullif(left(trim(p->>'lieu_init'), 120), ''),
          dn, nullif(left(trim(p->>'heure_new'), 10), ''), nullif(left(trim(p->>'lieu_new'), 120), ''),
          left(trim(p->>'commentaire'), 1500), p_demandeur, array_remove(tous, p_demandeur),
          p_demandeur <> 'COMITE' and current_date > di - 10, p_demandeur <> 'COMITE' and dn is not null and dn > di)
  returning * into d;

  if p_sans_mail then return d.id; end if;
  perform mail_ajouter('volley83@gmail.com', mod_mails(d.clubs || d.demandeur), mod_sujet(d, 'Demande de modification'),
    E'Bonjour à tous,\n\nUne demande de modification a été faite pour le tournoi suivant :\n\n' || mod_texte(d)
    || case when cardinality(d.clubs) > 0 then
         E'\n\nClubs du tournoi, merci d''y répondre (accepter ou refuser) dans votre espace club du Comité (site du Comité du Var), rubrique « Demandes de modification », au plus tard le '
         || mod_quand(mod_echeance(d)) || E'. Sans réponse à cette date, votre club sera considéré comme d''accord.\nhttps://volley83.fr/espace-club/'
         || E'\n\nLe Comité prendra sa décision une fois les réponses reçues et vous en informera par mail.'
       else E'\n\nLe Comité prendra sa décision et vous en informera par mail.' end);
  if cardinality(d.clubs) = 0 then perform mod_apres_reponse(d.id); end if;
  return d.id;
end $$;

-- ---------- Club (jeton de l'espace club) ----------
create or replace function mod_club_get(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club(p_jeton);
begin
  perform mod_echeances();
  return jsonb_build_object(
    'club', c,
    -- clubs du Comité, pour reconnaître les équipes FF Volley (nom, autres noms)
    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', f.code, 'nom', coalesce(k.nom, f.nom), 'nom_fac', f.nom, 'alias', f.alias)), '[]')
                from fac_clubs f left join chp_clubs k on k.code = f.code where f.actif),
    'demandes', (select coalesce(jsonb_agg(mod_json(d) order by d.date_init, d.id), '[]')
                   from mod_demandes d
                  where (d.demandeur = c or c = any(d.clubs)) and d.saison >= mod_saison(current_date)
                    and (d.statut = 'attente' or d.date_init >= current_date - 30)));
end $$;

create or replace function mod_club_demander(p_jeton text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
begin
  return mod_creer(ecl_club_ecrit(p_jeton), p);
end $$;

create or replace function mod_club_repondre(p_jeton text, p_id bigint, p_reponse text, p_commentaire text) returns void
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton); d mod_demandes; avant text;
begin
  perform mod_echeances();
  select * into d from mod_demandes where id = p_id;
  if d.id is null or not (c = any(d.clubs)) then raise exception 'Demande inconnue'; end if;
  if d.statut <> 'attente' then raise exception 'Le Comité a déjà pris sa décision sur cette demande'; end if;
  if exists (select 1 from mod_reponses where demande_id = p_id and club = c and tacite) then
    raise exception 'Le délai de réponse est dépassé : votre club est considéré comme d''accord. Pour un problème, contactez le Comité.'; end if;
  if p_reponse not in ('accepte', 'refuse') then raise exception 'Réponse inconnue'; end if;
  if p_reponse = 'refuse' and coalesce(trim(p_commentaire), '') = '' then raise exception 'Indiquez la raison du refus'; end if;
  select reponse into avant from mod_reponses where demande_id = p_id and club = c;
  insert into mod_reponses (demande_id, club, reponse, commentaire) values (p_id, c, p_reponse, nullif(left(trim(p_commentaire), 1000), ''))
  on conflict (demande_id, club) do update set reponse = excluded.reponse, commentaire = excluded.commentaire, le = now();
  if p_reponse = 'refuse' and avant is distinct from 'refuse' then
    perform mail_ajouter('volley83@gmail.com', mod_mails(array[d.demandeur]), mod_sujet(d, 'Demande de modification refusée par un club'),
      'Le club ' || mod_nom(c) || E' a refusé la demande de modification suivante :\n\n' || mod_texte(d)
      || E'\n\nRaison du refus : ' || trim(p_commentaire)
      || E'\n\nLe Comité prendra sa décision et vous en informera par mail.');
  end if;
  if p_reponse = 'accepte' then perform mod_apres_reponse(p_id); end if;
end $$;

create or replace function mod_club_annuler(p_jeton text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton); d mod_demandes;
begin
  select * into d from mod_demandes where id = p_id;
  if d.id is null or d.demandeur <> c then raise exception 'Demande inconnue'; end if;
  if d.statut <> 'attente' then raise exception 'Le Comité a déjà pris sa décision sur cette demande'; end if;
  update mod_demandes set statut = 'annulee', decide_le = now(), motif = 'Annulée par le club demandeur' where id = p_id;
  perform mail_ajouter('volley83@gmail.com', mod_mails(d.clubs || d.demandeur), mod_sujet(d, 'Demande de modification annulée'),
    E'Bonjour à tous,\n\nLe club ' || mod_nom(c) || E' a annulé sa demande de modification. Le tournoi reste prévu comme au calendrier :\n\n' || mod_texte(d));
end $$;

-- ---------- Comité ----------
create or replace function mod_admin_get(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  perform mod_echeances();
  return jsonb_build_object(
    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', f.code, 'nom', coalesce(k.nom, f.nom), 'nom_fac', f.nom, 'alias', f.alias, 'email', f.email)), '[]')
                from fac_clubs f left join chp_clubs k on k.code = f.code where f.actif),
    'demandes', (select coalesce(jsonb_agg(mod_json(d) order by d.date_init, d.id), '[]')
                   from mod_demandes d where d.saison >= mod_saison(current_date) or d.statut = 'attente' or (d.statut = 'acceptee' and not d.ffvb_fait)),
    'mails', jsonb_build_object(
       'en_attente', (select count(*) from mail_file where envoye_le is null and essais < 5),
       'en_erreur', (select count(*) from mail_file where envoye_le is null and essais >= 5),
       'dernier_envoi', (select max(envoye_le) from mail_file),
       'plus_ancien', (select min(cree_le) from mail_file where envoye_le is null and essais < 5)));
end $$;

-- Demande saisie par le Comité ; p_valider = accord déjà obtenu : acceptée tout de suite (pénalités au RIS si demandeur club),
-- les clubs reçoivent seulement le mail « Modification acceptée »
drop function if exists mod_admin_demander(text, text, jsonb);
create or replace function mod_admin_demander(pwd text, p_demandeur text, p jsonb, p_valider boolean default false, p_penalites jsonb default '[]') returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  v_id := mod_creer(coalesce(nullif(upper(trim(p_demandeur)), ''), 'COMITE'), p, coalesce(p_valider, false));
  if p_valider then perform mod_admin_decider(pwd, v_id, 'acceptee', null, coalesce(p_penalites, '[]')); end if;
  return v_id;
end $$;

-- Décision : p_decision 'acceptee' ou 'refusee' ; p_penalites = ['hors_delai', 'report'] à envoyer au RIS (signalements à vérifier)
create or replace function mod_admin_decider(pwd text, p_id bigint, p_decision text, p_motif text, p_penalites jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare d mod_demandes; pen text[] := '{}'; a fac_articles; det text;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select * into d from mod_demandes where id = p_id;
  if d.id is null then raise exception 'Demande inconnue'; end if;
  if d.statut <> 'attente' then raise exception 'Décision déjà prise'; end if;
  if p_decision not in ('acceptee', 'refusee') then raise exception 'Décision inconnue'; end if;
  if p_decision = 'refusee' and coalesce(trim(p_motif), '') = '' then raise exception 'Indiquez le motif du refus'; end if;

  -- Pénalités : signalements « à vérifier » de l'onglet RIS de la Facturation (même circuit que les vérificateurs)
  if p_decision = 'acceptee' and d.demandeur <> 'COMITE' and to_regclass('public.fac_signalements') is not null then
    det := 'Demande du ' || to_char(d.cree_le at time zone 'Europe/Paris', 'DD/MM/YYYY') || ' · date initiale ' || to_char(d.date_init, 'DD/MM/YYYY')
        || coalesce(' · nouvelle date ' || to_char(d.date_new, 'DD/MM/YYYY'), '');
    if coalesce(p_penalites, '[]') ? 'hors_delai' then
      select * into a from fac_articles where designation ~* 'MODIFICATION AU CALENDRIER HORS D' order by id desc limit 1;
      insert into fac_signalements (saison, auteur, date_match, match, club, article_id, nature, commentaire, details)
      values (d.saison, 'Demandes de modification (espace club)', d.date_init, left(d.poule || ' – ' || d.journee, 80), d.demandeur, a.id,
              'Demande de modification au calendrier hors délai (J-10)', 'Demande n° ' || d.id || ' : ' || coalesce(d.commentaire, ''), det);
      pen := pen || 'hors délai (J-10)'::text;
    end if;
    if coalesce(p_penalites, '[]') ? 'report' then
      select * into a from fac_articles where designation ~* 'REPORT DE MATCH' order by id desc limit 1;
      insert into fac_signalements (saison, auteur, date_match, match, club, article_id, nature, commentaire, details)
      values (d.saison, 'Demandes de modification (espace club)', d.date_init, left(d.poule || ' – ' || d.journee, 80), d.demandeur, a.id,
              'Demande de report de match', 'Demande n° ' || d.id || ' : ' || coalesce(d.commentaire, ''), det);
      pen := pen || 'report'::text;
    end if;
  end if;

  update mod_demandes set statut = p_decision, motif = nullif(left(trim(p_motif), 1500), ''), decide_le = now(),
         penalites = nullif(array_to_string(pen, ', '), '') where id = p_id;
  select * into d from mod_demandes where id = p_id;

  perform mail_ajouter('volley83@gmail.com', mod_mails(d.clubs || d.demandeur),
    mod_sujet(d, case when p_decision = 'acceptee' then 'Modification acceptée' else 'Modification refusée' end),
    E'Bonjour à tous,\n\n' || case when p_decision = 'acceptee'
      then E'Le Comité a accepté la demande de modification suivante. Le calendrier va être mis à jour sur le site de la FF Volley.\n\n'
      else E'Le Comité a refusé la demande de modification suivante. Le tournoi reste prévu comme au calendrier.\n\n' end
    || mod_texte(d) || coalesce(E'\n\nPrécision du Comité : ' || d.motif, ''));
end $$;

create or replace function mod_admin_ffvb(pwd text, p_id bigint, p_fait boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update mod_demandes set ffvb_fait = p_fait, ffvb_le = case when p_fait then now() end where id = p_id and statut = 'acceptee';
end $$;

-- Relance des clubs qui n'ont pas encore répondu
create or replace function mod_admin_relancer(pwd text, p_id bigint) returns int
language plpgsql security definer set search_path = public as $$
declare d mod_demandes; manq text[];
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select * into d from mod_demandes where id = p_id;
  if d.statut <> 'attente' then raise exception 'Décision déjà prise'; end if;
  select coalesce(array_agg(c), '{}') into manq from unnest(d.clubs) c where not exists (select 1 from mod_reponses r where r.demande_id = d.id and r.club = c);
  if cardinality(manq) = 0 then return 0; end if;
  perform mail_ajouter('volley83@gmail.com', mod_mails(manq), mod_sujet(d, 'RAPPEL – Réponse attendue à une demande de modification'),
    E'Bonjour,\n\nNous n''avons pas encore reçu votre réponse à la demande de modification suivante, envoyée le '
    || to_char(d.cree_le at time zone 'Europe/Paris', 'DD/MM/YYYY') || E' :\n\n' || mod_texte(d)
    || E'\n\nMerci d''y répondre (accepter ou refuser) dans votre espace club du Comité (site du Comité du Var), rubrique « Demandes de modification », au plus tard le '
    || mod_quand(mod_echeance(d)) || E'. Sans réponse à cette date, votre club sera considéré comme d''accord.\nhttps://volley83.fr/espace-club/');
  update mod_demandes set relance_le = now() where id = p_id;
  return cardinality(manq);
end $$;

create or replace function mod_admin_annuler(pwd text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update mod_demandes set statut = 'annulee', decide_le = now(), motif = coalesce(motif, 'Annulée par le Comité') where id = p_id and statut = 'attente';
end $$;

-- Mails en erreur : les remettre en file
create or replace function mod_admin_mails_relancer(pwd text) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update mail_file set essais = 0, erreur = null where envoye_le is null and essais >= 5;
  get diagnostics n = row_count; return n;
end $$;

-- ---------- Script Google (clé secrète mail_cle) ----------
create or replace function mail_lot(p_cle text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from private_config where key = 'mail_cle' and value = p_cle) then raise exception 'Accès refusé'; end if;
  perform mod_echeances();   -- accords tacites : le mail « À valider » part ainsi même si personne n'ouvre le site
  return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'a', a, 'cci', cci, 'sujet', sujet, 'texte', texte, 'html', html) order by id), '[]')
            from (select * from mail_file where envoye_le is null and essais < 5 order by id limit 20) m);
end $$;

create or replace function mail_fait(p_cle text, p_id bigint, p_erreur text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from private_config where key = 'mail_cle' and value = p_cle) then raise exception 'Accès refusé'; end if;
  if coalesce(p_erreur, '') = '' then update mail_file set envoye_le = now(), erreur = null where id = p_id;
  else update mail_file set essais = essais + 1, erreur = left(p_erreur, 500) where id = p_id; end if;
end $$;

-- ---------- Droits ----------
revoke execute on function mod_creer(text, jsonb, boolean), mod_apres_reponse(bigint), mod_echeances(), mail_ajouter(text, text, text, text),
  mod_mails(text[]), mod_nom(text), mod_json(mod_demandes), mod_texte(mod_demandes)
  from public, anon, authenticated;
grant execute on function
  mod_club_get(text), mod_club_demander(text, jsonb), mod_club_repondre(text, bigint, text, text), mod_club_annuler(text, bigint),
  mod_admin_get(text), mod_admin_demander(text, text, jsonb, boolean, jsonb), mod_admin_decider(text, bigint, text, text, jsonb),
  mod_admin_ffvb(text, bigint, boolean), mod_admin_relancer(text, bigint), mod_admin_annuler(text, bigint), mod_admin_mails_relancer(text),
  mail_lot(text), mail_fait(text, bigint, text)
to anon;

-- Clé à copier dans le script Google (Gmail du Comité) : ne la donnez à personne
select value as cle_du_script_google from private_config where key = 'mail_cle';
