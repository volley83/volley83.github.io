-- =====================================================================
-- Espace club du Comité : votes des clubs (12/12/2026)
-- Ex. : choix de la formule de la 2e phase d'un championnat jeunes. Le Comité crée le vote (formules, date limite)
-- et indique les clubs concernés avec leurs équipes : une équipe = une voix. La carte n'apparaît dans l'espace club
-- que si le club a des voix dans un vote ouvert (ou récemment clos, pour le résultat).
-- À lancer après sql/facturation/supabase-facturation.sql et sql/espace-club/supabase-espace-club.sql
-- (et sql/espace-club/supabase-modifications.sql pour les mails). Relançable sans risque.
-- =====================================================================

create table if not exists vote_scrutins (
  id            bigint generated always as identity primary key,
  titre         text not null,
  description   text,
  options       jsonb not null default '[]',      -- [{id:'A', titre, detail, lien}]
  date_limite   timestamptz,
  statut        text not null default 'brouillon' check (statut in ('brouillon', 'ouvert', 'clos')),
  resultats_visibles boolean not null default true,   -- résultat montré aux clubs concernés après la clôture
  created_at    timestamptz not null default now()
);

create table if not exists vote_voix (
  id          bigint generated always as identity primary key,
  scrutin_id  bigint not null references vote_scrutins(id) on delete cascade,
  club        text not null references fac_clubs(code) on update cascade,
  numero      int not null,
  equipe      text,
  choix       text,
  vote_le     timestamptz,
  par_comite  boolean not null default false,
  unique (scrutin_id, club, numero)
);

-- 12/12/2026 : mode « pour / contre » (choix_multiples = true) : chaque voix dit pour ou contre sur chaque formule (avis),
-- et indique sa formule préférée si elle est pour plusieurs (prefere = id, ou '=' pas de préférence) ; choix = formules « pour » (« A,B »).
-- choix_multiples = false : une seule formule par voix (choix = « A »).
alter table vote_scrutins add column if not exists choix_multiples boolean not null default true;
alter table vote_voix add column if not exists avis jsonb;
alter table vote_voix add column if not exists prefere text;

alter table vote_scrutins enable row level security;
alter table vote_voix enable row level security;

-- Vote encore possible : ouvert et date limite non passée
create or replace function vote_ouvert(s vote_scrutins) returns boolean
language sql stable as $$ select s.statut = 'ouvert' and (s.date_limite is null or now() < s.date_limite) $$;

create or replace function vote_resultats(p_id bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  -- {A: voix pour A (ou ayant choisi A), …, _exprimees, _multiples: voix pour plusieurs formules,
  --  _contre: {A: voix contre A}, _pref: {A: voix préférant A, '=': sans préférence}}
  select coalesce((select jsonb_object_agg(c, n) from (select c, count(*) n from vote_voix, unnest(string_to_array(choix, ',')) c
                     where scrutin_id = p_id and choix is not null group by c) x), '{}')
    || jsonb_build_object('_exprimees', (select count(*) from vote_voix where scrutin_id = p_id and (choix is not null or avis is not null)),
                          '_multiples', (select count(*) from vote_voix where scrutin_id = p_id and choix like '%,%'),
                          '_contre', coalesce((select jsonb_object_agg(k, n) from (select k, count(*) n from vote_voix, jsonb_each_text(avis) a(k, val)
                                      where scrutin_id = p_id and val = 'contre' group by k) y), '{}'),
                          '_pref', coalesce((select jsonb_object_agg(pr, n) from (select coalesce(prefere, case when choix not like '%,%' then choix end) pr, count(*) n
                                      from vote_voix where scrutin_id = p_id and choix is not null group by 1) z where pr is not null), '{}'));
$$;

create or replace function vote_mail(p_a text, p_sujet text, p_texte text) returns void
language plpgsql security definer set search_path = public as $$
declare t text := p_texte || E'\n\nSportivement,\n\nComité du Var de Volley-Ball\nLa Commission Sportive\nhttps://volley83.fr\n\n(Mail envoyé automatiquement par le site du Comité.)';
begin
  if coalesce(trim(p_a), '') = '' or to_regclass('public.mail_file') is null or to_regprocedure('mod_html(text)') is null then return; end if;
  execute 'insert into mail_file (a, sujet, texte, html) values ($1, $2, $3, mod_html($3))' using trim(p_a), p_sujet, t;
end $$;

-- =====================================================================
-- Club
-- =====================================================================
create or replace function vote_club_get(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club(p_jeton);
begin
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'id', s.id, 'titre', s.titre, 'description', s.description, 'options', s.options, 'date_limite', s.date_limite,
      'ouvert', vote_ouvert(s), 'choix_multiples', s.choix_multiples,
      'voix', (select jsonb_agg(jsonb_build_object('numero', v.numero, 'equipe', v.equipe, 'choix', v.choix, 'avis', v.avis, 'prefere', v.prefere, 'vote_le', v.vote_le) order by v.numero)
                 from vote_voix v where v.scrutin_id = s.id and v.club = c),
      'resultats', case when not vote_ouvert(s) and s.resultats_visibles then vote_resultats(s.id) end
    ) order by s.date_limite nulls last), '[]')
    from vote_scrutins s
   where s.statut <> 'brouillon'
     and exists (select 1 from vote_voix v where v.scrutin_id = s.id and v.club = c)
     and (vote_ouvert(s) or coalesce(s.date_limite, s.created_at) > now() - interval '30 days'));
