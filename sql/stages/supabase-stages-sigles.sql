-- Sigle du club (base des clubs, fac_clubs.code) pour les clubs saisis par les familles : listes de présents homogènes (01/01/2027).
-- Utilise stg_club_de (sql/espace-club/supabase-suivi-stages.sql). À lancer dans Supabase › SQL Editor. Relançable.
create or replace function stg_admin_sigles(pwd text, p_clubs text[]) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return (select coalesce(jsonb_object_agg(t, stg_club_de(t)) filter (where stg_club_de(t) is not null), '{}')
            from (select distinct t from unnest(p_clubs) t where coalesce(trim(t), '') <> '') x);
end $$;
grant execute on function stg_admin_sigles(text, text[]) to anon, authenticated;
