-- =====================================================================
--  Espace club du Comité : « Suivi de vos licenciés en stage » (30/11/2026)
--  Le club voit SES licenciés convoqués (CDE) ou inscrits (beach, été) aux stages
--  du Comité de la saison : nom, prénom et réponse (présent / absent / sans réponse,
--  liste d'attente). Jamais de coordonnées, de paiement ni de documents
--  (décision de Clément). Une fois le stage terminé : lien des points travaillés.
--
--  Le club de l'enfant est un texte libre (import Excel, formulaire beach) : il est
--  reconnu d'après le sigle, le nom ou les autres noms du club (Facturation),
--  sinon le Comité le rattache à la main (accès Comité de l'espace club,
--  onglet « Clubs des stagiaires ») ; le rattachement vaut pour toute écriture
--  identique (« Le Luc » → LLVB pour tous les enfants).
--
--  À lancer dans Supabase › SQL Editor (coller tout › Run), après les scripts
--  stages et espace club. Relançable sans risque.
-- =====================================================================

create table if not exists stg_club_alias (
  cle   text primary key,                      -- texte du club simplifié (ecl_norm)
  texte text not null,                         -- texte tel qu'il a été saisi
  code  text references fac_clubs(code) on update cascade on delete cascade,  -- null = « pas un club du Var / hors comité »
  le    timestamptz not null default now()
);
alter table stg_club_alias enable row level security;
revoke all on stg_club_alias from anon, authenticated;

-- Sigle du club d'après le texte saisi (null si non reconnu ou marqué « hors Var »)
create or replace function stg_club_de(t text) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select a.code from stg_club_alias a where a.cle = ecl_norm(t)),
    case when exists (select 1 from stg_club_alias a where a.cle = ecl_norm(t)) then null else
    (select f.code from fac_clubs f
      where ecl_norm(t) <> '' and (
            ecl_norm(t) = ecl_norm(f.code) or ecl_norm(t) = ecl_norm(f.nom)
         or ecl_norm(t) in (select ecl_norm(x) from unnest(string_to_array(coalesce(f.alias, ''), ',')) x where trim(x) <> '')
         or exists (select 1 from chp_clubs k where k.code = f.code and ecl_norm(k.nom) = ecl_norm(t))
         or exists (select 1 from clb_clubs k where k.code = f.code and ecl_norm(k.nom) = ecl_norm(t)))
      order by f.code limit 1) end,
    -- début du nom d'un seul club : « Vidauban » → Vidauban Volley-Ball (5 lettres au moins)
    case when exists (select 1 from stg_club_alias a where a.cle = ecl_norm(t)) or length(ecl_norm(t)) < 5 then null else
    (select min(f.code) from fac_clubs f where f.actif and ecl_norm(f.nom) like ecl_norm(t) || '%'
      having count(*) = 1) end);
$$;

-- ---------- Club ----------
alter table stg_convocations add column if not exists non_reponse boolean not null default false;   -- pas de réponse dans les délais (≠ absent excusé)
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

-- ---------- Comité ----------
-- Écritures de club des stagiaires de la saison : reconnues ou non, nombre d'enfants
create or replace function stg_admin_clubs(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return jsonb_build_object(
    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'nom', nom) order by nom), '[]') from fac_clubs where actif),
    'textes', (select coalesce(jsonb_agg(jsonb_build_object('texte', g.texte, 'code', stg_club_de(g.texte),
                'manuel', exists (select 1 from stg_club_alias a where a.cle = g.cle),
                'hors', exists (select 1 from stg_club_alias a where a.cle = g.cle and a.code is null),
                'nb', g.nb, 'exemples', g.exemples) order by stg_club_de(g.texte) is not null, g.texte), '[]')
       from (select ecl_norm(e.club) as cle, min(coalesce(trim(e.club), '')) as texte, count(distinct e.id) as nb,
                    (array_agg(distinct e.prenom || ' ' || e.nom))[1:3] as exemples
               from stg_enfants e join stg_convocations v on v.enfant_id = e.id join stg_stages s on s.id = v.stage_id
              where coalesce(s.date_fin, s.date_debut) >= ecl_debut_saison()
              group by ecl_norm(e.club)) g));
end $$;

-- Rattacher une écriture à un club (p_code = sigle), la marquer « hors comité » (p_code = ''), ou revenir à l'automatique (p_code null)
create or replace function stg_admin_club_alias(pwd text, p_texte text, p_code text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if p_code is null then delete from stg_club_alias where cle = ecl_norm(p_texte); return; end if;
  insert into stg_club_alias (cle, texte, code) values (ecl_norm(p_texte), trim(p_texte), nullif(upper(trim(p_code)), ''))
  on conflict (cle) do update set texte = excluded.texte, code = excluded.code, le = now();
end $$;

-- ---------- Droits ----------
revoke execute on function stg_club_de(text) from public, anon, authenticated;
grant execute on function ecl_stages(text), stg_admin_clubs(text), stg_admin_club_alias(text, text, text) to anon;
