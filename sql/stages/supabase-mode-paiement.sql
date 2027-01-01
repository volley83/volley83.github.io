-- =====================================================================
--  Stages : mode de paiement prévu par les parents (demande du 08/12/2026)
--  Les parents indiquent dans l'espace parents comment ils vont payer (virement, HelloAsso,
--  carte / espèces / chèque / chèques vacances sur place). Le Comité le voit en couleur dans le suivi,
--  peut relancer un virement non reçu, et valide ensuite le paiement comme avant.
--  À lancer dans Supabase › SQL Editor (coller tout › Run). Relançable sans risque.
-- =====================================================================
alter table stg_convocations add column if not exists mode_prevu text;
alter table stg_convocations add column if not exists mode_prevu_le timestamptz;
alter table stg_convocations add column if not exists relances_paiement jsonb not null default '[]';

-- Espace parents : enregistrer le mode prévu (tant que le paiement n'est pas enregistré)
create or replace function stg_parent_mode(p_nom text, p_annee int, p_code text, p_stage bigint, p_mode text)
returns boolean language plpgsql security definer set search_path = public as $$
declare eid bigint := stg_find_child(p_nom, p_annee, p_code);
begin
  -- plusieurs modes possibles, séparés par des virgules (01/01/2027) : « helloasso,virement »
  if eid is null or length(coalesce(p_mode, '')) > 80 or exists (select 1 from unnest(string_to_array(coalesce(p_mode, ''), ',')) m
     where m <> '' and m not in ('virement', 'helloasso', 'cb', 'especes', 'cheque', 'ancv')) then return false; end if;
  update stg_convocations set mode_prevu = nullif(p_mode, ''), mode_prevu_le = now()
   where enfant_id = eid and stage_id = p_stage and not coalesce(paye, false);
  return found;
end $$;

-- Espace parents : modes prévus de l'enfant {id du stage: mode}
create or replace function stg_parent_modes(p_nom text, p_annee int, p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare eid bigint := stg_find_child(p_nom, p_annee, p_code);
begin
  if eid is null then return '{}'; end if;
  return coalesce((select jsonb_object_agg(stage_id::text, mode_prevu) from stg_convocations where enfant_id = eid and mode_prevu is not null), '{}');
end $$;

-- Comité : modes prévus et relances de paiement {id de convocation: {mode, le, relances}}
create or replace function stg_admin_modes_prevus(pwd text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_object_agg(id::text, jsonb_build_object('mode', mode_prevu, 'le', mode_prevu_le, 'relances', relances_paiement))
                     from stg_convocations where mode_prevu is not null or jsonb_array_length(relances_paiement) > 0), '{}');
end $$;

-- Comité : noter une relance de paiement (date du jour)
create or replace function stg_admin_relance_paiement(pwd text, cids bigint[]) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update stg_convocations set relances_paiement = relances_paiement || to_jsonb(now()) where id = any(cids);
  return coalesce((select jsonb_object_agg(id::text, relances_paiement) from stg_convocations where id = any(cids)), '{}');
end $$;

grant execute on function stg_parent_mode(text, int, text, bigint, text), stg_parent_modes(text, int, text),
  stg_admin_modes_prevus(text), stg_admin_relance_paiement(text, bigint[]) to anon, authenticated;
