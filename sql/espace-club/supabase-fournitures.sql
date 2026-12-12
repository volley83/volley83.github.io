-- =====================================================================
-- Espace club du Comité : commande de fournitures (12/12/2026)
-- Les clubs indiquent les quantités voulues (adhésif de traçage, ballons de baudruche, sifflets…) ;
-- le Comité valide selon ses disponibilités → lignes ajoutées au bordereau brouillon le plus récent de la saison.
-- À lancer après sql/facturation/supabase-facturation.sql, sql/espace-club/supabase-espace-club.sql
-- et sql/espace-club/supabase-modifications.sql (file des mails automatiques). Relançable sans risque.
-- =====================================================================

create table if not exists four_produits (
  id           bigint generated always as identity primary key,
  cle          text unique,                     -- produits créés par ce script (adhesif_blanc…)
  nom          text not null,                   -- nom affiché aux clubs
  description  text,
  prix         numeric(10,2) not null default 0,
  prix_barre   numeric(10,2),                   -- ancien prix affiché barré (déstockage)
  unite        text,                            -- rouleau, ballon, sifflet…
  article_id   bigint references fac_articles(id) on delete set null,   -- article de facturation (code comptable, désignation de la facture)
  stock        int check (stock is null or stock >= 0),                 -- vide = pas de limite ; sinon diminué à chaque validation
  limite_dispo boolean not null default false,  -- mention « dans la limite des disponibilités »
  actif        boolean not null default true,
  ordre        int not null default 0
);

create table if not exists four_commandes (
  id           bigint generated always as identity primary key,
  club         text not null references fac_clubs(code) on update cascade,
  saison       text not null,
  statut       text not null default 'attente' check (statut in ('attente', 'validee', 'refusee', 'annulee')),
  commentaire  text,                            -- précision du club
  reponse      text,                            -- message du Comité au club
  created_at   timestamptz not null default now(),
  decide_le    timestamptz,
  bordereau_id bigint references fac_bordereaux(id) on delete set null,
  remise_le    date                             -- fournitures remises au club
);
create index if not exists four_commandes_club on four_commandes(club, created_at desc);

create table if not exists four_lignes (
  id           bigint generated always as identity primary key,
  commande_id  bigint not null references four_commandes(id) on delete cascade,
  produit_id   bigint references four_produits(id) on delete set null,
  nom          text not null,
  prix         numeric(10,2) not null,
  unite        text,
  quantite     int not null check (quantite > 0),
  accordee     int check (accordee is null or accordee >= 0)   -- quantité validée par le Comité
);
create index if not exists four_lignes_cmd on four_lignes(commande_id);

alter table four_produits enable row level security;
alter table four_commandes enable row level security;
alter table four_lignes enable row level security;

-- ---------- Produits de départ (une seule fois chacun) ----------
do $$
declare a_bl bigint; a_bu bigint; a_ba bigint; a_si bigint;
begin
  select id into a_bl from fac_articles where designation ilike 'ADHÉSIF BLANC%TRAÇAGE%' order by actif desc, id limit 1;
  select id into a_bu from fac_articles where designation ilike 'ADHÉSIF BLEU%TRAÇAGE%' order by actif desc, id limit 1;

  select id into a_ba from fac_articles where designation ilike 'BALLONS DE BAUDRUCHE%' order by id limit 1;
  if a_ba is null and not exists (select 1 from four_produits where cle = 'ballons') then
    insert into fac_articles (code_compta, designation, prix, unite, categorie, ordre)
    values ('708800', 'BALLONS DE BAUDRUCHE (0,20 € / BALLON)', 0.20, 'ballon', 'Divers', 173) returning id into a_ba;
  end if;
  select id into a_si from fac_articles where designation ilike 'SIFFLET POIRE%' order by id limit 1;
  if a_si is null and not exists (select 1 from four_produits where cle = 'sifflet_poire') then
    insert into fac_articles (code_compta, designation, prix, unite, categorie, ordre)
    values ('708800', 'SIFFLET POIRE – DÉSTOCKAGE (8 € / SIFFLET)', 8, 'sifflet', 'Divers', 174) returning id into a_si;
  end if;

  insert into four_produits (cle, nom, description, prix, prix_barre, unite, article_id, limite_dispo, ordre) values
    ('adhesif_blanc', 'Adhésif blanc pour traçage de terrain', null,
       coalesce((select prix from fac_articles where id = a_bl), 4), null, 'rouleau', a_bl, false, 10),
    ('adhesif_bleu', 'Adhésif bleu pour traçage de terrain', null,
       coalesce((select prix from fac_articles where id = a_bu), 5), null, 'rouleau', a_bu, false, 20),
    ('ballons', 'Ballons de baudruche', null, 0.20, null, 'ballon', a_ba, false, 30),
    ('sifflet_poire', 'Sifflet poire', 'Déstockage : petite quantité disponible.', 8, 15.90, 'sifflet', a_si, true, 40)
  on conflict (cle) do nothing;
