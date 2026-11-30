# Notes de travail — site du Comité du Var de Volley-Ball

Ces notes servent à reprendre le projet dans une nouvelle conversation avec Claude. Elles disent comment le site est organisé, ce qui a été décidé, et ce qu'il reste à faire.
**Pour reprendre :** « Reprends le site volley83 à partir du dépôt GitHub volley83/volley83.github.io et de NOTES.md ».

## Organisation générale

- **Hébergement** : GitHub Pages, dépôt `volley83/volley83.github.io` → https://volley83.github.io/
  - Chaque rubrique est **une seule page HTML** (HTML, CSS et JS dans le même fichier), sans étape de compilation.
- **Données** : Supabase, projet `nssdhgpvkdbgdewsnlgl`. Ce projet est partagé avec le TIP.
  - Clé publique : `sb_publishable_…`, déjà présente dans les pages.
  - RLS activée sur toutes les tables. Le site ne lit **jamais** les tables directement : il appelle uniquement des fonctions `security definer` via `/rest/v1/rpc/<fonction>`.
  - Le mot de passe admin (« accès complet ») est dans la table `private_config` (clé `admin_password`). Il est commun au TIP, aux stages et aux championnats, et ne figure dans aucun fichier du dépôt.
  - Clément lance lui-même les scripts SQL : Supabase › SQL Editor › coller › Run. Tous les scripts sont prévus pour être relancés sans risque.
- **Style commun** : bleu marine `#0B2149`, jaune `#F6C21B`, polices Barlow Condensed (titres) et Inter (texte). Tutoiement avec Clément ; le site s'adresse aux familles et aux clubs en vouvoyant.
- **Commits** : auteur `volley83 <volley83@users.noreply.github.com>`. Push direct sur `main`.
- **Autres dépôts** :
  - `volley83/tip2026` : TIP, https://volley83.github.io/tip/
  - `volley83/pitchounvolley` : Pitchoun' Volley. Onglets publics : Classement, Calendrier & inscriptions, Les niveaux de jeu (fiche de chaque couleur), **Règlement** (séparé des niveaux le 30/11 : terrain et matchs, niveau de départ, changer de couleur, Plateau Final ; niveau de départ reformulé : Blanc pour tous, seules exceptions M11 → Jaune et M13 → Bleu au choix de l'éducateur), Historique.
- **But final** : tout regrouper sous www.volley83.fr (Sportsregions aujourd'hui) en fin de saison 2026-2027, avec transfert du domaine.

## Rubrique Stages — `stages/index.html`

- **Vues** :
  - `#stages` : Centre Départemental M11-M13, stages sur convocation ;
  - `#beach` : beach-volley, inscription en ligne ;
  - `#parents` : espace parents ;
  - `#admin` : accès organisateurs, lien en pied de page.
- **Tables** :
  - `stg_stages` : colonne `type` cde/beach/ete, plus `inscription`, `places`, `par_jour`, `contact`, `convocation_url(_m)`, `documents` et `documents_liens`.
  - `stg_enfants` : code personnel de 4 caractères, `docs_recus` valables toute la saison, `sexe`, `licence`, `naissance`.
  - `stg_convocations` : `statut` convoque/attente, `rang_attente`, `reponse`, paiement, `recu_num`, `jours`, `niveau`, `source`.
  - `stg_fiches_connues` : fiches de renseignements déjà fournies avant le site, reconnues par nom et prénom.
- **Connexion des parents** : nom de l'enfant + année de naissance + code. Le code est le même pour tous les stages de la saison.
- **Centre Départemental** :
  - L'admin importe les convoqués en collant depuis Excel, puis envoie les codes avec Mailmeteor (50 mails par jour ; YAMM est limité à 20). Il peut aussi envoyer un mail individuel avec « ✉ Envoyer le code », qui ouvre un brouillon Gmail.
  - « ⏰ Envoyer rappel » (`mailRappel`) : affiché à côté, seulement pour les convoqués encore « Sans réponse ». Brouillon Gmail de relance (objet « RAPPEL – Réponse attendue – … »), qui rappelle l'échéance (« dans N jours », « demain », « aujourd'hui » ou date dépassée), demande de répondre même en cas d'absence (place pour la liste d'attente) et redonne les identifiants. Les frères et sœurs sans réponse à la même adresse sont regroupés. Chaque envoi est enregistré (colonne `stg_convocations.rappels`, fonction `stg_admin_rappel`, script `sql/stages/supabase-rappels.sql`) et affiché en rouge sous la réponse ; le lien devient « Envoyer 2e rappel ». À partir du 2e : objet « DERNIER RAPPEL », dates des rappels précédents citées, et avertissement « sans réponse, l'enfant ne sera plus convoqué sur aucun stage du Centre Départemental ».
  - Il y a une liste d'attente par sexe, que l'admin ordonne et active à la main.
  - L'admin peut produire la liste des convoqués en PDF ou en image, et la liste des présents avec les absents en rouge.
- **Beach (inscription en ligne)** : fonction `stg_inscrire(p jsonb)`.
  - Places vérifiées jour par jour ; si un jour est complet, l'inscription part en liste d'attente. Il n'y a qu'une liste d'attente, filles et garçons mélangés.
  - Le code n'est affiché qu'à un **nouvel** enfant. Un enfant déjà connu garde son code, qui n'est jamais réaffiché.
  - L'inscription est **validée** si la fiche de renseignements est reçue **ou** si au moins le tarif d'une journée est payé.
  - Protection : champ leurre anti-robot et limite de 40 inscriptions par heure.
- **Reçus PDF** (jsPDF) :
  - disponibles seulement **après** le stage ;
  - jamais pour le mode de paiement « Autre (sans reçu) » ;
  - numéro attribué une seule fois.
- **Données personnelles** : supprimées en fin de saison avec `stg_admin_purge`. Les listes d'enfants (scripts d'import) ne sont **pas** dans le dépôt.

## Rubrique Championnats — `championnats/index.html`

- **Championnats fédéraux** :
  - Ils sont récupérés de ffvbbeach.org par `scripts/ffvb.py`, via le workflow `.github/workflows/ffvb.yml` : toutes les 2 h, et toutes les heures de 11 h à 22 h le week-end.
  - Le workflow écrit `championnats/data/ffvb.json` et les agendas `.ics` dans `championnats/data/ics/`.
  - Onglets : Jeunes, Seniors, Compet'Lib, Coupe de France.
  - Catégories exclues : M4M, MFM, C4M, CFM, O11, O13, PIT, et les poules de qualification régionale.
- **Règles d'affichage décidées** :
  - pas de médailles en 1re phase ;
  - équipes mises en avant par la FFVB en gras ;
  - classement et résultats à gauche, « À venir » à droite ;
  - noms complets des clubs ;
  - pas de lien FDME.
- **Compétitions OPEN** (tables `chp_*`) :
  - M15/M18 4x4 avec classement, et tournois OPEN 2x2/4x4 sans classement ;
  - inscription en ligne des équipes, close le jeudi précédent à 12 h (affiché), acceptée en réalité jusqu'à 14 h (`chp_ouvert` : + 2 h) ; de 14 h à 22 h le jour de la clôture, le tournoi reste proposé avec un message « inscriptions closes, écrivez à volley83@gmail.com » (`tardif()` dans la page) ;
  - le club recevant saisit le classement (bouton seulement en 4x4), puis Clément le valide ;
  - code club recevant pour **tous** les tournois (4x4 et OPEN). Bouton « ✉ Envoyer le code » dans Calendrier et codes : brouillon Gmail au club (adresse prise dans `fac_clubs.email` via `chp_admin_mails`, sinon contacts de ses inscriptions) avec le code, le lien de l'espace club, les documents et le rappel de la feuille de composition ;
  - espace club (`#club`) : équipes inscrites, **documents à imprimer** (`championnats/docs/` : composition-OPEN-2x2, composition-OPEN-4x4, composition-M15-M18-4x4, feuille-poule-3 à 6, règlement), rappel « envoyer la feuille de composition à volley83@gmail.com » ; saisie du classement en 4x4 seulement. Les tournois OPEN y figurent jusqu'à 10 jours après leur date ;
  - un tournoi final OPEN.
