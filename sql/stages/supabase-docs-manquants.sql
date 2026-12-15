-- =====================================================================
-- Stages : mail aux familles dont le dossier est incomplet (15/12/2026)
-- Bouton « ✉ Documents manquants » de l'admin d'un stage : un mail par famille (frères et sœurs regroupés),
-- avec la liste des documents qui manquent, le lien de l'espace parents et les identifiants.
-- Les mails partent du Gmail du Comité par la file mail_file (envoi automatique dans les 5 minutes).
-- À lancer après sql/espace-club/supabase-modifications.sql (file des mails). Relançable, aucune donnée supprimée.
-- =====================================================================

alter table stg_convocations add column if not exists relances_docs jsonb not null default '[]';

-- Dates des mails « documents manquants » par convocation (affichées dans le tableau de l'admin)
create or replace function stg_admin_relances_docs(pwd text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_object_agg(id::text, relances_docs) from stg_convocations where jsonb_array_length(relances_docs) > 0), '{}');
end $$;

-- Envoi : p = [{ "a": adresse, "sujet": …, "texte": …, "cids": [id de convocation, …] }, …]
-- Le texte est préparé par la page (même logique que les autres mails des stages) ; la signature est ajoutée ici.
create or replace function stg_admin_mail_docs(pwd text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m jsonb; t text; n int := 0;
begin
  if not stg_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 200 then raise exception 'Envoi refusé'; end if;
  for m in select * from jsonb_array_elements(p) loop
    if coalesce(m->>'a', '') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then continue; end if;
    t := (m->>'texte') || E'\n\nSportivement,\n\nComité du Var de Volley-Ball\nCentre Départemental d''Entraînement\nhttps://volley83.fr/stages/\n\n(Mail envoyé automatiquement par le site du Comité. Pour toute question : contact@volley83.fr)';
    insert into mail_file (a, sujet, texte, html) values (trim(m->>'a'), m->>'sujet', t, mod_html(t));
    update stg_convocations set relances_docs = coalesce(relances_docs, '[]') || to_jsonb(now())
     where id in (select (x)::bigint from jsonb_array_elements_text(coalesce(m->'cids', '[]')) x);
    n := n + 1;
  end loop;
  return jsonb_build_object('envoyes', n, 'relances', stg_admin_relances_docs(pwd));
end $$;

revoke execute on function stg_admin_relances_docs(text), stg_admin_mail_docs(text, jsonb) from public;
grant execute on function stg_admin_relances_docs(text), stg_admin_mail_docs(text, jsonb) to anon, authenticated;
