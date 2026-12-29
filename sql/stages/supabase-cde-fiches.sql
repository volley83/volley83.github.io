-- =====================================================================
--  Stages CDE : fiches bilan des entraîneurs (23/12/2026) — page /cde/
--
--  La dernière page de chaque stage du livret de suivi (« Évaluation des
--  entraîneurs ») est remplie en ligne pendant le stage :
--   - encadrants désignés STAGE PAR STAGE (filles, garçons ou les deux),
--     avec ou sans le droit de valider ;
--   - chaque entraîneur ne reçoit que les fiches de son groupe ;
--   - enfants attribués à un ou plusieurs entraîneurs (en tête de leur liste) ;
--   - points travaillés saisis une fois par groupe ;
--   - notes internes : JAMAIS transmises aux parents ni aux clubs ;
--   - à la validation, le contenu est figé (cde_fiches.doc) : c'est lui, et
--     lui seul, que lisent l'espace parents et l'espace club.
--
--  FERMÉ À L'INSTALLATION : trois ouvertures séparées (entraîneurs, parents,
--  clubs), toutes à « non » ; seul le Comité voit la page tant qu'il ne les
--  ouvre pas (page /cde/ › Équipe et réglages). Aucun mail n'est envoyé.
--
--  À lancer dans Supabase › SQL Editor (coller tout › Run), après les scripts
--  stages, espace club et accès personnels. Relançable sans risque.
-- =====================================================================

do $$ begin
  if to_regprocedure('acc_personne(text)') is null or to_regprocedure('ecl_club_suivi(text)') is null or to_regprocedure('stg_club_de(text)') is null then
    raise exception 'Il manque les accès personnels ou le suivi des stages : lance d''abord sql/espace-club/supabase-espace-club.sql, supabase-suivi-stages.sql puis sql/acces/supabase-acces.sql.';
  end if;
end $$;

-- ---------- Tables ----------
create table if not exists cde_reglages (
  id          int primary key default 1 check (id = 1),
  entraineurs boolean not null default false,
  parents     boolean not null default false,
  clubs       boolean not null default false
);
insert into cde_reglages (id) values (1) on conflict do nothing;

create table if not exists cde_encadrants (
  stage_id    bigint not null references stg_stages(id) on delete cascade,
  personne_id bigint not null references acc_personnes(id) on delete cascade,
  sexes       text[] not null check (sexes <@ array['F','M'] and cardinality(sexes) > 0),
  valide      boolean not null default false,          -- peut valider les fiches et attribuer les enfants de son groupe
  primary key (stage_id, personne_id)
);
create table if not exists cde_points (
  stage_id bigint not null references stg_stages(id) on delete cascade,
  sexe     text not null check (sexe in ('F','M')),
  texte    text not null default '',
  maj_le   timestamptz not null default now(),
  maj_par  text,
  primary key (stage_id, sexe)
);
create table if not exists cde_fiches (
  stage_id    bigint not null references stg_stages(id) on delete cascade,
  enfant_id   bigint not null references stg_enfants(id) on delete cascade,
  notes       jsonb not null default '{}',             -- {"exigeant":"TB", …}
  commentaire text not null default '',
  maj_le      timestamptz,
  maj_par     text,
  validee_le  timestamptz,
  validee_par text,
  doc         jsonb,                                   -- copie figée à la validation
  primary key (stage_id, enfant_id)
);
create table if not exists cde_referents (
  stage_id    bigint not null,
  enfant_id   bigint not null references stg_enfants(id) on delete cascade,
  personne_id bigint not null,
  primary key (stage_id, enfant_id, personne_id),
  foreign key (stage_id, personne_id) references cde_encadrants(stage_id, personne_id) on delete cascade
);
create table if not exists cde_notes (
  id          bigint generated always as identity primary key,
  stage_id    bigint not null references stg_stages(id) on delete cascade,
  enfant_id   bigint not null references stg_enfants(id) on delete cascade,
  personne_id bigint references acc_personnes(id) on delete set null,   -- null = Comité (ou accès supprimé)
  auteur      text not null,
  texte       text not null,
  le          timestamptz not null default now()
);
create index if not exists cde_notes_fiche on cde_notes (stage_id, enfant_id);
-- Entraîneur de club « avec des enfants en stage CDE » : féminin, masculin ou les deux (coché par le club)
alter table acc_clubs add column if not exists cde_sexes text[] not null default '{}';

