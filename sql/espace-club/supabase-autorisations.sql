-- =====================================================================
-- Espace club du Comité : autorisations exceptionnelles (16/12/2026)
--   * « hc » = Demande exceptionnelle hors catégorie (un licencié, une équipe d'une autre catégorie)
--   * « rl » = Regroupement de licenciés (licenciés de plusieurs clubs dans l'équipe du club support)
-- Le club remplit le formulaire ; pour un regroupement, les autres clubs donnent leur accord dans leur espace ;
-- le Comité valide (visa). Une autorisation validée et en cours apparaît dans le cadre « Autorisations
-- exceptionnelles » de la page des vérificateurs (/ris/), pour les catégories que suit chaque vérificateur.
-- Phases : 1re phase (jusqu'au 31 décembre, à renouveler en janvier si besoin), 2e phase (à partir du 1er janvier),
-- ou toute la saison (autorisations saisies par le Comité, ex. celles validées avant la mise en ligne).
-- À lancer après sql/facturation/supabase-facturation.sql, sql/espace-club/supabase-espace-club.sql
-- et sql/espace-club/supabase-modifications.sql (file des mails automatiques). Relançable sans risque.
-- =====================================================================

create table if not exists aut_demandes (
  id           bigint generated always as identity primary key,
  type         text not null check (type in ('hc', 'rl')),
  saison       text not null,
  phase        text not null default 'saison' check (phase in ('p1', 'p2', 'saison')),
  club         text not null references fac_clubs(code) on update cascade,   -- club demandeur (hc : club du licencié)
  support      text references fac_clubs(code) on update cascade,            -- rl : club support (où jouent les licenciés) ; hc : = club
  categorie    text not null,                    -- catégorie de l'équipe : M11 … M21, M15 4x4, M18 4x4, Senior, Compet'Lib
  genre        text check (genre in ('F', 'M', 'X')),   -- féminin, masculin, mixte
  championnat  text,                             -- hc : championnat de l'équipe à intégrer
  licencie     jsonb,                            -- hc : {nom, prenom, licence, creation, cat_age, nb_cat, motifs[], justification}
  licencies    jsonb not null default '[]',      -- rl : [{nom, prenom, club, licence}]
  avertissement boolean not null default false,  -- hc : le club a pris connaissance de l'avertissement (qualification Excellence, DAF)
  statut       text not null default 'attente' check (statut in ('clubs', 'attente', 'validee', 'refusee', 'annulee')),
  commentaire  text,                             -- précision du club
  reponse      text,                             -- message du Comité
  par_comite   boolean not null default false,   -- saisie par le Comité (autorisation déjà validée sur papier…)
  created_at   timestamptz not null default now(),
  decide_le    timestamptz
);
create index if not exists aut_demandes_saison on aut_demandes(saison, statut);

-- Accord des autres clubs d'un regroupement (remplace leurs signatures et cachets)
create table if not exists aut_accords (
  demande_id   bigint not null references aut_demandes(id) on delete cascade,
  club         text not null references fac_clubs(code) on update cascade,
  accord       boolean,                          -- null = pas encore répondu
  raison       text,
  repondu_le   timestamptz,
  primary key (demande_id, club)
);

-- Catégories suivies par chaque vérificateur (vide = toutes)
alter table fac_saisisseurs add column if not exists aut_categories text[];

alter table aut_demandes enable row level security;
alter table aut_accords enable row level security;

-- ---------- Outils ----------
create or replace function aut_saison() returns text
language sql stable as $$
  select case when extract(month from current_date) >= 8
              then extract(year from current_date)::int || '-' || (extract(year from current_date)::int + 1)
              else (extract(year from current_date)::int - 1) || '-' || extract(year from current_date)::int end;
$$;

-- 1er janvier de la saison (début de la 2e phase)
create or replace function aut_janvier(p_saison text) returns date
language sql immutable as $$ select make_date(split_part(p_saison, '-', 2)::int, 1, 1) $$;

-- L'autorisation vaut-elle aujourd'hui ?
create or replace function aut_en_cours(d aut_demandes) returns boolean
language sql stable as $$
  select d.statut = 'validee' and d.saison = aut_saison()
     and (d.phase = 'saison' or (d.phase = 'p1' and current_date < aut_janvier(d.saison)) or (d.phase = 'p2' and current_date >= aut_janvier(d.saison)));
$$;

-- Catégorie suivie par les vérificateurs : « M15 4x4 » → M15
create or replace function aut_cat_base(c text) returns text
language sql immutable as $$ select case when c ilike 'senior%' then 'Senior' when c ilike 'compet%' then 'Compet''Lib' else split_part(trim(c), ' ', 1) end $$;

create or replace function aut_libelle(d aut_demandes) returns text
language sql stable security definer set search_path = public as $$
  select case d.type when 'hc' then 'Demande hors catégorie – ' || coalesce(d.licencie->>'nom', '') || ' ' || coalesce(d.licencie->>'prenom', '')
         else 'Regroupement de licenciés' end
    || ' – ' || d.categorie || coalesce(' ' || case d.genre when 'F' then 'féminin' when 'M' then 'masculin' when 'X' then 'mixte' end, '')
    || ' – ' || case d.phase when 'p1' then '1re phase' when 'p2' then '2e phase' else 'toute la saison' end || ' ' || d.saison;
$$;

-- Mail automatique (file mail_file des demandes de modification) ; sans effet si elle n'existe pas
create or replace function aut_mail(p_a text, p_sujet text, p_texte text) returns void
language plpgsql security definer set search_path = public as $$
declare t text := p_texte || E'\n\nSportivement,\n\nComité du Var de Volley-Ball\nLa Commission Sportive\nhttps://volley83.fr\n\n(Mail envoyé automatiquement par le site du Comité.)';
begin
  if coalesce(trim(p_a), '') = '' or to_regclass('public.mail_file') is null or to_regprocedure('mod_html(text)') is null then return; end if;
  execute 'insert into mail_file (a, sujet, texte, html) values ($1, $2, $3, mod_html($3))' using trim(p_a), p_sujet, t;
end $$;

-- Adresses des clubs concernés par une demande (demandeur, support, clubs du regroupement)
create or replace function aut_mails_clubs(p_id bigint) returns text
language sql stable security definer set search_path = public as $$
  select string_agg(distinct trim(f.email), ', ') from fac_clubs f
   where coalesce(trim(f.email), '') <> ''
     and f.code in (select club from aut_demandes where id = p_id union select support from aut_demandes where id = p_id
                    union select club from aut_accords where demande_id = p_id);
$$;

create or replace function aut_json(d aut_demandes) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', d.id, 'type', d.type, 'saison', d.saison, 'phase', d.phase, 'club', d.club,
    'club_nom', (select nom from fac_clubs where code = d.club), 'support', d.support, 'support_nom', (select nom from fac_clubs where code = d.support),
    'categorie', d.categorie, 'genre', d.genre, 'championnat', d.championnat, 'licencie', d.licencie, 'licencies', d.licencies,
    'avertissement', d.avertissement, 'statut', d.statut, 'commentaire', d.commentaire, 'reponse', d.reponse, 'par_comite', d.par_comite,
    'created_at', d.created_at, 'decide_le', d.decide_le, 'en_cours', aut_en_cours(d),
    'accords', (select coalesce(jsonb_agg(jsonb_build_object('club', a.club, 'club_nom', f.nom, 'accord', a.accord, 'raison', a.raison, 'repondu_le', a.repondu_le) order by f.nom), '[]')
                  from aut_accords a join fac_clubs f on f.code = a.club where a.demande_id = d.id));
$$;

-- Contrôle et mise en forme du contenu d'une demande ; p_club = club demandeur (null pour le Comité : p->>'club')
-- Renvoie la ligne à enregistrer (sans id) et la liste des autres clubs du regroupement
create or replace function aut_lire(p jsonb, p_club text, p_comite boolean, out d aut_demandes, out autres text[])
language plpgsql stable security definer set search_path = public as $$
declare cats text[] := array['M11', 'M13', 'M15', 'M15 4x4', 'M18', 'M18 4x4', 'M21', 'Senior', 'Compet''Lib'];
        x jsonb; l jsonb := '[]'; n text; pr text; lic text; cl text; clubs text[]; li jsonb;
begin
  d.type := p->>'type';
  if d.type not in ('hc', 'rl') then raise exception 'Type de demande inconnu'; end if;
  d.club := coalesce(p_club, p->>'club');
  if not exists (select 1 from fac_clubs where code = d.club) then raise exception 'Club inconnu'; end if;
  d.saison := coalesce(nullif(p->>'saison', ''), aut_saison());
  if d.saison !~ '^\d{4}-\d{4}$' then raise exception 'Saison incorrecte'; end if;
  d.phase := coalesce(nullif(p->>'phase', ''), case when p_comite then 'saison' end);
  if d.phase is null or d.phase not in ('p1', 'p2', 'saison') or (d.phase = 'saison' and not p_comite) then raise exception 'Choisissez la phase'; end if;
  if not p_comite and d.phase = 'p1' and current_date >= aut_janvier(d.saison) then raise exception 'La 1re phase est terminée : choisissez la 2e phase.'; end if;
  d.categorie := p->>'categorie';
  if not (d.categorie = any(cats)) then raise exception 'Choisissez la catégorie'; end if;
  d.genre := nullif(p->>'genre', '');
  if d.genre is null or d.genre not in ('F', 'M', 'X') then raise exception 'Indiquez féminin, masculin ou mixte'; end if;
  d.commentaire := nullif(left(trim(coalesce(p->>'commentaire', '')), 1000), '');
  autres := '{}';

  if d.type = 'hc' then
    x := coalesce(p->'licencie', '{}');
    n := upper(trim(coalesce(x->>'nom', ''))); pr := trim(coalesce(x->>'prenom', '')); lic := regexp_replace(coalesce(x->>'licence', ''), '\s', '', 'g');
    if n = '' or pr = '' then raise exception 'Indiquez le nom et le prénom du licencié'; end if;
    if lic !~ '^\d{7}$' then raise exception 'Le n° de licence doit compter 7 chiffres'; end if;
    if not p_comite and coalesce(x->>'creation', '') = '' then raise exception 'Indiquez la date de 1re création de licence'; end if;
    if coalesce(x->>'cat_age', '') = '' then raise exception 'Indiquez la catégorie d''âge du licencié'; end if;
    if not p_comite and coalesce(trim(x->>'justification'), '') = '' and jsonb_array_length(coalesce(x->'motifs', '[]')) = 0 then
      raise exception 'Précisez les raisons de la demande';
    end if;
    d.championnat := nullif(left(trim(coalesce(p->>'championnat', '')), 120), '');
    if d.championnat is null and not p_comite then raise exception 'Indiquez le championnat'; end if;
    d.licencie := jsonb_build_object('nom', left(n, 80), 'prenom', left(pr, 80), 'licence', lic,
      'creation', nullif(x->>'creation', '')::date, 'cat_age', left(x->>'cat_age', 20),
      'nb_cat', nullif(regexp_replace(coalesce(x->>'nb_cat', ''), '\D', '', 'g'), '')::int,
      'motifs', coalesce(x->'motifs', '[]'), 'justification', nullif(left(trim(coalesce(x->>'justification', '')), 2000), ''));
    d.support := d.club;
    d.avertissement := coalesce((p->>'avertissement')::boolean, false);
    if not p_comite and not d.avertissement then raise exception 'Cochez la case de l''avertissement'; end if;
    d.licencies := '[]';
  else
    select coalesce(array_agg(distinct v), '{}') into clubs from jsonb_array_elements_text(coalesce(p->'clubs', '[]')) v where v <> d.club;
    if cardinality(clubs) = 0 then raise exception 'Ajoutez au moins un autre club au regroupement'; end if;
    if cardinality(clubs) > 5 then raise exception 'Trop de clubs'; end if;
    if exists (select 1 from unnest(clubs) c where not exists (select 1 from fac_clubs where code = c)) then raise exception 'Club inconnu dans le regroupement'; end if;
    autres := clubs;
    d.support := p->>'support';
    if not (d.support = d.club or d.support = any(clubs)) then raise exception 'Choisissez le club support parmi les clubs du regroupement'; end if;
    for li in select * from jsonb_array_elements(coalesce(p->'licencies', '[]')) loop
      n := upper(trim(coalesce(li->>'nom', ''))); pr := trim(coalesce(li->>'prenom', '')); lic := regexp_replace(coalesce(li->>'licence', ''), '\s', '', 'g'); cl := li->>'club';
      if n = '' and pr = '' and lic = '' then continue; end if;
      if n = '' or pr = '' then raise exception 'Indiquez le nom et le prénom de chaque licencié'; end if;
      if lic !~ '^\d{7}$' then raise exception 'N° de licence de % % : 7 chiffres', n, pr; end if;
      if not (cl = d.club or cl = any(clubs)) then raise exception 'Club de % % : choisissez un des clubs du regroupement', n, pr; end if;
      l := l || jsonb_build_object('nom', left(n, 80), 'prenom', left(pr, 80), 'licence', lic, 'club', cl);
    end loop;
    if jsonb_array_length(l) = 0 then raise exception 'Ajoutez au moins un licencié'; end if;
    if jsonb_array_length(l) > 40 then raise exception 'Trop de licenciés (40 au plus)'; end if;
    d.licencies := l; d.licencie := null; d.championnat := null; d.avertissement := false;
  end if;
end $$;

-- =====================================================================
-- Club (jeton de l'espace club ; aperçu Comité en lecture seule)
-- =====================================================================
create or replace function aut_club_get(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club(p_jeton);
begin
  return jsonb_build_object('saison', aut_saison(), 'janvier', aut_janvier(aut_saison()), 'club', c,
    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'nom', nom) order by nom), '[]') from fac_clubs where actif and code <> c),
    'demandes', (select coalesce(jsonb_agg(aut_json(d) order by d.created_at desc), '[]') from aut_demandes d
                  where (d.club = c or d.support = c or exists (select 1 from aut_accords a where a.demande_id = d.id and a.club = c))
                    and d.statut <> 'annulee' and (d.saison = aut_saison() or d.statut in ('clubs', 'attente'))));
