-- =====================================================================
--  Inscriptions OPEN / M15 · M18 4x4 : prévenir quand le club a déjà des équipes inscrites
--  au même tournoi (inscriptions faites par deux personnes différentes du même club).
--  À lancer dans Supabase › SQL Editor (coller tout › Run). Relançable sans risque.
-- =====================================================================
-- Équipes déjà inscrites pour ce club à ce tournoi : nombre, détail, date et prénom de la personne qui a inscrit
create or replace function chp_deja_inscrit(p_tournoi bigint, p_club text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'nb', coalesce(sum(i.nb_equipes), 0),
    'lignes', coalesce(jsonb_agg(jsonb_build_object('nb', i.nb_equipes, 'niveau', i.niveau, 'sexe', i.sexe,
                'par', split_part(trim(coalesce(i.contact_nom, '')), ' ', 1), 'le', i.created_at) order by i.created_at)
              filter (where i.id is not null), '[]'))
  from chp_inscriptions i
  where i.tournoi_id = p_tournoi and lower(trim(i.club)) = lower(trim(coalesce(p_club, '')));
$$;
grant execute on function chp_deja_inscrit(bigint, text) to anon, authenticated;