end $$;

-- Choix normalisé « A,B » (ordre des formules) ; null si vide ; erreur si formule inconnue ou plusieurs sans l'option
create or replace function vote_norm(s vote_scrutins, p jsonb) returns text
language plpgsql stable as $$
declare l text[]; r text;
begin
  if p is null or p = 'null'::jsonb then return null; end if;
  l := case when jsonb_typeof(p) = 'array' then array(select jsonb_array_elements_text(p)) else string_to_array(p #>> '{}', ',') end;
  l := array(select distinct trim(x) from unnest(l) x where trim(x) <> '');
  if cardinality(l) = 0 then return null; end if;
  if exists (select 1 from unnest(l) x where not exists (select 1 from jsonb_array_elements(s.options) o where o->>'id' = x)) then raise exception 'Choix inconnu'; end if;
  if cardinality(l) > 1 and not s.choix_multiples then raise exception 'Une seule formule par voix pour ce vote.'; end if;
  select string_agg(o->>'id', ',' order by n) into r from jsonb_array_elements(s.options) with ordinality t(o, n) where o->>'id' = any(l);
  return r;
end $$;

-- Enregistre une voix. Mode une formule : v = "A" (ou null). Mode pour / contre : v = {"avis": {"A": "pour", "B": "contre"}, "prefere": "A" | "="} (ou null)
create or replace function vote_poser(s vote_scrutins, p_voix bigint, v jsonb, p_comite boolean) returns void
language plpgsql security definer set search_path = public as $$
declare av jsonb; pours text[]; pr text; ch text;
begin
  if v is null or v = 'null'::jsonb or v = '{}'::jsonb or v = '""'::jsonb or v = '[]'::jsonb then
    update vote_voix set choix = null, avis = null, prefere = null, vote_le = null, par_comite = false where id = p_voix; return;
  end if;
  if not s.choix_multiples then
    ch := vote_norm(s, v);
    update vote_voix set choix = ch, avis = null, prefere = null, vote_le = case when ch is null then null else now() end, par_comite = p_comite and ch is not null where id = p_voix;
    return;
  end if;
  av := coalesce(v->'avis', '{}');
  if exists (select 1 from jsonb_array_elements(s.options) o where coalesce(av->>(o->>'id'), '') not in ('pour', 'contre')) then
    raise exception 'Indiquez « pour » ou « contre » pour chaque formule.';
  end if;
  av := (select jsonb_object_agg(o->>'id', av->>(o->>'id')) from jsonb_array_elements(s.options) o);
  pours := array(select o->>'id' from jsonb_array_elements(s.options) with ordinality t(o, n) where av->>(o->>'id') = 'pour' order by n);
  pr := nullif(v->>'prefere', '');
  if cardinality(pours) >= 2 then
    if pr is null then raise exception 'Indiquez la formule préférée (ou « pas de préférence »).'; end if;
    if pr <> '=' and not pr = any(pours) then raise exception 'La formule préférée doit être une formule pour laquelle vous êtes « pour ».'; end if;
  else pr := null; end if;
  update vote_voix set avis = av, prefere = pr, choix = nullif(array_to_string(pours, ','), ''), vote_le = now(), par_comite = p_comite where id = p_voix;
end $$;

-- p_choix : {"1": <voix 1>, "2": <voix 2>} (format de vote_poser) ; vote modifiable jusqu'à la date limite
create or replace function vote_club_voter(p_jeton text, p_id bigint, p_choix jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton); s vote_scrutins; k text; v jsonb; vid bigint;
begin
  select * into s from vote_scrutins where id = p_id;
  if s.id is null or not vote_ouvert(s) then raise exception 'Le vote est clos.'; end if;
  for k, v in select * from jsonb_each(coalesce(p_choix, '{}')) loop
    select id into vid from vote_voix where scrutin_id = p_id and club = c and numero = k::int;
    if vid is not null then perform vote_poser(s, vid, v, false); end if;
  end loop;
end $$;

-- =====================================================================
-- Comité
-- =====================================================================
create or replace function vote_admin_get(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return jsonb_build_object(
    'scrutins', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'titre', s.titre, 'description', s.description, 'options', s.options, 'statut', s.statut,
        'date_limite', s.date_limite, 'date_limite_locale', to_char(s.date_limite at time zone 'Europe/Paris', 'YYYY-MM-DD"T"HH24:MI'),
        'ouvert', vote_ouvert(s), 'resultats_visibles', s.resultats_visibles, 'choix_multiples', s.choix_multiples, 'resultats', vote_resultats(s.id),
        'voix', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'club', v.club, 'club_nom', f.nom, 'numero', v.numero, 'equipe', v.equipe,
                   'choix', v.choix, 'avis', v.avis, 'prefere', v.prefere, 'vote_le', v.vote_le, 'par_comite', v.par_comite) order by f.nom, v.numero), '[]')
                   from vote_voix v join fac_clubs f on f.code = v.club where v.scrutin_id = s.id)
      ) order by s.created_at desc), '[]') from vote_scrutins s),
    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'nom', nom) order by ordre, nom), '[]') from fac_clubs where actif));