end $$;

create or replace function aut_club_demander(p_jeton text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton); r record; did bigint; f fac_clubs; x text;
begin
  if (select count(*) from aut_demandes where club = c and created_at > now() - interval '1 day') >= 20 then
    raise exception 'Trop de demandes aujourd''hui : contactez le Comité.';
  end if;
  select * into r from aut_lire(p, c, false);
  insert into aut_demandes (type, saison, phase, club, support, categorie, genre, championnat, licencie, licencies, avertissement, statut, commentaire)
  values ((r.d).type, (r.d).saison, (r.d).phase, c, (r.d).support, (r.d).categorie, (r.d).genre, (r.d).championnat, (r.d).licencie, (r.d).licencies,
          (r.d).avertissement, case when (r.d).type = 'rl' then 'clubs' else 'attente' end, (r.d).commentaire)
  returning id into did;
  insert into aut_accords (demande_id, club) select did, unnest(r.autres);

  select * into f from fac_clubs where code = c;
  if (r.d).type = 'hc' then
    perform aut_mail('volley83@gmail.com', 'Demande hors catégorie – ' || f.nom,
      'Nouvelle demande exceptionnelle hors catégorie de ' || f.nom || E' :\n\n' || aut_libelle((select d from aut_demandes d where id = did))
      || E'\n\nÀ valider dans l''Espace Comité : https://volley83.fr/espace-club/#comite/autorisations');
  else
    select string_agg(trim(email), ', ') into x from fac_clubs where code = any(r.autres) and coalesce(trim(email), '') <> '';
    perform aut_mail(x, 'Regroupement de licenciés – accord de votre club demandé',
      'Bonjour,' || E'\n\n' || f.nom || ' propose un regroupement de licenciés avec votre club (' || (r.d).categorie
      || case (r.d).genre when 'F' then ' féminin' when 'M' then ' masculin' else ' mixte' end || ', '
      || case (r.d).phase when 'p1' then '1re phase' else '2e phase' end || ').'
      || E'\n\nMerci de donner votre accord (ou votre refus) dans l''espace club du Comité, carte « Dérogations et regroupements » :'
      || E'\nhttps://volley83.fr/espace-club/#aut'
      || E'\n\nLa demande sera ensuite validée par le Comité.');
  end if;
  return did;
