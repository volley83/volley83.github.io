-- =====================================================================
--  Questionnaires de satisfaction des formations (demande du 09/12/2026)
--
--  Modèle : questionnaire d'évaluation de stage de la FFVB (Service Formation DTN) :
--  profil, 9 items notés 1 à 4 ou X (non concerné), poursuite de la formation, autres thématiques.
--  Formations en visio (marqueur) : la partie « Environnement général » (salles, hébergement,
--  restauration) est remplacée par des questions sur la formation à distance.
--
--  Réponses anonymes, par un lien propre à chaque formation (formations/#evaluation/<id>),
--  ouvert / fermé par le Comité. Récapitulatif et export Excel dans l'espace Comité des formations.
--
--  À lancer dans Supabase › SQL Editor après supabase-formations.sql. Relançable sans risque.
-- =====================================================================

alter table frm_formations add column if not exists eval_ouverte boolean not null default false;
alter table frm_formations add column if not exists eval_mode text;        -- 'presentiel' / 'visio' (vide : visio pour marqueur, présentiel sinon)

create table if not exists frm_evaluations (
  id            bigint generated always as identity primary key,
  formation_id  bigint not null references frm_formations(id) on delete cascade,
  mode          text not null,                 -- questionnaire rempli : presentiel / visio
  profil        jsonb not null default '{}',   -- { niveau, publics[], statut } ou { situation, deja }
  notes         jsonb not null default '{}',   -- { cle_item: '1'..'4' | 'X' }
  poursuivre    text,                          -- oui / non
  thematiques   text,                          -- « Je souhaite m'orienter sur d'autres thématiques »
  commentaire   text,                          -- raisons d'une insatisfaction, remarques
  created_at    timestamptz not null default now()
);
create index if not exists frm_evaluations_f on frm_evaluations(formation_id);
alter table frm_evaluations enable row level security;
revoke all on frm_evaluations from anon, authenticated;

create or replace function frm_eval_mode(f frm_formations) returns text language sql immutable as $$
  select coalesce(nullif(f.eval_mode, ''), case when f.type = 'marqueur' then 'visio' else 'presentiel' end) $$;

-- Public : ce qu'il faut pour afficher le questionnaire
create or replace function frm_eval_info(p_id bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', f.id, 'titre', f.titre, 'session', f.session, 'type', f.type, 'theme', frm_theme(f.type),
                            'libelle', frm_libelle(f.type), 'dates', f.dates, 'ouverte', f.eval_ouverte, 'mode', frm_eval_mode(f))
    from frm_formations f where f.id = p_id $$;

-- Public : enregistrer une réponse (anonyme)
create or replace function frm_eval_repondre(p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare f frm_formations;
begin
  select * into f from frm_formations where id = (p->>'formation_id')::bigint;
  if f.id is null then raise exception 'Formation introuvable'; end if;
  if not f.eval_ouverte then raise exception 'Le questionnaire de cette formation est fermé.'; end if;
  if (select count(*) from frm_evaluations where formation_id = f.id) >= 300 then raise exception 'Trop de réponses pour cette formation.'; end if;
  if jsonb_typeof(p->'notes') <> 'object' or (select count(*) from jsonb_object_keys(p->'notes')) = 0 then raise exception 'Questionnaire incomplet'; end if;
  if exists (select 1 from jsonb_each_text(p->'notes') x where x.value not in ('1', '2', '3', '4', 'X') or length(x.key) > 40) then raise exception 'Réponse invalide'; end if;
  insert into frm_evaluations (formation_id, mode, profil, notes, poursuivre, thematiques, commentaire)
  values (f.id, frm_eval_mode(f), coalesce(p->'profil', '{}'), p->'notes',
          case when p->>'poursuivre' in ('oui', 'non') then p->>'poursuivre' end,
          left(nullif(trim(p->>'thematiques'), ''), 2000), left(nullif(trim(p->>'commentaire'), ''), 4000));
end $$;

-- Comité : réponses d'une formation
create or replace function frm_admin_evaluations(pwd text, p_formation bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not frm_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(e) order by e.created_at), '[]') from frm_evaluations e where e.formation_id = p_formation);
end $$;

-- Comité : ouvrir / fermer le questionnaire, choisir présentiel / visio, supprimer une réponse (test)
create or replace function frm_admin_eval_reglage(pwd text, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not frm_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if p ? 'supprimer_reponse' then delete from frm_evaluations where id = (p->>'supprimer_reponse')::bigint; return; end if;
  update frm_formations set
    eval_ouverte = coalesce((p->>'ouverte')::boolean, eval_ouverte),
    eval_mode = case when p ? 'mode' then nullif(p->>'mode', '') else eval_mode end
  where id = (p->>'formation_id')::bigint;
end $$;

-- Comité : nombre de réponses et questionnaire effectif (présentiel / visio) de chaque formation
create or replace function frm_admin_eval_stats(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not frm_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return (select coalesce(jsonb_object_agg(f.id, jsonb_build_object('nb', (select count(*) from frm_evaluations e where e.formation_id = f.id),
            'mode', frm_eval_mode(f), 'ouverte', f.eval_ouverte)), '{}') from frm_formations f);
end $$;

grant execute on function frm_eval_info(bigint), frm_eval_repondre(jsonb), frm_admin_evaluations(text, bigint), frm_admin_eval_reglage(text, jsonb), frm_admin_eval_stats(text) to anon;
