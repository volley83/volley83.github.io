-- =====================================================================
--  Espace club du Comité : « Vos implantations » (en construction, pas encore en ligne)
--  Le Comité ouvre une saisie (campagne) pour des poules du calendrier FF Volley (ex. Senior Accession
--  phase 2) ; chaque club indique pour ses matchs à domicile le jour (samedi / dimanche du même
--  week-end), l'heure (plage autorisée) et le gymnase (liste des gymnases, jamais tapé à la main).
--  Le Comité voit les saisies, les reporte dans le logiciel fédéral et les coche « reporté ».
--  Championnats jeunes en tournois (type « tournois ») : le club voit, dans les poules où il a une équipe,
--  les tournois sans implantation ; il propose d'en recevoir un ou plusieurs (jour, heure, gymnase).
--  Plusieurs clubs peuvent proposer le même tournoi : le Comité retient une proposition (les autres
--  passent « non retenue »).
--  Tournois du Comité (OPEN 2x2 / 4x4, M15 · M18 4x4 : chp_tournois) et plateaux Pitchoun' (pitchoun_plateaux) :
--  pas de campagne, toujours ouverts ; le club voit ceux sans organisateur et propose de les recevoir.
--  Quand le Comité retient une proposition, le calendrier volley83.fr est rempli (organisateur, gymnase,
--  ville, heure s'ils sont vides) : le tournoi disparaît alors de la liste des clubs.
--  Matchs aller-retour : le Comité coche « validé » quand il a reporté la saisie dans l'espace fédéral.
--  Pendant la construction, le Comité peut aussi saisir pour un club depuis l'aperçu (« saisi par le Comité »).
--  À lancer dans Supabase › SQL Editor (coller tout › Run). Relançable sans risque.
-- =====================================================================
create table if not exists impl_campagnes (
  id          bigserial primary key,
  titre       text not null,                         -- ex. « Senior Accession – phase 2 »
  poules      text[] not null default '{}',          -- codes de poules FF Volley (DMA, DFA…)
  date_limite date,
  ouverte     boolean not null default true,
  plages      jsonb not null default '{"samedi": ["17:00", "21:00"], "dimanche": ["10:00", "18:00"]}',
  jour_defaut text not null default 'samedi',        -- jour proposé par défaut
  created_at  timestamptz not null default now()
);
alter table impl_campagnes enable row level security;
alter table impl_campagnes add column if not exists type text not null default 'matchs';   -- 'matchs' (aller-retour) ou 'tournois' (jeunes)

-- Propositions d'accueil des tournois (plusieurs clubs possibles par tournoi)
create table if not exists impl_propositions (
  id          bigserial primary key,
  campagne_id bigint references impl_campagnes(id) on delete cascade,   -- vide pour les tournois du Comité / Pitchoun'
  cle         text not null,                         -- jeunes FF Volley : « BFA|Tournoi 05 » ; Comité : « chp:<id> » ; Pitchoun' : « pit:<id> »
  poule       text not null,
  titre       text not null,
  date_ffvb   date,
  club        text not null,
  jour        date not null,
  heure       text not null,
  gymnase     text not null,
  remarque    text,
  par_comite  boolean not null default false,
  saisi_le    timestamptz not null default now(),
  statut      text not null default 'proposee',      -- proposee / retenue / non_retenue
  decide_le   timestamptz
);
alter table impl_propositions enable row level security;
create unique index if not exists impl_propositions_u on impl_propositions (coalesce(campagne_id, 0), cle, club);

-- Tournois du Comité et plateaux Pitchoun' à venir sans organisateur (+ ceux où le club a une proposition)
create or replace function impl_tournois_comite(p_club text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; r2 jsonb := '[]';
begin
  select coalesce(jsonb_agg(jsonb_build_object('cle', 'chp:' || t.id, 'famille', c.famille, 'competition', c.code, 'comp_nom', c.nom, 'sexe', c.sexe,
           'ordre', c.ordre, 'numero', t.numero, 'date', t.date, 'heure', t.heure, 'ville', t.ville, 'libre', coalesce(t.organisateur, '') = '')
           order by t.date, c.ordre), '[]') into r
    from chp_tournois t join chp_competitions c on c.code = t.competition
   where t.date >= current_date and t.statut <> 'annule'
     and (coalesce(t.organisateur, '') = '' or exists (select 1 from impl_propositions x where x.cle = 'chp:' || t.id and (p_club is null or x.club = p_club)));
  if to_regclass('public.pitchoun_plateaux') is not null then
    execute $q$select coalesce(jsonb_agg(jsonb_build_object('cle', 'pit:' || p.id, 'famille', 'pitchoun', 'competition', 'PIT', 'comp_nom', 'Pitchoun'' Volley',
           'ordre', 99, 'date', p.date, 'heure', p.heure, 'ville', p.ville, 'libre', coalesce(p.organisateur, '') = '') order by p.date), '[]')
      from pitchoun_plateaux p where p.date >= current_date
       and (coalesce(p.organisateur, '') = '' or exists (select 1 from impl_propositions x where x.cle = 'pit:' || p.id and ($1 is null or x.club = $1)))$q$
      into r2 using p_club;
  end if;
  return r || r2;
end $$;

create table if not exists impl_saisies (
  code_match  text primary key,                      -- n° du match FF Volley (DMA012…)
  campagne_id bigint references impl_campagnes(id) on delete cascade,
  club        text not null,                         -- code du club (fac_clubs)
  date_ffvb   date,                                  -- date du calendrier fédéral au moment de la saisie
  jour        date not null,
  heure       text not null,
  gymnase     text not null,                         -- clé du gymnase (chp_gymnases.cle)
  remarque    text,
  par_comite  boolean not null default false,
  saisi_le    timestamptz not null default now(),
  reporte_le  timestamptz                            -- reporté dans le logiciel fédéral
);
alter table impl_saisies enable row level security;

-- Club de la session pour la saisie : sessions club normales, et aperçu Comité (saisie pour le club)
create or replace function impl_club(p_jeton text, out c text, out comite boolean)
language plpgsql security definer set search_path = public as $$
begin
  c := ecl_club(p_jeton);
  comite := exists (select 1 from ecl_sessions where jeton = p_jeton and apercu);
end $$;

-- Club : campagnes ouvertes, ses saisies, gymnases (tous les gymnases validés, ceux du club en premier)
create or replace function ecl_impl_get(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k record; f fac_clubs;
begin
  select * into k from impl_club(p_jeton);
  select * into f from fac_clubs where code = k.c;
  return jsonb_build_object(
    'club', jsonb_build_object('code', f.code, 'nom', f.nom),
    'campagnes', coalesce((select jsonb_agg(to_jsonb(x) order by x.id) from impl_campagnes x where x.ouverte), '[]'),
    'saisies', coalesce((select jsonb_agg(to_jsonb(s)) from impl_saisies s where s.club = k.c), '[]'),
    'propositions', coalesce((select jsonb_agg(to_jsonb(x)) from impl_propositions x where x.club = k.c), '[]'),
    'tournois_comite', impl_tournois_comite(k.c),
    'attribues', coalesce((select jsonb_agg(jsonb_build_object('campagne_id', x.campagne_id, 'cle', x.cle, 'club', x.club, 'club_nom', fc.nom))
                  from impl_propositions x left join fac_clubs fc on fc.code = x.club where x.statut = 'retenue'), '[]'),
    'gymnases', coalesce((select jsonb_agg(jsonb_build_object('cle', g.cle, 'nom', g.nom, 'ville', g.ville, 'club', g.club,
                  'du_club', ecl_norm(g.club) like '%' || ecl_norm(f.nom) || '%' or ecl_norm(g.club) like '%' || ecl_norm(f.code) || '%')
                  order by g.ville, g.nom) from chp_gymnases g where not coalesce(g.masque, false) and g.nom <> ''), '[]'));
end $$;

-- Club : parmi les équipes du calendrier (noms FF Volley), celles du club
create or replace function ecl_impl_equipes(p_jeton text, p_noms text[]) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k record;
begin
  select * into k from impl_club(p_jeton);
  return coalesce((select jsonb_agg(n) from unnest(p_noms) n where fac_club_equipe(n) = k.c), '[]');
end $$;

-- Plage horaire d'un jour pour une poule : catégorie d'âge d'après la lettre de la poule FF Volley
-- (P = M11, B = M13, M = M15, C = M18) ; plages.cat.<catégorie> remplace les plages générales.
-- Renvoie [début, fin], '[]' si ce jour n'est pas prévu pour la catégorie, null s'il n'y a pas de règle.
create or replace function impl_cat(p_poule text) returns text language sql immutable as $$
  select case when upper(p_poule) like 'M4%' then null else case upper(left(p_poule, 1)) when 'P' then 'M11' when 'B' then 'M13' when 'M' then 'M15' when 'C' then 'M18' end end $$;
create or replace function impl_plage(p_plages jsonb, p_poule text, p_jour text) returns jsonb language sql immutable as $$
  select case when p_plages -> 'cat' ? coalesce(impl_cat(p_poule), '-') then coalesce(p_plages -> 'cat' -> impl_cat(p_poule) -> p_jour, '[]'::jsonb)
              else p_plages -> p_jour end $$;

-- Club : saisir / modifier l'implantation d'un match à domicile
create or replace function ecl_impl_saisir(p_jeton text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k record; cp impl_campagnes; j date := (p->>'jour')::date; d date := (p->>'date_ffvb')::date; h text := trim(p->>'heure');
        pl jsonb; jn text; r impl_saisies;
begin
  select * into k from impl_club(p_jeton);
  select * into cp from impl_campagnes where id = (p->>'campagne_id')::bigint and ouverte;
  if cp.id is null then raise exception 'Saisie fermée pour ce championnat'; end if;
  if cp.date_limite is not null and cp.date_limite < current_date and not k.comite then
    raise exception 'La date limite de saisie (%) est dépassée : contactez le Comité.', to_char(cp.date_limite, 'DD/MM/YYYY');
  end if;
  if exists (select 1 from impl_saisies where code_match = p->>'code_match' and reporte_le is not null) and not k.comite then
    raise exception 'Cette implantation a déjà été reportée dans le calendrier fédéral : pour la changer, faites une demande de modification dans votre espace fédéral.';
  end if;
  -- jour : samedi ou dimanche du week-end du match
  if extract(isodow from j) not in (6, 7) or d is null or abs(j - d) > 1 or date_trunc('week', j) <> date_trunc('week', d) then
    raise exception 'Le jour doit être le samedi ou le dimanche du week-end prévu. Pour changer de week-end, faites une demande de modification dans votre espace fédéral.';
  end if;
  jn := case extract(isodow from j) when 6 then 'samedi' else 'dimanche' end;
  pl := impl_plage(cp.plages, left(p->>'code_match', 3), jn);
  if h !~ '^\d{2}:\d{2}$' then raise exception 'Heure invalide'; end if;
  if pl = '[]'::jsonb and not k.comite then
    raise exception 'Pas de rencontre le % dans cette catégorie : pour un autre jour, faites une demande de modification dans votre espace fédéral, avec l''accord du club adverse.', jn;
  end if;
  if jsonb_array_length(coalesce(nullif(pl, '[]'::jsonb), '[0]')) = 2 and (h < pl->>0 or h > pl->>1) and not k.comite then
    raise exception 'Horaire hors de la plage autorisée le % (% – %) : faites une demande de dérogation dans votre espace fédéral.', jn, replace(pl->>0, ':', ' h '), replace(pl->>1, ':', ' h ');
  end if;
  if not exists (select 1 from chp_gymnases where cle = p->>'gymnase') then raise exception 'Gymnase inconnu'; end if;
  insert into impl_saisies (code_match, campagne_id, club, date_ffvb, jour, heure, gymnase, remarque, par_comite)
  values (p->>'code_match', cp.id, k.c, d, j, h, p->>'gymnase', nullif(trim(p->>'remarque'), ''), k.comite)
  on conflict (code_match) do update set jour = excluded.jour, heure = excluded.heure, gymnase = excluded.gymnase,
    remarque = excluded.remarque, date_ffvb = excluded.date_ffvb, par_comite = excluded.par_comite, saisi_le = now(),
    reporte_le = case when impl_saisies.jour = excluded.jour and impl_saisies.heure = excluded.heure and impl_saisies.gymnase = excluded.gymnase
                      then impl_saisies.reporte_le end
  where impl_saisies.club = k.c
  returning * into r;
  if r.code_match is null then raise exception 'Ce match est saisi par un autre club'; end if;
  return to_jsonb(r);
end $$;

-- Proposition pour un tournoi du Comité (chp:<id>) ou un plateau Pitchoun' (pit:<id>) : jour = date du tournoi,
-- ou (21/12/2026) l'autre jour du même week-end proposé par le club (M15 / M18 4x4)
create or replace function impl_proposer_comite(p_club text, p_comite boolean, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare cl text := p->>'cle'; i bigint; d date; org text; tit text; po text; h text := trim(p->>'heure'); j date;
        ex impl_propositions; r impl_propositions;
begin
  if cl !~ '^(chp|pit):\d+$' then raise exception 'Tournoi inconnu'; end if;
  i := split_part(cl, ':', 2)::bigint;
  if cl like 'chp:%' then
    select t.date, t.organisateur, c.nom || ' – Tournoi ' || t.numero, t.competition into d, org, tit, po
      from chp_tournois t join chp_competitions c on c.code = t.competition where t.id = i and t.statut <> 'annule';
  elsif to_regclass('public.pitchoun_plateaux') is not null then
    execute 'select date, organisateur from pitchoun_plateaux where id = $1' into d, org using i;
    tit := 'Pitchoun'' Volley – plateau du ' || to_char(d, 'DD/MM/YYYY'); po := 'PIT';
  end if;
  if d is null then raise exception 'Tournoi introuvable'; end if;
  if d < current_date then raise exception 'Ce tournoi est passé'; end if;
  select * into ex from impl_propositions where campagne_id is null and cle = cl and club = p_club;
  if ex.id is not null and ex.statut <> 'proposee' and not p_comite then
    raise exception 'Le Comité a déjà décidé pour ce tournoi : contactez-le pour tout changement.';
  end if;
  if coalesce((p->>'retirer')::boolean, false) then
    delete from impl_propositions where id = ex.id; return jsonb_build_object('retire', true);
  end if;
  if coalesce(org, '') <> '' and ex.id is null then raise exception 'Ce tournoi a déjà un organisateur.'; end if;
  if h !~ '^\d{2}:\d{2}$' then raise exception 'Heure invalide'; end if;
  if not exists (select 1 from chp_gymnases where cle = p->>'gymnase') then raise exception 'Gymnase inconnu'; end if;
  j := coalesce(nullif(p->>'jour', '')::date, d);
  -- seulement le samedi ou le dimanche du week-end du tournoi
  if j not in (d - ((extract(isodow from d)::int + 1) % 7), d - ((extract(isodow from d)::int + 1) % 7) + 1) then j := d; end if;
  insert into impl_propositions (campagne_id, cle, poule, titre, date_ffvb, club, jour, heure, gymnase, remarque, par_comite)
  values (null, cl, po, tit, d, p_club, j, h, p->>'gymnase', nullif(trim(p->>'remarque'), ''), p_comite)
  on conflict (coalesce(campagne_id, 0), cle, club) do update set heure = excluded.heure, gymnase = excluded.gymnase,
    remarque = excluded.remarque, jour = excluded.jour, date_ffvb = excluded.date_ffvb, par_comite = excluded.par_comite, saisi_le = now()
  returning * into r;
  return to_jsonb(r);
end $$;

-- Club : proposer de recevoir un tournoi jeunes (ou retirer sa proposition : p.retirer)
create or replace function ecl_impl_proposer(p_jeton text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k record; cp impl_campagnes; j date := (p->>'jour')::date; d date := (p->>'date_ffvb')::date; h text := trim(p->>'heure');
        pl jsonb; jn text; r impl_propositions; ex impl_propositions;
begin
  select * into k from impl_club(p_jeton);
  if coalesce(p->>'campagne_id', '') = '' then return impl_proposer_comite(k.c, k.comite, p); end if;
  select * into cp from impl_campagnes where id = (p->>'campagne_id')::bigint and ouverte and type = 'tournois';
  if cp.id is null then raise exception 'Propositions fermées pour ce championnat'; end if;
  if not (upper(p->>'poule') = any(cp.poules)) then raise exception 'Poule non concernée'; end if;
  if cp.date_limite is not null and cp.date_limite < current_date and not k.comite then
    raise exception 'La date limite (%) est dépassée : contactez le Comité.', to_char(cp.date_limite, 'DD/MM/YYYY');
  end if;
  select * into ex from impl_propositions where campagne_id = cp.id and cle = p->>'cle' and club = k.c;
  if ex.id is not null and ex.statut <> 'proposee' and not k.comite then
    raise exception 'Le Comité a déjà décidé pour ce tournoi : contactez-le pour tout changement.';
  end if;
  if coalesce((p->>'retirer')::boolean, false) then
    delete from impl_propositions where id = ex.id; return jsonb_build_object('retire', true);
  end if;
  if exists (select 1 from impl_propositions where campagne_id = cp.id and cle = p->>'cle' and statut = 'retenue' and club <> k.c) then
    raise exception 'Ce tournoi est déjà attribué à un autre club.';
  end if;
  if extract(isodow from j) not in (6, 7) or d is null or abs(j - d) > 1 or date_trunc('week', j) <> date_trunc('week', d) then
    raise exception 'Le jour doit être le samedi ou le dimanche du week-end prévu.';
  end if;
  jn := case extract(isodow from j) when 6 then 'samedi' else 'dimanche' end;
  pl := impl_plage(cp.plages, p->>'poule', jn);
  if h !~ '^\d{2}:\d{2}$' then raise exception 'Heure invalide'; end if;
  if pl = '[]'::jsonb and not k.comite then
    raise exception 'Pas de tournoi le % dans cette catégorie (règlement de l''épreuve). Un autre créneau demande l''accord écrit des autres clubs : faites une demande de modification dans votre espace club du Comité une fois le tournoi implanté.', jn;
  end if;
  if jsonb_array_length(coalesce(nullif(pl, '[]'::jsonb), '[0]')) = 2 and (h < pl->>0 or h > pl->>1) and not k.comite then
    raise exception 'Horaire hors de la plage prévue le % (% – %) : un autre horaire demande l''accord écrit des autres clubs (demande de modification dans votre espace club du Comité, une fois le tournoi implanté).', jn, replace(pl->>0, ':', ' h '), replace(pl->>1, ':', ' h ');
  end if;
  if not exists (select 1 from chp_gymnases where cle = p->>'gymnase') then raise exception 'Gymnase inconnu'; end if;
  insert into impl_propositions (campagne_id, cle, poule, titre, date_ffvb, club, jour, heure, gymnase, remarque, par_comite)
  values (cp.id, p->>'cle', upper(p->>'poule'), p->>'titre', d, k.c, j, h, p->>'gymnase', nullif(trim(p->>'remarque'), ''), k.comite)
  on conflict (coalesce(campagne_id, 0), cle, club) do update set jour = excluded.jour, heure = excluded.heure, gymnase = excluded.gymnase,
    remarque = excluded.remarque, date_ffvb = excluded.date_ffvb, par_comite = excluded.par_comite, saisi_le = now()
  returning * into r;
  return to_jsonb(r);
end $$;

-- Club : proposer un gymnase absent de la liste (rattaché au club ; à vérifier par le Comité dans l'onglet Gymnases)
create or replace function ecl_impl_gymnase(p_jeton text, p_nom text, p_ville text, p_adresse text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k record; f fac_clubs; cl text;
begin
  select * into k from impl_club(p_jeton);
  select * into f from fac_clubs where code = k.c;
  if coalesce(trim(p_nom), '') = '' or coalesce(trim(p_ville), '') = '' then raise exception 'Nom du gymnase et ville obligatoires'; end if;
  cl := upper(regexp_replace(regexp_replace(trim(unaccent_simple(p_nom)), '^(GYMNASE|GYM\.?)\s+(DE LA |DE L''|DES |DU |DE |D'')?', '', 'i'), '\s+', ' ', 'g'));
  insert into chp_gymnases (cle, nom, ville, adresse, club) values (cl, trim(p_nom), trim(p_ville), coalesce(trim(p_adresse), ''), f.nom)
  on conflict (cle) do update set masque = false;
  return jsonb_build_object('cle', cl, 'nom', trim(p_nom), 'ville', trim(p_ville), 'club', f.nom, 'du_club', true);
end $$;

-- Sans accents (pour la clé du gymnase, comme cleGym côté site)
create or replace function unaccent_simple(t text) returns text language sql immutable as $$
  select translate(coalesce(t, ''), 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿÀÂÄÁÃÅÇÉÈÊËÍÌÎÏÑÓÒÔÖÕÚÙÛÜÝ', 'aaaaaaceeeeiiiinooooouuuuyyAAAAAACEEEEIIIINOOOOOUUUUY');
$$;

-- Comité : campagnes et toutes les saisies
create or replace function impl_admin_get(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return jsonb_build_object(
    'campagnes', coalesce((select jsonb_agg(to_jsonb(x) order by x.id desc) from impl_campagnes x), '[]'),
    'saisies', coalesce((select jsonb_agg(to_jsonb(s) || jsonb_build_object('club_nom', f.nom, 'gymnase_nom', g.nom, 'gymnase_ville', g.ville)
                  order by s.jour, s.heure) from impl_saisies s left join fac_clubs f on f.code = s.club left join chp_gymnases g on g.cle = s.gymnase), '[]'),
    'propositions', coalesce((select jsonb_agg(to_jsonb(x) || jsonb_build_object('club_nom', f.nom, 'gymnase_nom', g.nom, 'gymnase_ville', g.ville)
                  order by x.saisi_le) from impl_propositions x left join fac_clubs f on f.code = x.club left join chp_gymnases g on g.cle = x.gymnase), '[]'),
    'tournois_comite', impl_tournois_comite(null),
    'clubs', coalesce((select jsonb_agg(jsonb_build_object('code', code, 'nom', nom, 'email', email) order by nom) from fac_clubs), '[]'));
end $$;

-- 17/12/2026 : étape « saisie au calendrier fédéral » après « retenue » (tournois des championnats jeunes)
alter table impl_propositions add column if not exists saisie_le timestamptz;

-- Comité : retenir une proposition (les autres du même tournoi passent « non retenue »), la refuser, ou revenir à « proposée »
create or replace function impl_admin_decider(pwd text, p_id bigint, p_statut text) returns void
language plpgsql security definer set search_path = public as $$
declare x impl_propositions; gn text; gv text;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if p_statut not in ('proposee', 'retenue', 'non_retenue') then raise exception 'Statut inconnu'; end if;
  select * into x from impl_propositions where id = p_id;
  if x.id is null then raise exception 'Proposition introuvable'; end if;
  if p_statut = 'retenue' then
    update impl_propositions set statut = 'non_retenue', decide_le = now()
     where coalesce(campagne_id, 0) = coalesce(x.campagne_id, 0) and cle = x.cle and id <> x.id and statut <> 'non_retenue';
    -- Tournoi du Comité / plateau Pitchoun' : on remplit le calendrier volley83.fr (seulement les cases vides)
    select g.nom, g.ville into gn, gv from chp_gymnases g where g.cle = x.gymnase;
    if x.cle like 'chp:%' then
      -- 21/12/2026 : le jour proposé par le club (samedi ou dimanche du même week-end) devient la date du tournoi
      update chp_tournois set date = coalesce(x.jour, date) where id = split_part(x.cle, ':', 2)::bigint and x.jour is not null and x.jour <> date
         and x.jour between date - 1 and date + 1;
      update chp_tournois set organisateur = coalesce(nullif(organisateur, ''), x.club), lieu = coalesce(nullif(lieu, ''), gn),
             ville = coalesce(nullif(ville, ''), gv), heure = coalesce(nullif(heure, ''), x.heure)
       where id = split_part(x.cle, ':', 2)::bigint;
    elsif x.cle like 'pit:%' and to_regclass('public.pitchoun_plateaux') is not null then
      -- 21/12/2026 : jour proposé (samedi ou dimanche du même week-end) = date du plateau
      if x.jour is not null then
        execute 'update pitchoun_plateaux set date = $2 where id = $1 and date <> $2 and $2 between date - 1 and date + 1'
          using split_part(x.cle, ':', 2)::bigint, x.jour;
      end if;
      execute 'update pitchoun_plateaux set organisateur = coalesce(nullif(organisateur, ''''), $2), lieu = coalesce(nullif(lieu, ''''), $3),
               ville = coalesce(nullif(ville, ''''), $4), heure = coalesce(nullif(heure, ''''), $5) where id = $1'
        using split_part(x.cle, ':', 2)::bigint, (select nom from fac_clubs where code = x.club), gn, gv, x.heure;
    end if;
  elsif x.statut = 'retenue' then   -- on annule le choix : les autres redeviennent « proposées »
    update impl_propositions set statut = 'proposee', decide_le = null
     where coalesce(campagne_id, 0) = coalesce(x.campagne_id, 0) and cle = x.cle and id <> x.id and statut = 'non_retenue';
  end if;
  update impl_propositions set statut = p_statut, decide_le = case when p_statut = 'proposee' then null else now() end,
         saisie_le = case when p_statut = 'retenue' and x.statut = 'retenue' then x.saisie_le end where id = x.id;
end $$;

-- Comité : créer / modifier / supprimer une campagne
create or replace function impl_admin_campagne(pwd text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare i bigint := nullif(p->>'id', '')::bigint;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if p ? 'supprimer' then delete from impl_campagnes where id = i; return i; end if;
  if i is null then
    insert into impl_campagnes (type, titre, poules, date_limite, ouverte, plages, jour_defaut)
    values (coalesce(nullif(p->>'type', ''), 'matchs'), p->>'titre', array(select upper(trim(x)) from jsonb_array_elements_text(p->'poules') x where trim(x) <> ''),
            nullif(p->>'date_limite', '')::date, coalesce((p->>'ouverte')::boolean, true),
            coalesce(p->'plages', '{"samedi": ["17:00", "21:00"], "dimanche": ["10:00", "18:00"]}'), coalesce(p->>'jour_defaut', 'samedi'))
    returning id into i;
  else
    update impl_campagnes set titre = p->>'titre',
      poules = array(select upper(trim(x)) from jsonb_array_elements_text(p->'poules') x where trim(x) <> ''),
      date_limite = nullif(p->>'date_limite', '')::date, ouverte = coalesce((p->>'ouverte')::boolean, ouverte),
      plages = coalesce(p->'plages', plages), type = coalesce(nullif(p->>'type', ''), type), jour_defaut = coalesce(p->>'jour_defaut', jour_defaut)
    where id = i;
  end if;
  return i;
end $$;

-- Comité : implantations de tournois jeunes retenues, cochées « saisie faite » sur le site fédéral (ou décochées)
create or replace function impl_admin_saisie(pwd text, p_ids bigint[], p_val boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update impl_propositions set saisie_le = case when p_val then coalesce(saisie_le, now()) end where id = any(p_ids) and statut = 'retenue';
end $$;

-- Comité : cocher / décocher « validé » (reporté dans l'espace fédéral)
create or replace function impl_admin_reporte(pwd text, p_codes text[], p_val boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update impl_saisies set reporte_le = case when p_val then now() end where code_match = any(p_codes);
end $$;

revoke execute on function impl_club(text) from public, anon, authenticated;
revoke execute on function impl_proposer_comite(text, boolean, jsonb), impl_tournois_comite(text) from public, anon, authenticated;
grant execute on function ecl_impl_get(text), ecl_impl_equipes(text, text[]), ecl_impl_saisir(text, jsonb), ecl_impl_gymnase(text, text, text, text),
  ecl_impl_proposer(text, jsonb), impl_admin_decider(text, bigint, text),
  impl_admin_get(text), impl_admin_campagne(text, jsonb), impl_admin_reporte(text, text[], boolean), impl_admin_saisie(text, bigint[], boolean) to anon, authenticated;