alter table cde_reglages   enable row level security;
alter table cde_encadrants enable row level security;
alter table cde_points     enable row level security;
alter table cde_fiches     enable row level security;
alter table cde_referents  enable row level security;
alter table cde_notes      enable row level security;
revoke all on cde_reglages, cde_encadrants, cde_points, cde_fiches, cde_referents, cde_notes from anon, authenticated;

-- ---------- Rôle « cde » des accès personnels ----------
-- (mêmes définitions dans sql/acces/supabase-acces.sql du 23/12/2026)
create or replace function acc_role_libelle(r text) returns text
language sql immutable as $$
  select case r when 'frm_officiels' then 'Responsable des formations d''officiels (arbitre, marqueur)'
                when 'verif_open'    then 'Vérificateur des licenciés OPEN et M15 · M18 4x4'
                when 'ris'           then 'Signalement des infractions sportives (RIS)'
                when 'cde'           then 'Encadrement des stages du Centre Départemental (CDE)' else r end;
$$;

create or replace function acc_admin_get(pwd text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not acc_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return jsonb_build_object(
    'personnes', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nom', p.nom, 'email', p.email, 'roles', to_jsonb(p.roles), 'actif', p.actif,
                    'cree_le', p.cree_le, 'lien_envoye_le', p.lien_envoye_le, 'active_le', p.active_le, 'derniere_connexion', p.derniere_connexion,
                    'lien_valable', exists (select 1 from acc_liens l where l.personne_id = p.id and l.utilise_le is null and l.expire_le > now()),
                    'clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', k.club, 'nom', f.nom, 'ajoute_le', k.cree_le) order by f.nom), '[]')
                                from acc_clubs k join fac_clubs f on f.code = k.club where k.personne_id = p.id)) order by p.nom), '[]')
                  from acc_personnes p),
    -- anciens codes RIS pas encore reliés à un accès personnel
    'saisisseurs', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'nom', s.nom, 'email', s.email) order by s.nom), '[]')
                      from fac_saisisseurs s where s.actif and s.personne_id is null),
    'roles', (select jsonb_agg(jsonb_build_object('code', r, 'libelle', acc_role_libelle(r))) from unnest(array['frm_officiels', 'ris', 'verif_open', 'cde']) r));
end $$;

