-- =====================================================================
--  Contrôle automatique de la saisie des résultats (01/12/2026)
--  Le contrôle lit les résultats FF Volley récupérés par le robot (championnats/data/ffvb.json)
--  à chaque ouverture de l'Espace Comité et de la Facturation, et crée un signalement
--  « à vérifier » dans le RIS quand un résultat manque après le délai :
--   - championnats jeunes (tournois) : lundi 18 h qui suit le tournoi ;
--   - Compet'Lib : 48 h après la date et l'heure de la rencontre.
--  Mail au club recevant envoyé automatiquement à la création du signalement (demande du 10/12/2026)
--  quand le club recevant est sûr (sinon : bouton « Mail au club recevant » dans le RIS),
--  puis Clément valide (pénalité au RIS) ou rejeter (mis en conformité, rencontre
--  non jouée…). Si le résultat apparaît ensuite sur le site FF Volley, le signalement
--  l'indique (« résultat saisi depuis »).
--
--  À lancer dans Supabase › SQL Editor (coller tout › Run), après les scripts facturation,
--  espace club et demandes de modification (file des mails). Relançable sans risque.
-- =====================================================================

alter table fac_signalements add column if not exists cle text;              -- « res:<code> » : signalement du contrôle automatique (jamais recréé)
alter table fac_signalements add column if not exists infos jsonb;           -- rencontre / tournoi : libellé, date, heure, lieu, équipes, matchs sans résultat
alter table fac_signalements add column if not exists mail_club_le timestamptz;
alter table fac_signalements add column if not exists mail_club_a text;
alter table fac_signalements add column if not exists resultat_le timestamptz; -- le résultat est apparu sur le site FF Volley après le signalement
-- Gymnases (Championnats › Admin › Gymnases) : club du gymnase, pour retrouver le club recevant d'un tournoi
alter table chp_gymnases add column if not exists club text not null default '';
alter table chp_gymnases add column if not exists masque boolean not null default false;   -- doublon ou erreur supprimé de la liste
create or replace function chp_gymnases_public() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(cle, jsonb_build_object('nom', nom, 'ville', ville, 'adresse', adresse, 'club', club, 'masque', masque)), '{}'::jsonb) from chp_gymnases;
$$;
create or replace function chp_admin_gymnase(pwd text, k text, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not chp_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if p is null then delete from chp_gymnases where cle = k; return; end if;
  insert into chp_gymnases (cle, nom, ville, adresse, club, masque) values (k, coalesce(p->>'nom', ''), coalesce(p->>'ville', ''), coalesce(p->>'adresse', ''), coalesce(p->>'club', ''), coalesce((p->>'masque')::boolean, false))
  on conflict (cle) do update set nom = excluded.nom, ville = excluded.ville, adresse = excluded.adresse,
    club = case when p ? 'club' then excluded.club else chp_gymnases.club end,
    masque = case when p ? 'masque' then excluded.masque else chp_gymnases.masque end, updated_at = now();
end $$;

-- Robot du matin (GitHub, .github/workflows/controle-resultats.yml) : clé secrète « robot_cle »,
-- à copier dans GitHub › Settings › Secrets and variables › Actions › secret ROBOT_CLE (affichée à la fin du script)
insert into private_config (key, value) values ('robot_cle', encode(extensions.gen_random_bytes(18), 'hex')) on conflict (key) do nothing;

create unique index if not exists fac_signalements_cle on fac_signalements(cle) where cle is not null;

-- Club d'une équipe FF Volley (« SUD SAINTE-BAUME VOLLEY CLUB 2 » → 2SBVC) : début du nom le plus long parmi
-- les noms des clubs (Facturation, Championnats), leurs autres noms et leur sigle
create or replace function fac_club_equipe(t text) returns text
language sql stable security definer set search_path = public as $$
  select code from (
    select f.code, ecl_norm(x) k from fac_clubs f,
      unnest(array[f.nom, f.code] || string_to_array(coalesce(f.alias, ''), ',') || coalesce((select array_agg(c.nom) from chp_clubs c where c.code = f.code), '{}')) x
     where length(ecl_norm(x)) >= 3) n
   where ecl_norm(t) like n.k || '%'
   order by length(n.k) desc limit 1;
$$;

-- Appelé par la page (Espace Comité, Facturation) avec la liste des contrôles :
-- p = {manquants: [{cle, saison, date_match, match, club, equipe, nature, commentaire, infos}], regles: [cle…]}
-- club : club recevant déduit du gymnase (tournois jeunes) ; à défaut, club de l'équipe « equipe »
create or replace function fac_controle_resultats(pwd text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare x jsonb; a fac_articles; n int := 0; r int := 0; m int := 0; sid bigint; cl text; adr text;
begin
  if not (fac_is_admin(pwd) or exists (select 1 from private_config where key = 'robot_cle' and value = pwd)) then raise exception 'Accès refusé'; end if;
  select * into a from fac_articles where designation ~* 'RÉSULTAT NON SAISI' and coalesce(actif, true) order by id desc limit 1;
  for x in select * from jsonb_array_elements(coalesce(p->'manquants', '[]')) loop
    if not exists (select 1 from fac_signalements where cle = x->>'cle') then
      insert into fac_signalements (saison, auteur, date_match, match, club, article_id, nature, commentaire, cle, infos)
      values (x->>'saison', 'Contrôle automatique des résultats', (x->>'date_match')::date, left(x->>'match', 80),
              coalesce(fac_club_equipe(x->>'club'), fac_club_equipe(x->>'equipe')), a.id, coalesce(x->>'nature', 'Résultat non saisi'), x->>'commentaire', x->>'cle', x->'infos')
      returning id, club into sid, cl;
      n := n + 1;
      -- mail automatique au club recevant (club sûr, adresse connue, file des mails installée)
      if coalesce((x->>'auto_mail')::boolean, false) and cl is not null and x->'mail' ? 'texte'
         and to_regprocedure('mail_ajouter(text,text,text,text)') is not null then
        select string_agg(distinct lower(trim(e)), ',') into adr from fac_clubs f, unnest(string_to_array(coalesce(f.email, ''), ',')) e
         where f.code = cl and trim(e) like '%@%';
        if adr is not null then
          perform mail_ajouter(adr, null, x->'mail'->>'sujet', x->'mail'->>'texte');
          update fac_signalements set mail_club_le = now(), mail_club_a = adr where id = sid;
          m := m + 1;
        end if;
      end if;
    end if;
  end loop;
  -- résultat apparu depuis : on le note (le signalement reste à vérifier : hors délai ou mise en conformité)
  update fac_signalements set resultat_le = now()
   where cle in (select jsonb_array_elements_text(coalesce(p->'regles', '[]'))) and resultat_le is null;
  get diagnostics r = row_count;
  return jsonb_build_object('nouveaux', n, 'regles', r, 'mails', m);
end $$;

-- Mail au club recevant (file des mails automatiques, envoyé par le Gmail du Comité)
create or replace function fac_admin_sig_mail(pwd text, p_id bigint, p_sujet text, p_texte text) returns text
language plpgsql security definer set search_path = public as $$
declare g fac_signalements; a text;
begin
  if not fac_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select * into g from fac_signalements where id = p_id;
  if g.id is null then raise exception 'Signalement inconnu'; end if;
  select string_agg(distinct lower(trim(e)), ',') into a from fac_clubs f, unnest(string_to_array(coalesce(f.email, ''), ',')) e
   where f.code = g.club and trim(e) like '%@%';
  if a is null then raise exception 'Pas d''adresse mail pour le club % (Facturation › Clubs)', coalesce(g.club, '?'); end if;
  if to_regprocedure('mail_ajouter(text,text,text,text)') is null then raise exception 'La file des mails automatiques n''est pas installée'; end if;
  perform mail_ajouter(a, null, p_sujet, p_texte);
  update fac_signalements set mail_club_le = now(), mail_club_a = a where id = p_id;
  return a;
end $$;

revoke execute on function fac_club_equipe(text) from public, anon, authenticated;
grant execute on function fac_controle_resultats(text, jsonb), fac_admin_sig_mail(text, bigint, text, text) to anon;

-- Clé du robot du matin : à copier dans le secret GitHub ROBOT_CLE
select value as cle_robot_pour_github from private_config where key = 'robot_cle';
