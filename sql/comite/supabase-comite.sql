-- Espace Comité (https://volley83.github.io/comite/) : résumé « À traiter » du tableau de bord.
-- À lancer une fois dans Supabase › SQL Editor (même projet que le TIP). Relançable sans risque.
-- Chaque partie est protégée : si une table n'existe pas (encore), son compteur est simplement absent.

-- Mails de rappel envoyés aux clubs (ajout du 30/11/2026) : une ligne par tournoi OPEN / 4x4 (cle « chp:<id> »)
-- ou par plateau Pitchoun' (cle « pit:<id> »), notée quand le mail est ouvert dans Gmail depuis l'admin.
-- « form:<id> » : formule sportive envoyée aux inscrits du tournoi (ajout du 11/12/2026).
create table if not exists comite_rappels (
  cle text primary key,
  envoye_le timestamptz not null default now(),
  nb int not null default 1
);
alter table comite_rappels enable row level security;

create or replace function comite_rappel_envoye(pwd text, p_cles text[]) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from private_config where key = 'admin_password' and value = pwd) then
    raise exception 'Accès refusé';
  end if;
  insert into comite_rappels (cle) select distinct c from unnest(p_cles) c
   where c ~ '^(chp|pit|form):[0-9]+$' or (c like 'impl:%' and length(c) <= 100)   -- impl: rappels « implantation manquante » (Championnats › Implantations)
  on conflict (cle) do update set envoye_le = now(), nb = comite_rappels.nb + 1;
  return comite_rappels_lire(pwd, p_cles);
end $$;

create or replace function comite_rappels_lire(pwd text, p_cles text[]) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from private_config where key = 'admin_password' and value = pwd) then
    raise exception 'Accès refusé';
  end if;
  return coalesce((select jsonb_object_agg(cle, jsonb_build_object('le', envoye_le, 'nb', nb)) from comite_rappels where cle = any(p_cles)), '{}'::jsonb);
end $$;

revoke all on function comite_rappel_envoye(text, text[]) from public;
revoke all on function comite_rappels_lire(text, text[]) from public;
grant execute on function comite_rappel_envoye(text, text[]) to anon, authenticated;
grant execute on function comite_rappels_lire(text, text[]) to anon, authenticated;

