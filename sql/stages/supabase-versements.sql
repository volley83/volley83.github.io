-- =====================================================================
--  Stages : paiements en plusieurs fois (versements) — demande du 08/12/2026
--  Le Comité note chaque versement reçu (date, mode, montant). Tant que le total n'atteint pas
--  le montant dû : « paiement partiel » (admin et espace parents, avec le reste à régler).
--  Quand le total est atteint, la case « Payé » est cochée automatiquement (montant = total).
--  À lancer dans Supabase › SQL Editor (coller tout › Run). Relançable sans risque.
-- =====================================================================
alter table stg_convocations add column if not exists versements jsonb not null default '[]';

-- Comité : ajouter (p_v = {date, mode, montant}) ou supprimer (p_suppr = n° dans la liste, à partir de 0) un versement
create or replace function stg_admin_versement(pwd text, cid bigint, p_v jsonb, p_suppr int default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare l jsonb;
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select versements into l from stg_convocations where id = cid;
  if p_suppr is not null then
    l := coalesce((select jsonb_agg(e order by i) from jsonb_array_elements(l) with ordinality t(e, i) where i - 1 <> p_suppr), '[]');
  elsif p_v is not null then
    if coalesce((p_v->>'montant')::numeric, 0) <= 0 then raise exception 'Montant du versement manquant'; end if;
    l := l || jsonb_build_array(jsonb_build_object('date', coalesce(nullif(p_v->>'date', ''), current_date::text),
           'mode', coalesce(p_v->>'mode', ''), 'montant', (p_v->>'montant')::numeric, 'le', now()));
  end if;
  update stg_convocations set versements = l where id = cid;
  return l;
end $$;

-- Comité : versements de toutes les convocations {id: [...]}
create or replace function stg_admin_versements(pwd text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_object_agg(id::text, versements) from stg_convocations where jsonb_array_length(versements) > 0), '{}');
end $$;

-- Espace parents : versements reçus pour l'enfant {id du stage: [...]}
create or replace function stg_parent_versements(p_nom text, p_annee int, p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare eid bigint := stg_find_child(p_nom, p_annee, p_code);
begin
  if eid is null then return '{}'; end if;
  return coalesce((select jsonb_object_agg(stage_id::text, versements) from stg_convocations
                    where enfant_id = eid and jsonb_array_length(versements) > 0), '{}');
end $$;

grant execute on function stg_admin_versement(text, bigint, jsonb, int), stg_admin_versements(text),
  stg_parent_versements(text, int, text) to anon, authenticated;
