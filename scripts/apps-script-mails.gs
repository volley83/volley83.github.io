/**
 * Envoi des mails automatiques du site du Comité (volley83.fr) par le Gmail du Comité.
 *
 * À installer UNE fois, connecté au compte Google volley83@gmail.com :
 *  1. Aller sur https://script.google.com › « Nouveau projet », le nommer « Mails du site volley83 ».
 *  2. Remplacer tout le contenu par ce fichier, puis Enregistrer (icône disquette).
 *  3. Roue dentée « Paramètres du projet » › « Propriétés du script » › Ajouter :
 *       nom : MAIL_CLE   valeur : la clé affichée à la fin du script SQL supabase-modifications.sql
 *  4. Revenir à l'éditeur, choisir la fonction « installer » dans la liste en haut, puis « Exécuter ».
 *     Google demande l'autorisation (compte volley83@gmail.com › Paramètres avancés › Accéder au projet › Autoriser).
 *  C'est tout : la fonction « envoyer » tourne ensuite toute seule toutes les 5 minutes.
 *
 * Le script lit la file d'attente « mail_file » dans Supabase (fonction mail_lot, protégée par la clé),
 * envoie chaque mail depuis volley83@gmail.com, puis le marque comme envoyé (mail_fait).
 * Quota Gmail d'un compte gratuit : environ 100 destinataires par jour.
 */
const SUPABASE_URL = 'https://nssdhgpvkdbgdewsnlgl.supabase.co';
const SUPABASE_KEY = 'sb_publishable_GeMMc45mQbDOq-ZkU5vXZw_lYJe9KXf';   // clé publique, déjà présente dans les pages du site

function rpc_(fn, args) {
  const r = UrlFetchApp.fetch(SUPABASE_URL + '/rest/v1/rpc/' + fn, {
    method: 'post', contentType: 'application/json', muteHttpExceptions: true,
    headers: { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + SUPABASE_KEY },
    payload: JSON.stringify(args)
  });
  if (r.getResponseCode() >= 300) throw new Error(fn + ' : ' + r.getContentText());
  const t = r.getContentText();
  return t ? JSON.parse(t) : null;
}

function envoyer() {
  const cle = PropertiesService.getScriptProperties().getProperty('MAIL_CLE');
  if (!cle) throw new Error('Propriété MAIL_CLE manquante (Paramètres du projet › Propriétés du script)');
  const lot = rpc_('mail_lot', { p_cle: cle }) || [];
  lot.forEach(m => {
    let erreur = '';
    try {
      const opt = { htmlBody: m.html, name: 'Comité du Var de Volley-Ball', replyTo: 'volley83@gmail.com' };
      if (m.cci) opt.bcc = m.cci;
      GmailApp.sendEmail(m.a, m.sujet, m.texte, opt);
    } catch (e) { erreur = String(e && e.message || e) || 'erreur'; }
    rpc_('mail_fait', { p_cle: cle, p_id: m.id, p_erreur: erreur });
  });
}

// À exécuter une seule fois : crée le déclencheur « toutes les 5 minutes » (et supprime un éventuel ancien)
function installer() {
  ScriptApp.getProjectTriggers().filter(t => t.getHandlerFunction() === 'envoyer').forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('envoyer').timeBased().everyMinutes(5).create();
  envoyer();
}