end $$;

-- ---------- Outils ----------
create or replace function four_saison() returns text
language sql stable as $$
  select case when extract(month from current_date) >= 8
              then extract(year from current_date)::int || '-' || (extract(year from current_date)::int + 1)
              else (extract(year from current_date)::int - 1) || '-' || extract(year from current_date)::int end;
$$;

create or replace function four_eur(n numeric) returns text
language sql immutable as $$ select replace(to_char(coalesce(n, 0), 'FM999990.00'), '.', ',') || ' €' $$;

-- Mail automatique (file mail_file du script des demandes de modification) ; sans effet si elle n'existe pas
create or replace function four_mail(p_a text, p_sujet text, p_texte text) returns void
language plpgsql security definer set search_path = public as $$
declare t text := p_texte || E'\n\nSportivement,\n\nComité du Var de Volley-Ball\nhttps://volley83.fr\n\n(Mail envoyé automatiquement par le site du Comité.)';
begin
  if coalesce(trim(p_a), '') = '' or to_regclass('public.mail_file') is null or to_regprocedure('mod_html(text)') is null then return; end if;
  execute 'insert into mail_file (a, sujet, texte, html) values ($1, $2, $3, mod_html($3))' using trim(p_a), p_sujet, t;
end $$;

-- Détail d'une commande (texte des mails) : « - 3 × Adhésif blanc… (4,00 € / rouleau) = 12,00 € »
create or replace function four_detail(p_id bigint, p_accorde boolean) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(string_agg('- ' || q || ' × ' || nom || ' (' || four_eur(prix) || coalesce(' / ' || unite, '') || ') = ' || four_eur(q * prix), E'\n' order by id), '')
    || E'\nTotal : ' || four_eur(coalesce(sum(q * prix), 0))
    from (select id, nom, prix, unite, case when p_accorde then coalesce(accordee, 0) else quantite end q
            from four_lignes where commande_id = p_id) l
   where q > 0;
$$;

create or replace function four_commande_json(c four_commandes) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', c.id, 'club', c.club, 'club_nom', (select nom from fac_clubs where code = c.club),
    'saison', c.saison, 'statut', c.statut, 'commentaire', c.commentaire, 'reponse', c.reponse,
    'created_at', c.created_at, 'decide_le', c.decide_le, 'remise_le', c.remise_le,
    'bordereau', (select jsonb_build_object('id', b.id, 'numero', b.numero, 'statut', b.statut) from fac_bordereaux b where b.id = c.bordereau_id),
    'lignes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'produit_id', l.produit_id, 'nom', l.nom, 'prix', l.prix, 'unite', l.unite,
                 'quantite', l.quantite, 'accordee', l.accordee) order by l.id), '[]') from four_lignes l where l.commande_id = c.id));
$$;

create or replace function four_produit_json(p four_produits, p_admin boolean) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', p.id, 'nom', p.nom, 'description', p.description, 'prix', p.prix, 'prix_barre', p.prix_barre,
    'unite', p.unite, 'limite_dispo', p.limite_dispo, 'epuise', p.stock is not null and p.stock <= 0)
    || case when p_admin then jsonb_build_object('stock', p.stock, 'actif', p.actif, 'ordre', p.ordre, 'article_id', p.article_id, 'cle', p.cle,
         'article', (select jsonb_build_object('designation', a.designation, 'code_compta', a.code_compta) from fac_articles a where a.id = p.article_id))
       else '{}'::jsonb end;
$$;

