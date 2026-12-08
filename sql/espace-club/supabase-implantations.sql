-- =====================================================================
--  Espace club du Comité : « Vos implantations » (en construction, pas encore en ligne)
--  Le Comité ouvre une saisie (campagne) pour des poules du calendrier FF Volley (ex. Senior Accession
--  phase 2) ; chaque club indique pour ses matchs à domicile le jour (samedi / dimanche du même
--  week-end), l'heure (plage autorisée) et le gymnase (liste des gymnases, jamais tapé à la main).
--  Le Comité voit les saisies, les reporte dans le logiciel fédéral et les coche « reporté ».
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
  pl := cp.plages -> jn;
  if h !~ '^\d{2}:\d{2}$' then raise exception 'Heure invalide'; end if;
  if pl is not null and (h < pl->>0 or h > pl->>1) and not k.comite then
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
    'clubs', coalesce((select jsonb_agg(jsonb_build_object('code', code, 'nom', nom, 'email', email) order by nom) from fac_clubs), '[]'));
end $$;

-- Comité : créer / modifier / supprimer une campagne
create or replace function impl_admin_campagne(pwd text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare i bigint := nullif(p->>'id', '')::bigint;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if p ? 'supprimer' then delete from impl_campagnes where id = i; return i; end if;
  if i is null then
    insert into impl_campagnes (titre, poules, date_limite, ouverte, plages, jour_defaut)
    values (p->>'titre', array(select upper(trim(x)) from jsonb_array_elements_text(p->'poules') x where trim(x) <> ''),
            nullif(p->>'date_limite', '')::date, coalesce((p->>'ouverte')::boolean, true),
            coalesce(p->'plages', '{"samedi": ["17:00", "21:00"], "dimanche": ["10:00", "18:00"]}'), coalesce(p->>'jour_defaut', 'samedi'))
    returning id into i;
  else
    update impl_campagnes set titre = p->>'titre',
      poules = array(select upper(trim(x)) from jsonb_array_elements_text(p->'poules') x where trim(x) <> ''),
      date_limite = nullif(p->>'date_limite', '')::date, ouverte = coalesce((p->>'ouverte')::boolean, ouverte),
      plages = coalesce(p->'plages', plages), jour_defaut = coalesce(p->>'jour_defaut', jour_defaut)
    where id = i;
  end if;
  return i;
end $$;

-- Comité : cocher / décocher « reporté dans le logiciel fédéral »
create or replace function impl_admin_reporte(pwd text, p_codes text[], p_val boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update impl_saisies set reporte_le = case when p_val then now() end where code_match = any(p_codes);
end $$;

revoke execute on function impl_club(text) from public, anon, authenticated;
grant execute on function ecl_impl_get(text), ecl_impl_equipes(text, text[]), ecl_impl_saisir(text, jsonb), ecl_impl_gymnase(text, text, text, text),
  impl_admin_get(text), impl_admin_campagne(text, jsonb), impl_admin_reporte(text, text[], boolean) to anon, authenticated;
