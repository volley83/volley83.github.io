-- =====================================================================
--  Stages : « Pas de réponse (hors délai) » — distinct d'une absence excusée (demande du 04/12/2026)
--  Le Comité coche un enfant qui n'a pas répondu à la date limite : il ne vient pas (réponse = absent),
--  mais il est affiché « Pas de réponse » (admin des stages, espace club du Comité) et non « Absent(e) ».
--  À lancer dans Supabase › SQL Editor (coller tout › Run). Relançable sans risque.
-- =====================================================================
alter table stg_convocations add column if not exists non_reponse boolean not null default false;

-- Toute autre réponse que « absent » (présent, sans réponse, réponse de la famille) efface la mention
create or replace function stg_non_reponse_raz() returns trigger language plpgsql as $$
begin
  if new.reponse <> 'absent' then new.non_reponse := false; end if;
  return new;
end $$;
drop trigger if exists stg_non_reponse_raz on stg_convocations;
create trigger stg_non_reponse_raz before update of reponse on stg_convocations for each row execute function stg_non_reponse_raz();

-- Comité : cocher / décocher « Pas de réponse » (cocher passe la réponse à « absent »)
create or replace function stg_admin_non_reponse(pwd text, cid bigint, p_val boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if p_val then update stg_convocations set reponse = 'absent', non_reponse = true where id = cid;
  else update stg_convocations set non_reponse = false where id = cid; end if;
end $$;

-- Comité : convocations marquées « Pas de réponse »
create or replace function stg_admin_non_reponses(pwd text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_agg(id) from stg_convocations where non_reponse), '[]');
end $$;
-- Comité : convocations envoyées après la date limite (remplaçants) {id: date limite personnelle = convocation + 7 jours}
drop function if exists stg_admin_convoques_tard(text);
create or replace function stg_admin_convoques_tard(pwd text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_object_agg(v.id::text, v.created_at::date + 7) from stg_convocations v join stg_stages s on s.id = v.stage_id
                    where s.date_limite is not null and v.created_at::date > s.date_limite), '{}');
end $$;
grant execute on function stg_admin_non_reponse(text, bigint, boolean), stg_admin_non_reponses(text), stg_admin_convoques_tard(text) to anon, authenticated;

-- Espace club du Comité : la mention est transmise aux clubs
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