end $$;

-- p : {id?, titre, description, options:[{id,titre,detail,lien}], date_limite:'YYYY-MM-DDTHH:MI' (heure de Paris), resultats_visibles,
--      clubs:[{club, equipes:['M13 F 1','M13 F 2']}]}  → une voix par équipe
create or replace function vote_admin_save(pwd text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare sid bigint := nullif(p->>'id', '')::bigint; x jsonb; e jsonb; n int; o jsonb := coalesce(p->'options', '[]');
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if trim(coalesce(p->>'titre', '')) = '' then raise exception 'Titre obligatoire'; end if;
  if jsonb_array_length(o) < 2 then raise exception 'Indiquez au moins deux formules.'; end if;
  if exists (select 1 from jsonb_array_elements(o) z where trim(coalesce(z->>'titre', '')) = '') then raise exception 'Chaque formule doit avoir un titre.'; end if;
  if sid is null then
    insert into vote_scrutins (titre, description, options, date_limite, resultats_visibles, choix_multiples)
    values (trim(p->>'titre'), nullif(trim(p->>'description'), ''), o,
            (nullif(p->>'date_limite', '')::timestamp at time zone 'Europe/Paris'), coalesce((p->>'resultats_visibles')::boolean, true),
            coalesce((p->>'choix_multiples')::boolean, true))
    returning id into sid;
  else
    if exists (select 1 from vote_voix v, unnest(string_to_array(v.choix, ',')) c where v.scrutin_id = sid
                and not exists (select 1 from jsonb_array_elements(o) z where z->>'id' = c)) then
      raise exception 'Une formule supprimée a déjà reçu des voix : impossible de la retirer.';
    end if;
    update vote_scrutins set titre = trim(p->>'titre'), description = nullif(trim(p->>'description'), ''), options = o,
      date_limite = (nullif(p->>'date_limite', '')::timestamp at time zone 'Europe/Paris'),
      resultats_visibles = coalesce((p->>'resultats_visibles')::boolean, true)
    where id = sid;
    if coalesce((p->>'choix_multiples')::boolean, true) is distinct from (select choix_multiples from vote_scrutins where id = sid)
       and exists (select 1 from vote_voix where scrutin_id = sid and (choix is not null or avis is not null)) then
      raise exception 'Des clubs ont déjà voté : impossible de changer le mode de vote.';
    end if;
    if exists (select 1 from vote_voix v, jsonb_object_keys(coalesce(v.avis, '{}')) k where v.scrutin_id = sid
                and not exists (select 1 from jsonb_array_elements(o) z where z->>'id' = k)) then
      raise exception 'Une formule supprimée a déjà reçu des avis : impossible de la retirer.';
    end if;
    update vote_scrutins set choix_multiples = coalesce((p->>'choix_multiples')::boolean, true) where id = sid;
  end if;

  if p ? 'clubs' then
    -- clubs retirés de la liste
    delete from vote_voix where scrutin_id = sid
      and club not in (select z->>'club' from jsonb_array_elements(p->'clubs') z where jsonb_array_length(coalesce(z->'equipes', '[]')) > 0);
    for x in select * from jsonb_array_elements(p->'clubs') loop
      n := 0;
      for e in select * from jsonb_array_elements(coalesce(x->'equipes', '[]')) loop
        n := n + 1;
        insert into vote_voix (scrutin_id, club, numero, equipe) values (sid, x->>'club', n, nullif(trim(e #>> '{}'), ''))
        on conflict (scrutin_id, club, numero) do update set equipe = excluded.equipe;
      end loop;
      delete from vote_voix where scrutin_id = sid and club = x->>'club' and numero > n;   -- équipes en moins (les dernières)
    end loop;
  end if;
  return sid;
end $$;

create or replace function vote_admin_statut(pwd text, p_id bigint, p_statut text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if p_statut = 'supprimer' then delete from vote_scrutins where id = p_id; return; end if;
  if p_statut = 'ouvert' and not exists (select 1 from vote_voix where scrutin_id = p_id) then raise exception 'Ajoutez d''abord les clubs concernés et leurs équipes.'; end if;
  update vote_scrutins set statut = p_statut where id = p_id;
end $$;

-- Vote saisi par le Comité pour un club (ex. réponse reçue par téléphone ou par mail) ; p_choix au format de vote_poser
drop function if exists vote_admin_choix(text, bigint, text);
create or replace function vote_admin_choix(pwd text, p_voix bigint, p_choix jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare s vote_scrutins;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select sc.* into s from vote_scrutins sc join vote_voix v on v.scrutin_id = sc.id where v.id = p_voix;
  perform vote_poser(s, p_voix, p_choix, true);
end $$;

-- Mails aux clubs concernés : 'ouverture' (tous) ou 'relance' (clubs ayant au moins une voix non exprimée) ; renvoie le nombre de mails
create or replace function vote_admin_mail(pwd text, p_id bigint, p_type text) returns int
language plpgsql security definer set search_path = public as $$
declare s vote_scrutins; f record; n int := 0; lim text; forms text;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select * into s from vote_scrutins where id = p_id;
  if s.id is null or not vote_ouvert(s) then raise exception 'Le vote doit être ouvert (et la date limite pas encore passée).'; end if;
  lim := case when s.date_limite is null then '' else E'\nDate limite : ' || to_char(s.date_limite at time zone 'Europe/Paris', 'DD/MM/YYYY à HH24"h"MI') end;
  select string_agg('- Formule ' || (o->>'id') || ' : ' || (o->>'titre'), E'\n') into forms from jsonb_array_elements(s.options) o;
  for f in select fc.code, fc.email, count(*) nb, count(*) filter (where v.choix is null and v.avis is null) manque,
                  string_agg(v.equipe, ', ' order by v.numero) eqs
             from vote_voix v join fac_clubs fc on fc.code = v.club where v.scrutin_id = p_id group by fc.code, fc.email loop
    if p_type = 'relance' and f.manque = 0 then continue; end if;
    perform vote_mail(f.email,
      case when p_type = 'relance' then 'Rappel – Vote : ' else 'Vote : ' end || s.titre,
      'Bonjour,' || E'\n\n'
      || case when p_type = 'relance' then 'Votre club n''a pas encore exprimé toutes ses voix pour le vote suivant : ' else 'Votre club est appelé à voter : ' end
      || s.titre || E'.\n\n' || coalesce(s.description || E'\n\n', '')
      || 'Formules proposées :' || E'\n' || forms || E'\n\n'
      || 'Votre club dispose de ' || f.nb || ' voix (une par équipe concernée' || coalesce(' : ' || f.eqs, '') || ').' || lim
      || E'\n\nMerci de voir avec les éducateurs de vos équipes concernées la formule qu''ils préfèrent.'
      || case when s.choix_multiples then E'\nPour chaque formule, indiquez si vous êtes pour ou contre ; si plusieurs formules vous conviennent, précisez celle que vous préférez.' else '' end
      || E'\n\nPour voter : votre espace club du Comité, carte « Vote » : https://volley83.fr/espace-club/\nVous pouvez modifier votre vote jusqu''à la date limite.');
    n := n + 1;
  end loop;
  return n;
end $$;

revoke execute on function vote_ouvert(vote_scrutins), vote_norm(vote_scrutins, jsonb), vote_poser(vote_scrutins, bigint, jsonb, boolean), vote_resultats(bigint), vote_mail(text, text, text) from public, anon, authenticated;
grant execute on function vote_club_get(text), vote_club_voter(text, bigint, jsonb),
  vote_admin_get(text), vote_admin_save(text, jsonb), vote_admin_statut(text, bigint, text), vote_admin_choix(text, bigint, jsonb),
  vote_admin_mail(text, bigint, text)
to anon;