create or replace function acc_admin_personne(pwd text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare pid bigint := nullif(p->>'id', '')::bigint; a text := coalesce(p->>'action', 'enregistrer'); m text := acc_norm_mail(p->>'email');
        rs text[]; avant acc_personnes; pr acc_personnes; sid bigint := nullif(p->>'saisisseur_id', '')::bigint; nouv text[];
begin
  if not acc_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if pid is not null then select * into avant from acc_personnes where id = pid; if avant.id is null then raise exception 'Accès introuvable'; end if; end if;
  if a = 'enregistrer' then
    if coalesce(trim(p->>'nom'), '') = '' then raise exception 'Indiquez le nom'; end if;
    if m !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Adresse mail incorrecte'; end if;
    select coalesce(array_agg(distinct r), '{}') into rs from jsonb_array_elements_text(coalesce(p->'roles', '[]')) r
     where r in ('frm_officiels', 'verif_open', 'ris', 'cde');
    if exists (select 1 from acc_personnes where lower(email) = m and id is distinct from pid) then
      raise exception 'Cette adresse a déjà un accès : modifiez-le plutôt';
    end if;
    if pid is null then
      insert into acc_personnes (nom, email, roles) values (trim(p->>'nom'), m, rs) returning id into pid;
    else
      update acc_personnes set nom = trim(p->>'nom'), email = m, roles = rs where id = pid;
    end if;
    if sid is not null then update fac_saisisseurs set personne_id = pid where id = sid and personne_id is null; end if;
    perform acc_lier_saisisseur(pid);
    update fac_saisisseurs set actif = false where personne_id = pid and not ('ris' = any(rs));   -- rôle ris retiré
    select * into pr from acc_personnes where id = pid;
    -- rôle ajouté à une personne déjà activée : simple mail d'information
    select array_agg(r) into nouv from unnest(rs) r where avant.id is not null and not (r = any(avant.roles));
    if pr.mdp_hash is not null and nouv is not null then
      perform acc_mail_ajout(pid, (select string_agg(acc_role_libelle(r), E'\n- ') from unnest(nouv) r));
    end if;
    return jsonb_build_object('id', pid);
  end if;
  if a = 'actif' then
    update acc_personnes set actif = coalesce((p->>'actif')::boolean, true) where id = pid;
    if not coalesce((p->>'actif')::boolean, true) then
      delete from acc_sessions where personne_id = pid; delete from ecl_sessions where entraineur = pid;
    end if;
  elsif a = 'envoyer' then
    if avant.mdp_hash is null then perform acc_envoyer_lien(pid, 'activation', case when 'ris' = any(avant.roles) then 'ris' end);
    else perform acc_envoyer_lien(pid, 'reinit'); end if;
  elsif a = 'retirer_club' then
    delete from acc_clubs where personne_id = pid and club = p->>'club';
    delete from ecl_sessions where entraineur = pid and club = p->>'club';
  elsif a = 'supprimer' then
    update fac_saisisseurs set actif = false where personne_id = pid;   -- ses signalements restent
    delete from ecl_sessions where entraineur = pid;
    delete from acc_personnes where id = pid;
  else raise exception 'Action inconnue';
  end if;
  return jsonb_build_object('id', pid);
end $$;

-- ---------- Outils ----------
create or replace function cde_criteres() returns text[] language sql immutable as $$
  select array['communiquer','consignes','exigeant','concentre','perseverant','collectif','combatif','efficace','generale'];
$$;

-- Droits de la personne sur un stage. p_acces = jeton d'accès personnel, ou mot de passe du Comité.
create or replace function cde_droits(p_acces text, p_stage bigint,
  out admin boolean, out pid bigint, out nom text, out sexes text[], out valide boolean)
language plpgsql stable security definer set search_path = public as $$
declare p acc_personnes;
begin
  if not exists (select 1 from stg_stages where id = p_stage and coalesce(type, 'cde') = 'cde') then raise exception 'Stage introuvable'; end if;
  admin := acc_is_admin(p_acces);
  if admin then nom := 'Comité'; sexes := array['F','M']; valide := true; return; end if;
  p := acc_personne(p_acces);
  if p.id is null then raise exception 'Session expirée : reconnectez-vous'; end if;
  if not ('cde' = any(p.roles)) then raise exception 'Accès réservé aux encadrants des stages du Centre Départemental'; end if;
  if not (select r.entraineurs from cde_reglages r) then raise exception 'Les fiches bilan ne sont pas encore ouvertes aux entraîneurs'; end if;
  pid := p.id; nom := p.nom;
  select e.sexes, e.valide into sexes, valide from cde_encadrants e where e.stage_id = p_stage and e.personne_id = p.id;
  if sexes is null then raise exception 'Vous n''êtes pas dans l''équipe d''encadrement de ce stage'; end if;
end $$;

-- Enfants du stage : convoqués (hors liste d'attente), sauf absents et sans réponse hors délai ; une fiche commencée reste toujours visible
create or replace function cde_enfants(p_stage bigint) returns setof stg_enfants
language sql stable security definer set search_path = public as $$
  select e.* from stg_enfants e
   where exists (select 1 from stg_convocations v join stg_stages s on s.id = v.stage_id
                 where v.stage_id = p_stage and v.enfant_id = e.id
                   and v.statut = 'convoque' and v.reponse <> 'absent' and not coalesce(v.non_reponse, false)
                   -- sans réponse à la date limite (convocation + 7 jours pour un remplaçant) : ne vient pas
                   and not (v.reponse = 'attente' and not coalesce(s.inscription, false) and s.date_limite is not null
                            and (case when v.created_at::date > s.date_limite then v.created_at::date + 7 else s.date_limite end) < current_date))
      or exists (select 1 from cde_fiches f where f.stage_id = p_stage and f.enfant_id = e.id);
$$;

-- Vérifie que la personne peut toucher à la fiche de cet enfant ; crée la fiche si besoin ; refuse si elle est validée
create or replace function cde_ouvrir(p_acces text, p_stage bigint, p_enfant bigint, p_verrou boolean default true,
  out nom text, out pid bigint, out admin boolean, out valide boolean)
language plpgsql security definer set search_path = public as $$
declare d record; sx text; v timestamptz;
begin
  select * into d from cde_droits(p_acces, p_stage);
  select e.sexe into sx from cde_enfants(p_stage) e where e.id = p_enfant;
  if not found then raise exception 'Enfant introuvable dans ce stage'; end if;
  if not d.admin and (sx is null or not (sx = any(d.sexes))) then raise exception 'Cette fiche n''est pas dans votre groupe'; end if;
  insert into cde_fiches (stage_id, enfant_id) values (p_stage, p_enfant) on conflict do nothing;
  select f.validee_le into v from cde_fiches f where f.stage_id = p_stage and f.enfant_id = p_enfant for update;
  if p_verrou and v is not null then raise exception 'Cette fiche est validée : elle n''est plus modifiable'; end if;
  nom := d.nom; pid := d.pid; admin := d.admin; valide := d.valide;
end $$;

-- ---------- Lecture ----------
create or replace function cde_stages(p_acces text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare a boolean := acc_is_admin(p_acces); p acc_personnes; o boolean := (select entraineurs from cde_reglages);
begin
  if not a then
    p := acc_personne(p_acces);
    if p.id is null then raise exception 'Session expirée : reconnectez-vous'; end if;
    if not ('cde' = any(p.roles)) then raise exception 'Accès réservé aux encadrants des stages du Centre Départemental'; end if;
  end if;
  return jsonb_build_object('admin', a, 'nom', case when a then 'Comité' else p.nom end, 'ouvert', a or o, 'parents', (select r.parents from cde_reglages r),
    'reglages', case when a then (select to_jsonb(r) - 'id' from cde_reglages r) end,
    'stages', case when a or o then (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'titre', s.titre, 'date_debut', s.date_debut,
        'date_fin', coalesce(s.date_fin, s.date_debut), 'lieu', s.lieu) order by s.date_debut), '[]')
      from stg_stages s where coalesce(s.type, 'cde') = 'cde' and coalesce(s.date_fin, s.date_debut) >= ecl_debut_saison()
        and (a or (s.actif and exists (select 1 from cde_encadrants e where e.stage_id = s.id and e.personne_id = p.id)))) else '[]'::jsonb end);
