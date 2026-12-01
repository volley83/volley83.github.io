-- =====================================================================
--  Championnats › Calendrier et codes : changer le n° d'un tournoi vers un n° déjà pris
--  échange les n° des deux tournois (au lieu de l'erreur « chp_tournois_competition_numero_key »).
--  À lancer dans Supabase › SQL Editor (coller tout › Run). Relançable sans risque.
-- =====================================================================
create or replace function chp_admin_save_tournoi(pwd text, t jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare tid bigint := nullif(t->>'id','')::bigint; ancien int; nouveau int := nullif(t->>'numero','')::int; autre bigint;
begin
  if not chp_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if tid is null then
    -- n° déjà pris (double clic sur « Ajouter ») : on prend le suivant libre
    select greatest((t->>'numero')::int, coalesce(max(numero), 0) + 1) into nouveau from chp_tournois where competition = t->>'competition'
      having exists (select 1 from chp_tournois where competition = t->>'competition' and numero = (t->>'numero')::int);
    insert into chp_tournois (competition, numero, date) values (t->>'competition', coalesce(nouveau, (t->>'numero')::int), (t->>'date')::date)
    returning id into tid;
    nouveau := null; t := t - 'numero';
  end if;
  -- Changement de n° vers un n° déjà pris : les deux tournois échangent leurs n°
  select numero into ancien from chp_tournois where id = tid;
  if nouveau is not null and nouveau <> ancien then
    select id into autre from chp_tournois where competition = (select competition from chp_tournois where id = tid) and numero = nouveau and id <> tid;
    if autre is not null then update chp_tournois set numero = -autre where id = autre; end if;
  end if;
  update chp_tournois set
    numero       = coalesce(nullif(t->>'numero','')::int, numero),
    date         = coalesce(nullif(t->>'date','')::date, date),
    heure        = case when t ? 'heure' then nullif(trim(t->>'heure'), '') else heure end,
    lieu         = case when t ? 'lieu' then nullif(trim(t->>'lieu'), '') else lieu end,
    ville        = case when t ? 'ville' then nullif(trim(t->>'ville'), '') else ville end,
    organisateur = case when t ? 'organisateur' then nullif(trim(t->>'organisateur'), '') else organisateur end,
    email_orga   = case when t ? 'email_orga' then nullif(trim(t->>'email_orga'), '') else email_orga end,
    date_limite  = case when t ? 'date_limite' then nullif(t->>'date_limite','')::date else date_limite end,
    heure_limite = case when t ? 'heure_limite' then nullif(trim(t->>'heure_limite'), '') else heure_limite end,
    inscriptions = case when t->>'inscriptions' in ('auto','ouvertes','fermees') then t->>'inscriptions' else inscriptions end,
    statut       = case when t->>'statut' in ('ouvert','saisi','valide','annule') then t->>'statut' else statut end,
    code_orga    = case when t ? 'code_orga' then nullif(upper(trim(t->>'code_orga')), '') else code_orga end,
    remarque     = case when t ? 'remarque' then nullif(trim(t->>'remarque'), '') else remarque end
  where id = tid;
  if autre is not null then update chp_tournois set numero = ancien where id = autre; end if;
  return tid;
end $$;
