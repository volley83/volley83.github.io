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

alter table vote_scrutins enable row level security;
alter table vote_voix enable row level security;

-- Vote encore possible : ouvert et date limite non passée
create or replace function vote_ouvert(s vote_scrutins) returns boolean
language sql stable as $$ select s.statut = 'ouvert' and (s.date_limite is null or now() < s.date_limite) $$;

create or replace function vote_resultats(p_id bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(choix, n), '{}') from (select choix, count(*) n from vote_voix where scrutin_id = p_id and choix is not null group by choix) x;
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
      'ouvert', vote_ouvert(s),
      'voix', (select jsonb_agg(jsonb_build_object('numero', v.numero, 'equipe', v.equipe, 'choix', v.choix, 'vote_le', v.vote_le) order by v.numero)
                 from vote_voix v where v.scrutin_id = s.id and v.club = c),
      'resultats', case when not vote_ouvert(s) and s.resultats_visibles then vote_resultats(s.id) end
    ) order by s.date_limite nulls last), '[]')
    from vote_scrutins s
   where s.statut <> 'brouillon'
     and exists (select 1 from vote_voix v where v.scrutin_id = s.id and v.club = c)
     and (vote_ouvert(s) or coalesce(s.date_limite, s.created_at) > now() - interval '30 days'));
end $$;

-- p_choix : {"1": "A", "2": "B"} (numéro de voix → formule) ; vote modifiable jusqu'à la date limite
create or replace function vote_club_voter(p_jeton text, p_id bigint, p_choix jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton); s vote_scrutins; k text; v text;
begin
  select * into s from vote_scrutins where id = p_id;
  if s.id is null or not vote_ouvert(s) then raise exception 'Le vote est clos.'; end if;
  for k, v in select * from jsonb_each_text(coalesce(p_choix, '{}')) loop
    if v is not null and not exists (select 1 from jsonb_array_elements(s.options) o where o->>'id' = v) then raise exception 'Choix inconnu'; end if;
    update vote_voix set choix = v, vote_le = case when v is null then null else now() end, par_comite = false
     where scrutin_id = p_id and club = c and numero = k::int;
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
        'ouvert', vote_ouvert(s), 'resultats_visibles', s.resultats_visibles, 'resultats', vote_resultats(s.id),
        'voix', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'club', v.club, 'club_nom', f.nom, 'numero', v.numero, 'equipe', v.equipe,
                   'choix', v.choix, 'vote_le', v.vote_le, 'par_comite', v.par_comite) order by f.nom, v.numero), '[]')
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
    insert into vote_scrutins (titre, description, options, date_limite, resultats_visibles)
    values (trim(p->>'titre'), nullif(trim(p->>'description'), ''), o,
            (nullif(p->>'date_limite', '')::timestamp at time zone 'Europe/Paris'), coalesce((p->>'resultats_visibles')::boolean, true))
    returning id into sid;
  else
    if exists (select 1 from vote_voix v where v.scrutin_id = sid and v.choix is not null
                and not exists (select 1 from jsonb_array_elements(o) z where z->>'id' = v.choix)) then
      raise exception 'Une formule supprimée a déjà reçu des voix : impossible de la retirer.';
    end if;
    update vote_scrutins set titre = trim(p->>'titre'), description = nullif(trim(p->>'description'), ''), options = o,
      date_limite = (nullif(p->>'date_limite', '')::timestamp at time zone 'Europe/Paris'),
      resultats_visibles = coalesce((p->>'resultats_visibles')::boolean, true)
    where id = sid;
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

-- Vote saisi par le Comité pour un club (ex. réponse reçue par téléphone ou par mail)
create or replace function vote_admin_choix(pwd text, p_voix bigint, p_choix text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update vote_voix set choix = nullif(p_choix, ''), vote_le = case when nullif(p_choix, '') is null then null else now() end, par_comite = nullif(p_choix, '') is not null
   where id = p_voix;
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
  for f in select fc.code, fc.email, count(*) nb, count(*) filter (where v.choix is null) manque,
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
      || E'\n\nPour voter : votre espace club du Comité, carte « Vote » : https://volley83.fr/espace-club/\nVous pouvez modifier votre vote jusqu''à la date limite.');
    n := n + 1;
  end loop;
  return n;
end $$;

revoke execute on function vote_ouvert(vote_scrutins), vote_resultats(bigint), vote_mail(text, text, text) from public, anon, authenticated;
grant execute on function vote_club_get(text), vote_club_voter(text, bigint, jsonb),
  vote_admin_get(text), vote_admin_save(text, jsonb), vote_admin_statut(text, bigint, text), vote_admin_choix(text, bigint, text),
  vote_admin_mail(text, bigint, text)
to anon;