end $$;

create or replace function cde_stage(p_acces text, p_stage bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare d record;
begin
  select * into d from cde_droits(p_acces, p_stage);
  return jsonb_build_object(
    'moi', jsonb_build_object('id', d.pid, 'nom', d.nom, 'admin', d.admin, 'sexes', to_jsonb(d.sexes), 'valide', d.valide),
    'points', (select coalesce(jsonb_object_agg(t.sexe, jsonb_build_object('texte', t.texte, 'maj_le', t.maj_le, 'maj_par', t.maj_par)), '{}')
                 from cde_points t where t.stage_id = p_stage and t.sexe = any(d.sexes)),
    'encadrants', (select coalesce(jsonb_agg(jsonb_build_object('id', e.personne_id, 'nom', p.nom, 'sexes', to_jsonb(e.sexes), 'valide', e.valide) order by p.nom), '[]')
                     from cde_encadrants e join acc_personnes p on p.id = e.personne_id where e.stage_id = p_stage and e.sexes && d.sexes),
    'fiches', (select coalesce(jsonb_agg(jsonb_build_object('enfant_id', e.id, 'nom', e.nom, 'prenom', e.prenom, 'sexe', e.sexe, 'club', e.club,
        'notes', coalesce(f.notes, '{}'), 'commentaire', coalesce(f.commentaire, ''), 'maj_le', f.maj_le, 'maj_par', f.maj_par,
        'validee_le', f.validee_le, 'validee_par', f.validee_par, 'doc', f.doc,
        'referents', (select coalesce(jsonb_agg(r.personne_id), '[]') from cde_referents r where r.stage_id = p_stage and r.enfant_id = e.id),
        'internes', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'auteur', n.auteur, 'texte', n.texte, 'le', n.le,
                       'mienne', d.admin or n.personne_id = d.pid) order by n.le), '[]') from cde_notes n where n.stage_id = p_stage and n.enfant_id = e.id))
        order by e.nom, e.prenom), '[]')
      from cde_enfants(p_stage) e left join cde_fiches f on f.stage_id = p_stage and f.enfant_id = e.id
     where d.admin or e.sexe = any(d.sexes)));