-- =====================================================================
-- Club (jeton de l'espace club ; aperçu Comité en lecture seule)
-- =====================================================================
create or replace function four_club_get(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club(p_jeton);
begin
  return jsonb_build_object(
    'produits', (select coalesce(jsonb_agg(four_produit_json(p, false) order by p.ordre, p.nom), '[]') from four_produits p where p.actif),
    'commandes', (select coalesce(jsonb_agg(four_commande_json(k) order by k.created_at desc), '[]') from four_commandes k
                   where k.club = c and (k.statut = 'attente' or k.created_at > now() - interval '12 months')));
end $$;

create or replace function four_club_commander(p_jeton text, p_lignes jsonb, p_commentaire text) returns bigint
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton); cid bigint; x jsonb; p four_produits; q int; n int := 0; f fac_clubs;
begin
  if (select count(*) from four_commandes where club = c and created_at > now() - interval '1 day') >= 10 then
    raise exception 'Trop de demandes aujourd''hui : contactez le Comité.';
  end if;
  insert into four_commandes (club, saison, commentaire) values (c, four_saison(), nullif(left(trim(coalesce(p_commentaire, '')), 1000), '')) returning id into cid;
  for x in select * from jsonb_array_elements(coalesce(p_lignes, '[]')) loop
    q := floor(coalesce((x->>'quantite')::numeric, 0));
    if q <= 0 then continue; end if;
    if q > 10000 then raise exception 'Quantité trop grande'; end if;
    select * into p from four_produits where id = (x->>'produit_id')::bigint and actif;
    if p.id is null then raise exception 'Article indisponible : rechargez la page.'; end if;
    if p.stock is not null and p.stock <= 0 then raise exception '« % » est épuisé.', p.nom; end if;
    if exists (select 1 from four_lignes where commande_id = cid and produit_id = p.id) then
      update four_lignes set quantite = quantite + q where commande_id = cid and produit_id = p.id;
    else
      insert into four_lignes (commande_id, produit_id, nom, prix, unite, quantite) values (cid, p.id, p.nom, p.prix, p.unite, q);
    end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'Indiquez au moins une quantité.'; end if;

  select * into f from fac_clubs where code = c;
  perform four_mail('volley83@gmail.com', 'Demande de fournitures – ' || f.nom,
    'Nouvelle demande de fournitures de ' || f.nom || E' :\n\n' || four_detail(cid, false)
    || coalesce(E'\n\nPrécision du club : ' || (select commentaire from four_commandes where id = cid), '')
    || E'\n\nÀ valider dans l''Espace Comité : https://volley83.fr/espace-club/#comite/fournitures');
  return cid;
end $$;

create or replace function four_club_annuler(p_jeton text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare c text := ecl_club_ecrit(p_jeton);
begin
  update four_commandes set statut = 'annulee', decide_le = now() where id = p_id and club = c and statut = 'attente';
  if not found then raise exception 'Cette demande a déjà été traitée par le Comité.'; end if;
end $$;

-- =====================================================================
-- Comité (mot de passe commun)
-- =====================================================================
create or replace function four_admin_get(pwd text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return jsonb_build_object(
    'saison', four_saison(),
    'produits', (select coalesce(jsonb_agg(four_produit_json(p, true) order by p.actif desc, p.ordre, p.nom), '[]') from four_produits p),
    'commandes', (select coalesce(jsonb_agg(four_commande_json(k) order by k.created_at desc), '[]') from four_commandes k
                   where k.saison = four_saison() or k.statut = 'attente' or (k.statut = 'validee' and k.remise_le is null)),
    'articles', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'designation', a.designation, 'prix', a.prix, 'code_compta', a.code_compta, 'categorie', a.categorie)
                   order by a.categorie, a.ordre, a.designation), '[]') from fac_articles a where a.actif and a.cle is null));
end $$;

create or replace function four_admin_compte(pwd text) returns int
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  return (select count(*) from four_commandes where statut = 'attente');
end $$;

