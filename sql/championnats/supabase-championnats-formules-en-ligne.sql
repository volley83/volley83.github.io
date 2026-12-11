-- =====================================================================
--  Formules sportives OPEN en ligne (demande du 11/12/2026) : au lieu de la pièce jointe,
--  le Comité « publie » la formule (bouton dans la fenêtre de la formule). Elle s'ouvre par
--  https://volley83.fr/championnats/formule.html?t=<id du tournoi> : lien dans le mail aux inscrits
--  et dans le bandeau « Tournois de ce week-end » de l'espace club (club et entraîneurs).
--  À lancer dans Supabase › SQL Editor. Relançable sans risque.
-- =====================================================================
create table if not exists chp_formules_pub (
  tournoi_id bigint primary key references chp_tournois(id) on delete cascade,
  html       text not null,
  publie_le  timestamptz not null default now()
);
alter table chp_formules_pub enable row level security;

-- Comité : publier (ou retirer avec un html vide) la formule d'un tournoi
create or replace function chp_admin_formule_publier(pwd text, p_tid bigint, p_html text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not chp_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if coalesce(p_html, '') = '' then delete from chp_formules_pub where tournoi_id = p_tid; return null; end if;
  if length(p_html) > 400000 then raise exception 'Document trop lourd'; end if;
  insert into chp_formules_pub (tournoi_id, html) values (p_tid, p_html)
  on conflict (tournoi_id) do update set html = excluded.html, publie_le = now();
  return jsonb_build_object('publie_le', now());
end $$;

-- Public : la formule d'un tournoi
create or replace function chp_formule_pub(p_tid bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('html', f.html, 'publie_le', f.publie_le) from chp_formules_pub f where f.tournoi_id = p_tid $$;

-- Public : tournois d'une période dont la formule est en ligne (bandeau de l'espace club)
create or replace function chp_formules_ids(p_du date, p_au date) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(f.tournoi_id), '[]') from chp_formules_pub f join chp_tournois t on t.id = f.tournoi_id
   where t.date between p_du and p_au $$;

grant execute on function chp_admin_formule_publier(text, bigint, text), chp_formule_pub(bigint), chp_formules_ids(date, date) to anon, authenticated;
