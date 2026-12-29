-- Points travaillés : un document pour les filles et un pour les garçons (comme la convocation)
-- points_url   = document des filles, ou de tout le monde si points_url_m est vide
-- points_url_m = document des garçons, si différent
-- Espace parents : chaque famille ne voit que le document du groupe de son enfant.
-- Espace club : le document de chaque groupe où le club a des licenciés, une fois le stage terminé.
-- À lancer une fois dans Supabase › SQL Editor (après supabase-stages.sql et l'espace club). Relançable, aucune donnée supprimée.

alter table stg_stages add column if not exists points_url_m text;

-- Admin : enregistre le lien des garçons (appelé juste après stg_admin_save_stage)
create or replace function stg_admin_save_points_m(pwd text, sid bigint, p_url text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update stg_stages set points_url_m = nullif(trim(p_url), '') where id = sid;
end $$;

-- Espace parents : lien des points travaillés selon le groupe de l'enfant, par stage
create or replace function stg_parent_points(p_nom text, p_annee int, p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare eid bigint := stg_find_child(p_nom, p_annee, p_code);
begin
  if eid is null then return '{}'; end if;
  return coalesce((select jsonb_object_agg(v.stage_id::text,
                            case when e.sexe = 'M' and s.points_url_m is not null then s.points_url_m else s.points_url end)
                     from stg_convocations v join stg_stages s on s.id = v.stage_id join stg_enfants e on e.id = v.enfant_id
                    where v.enfant_id = eid and coalesce(s.points_url, s.points_url_m) is not null), '{}');
end $$;

-- Espace club : lien des garçons des stages terminés où le club a des licenciés (le lien des filles est déjà dans ecl_stages)
create or replace function ecl_stages_points_m(p_jeton text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c text := ecl_club_suivi(p_jeton);
begin
  return coalesce((select jsonb_object_agg(s.id::text, s.points_url_m)
                     from stg_stages s
                    where s.actif and s.points_url_m is not null and coalesce(s.date_fin, s.date_debut) < current_date
                      and exists (select 1 from stg_convocations v join stg_enfants e on e.id = v.enfant_id
                                   where v.stage_id = s.id and stg_club_de(e.club) = c)), '{}');
end $$;

grant execute on function stg_admin_save_points_m(text, bigint, text), stg_parent_points(text, int, text),
  ecl_stages_points_m(text) to anon, authenticated;

-- Stage de Noël 2026 : un document par groupe
update stg_stages set points_url   = 'https://volley83.github.io/stages/docs/points-travailles-noel-2026-filles.pdf',
                      points_url_m = 'https://volley83.github.io/stages/docs/points-travailles-noel-2026-garcons.pdf'
 where titre ilike '%Noël 2026%';

-- Vérification : le stage de Noël doit afficher les deux liens
select titre, points_url, points_url_m from stg_stages order by date_debut;
