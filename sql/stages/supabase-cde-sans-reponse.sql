-- =====================================================================
--  Fiches bilan CDE : les enfants « Sans réponse (délai dépassé) » n'apparaissent plus (29/12/2026)
--  À lancer dans Supabase › SQL Editor (coller tout › Run). Relançable sans risque.
--  Ne touche ni aux réponses, ni à la facturation des clubs.
-- =====================================================================
do $$ begin
  if to_regclass('public.cde_fiches') is null then
    raise exception 'Les fiches bilan ne sont pas installées : lance plutôt sql/stages/supabase-cde-fiches.sql, qui contient déjà cette correction.';
  end if;
end $$;

-- Enfants du stage : convoqués (hors liste d'attente), sauf absents et sans réponse hors délai ; une fiche commencée reste toujours visible
create or replace function cde_enfants(p_stage bigint) returns setof stg_enfants
language sql stable security definer set search_path = public as $$
  select e.* from stg_enfants e
   where exists (select 1 from stg_convocations v join stg_stages s on s.id = v.stage_id
                 where v.stage_id = p_stage and v.enfant_id = e.id
                   and v.statut = 'convoque' and v.reponse <> 'absent' and not coalesce(v.non_reponse, false)
                   -- sans réponse à la date limite (convocation + 7 jours pour un remplaçant) : ne vient pas
                   and not (v.reponse = 'attente' and not coalesce(s.inscription, false) and s.date_limite is not null
                            and (case when v.created_at::date > s.date_limite then v.created_at::date + 7 else s.date_limite end) < current_date))
      or exists (select 1 from cde_fiches f where f.stage_id = p_stage and f.enfant_id = e.id);
$$;

select 'OK : fiches bilan mises à jour' as resultat;
