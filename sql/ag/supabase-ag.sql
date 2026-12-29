-- =====================================================================
-- Assemblées Générales du Comité (29/12/2026)
-- 1re partie : avant l'AG
--   - liste des clubs avec leurs licences et leurs voix (import de l'export fédéral « Nombre de voix par club ») ;
--   - carte « Assemblée Générale » de l'espace club du Comité : licences, voix (provisoires ou définitives),
--     situation de trésorerie, désignation de la personne qui représentera le club et mandat signé
--     (signature en ligne au doigt ou mandat imprimé, signé et déposé) ;
--   - onglet « 🏛 AG » de l'accès Comité de l'espace club : suivi des représentants et des mandats,
--     licence Encadrement Extension Dirigeant vérifiée, trésorerie (calcul automatique ou forcé).
-- 2e partie (à venir) : émargement sur tablette, ouverture de séance et quorum, arrivées et départs, votes, PDF.
--
-- Règles (statuts du Comité, article 10) :
--   - seuls les clubs régulièrement affiliés et sans créance auprès du Comité à la date de l'AG y ont accès et votent ;
--   - le club est représenté par son président, ou à défaut par un licencié Encadrement Extension Dirigeant du club
--     muni d'un mandat daté et signé du président ; le vote par procuration est interdit ;
--   - un club jeune (CJ) n'a pas de droit de vote : il est représenté par le délégué de son club partenaire ;
--   - quorum : la moitié des clubs (on affiche aussi la moitié des voix, comme sur la page « Commission des pouvoirs »).
--
-- À lancer après sql/facturation/supabase-facturation.sql et sql/espace-club/supabase-espace-club.sql
-- (et supabase-apercu.sql). Relançable sans risque : rien n'est effacé.
-- =====================================================================

create table if not exists ag_assemblees (
  id                bigint generated always as identity primary key,
  titre             text not null,
  date_ag           timestamptz not null,
  lieu              text,                     -- « Salle André Lanza – Complexe sportif Christophe Dominici »
  adresse           text,                     -- « 1089 avenue des Senes, 83210 Solliès-Pont »
  ville             text,                     -- « Solliès-Pont » (texte du mandat)
  visible_clubs     boolean not null default false,   -- carte « Assemblée Générale » visible dans l'espace club
  voix_source       text,                     -- « export fédéral du 16/12/2026 »
  voix_definitives  boolean not null default false,
  voix_total_export int,                      -- total « Nb. Voix » de l'export, pour contrôle
  archivee          boolean not null default false,
  created_at        timestamptz not null default now()
);
-- Trésorerie : seuls comptent les bordereaux datés au plus tard de ce jour (date de la convocation) ;
-- un bordereau envoyé après la convocation n'empêche pas de participer à l'AG (décision de Clément du 29/12/2026)
alter table ag_assemblees add column if not exists tresorerie_au date;

create table if not exists ag_clubs (
  id                  bigint generated always as identity primary key,
  assemblee_id        bigint not null references ag_assemblees(id) on delete cascade,
  numero              text not null,          -- n° d'affiliation FF Volley (0839914)
  nom                 text not null,          -- nom de l'export fédéral
  club                text references fac_clubs(code) on update cascade on delete set null,   -- club de l'espace club (même n°)
  licences            int not null default 0, -- licences validées
  voix                int not null default 0,
  dans_export         boolean not null default true,   -- false : absent du dernier export importé
  partenaire_numero   text,                   -- club jeune : n° du club partenaire, qui le représente
  tresorerie          text not null default 'auto' check (tresorerie in ('auto', 'ok', 'non')),
  -- Représentation : président, ou représentant muni d'un mandat
  president           text,                   -- « Prénom NOM » du président (signataire du mandat)
  rep_type            text check (rep_type in ('president', 'representant')),
  rep_prenom          text,
  rep_nom             text,
  rep_licence         text,
  rep_saisi_le        timestamptz,
  rep_par_comite      boolean not null default false,
  -- Mandat : signé en ligne (signature dessinée) ou imprimé, signé et déposé (photo ou PDF)
  mandat_signataire   text,
  mandat_fait_a       text,
  mandat_signature    text,                   -- image PNG (data:image/png;base64,…)
  mandat_signe_le     timestamptz,
  mandat_fichier      bytea,
  mandat_fichier_nom  text,
  mandat_fichier_type text,
  mandat_depose_le    timestamptz,
  mandat_par_comite   boolean not null default false,
  licence_verifiee    boolean not null default false,   -- licence Encadrement Extension Dirigeant vérifiée par le Comité
  licence_verifiee_le timestamptz,
  unique (assemblee_id, numero)
);

alter table ag_assemblees enable row level security;
alter table ag_clubs enable row level security;
revoke all on ag_assemblees, ag_clubs from anon, authenticated;

-- =====================================================================
-- Outils
-- =====================================================================
-- AG en cours : la plus récente non archivée
create or replace function ag_courante() returns ag_assemblees
language sql stable security definer set search_path = public as $$
  select * from ag_assemblees where not archivee order by date_ag desc, id desc limit 1;
$$;

-- Relie les lignes de l'AG aux clubs de l'espace club (même n° d'affiliation)
create or replace function ag_lier(p_ag bigint) returns void
language sql security definer set search_path = public as $$
  update ag_clubs a set club = f.code from fac_clubs f
   where a.assemblee_id = p_ag and a.club is null and ecl_num(f.numero) is not null and ecl_num(f.numero) = ecl_num(a.numero);
$$;

-- Reste à payer d'un club : bordereaux envoyés (toutes saisons) datés au plus tard de p_au (null = tous),
-- moins les paiements enregistrés (sauf ceux imputés à un bordereau postérieur)
drop function if exists ag_reste(text);
create or replace function ag_reste(p_club text, p_au date) returns numeric
language sql stable security definer set search_path = public as $$
  select round(coalesce((select sum(l.quantite * l.prix) from fac_lignes l join fac_bordereaux b on b.id = l.bordereau_id
                          where l.club = p_club and b.statut = 'envoye' and (p_au is null or b.date is null or b.date <= p_au)), 0)
             - coalesce((select sum(p.montant) from fac_paiements p left join fac_bordereaux b on b.id = p.bordereau_id
                          where p.club = p_club and (p_au is null or b.id is null or b.date is null or b.date <= p_au)), 0), 2);
$$;
create or replace function ag_reste_ag(a ag_clubs) returns numeric
language sql stable security definer set search_path = public as $$
  select ag_reste(a.club, (select g.tresorerie_au from ag_assemblees g where g.id = a.assemblee_id));
$$;

-- À jour de trésorerie ? forcé par le Comité, sinon calcul (pas de club relié : considéré à jour)
create or replace function ag_a_jour(a ag_clubs) returns boolean
language sql stable security definer set search_path = public as $$
  select case a.tresorerie when 'ok' then true when 'non' then false
              else a.club is null or ag_reste_ag(a) <= 0.005 end;
$$;

-- État du mandat : aucun (personne désignée), president (pas de mandat), a_signer, signe (en ligne), depose (fichier)
create or replace function ag_mandat_etat(a ag_clubs) returns text
language sql immutable as $$
  select case when a.rep_type is null then 'aucun' when a.rep_type = 'president' then 'president'
              when a.mandat_signe_le is not null then 'signe' when a.mandat_depose_le is not null then 'depose' else 'a_signer' end;
$$;

-- AG encore modifiable par les clubs (jusqu'à l'heure de l'AG)
create or replace function ag_modifiable(g ag_assemblees) returns boolean
language sql stable as $$ select now() < g.date_ag $$;

-- Ligne d'un club, pour le club et pour le Comité (sans la signature ni le fichier)
create or replace function ag_json(a ag_clubs) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', a.id, 'numero', a.numero, 'nom', a.nom, 'club', a.club, 'club_nom', (select f.nom from fac_clubs f where f.code = a.club),
    'licences', a.licences, 'voix', a.voix, 'dans_export', a.dans_export, 'partenaire_numero', a.partenaire_numero,
    'tresorerie', a.tresorerie, 'reste', case when a.club is not null then ag_reste_ag(a) end, 'a_jour', ag_a_jour(a),
    'president', a.president, 'rep_type', a.rep_type, 'rep_prenom', a.rep_prenom, 'rep_nom', a.rep_nom, 'rep_licence', a.rep_licence,
    'rep_saisi_le', a.rep_saisi_le, 'rep_par_comite', a.rep_par_comite,
    'mandat', ag_mandat_etat(a), 'mandat_signataire', a.mandat_signataire, 'mandat_fait_a', a.mandat_fait_a,
    'mandat_signe_le', a.mandat_signe_le, 'mandat_fichier_nom', a.mandat_fichier_nom, 'mandat_fichier_type', a.mandat_fichier_type,
    'mandat_depose_le', a.mandat_depose_le, 'mandat_par_comite', a.mandat_par_comite,
    'licence_verifiee', a.licence_verifiee, 'licence_verifiee_le', a.licence_verifiee_le);
$$;

create or replace function ag_info(g ag_assemblees) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', g.id, 'titre', g.titre, 'date_ag', g.date_ag,
    'date_locale', to_char(g.date_ag at time zone 'Europe/Paris', 'YYYY-MM-DD"T"HH24:MI'),
    'lieu', g.lieu, 'adresse', g.adresse, 'ville', g.ville, 'visible_clubs', g.visible_clubs,
    'voix_source', g.voix_source, 'voix_definitives', g.voix_definitives, 'voix_total_export', g.voix_total_export, 'tresorerie_au', g.tresorerie_au,
    'modifiable', ag_modifiable(g));
$$;

-- Contrôle et enregistrement de la désignation (club ou Comité)
-- p : {president, rep_type: 'president' | 'representant', rep_prenom, rep_nom, rep_licence}
create or replace function ag_designer(p_id bigint, p jsonb, p_comite boolean) returns void
language plpgsql security definer set search_path = public as $$
declare a ag_clubs; t text := p->>'rep_type'; pre text := nullif(trim(p->>'rep_prenom'), ''); nm text := nullif(trim(p->>'rep_nom'), '');
        lic text := nullif(regexp_replace(coalesce(p->>'rep_licence', ''), '\D', '', 'g'), ''); pres text := nullif(trim(p->>'president'), '');
        change boolean;
begin
  select * into a from ag_clubs where id = p_id;
  if a.id is null then raise exception 'Club inconnu'; end if;
  if t is null then   -- effacer la désignation
    update ag_clubs set rep_type = null, rep_prenom = null, rep_nom = null, rep_licence = null, rep_saisi_le = null, rep_par_comite = false,
      mandat_signataire = null, mandat_fait_a = null, mandat_signature = null, mandat_signe_le = null, mandat_fichier = null,
      mandat_fichier_nom = null, mandat_fichier_type = null, mandat_depose_le = null, mandat_par_comite = false,
      licence_verifiee = false, licence_verifiee_le = null, president = coalesce(pres, president) where id = p_id;
    return;
  end if;
  if t not in ('president', 'representant') then raise exception 'Choix inconnu'; end if;
  if pres is null then raise exception 'Indiquez le prénom et le nom du président (ou de la présidente) du club.'; end if;
  if pre is null or nm is null then raise exception 'Indiquez le prénom et le nom de la personne qui représentera le club.'; end if;
  if lic is null or length(lic) < 5 or length(lic) > 9 then raise exception 'Indiquez le n° de licence de la personne qui représentera le club (chiffres seulement).'; end if;
  -- Changement de personne (ou de président signataire) : le mandat et la vérification de licence sont à refaire
  change := a.rep_type is distinct from t or lower(coalesce(a.rep_prenom, '')) <> lower(pre) or lower(coalesce(a.rep_nom, '')) <> lower(nm)
            or coalesce(a.rep_licence, '') <> lic or (t = 'representant' and lower(coalesce(a.president, '')) <> lower(pres));
  update ag_clubs set president = pres, rep_type = t, rep_prenom = pre, rep_nom = upper(nm), rep_licence = lic,
    rep_saisi_le = now(), rep_par_comite = p_comite where id = p_id;
  if change then
    update ag_clubs set mandat_signataire = null, mandat_fait_a = null, mandat_signature = null, mandat_signe_le = null, mandat_fichier = null,
      mandat_fichier_nom = null, mandat_fichier_type = null, mandat_depose_le = null, mandat_par_comite = false,
      licence_verifiee = false, licence_verifiee_le = null where id = p_id;
  end if;
end $$;

-- Dépôt d'un mandat imprimé et signé (photo ou PDF, 5 Mo au plus)
create or replace function ag_poser_fichier(p_id bigint, p_nom text, p_type text, p_data text, p_comite boolean) returns void
language plpgsql security definer set search_path = public as $$
declare b bytea;
begin
  if (select rep_type from ag_clubs where id = p_id) is distinct from 'representant' then raise exception 'Désignez d''abord le représentant du club.'; end if;
  if coalesce(p_type, '') not in ('application/pdf', 'image/jpeg', 'image/png') then raise exception 'Format accepté : PDF, JPEG ou PNG.'; end if;
  b := decode(p_data, 'base64');
  if length(b) > 5 * 1024 * 1024 then raise exception 'Fichier trop lourd (5 Mo au plus).'; end if;
  update ag_clubs set mandat_fichier = b, mandat_fichier_nom = left(coalesce(nullif(trim(p_nom), ''), 'mandat'), 120), mandat_fichier_type = p_type,
    mandat_depose_le = now(), mandat_par_comite = p_comite, mandat_signature = null, mandat_signe_le = null, mandat_signataire = null, mandat_fait_a = null
  where id = p_id;
end $$;

-- =====================================================================
-- Club (espace club du Comité)
-- =====================================================================
-- Ligne du club dans l'AG visible ; null si pas d'AG visible ou club absent de la liste
create or replace function ag_ligne_club(p_jeton text, p_ecrit boolean) returns ag_clubs
language plpgsql security definer set search_path = public as $$
declare c text := case when p_ecrit then ecl_club_ecrit(p_jeton) else ecl_club(p_jeton) end; g ag_assemblees := ag_courante(); a ag_clubs;
begin
  if g.id is null or not g.visible_clubs then return null; end if;
  perform ag_lier(g.id);
  select * into a from ag_clubs where assemblee_id = g.id and club = c and partenaire_numero is null order by voix desc limit 1;
  return a;
end $$;

create or replace function ag_club_get(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a ag_clubs := ag_ligne_club(p_jeton, false); g ag_assemblees := ag_courante();
begin
  if a.id is null then return null; end if;
  return jsonb_build_object('ag', ag_info(g),
    'club', ag_json(a) || jsonb_build_object('mandat_signature', a.mandat_signature,
              'adresse', (select f.adresse from fac_clubs f where f.code = a.club)),
    'jeunes', (select coalesce(jsonb_agg(jsonb_build_object('numero', j.numero, 'nom', j.nom, 'voix', j.voix) order by j.nom), '[]')
                 from ag_clubs j where j.assemblee_id = g.id and ecl_num(j.partenaire_numero) = ecl_num(a.numero)),
    'nb_clubs', (select count(*) from ag_clubs where assemblee_id = g.id and dans_export),
    'total_voix', (select coalesce(sum(voix), 0) from ag_clubs where assemblee_id = g.id and dans_export));
end $$;

create or replace function ag_club_designer(p_jeton text, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare a ag_clubs := ag_ligne_club(p_jeton, true);
begin
  if a.id is null then raise exception 'Pas d''Assemblée Générale en cours pour votre club.'; end if;
  if not ag_modifiable(ag_courante()) then raise exception 'L''Assemblée Générale a commencé : la désignation ne peut plus être modifiée en ligne.'; end if;
  perform ag_designer(a.id, p, false);
end $$;

-- Signature du mandat en ligne par le président (signature dessinée au doigt ou à la souris)
create or replace function ag_club_signer(p_jeton text, p_signataire text, p_fait_a text, p_signature text) returns void
language plpgsql security definer set search_path = public as $$
declare a ag_clubs := ag_ligne_club(p_jeton, true);
begin
  if a.id is null then raise exception 'Pas d''Assemblée Générale en cours pour votre club.'; end if;
  if not ag_modifiable(ag_courante()) then raise exception 'L''Assemblée Générale a commencé : le mandat ne peut plus être signé en ligne.'; end if;
  if a.rep_type is distinct from 'representant' then raise exception 'Désignez d''abord le représentant du club.'; end if;
  if coalesce(trim(p_signataire), '') = '' then raise exception 'Indiquez le nom du signataire.'; end if;
  if coalesce(trim(p_fait_a), '') = '' then raise exception 'Indiquez la ville (« Fait à »).'; end if;
  if p_signature is null or p_signature not like 'data:image/png;base64,%' or length(p_signature) > 600000 then raise exception 'Signature invalide : recommencez.'; end if;
  update ag_clubs set mandat_signataire = trim(p_signataire), mandat_fait_a = trim(p_fait_a), mandat_signature = p_signature, mandat_signe_le = now(),
    mandat_fichier = null, mandat_fichier_nom = null, mandat_fichier_type = null, mandat_depose_le = null, mandat_par_comite = false
  where id = a.id;
end $$;

create or replace function ag_club_deposer(p_jeton text, p_nom text, p_type text, p_data text) returns void
language plpgsql security definer set search_path = public as $$
declare a ag_clubs := ag_ligne_club(p_jeton, true);
begin
  if a.id is null then raise exception 'Pas d''Assemblée Générale en cours pour votre club.'; end if;
  if not ag_modifiable(ag_courante()) then raise exception 'L''Assemblée Générale a commencé : apportez le mandat signé le jour de l''AG.'; end if;
  perform ag_poser_fichier(a.id, p_nom, p_type, p_data, false);
end $$;

create or replace function ag_club_retirer_mandat(p_jeton text) returns void
language plpgsql security definer set search_path = public as $$
declare a ag_clubs := ag_ligne_club(p_jeton, true);
begin
  if a.id is null then raise exception 'Pas d''Assemblée Générale en cours pour votre club.'; end if;
  if not ag_modifiable(ag_courante()) then raise exception 'L''Assemblée Générale a commencé.'; end if;
  update ag_clubs set mandat_signataire = null, mandat_fait_a = null, mandat_signature = null, mandat_signe_le = null, mandat_fichier = null,
    mandat_fichier_nom = null, mandat_fichier_type = null, mandat_depose_le = null, mandat_par_comite = false where id = a.id;
end $$;

create or replace function ag_club_fichier(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a ag_clubs := ag_ligne_club(p_jeton, false);
begin
  if a.id is null or a.mandat_fichier is null then return null; end if;
  return jsonb_build_object('nom', a.mandat_fichier_nom, 'type', a.mandat_fichier_type, 'data', encode(a.mandat_fichier, 'base64'));
end $$;

-- =====================================================================
-- Comité
-- =====================================================================
create or replace function ag_admin_get(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g ag_assemblees := ag_courante();
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if g.id is not null then perform ag_lier(g.id); end if;
  return jsonb_build_object(
    'ag', case when g.id is not null then ag_info(g) end,
    'clubs', (select coalesce(jsonb_agg(ag_json(a) order by a.nom), '[]') from ag_clubs a where a.assemblee_id = g.id),
    'fac_clubs', (select coalesce(jsonb_agg(jsonb_build_object('code', f.code, 'nom', f.nom, 'numero', f.numero) order by f.nom), '[]') from fac_clubs f where f.actif),
    'archives', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'titre', x.titre, 'date_ag', x.date_ag) order by x.date_ag desc), '[]')
                   from ag_assemblees x where x.archivee));
end $$;

-- Création ou modification de l'AG. p : {id?, titre, date:'YYYY-MM-DDTHH:MI' (heure de Paris), lieu, adresse, ville, visible_clubs, tresorerie_au:'YYYY-MM-DD'}
create or replace function ag_admin_save(pwd text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare i bigint := nullif(p->>'id', '')::bigint; d timestamptz;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if coalesce(trim(p->>'titre'), '') = '' then raise exception 'Titre obligatoire'; end if;
  if coalesce(p->>'date', '') = '' then raise exception 'Date et heure obligatoires'; end if;
  d := (p->>'date')::timestamp at time zone 'Europe/Paris';
  if i is null then
    insert into ag_assemblees (titre, date_ag, lieu, adresse, ville, visible_clubs, tresorerie_au)
    values (trim(p->>'titre'), d, nullif(trim(p->>'lieu'), ''), nullif(trim(p->>'adresse'), ''), nullif(trim(p->>'ville'), ''), coalesce((p->>'visible_clubs')::boolean, false),
            nullif(p->>'tresorerie_au', '')::date)
    returning id into i;
  else
    update ag_assemblees set titre = trim(p->>'titre'), date_ag = d, lieu = nullif(trim(p->>'lieu'), ''), adresse = nullif(trim(p->>'adresse'), ''),
      ville = nullif(trim(p->>'ville'), ''), visible_clubs = coalesce((p->>'visible_clubs')::boolean, visible_clubs),
      tresorerie_au = nullif(p->>'tresorerie_au', '')::date where id = i;
  end if;
  return i;
end $$;

create or replace function ag_admin_visible(pwd text, p_id bigint, p_visible boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update ag_assemblees set visible_clubs = p_visible where id = p_id;
end $$;

-- Import de l'export fédéral « Nombre de voix par club ».
-- p_clubs : [{numero, nom, licences, voix}] ; les clubs déjà présents gardent leur représentant et leur mandat.
-- Un club absent de l'export : supprimé s'il n'a rien de saisi, sinon marqué « absent de l'export » (voix à 0).
create or replace function ag_admin_import(pwd text, p_id bigint, p_source text, p_definitives boolean, p_total int, p_clubs jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare x jsonb; n int := 0; nums text[] := '{}';
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if not exists (select 1 from ag_assemblees where id = p_id) then raise exception 'AG inconnue'; end if;
  if jsonb_array_length(coalesce(p_clubs, '[]')) = 0 then raise exception 'Aucun club à importer.'; end if;
  for x in select * from jsonb_array_elements(p_clubs) loop
    if ecl_num(x->>'numero') is null or coalesce(trim(x->>'nom'), '') = '' then raise exception 'Ligne incomplète : %', x::text; end if;
    nums := nums || ecl_num(x->>'numero');
    update ag_clubs set licences = coalesce((x->>'licences')::int, 0), voix = coalesce((x->>'voix')::int, 0), dans_export = true
     where assemblee_id = p_id and ecl_num(numero) = ecl_num(x->>'numero');
    if not found then
      insert into ag_clubs (assemblee_id, numero, nom, licences, voix, partenaire_numero)
      values (p_id, lpad(ecl_num(x->>'numero'), 7, '0'), trim(x->>'nom'), coalesce((x->>'licences')::int, 0), coalesce((x->>'voix')::int, 0),
              -- club jeune : même club partenaire que dans une AG précédente
              (select o.partenaire_numero from ag_clubs o where ecl_num(o.numero) = ecl_num(x->>'numero') and o.partenaire_numero is not null order by o.id desc limit 1));
    end if;
    n := n + 1;
  end loop;
  delete from ag_clubs a where a.assemblee_id = p_id and not ecl_num(a.numero) = any(nums) and a.rep_type is null and a.president is null;
  update ag_clubs a set dans_export = false, voix = 0, licences = 0 where a.assemblee_id = p_id and not ecl_num(a.numero) = any(nums);
  update ag_assemblees set voix_source = nullif(trim(p_source), ''), voix_definitives = coalesce(p_definitives, false), voix_total_export = p_total where id = p_id;
  perform ag_lier(p_id);
  return n;
end $$;

-- Modification d'une ligne par le Comité. p : {partenaire_numero?, tresorerie?, licence_verifiee?, supprimer?, designation?: {…comme le club}}
create or replace function ag_admin_club(pwd text, p_id bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if coalesce((p->>'supprimer')::boolean, false) then delete from ag_clubs where id = p_id; return; end if;
  if p ? 'partenaire_numero' then update ag_clubs set partenaire_numero = nullif(ecl_num(p->>'partenaire_numero'), '') where id = p_id;
    update ag_clubs set partenaire_numero = lpad(partenaire_numero, 7, '0') where id = p_id and partenaire_numero is not null; end if;
  if p ? 'tresorerie' then update ag_clubs set tresorerie = p->>'tresorerie' where id = p_id; end if;
  if p ? 'licence_verifiee' then
    update ag_clubs set licence_verifiee = (p->>'licence_verifiee')::boolean,
      licence_verifiee_le = case when (p->>'licence_verifiee')::boolean then now() end where id = p_id;
  end if;
  if p ? 'designation' then perform ag_designer(p_id, p->'designation', true); end if;
end $$;

create or replace function ag_admin_deposer(pwd text, p_id bigint, p_nom text, p_type text, p_data text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  perform ag_poser_fichier(p_id, p_nom, p_type, p_data, true);
end $$;

create or replace function ag_admin_retirer_mandat(pwd text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update ag_clubs set mandat_signataire = null, mandat_fait_a = null, mandat_signature = null, mandat_signe_le = null, mandat_fichier = null,
    mandat_fichier_nom = null, mandat_fichier_type = null, mandat_depose_le = null, mandat_par_comite = false where id = p_id;
end $$;

-- Mandat d'un club (signature ou fichier), pour le voir ou le télécharger
create or replace function ag_admin_mandat(pwd text, p_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a ag_clubs;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select * into a from ag_clubs where id = p_id;
  return jsonb_build_object('signature', a.mandat_signature,
    'adresse', (select f.adresse from fac_clubs f where f.code = a.club),
    'fichier', case when a.mandat_fichier is not null then jsonb_build_object('nom', a.mandat_fichier_nom, 'type', a.mandat_fichier_type,
               'data', encode(a.mandat_fichier, 'base64')) end);
end $$;

-- =====================================================================
-- AG financière du 25 janvier 2027 : voix provisoires (export fédéral du 16/12/2026, 20 clubs, 140 voix)
-- Créée une seule fois, carte cachée aux clubs (« Ouvrir la carte aux clubs » dans l'onglet AG).
-- =====================================================================
do $$
declare i bigint;
begin
  if exists (select 1 from ag_assemblees) then return; end if;
  insert into ag_assemblees (titre, date_ag, lieu, adresse, ville, visible_clubs, voix_source, voix_definitives, voix_total_export)
  values ('Assemblée Générale Financière – Exercice 2026', '2027-01-25 20:30'::timestamp at time zone 'Europe/Paris',
          'Salle André Lanza – Complexe sportif Christophe Dominici', '1089 avenue des Senes, 83210 Solliès-Pont', 'Solliès-Pont',
          false, 'export fédéral du 16/12/2026', false, 140)
  returning id into i;
  insert into ag_clubs (assemblee_id, numero, nom, licences, voix, partenaire_numero) values
    (i, '0833304', 'GSD du Var de Volley-Ball', 24, 2, null),
    (i, '0833308', 'Six-Fours Beach Volley', 66, 4, null),
    (i, '0833309', 'Sud Sainte-Baume Volley Club', 161, 9, null),
    (i, '0833310', 'Volley Club Méditerranée', 250, 11, null),
    (i, '0833315', 'Mourillon Volley Asso (MVA)', 0, 0, null),
    (i, '0833350', 'Volley Pradétan Gardéen', 407, 14, null),
    (i, '0833351', 'Vidauban Volley-Ball', 199, 9, null),
    (i, '0833352', 'Rocbaron Club Volley-Ball – RCVB', 39, 3, null),
    (i, '0833353', 'Volley Club de Saint-Maximin', 18, 2, null),
    (i, '0833356', 'Volley Club Seynois', 114, 7, null),
    (i, '0834743', 'Le Luc Volley-Ball', 117, 7, null),
    (i, '0835359', 'CJ AS Lycée Costebelle', 0, 0, '0839914'),
    (i, '0836296', 'Draguignan Union Club Var VB', 237, 10, null),
    (i, '0836446', 'Sainte-Maxime Cogolin Volley', 288, 11, null),
    (i, '0836712', 'Club Sportif Brignolais', 60, 4, null),
    (i, '0837251', 'Volley-Ball Ollioulais', 239, 10, null),
    (i, '0837903', 'Union Athlétique Valettoise', 232, 10, null),
    (i, '0837939', 'ES Canton des Solliès', 0, 0, null),
    (i, '0839557', 'Fréjus Var Volley', 317, 12, null),
    (i, '0839914', 'Volley Club Hyères / Pierrefeu La Londe', 497, 15, null);
  perform ag_lier(i);
end $$;
-- AG du 25/01/2027 : bordereaux pris en compte jusqu'à la date de la convocation (25/12/2026)
update ag_assemblees set tresorerie_au = '2026-12-25' where tresorerie_au is null and date_ag = '2027-01-25 20:30'::timestamp at time zone 'Europe/Paris';

-- =====================================================================
-- Droits : seules les fonctions appelées par les pages sont ouvertes
-- =====================================================================
revoke execute on function ag_courante(), ag_lier(bigint), ag_reste(text, date), ag_reste_ag(ag_clubs), ag_a_jour(ag_clubs), ag_mandat_etat(ag_clubs), ag_modifiable(ag_assemblees),
  ag_json(ag_clubs), ag_info(ag_assemblees), ag_designer(bigint, jsonb, boolean), ag_poser_fichier(bigint, text, text, text, boolean),
  ag_ligne_club(text, boolean) from public, anon, authenticated;
grant execute on function
  ag_club_get(text), ag_club_designer(text, jsonb), ag_club_signer(text, text, text, text), ag_club_deposer(text, text, text, text),
  ag_club_retirer_mandat(text), ag_club_fichier(text),
  ag_admin_get(text), ag_admin_save(text, jsonb), ag_admin_visible(text, bigint, boolean), ag_admin_import(text, bigint, text, boolean, int, jsonb),
  ag_admin_club(text, bigint, jsonb), ag_admin_deposer(text, bigint, text, text, text), ag_admin_retirer_mandat(text, bigint), ag_admin_mandat(text, bigint)
  to anon, authenticated;