-- Ajout / modification d'un produit ; p.supprimer = true : supprimé s'il n'a jamais été commandé, sinon retiré de la liste des clubs
-- p.article_id = 'nouveau' : article de facturation créé (708800, Divers), code comptable modifiable dans Facturation › Articles
create or replace function four_admin_produit(pwd text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare pid bigint := nullif(p->>'id', '')::bigint; aid bigint; pr numeric; nm text := trim(coalesce(p->>'nom', ''));
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  if coalesce((p->>'supprimer')::boolean, false) then
    if exists (select 1 from four_lignes where produit_id = pid) then update four_produits set actif = false where id = pid;
    else delete from four_produits where id = pid; end if;
    return pid;
  end if;
  if nm = '' then raise exception 'Nom obligatoire'; end if;
  pr := coalesce(nullif(replace(p->>'prix', ',', '.'), '')::numeric, 0);
  if pr < 0 then raise exception 'Prix incorrect'; end if;
  if p->>'article_id' = 'nouveau' then
    insert into fac_articles (code_compta, designation, prix, unite, categorie, ordre)
    values ('708800', upper(nm) || ' (' || replace(four_eur(pr), ',00 €', ' €') || coalesce(' / ' || upper(nullif(trim(p->>'unite'), '')), '') || ')', pr,
            nullif(trim(p->>'unite'), ''), 'Divers', 180) returning id into aid;
  else aid := nullif(p->>'article_id', '')::bigint; end if;
  if pid is null then
    insert into four_produits (nom, description, prix, prix_barre, unite, article_id, stock, limite_dispo, actif, ordre)
    values (nm, nullif(trim(p->>'description'), ''), pr, nullif(replace(p->>'prix_barre', ',', '.'), '')::numeric, nullif(trim(p->>'unite'), ''), aid,
            nullif(p->>'stock', '')::int, coalesce((p->>'limite_dispo')::boolean, false), coalesce((p->>'actif')::boolean, true),
            coalesce(nullif(p->>'ordre', '')::int, (select coalesce(max(ordre), 0) + 10 from four_produits)))
    returning id into pid;
  else
    update four_produits set nom = nm, description = nullif(trim(p->>'description'), ''), prix = pr,
      prix_barre = nullif(replace(p->>'prix_barre', ',', '.'), '')::numeric, unite = nullif(trim(p->>'unite'), ''), article_id = aid,
      stock = nullif(p->>'stock', '')::int, limite_dispo = coalesce((p->>'limite_dispo')::boolean, false),
      actif = coalesce((p->>'actif')::boolean, true), ordre = coalesce(nullif(p->>'ordre', '')::int, ordre)
    where id = pid;
  end if;
  return pid;
end $$;

-- Décision : 'validee' (quantités accordées : {"<id ligne>": n}) ou 'refusee' ; mail au club
create or replace function four_admin_decider(pwd text, p_id bigint, p_decision text, p_quantites jsonb, p_message text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k four_commandes; f fac_clubs; b fac_bordereaux; l four_lignes; p four_produits; a fac_articles; q int; total int := 0; msg text := nullif(trim(coalesce(p_message, '')), '');
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select * into k from four_commandes where id = p_id for update;
  if k.id is null or k.statut <> 'attente' then raise exception 'Demande déjà traitée ou annulée par le club'; end if;
  select * into f from fac_clubs where code = k.club;

  if p_decision = 'refusee' then
    update four_commandes set statut = 'refusee', reponse = msg, decide_le = now() where id = k.id;
    perform four_mail(f.email, 'Votre demande de fournitures',
      'Bonjour,' || E'\n\n' || 'Votre demande de fournitures du ' || to_char(k.created_at at time zone 'Europe/Paris', 'DD/MM/YYYY')
      || E' n''a pas pu être satisfaite :\n\n' || four_detail(k.id, false) || coalesce(E'\n\n' || msg, '')
      || E'\n\nVotre espace club : https://volley83.fr/espace-club/');
    return jsonb_build_object('statut', 'refusee');
  end if;
  if p_decision <> 'validee' then raise exception 'Décision inconnue'; end if;

  for l in select * from four_lignes where commande_id = k.id order by id loop
    q := greatest(0, floor(coalesce((p_quantites->>(l.id::text))::numeric, l.quantite)));
    if l.produit_id is not null and q > 0 then
      select * into p from four_produits where id = l.produit_id for update;
      if p.stock is not null and q > p.stock then
        raise exception 'Stock insuffisant pour « % » : il en reste %.', p.nom, p.stock;
      end if;
      update four_produits set stock = stock - q where id = p.id and stock is not null;
    end if;
    update four_lignes set accordee = q where id = l.id;
    total := total + q;
  end loop;
  if total = 0 then raise exception 'Aucune quantité accordée : utilisez plutôt « Refuser ».'; end if;

  -- Bordereau brouillon le plus récent de la saison (créé s'il n'y en a pas), comme pour les formations
  select * into b from fac_bordereaux where saison = k.saison and statut = 'brouillon' order by numero desc limit 1;
  if b.id is null then
    insert into fac_bordereaux (saison, numero, date) values (k.saison, (select coalesce(max(numero), 0) + 1 from fac_bordereaux where saison = k.saison), current_date)
    returning * into b;
  end if;
  for l in select * from four_lignes where commande_id = k.id and accordee > 0 order by id loop
    a := null;
    select ar.* into a from fac_articles ar join four_produits pp on pp.article_id = ar.id where pp.id = l.produit_id;
    insert into fac_lignes (bordereau_id, club, article_id, date_ligne, code_compta, designation, precisions, quantite, prix, source, ordre)
    values (b.id, k.club, a.id, current_date, a.code_compta, coalesce(a.designation, upper(l.nom)),
            'Commande de fournitures du ' || to_char(k.created_at at time zone 'Europe/Paris', 'DD/MM/YYYY'), l.accordee, l.prix, 'fourniture:' || l.id, 600);
  end loop;
  update four_commandes set statut = 'validee', reponse = msg, decide_le = now(), bordereau_id = b.id where id = k.id;

  perform four_mail(f.email, 'Votre demande de fournitures est validée',
    'Bonjour,' || E'\n\n' || 'Votre demande de fournitures du ' || to_char(k.created_at at time zone 'Europe/Paris', 'DD/MM/YYYY') || E' est validée :\n\n'
    || four_detail(k.id, true)
    || case when exists (select 1 from four_lignes where commande_id = k.id and accordee < quantite)
            then E'\n\n(Certaines quantités ont été ajustées selon nos disponibilités.)' else '' end
    || coalesce(E'\n\n' || msg, '')
    || E'\n\nCes fournitures seront ajoutées à votre prochain bordereau de facturation.\nVotre espace club : https://volley83.fr/espace-club/');
  return jsonb_build_object('statut', 'validee', 'bordereau', b.numero);
end $$;

-- Annuler une validation (tant que le bordereau est en brouillon) : lignes retirées du bordereau, stock rendu, demande de nouveau « en attente »
create or replace function four_admin_rouvrir(pwd text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare k four_commandes;
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  select * into k from four_commandes where id = p_id for update;
  if k.id is null or k.statut not in ('validee', 'refusee') then raise exception 'Demande introuvable ou pas encore décidée'; end if;
  if k.statut = 'validee' then
    if exists (select 1 from fac_lignes fl join fac_bordereaux fb on fb.id = fl.bordereau_id
                where fl.source in (select 'fourniture:' || id from four_lignes where commande_id = k.id) and fb.statut <> 'brouillon') then
      raise exception 'Le bordereau a déjà été envoyé : corrige directement la facture du club dans la Facturation.';
    end if;
    delete from fac_lignes where source in (select 'fourniture:' || id from four_lignes where commande_id = k.id);
    update four_produits p set stock = p.stock + x.q
      from (select produit_id, sum(accordee) q from four_lignes where commande_id = k.id and accordee > 0 group by produit_id) x
     where p.id = x.produit_id and p.stock is not null;
  end if;
  update four_lignes set accordee = null where commande_id = k.id;
  update four_commandes set statut = 'attente', decide_le = null, bordereau_id = null, reponse = null, remise_le = null where id = k.id;
end $$;

create or replace function four_admin_remise(pwd text, p_id bigint, p_remise boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not ecl_is_admin(pwd) then raise exception 'Accès refusé'; end if;
  update four_commandes set remise_le = case when p_remise then current_date end where id = p_id and statut = 'validee';
end $$;

-- ---------- Droits ----------
revoke execute on function four_saison(), four_eur(numeric), four_mail(text, text, text), four_detail(bigint, boolean),
  four_commande_json(four_commandes), four_produit_json(four_produits, boolean)
  from public, anon, authenticated;
grant execute on function
  four_club_get(text), four_club_commander(text, jsonb, text), four_club_annuler(text, bigint),
  four_admin_get(text), four_admin_compte(text), four_admin_produit(text, jsonb), four_admin_decider(text, bigint, text, jsonb, text),
  four_admin_rouvrir(text, bigint), four_admin_remise(text, bigint, boolean)
to anon;
