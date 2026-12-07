-- =====================================================================
--  TIP — Installation des nouvelles fonctions du site
--  À exécuter UNE SEULE FOIS dans Supabase : SQL Editor > New query >
--  coller tout ce fichier > Run.
--
--  AVANT DE LANCER : remplace MOT-DE-PASSE-ADMIN (ligne ~25) par le mot
--  de passe que les organisateurs utiliseront dans le bouton « Admin ».
--  Ce mot de passe reste stocké dans la base, il n'apparaît plus dans le
--  code du site.
--
--  Le script peut être relancé sans risque (il ne supprime aucune donnée).
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. Mot de passe administrateur (invisible depuis le site public)
-- ---------------------------------------------------------------------
create table if not exists private_config (
  key   text primary key,
  value text not null
);
alter table private_config enable row level security;   -- aucune règle = aucun accès public
revoke all on private_config from anon, authenticated;

insert into private_config (key, value)
values ('admin_password', 'MOT-DE-PASSE-ADMIN')
on conflict (key) do update set value = excluded.value;

create or replace function check_admin(pwd text)
returns boolean
language sql
security definer
set search_path = public
as $$
  select exists (select 1 from private_config
                 where key = 'admin_password' and value = pwd);
$$;
grant execute on function check_admin(text) to anon;


-- ---------------------------------------------------------------------
-- 2. Réglages du site (inscriptions ouvertes/closes, lien Google Form…)
-- ---------------------------------------------------------------------
create table if not exists site_settings (
  key        text primary key,
  value      jsonb,
  updated_at timestamptz default now()
);
alter table site_settings enable row level security;
drop policy if exists "lecture publique" on site_settings;
create policy "lecture publique" on site_settings for select using (true);
revoke insert, update, delete on site_settings from anon, authenticated;
grant select on site_settings to anon;

insert into site_settings (key, value) values
  ('inscriptions_ouvertes', 'true'),
  ('candidatures_ouvertes', 'true'),
  ('gform_url', '"https://docs.google.com/forms/d/e/1FAIpQLScze8KGyELjK4aumD9C5KMmt-AzdCQkhP8drZiglbBESqa5rg/viewform"')
on conflict (key) do nothing;

create or replace function set_setting(pwd text, k text, v jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not check_admin(pwd) then raise exception 'Accès refusé'; end if;
  insert into site_settings (key, value, updated_at) values (k, v, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();
end $$;
grant execute on function set_setting(text, text, jsonb) to anon;


-- ---------------------------------------------------------------------
-- 3. Candidatures des sélections / regroupements de clubs
--    Le public peut ENVOYER une candidature, mais ne peut PAS lire
--    celles des autres. Seul l'admin (mot de passe) peut les exporter.
-- ---------------------------------------------------------------------
create table if not exists candidatures (
  id              bigint generated always as identity primary key,
  created_at      timestamptz not null default now(),
  edition         int,
  type_structure  text not null,
  structure       text not null,
  clubs           text,
  nb_equipes_g    int default 0,
  nb_joueurs_g    int default 0,
  nb_equipes_f    int default 0,
  nb_joueurs_f    int default 0,
  contact_nom     text not null,
  contact_tel     text not null,
  contact_mail    text not null,
  motivations     text not null,
  statut          text default 'En attente'
);
alter table candidatures enable row level security;
drop policy if exists "envoi public" on candidatures;
create policy "envoi public" on candidatures for insert to anon
  with check (statut = 'En attente');
revoke select, update, delete on candidatures from anon, authenticated;
grant insert on candidatures to anon;

create or replace function export_candidatures(pwd text)
returns setof candidatures
language plpgsql
security definer
set search_path = public
as $$
begin
  if not check_admin(pwd) then raise exception 'Accès refusé'; end if;
  return query select * from candidatures order by created_at;
end $$;
grant execute on function export_candidatures(text) to anon;

create or replace function update_candidature(pwd text, cid bigint, new_statut text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not check_admin(pwd) then raise exception 'Accès refusé'; end if;
  update candidatures set statut = new_statut where id = cid;
end $$;
grant execute on function update_candidature(text, bigint, text) to anon;

create or replace function delete_candidature(pwd text, cid bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not check_admin(pwd) then raise exception 'Accès refusé'; end if;
  delete from candidatures where id = cid;
end $$;
grant execute on function delete_candidature(text, bigint) to anon;


-- ---------------------------------------------------------------------
-- 4. Archives des classements (lecture publique, écriture admin)
-- ---------------------------------------------------------------------
create table if not exists archives (
  edition int  not null,
  annee   int  not null,
  genre   text not null check (genre in ('m','f')),
  rang    int  not null,
  equipe  text not null,
  primary key (edition, genre, rang)
);
alter table archives enable row level security;
drop policy if exists "lecture publique" on archives;
create policy "lecture publique" on archives for select using (true);
revoke insert, update, delete on archives from anon, authenticated;
grant select on archives to anon;

-- Remplace entièrement le classement d'une édition (bouton « Archiver » du site)
-- lignes = [{"genre":"m","rang":1,"equipe":"…"}, …]
create or replace function archive_classement(pwd text, ed int, an int, lignes jsonb)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare n int;
begin
  if not check_admin(pwd) then raise exception 'Accès refusé'; end if;
  delete from archives where edition = ed;
  insert into archives (edition, annee, genre, rang, equipe)
  select ed, an, l->>'genre', (l->>'rang')::int, l->>'equipe'
  from jsonb_array_elements(lignes) as l;
  get diagnostics n = row_count;
  return n;
end $$;
grant execute on function archive_classement(text, int, int, jsonb) to anon;

-- Fin du script. Message attendu : « Success. No rows returned »
