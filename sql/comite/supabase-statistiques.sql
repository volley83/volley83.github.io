-- =====================================================================
-- Statistiques de fréquentation du site (16/12/2026)
-- Compteur sans cookie : chaque page vue ajoute +1 dans un total du jour (page, appareil, provenance).
-- Aucune adresse IP, aucun identifiant, aucune donnée personnelle n'est enregistrée.
-- « visites » = premières pages d'un onglet (sessionStorage) ; « visiteurs » = premier passage du mois
-- sur un navigateur (marqueur « AAAA-MM » en localStorage, sans identifiant) : c'est une estimation.
-- Les visites du Comité connecté ne comptent pas (vérifié côté page, comite/session.js).
-- Relançable sans risque.
-- =====================================================================
create table if not exists stats_jour (
  jour      date not null,
  page      text not null,
  appareil  text not null,
  source    text not null,
  vues      integer not null default 0,
  visites   integer not null default 0,
  visiteurs integer not null default 0,
  primary key (jour, page, appareil, source)
);
alter table stats_jour enable row level security;

-- Enregistrement d'une page vue (appelé par toutes les pages publiques)
create or replace function stats_vue(p_page text, p_appareil text, p_source text, p_visite boolean, p_visiteur boolean)
returns void language plpgsql security definer set search_path = public as $$
declare j date := (now() at time zone 'Europe/Paris')::date;
begin
  if p_page is null or length(p_page) > 80 or p_page !~ '^/[a-z0-9/_.-]*$' then return; end if;
  if p_appareil is null or p_appareil not in ('telephone', 'tablette', 'ordinateur') then p_appareil := 'ordinateur'; end if;
  if p_source is null or p_source not in ('direct', 'interne', 'facebook', 'instagram', 'moteur', 'mail', 'ffvolley', 'autre') then p_source := 'autre'; end if;
  -- garde-fou contre le remplissage artificiel : 300 pages différentes par jour au maximum
  if not exists (select 1 from stats_jour where jour = j and page = p_page)
     and (select count(distinct page) from stats_jour where jour = j) >= 300 then return; end if;
  insert into stats_jour as s (jour, page, appareil, source, vues, visites, visiteurs)
  values (j, p_page, p_appareil, p_source, 1, case when p_visite then 1 else 0 end, case when p_visiteur then 1 else 0 end)
  on conflict (jour, page, appareil, source) do update
    set vues = s.vues + 1, visites = s.visites + excluded.visites, visiteurs = s.visiteurs + excluded.visiteurs;
end $$;

-- Lecture pour l'Espace Comité : totaux par mois / page / appareil / provenance, et totaux par jour
create or replace function stats_lire(pwd text, p_debut date, p_fin date) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from private_config where key = 'admin_password' and value = pwd) then
    raise exception 'Accès refusé';
  end if;
  return jsonb_build_object(
    'premier_jour', (select min(jour) from stats_jour),
    'mois', coalesce((select jsonb_agg(m) from (
        select to_char(jour, 'YYYY-MM') as mois, page, appareil, source,
               sum(vues)::int as vues, sum(visites)::int as visites, sum(visiteurs)::int as visiteurs
          from stats_jour where jour between p_debut and p_fin
         group by 1, 2, 3, 4) m), '[]'::jsonb),
    'jours', coalesce((select jsonb_agg(d order by d.jour) from (
        select jour, sum(vues)::int as vues, sum(visites)::int as visites, sum(visiteurs)::int as visiteurs
          from stats_jour where jour between p_debut and p_fin
         group by jour) d), '[]'::jsonb)
  );
end $$;

revoke all on function stats_vue(text, text, text, boolean, boolean) from public;
revoke all on function stats_lire(text, date, date) from public;
grant execute on function stats_vue(text, text, text, boolean, boolean) to anon, authenticated;
grant execute on function stats_lire(text, date, date) to anon, authenticated;