end $$;

-- ---------- Remplissage ----------
-- Une croix à la fois : deux entraîneurs sur la même fiche ne s'écrasent pas. p_valeur vide = croix retirée.
create or replace function cde_noter(p_acces text, p_stage bigint, p_enfant bigint, p_critere text, p_valeur text) returns void
language plpgsql security definer set search_path = public as $$
declare d record;
begin
  if not (p_critere = any(cde_criteres())) then raise exception 'Ligne inconnue'; end if;
  if nullif(p_valeur, '') is not null and not (p_valeur in ('TI','I','P','B','TB','EX')) then raise exception 'Note inconnue'; end if;
  select * into d from cde_ouvrir(p_acces, p_stage, p_enfant);
  update cde_fiches set notes = case when nullif(p_valeur, '') is null then notes - p_critere else notes || jsonb_build_object(p_critere, p_valeur) end,
         maj_le = now(), maj_par = d.nom where stage_id = p_stage and enfant_id = p_enfant;
end $$;

-- p_base = texte que l'entraîneur avait sous les yeux. Si un collègue l'a changé entre-temps, rien n'est écrasé : {conflit: texte actuel}
create or replace function cde_commenter(p_acces text, p_stage bigint, p_enfant bigint, p_texte text, p_base text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare d record; act text; par text;
begin
  if length(coalesce(p_texte, '')) > 900 then raise exception 'Commentaire trop long (900 caractères au maximum)'; end if;
  select * into d from cde_ouvrir(p_acces, p_stage, p_enfant);
  select commentaire, maj_par into act, par from cde_fiches where stage_id = p_stage and enfant_id = p_enfant;
  if act = coalesce(p_texte, '') then return '{}'; end if;
  if act <> coalesce(p_base, '') then return jsonb_build_object('conflit', act, 'par', par); end if;
  update cde_fiches set commentaire = coalesce(p_texte, ''), maj_le = now(), maj_par = d.nom where stage_id = p_stage and enfant_id = p_enfant;
  return '{}';
end $$;

create or replace function cde_points_enregistrer(p_acces text, p_stage bigint, p_sexe text, p_texte text, p_base text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare d record; act text; par text;
begin
  select * into d from cde_droits(p_acces, p_stage);
  if p_sexe is null or not (p_sexe = any(d.sexes)) then raise exception 'Ce groupe n''est pas le vôtre'; end if;
  if length(coalesce(p_texte, '')) > 1400 then raise exception 'Texte trop long (1400 caractères au maximum)'; end if;
  insert into cde_points (stage_id, sexe) values (p_stage, p_sexe) on conflict do nothing;
  select texte, maj_par into act, par from cde_points where stage_id = p_stage and sexe = p_sexe for update;
  if act = coalesce(p_texte, '') then return '{}'; end if;
  if act <> coalesce(p_base, '') then return jsonb_build_object('conflit', act, 'par', par); end if;
  update cde_points set texte = coalesce(p_texte, ''), maj_le = now(), maj_par = d.nom where stage_id = p_stage and sexe = p_sexe;
  return '{}';
end $$;

-- Notes internes : ajout (p_texte) ou suppression de sa propre note (p_id). Possibles même après la validation.
create or replace function cde_note_interne(p_acces text, p_stage bigint, p_enfant bigint, p_texte text, p_id bigint default null) returns void
language plpgsql security definer set search_path = public as $$
declare d record;
begin
  select * into d from cde_ouvrir(p_acces, p_stage, p_enfant, false);
  if p_id is not null then
    delete from cde_notes where id = p_id and stage_id = p_stage and enfant_id = p_enfant and (d.admin or personne_id = d.pid);
    if not found then raise exception 'Seul l''auteur d''une note peut la supprimer'; end if;
    return;
  end if;
  if trim(coalesce(p_texte, '')) = '' then raise exception 'La note est vide'; end if;
  if length(p_texte) > 1000 then raise exception 'Note trop longue (1000 caractères au maximum)'; end if;
  insert into cde_notes (stage_id, enfant_id, personne_id, auteur, texte) values (p_stage, p_enfant, d.pid, d.nom, trim(p_texte));
end $$;

-- ---------- Validation ----------
-- p_oui : valide et fige la fiche ; sinon la rouvre (elle disparaît alors des espaces parents et club).
-- Refus si les points travaillés, le commentaire ou une croix manquent, sauf p_force. Renvoie {validees, refus:[{enfant_id, manque}]}
create or replace function cde_valider(p_acces text, p_stage bigint, p_enfants bigint[], p_oui boolean, p_force boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare d record; e stg_enfants; f cde_fiches; s stg_stages; pts text; m text[]; n int := 0; refus jsonb := '[]'; i bigint; sig jsonb;
begin
  select * into s from stg_stages where id = p_stage;
  foreach i in array coalesce(p_enfants, '{}') loop
    select * into d from cde_ouvrir(p_acces, p_stage, i, false);
    if not d.valide then raise exception 'Vous n''avez pas le droit de valider les fiches de ce stage'; end if;
    if not p_oui then
      update cde_fiches set validee_le = null, validee_par = null, doc = null where stage_id = p_stage and enfant_id = i and validee_le is not null;
      n := n + 1; continue;
    end if;
    select * into e from stg_enfants where id = i;
    select * into f from cde_fiches where stage_id = p_stage and enfant_id = i;
    if f.validee_le is not null then continue; end if;
    select texte into pts from cde_points where stage_id = p_stage and sexe = e.sexe;
    m := '{}';
    if e.sexe is null then m := m || 'fille ou garçon'::text; end if;
    if trim(coalesce(pts, '')) = '' then m := m || 'points travaillés'::text; end if;
    if (select count(*) from unnest(cde_criteres()) c where f.notes ? c) < cardinality(cde_criteres()) then m := m || 'croix'::text; end if;
    if trim(f.commentaire) = '' then m := m || 'commentaire'::text; end if;
    if cardinality(m) > 0 and not p_force then
      refus := refus || jsonb_build_object('enfant_id', i, 'manque', array_to_string(m, ', ')); continue;
    end if;
    select coalesce(jsonb_agg(p.nom order by c.valide desc, p.nom), '[]') into sig
      from cde_encadrants c join acc_personnes p on p.id = c.personne_id where c.stage_id = p_stage and e.sexe = any(c.sexes);
    update cde_fiches set validee_le = now(), validee_par = d.nom, doc = jsonb_build_object(
        'nom', e.nom, 'prenom', e.prenom, 'sexe', e.sexe, 'club', e.club, 'stage', s.titre, 'date_debut', s.date_debut, 'date_fin', coalesce(s.date_fin, s.date_debut),
        'points', coalesce(pts, ''), 'notes', f.notes, 'commentaire', f.commentaire, 'entraineurs', sig, 'validee_le', now())
     where stage_id = p_stage and enfant_id = i;
    n := n + 1;
  end loop;
  return jsonb_build_object('validees', n, 'refus', refus);
end $$;

-- ---------- Équipe du stage et enfants attribués ----------
create or replace function cde_attribuer(p_acces text, p_stage bigint, p_enfant bigint, p_personne bigint, p_oui boolean) returns void
language plpgsql security definer set search_path = public as $$
declare d record; sx text;
begin
  select * into d from cde_ouvrir(p_acces, p_stage, p_enfant, false);
  if not d.valide then raise exception 'Seul un responsable peut attribuer les enfants'; end if;
  if not p_oui then delete from cde_referents where stage_id = p_stage and enfant_id = p_enfant and personne_id = p_personne; return; end if;
  select sexe into sx from stg_enfants where id = p_enfant;
  if not exists (select 1 from cde_encadrants where stage_id = p_stage and personne_id = p_personne and sx = any(sexes)) then
    raise exception 'Cet entraîneur n''est pas dans ce groupe';
  end if;
  insert into cde_referents values (p_stage, p_enfant, p_personne) on conflict do nothing;
end $$;

create or replace function cde_admin_equipe(pwd text, p_stage bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare prec bigint;
begin
  if not acc_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select s.id into prec from stg_stages s where coalesce(s.type, 'cde') = 'cde' and s.date_debut < (select date_debut from stg_stages where id = p_stage)
     and exists (select 1 from cde_encadrants e where e.stage_id = s.id) order by s.date_debut desc limit 1;
  return jsonb_build_object(
    'precedent', (select jsonb_build_object('id', id, 'titre', titre) from stg_stages where id = prec),
    'personnes', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nom', p.nom, 'actif', p.actif, 'active', p.mdp_hash is not null,
        'sexes', coalesce(to_jsonb(e.sexes), '[]'), 'valide', coalesce(e.valide, false),
        'nb', (select count(*) from cde_referents r where r.stage_id = p_stage and r.personne_id = p.id)) order by p.nom), '[]')
      from acc_personnes p left join cde_encadrants e on e.personne_id = p.id and e.stage_id = p_stage
     where 'cde' = any(p.roles) or e.personne_id is not null));
