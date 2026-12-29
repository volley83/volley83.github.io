/* =====================================================================
   ASSEMBLÉE GÉNÉRALE dans l'espace club du Comité (29/12/2026, script sql/ag/supabase-ag.sql)
   - carte « Assemblée Générale » des clubs (chargeAG) : licences et voix, trésorerie, désignation du représentant,
     mandat signé en ligne ou déposé ;
   - onglet Comité « 🏛 AG » (vueAGComite) : AG (date, lieu, carte ouverte ou non), import des voix,
     suivi des représentants et des mandats, licence Dirigeant vérifiée, trésorerie forcée.
   Utilise les outils de la page (rpc, esc, $, JETON, CLUB, PWD, ongletsComite, lierSortie) et ag/ag-commun.js.
   ===================================================================== */

/* ---------- Côté club ---------- */
let AGC = null;
async function chargeAG(apercu, msg, edition) {
  const box = $('ag-club'); if (!box) return;
  if (!edition) { try { AGC = await rpc('ag_club_get', { p_jeton: JETON.get() }); } catch (e) { box.hidden = true; return; } }   // script pas lancé
  if (!AGC) { box.hidden = true; return; }
  const g = AGC.ag, c = AGC.club, mod = g.modifiable && !apercu, rep = agNomRep(c);
  const jour = new Date(g.date_ag).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', timeZone: 'Europe/Paris' });
  const tres = c.a_jour ? `<div class="msg ok small">✓ Votre club est à jour de ses obligations financières envers le Comité.</div>`
    : `<div class="msg warn small"><b>${+c.reste > 0.005 ? 'Solde à régler avant l\'Assemblée Générale : ' + esc(euros(c.reste)) + (g.tresorerie_au ? ' (bordereaux jusqu\'au ' + esc(new Date(g.tresorerie_au + 'T12:00').toLocaleDateString('fr-FR')) + ')' : '') : 'Votre situation de trésorerie est à régulariser avant l\'Assemblée Générale.'}</b><br>
        Seuls les clubs sans créance auprès du Comité à la date de l'AG peuvent y participer et voter (article 10 des statuts). En cas de difficulté ou si vous souhaitez étaler votre paiement (par exemple en plusieurs chèques encaissés à des dates différentes), contactez le trésorier du Comité : <a href="mailto:${AG_MAIL_TRESORIER}?subject=${encodeURIComponent('Règlement avant l\'AG – ' + agNomClub(c))}">${AG_MAIL_TRESORIER}</a>. <a href="#factu">Voir vos factures ›</a></div>`;
  const rappel = `<div class="msg info small">${c.rep_type === 'president' ? 'Le président doit être titulaire' : 'La personne qui représente le club doit être titulaire'} d'une <b>licence Encadrement Extension Dirigeant</b> au titre du club à la date de l'AG. ${c.rep_type === 'president' ? 'S\'il' : 'Si elle'} ne l'a pas encore, pensez à la lui faire avant le ${esc(jour)}.</div>`;
  const badgeLic = !c.rep_type ? '' : c.licence_verifiee ? '<span class="badge b-ok">✓ Licence Dirigeant vérifiée par le Comité</span>' : '<span class="badge b-wait">Licence en cours de vérification par le Comité</span>';

  let corps;
  if (!c.rep_type || edition) corps = formAG(c, mod);
  else {
    const qui = c.rep_type === 'president'
      ? `<div><b>${esc(rep)}</b>, président(e) du club · licence n° ${esc(c.rep_licence)}</div><div class="small muted">Le président représente lui-même le club : pas de mandat à signer.</div>`
      : `<div><b>${esc(rep)}</b> · licence n° ${esc(c.rep_licence)}</div><div class="small muted">Représentant(e) du club, avec un mandat du président ${esc(c.president || '')}</div>`;
    let mandat = '';
    if (c.rep_type === 'representant') {
      if (c.mandat === 'signe') mandat = `<div class="msg ok small">✓ Mandat signé en ligne par ${esc(c.mandat_signataire)} le ${esc(agHorodate(c.mandat_signe_le))}.</div>
        <div class="row"><button class="btn ghost sm" data-ag="pdf">⬇ Télécharger le mandat signé (PDF)</button>${mod ? '<button class="linkbtn" data-ag="retirer">Annuler la signature</button>' : ''}</div>`;
      else if (c.mandat === 'depose') mandat = `<div class="msg ok small">✓ Mandat signé déposé le ${esc(agHorodate(c.mandat_depose_le))}${c.mandat_par_comite ? ' (par le Comité)' : ''} : ${esc(c.mandat_fichier_nom || '')}.</div>
        <div class="row"><button class="btn ghost sm" data-ag="fichier">Voir le mandat déposé</button>${mod ? '<button class="linkbtn" data-ag="retirer">Retirer ce fichier</button>' : ''}</div>`;
      else mandat = `<div class="msg warn small"><b>Mandat à faire signer par le président.</b> Choisissez l'une des deux façons :</div>
        <div class="soon">
          <div><b>✍ Signer en ligne</b><p class="small muted" style="margin:4px 0 10px">Le président signe directement à l'écran, au doigt sur un téléphone ou une tablette. Rien à imprimer.</p>
            <button class="btn primary sm" data-ag="signer" ${mod ? '' : 'disabled'}>Signer le mandat en ligne</button></div>
          <div><b>🖨 Sur papier</b><p class="small muted" style="margin:4px 0 10px">Téléchargez le mandat pré-rempli, faites-le signer, puis déposez-le ici (photo ou PDF).</p>
            <div class="row" style="gap:8px"><button class="btn ghost sm" data-ag="vierge">⬇ Mandat à imprimer</button>
            <label class="btn ghost sm" style="${mod ? '' : 'opacity:.5;pointer-events:none'}">⬆ Déposer le mandat signé<input type="file" id="ag-file" accept="application/pdf,image/*" hidden></label></div></div>
        </div><div id="ag-sign"></div>`;
    }
    corps = `<div class="dm">${qui}<div class="row" style="gap:6px">${badgeLic}</div>${mod ? '<div><button class="linkbtn" data-ag="modifier">Modifier</button></div>' : ''}</div>${mandat}${rappel}`;
  }

  box.hidden = false;
  box.innerHTML = `<section class="card" id="ag-card" style="${!c.rep_type || c.mandat === 'a_signer' ? 'border:2px solid var(--accent)' : ''}">
    <div class="ttl"><span class="ic" aria-hidden="true">🏛</span><div><h2>${esc(g.titre)}</h2><div class="small muted">${esc(agQuand(g.date_ag))}${g.lieu ? ' · ' + esc(g.lieu) : ''}${g.adresse ? ', ' + esc(g.adresse) : ''}</div></div></div>
    ${msg ? `<div class="msg ok">${esc(msg)}</div>` : ''}
    <div class="solde"><span>Licences validées<br><b>${esc(c.licences)}</b></span><span>Voix du club<br><b>${esc(c.voix)}</b></span>
      <span style="align-self:center">${g.voix_definitives ? `<span class="badge b-ok">Voix définitives</span>` : `<span class="badge b-new">Voix provisoires</span>`}<br><span class="small muted">${esc(g.voix_source || '')}</span></span></div>
    ${g.voix_definitives ? '' : '<p class="small muted" style="margin:0">Les voix seront mises à jour avec les licences arrêtées 30 jours avant l\'Assemblée Générale (article 10 des statuts).</p>'}
    ${(AGC.jeunes || []).map(j => `<div class="small">＋ <b>${esc(j.nom)}</b> (club jeune, sans droit de vote) : représenté par la personne qui représente votre club.</div>`).join('')}
    ${tres}
    <h3 style="margin-top:4px">Qui représentera le club ?</h3>
    ${corps}
    <p class="small muted" style="margin:0">${g.modifiable ? `Modifiable jusqu'au début de l'AG. Le jour J, la personne désignée signe la feuille d'émargement à son arrivée.` : 'L\'Assemblée Générale a commencé : la désignation n\'est plus modifiable en ligne.'}${apercu ? ' <b>Aperçu Comité : lecture seule.</b>' : ''}</p>
  </section>`;

  box.onclick = async ev => {
    const b = ev.target.closest('[data-ag]'); if (!b) return;
    const a = b.dataset.ag;
    try {
      if (a === 'modifier') return chargeAG(apercu, '', true);
      if (a === 'annuler') return chargeAG(apercu);
      if (a === 'pdf' || a === 'vierge') { b.disabled = true; const doc = await agMandatPdf({ ag: g, club: { ...c, nom: agNomClub(c) }, signature: a === 'pdf' ? c.mandat_signature : null });
        doc.save(agNomFichierMandat(c)); b.disabled = false; return; }
      if (a === 'fichier') { const w = window.open('', '_blank'); const f = await rpc('ag_club_fichier', { p_jeton: JETON.get() }); if (f) agOuvrirFichier(f, w); else if (w) w.close(); return; }
      if (a === 'retirer') { if (!confirm(c.mandat === 'signe' ? 'Annuler la signature du mandat ? Il faudra le signer à nouveau.' : 'Retirer le mandat déposé ?')) return;
        await rpc('ag_club_retirer_mandat', { p_jeton: JETON.get() }); return chargeAG(apercu, c.mandat === 'signe' ? 'Signature annulée.' : 'Fichier retiré.'); }
      if (a === 'signer') return panneauSignature(apercu);
    } catch (e) { alert(e.message); b.disabled = false; }
  };
  const fi = $('ag-file');
  if (fi) fi.onchange = async () => {
    try { const f = await agLireFichier(fi.files[0]);
      await rpc('ag_club_deposer', { p_jeton: JETON.get(), p_nom: f.nom, p_type: f.type, p_data: f.data });
      chargeAG(apercu, 'Mandat signé déposé. Merci !'); }
    catch (e) { alert(e.message); fi.value = ''; }
  };
  const fm = $('ag-form');
  if (fm) {
    const maj = () => { const p = fm.rep_type.value === 'president'; $('ag-pres-bloc').hidden = p || !fm.rep_type.value; $('ag-rep-bloc').hidden = !fm.rep_type.value;
      $('ag-rep-titre').textContent = p ? 'Président(e) du club' : 'Personne qui représentera le club'; };
    fm.onchange = maj; maj();
    fm.onsubmit = async ev => {
      ev.preventDefault(); const er = $('ag-err'); er.hidden = true;
      const t = fm.rep_type.value, pre = fm.rep_prenom.value.trim(), nom = fm.rep_nom.value.trim();
      const p = { rep_type: t, rep_prenom: pre, rep_nom: nom, rep_licence: fm.rep_licence.value, president: t === 'president' ? `${pre} ${nom.toUpperCase()}` : fm.president.value.trim() };
      if (t === 'representant' && c.mandat !== 'a_signer' && c.mandat !== 'aucun' && (pre.toLowerCase() !== (c.rep_prenom || '').toLowerCase() || nom.toUpperCase() !== (c.rep_nom || '') || p.rep_licence.replace(/\D/g, '') !== (c.rep_licence || ''))
          && !confirm('Vous changez de représentant : le mandat déjà signé sera annulé et devra être signé à nouveau. Continuer ?')) return;
      try { await rpc('ag_club_designer', { p_jeton: JETON.get(), p });
        chargeAG(apercu, t === 'president' ? 'C\'est noté : le président représentera le club.' : 'Représentant enregistré. Il reste à faire signer le mandat par le président.'); }
      catch (e) { er.textContent = e.message; er.hidden = false; }
    };
  }
}

function formAG(c, mod) {
  const t = c.rep_type || '';
  return `<form id="ag-form" class="dm" style="gap:12px">
    <div class="vch" role="radiogroup" aria-label="Qui représentera le club ?">
      <label style="white-space:normal;text-align:left"><input style="width:auto;flex:none" type="radio" name="rep_type" value="president" ${t === 'president' ? 'checked' : ''} required> Le président / la présidente</label>
      <label style="white-space:normal;text-align:left"><input style="width:auto;flex:none" type="radio" name="rep_type" value="representant" ${t === 'representant' ? 'checked' : ''}> Un autre dirigeant du club, avec un mandat</label></div>
    <div id="ag-pres-bloc" hidden><div class="field"><label for="ag-pres">Président(e) du club, qui signera le mandat (prénom et nom)</label><input id="ag-pres" name="president" value="${esc(c.president || '')}" autocomplete="off"></div></div>
    <div id="ag-rep-bloc" hidden style="display:flex;flex-direction:column;gap:10px">
      <div class="lab" id="ag-rep-titre">Personne qui représentera le club</div>
      <div class="grid2">
        <div class="field"><label for="ag-pre">Prénom</label><input id="ag-pre" name="rep_prenom" value="${esc(c.rep_prenom || '')}" autocomplete="off"></div>
        <div class="field"><label for="ag-nom">Nom</label><input id="ag-nom" name="rep_nom" value="${esc(c.rep_nom || '')}" autocomplete="off"></div>
        <div class="field"><label for="ag-lic">N° de licence FF Volley</label><input id="ag-lic" name="rep_licence" inputmode="numeric" value="${esc(c.rep_licence || '')}" autocomplete="off"></div>
      </div>
      <div class="msg info small">La personne qui représente le club doit être titulaire d'une <b>licence Encadrement Extension Dirigeant</b> au titre du club à la date de l'AG. Si elle ne l'a pas encore, pensez à la lui faire avant l'Assemblée Générale.</div>
    </div>
    <div class="msg err" id="ag-err" hidden></div>
    <div class="row"><button class="btn primary" type="submit" ${mod ? '' : 'disabled'}>Enregistrer</button>${c.rep_type ? '<button class="btn ghost" type="button" data-ag="annuler">Annuler</button>' : ''}</div>
  </form>`;
}

function panneauSignature(apercu) {
  const c = AGC.club, box = $('ag-sign'); if (!box) return;
  box.innerHTML = `<div class="dm" style="gap:12px;border-color:var(--blue)">
    <div class="t">Signature du mandat par le président</div>
    <p class="small" style="margin:0">Je soussigné(e), président(e) de <b>${esc(agNomClub(c))}</b>, donne mandat à <b>${esc(agNomRep(c))}</b> (licence n° ${esc(c.rep_licence)}) pour représenter le club à l'${esc(AGC.ag.titre)} du ${esc(agQuand(AGC.ag.date_ag))}.</p>
    <div class="grid2"><div class="field"><label for="ag-sig-nom">Nom du président / de la présidente</label><input id="ag-sig-nom" value="${esc(c.president || '')}"></div>
      <div class="field"><label for="ag-sig-lieu">Fait à</label><input id="ag-sig-lieu" placeholder="Ville"></div></div>
    <div class="field"><label>Signature (au doigt, au stylet ou à la souris)</label>
      <canvas id="ag-pad" style="width:100%;max-width:560px;height:190px;border:1.5px dashed #9AA8C2;border-radius:10px;background:#fff;cursor:crosshair"></canvas>
      <div><button class="linkbtn" type="button" id="ag-pad-x">Effacer et recommencer</button></div></div>
    <label class="chk"><input type="checkbox" id="ag-sig-ok"> Je certifie être le président (ou la présidente) du club et donner ce mandat.</label>
    <div class="msg err" id="ag-sig-err" hidden></div>
    <div class="row"><button class="btn primary" id="ag-sig-go">Valider la signature</button><button class="btn ghost" id="ag-sig-no">Annuler</button></div></div>`;
  const pad = agPadSignature($('ag-pad'));
  $('ag-pad-x').onclick = () => pad.effacer();
  $('ag-sig-no').onclick = () => { box.innerHTML = ''; };
  $('ag-sig-go').onclick = async () => {
    const er = $('ag-sig-err'); er.hidden = true;
    const ko = t => { er.textContent = t; er.hidden = false; };
    if (!$('ag-sig-nom').value.trim()) return ko('Indiquez le nom du président.');
    if (!$('ag-sig-lieu').value.trim()) return ko('Indiquez la ville (« Fait à »).');
    if (pad.vide()) return ko('Signez dans le cadre.');
    if (!$('ag-sig-ok').checked) return ko('Cochez la case de certification.');
    $('ag-sig-go').disabled = true;
    try { await rpc('ag_club_signer', { p_jeton: JETON.get(), p_signataire: $('ag-sig-nom').value.trim(), p_fait_a: $('ag-sig-lieu').value.trim(), p_signature: pad.image() });
      chargeAG(apercu, 'Mandat signé. Vous pouvez le télécharger en PDF.'); }
    catch (e) { ko(e.message); $('ag-sig-go').disabled = false; }
  };
  box.scrollIntoView({ behavior: 'smooth', block: 'center' });
}

/* ---------- Comité › AG ---------- */
let AGA = null, AG_EDIT = null, AG_IMPORT = null;
async function vueAGComite(msg) {
  $('app').onclick = null; $('app').onchange = null;
  $('app').innerHTML = ongletsComite('ag') + '<div class="muted">Chargement…</div>'; lierSortie();
  try { AGA = await rpc('ag_admin_get', { pwd: PWD }); }
  catch (e) { $('app').innerHTML = ongletsComite('ag') + `<div class="msg err">${esc(/function|schema cache/i.test(e.message) ? 'Le script sql/ag/supabase-ag.sql n\'a pas encore été lancé dans Supabase.' : e.message)}</div>`; lierSortie(); return; }
  const g = AGA.ag;
  if (!g || AG_EDIT === 'ag') return formAGComite(g, msg);
  const L = AGA.clubs || [], actifs = L.filter(c => c.dans_export), cj = c => !!c.partenaire_numero;
  const votants = actifs.filter(c => !cj(c)), nbC = actifs.length, nbV = actifs.reduce((s, c) => s + (+c.voix || 0), 0);
  const designes = votants.filter(c => c.rep_type).length, aMandat = votants.filter(c => c.rep_type === 'representant'), signes = aMandat.filter(c => c.mandat === 'signe' || c.mandat === 'depose').length;
  const verif = votants.filter(c => c.rep_type && c.licence_verifiee).length, pasAJour = votants.filter(c => !c.a_jour);
  const parNum = Object.fromEntries(L.map(c => [c.numero, c]));
  // ordre : clubs par nom, chaque club jeune sous son club partenaire
  const ordre = [];
  L.filter(c => !cj(c) || !parNum[c.partenaire_numero]).forEach(c => { ordre.push(c); L.filter(j => j.partenaire_numero === c.numero).forEach(j => ordre.push(j)); });

  const tres = c => {
    if (cj(c)) return '<span class="small muted">avec son club partenaire</span>';
    const auto = c.tresorerie === 'auto';
    const b = c.a_jour ? '<span class="badge b-ok">À jour</span>' : `<span class="badge b-bad">${+c.reste > 0.005 ? 'Reste ' + esc(euros(c.reste)) : 'Pas à jour'}</span>`;
    return `${b}${!auto ? ' <span class="small muted">(forcé)</span>' : !c.club ? ' <span class="small muted">(pas de facturation)</span>' : +c.reste < -0.005 ? ` <span class="small muted">(avoir ${esc(euros(-c.reste))})</span>` : ''}
      <div><select data-agt="${c.id}" aria-label="Trésorerie – ${esc(agNomClub(c))}" style="font-size:13px;padding:4px 6px;margin-top:4px;width:auto">
        <option value="auto" ${auto ? 'selected' : ''}>Calcul automatique</option><option value="ok" ${c.tresorerie === 'ok' ? 'selected' : ''}>Forcer « à jour »</option><option value="non" ${c.tresorerie === 'non' ? 'selected' : ''}>Forcer « pas à jour »</option></select></div>`;
  };
  const repr = c => {
    if (cj(c)) return `<span class="small muted">Représenté par le délégué de ${esc(agNomClub(parNum[c.partenaire_numero] || { nom: c.partenaire_numero }))}</span>`;
    if (!c.rep_type) return '<span class="badge b-no">Pas encore désigné</span>';
    return `<b>${esc(agNomRep(c))}</b> <span class="small muted">· lic. ${esc(c.rep_licence)}</span><div class="small muted">${c.rep_type === 'president' ? 'Président(e)' : 'Représentant · mandat de ' + esc(c.president || '?')}${c.rep_par_comite ? ' · saisi par le Comité' : ''}</div>`;
  };
  const mand = c => {
    if (cj(c) || !c.rep_type) return '';
    if (c.mandat === 'president') return '<span class="small muted">Pas de mandat</span>';
    if (c.mandat === 'a_signer') return '<span class="badge b-new">À signer</span>';
    return `<span class="badge b-ok">${c.mandat === 'signe' ? 'Signé en ligne' : 'Déposé'}</span><div class="small muted">${esc(agHorodate(c.mandat === 'signe' ? c.mandat_signe_le : c.mandat_depose_le))}${c.mandat_par_comite ? ' · par le Comité' : ''}</div>
      <button class="linkbtn" data-agm="${c.id}">${c.mandat === 'signe' ? 'PDF du mandat' : 'Voir le fichier'}</button>`;
  };
  const ligne = c => `<tr style="${cj(c) ? 'background:#FAFBFD' : ''}${!c.dans_export ? ';opacity:.6' : ''}">
    <td data-l="Club">${cj(c) ? '<span class="muted">↳ </span>' : ''}<b>${esc(agNomClub(c))}</b><div class="small muted">n° ${esc(c.numero)}${c.club ? ' · ' + esc(c.club) : ' · <span title="Pas de compte dans l\'espace club : le Comité saisit pour lui">sans espace club</span>'}${!c.dans_export ? ' · <b style="color:var(--bad)">absent du dernier export</b>' : ''}</div></td>
    <td data-l="Voix" class="r"><b>${esc(c.voix)}</b><div class="small muted">${esc(c.licences)} lic.</div></td>
    <td data-l="Trésorerie">${tres(c)}</td>
    <td data-l="Représentation">${repr(c)}</td>
    <td data-l="Mandat">${mand(c)}</td>
    <td data-l="Licence Dirigeant">${!cj(c) && c.rep_type ? `<label class="chk" style="font-size:13px"><input type="checkbox" data-agl="${c.id}" ${c.licence_verifiee ? 'checked' : ''}> Vérifiée</label>` : ''}</td>
    <td data-l=""><button class="btn ghost sm" data-age="${c.id}">Modifier</button></td></tr>
    ${AG_EDIT === c.id ? `<tr><td colspan="7" style="background:#F7FAFF">${formClubComite(c, L)}</td></tr>` : ''}`;
  const ecart = g.voix_total_export != null && g.voix_total_export !== nbV;

  $('app').innerHTML = ongletsComite('ag') + `
    ${msg ? `<div class="msg ok">${esc(msg)}</div>` : ''}
    <section class="card">
      <div class="row" style="justify-content:space-between;align-items:flex-start">
        <div><h1 style="font-size:30px">${esc(g.titre)}</h1><div class="muted">${esc(agQuand(g.date_ag))}${g.lieu ? ' · ' + esc(g.lieu) : ''}${g.adresse ? ', ' + esc(g.adresse) : ''}</div></div>
        <div class="row"><button class="btn ghost sm" id="ag-mod">Modifier l'AG</button></div></div>
      <div class="row">${g.visible_clubs ? '<span class="badge b-ok">Carte visible dans l\'espace des clubs</span>' : '<span class="badge b-no">Carte cachée aux clubs</span>'}
        <button class="btn ${g.visible_clubs ? 'ghost' : 'ok'} sm" id="ag-vis">${g.visible_clubs ? 'Masquer la carte aux clubs' : 'Ouvrir la carte aux clubs'}</button>
        <span class="small muted">Vérifie la carte avec « 👁 Voir son espace » (onglet Accès des clubs).</span></div>
      <div class="small muted">Trésorerie : ${g.tresorerie_au ? 'bordereaux datés jusqu\'au <b>' + esc(new Date(g.tresorerie_au + 'T12:00').toLocaleDateString('fr-FR')) + '</b> (date de la convocation) ; un bordereau envoyé après n\'empêche pas de participer à l\'AG.' : 'tous les bordereaux envoyés.'}</div>
      <div class="row">${g.voix_definitives ? '<span class="badge b-ok">Voix définitives</span>' : '<span class="badge b-new">Voix provisoires</span>'}<span class="small muted">${esc(g.voix_source || 'aucun export importé')}</span>
        <button class="btn ghost sm" id="ag-imp">⬆ Importer un export des voix</button></div>
      ${ecart ? `<div class="msg warn small">Le total des voix de la liste (${nbV}) ne correspond pas au total de l'export (${g.voix_total_export}) : vérifie les lignes.</div>` : ''}
      <div id="ag-import"></div>
    </section>
    <section class="card">
      <div class="solde">
        <span>Clubs<br><b>${nbC}</b></span><span>Voix<br><b>${nbV}</b></span>
        <span>Quorum (moitié des clubs)<br><b>${agQuorum(nbC)} clubs</b></span><span>Moitié des voix<br><b>${agQuorum(nbV)} voix</b></span></div>
      <div class="row">
        <span class="badge ${designes === votants.length ? 'b-ok' : 'b-new'}">${designes} / ${votants.length} représentants désignés</span>
        <span class="badge ${signes === aMandat.length ? 'b-ok' : 'b-new'}">${signes} / ${aMandat.length} mandats signés</span>
        <span class="badge ${verif === designes ? 'b-ok' : 'b-new'}">${verif} / ${designes} licences Dirigeant vérifiées</span>
        <span class="badge ${pasAJour.length ? 'b-bad' : 'b-ok'}">${pasAJour.length ? pl(pasAJour.length, 'club pas à jour', 'clubs pas à jour') : 'Tous les clubs à jour'}</span></div>
      <p class="small muted" style="margin:0">Les clubs jeunes (CJ) comptent dans le nombre de clubs mais n'ont pas de voix : ils sont représentés par le délégué de leur club partenaire. Trésorerie : bordereaux envoyés jusqu'à la date de la convocation, moins les paiements enregistrés ; tu peux forcer « à jour » (paiement étalé accepté, chèques reçus…) ou « pas à jour ».</p>
      <table class="tbl"><thead><tr><th>Club</th><th class="r">Voix</th><th>Trésorerie</th><th>Représentation</th><th>Mandat</th><th>Licence</th><th></th></tr></thead>
        <tbody>${ordre.map(ligne).join('')}</tbody></table>
    </section>`;
  lierSortie();
  $('ag-mod').onclick = () => { AG_EDIT = 'ag'; vueAGComite(); };
  $('ag-vis').onclick = async () => {
    if (!g.visible_clubs && !confirm('Ouvrir la carte « Assemblée Générale » dans l\'espace de tous les clubs de la liste ?')) return;
    try { await rpc('ag_admin_visible', { pwd: PWD, p_id: g.id, p_visible: !g.visible_clubs }); vueAGComite(g.visible_clubs ? 'Carte masquée aux clubs.' : 'Carte ouverte : les clubs la voient en haut de leur espace club.'); } catch (e) { alert(e.message); } };
  $('ag-imp').onclick = () => panneauImport(g);
  if (AG_IMPORT) panneauImport(g, AG_IMPORT);

  $('app').onchange = async ev => {
    let t;
    if ((t = ev.target.closest('[data-agt]'))) { try { await rpc('ag_admin_club', { pwd: PWD, p_id: +t.dataset.agt, p: { tresorerie: t.value } }); vueAGComite('Trésorerie mise à jour.'); } catch (e) { alert(e.message); } return; }
    if ((t = ev.target.closest('[data-agl]'))) { try { await rpc('ag_admin_club', { pwd: PWD, p_id: +t.dataset.agl, p: { licence_verifiee: t.checked } }); vueAGComite(t.checked ? 'Licence Dirigeant notée comme vérifiée.' : 'Vérification retirée.'); } catch (e) { alert(e.message); t.checked = !t.checked; } return; }
    if ((t = ev.target.closest('#agc-file'))) { const id = +t.dataset.id;
      try { const f = await agLireFichier(t.files[0]); await rpc('ag_admin_deposer', { pwd: PWD, p_id: id, p_nom: f.nom, p_type: f.type, p_data: f.data }); AG_EDIT = null; vueAGComite('Mandat déposé.'); }
      catch (e) { alert(e.message); t.value = ''; } }
  };
  $('app').onclick = async ev => {
    let b;
    if ((b = ev.target.closest('[data-age]'))) { AG_EDIT = AG_EDIT === +b.dataset.age ? null : +b.dataset.age; return vueAGComite(); }
    if ((b = ev.target.closest('[data-agm]'))) {
      const c = L.find(x => x.id === +b.dataset.agm), w = c.mandat === 'depose' ? window.open('', '_blank') : null;
      try { const m = await rpc('ag_admin_mandat', { pwd: PWD, p_id: c.id });
        if (c.mandat === 'depose' && m.fichier) agOuvrirFichier(m.fichier, w);
        else { const doc = await agMandatPdf({ ag: g, club: { ...c, nom: agNomClub(c) }, signature: m.signature }); doc.save(agNomFichierMandat(c)); } }
      catch (e) { if (w) w.close(); alert(e.message); } return; }
    if ((b = ev.target.closest('[data-agx]'))) { const id = +b.dataset.id, a = b.dataset.agx, c = L.find(x => x.id === id);
      try {
        if (a === 'fermer') { AG_EDIT = null; return vueAGComite(); }
        if (a === 'vierge') { const doc = await agMandatPdf({ ag: g, club: { ...c, nom: agNomClub(c) }, signature: null }); return doc.save(agNomFichierMandat(c)); }
        if (a === 'retirer') { if (!confirm('Retirer le mandat (signature ou fichier) ?')) return; await rpc('ag_admin_retirer_mandat', { pwd: PWD, p_id: id }); AG_EDIT = null; return vueAGComite('Mandat retiré.'); }
        if (a === 'effacer') { if (!confirm('Effacer la désignation (représentant, mandat, vérification de licence) ?')) return; await rpc('ag_admin_club', { pwd: PWD, p_id: id, p: { designation: { rep_type: null } } }); AG_EDIT = null; return vueAGComite('Désignation effacée.'); }
        if (a === 'supprimer') { if (!confirm('Supprimer ce club de la liste de l\'AG ?')) return; await rpc('ag_admin_club', { pwd: PWD, p_id: id, p: { supprimer: true } }); AG_EDIT = null; return vueAGComite('Club retiré de la liste.'); }
        if (a === 'partenaire') { await rpc('ag_admin_club', { pwd: PWD, p_id: id, p: { partenaire_numero: $('agc-part').value } }); AG_EDIT = null; return vueAGComite('Rattachement enregistré.'); }
        if (a === 'designer') { const t = document.querySelector('input[name="agc-type"]:checked'), pre = $('agc-pre').value.trim(), nom = $('agc-nom').value.trim();
          if (!t) return alert('Choisis : président ou représentant.');
          const p = { rep_type: t.value, rep_prenom: pre, rep_nom: nom, rep_licence: $('agc-lic').value, president: t.value === 'president' ? `${pre} ${nom.toUpperCase()}` : $('agc-pres').value.trim() };
          await rpc('ag_admin_club', { pwd: PWD, p_id: id, p: { designation: p } }); AG_EDIT = null; return vueAGComite('Désignation enregistrée.'); }
      } catch (e) { alert(e.message); } }
  };
}

function formClubComite(c, L) {
  const cj = !!c.partenaire_numero;
  return `<div style="display:flex;flex-direction:column;gap:12px;padding:6px 0">
    <div class="row"><b>${esc(agNomClub(c))}</b><button class="linkbtn" data-agx="fermer" data-id="${c.id}">Fermer</button></div>
    <div class="row"><label class="small" for="agc-part"><b>Club jeune rattaché à</b></label>
      <select id="agc-part" style="width:auto"><option value="">— Non (club avec droit de vote) —</option>${L.filter(x => x.id !== c.id && !x.partenaire_numero).map(x => `<option value="${esc(x.numero)}" ${c.partenaire_numero === x.numero ? 'selected' : ''}>${esc(agNomClub(x))}</option>`).join('')}</select>
      <button class="btn ghost sm" data-agx="partenaire" data-id="${c.id}">Enregistrer</button></div>
    ${cj ? '' : `<div class="dm" style="gap:10px"><div class="t">Représentation (saisie par le Comité, ex. mandat reçu par mail)</div>
      <div class="vch"><label><input type="radio" name="agc-type" value="president" ${c.rep_type === 'president' ? 'checked' : ''}> Le président</label><label><input type="radio" name="agc-type" value="representant" ${c.rep_type === 'representant' ? 'checked' : ''}> Un représentant avec mandat</label></div>
      <div class="grid2"><div class="field"><label for="agc-pre">Prénom</label><input id="agc-pre" value="${esc(c.rep_prenom || '')}"></div><div class="field"><label for="agc-nom">Nom</label><input id="agc-nom" value="${esc(c.rep_nom || '')}"></div>
        <div class="field"><label for="agc-lic">N° de licence</label><input id="agc-lic" inputmode="numeric" value="${esc(c.rep_licence || '')}"></div>
        <div class="field"><label for="agc-pres">Président(e) signataire du mandat</label><input id="agc-pres" value="${esc(c.president || '')}"></div></div>
      <div class="row"><button class="btn primary sm" data-agx="designer" data-id="${c.id}">Enregistrer la désignation</button>${c.rep_type ? `<button class="btn red sm" data-agx="effacer" data-id="${c.id}">Effacer la désignation</button>` : ''}</div>
      ${c.rep_type === 'representant' ? `<div class="row"><button class="btn ghost sm" data-agx="vierge" data-id="${c.id}">⬇ Mandat pré-rempli à imprimer</button>
        <label class="btn ghost sm">⬆ Déposer un mandat signé<input type="file" id="agc-file" data-id="${c.id}" accept="application/pdf,image/*" hidden></label>
        ${c.mandat === 'signe' || c.mandat === 'depose' ? `<button class="btn red sm" data-agx="retirer" data-id="${c.id}">Retirer le mandat</button>` : ''}</div>` : ''}</div>`}
    ${!c.dans_export ? `<div><button class="btn red sm" data-agx="supprimer" data-id="${c.id}">Supprimer ce club de la liste</button></div>` : ''}
  </div>`;
}

function formAGComite(g, msg) {
  g = g || { titre: 'Assemblée Générale', date_locale: '', lieu: '', adresse: '', ville: '' };
  $('app').innerHTML = ongletsComite('ag') + `${msg ? `<div class="msg ok">${esc(msg)}</div>` : ''}
    <form class="card" id="agf" style="max-width:760px"><h2>${g.id ? 'Modifier l\'Assemblée Générale' : 'Nouvelle Assemblée Générale'}</h2>
      <div class="field"><label for="agf-t">Titre</label><input id="agf-t" name="titre" value="${esc(g.titre)}" required></div>
      <div class="grid2"><div class="field"><label for="agf-d">Date et heure</label><input id="agf-d" name="date" type="datetime-local" value="${esc(g.date_locale || '')}" required></div>
        <div class="field"><label for="agf-v">Ville (texte du mandat)</label><input id="agf-v" name="ville" value="${esc(g.ville || '')}"></div>
        <div class="field"><label for="agf-tr">Trésorerie : bordereaux pris en compte jusqu'au (date de la convocation)</label><input id="agf-tr" name="tresorerie_au" type="date" value="${esc(g.tresorerie_au || '')}"></div></div>
      <div class="field"><label for="agf-l">Lieu</label><input id="agf-l" name="lieu" value="${esc(g.lieu || '')}"></div>
      <div class="field"><label for="agf-a">Adresse</label><input id="agf-a" name="adresse" value="${esc(g.adresse || '')}"></div>
      <div class="msg err" id="agf-err" hidden></div>
      <div class="row"><button class="btn primary" type="submit">Enregistrer</button>${g.id ? '<button class="btn ghost" type="button" id="agf-x">Annuler</button>' : ''}</div></form>`;
  lierSortie();
  if ($('agf-x')) $('agf-x').onclick = () => { AG_EDIT = null; vueAGComite(); };
  $('agf').onsubmit = async ev => { ev.preventDefault(); const f = ev.target;
    try { await rpc('ag_admin_save', { pwd: PWD, p: { id: g.id, titre: f.titre.value, date: f.date.value, lieu: f.lieu.value, adresse: f.adresse.value, ville: f.ville.value, tresorerie_au: f.tresorerie_au.value } });
      AG_EDIT = null; vueAGComite('Assemblée Générale enregistrée.'); }
    catch (e) { $('agf-err').textContent = e.message; $('agf-err').hidden = false; } };
}

// Import de l'export fédéral : coller le texte du PDF (ou des lignes Excel / CSV), relire, corriger si besoin, importer
function panneauImport(g, etat) {
  const box = $('ag-import'); AG_IMPORT = etat || { txt: '' };
  const lu = AG_IMPORT.lu;
  box.innerHTML = `<div class="dm" style="gap:10px;border-color:var(--blue)">
    <div class="t">Importer l'export fédéral « Nombre de voix par club »</div>
    <p class="small muted" style="margin:0">Ouvre le PDF de l'export, sélectionne tout (Ctrl + A), copie et colle ici. Tu peux aussi coller des lignes Excel ou CSV (n°, nom, …, licences validées, voix). Les représentants déjà désignés et les mandats sont conservés.</p>
    <textarea id="agi-t" style="min-height:140px;font-family:ui-monospace,Menlo,Consolas,monospace;font-size:13px" placeholder="0833304 GSD DU VAR DE VOLLEY-BALL 52 28 24 2&#10;…">${esc(AG_IMPORT.txt)}</textarea>
    <div class="row"><button class="btn primary sm" id="agi-lire">Lire l'export</button><button class="btn ghost sm" id="agi-x">Fermer</button></div>
    ${lu ? `<div>${lu.rows.length ? `<table class="tbl"><thead><tr><th>N°</th><th>Club</th><th class="r">Licences validées</th><th class="r">Voix</th><th></th></tr></thead><tbody>
      ${lu.rows.map((r, i) => `<tr><td data-l="N°">${esc(r.numero)}</td><td data-l="Club">${esc(r.nom)}${r.cj ? ' <span class="badge b-no">club jeune</span>' : ''}</td>
        <td data-l="Licences" class="r"><input data-agi="${i}" data-k="licences" type="number" min="0" value="${r.licences}" style="width:90px;padding:4px 6px"></td>
        <td data-l="Voix" class="r"><input data-agi="${i}" data-k="voix" type="number" min="0" value="${r.voix}" style="width:70px;padding:4px 6px"></td>
        <td data-l="">${r.doute ? `<span class="badge b-bad" title="Selon le barème des statuts : ${agBareme(r.licences)} voix">À vérifier (barème : ${agBareme(r.licences)})</span>` : ''}</td></tr>`).join('')}</tbody></table>
      <div class="row small" style="margin-top:8px"><b>${lu.rows.length} clubs · ${lu.rows.reduce((s, r) => s + (+r.voix || 0), 0)} voix</b>${lu.total != null ? ` · total de l'export : <b>${lu.total}</b> ${lu.total === lu.rows.reduce((s, r) => s + (+r.voix || 0), 0) ? '<span class="badge b-ok">✓ identique</span>' : '<span class="badge b-bad">différent : vérifie les lignes</span>'}` : ''}</div>
      <p class="small muted">Une ligne « à vérifier » a des voix qui ne suivent pas le barème des statuts, souvent parce qu'une case vide du PDF a disparu au copier-coller (ex. licences événementielles seules : 0 voix). Corrige-la avant d'importer.</p>
      <div class="grid2"><div class="field"><label for="agi-src">Source (affichée aux clubs)</label><input id="agi-src" value="${esc(AG_IMPORT.src || ('export fédéral du ' + (lu.date || new Date().toLocaleDateString('fr-FR'))))}"></div>
        <label class="chk" style="align-self:end"><input type="checkbox" id="agi-def" ${AG_IMPORT.def ? 'checked' : ''}> Voix définitives (licences arrêtées 30 jours avant l'AG)</label></div>
      <div class="row" style="margin-top:8px"><button class="btn ok" id="agi-go">Importer ${lu.rows.length} clubs</button></div>`
      : '<div class="msg err small">Aucune ligne de club reconnue (une ligne doit commencer par le n° d\'affiliation à 7 chiffres).</div>'}</div>` : ''}</div>`;
  $('agi-x').onclick = () => { AG_IMPORT = null; box.innerHTML = ''; };
  $('agi-lire').onclick = () => { AG_IMPORT = { txt: $('agi-t').value, lu: agLireExport($('agi-t').value) }; panneauImport(g, AG_IMPORT); };
  box.oninput = ev => { const t = ev.target;
    if (t.dataset.agi != null) { const r = AG_IMPORT.lu.rows[+t.dataset.agi]; r[t.dataset.k] = +t.value || 0; r.doute = r.voix !== agBareme(r.licences); }
    if (t.id === 'agi-src') AG_IMPORT.src = t.value; if (t.id === 'agi-def') AG_IMPORT.def = t.checked; if (t.id === 'agi-t') AG_IMPORT.txt = t.value; };
  box.onchange = ev => { if (ev.target.dataset.agi != null) panneauImport(g, AG_IMPORT); };
  if ($('agi-go')) $('agi-go').onclick = async () => {
    const rows = AG_IMPORT.lu.rows, tot = rows.reduce((s, r) => s + (+r.voix || 0), 0);
    if (rows.some(r => r.doute) && !confirm('Des lignes sont encore « à vérifier ». Importer quand même ?')) return;
    if (!confirm(`Importer ${rows.length} clubs (${tot} voix) ? Les clubs absents de cet export seront retirés de la liste (ou marqués « absent » s'ils ont déjà un représentant).`)) return;
    try { const n = await rpc('ag_admin_import', { pwd: PWD, p_id: g.id, p_source: $('agi-src').value, p_definitives: $('agi-def').checked, p_total: AG_IMPORT.lu.total,
        p_clubs: rows.map(r => ({ numero: r.numero, nom: r.nom, licences: r.licences, voix: r.voix })) });
      AG_IMPORT = null; vueAGComite(`${n} clubs importés.`); }
    catch (e) { alert(e.message); }
  };
}
