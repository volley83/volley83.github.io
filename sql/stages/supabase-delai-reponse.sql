-- =====================================================================
--  Stages du Centre Départemental : date limite de réponse des familles (demande du 08/12/2026)
--  - Après la date limite du stage, les familles ne peuvent plus répondre ni modifier leur réponse
--    (message : contacter le Comité). Les stages « inscription » (beach, été) ne sont pas concernés.
--  - Un enfant convoqué APRÈS la date limite (remplaçant) a sa propre date limite : 7 jours après sa convocation.
--  À lancer dans Supabase › SQL Editor (coller tout › Run). Relançable sans risque.
-- =====================================================================

-- Date limite de réponse d'une convocation
create or replace function stg_limite_reponse(p_cree timestamptz, p_limite date) returns date
language sql immutable as $$
  select case when p_limite is null then null
              when p_cree::date > p_limite then p_cree::date + 7
              else p_limite end;
$$;

-- Espace parents : dates limites des convocations de l'enfant {id du stage: date}
create or replace function stg_parent_limites(p_nom text, p_annee int, p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare eid bigint := stg_find_child(p_nom, p_annee, p_code);
begin
  if eid is null then return '{}'; end if;
  return coalesce((select jsonb_object_agg(v.stage_id::text, stg_limite_reponse(v.created_at, s.date_limite))
                     from stg_convocations v join stg_stages s on s.id = v.stage_id
                    where v.enfant_id = eid and s.date_limite is not null), '{}');
end $$;

-- Réponse des familles : refusée après la date limite (stages sur convocation)
create or replace function stg_parent_repondre(p_nom text, p_annee int, p_code text,
  p_stage bigint, p_reponse text, p_tel text, p_commentaire text)
returns boolean language plpgsql security definer set search_path = public as $$
declare eid bigint := stg_find_child(p_nom, p_annee, p_code); lim date; insc boolean;
begin
  if eid is null or p_reponse not in ('present','absent') then return false; end if;
  select stg_limite_reponse(v.created_at, s.date_limite), coalesce(s.inscription, false) into lim, insc
    from stg_convocations v join stg_stages s on s.id = v.stage_id
   where v.enfant_id = eid and v.stage_id = p_stage and v.statut = 'convoque';
  if not insc and lim is not null and lim < current_date then
    raise exception 'DELAI_DEPASSE';
  end if;
  update stg_convocations
     set reponse = p_reponse, reponse_le = now(),
         tel_parent = left(nullif(trim(p_tel), ''), 30),
         commentaire = left(nullif(trim(p_commentaire), ''), 500)
   where enfant_id = eid and stage_id = p_stage and statut = 'convoque';
  return found;
end $$;

-- Comité : convocations envoyées après la date limite du stage {id de la convocation: date limite personnelle}
drop function if exists stg_admin_convoques_tard(text);
create or replace function stg_admin_convoques_tard(pwd text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_object_agg(v.id::text, stg_limite_reponse(v.created_at, s.date_limite))
                     from stg_convocations v join stg_stages s on s.id = v.stage_id
                    where s.date_limite is not null and v.created_at::date > s.date_limite), '{}');
end $$;

grant execute on function stg_limite_reponse(timestamptz, date), stg_parent_limites(text, int, text),
  stg_parent_repondre(text, int, text, bigint, text, text, text), stg_admin_convoques_tard(text) to anon, authenticated;