end $$;

-- p = {personne, sexes[], valide} | {action:'reprendre', de} | {action:'ouverture', entraineurs?, parents?, clubs?}
create or replace function cde_admin_equipe_maj(pwd text, p_stage bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare a text := coalesce(p->>'action', 'encadrant'); sx text[]; per bigint := nullif(p->>'personne', '')::bigint;
begin
  if not acc_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if a = 'ouverture' then
    update cde_reglages set entraineurs = coalesce((p->>'entraineurs')::boolean, entraineurs), parents = coalesce((p->>'parents')::boolean, parents),
           clubs = coalesce((p->>'clubs')::boolean, clubs) where id = 1;
  elsif a = 'reprendre' then
    insert into cde_encadrants (stage_id, personne_id, sexes, valide)
    select p_stage, e.personne_id, e.sexes, e.valide from cde_encadrants e join acc_personnes q on q.id = e.personne_id
     where e.stage_id = (p->>'de')::bigint and q.actif and 'cde' = any(q.roles) on conflict do nothing;
  else
    select coalesce(array_agg(distinct x order by x), '{}') into sx from jsonb_array_elements_text(coalesce(p->'sexes', '[]')) x where x in ('F','M');
    if cardinality(sx) = 0 then delete from cde_encadrants where stage_id = p_stage and personne_id = per; return; end if;
    if not exists (select 1 from acc_personnes where id = per and 'cde' = any(roles)) then raise exception 'Cette personne n''a pas le rôle « Encadrement des stages CDE »'; end if;
    insert into cde_encadrants values (p_stage, per, sx, coalesce((p->>'valide')::boolean, false))
    on conflict (stage_id, personne_id) do update set sexes = excluded.sexes, valide = excluded.valide;
    delete from cde_referents r using stg_enfants e where r.stage_id = p_stage and r.personne_id = per and e.id = r.enfant_id and not (e.sexe = any(sx));   -- changement de groupe
  end if;
end $$;

-- ---------- Espace parents ----------
create or replace function stg_parent_fiches(p_nom text, p_annee int, p_code text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare e bigint := stg_find_child(p_nom, p_annee, p_code);
begin
  if e is null or not (select parents from cde_reglages) then return '{}'; end if;
  return (select coalesce(jsonb_object_agg(f.stage_id, f.doc), '{}') from cde_fiches f where f.enfant_id = e and f.validee_le is not null);
end $$;

-- ---------- Espace club ----------
-- Club : toutes les fiches validées de ses licenciés. Entraîneur : seulement les groupes cochés par son club. Aperçu Comité : visible même avant l'ouverture.
create or replace function ecl_fiches(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_suivi(p_jeton); s ecl_sessions; sx text[] := null; o boolean := (select clubs from cde_reglages);
begin
  select * into s from ecl_sessions where jeton = p_jeton;
  if not o and not s.apercu then return jsonb_build_object('ouvert', false, 'fiches', '[]'::jsonb); end if;
  if s.entraineur is not null then select coalesce(cde_sexes, '{}') into sx from acc_clubs where personne_id = s.entraineur and club = c; sx := coalesce(sx, '{}'); end if;
  return jsonb_build_object('ouvert', o, 'fiches', (select coalesce(jsonb_agg(jsonb_build_object('stage_id', f.stage_id, 'doc', f.doc) order by e.nom, e.prenom), '[]')
    from cde_fiches f join stg_enfants e on e.id = f.enfant_id join stg_stages g on g.id = f.stage_id
   where f.validee_le is not null and g.actif and coalesce(g.date_fin, g.date_debut) >= ecl_debut_saison()
     and stg_club_de(e.club) = c and (s.entraineur is null or e.sexe = any(sx))));
end $$;

-- Le club coche « enfants en stage CDE » pour ses entraîneurs
create or replace function acc_club_cde(p_jeton text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c text := ecl_club(p_jeton);
begin
  return jsonb_build_object('ouvert', (select clubs from cde_reglages),
    'sexes', (select coalesce(jsonb_object_agg(k.personne_id, to_jsonb(k.cde_sexes)), '{}') from acc_clubs k where k.club = c));
end $$;
create or replace function acc_club_cde_maj(p_jeton text, p_id bigint, p_sexes text[]) returns void
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton);
begin
  if not (coalesce(p_sexes, '{}') <@ array['F','M']) then raise exception 'Choix inconnu'; end if;
  update acc_clubs set cde_sexes = coalesce(p_sexes, '{}') where personne_id = p_id and club = c;
  if not found then raise exception 'Entraîneur introuvable'; end if;
end $$;

-- ---------- Droits ----------
revoke execute on function cde_criteres(), cde_droits(text, bigint), cde_enfants(bigint), cde_ouvrir(text, bigint, bigint, boolean) from public, anon, authenticated;
grant execute on function cde_stages(text), cde_stage(text, bigint), cde_noter(text, bigint, bigint, text, text), cde_commenter(text, bigint, bigint, text, text),
  cde_points_enregistrer(text, bigint, text, text, text), cde_note_interne(text, bigint, bigint, text, bigint), cde_valider(text, bigint, bigint[], boolean, boolean),
  cde_attribuer(text, bigint, bigint, bigint, boolean), cde_admin_equipe(text, bigint), cde_admin_equipe_maj(text, bigint, jsonb),
  stg_parent_fiches(text, int, text), ecl_fiches(text), acc_club_cde(text), acc_club_cde_maj(text, bigint, text[]),
  acc_admin_get(text), acc_admin_personne(text, jsonb)
to anon, authenticated;

notify pgrst, 'reload schema';

-- Bilan : tout doit être à « false » à la première installation
select entraineurs as ouvert_entraineurs, parents as ouvert_parents, clubs as ouvert_clubs,
       (select count(*) from stg_stages where coalesce(type, 'cde') = 'cde') as stages_cde from cde_reglages;