- **Coupe de France** : table `chp_coupe`, scripts `supabase-coupe-de-france*.sql`.

## Rubrique Facturation — `facturation/index.html` (admin uniquement)

- **Adresse** : https://volley83.github.io/facturation/ (non indexée, aucun lien public). Mot de passe admin commun.
- **Tables `fac_*`** (script `sql/facturation/supabase-facturation.sql`) :
  - `fac_clubs` : sigle (clé, le même que partout sur le site), n° d'affiliation FFVB, nom, mail(s), adresse, « autres noms » pour reconnaître le club dans les inscriptions ;
  - `fac_articles` : catalogue (code comptable, désignation, prix, unité, catégorie). Les articles avec `cle` (open_XXX, pitchoun, stage) servent aux ajouts automatiques et ne se suppriment pas ;
  - `fac_bordereaux` (saison, numéro, date, statut brouillon/envoye, origine 'ffvb' pour l'historique) et `fac_lignes` (copie code/désignation/prix ; `source` = open:O11, pitchoun, stage:<id> pour ne pas refacturer) ;
  - `fac_paiements` : imputés à un bordereau ou, sinon, aux plus anciens d'abord ;
  - `fac_reglages` : `emetteur`, `mentions` (pied de facture), `open_tarifs` [1 tournoi, 2 tournois, 3 et plus] = [10, 30, 50].
- **Vues** : `#recap` (tableau club × bordereau, export Excel), `#bordereaux`, `#b/<id>`, `#b/<id>/<CLUB>` (facture), `#b/<id>/groupe` (saisie groupée), `#b/<id>/auto` (ajouts automatiques), `#paiements`, `#articles`, `#clubs`, `#reglages`.
- **Ajouts automatiques** (`fac_admin_sources`) — règles décidées avec Clément :
  - OPEN 2x2/4x4 et M15/M18 4x4 (tarifs 2026-2027 : 10 / 35 / 60 € par équipe) : seuls les tournois **déjà joués** comptent. Une équipe est facturée 60 € **dès qu'elle atteint 3 tournois** ; les équipes à 1 ou 2 tournois **après le dernier tournoi** de la compétition. Équipe n d'un club = présente aux tournois où le club a inscrit au moins n équipes (comme l'Excel « Engagements OPEN »). Source des lignes : `open:O11#1,3` (numéros d'équipes facturées) ;
  - Récapitulatif des participations : onglet **Participations** de l'admin des championnats (tableau club × équipe × tournoi, coût, état « facturé (bordereau n° X) », export CSV), via `fac_admin_open_facture` ;
  - Pitchoun' : **après le dernier plateau** (`pitchoun_plateaux`), tous les enfants ayant joué au moins un plateau, 7 € (756020) ;
  - Participation des clubs aux stages du Centre Départemental (706003) : après chaque stage CDE terminé, enfants convoqués non absents, 12 € × nb de jours (36 € pour 3 jours), noms des enfants en précisions. Source `cde:<stage_id>` ;
  - Stage réglé par le club à la place de la famille (mode « Autre : facturé au club ») : 706001 CDE, 706002 beach ;
  - Case « les facturer quand même maintenant » pour forcer la fin de saison.
- **Lignes** : désignation modifiable + champ **précisions** (affiché en italique sous la désignation sur le PDF).
- **Catalogue** : refait d'après le document « Tarifs saison 2026 / 2027 » (`catalogue_version` = 2). Pénalités nommées « PÉNALITÉ - … » dans le catalogue ; à l'ajout sur une facture, « PÉNALITÉ RIS N°<dernier RIS généré> - … ». Les articles « auto » (cle : OPEN, Pitchoun', stages) ne sont pas proposés dans l'ajout manuel ni la saisie groupée. Sanctions terrain (RIS, Divers) : avertissement 50 €, pénalité 100 €. Engagement non conforme : sans prix (montant à saisir selon la catégorie). Compet'Lib : 90 € (le document des tarifs indique 80 € par erreur). Tournoi International : compte 706603. Pas de participation des clubs au stage Perfectionnement Beach cette saison.
- **Mail aux clubs** : objet et texte dans Réglages (`mail_objet`, `mail_modele`, champs {numero} {saison} {club} {sigle} {montant} {facture} {date} {contenu}) ; la liste « Ce bordereau comprend notamment » est propre à chaque bordereau (`fac_bordereaux.mail_contenu`), proposée d'après les lignes (catégories, sources OPEN/Pitchoun'/CDE/RIS). Signature : Eric CHASSAGNARD, trésorier ; paiement CB via HelloAsso.
- **Date du bordereau** : mise automatiquement à la date du jour quand on clique sur « Marquer comme envoyé » (confirmation indiquant l'ancienne et la nouvelle date) ; les lignes qui portaient l'ancienne date du bordereau prennent aussi la date d'envoi. Même proposition (confirmation) au premier « ✉ Mail » d'un bordereau en brouillon dont la date n'est pas celle du jour.
- **Avoirs** : un bordereau au total négatif pour un club (trop-perçu…) est soldé et son montant est déduit automatiquement des bordereaux suivants (etatClub : `avoir`, `creditRestant`). Facture PDF : « Avoir déduit (bordereau N° x) », « Reste à payer », « Avoir restant ». Mail : la phrase « Vous pouvez régler… » est remplacée par `mail_avoir_total` ou `mail_avoir_partiel` (Réglages).
- **Rappels** : bouton « ✉ Rappel » (Récapitulatif, bordereau envoyé, facture) pour un club ayant des bordereaux **envoyés** non réglés ; mail `rappel_objet`/`rappel_modele` ({impayes}, {reste}, {club}, {sigle}, {saison}), PDF des bordereaux concernés téléchargés, trace dans `fac_rappels` (« dernier rappel le … » dans le Récapitulatif).
- **PDF** : jsPDF, une page par club ; encadré « Règlement par virement » avec le réglage `banque` (IBAN du Comité, saisi dans la base par le script privé, pas dans le dépôt) ; numéro de facture `AAaa-NN-SIGLE` (ex. 2627-02-VCHPL). Bouton mail = brouillon Gmail, PDF à joindre.
- **RIS (Relevé des Infractions Sportives)** — onglet `#ris` : tables `fac_ris` (saison, numéro, date « au ») et `fac_ris_items` (rubrique 1-5 : Dossiers, Licences, Saisie des résultats et envoi des feuilles, Feuille de match, Divers ; n° de match, club, intitulé, montant). Choix de l'infraction dans les articles Pénalités/Forfaits/Arbitrage (intitulé et montant pré-remplis, modifiables) ou saisie libre. « Générer le RIS et facturer » : PDF au modèle du Comité (logos, 5 tableaux, phrase RGISA, pied `ris_pied`) + ajout des infractions avec montant au **premier bordereau en brouillon** (créé s'il n'y en a pas) : désignation = intitulé, précisions = « RIS n° X du JJ/MM/AAAA – match », source `ris:<id>`. Une infraction facturée n'est plus modifiable. Saisie : rubrique d'abord, puis infraction filtrée par rubrique (colonne `fac_articles.rubrique_ris`, modifiable dans Articles). Même infraction déjà saisie sur le même match (même club ou autre club) : confirmation demandée. Champ `note` (note explicative imprimée sur le RIS et en précision de facture), distinct de `commentaire` (interne). Les infractions avec montant non encore facturées sont signalées (pastille sur l'onglet RIS, encadré sur Récapitulatif, Bordereaux et RIS). Équipe absente = forfait un match ; retrait d'une équipe après publication des calendriers = forfait général de la catégorie ; joueuse non qualifiée = saisie libre. Infraction sans montant : signalée en rouge et à la génération, sauf si « Pas de sanction financière » est coché (colonne sans_sanction).
- **Signalements d'infractions** — page `ris/index.html` (https://volley83.github.io/ris/, non indexée) pour les personnes habilitées : code personnel à 6 caractères (table `fac_saisisseurs`, gérée dans l'onglet RIS › « Personnes habilitées », bouton « Envoyer l'accès » = brouillon Gmail avec le lien `?code=`). Saisie : date du match, n° de match, club, nature (tarifs Pénalités/Forfaits/Arbitrage ou « Autre »), précision, commentaires → table `fac_signalements` (statut nouveau / integre / rejete, motif visible par l'auteur). Dans l'onglet RIS, « Signalements à vérifier » : correction puis « Valider » (crée l'infraction dans le RIS choisi, commentaire conservé) ou « Rejeter ». Limite : 60 signalements par heure et par code.
- **Mails des clubs** : `email` = contacts généraux (copie), `email_finances` = trésoriers (destinataires des factures). Remplis par le script privé depuis le fichier de contacts du Comité.
- **GSD du Var (0833304)** = le Comité lui-même : jamais facturé, absent de fac_clubs (ses 125 € du bordereau FFVB n° 1 ne sont pas repris).
- **Reprise** : le bordereau FFVB n° 1 2026-2027 (détaillé depuis le PDF), l'IBAN et les mails/adresses des clubs (annuaire FFVB rech_aff_club.php, POST ws_new_comit=083 puis id_club=<n°>) sont importés, par un script **hors dépôt** (`facturation-import-2026-2027.sql`). Pas d'historique 2025-2026 : tout était réglé.
- **Idée pour plus tard** : affiliation (réaffiliation GSA) à facturer ici à partir de 2027-2028.

