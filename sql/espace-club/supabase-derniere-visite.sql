-- =====================================================================
-- Espace club : « dernière connexion » = dernière visite du club (16/12/2026)
-- Une connexion dure 90 jours : un club qui reste connecté ne retape pas son mot de passe, et la date de
-- l'Accès des clubs restait celle de sa première connexion (ex. Fréjus : 30/11 alors qu'il a voté le 16/12).
-- La page de l'espace club appelle ecl_vu à chaque ouverture ; la date est mise à jour au plus une fois par heure.
-- Ne compte pas : l'aperçu du Comité, l'accès organisateur, les accès entraîneurs.
-- À lancer après sql/espace-club/supabase-espace-club.sql et supabase-apercu.sql. Relançable sans risque.
-- =====================================================================
create or replace function ecl_vu(p_jeton text) returns void
language plpgsql security definer set search_path = public as $$
declare c text;
begin
  select club into c from ecl_sessions
   where jeton = p_jeton and expire_le > now() and not orga and not apercu and entraineur is null;
  if c is null then return; end if;
  update ecl_comptes set derniere_connexion = now()
   where club = c and (derniere_connexion is null or derniere_connexion < now() - interval '1 hour');
end $$;

revoke execute on function ecl_vu(text) from public;
grant execute on function ecl_vu(text) to anon, authenticated;
