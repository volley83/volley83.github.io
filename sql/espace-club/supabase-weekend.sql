-- Espace club : nombre d'équipes / d'enfants inscrits par le club aux tournois du week-end. À lancer dans Supabase › SQL Editor (coller › Run). Relançable.
-- Bandeau « Tournois de ce week-end » : équipes / enfants inscrits par le club (demande du 04/12/2026)
-- {tournois: {id_tournoi: nb d'équipes du club}, plateaux: {id_plateau: nb d'enfants du club}}
create or replace function ecl_weekend(p_jeton text, p_du date, p_au date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c text := ecl_club_tout(p_jeton); f fac_clubs; t jsonb; p jsonb := '{}';
begin
  select * into f from fac_clubs where code = c;
  select coalesce(jsonb_object_agg(x.tournoi_id::text, x.n), '{}') into t from (
    select i.tournoi_id, sum(i.nb_equipes)::int n from chp_inscriptions i join chp_tournois tt on tt.id = i.tournoi_id
     where tt.date between p_du and p_au and i.club = c group by i.tournoi_id) x;
  if to_regclass('public.pitchoun_inscriptions') is not null and to_regclass('public.pitchoun_plateaux') is not null and to_regclass('public.pitchoun_clubs') is not null then
    execute $q$
      select coalesce(jsonb_object_agg(x.plateau_id::text, x.n), '{}') from (
        select i.plateau_id, count(*)::int n from pitchoun_inscriptions i join pitchoun_plateaux pl on pl.id = i.plateau_id
         where pl.date between $1 and $2
           and (i.club = $3.code
                or ecl_pitchoun_du_club((select k.nom from pitchoun_clubs k where k.code = i.club), null, $3))
         group by i.plateau_id) x$q$
      into p using p_du, p_au, f;
  end if;
  return jsonb_build_object('tournois', t, 'plateaux', p);
end $$;
grant execute on function ecl_weekend(text, date, date) to anon, authenticated;
