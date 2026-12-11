-- =====================================================================
--  Rappel automatique des inscriptions, chaque lundi matin (demande du 11/12/2026)
--
--  Le robot GitHub (.github/workflows/rappel-week-end.yml, scripts/rappel-week-end.mjs) lit les
--  tournois OPEN / M15 · M18 4x4 du week-end qui vient et, si le rappel n'a pas déjà été envoyé
--  à la main (Championnats › Rappel week-end), met le mail dans la file des mails automatiques
--  (envoyé par le script Google du Comité, en Cci à tous les clubs + contacts des inscriptions
--  de la saison), puis le note comme envoyé (comite_rappels, cle « chp:<id> »).
--
--  Clé : la même que le robot du contrôle des résultats (private_config « robot_cle », secret
--  GitHub ROBOT_CLE). À lancer dans Supabase › SQL Editor APRÈS supabase-controle-resultats.sql
--  et supabase-comite.sql. Relançable sans risque.
-- =====================================================================

create or replace function chp_robot_ok(p_cle text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from private_config where key = 'robot_cle' and value = p_cle) $$;

-- Données du rappel : tournois du samedi / dimanche donnés, adresses, rappels déjà envoyés
create or replace function chp_robot_rappel_get(p_cle text, p_samedi date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare deb date;
begin
  if not chp_robot_ok(p_cle) then raise exception 'Accès refusé'; end if;
  deb := make_date(extract(year from p_samedi)::int - case when extract(month from p_samedi) < 8 then 1 else 0 end, 8, 1);   -- début de saison
  return jsonb_build_object(
    'competitions', (select coalesce(jsonb_agg(jsonb_build_object('code', c.code, 'nom', c.nom, 'famille', c.famille) order by c.ordre), '[]') from chp_competitions c),
    'tournois', (select coalesce(jsonb_agg(to_jsonb(t) order by t.date, t.heure), '[]') from chp_tournois t join chp_competitions c on c.code = t.competition
                  where t.date between p_samedi and p_samedi + 1 and t.statut <> 'annule' and c.famille in ('4x4', 'open')),
    'adresses', (select coalesce(jsonb_agg(distinct a), '[]') from (
                   select lower(trim(e)) a from fac_clubs f, unnest(string_to_array(coalesce(f.email, ''), ',')) e
                   union select lower(trim(i.contact_email)) from chp_inscriptions i join chp_tournois t on t.id = i.tournoi_id where t.date >= deb) x
                  where a ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    'envoyes', (select coalesce(jsonb_agg(k.cle), '[]') from comite_rappels k join chp_tournois t on k.cle = 'chp:' || t.id
                  where t.date between p_samedi and p_samedi + 1));
end $$;

-- Mise en file du mail (texte + HTML préparés par le robot) et note « rappel envoyé »
create or replace function chp_robot_rappel_envoyer(p_cle text, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not chp_robot_ok(p_cle) then raise exception 'Accès refusé'; end if;
  insert into mail_file (a, cci, sujet, texte, html)
  values ('volley83@gmail.com', nullif(p->>'cci', ''), p->>'sujet', p->>'texte', p->>'html');
  insert into comite_rappels (cle) select c from jsonb_array_elements_text(p->'cles') c where c ~ '^chp:[0-9]+$'
  on conflict (cle) do update set envoye_le = now(), nb = comite_rappels.nb + 1;
end $$;

revoke all on function chp_robot_ok(text) from public, anon, authenticated;
grant execute on function chp_robot_rappel_get(text, date), chp_robot_rappel_envoyer(text, jsonb) to anon;