end $$;

-- Réponse d'un autre club du regroupement (modifiable tant que le Comité n'a pas décidé)
create or replace function aut_club_repondre(p_jeton text, p_id bigint, p_accord boolean, p_raison text) returns void
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton); d aut_demandes; f fac_clubs;
begin
  select * into d from aut_demandes where id = p_id for update;
  if d.id is null or d.statut not in ('clubs', 'attente') then raise exception 'Cette demande a déjà été traitée par le Comité.'; end if;
  if not exists (select 1 from aut_accords where demande_id = p_id and club = c) then raise exception 'Votre club ne fait pas partie de ce regroupement.'; end if;
  if not p_accord and coalesce(trim(p_raison), '') = '' then raise exception 'Indiquez la raison du refus'; end if;
  update aut_accords set accord = p_accord, raison = case when p_accord then null else left(trim(p_raison), 500) end, repondu_le = now()
   where demande_id = p_id and club = c;
  select * into f from fac_clubs where code = c;
  if not p_accord then
    update aut_demandes set statut = 'clubs' where id = p_id;
    perform aut_mail(coalesce((select nullif(trim(email), '') || ', ' from fac_clubs where code = d.club), '') || 'volley83@gmail.com', 'Regroupement de licenciés – refus de ' || f.nom,
      f.nom || ' a refusé le regroupement de licenciés ' || d.categorie || E'.\n\nRaison : ' || trim(p_raison)
      || E'\n\nEspace club du Comité : https://volley83.fr/espace-club/#aut');
  elsif not exists (select 1 from aut_accords where demande_id = p_id and accord is not true) then
    update aut_demandes set statut = 'attente' where id = p_id and statut = 'clubs';
    perform aut_mail('volley83@gmail.com', 'Regroupement de licenciés – à valider',
      'Tous les clubs ont donné leur accord : ' || aut_libelle(d) || ' (demandé par ' || (select nom from fac_clubs where code = d.club) || E').\n\n'
      || E'À valider dans l''Espace Comité : https://volley83.fr/espace-club/#comite/autorisations');
  end if;