## Factures hors clubs — onglet « Hors clubs » de la facturation

- Pour un club extérieur, une mairie, une entreprise… Table `fac_factures` (coordonnées du client et lignes jsonb dans la facture), RPC `fac_admin_facture`, `fac_admin_get` renvoie `factures` (saison) et `clients` (derniers clients connus, pour l'autocomplétion).
- Numéro `2627-F001` (saison + numéro auto, modifiable). Articles du catalogue ou lignes libres ; règlement saisi sur la facture (montant, date, mode).
- PDF : même mise en page que les factures clubs (fonction commune `dessinFacture`). Mail Gmail avec les modèles `facture_objet` / `facture_modele` (Réglages). « Marquer comme envoyée » / préparer le mail proposent de passer la date au jour d'envoi.
- **Devis** : même table (`type` = 'devis', numéro `2627-D001`, numérotation séparée, `validite` = date + 30 jours par défaut). Statuts brouillon / envoyé / accepté / refusé. « Devis accepté → créer la facture » : RPC `fac_admin_devis_facture` (copie client, objet et lignes dans une nouvelle facture datée du jour, `devis_id` = lien). PDF « DEVIS » sans coordonnées bancaires, avec cadre « Bon pour accord ». Mail : `devis_objet` / `devis_modele` (+ {validite}).
- Export Excel : feuille « Hors clubs » (factures seulement).
- **Mémoires** (remboursements faits par le Comité : parent, club extérieur…) : même table, `type` = 'memoire', numéro `2627-M001`, `modalite` (« À régler par virement sur le RIB ci-joint » par défaut). PDF « MÉMOIRE » sur le modèle Word (Toulon, le…, bénéficiaire, tableau, TOTAL À RECEVOIR EN EUROS, modalité, signataire + signature des reçus). Remboursement effectué saisi dans les champs règlement. Hors des totaux « facturés » et de l'export Excel. Mail : `memoire_objet` / `memoire_modele`.
- Mention TVA (réglage `mention_tva`, modifiable dans Réglages) imprimée sous le total de toutes les factures (clubs et hors clubs) et des devis. Défaut : « TVA non applicable – article 261-7-1° b du CGI ». Recodification de la TVA dans le CIBS au 1er janvier 2027 (anciennes références CGI tolérées jusqu'au 31/12/2027).

## Bordereaux : mail d'information (espace club)
- « Marquer comme envoyé » propose ensuite `mailInfoClubs` : un seul mail Gmail, clubs ayant une facture sur le bordereau en copie cachée (email_finances + email), sans pièce jointe, réglages `info_objet` / `info_modele` ({numero}, {saison}, {date}, {contenu}, {lien} = https://volley83.fr/espace-club/). Bouton « ✉ Informer les clubs » sur un bordereau envoyé. Le mail individuel avec PDF reste (« ✉ Mail + PDF »), le rappel est inchangé.

## Franchises URSSAF — onglet « Franchises » de la facturation
- Tables `fac_fr_personnes` (personnes mémorisées) et `fac_franchises` (états numérotés par année civile 2026-001…, lignes jsonb {date, libelle, paiement, montant}). RPC `fac_admin_franchise` (création/maj, `supprimer`, `supprimer_personne`).
- Réglages `franchise_plafond` (154 € en 2026 = 70 % du plafond journalier SS, à mettre à jour chaque 1er janvier) et `franchise_mention` ({plafond}, {annee}).
- Alertes : somme > plafond, même date en double, plus de 5 manifestations dans le mois pour la personne (tous états), fonction exclue (arbitre, entraîneur, médical, administratif).
- Un état par mois (colonne `mois` AAAA-MM, « Mois de … » sur le PDF). Le formulaire propose les manifestations du mois : championnats (championnats/data/ffvb.json, regroupés par catégorie et date), tournois OPEN / 4x4 (`chp_public`), plateaux Pitchoun' (`pitchoun_plateaux`), et la liste libre du réglage `franchise_autres` (AAAA-MM-JJ|Intitulé, ex. TIP). Lignes libres possibles.
- Case « Payé par virement » (colonne `virement`, cochée par défaut) : le PDF n'a plus de case signature du bénéficiaire, seulement Visa + « Payé par virement le » et une mention. « ✉ Envoyer pour signature » (`mailFranchise`) génère toujours le PDF avec la case signature et ouvre Gmail.
- Textes : arrêté du 27/07/1994, circulaire DSS/AAF/A1/94-60 du 28/07/1994 ; arbitres exclus depuis 2007.

## Reçus de dons — onglet « Reçus de dons » de la facturation

- Tables `fac_donateurs` (coordonnées mémorisées) et `fac_recus` (copie des coordonnées, montant, date du don, type don / abandon de frais, mode, date du reçu, annulé). RPC `fac_admin_recu` (numéro attribué à la création : année du reçu + n° à la suite, `2026-001` ; mise à jour du donateur ; suppression seulement du dernier reçu de l'année, sinon « annuler » pour garder une numérotation continue) et `fac_admin_donateur`.
- PDF reprenant le modèle Cerfa n° 11580*05 : bénéficiaire (SIREN, objet = réglage `recu_objet_asso`, RNA facultatif `recu_rna`), donateur, montant en chiffres et en lettres (`enLettres`), cases art. 200, forme (don manuel / Autres pour l'abandon de frais), nature (numéraire / Autres : frais de bénévole abandonnés), mode de versement. Signataire `recu_signataire`, signature image `recu_signature` (dataURL déposée dans Réglages, jamais dans le dépôt public).
- Totaux par année (nombre de reçus et montant) pour la déclaration annuelle (art. 222 bis du CGI). Mail Gmail : `recu_mail_objet` / `recu_mail_modele`.

## Frais de déplacement — `frais/index.html` (accès libre)

- **Adresse** : https://volley83.github.io/frais/ (non indexée ; lien sur l'écran de connexion de la facturation et dans son menu « Frais dépl. »). Aucune base de données : tout se passe dans le navigateur.
- Le bénévole / intervenant choisit **Remboursement de frais** ou **Abandon de frais** (don à l'association, reçu fiscal), l'imputation (Bureau Directeur 625101 / Intervenants – Com. Technique 625110 / Salarié 625111), ses coordonnées, puis ses déplacements (date, trajet, motif, km A/R × 0,25 €, frais annexes + nature).
- Adresse obligatoire dans les 2 onglets (vérification des km) : n° et rue + code postal (5 chiffres) + ville, champs séparés. Encadré **carte grise** obligatoire : déjà fournie / jointe à l'envoi / aucun véhicule (refusé s'il y a des km) ; mention reprise sur le PDF et dans le mail. Si coordonnées mémorisées, « déjà fournie » est pré-cochée la fois suivante.
- Dès qu'il y a des frais annexes : encadré « justificatifs obligatoires » + case à cocher obligatoire.
- Signature facultative au doigt/souris (sinon signer la fiche imprimée). Coordonnées mémorisables sur l'appareil (localStorage `frais_coord`).
- PDF A4 paysage reprenant les 2 modèles du Comité (titre, tableau 5 lignes mini, total, « Je soussigné… » pour l'abandon, Visa du Président, pied Maison des sports). « Envoyer au Comité » : partage direct du PDF sur téléphone, sinon téléchargement + ouverture de la messagerie vers volley83@gmail.com (joindre le PDF à la main).
- **2 onglets** : « Frais de déplacement » (par défaut) et « Note de frais » (`/frais/#note`) pour les autres dépenses (billet, achat de matériel…) : date, **famille** (liste `FAMILLES` [libellé, code compta] en haut du script, + « Autre » sans code), précisions, montant ; pas de « Vous intervenez en tant que » ; justificatifs toujours obligatoires (case à cocher) ; remboursement uniquement ; PDF A4 portrait reprenant le modèle Word « Note de frais » (colonne Code, 8 lignes mini, récapitulatif des totaux par code comptable, Le demandeur / Le président : constante `PRESIDENT` = Gérald HENRY).
- Taux kilométrique selon l'imputation (objet `IMPUT` en haut du script) : 0,25 €/km bénévoles et intervenants, 0,60 €/km salariés (abandon de frais impossible pour un salarié : option grisée).

## Bascule volley83.fr (préparée le 27/11/2026)

- La page d'accueil est maintenant à la **racine** (`/index.html`, chemins absolus `/championnats/`, `/accueil/data/actus.json`…). `accueil/` ne garde que les logos et `data/` (écrit par le robot Facebook) ; `accueil/index.html` redirige vers `/`.
- `404.html` renvoie les anciennes adresses Sportsregions vers la bonne page selon des mots-clés (documents, clubs, stages, championnats…), sinon propose l'accueil.
- Domaine : volley83.fr dans le compte OVH du Comité (contacts admin/tech/facturation OK, renouvellement manuel avant le 27/09/2027). Jour J : zone OVH (4 A GitHub 185.199.108-111.153, CNAME www → volley83.github.io., MX OVH + redirections e-mail gratuites « Redirect »), Custom domain `volley83.fr` dans Settings › Pages, puis serveurs DNS Sportsregions → OVH, retirer les `noindex`, Enforce HTTPS.

## Championnats — onglet « Mails aux clubs » de l'Espace Comité (ajouté le 24/11/2026)

- Demande de Clément : envoyer un mail aux clubs de certaines poules des championnats FFVB. On coche une catégorie entière (toutes ses poules) ou des poules précises (coche partielle affichée), ou « Tout cocher ».
- Équipes lues dans `data/ffvb.json` (classement + matchs, exempts « xxxxx » ignorés) et reliées aux clubs par `clubTrouve()` (même correspondance que « Suivre un club » : nom FFVB des clubs de l'onglet Clubs). Les équipes non reliées sont listées pour être ajoutées dans l'onglet Clubs.
- Adresses : `chp_admin_mails` (fiches clubs de la Facturation, plusieurs adresses par club possibles) ; clubs sans adresse signalés. « Autres destinataires » gardés dans le navigateur (`chp_mails_extra`). Envoi en Cci par `gmailMisEnForme` (texte mis en forme copié, **gras** / !!rouge!!, signature Gmail retirée après « Sportivement, »). Objet obligatoire.

## Page d'accueil du portail — `accueil/index.html` (adresse provisoire)

- **Adresse** : depuis la bascule du 27/11, la page d'accueil est la racine `/index.html` (https://volley83.fr/) ; voir « Bascule volley83.fr ».
- Maquette validée par Clément le 11/11/2026 (artifact Design « Portail Comité du Var – maquette accueil »).
- En-tête blanc : logo du Comité à gauche, nom centré, logo FFvolley à droite ; menu sur une 2e ligne avec « Nous contacter » à droite. Bandeau bleu : « Toutes les informations sur le volley-ball dans le Var », 3 gros boutons, bande « Prochain rendez-vous ».
- **Actualités** = publications Facebook récupérées par un robot (le Page Plugin officiel de Meta n'affiche plus les publications, seulement l'en-tête : abandonné le 11/11/2026).
  - `scripts/facebook.py`, lancé par `.github/workflows/facebook.yml` (toutes les 2 h en journée + bouton « Run workflow ») : lit `graph.facebook.com/me/posts` avec un jeton de Page par page, écrit `accueil/data/actus.json` (12 publications au plus, les 2 pages mélangées par date) et copie les images dans `accueil/data/img/` (les adresses d'images Facebook expirent).
  - Secrets GitHub : `FB_TOKEN_COMITE` (facebook.com/varvolley) et `FB_TOKEN_BEACH` (facebook.com/beachvolley83). Jetons de Page obtenus depuis un jeton utilisateur longue durée (application Meta en mode développement, permissions `pages_show_list` + `pages_read_engagement`). Jamais dans le dépôt ni dans une conversation. Sans secret ou en cas d'erreur, le robot garde l'existant.
  - Page : filtres Toutes / Comité / Beach-volley, texte coupé à 420 caractères avec « Lire la suite sur Facebook », 2 publications à l'ouverture (`DEBUT`), puis 4 de plus à chaque « Voir plus » (`PAS`). Sans `actus.json` : encadré renvoyant vers les 2 pages. Plus aucun contenu chargé depuis Facebook, donc pas de bandeau cookies.
- **À venir** : automatique. Stages (`stg_public_stages`) et tournois OPEN / M15-M18 4x4 (`chp_public`, regroupés par date et par famille, hors annulés), plus le petit tableau manuel `AGENDA` en haut du script pour ce qui n'existe nulle part ailleurs (dates du TIP). 6 lignes au plus ; ce qui tombe entièrement sur le week-end en cours n'y est pas répété (déjà dans « Ce week-end ») ; le premier rendez-vous à venir, week-end compris, alimente « Prochain rendez-vous ». Plateaux Pitchoun' Volley lus directement dans la table `pitchoun_plateaux` (lecture publique), dans « À venir » comme dans « Ce week-end ». **Formations** : à relier de la même façon quand la rubrique existera (demande de Clément du 13/11).
- **Ce week-end** (`chargeWeekend`) : samedi et dimanche de la semaine en cours. Matchs FFVB lus dans `championnats/data/ffvb.json`, résumés par catégorie et par jour (nombre de matchs, première heure, « résultats en ligne » quand tout est joué), sans les matchs contre un exempt (équipe « xxxxx », sans horaire, datés du samedi) ; tournois OPEN et M15/M18 4x4 lus par `chp_public` (hors annulés). Stages du Comité lus par `stg_public_stages` : affichés en tête de chaque jour du week-end qu'ils couvrent (un stage en semaine n'y figure pas). Sans rien ce week-end : « Pas de match… Prochain rendez-vous : <date> ». Si rien n'est lisible, le texte par défaut reste.
- Robot Facebook : une clé refusée fait échouer l'exécution (croix rouge + mail GitHub), les anciennes actualités restent affichées.
- Cartes Formations, Bénévoles : « Bientôt disponible » (pages à construire). Documents et Clubs sont reliés depuis la bascule. Pas de lien public vers `facturation/` ni `frais/`.
- Pied de page : adresse, 06 13 30 34 25, contact@volley83.fr, itinéraire Google Maps (fiche du Comité), Facebook ×2, Instagram `comite_var_volley`.

## Signalement d'infractions — `ris/index.html` (mise à jour 13/11)

- Plusieurs infractions par rencontre (date + n° de match communs, puis club / nature / précision par infraction ; envoi d'un signalement par infraction).
- Natures proposées : « Forfait ou pénalité (décision du Comité) » = Équipe absente, Joueur non réglementairement licencié, Absence du surclassement requis × Championnat Senior / Compet'Lib / Jeunes (niveau de la rencontre ; sans article : la sanction est choisie à l'intégration) ; Pénalités du catalogue sauf engagements non conformes et implantations (filtre dans `fac_signal_login`) ; Marqueur non réglementairement licencié, Marqueur invalide ; Autre. Forfaits et arbitrage retirés de la liste.
- Commentaire propre à chaque infraction (plus de commentaire général). Demande de report / modification au calendrier hors délai : précisions = dates (demande, initiale, nouvelle) enregistrées dans `details` (facture seulement) + case « Signaler aussi » l'autre infraction (même club, dates, commentaire).
- **Courriers de décision** (onglet RIS, bouton « ✉ Courrier » sur chaque infraction → `#c/<id>`) : modèles report (art. 9-7), licence (art. 28), licence non validée administrativement (art. 19.2 RGES), DHO suspendue faute de validation (art. 11 et 7B RGLIGA), surclassement (art. 10), équipe incomplète au tirage au sort (art. 12.3, 18, 19.3, 28.1), mutés, catégorie A (art. 9.13), officiel (art. 28-2), forfait, libre. Champs du dossier → texte « Vu … » et décisions générés, retouchables ; plusieurs clubs destinataires (forfait des deux équipes). Stocké dans `fac_ris_items.courrier` (RPC `fac_admin_courrier`). PDF au format des courriers du Comité (cadre « Décisions de la Commission Sportive », art. 4.2 RGISA, 2 signataires). Réglages : `courrier_tarifs`, `courrier_signataires`, `courrier_mail_objet` / `courrier_mail_modele`.
- Joueur non réglementairement licencié / Absence du surclassement requis : case obligatoire « nombre de joueurs (ou joueuses) régulièrement qualifiés » (`fac_signalements.nb_qualifies`, `nb_genre`), reprise dans le courrier.
- Regroupement : signalements en attente identiques (même match, club, infraction) affichés en une seule carte → une seule infraction au RIS (précisions et commentaires fusionnés, un seul montant), via `groupe` dans `fac_admin_signalement`. Lien « Traiter séparément ». Boutons « + … » pour regrouper à la main un autre signalement du même match et club (intitulé différent).
- Correction : bouton « Modifier » sur les signalements en attente (`fac_signal_modifier`, refusé dès que le Comité a validé ou rejeté).
- Confidentialité : champ « Précisions : nom du joueur, n° de licence… » (`fac_signalements.details` → `fac_ris_items.detail`). Jamais imprimé sur le RIS ; ajouté aux précisions de la ligne de facture du club. L'intitulé (publié sur le RIS) reste général.

## Clubs du Var — `clubs/index.html` (https://volley83.fr/clubs/, reliée à l'accueil)

- **Principe (décidé le 16/11/2026)** : chaque club remplit lui-même sa fiche par un **lien personnel** (`clubs/?club=CODE`, code de 8 caractères), le Comité **valide** avant publication. Pas d'espace club à mot de passe.
- **Base** : table `clb_clubs` (script `sql/clubs/supabase-clubs.sql`) : `fiche` et `logo` = publiés ; `proposition` et `logo_propose` = envoyés par le club, en attente. Clubs repris de `fac_clubs` (actifs) à l'installation. RLS sans accès direct ; fonctions `clb_public`, `clb_fiche`, `clb_proposer` (club), `clb_admin_get / _publier / _refuser / _club` (Comité, mot de passe admin commun).
- **Fiche** (jsonb, donc champs modifiables sans toucher à la base) : `villes` (seul champ obligatoire), `presentation` (500 car.), `categories` (identifiants de la liste `CATS` en haut du script : ne pas les renommer une fois des fiches remplies), `labels` (labels fédéraux demandés par Clément : `formateur`, `sante`, `assis`, chacun `or` / `argent` / `bronze`, absent si aucun), `lieux` (5 au plus : nom, adresse, cp, ville, creneaux), contact public (`contact_nom`, `contact_role`, `email`, `tel`, `site`, `facebook`, `instagram`). `_auteur` (nom du déclarant) n'existe que dans la proposition, jamais publié.
- **Logo** : réduit dans le navigateur à 360 px (PNG, ou JPEG si trop lourd) et stocké dans la base en « data:image/… » (400 000 caractères au plus côté serveur). Pas de Supabase Storage.
- **Vues** : annuaire public (recherche ville/club, filtre catégorie ; fiches remplies en tête, dans l'ordre de la base, puis les clubs sans fiche dans une liste compacte « Autres clubs du Var ») ; sur chaque carte : nom, villes, labels fédéraux mis en avant juste sous le nom, catégories, puis bouton « Voir la présentation, les gymnases et le contact » qui déplie le reste (replié par défaut) ; formulaire du club ; `#comite` (Accès Comité en pied de page) : état de chaque club, « Voir et valider », « Envoyer le lien » (brouillon Gmail, adresse prise dans `fac_clubs.email`, date d'envoi notée ; si le lien a déjà été envoyé et que le club n'a rien renvoyé ni rien de publié, le bouton devient « Envoyer un rappel » : objet préfixé « RAPPEL – », mail commençant par « Nous n'avons pas eu de réponse à notre mail du <date du dernier envoi>. », demande de Clément du 24/11/2026), « Copier le lien », export CSV des liens pour publipostage, « Autres… » (nom, masquer, changer le lien, retirer la fiche).
- **GSD du Var** (sigle `GSD83`, script `sql/clubs/supabase-clubs-gsd.sql`) : dans l'annuaire à la demande de Clément (licences des arbitres, entraîneurs et personnes d'associations non affiliées ; sport santé), affiché **en premier** dans l'annuaire, avant les clubs (constante `EN_TETE` dans `clubs/index.html`, décision du 18/11/2026 ; son `ordre` 100 en base ne compte plus pour l'annuaire public). Fiche remplie par Clément depuis l'Espace Comité. Toujours absent de la facturation.
- Liens envoyés aux clubs le 16/11/2026 ; **tous les clubs ont répondu** (30/11/2026).
- **Carte (faite le 18/11/2026, 10 fiches publiées sur 19)** : en haut de la page Clubs, entre la recherche et les fiches (440 px, 300 px sur téléphone). Leaflet 1.9.4 copié dans `clubs/leaflet/` (pas de CDN), fond OpenStreetMap. Un repère par lieu ; bulle : logo, club, gymnase, adresse, « Voir la fiche du club » (déplie et met en évidence la carte du club). Filtrée avec la liste. Molette désactivée ; sur téléphone, pas de glisser (zoom à deux doigts) pour ne pas bloquer le défilement.
- **Positions** : géocodage par l'API de la Géoplateforme IGN (`data.geopf.fr/geocodage/search`, ex-API Adresse, sans clé). À la **publication par le Comité**, `lat` / `lon` / `approx` sont enregistrés dans chaque lieu de la fiche. Pour les fiches publiées avant, la page géocode à l'affichage et garde le résultat dans le navigateur (localStorage `clb_geo`). `approx` = seule la commune trouvée (« Position approximative »). Si le géocodage ne répond pas, la carte est masquée et l'annuaire reste utilisable.

## Documents — `documents/index.html` (https://volley83.fr/documents/, reliée à l'accueil)

- Reprise de volley83.fr/documents (33 fichiers relevés le 16/11/2026). Décisions de Clément : **feuilles électroniques abandonnées** (on garde les feuilles papier, à utiliser en cas de problème avec l'application) ; Pitchoun' Volley et TIP : renvoi vers leurs sites, pas de doublon ; documents ajoutés et remplacés par Clément lui-même dans l'Espace Comité.
- Catégories (identifiants contrôlés par la base, ne pas renommer) : `reglements`, `calendriers`, `feuilles`, `formulaires`, `formations`, `comite` (« Vie du Comité »).
- **Base** (script `sql/documents/supabase-documents.sql`) : `doc_documents` (slug stable, titre, catégorie, description, ordre, visible) et `doc_fichiers` (fichier en bytea, **8 Mo au plus**). RLS sans accès direct ; `doc_public`, `doc_fichier(slug)` (public), `doc_admin_get / _save / _fichier / _suppr` (mot de passe admin commun). Le script pré-crée les 23 documents à reprendre, **sans fichier** : ils n'apparaissent sur la page publique qu'une fois le fichier déposé.
- **Page publique** : recherche, filtres par catégorie, badge « Nouveau » 30 jours après un dépôt, PDF ouverts dans un nouvel onglet, autres fichiers téléchargés ; lien direct `documents/?doc=<slug>` (document mis en évidence ; « Copier le lien » dans l'Espace Comité).
- Fichiers déposés par Clément (30/11/2026).
- **RIS publiés automatiquement** (30/11/2026, demande de Clément) : catégorie `ris` « Relevés des infractions (RIS) ». Dans la Facturation, « Générer le RIS et facturer » publie aussi le PDF du RIS (`publierRis`) ; bouton « 📄 Publier dans Documents » sur chaque RIS pour (re)publier à la main. RPC `doc_admin_publier(pwd, p)` : création ou mise à jour par slug (`ris-<saison>-n<numero>`, même adresse à chaque republication, fichier remplacé, case « visible » respectée), `ordre` = -(année × 100 + n°) pour avoir le plus récent en tête. Le RIS ne contient jamais les précisions confidentielles (`detail`).

## Espace Comité (tableau de bord) — `comite/index.html` (24/11/2026)

- **Adresse** : https://volley83.github.io/comite/ (non indexée) ; lien « Espace Comité » dans le pied de page de l'accueil (colonne « Accès réservés »).
- **Connexion unique** : `comite/session.js`, inclus en tête (`<script src="/comite/session.js">`) de **toutes** les pages qui ont un accès Comité : stages, championnats, facturation, documents, clubs, frais, accueil, et dans les dépôts `tip` et `pitchounvolley`. À ajouter à toute nouvelle page d'admin, avec sa clé dans la liste `KEYS`.
  - Il relie les clés de session de chaque page (`stg_admin`, `chp_admin`, `fac_admin`, `doc_admin`, `clb_admin`, `tip_admin`, `pit_admin`) à une clé commune `v83_admin` : un mot de passe saisi n'importe où vaut pour toutes les parties ; une déconnexion n'importe où déconnecte partout (y compris la session Supabase Auth du Pitchoun').
  - `tip_admin` n'est pas recopié vers les autres (le TIP accepte aussi un mot de passe « saisie des résultats »).
  - Case « Rester connecté sur cet ordinateur » (Espace Comité seulement) → `localStorage`.
  - Bouton flottant « ◂ Espace Comité » en bas à gauche de chaque page quand on est connecté.
  - Pitchoun' : `#admin` se connecte tout seul avec le mot de passe commun. TIP : `…/tip/#admin` ouvre directement le panneau d'administration.
- **Mails de rappel** (30/11/2026) : table `comite_rappels` (cle `chp:<tournoi>` / `pit:<plateau>`, `envoye_le`, `nb`), RPC `comite_rappel_envoye(pwd, cles[])` (appelée par « ✉ Ouvrir dans Gmail » du Rappel week-end des championnats et du Mail de rappel du Pitchoun') et `comite_rappels_lire`. Les 2 onglets affichent « déjà envoyé le … » ou « pas encore envoyé ». Dans « À venir » : étiquette « rappel envoyé le … » (vert) ou « rappel pas encore envoyé » (rouge à 7 jours ou moins, sinon orange), lien vers `championnats/#admin/rappel` ou `pitchounvolley/#admin/rappel` (le Pitchoun' accepte maintenant `#admin/<onglet>`). Noté à l'ouverture de Gmail : un mail ouvert mais pas envoyé compte comme envoyé.
- **Tableau de bord** : « À traiter » (infractions signalées, classements OPEN/4x4 saisis, plateaux Pitchoun' saisis, fiches clubs reçues, factures non réglées), « À venir » (stages à 60 jours avec convoqués / sans réponse / présents non payés, tournois OPEN-4x4 à 30 jours avec équipes inscrites, prochain plateau Pitchoun'), puis les tuiles de toutes les fonctions et des outils (Supabase, GitHub, Gmail).
  - Données : fonction `comite_resume(pwd)` (script `sql/comite/supabase-comite.sql`). Sans ce script, la page marche quand même (mot de passe vérifié par `doc_admin_get`) mais sans compteurs.

## Espace club du Comité — `espace-club/index.html` (commencé le 27/11/2026 ; renommé « Espace club du Comité » le 30/11 pour ne pas le confondre avec l'espace club du site fédéral)

- **Adresse** : https://volley83.fr/espace-club/ (noindex), reliée à l'accueil depuis le 29/11.
- **Connexion permanente** (décision du 27/11) : identifiant = **n° de club** (`fac_clubs.numero`, zéros de tête et espaces ignorés), mot de passe créé par le Comité (format `XXXX-XXXX`), que le club peut remplacer (8 caractères mini). Session = jeton de 90 jours (`sessionStorage`, ou `localStorage` si « Rester connecté »).
- **Base** (script `sql/espace-club/supabase-espace-club.sql`) : `ecl_comptes` (mot de passe bcrypt), `ecl_sessions`, `ecl_essais` (8 échecs / 15 min par n°, 60 au total). `ecl_login` renvoie `{erreur}` au lieu d'une exception (sinon l'essai raté serait annulé). RPC club : `ecl_login`, `ecl_logout`, `ecl_mdp`, `ecl_get` ; Comité : `ecl_admin_get`, `ecl_admin_acces` (`nouveau` / `envoye` / `supprimer`).
- **Contenu** : tournois OPEN / M15-M18 4x4 de la saison dont le club est `organisateur` ; plateaux Pitchoun' dont l'organisateur (nom, autres noms de `fac_clubs.alias`, nom de `clb_clubs` ou adresse mail) correspond au club ; fiche annuaire (bouton vers `clubs/?club=<acces>`).
  - Plus de code à taper : `ecl_get` crée le code club recevant s'il manque (`chp_tournois.code_orga`, `pitchoun_codes`), et le bouton met `{t, code}` dans `sessionStorage.chp_orga` (ou `{plateau, code}` dans `pitchoun-orga`) puis ouvre `/championnats/#club` ou `/pitchounvolley/#organisateur`, qui se connectent seuls. Les pages championnats et Pitchoun' ne sont pas modifiées.
- **Accès Comité** (`#comite`, clé `ecl_admin` dans `session.js`, tuile « Espace club » dans l'Espace Comité) : liste des clubs actifs de la Facturation, « Créer l'accès et envoyer » / « Nouveau mot de passe » (mot de passe affiché une fois + brouillon Gmail aux contacts `fac_clubs.email`), « Couper l'accès ».
- **Suivi de vos licenciés en stage** (fait le 30/11/2026, script `sql/espace-club/supabase-suivi-stages.sql`) : carte de l'espace club, stages actifs de la saison où le club a au moins un enfant. Décision de Clément : **uniquement nom, prénom et réponse** (présent / absent / sans réponse, liste d'attente ; « inscrit(e) » pour les stages à inscription en ligne), **jamais** de coordonnées, de paiement ni de documents ; les « sans réponse » sont visibles pour que le club relance lui-même (encadré « pensez à relancer les familles »). Stage terminé : lien `points_url` des points travaillés. RPC `ecl_stages(jeton)`. **Mise en ligne programmée le lundi 7/12/2026** (`SUIVI_STAGES_DES` dans la page, pour ne pas annoncer deux nouveautés le même jour) : avant, les clubs voient une carte « Bientôt disponible » (ouverture le 7 décembre) et la connexion Comité montre l'aperçu ; la mention dans l'écran de connexion et le mail des identifiants suit la même date. Mail d'annonce aux clubs préparé pour le 7/12 (envoi programmé dans Gmail par Clément).
  - Club de l'enfant (`stg_enfants.club`, texte libre) → sigle par `stg_club_de()` : rattachement manuel (`stg_club_alias`, par écriture : vaut pour tous les enfants écrits pareil ; code null = « hors comité »), sinon sigle / nom / autres noms (`fac_clubs.alias`) / nom `chp_clubs` ou `clb_clubs`, sinon début du nom d'un seul club (5 lettres au moins : « Vidauban », « Le Luc »).
  - Accès Comité › onglet **« Clubs des stagiaires »** (`#comite/stages`, RPC `stg_admin_clubs`, `stg_admin_club_alias`) ; case « À traiter » de l'Espace Comité seulement s'il y a des écritures non reconnues (`comite_resume.clubs_stagiaires`).
  - **Formations** (à créer) : prévoir dès le départ un champ club = sigle (liste), pour les afficher de la même façon sans rapprochement.
- **À faire, dans l'ordre décidé** :
  1. ~~Lancement~~ fait le 29/11 : « Espace club » de l'accueil et bouton des championnats → `/espace-club/` ; mail « ✉ Mail au club recevant » (ex « Envoyer le code ») et rappel week-end renvoient à l'espace club (n° de club + mot de passe) ; la page `championnats/#club` invite à passer par l'espace club, le code reste un accès de secours. Liens des mails et calendriers passés en volley83.fr (UID des .ics inchangés). Identifiants envoyés aux clubs le 30/11 au matin ;
  2. ~~Facturation~~ : faite le 27/11 (voir ci-dessous) ;
  3. ~~Demandes de modification~~ : faites le 30/11 (voir ci-dessous).

### Demandes de modification des tournois jeunes (30/11/2026)
- **Règles décidées avec Clément** : tout club qui a une équipe dans le tournoi peut demander (date, horaire de début, gymnase, motif obligatoire) ; le Comité aussi (« ＋ Nouvelle demande », demandeur au choix : Comité ou un club du tournoi ; case « Valider tout de suite » quand les clubs sont déjà d'accord : `mod_admin_demander(…, p_valider, p_penalites)` crée la demande sans mail puis appelle `mod_admin_decider` → un seul mail « Modification acceptée », pénalités au RIS si demandeur club). Signature des mails automatiques : « Comité du Var de Volley-Ball / La Commission Sportive ». Tous les autres clubs répondent (accepter / refuser avec raison, réponse modifiable tant que le Comité n'a pas décidé) **dans les 7 jours** (précision de Clément du 30/11) : sans réponse, **accord tacite** (`mod_reponses.tacite`, plus modifiable). Échéance `mod_echeance()` = création + 7 jours, au plus tard **le vendredi 14 h précédant le tournoi** (`mod_vendredi`, pour que tout soit réglé avant le week-end, même pour un tournoi le dimanche). **Plus de demande d'un club à partir du jeudi 18 h** précédant le tournoi (`mod_cloture`, `clotureDemande()` dans la page : tournoi grisé « trop tard ») ; le Comité peut toujours en créer ; accords tacites posés par `mod_echeances()`, lancé à chaque lecture (club, Comité, tableau de bord) et par le script Google toutes les 5 min (le mail « À valider » part donc tout seul). Échéance rappelée dans les mails (nouvelle demande, relance) et sur les demandes. Le Comité décide ensuite, même en cas de refus d'un club, puis saisit la modification sur le site FF Volley et coche « faite ». Une seule demande en cours par tournoi ; 10 demandes par jour et par club au plus.
- **Pénalités** : demande à moins de 10 jours de la date prévue = hors délai (30 €), déplacement à une date **ultérieure** = report (20 €) ; avancer la date n'est pas un report ; jamais pour une demande du Comité. À l'acceptation, cases cochées par défaut → **signalements « à vérifier »** dans Facturation › RIS (`fac_signalements`, auteur « Demandes de modification (espace club) », précisions = dates comme la page des vérificateurs) ; Clément valide ou rejette comme d'habitude.
- **Tournois** : lus dans `championnats/data/ffvb.json`, catégories `jeunes` (chaque `journee` d'une poule = un tournoi : date, première heure, lieu). Clubs participants : équipes FF Volley reconnues par `clubDeEquipe()` (début du nom = nom de `chp_clubs` / `fac_clubs` ou un de ses `alias`) ; équipes non reconnues signalées dans le formulaire. Gymnases proposés : `chp_gymnases_public` (+ « Autre gymnase… »). « Déjà à jour sur le site FF Volley ✓ » quand `ffvb.json` affiche les nouvelles valeurs.
- **Base** (script `sql/espace-club/supabase-modifications.sql`) : `mod_demandes` (statut attente / acceptee / refusee / annulee, `clubs` = clubs qui doivent répondre, `hors_delai`, `report`, `penalites`, `ffvb_fait`, `relance_le`), `mod_reponses`. RPC club (jeton) : `mod_club_get`, `mod_club_demander`, `mod_club_repondre`, `mod_club_annuler` ; Comité : `mod_admin_get`, `mod_admin_demander`, `mod_admin_decider` (pénalités), `mod_admin_ffvb`, `mod_admin_relancer`, `mod_admin_annuler`, `mod_admin_mails_relancer`.
- **Pages** : espace club, carte « Demandes de modification » en tête (« À vous de répondre », formulaire, demandes en cours et des 30 derniers jours) ; accès Comité `espace-club/#comite/demandes` (onglets « Demandes de modification » / « Accès des clubs ») : À décider, Acceptées à saisir sur FF Volley, En attente des réponses (relance des non-répondants), terminées. Tuile « À traiter » de l'Espace Comité (`comite_resume.modifications`).
- **Mails automatiques** : file `mail_file` (a, cci, sujet, texte, html Garamond), remplie par `mail_ajouter()` : nouvelle demande (À : volley83@gmail.com, Cci : tous les clubs du tournoi), refus d'un club (demandeur + Comité), tous d'accord (Comité, « À valider »), décision (tous), relance (non-répondants), annulation. Adresses = `fac_clubs.email`. Envoi par le **script Google** `scripts/apps-script-mails.gs` installé sur volley83@gmail.com (déclencheur toutes les 5 min, propriété `MAIL_CLE` = `private_config.mail_cle`, affichée à la fin du script SQL ; RPC `mail_lot` / `mail_fait`). 5 essais au plus par mail, puis « en erreur » (bouton Réessayer dans l'accès Comité). Quota Gmail gratuit ≈ 100 destinataires par jour. Réutilisable pour d'autres mails automatiques (code après inscription en ligne…).

### Facturation dans l'espace club (27/11/2026)
- `ecl_factures(jeton, saison)` : bordereaux **envoyés** de la saison où le club a des lignes (jamais les brouillons), ses lignes, ses paiements, réglages `emetteur` / `mentions` / `banque` / `mention_tva`, saisons disponibles. Même format que `fac_admin_get`.
- **Code commun** `facturation/facture-commun.js` (sorti de `facturation/index.html` le 27/11, sans modification ; PDF vérifié identique avant/après) : `etatClub`, `pageFacture`, `dessinFacture` et leurs petits outils (`r2`, `num`, `euros`, `fmtD`, `facNum`, `reglage`…). Ils lisent la variable globale `D` de la page. **Toute retouche des factures se fait dans ce fichier** et vaut pour le Comité et pour les clubs.
- Page club : solde de la saison (facturé, réglé, reste, avoir restant), tableau par bordereau (n° de facture, montant, réglé, reste, état, PDF), paiements enregistrés, choix de la saison s'il y en a plusieurs. Le calcul ignore les brouillons : il peut différer de celui du Comité seulement si un brouillon est plus ancien qu'un bordereau envoyé ou négatif (avoir pas encore envoyé).

## Scripts SQL — dossier `sql/`

- `sql/stages/supabase-stages.sql`, `sql/championnats/supabase-championnats.sql` et `sql/facturation/supabase-facturation.sql` : installation complète. Ils contiennent les dernières versions des fonctions.
- Les autres fichiers sont des mises à jour déjà appliquées, gardées pour l'historique. Les plus récentes :
  - `supabase-stage-beach.sql` : inscription en ligne et stage beach des 2 et 3 janvier 2027 ;
  - `supabase-coupe-de-france*.sql`.
- Les listes d'enfants (filles et garçons 2026-2027, fiches beach d'octobre) sont volontairement **hors dépôt** : ce sont des données de mineurs et le dépôt est public.

## À faire / idées

- **Stages d'été (demande de Clément du 13/11)** : présentation illustrée avec des photos montrant ce qu'on y fait (vérifier l'autorisation de droit à l'image pour les enfants reconnaissables ; le dépôt est public) et un renvoi vers la page Facebook des stages d'été (lien à demander ; possibilité d'afficher ses publications avec le robot `scripts/facebook.py` en ajoutant une 3e clé de Page).

- **Stages d'été** : le type `ete` est déjà prévu, avec l'inscription en ligne comme pour le beach.
- **Stages** : documents des points travaillés (lien `points_url`, déjà géré).
- **Possible** : un mail automatique avec le code après une inscription en ligne. Il faudrait une fonction edge Supabase et un service d'envoi (Brevo ou Resend).
- **TIP, avant mai** :
  - affichage par terrain ;
  - passage de la phase 1 à la phase 2 ;
  - verrouillage des scores ;
  - palmarès manquants.
- **Portail** : accueil, clubs (toutes les fiches reçues) et documents faits, volley83.fr basculé et annoncé. Restent : formations, bénévoles ; suivi des licenciés en stage dans l'espace club.

### Formules sportives (M15/M18 4x4 et OPEN)
- Table `chp_formules` (famille, nb_equipes, nom, poules « 4 (remarque), 3 », texte avec `{POULES}`) ; RPC `chp_admin_formules` / `chp_admin_formule` (fid null = création, p null = suppression). Script : `sql/championnats/supabase-championnats-formules.sql`.
- Admin › « Formules sportives » : bibliothèque modifiable. Admin › Inscriptions › Écrire aux inscrits : menu des formules (celles du nombre d'équipes engagées en premier), `{POULES}` remplacé par `poulesSerpentin()`.
- Serpentin d'après `classement()` ; non classées à la fin (ordre d'inscription) ; équilibrage des clubs : écart max 1 entre poules (échange avec l'équipe la plus proche au classement, à écart égal on déplace la moins bien classée). Serpentin de Clément (reçu le 16/11) : ligne par ligne, A→D puis D→A… ; si toutes les poules ont 3 équipes, la 3e ligne repart dans le même sens que la 2e (3 poules de 3 : A 1-6-9, B 2-5-8, C 3-4-7). Poules de tailles mixtes (4+3, 4+4+3) : serpentin normal, confirmé par Clément.

### Formule sportive OPEN en pièce jointe (générateur)
- Admin › Inscriptions › Écrire aux inscrits (OPEN) › « Préparer la formule sportive (PDF) » : blocs par niveau (cases à cocher pour regrouper), tailles des poules (`taillesPoules` : 3,4,5 = 1 poule ; 6 = 3+3 ; 7 = 4+3 ; 8 = 4+4 ; ≥9 = poules de 3 + autant de 4 que le reste), terrains et consignes modifiables, gardés par tournoi (`chp_gen_<id>`).
- 1re phase : `ordreClubs` (clubs en alternance) + `repartir(..., ['club', 'k'])` (serpentin + équilibrage des clubs ET des n° d'équipe). 2e phase : `phase2` (tri par place, « Meilleur 2ème A ou B » quand un seul 2ème part dans la poule précédente ; poules égales et ≥3 poules → une poule par place). Vérifié sur les 9 formules PDF de Clément (2025-2026).
- Document A4 dans une nouvelle fenêtre, modifiable (contenteditable), « Imprimer / Enregistrer en PDF » ; 2e phase sur une nouvelle page.

### Gymnases
- Le robot reprend bien les changements de gymnase (vérifié dans l'historique : DFA015 Jean-Yves Gosse → Pierre Gaudin). Après le match, la FFvolley remplace le gymnase par le score : `scripts/ffvb.py` garde le dernier gymnase connu dans `championnats/data/lieux.json` et ne le recopie que sur les matchs joués. Codes « F », « P », « 3 » (forfait/pénalité) ignorés.
- Table `chp_gymnases` (liste validée ; propositions = `championnats/data/salles_ffvb.json`, lues chaque semaine dans les fiches de match PDF par `scripts/salles.py` ; clé = `cleGym()` : majuscules sans accents, sans « GYMNASE DE », sans la ville entre parenthèses ; nom, ville, adresse), RPC `chp_gymnases_public` / `chp_admin_gymnase`. Admin › Gymnases.
- Affichage : tournois = nom + ville en tête du tournoi ; matchs simples = nom seul. Nom cliquable (`gymHTML` / `ouvrirGym`) : adresse, Itinéraire (Google Maps dir), Voir sur la carte.