create or replace function comite_resume(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb := '{}'::jsonb; x jsonb;
begin
  if not exists (select 1 from private_config where key = 'admin_password' and value = pwd) then
    raise exception 'Accès refusé';
  end if;

  -- Infractions signalées par les vérificateurs (page /ris/), à vérifier
  begin
    r := r || jsonb_build_object('signalements', (select count(*) from fac_signalements where statut = 'nouveau'));
  exception when others then null; end;

  -- Factures envoyées et pas encore réglées
  begin
    r := r || jsonb_build_object('factures_impayees', (select count(*) from fac_factures where statut = 'envoyee' and regle_date is null));
  exception when others then null; end;

  -- Fiches clubs envoyées par les clubs, à valider
  begin
    r := r || jsonb_build_object('fiches_clubs', (select count(*) from clb_clubs where proposition is not null and actif));
  exception when others then null; end;

  begin perform mod_echeances(); exception when others then null; end;   -- accords tacites (7 jours sans réponse)
  -- Demandes de modification des tournois jeunes : à décider (tous les clubs ont répondu, ou un refus) + acceptées à saisir sur le site FF Volley
  begin
    r := r || jsonb_build_object('modifications', (select count(*) from mod_demandes d
      where (d.statut = 'acceptee' and not d.ffvb_fait)
         or (d.statut = 'attente' and (exists (select 1 from mod_reponses x where x.demande_id = d.id and x.reponse = 'refuse')
              or not exists (select 1 from unnest(d.clubs) c where not exists (select 1 from mod_reponses x where x.demande_id = d.id and x.club = c))))));
  exception when others then null; end;

  -- Implantations : tournois avec une proposition d'accueil en attente (aucune retenue) + matchs saisis par les clubs à valider
  begin
    r := r || jsonb_build_object('implantations',
      (select count(*) from (select 1 from impl_propositions x group by coalesce(x.campagne_id, 0), x.cle
         having bool_or(x.statut = 'proposee') and not bool_or(x.statut = 'retenue')) t)
      + (select count(*) from impl_saisies where reporte_le is null)
      -- 17/12/2026 : tournois jeunes retenus, pas encore saisis sur le site fédéral
      + (select count(*) from impl_propositions where statut = 'retenue' and campagne_id is not null and saisie_le is null));
  exception when others then null; end;

  -- Votes des clubs terminés (17/12/2026) : vote encore ouvert dont toutes les voix sont exprimées, ou dont la date limite
  -- est passée. Disparaît quand le Comité clique sur « Clore maintenant ».
  begin
    r := r || jsonb_build_object('votes', (select count(*) from vote_scrutins s where s.statut = 'ouvert'
      and ((s.date_limite is not null and s.date_limite <= now())
        or (exists (select 1 from vote_voix v where v.scrutin_id = s.id)
            and not exists (select 1 from vote_voix v where v.scrutin_id = s.id and v.choix is null and v.avis is null)))));
  exception when others then null; end;

  -- Stagiaires dont le club n'est pas reconnu (suivi des licenciés en stage de l'espace club du Comité)
  begin
    r := r || jsonb_build_object('clubs_stagiaires', (select count(*) from (
      select ecl_norm(e.club) k, min(e.club) t from stg_enfants e join stg_convocations v on v.enfant_id = e.id join stg_stages s on s.id = v.stage_id
       where coalesce(s.date_fin, s.date_debut) >= ecl_debut_saison() and coalesce(trim(e.club), '') <> ''
       group by ecl_norm(e.club)) g
      where stg_club_de(g.t) is null and not exists (select 1 from stg_club_alias a where a.cle = g.k)));
  exception when others then null; end;

  -- Classements OPEN / 4x4 saisis par le club recevant, à valider
  begin
    r := r || jsonb_build_object('classements', (select count(*) from chp_tournois where statut = 'saisi'));
  exception when others then null; end;

  -- Formules sportives à envoyer : tournois OPEN / 4x4 des 6 prochains jours, inscriptions closes, avec des équipes, formule pas encore envoyée
  begin
    r := r || jsonb_build_object('formules', (select count(*) from chp_tournois t
      where t.statut <> 'annule' and t.date between current_date and current_date + 6 and coalesce(t.date_limite, t.date) <= current_date
        and exists (select 1 from chp_inscriptions i where i.tournoi_id = t.id)
        and not exists (select 1 from comite_rappels k where k.cle = 'form:' || t.id)));
  exception when others then null; end;

  -- Prochains tournois OPEN / 4x4 (30 jours) avec le nombre d'équipes inscrites
  begin
    select coalesce(jsonb_agg(jsonb_build_object('date', t.date, 'competition', coalesce(c.nom, t.competition), 'lieu', t.lieu,
             'equipes', (select coalesce(sum(i.nb_equipes), 0) from chp_inscriptions i where i.tournoi_id = t.id),
             'rappel', (select envoye_le from comite_rappels k where k.cle = 'chp:' || t.id),
             'formule', (select envoye_le from comite_rappels k where k.cle = 'form:' || t.id),
             'limite', t.date_limite) order by t.date), '[]')
      into x
      from chp_tournois t left join chp_competitions c on c.code = t.competition
     where t.statut <> 'annule' and t.date between current_date and current_date + 30;
    r := r || jsonb_build_object('tournois', x);
  exception when others then null; end;

  -- Prochains stages (60 jours) : convoqués sans réponse, non payés ; pour les stages à inscription en ligne (beach, été) : inscrits et liste d'attente
  begin
    select coalesce(jsonb_agg(jsonb_build_object('titre', s.titre, 'date', s.date_debut, 'date_limite', s.date_limite,
             'convoques', (select count(*) from stg_convocations v where v.stage_id = s.id and v.statut = 'convoque'),
             'sans_reponse', (select count(*) from stg_convocations v where v.stage_id = s.id and v.statut = 'convoque' and v.reponse = 'attente'),
             'presents', (select count(*) from stg_convocations v where v.stage_id = s.id and v.statut = 'convoque' and v.reponse = 'present'),
             'non_payes', (select count(*) from stg_convocations v where v.stage_id = s.id and v.statut = 'convoque' and v.reponse = 'present' and not coalesce(v.paye, false)),
             'inscription', coalesce(s.inscription, false),
             'en_attente', (select count(*) from stg_convocations v where v.stage_id = s.id and v.statut = 'attente')
           ) order by s.date_debut), '[]')
      into x
      from stg_stages s
     where s.actif and coalesce(s.date_fin, s.date_debut) >= current_date and s.date_debut <= current_date + 60;
    r := r || jsonb_build_object('stages', x);
  exception when others then null; end;

  -- Pitchoun' Volley : plateaux saisis à valider, prochain plateau
  begin
    r := r || jsonb_build_object('plateaux', (select count(*) from pitchoun_plateaux where statut = 'saisi'));
    select to_jsonb(p) into x from (
      select pl.id, pl.date, pl.heure, pl.lieu, pl.ville, (select envoye_le from comite_rappels k where k.cle = 'pit:' || pl.id) as rappel
        from pitchoun_plateaux pl where pl.date >= current_date order by pl.date limit 1) p;
    r := r || jsonb_build_object('prochain_plateau', x);
  exception when others then null; end;

  return r;
end $$;

revoke all on function comite_resume(text) from public;
grant execute on function comite_resume(text) to anon, authenticated;

-- Contrôle : doit renvoyer « Accès refusé » (mot de passe volontairement faux)
-- select comite_resume('test');