end $$;

create or replace function aut_club_annuler(p_jeton text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton);
begin
  update aut_demandes set statut = 'annulee', decide_le = now() where id = p_id and club = c and statut in ('clubs', 'attente') and not par_comite;
  if not found then raise exception 'Cette demande a déjà été traitée par le Comité.'; end if;
end $$;

-- =====================================================================
-- Vérificateurs (page /ris/ : accès personnel avec le rôle ris, ou ancien code jusqu'au 31/12/2026)
-- =====================================================================
create or replace function aut_verif_get(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare u fac_saisisseurs := fac_signal_qui(p_code);
begin
  if u.id is null then raise exception 'Code incorrect'; end if;
  return jsonb_build_object('categories', u.aut_categories,
    'autorisations', (select coalesce(jsonb_agg(x order by x->>'club_nom', x->>'categorie'), '[]') from (
      select jsonb_build_object('id', d.id, 'type', d.type, 'club', d.support, 'club_nom', (select nom from fac_clubs where code = d.support),
        'categorie', d.categorie, 'genre', d.genre, 'phase', d.phase, 'championnat', d.championnat,
        'licencies', case when d.type = 'hc'
          then jsonb_build_array(jsonb_build_object('nom', d.licencie->>'nom', 'prenom', d.licencie->>'prenom', 'licence', d.licencie->>'licence', 'cat_age', d.licencie->>'cat_age'))
          else (select coalesce(jsonb_agg(l || jsonb_build_object('club_nom', (select nom from fac_clubs where code = l->>'club')) order by l->>'nom', l->>'prenom'), '[]')
                  from jsonb_array_elements(d.licencies) l where l->>'club' is distinct from d.support) end) x
        from aut_demandes d
       where aut_en_cours(d) and (u.aut_categories is null or cardinality(u.aut_categories) = 0 or aut_cat_base(d.categorie) = any(u.aut_categories))) t));
end $$;

-- =====================================================================
-- Comité (mot de passe commun)
-- =====================================================================
create or replace function aut_admin_get(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return jsonb_build_object('saison', aut_saison(), 'janvier', aut_janvier(aut_saison()),
    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'nom', nom) order by nom), '[]') from fac_clubs where actif),
    'demandes', (select coalesce(jsonb_agg(aut_json(d) order by d.created_at desc), '[]') from aut_demandes d
                  where d.saison = aut_saison() or d.statut in ('clubs', 'attente')),
    'verificateurs', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'nom', s.nom, 'categories', s.aut_categories) order by s.nom), '[]')
                       from fac_saisisseurs s where s.actif));
