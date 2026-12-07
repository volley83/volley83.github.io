-- =====================================================================
--  Espace club : aperçu Comité (« 👁 Voir son espace »)
--  Le Comité ouvre l'espace d'un club, en LECTURE SEULE, sans toucher à son
--  mot de passe ni à sa date de dernière connexion. Session d'aperçu : 2 heures.
--  Rien ne peut être envoyé au nom du club (demande, réponse, annulation,
--  mot de passe) : aucun mail automatique ne part vers les clubs.
--
--  À lancer dans Supabase › SQL Editor (coller tout › Run), APRÈS les scripts
--  supabase-espace-club.sql et supabase-modifications.sql. Relançable.
-- =====================================================================

alter table ecl_sessions add column if not exists apercu boolean not null default false;
alter table ecl_sessions add column if not exists orga boolean not null default false;
alter table ecl_sessions add column if not exists entraineur bigint;   -- accès entraîneur (supabase-acces.sql)

-- Une session d'aperçu existe aussi pour un club sans accès : la session se rattache au club, plus au compte
alter table ecl_sessions drop constraint if exists ecl_sessions_club_fkey;
alter table ecl_sessions add constraint ecl_sessions_club_fkey foreign key (club) references fac_clubs(code) on update cascade on delete cascade;

-- Club de la session, pour une action qui écrit : refusée en aperçu Comité
create or replace function ecl_club_ecrit(p_jeton text) returns text
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club(p_jeton);
begin
  if exists (select 1 from ecl_sessions where jeton = p_jeton and apercu) then
    raise exception 'Aperçu Comité : lecture seule, rien n''est envoyé au nom du club';
  end if;
  return c;
end $$;

-- Ouvre une session d'aperçu sur l'espace d'un club
create or replace function ecl_admin_voir(pwd text, p_club text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare j text := encode(gen_random_bytes(24), 'hex');
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if not exists (select 1 from fac_clubs where code = p_club) then raise exception 'Club inconnu'; end if;
  delete from ecl_sessions where expire_le < now();
  insert into ecl_sessions (jeton, club, expire_le, apercu) values (j, p_club, now() + interval '2 hours', true);
  return jsonb_build_object('jeton', j);
end $$;

-- Fonctions reprises de supabase-espace-club.sql et supabase-modifications.sql (refus en aperçu)
create or replace function ecl_admin_acces(pwd text, p_club text, p_action text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare m text;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if not exists (select 1 from fac_clubs where code = p_club) then raise exception 'Club inconnu'; end if;
  if p_action = 'nouveau' then
    if coalesce((select ecl_num(numero) from fac_clubs where code = p_club), '') = '' then
      raise exception 'Ce club n''a pas de n° de club dans la Facturation (onglet Clubs) : ajoutez-le d''abord';
    end if;
    m := ecl_code(4) || '-' || ecl_code(4);
    insert into ecl_comptes (club, mdp_hash, mdp_cree_le) values (p_club, crypt(m, gen_salt('bf')), now())
    on conflict (club) do update set mdp_hash = excluded.mdp_hash, mdp_cree_le = now(), mdp_change_le = null;
    delete from ecl_sessions where club = p_club and not apercu;
    return jsonb_build_object('mdp', m);
  elsif p_action = 'envoye' then
    update ecl_comptes set envoye_le = now() where club = p_club;
  elsif p_action = 'supprimer' then
    delete from ecl_comptes where club = p_club;
    delete from ecl_sessions where club = p_club and not apercu;
  else
    raise exception 'Action inconnue';
  end if;
  return '{}'::jsonb;
end $$;

create or replace function ecl_mdp(p_jeton text, p_ancien text, p_nouveau text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare c text := ecl_club_ecrit(p_jeton); h text;
begin
  select mdp_hash into h from ecl_comptes where club = c;
  if h is null or h <> crypt(coalesce(p_ancien, ''), h) then raise exception 'Mot de passe actuel incorrect'; end if;
  if length(coalesce(p_nouveau, '')) < 8 then raise exception 'Le nouveau mot de passe doit faire au moins 8 caractères'; end if;
  update ecl_comptes set mdp_hash = crypt(p_nouveau, gen_salt('bf')), mdp_change_le = now() where club = c;
  delete from ecl_sessions where club = c and jeton <> p_jeton and not orga and entraineur is null;   -- l'accès organisateur reste ouvert
end $$;

create or replace function mod_club_demander(p_jeton text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
begin
  return mod_creer(ecl_club_ecrit(p_jeton), p);
end $$;

create or replace function mod_club_repondre(p_jeton text, p_id bigint, p_reponse text, p_commentaire text) returns void
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton); d mod_demandes; avant text;
begin
  perform mod_echeances();
  select * into d from mod_demandes where id = p_id;
  if d.id is null or not (c = any(d.clubs)) then raise exception 'Demande inconnue'; end if;
  if d.statut <> 'attente' then raise exception 'Le Comité a déjà pris sa décision sur cette demande'; end if;
  if exists (select 1 from mod_reponses where demande_id = p_id and club = c and tacite) then
    raise exception 'Le délai de réponse est dépassé : votre club est considéré comme d''accord. Pour un problème, contactez le Comité.'; end if;
  if p_reponse not in ('accepte', 'refuse') then raise exception 'Réponse inconnue'; end if;
  if p_reponse = 'refuse' and coalesce(trim(p_commentaire), '') = '' then raise exception 'Indiquez la raison du refus'; end if;
  select reponse into avant from mod_reponses where demande_id = p_id and club = c;
  insert into mod_reponses (demande_id, club, reponse, commentaire) values (p_id, c, p_reponse, nullif(left(trim(p_commentaire), 1000), ''))
  on conflict (demande_id, club) do update set reponse = excluded.reponse, commentaire = excluded.commentaire, le = now();
  if p_reponse = 'refuse' and avant is distinct from 'refuse' then
    perform mail_ajouter('volley83@gmail.com', mod_mails(array[d.demandeur]), mod_sujet(d, 'Demande de modification refusée par un club'),
      'Le club ' || mod_nom(c) || E' a refusé la demande de modification suivante :\n\n' || mod_texte(d)
      || E'\n\nRaison du refus : ' || trim(p_commentaire)
      || E'\n\nLe Comité prendra sa décision et vous en informera par mail.');
  end if;
  if p_reponse = 'accepte' then perform mod_apres_reponse(p_id); end if;
end $$;

create or replace function mod_club_annuler(p_jeton text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton); d mod_demandes;
begin
  select * into d from mod_demandes where id = p_id;
  if d.id is null or d.demandeur <> c then raise exception 'Demande inconnue'; end if;
  if d.statut <> 'attente' then raise exception 'Le Comité a déjà pris sa décision sur cette demande'; end if;
  update mod_demandes set statut = 'annulee', decide_le = now(), motif = 'Annulée par le club demandeur' where id = p_id;
  perform mail_ajouter('volley83@gmail.com', mod_mails(d.clubs || d.demandeur), mod_sujet(d, 'Demande de modification annulée'),
    E'Bonjour à tous,\n\nLe club ' || mod_nom(c) || E' a annulé sa demande de modification. Le tournoi reste prévu comme au calendrier :\n\n' || mod_texte(d));
end $$;

revoke execute on function ecl_club_ecrit(text) from public, anon, authenticated;
grant execute on function ecl_admin_voir(text, text) to anon;