end $$;

create or replace function aut_admin_compte(pwd text) returns int
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return (select count(*) from aut_demandes where statut = 'attente');
end $$;

-- Saisie par le Comité : nouvelle autorisation (validée tout de suite, sans mail) ou correction d'une demande existante
-- p = mêmes champs que le formulaire du club + club, saison ; p.id pour corriger (le statut ne change pas)
create or replace function aut_admin_saisir(pwd text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare r record; did bigint := nullif(p->>'id', '')::bigint;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select * into r from aut_lire(p, null, true);
  if did is null then
    insert into aut_demandes (type, saison, phase, club, support, categorie, genre, championnat, licencie, licencies, avertissement, statut, commentaire, par_comite, decide_le, reponse)
    values ((r.d).type, (r.d).saison, (r.d).phase, (r.d).club, (r.d).support, (r.d).categorie, (r.d).genre, (r.d).championnat, (r.d).licencie, (r.d).licencies,
            (r.d).avertissement, 'validee', (r.d).commentaire, true, now(), nullif(trim(coalesce(p->>'reponse', '')), ''))
    returning id into did;
    insert into aut_accords (demande_id, club, accord, repondu_le) select did, unnest(r.autres), true, now();
  else
    update aut_demandes set type = (r.d).type, saison = (r.d).saison, phase = (r.d).phase, club = (r.d).club, support = (r.d).support,
      categorie = (r.d).categorie, genre = (r.d).genre, championnat = (r.d).championnat, licencie = (r.d).licencie, licencies = (r.d).licencies,
      commentaire = (r.d).commentaire
    where id = did;
    if not found then raise exception 'Demande introuvable'; end if;
    delete from aut_accords where demande_id = did and not (club = any(r.autres));
    insert into aut_accords (demande_id, club, accord, repondu_le) select did, unnest(r.autres), true, now() on conflict do nothing;
  end if;
  return did;
end $$;

-- Décision : 'validee' ou 'refusee' (mail aux clubs concernés), 'rouvrir' (de nouveau à valider, sans mail), 'supprimer'
create or replace function aut_admin_decider(pwd text, p_id bigint, p_decision text, p_message text) returns void
language plpgsql security definer set search_path = public as $$
declare d aut_demandes; msg text := nullif(trim(coalesce(p_message, '')), '');
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select * into d from aut_demandes where id = p_id for update;
  if d.id is null then raise exception 'Demande introuvable'; end if;
  if p_decision = 'supprimer' then delete from aut_demandes where id = p_id; return; end if;
  if p_decision = 'rouvrir' then
    update aut_demandes set statut = case when type = 'rl' and exists (select 1 from aut_accords where demande_id = p_id and accord is not true) then 'clubs' else 'attente' end,
      decide_le = null, reponse = null where id = p_id;
    return;
  end if;
  if p_decision not in ('validee', 'refusee') then raise exception 'Décision inconnue'; end if;
  if d.statut not in ('clubs', 'attente') then raise exception 'Demande déjà décidée ou annulée'; end if;
  update aut_demandes set statut = p_decision, reponse = msg, decide_le = now() where id = p_id;
  perform aut_mail(aut_mails_clubs(p_id),
    case when p_decision = 'validee' then 'Autorisation validée – ' else 'Autorisation refusée – ' end || case d.type when 'hc' then 'demande hors catégorie' else 'regroupement de licenciés' end,
    'Bonjour,' || E'\n\n' || 'Le Comité a ' || case when p_decision = 'validee' then 'validé' else 'refusé' end || E' la demande suivante :\n\n' || aut_libelle(d)
    || coalesce(E'\n\n' || msg, '')
    || case when p_decision = 'validee' and d.phase = 'p1' then E'\n\nCette autorisation vaut pour la 1re phase : à renouveler en janvier si besoin pour la 2e phase.' else '' end
    || case when p_decision = 'validee' and d.type = 'hc' then E'\n\nRappel : les équipes autorisées à intégrer des joueurs hors catégorie peuvent se voir refuser la qualification en Excellence ou en DAF selon les cas.' else '' end
    || E'\n\nEspace club du Comité : https://volley83.fr/espace-club/#aut');
end $$;

create or replace function aut_admin_verif_cats(pwd text, p_id bigint, p_cats text[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update fac_saisisseurs set aut_categories = nullif(p_cats, '{}') where id = p_id;
end $$;

-- Catégories des vérificateurs depuis la page Accès personnels (par personne : rôle ris)
create or replace function aut_admin_verif_personnes(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return (select coalesce(jsonb_object_agg(personne_id::text, coalesce(to_jsonb(aut_categories), '[]')), '{}')
            from (select distinct on (personne_id) personne_id, aut_categories from fac_saisisseurs
                   where personne_id is not null order by personne_id, actif desc, id) s);
end $$;

create or replace function aut_admin_verif_cats_personne(pwd text, p_personne bigint, p_cats text[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update fac_saisisseurs set aut_categories = nullif(p_cats, '{}') where personne_id = p_personne;
end $$;

-- ---------- Droits ----------
revoke execute on function aut_saison(), aut_janvier(text), aut_en_cours(aut_demandes), aut_cat_base(text), aut_libelle(aut_demandes),
  aut_mail(text, text, text), aut_mails_clubs(bigint), aut_json(aut_demandes), aut_lire(jsonb, text, boolean)
  from public, anon, authenticated;
grant execute on function
  aut_club_get(text), aut_club_demander(text, jsonb), aut_club_repondre(text, bigint, boolean, text), aut_club_annuler(text, bigint),
  aut_verif_get(text),
  aut_admin_get(text), aut_admin_compte(text), aut_admin_saisir(text, jsonb), aut_admin_decider(text, bigint, text, text), aut_admin_verif_cats(text, bigint, text[]),
  aut_admin_verif_personnes(text), aut_admin_verif_cats_personne(text, bigint, text[])
to anon;
