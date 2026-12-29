/* Assemblées Générales du Comité : code COMMUN (29/12/2026)
   - mandat de représentation en PDF (même papier à en-tête que la page « Commission des pouvoirs ») ;
   - lecture de l'export fédéral « Nombre de voix par club » (texte copié du PDF, ou CSV / Excel copié-collé) ;
   - barème des voix (statuts, article 10c), quorum.
   Utilisé par l'espace club du Comité (carte des clubs et onglet Comité « AG »), et plus tard par la page d'émargement.
   Nécessite jsPDF (window.jspdf) pour les PDF. */

const AG_MAIL_TRESORIER = 'tresorier@volley83.fr';

// « lundi 25 janvier 2027 à 20 h 30 »
function agQuand(iso, avecHeure = true) {
  if (!iso) return '';
  const d = new Date(iso), j = d.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric', timeZone: 'Europe/Paris' });
  if (!avecHeure) return j;
  const h = d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit', timeZone: 'Europe/Paris' }).replace(':', ' h ');
  return j + ' à ' + h;
}
// « 29/12/2026 à 14 h 05 »
const agHorodate = iso => { if (!iso) return ''; const d = new Date(iso);
  return d.toLocaleDateString('fr-FR', { timeZone: 'Europe/Paris' }) + ' à ' + d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit', timeZone: 'Europe/Paris' }).replace(':', ' h '); };

// Barème des voix (statuts, article 10c) : 2 à 150 licences → licences / 20 + 1 ; au-delà → licences / 50 + 5,5 ; arrondi à l'entier le plus proche
const agBareme = l => { l = +l || 0; return l < 2 ? 0 : Math.round(l <= 150 ? l / 20 + 1 : l / 50 + 5.5); };
// Quorum : la moitié (arrondie au-dessus), comme sur la page « Commission des pouvoirs » (24 clubs → 12, 141 voix → 71)
const agQuorum = n => Math.ceil((+n || 0) / 2);
const agNomRep = c => c && c.rep_nom ? `${c.rep_prenom || ''} ${c.rep_nom}`.trim() : '';
// Nom affiché d'une ligne : celui de l'espace club s'il est relié, sinon celui de l'export
const agNomClub = c => c.club_nom || c.nom;

/* ---------- Lecture de l'export fédéral ----------
   Texte copié du PDF « Nombre de voix par club » : « 0839914 VOLLEY CLUB HYERES/… 505 14 4 4 497 15 »
   (les cases vides disparaissent au copier-coller : on prend les deux derniers nombres = licences validées et voix,
   et on signale les lignes où les voix ne correspondent pas au barème), ou lignes CSV / Excel séparées par ; ou tabulation
   (n°, nom, …, licences validées, voix). Ligne « TOTAL GENERAL … 140 » : total des voix, pour contrôle. */
function agLireExport(txt) {
  const rows = [], vus = new Set(); let total = null, date = null;
  String(txt || '').split(/\r?\n/).forEach(l => {
    const s = l.replace(/\u00a0/g, ' ').trim(); if (!s) return;
    if (!date) { const d = s.match(/\b(\d{2}\/\d{2}\/\d{4})\b/); if (d) date = d[1]; }
    if (/^total/i.test(s)) { const m = s.match(/(\d+)\s*$/); if (m) total = +m[1]; return; }
    let numero, nom, lic = 0, voix = 0, nb = 0;
    if (/[;\t]/.test(s)) {
      const f = s.split(/[;\t]/).map(x => x.trim().replace(/^"|"$/g, ''));
      if (!/^\d{6,7}$/.test(f[0])) return;
      numero = f[0]; nom = f[1] || ''; const r = f.slice(2);
      voix = parseInt(r[r.length - 1], 10) || 0; lic = parseInt(r[r.length - 2], 10) || 0; nb = 2;
    } else {
      const m = s.match(/^(\d{6,7})\s+(.*)$/); if (!m) return;
      numero = m[1]; const t = m[2].split(/\s+/); let i = t.length;
      while (i > 0 && /^\d+$/.test(t[i - 1])) i--;
      nom = t.slice(0, i).join(' '); const n = t.slice(i).map(Number); nb = n.length;
      if (nb >= 2) { lic = n[nb - 2]; voix = n[nb - 1]; } else if (nb === 1) { voix = n[0]; }
    }
    numero = numero.padStart(7, '0'); if (vus.has(numero)) return; vus.add(numero);
    const doute = nb < 2 && nb > 0 || (nb >= 2 && voix !== agBareme(lic));
    rows.push({ numero, nom: nom.trim(), licences: lic, voix, doute, cj: /^CJ\b/i.test(nom.trim()) });
  });
  return { rows, total, date };
}

/* ---------- PDF ---------- */
const agPdfTxt = s => String(s == null ? '' : s).replace(/[\u00a0\u202f]/g, ' ').replace(/[’‘]/g, "'").replace(/[–—]/g, '-').replace(/[«]/g, '"').replace(/[»]/g, '"');
let AG_IMG = null;
async function agImages() {
  if (AG_IMG) return AG_IMG;
  const lire = async u => { try { const b = await (await fetch(u)).blob(); return await new Promise(r => { const f = new FileReader(); f.onload = () => r(f.result); f.readAsDataURL(b); }); } catch (e) { return ''; } };
  const [ff, cd] = await Promise.all([lire('/facturation/logo-ffvolley.jpg'), lire('/facturation/logo-comite-carre.jpg')]);
  AG_IMG = { ff, cd }; return AG_IMG;
}
// Papier à en-tête du Comité : logo FF Volley, titre bleu, logo du Comité ; pied de page avec l'adresse
function agEntete(doc, img) {
  const W = 210;
  try { if (img.ff) doc.addImage(img.ff, 'JPEG', 16, 10, 26, 26 * 279 / 292); } catch (e) {}
  try { if (img.cd) doc.addImage(img.cd, 'JPEG', W - 16 - 36, 11, 36, 36 * 355 / 500); } catch (e) {}
  doc.setFont('helvetica', 'normal'); doc.setFontSize(15.5); doc.setTextColor(58, 138, 196);
  doc.text(agPdfTxt('Comité Départemental du Var'), W / 2, 21, { align: 'center' });
  doc.text(agPdfTxt('de la Fédération Française de Volley'), W / 2, 28.5, { align: 'center' });
  // pied de page
  doc.setDrawColor(58, 138, 196); doc.setLineWidth(0.4); doc.line(14, 278, W - 14, 278);
  doc.setTextColor(20, 32, 58); doc.setFontSize(8.5); doc.setFont('helvetica', 'bold');
  doc.text(agPdfTxt('Maison des sports du Var – 133, avenue Général Brosset – 83200 TOULON'), W / 2, 283, { align: 'center' });
  doc.setFont('helvetica', 'normal');
  doc.text(agPdfTxt('Téléphone : 06-13-30-34-25 / contact@volley83.fr / www.volley83.fr'), W / 2, 287, { align: 'center' });
  doc.text(agPdfTxt('N° Siret : 42463014300024 / Code APE : 9312 Z'), W / 2, 291, { align: 'center' });
}

/* Mandat de représentation. o = {
     ag: {titre, date_ag, lieu, adresse, ville},
     club: {nom, numero, president, rep_prenom, rep_nom, rep_licence, mandat_signataire, mandat_fait_a, mandat_signe_le},
     signature: data URL PNG ou null (null = mandat à imprimer et signer) }  → jsPDF */
async function agMandatPdf(o) {
  const img = await agImages(), doc = new window.jspdf.jsPDF({ unit: 'mm', format: 'a4' }), W = 210, M = 20, navy = [11, 33, 73];
  const g = o.ag, c = o.club, signe = !!(o.signature && c.mandat_signe_le);
  agEntete(doc, img);
  let y = 50;
  doc.setTextColor(...navy); doc.setFont('times', 'bold'); doc.setFontSize(17);
  doc.text(agPdfTxt('MANDAT DE REPRÉSENTATION'), W / 2, y, { align: 'center' }); y += 7;
  doc.setFont('times', 'normal'); doc.setFontSize(12.5);
  doc.text(agPdfTxt(g.titre), W / 2, y, { align: 'center' }); y += 6;
  doc.setFontSize(11);
  doc.text(agPdfTxt('du ' + agQuand(g.date_ag) + (g.ville ? ' – ' + g.ville : '')), W / 2, y, { align: 'center' }); y += 11;

  const boite = (titre, lignes) => {
    const h = 9 + lignes.length * 6.2;
    doc.setDrawColor(201, 210, 226); doc.setFillColor(246, 248, 252); doc.setLineWidth(0.3); doc.roundedRect(M, y, W - 2 * M, h, 2, 2, 'FD');
    doc.setFont('helvetica', 'bold'); doc.setFontSize(8.5); doc.setTextColor(86, 98, 122); doc.text(agPdfTxt(titre.toUpperCase()), M + 5, y + 6);
    doc.setTextColor(20, 32, 58); doc.setFontSize(11);
    lignes.forEach((l, i) => { doc.setFont('helvetica', 'normal'); doc.text(agPdfTxt(l[0]), M + 5, y + 12.5 + i * 6.2);
      if (l[1] != null) { doc.setFont('helvetica', 'bold'); doc.text(agPdfTxt(l[1]), M + 5 + (l[0] ? doc.getTextWidth(agPdfTxt(l[0])) + 1.5 : 0), y + 12.5 + i * 6.2); } });
    y += h + 7;
  };
  const para = (t, taille = 11) => { doc.setFont('helvetica', 'normal'); doc.setFontSize(taille); doc.setTextColor(20, 32, 58);
    const ls = doc.splitTextToSize(agPdfTxt(t), W - 2 * M); doc.text(ls, M, y); y += ls.length * taille * 0.42 + 4; };

  boite('Club (groupement sportif affilié)', [['', c.nom], ["N° d'affiliation FF Volley : ", c.numero]]);
  const pres = c.mandat_signataire || c.president;
  para(`Je soussigné(e) ${pres || '.............................................................'}, Président(e) du club ci-dessus, donne mandat à :`);
  boite('Représentant du club', [['Nom et prénom : ', `${(c.rep_nom || '').toUpperCase()} ${c.rep_prenom || ''}`.trim()],
    ['N° de licence FF Volley : ', c.rep_licence || ''], ['Licencié(e) Encadrement Extension Dirigeant au titre du club', null]]);
  para(`pour représenter le club et prendre part, en mes lieu et place, aux délibérations et aux votes de l'${g.titre} du Comité du Var de Volley-Ball, réunie le ${agQuand(g.date_ag)}${g.lieu ? ', ' + g.lieu : ''}${g.adresse ? ', ' + g.adresse : ''}. Le représentant dispose de l'ensemble des voix du club.`);

  // Signature
  y += 2; const x = W / 2 + 4, ws = W - M - x;
  doc.setFont('helvetica', 'normal'); doc.setFontSize(11); doc.setTextColor(20, 32, 58);
  doc.text(agPdfTxt(signe ? `Fait à ${c.mandat_fait_a || ''}, le ${new Date(c.mandat_signe_le).toLocaleDateString('fr-FR', { timeZone: 'Europe/Paris' })}`
    : 'Fait à .............................., le ......................'), x, y); y += 7;
  doc.setFont('helvetica', 'bold'); doc.text(agPdfTxt('Le Président / La Présidente du club'), x, y); y += 5.5;
  doc.setFont('helvetica', 'normal'); if (pres) { doc.text(agPdfTxt(pres), x, y); } y += 3;
  doc.setDrawColor(201, 210, 226); doc.setLineWidth(0.3); doc.roundedRect(x, y, ws, 32, 2, 2, 'S');
  if (signe) { try { const ip = doc.getImageProperties(o.signature), r = Math.min((ws - 4) / ip.width, 28 / ip.height); doc.addImage(o.signature, 'PNG', x + (ws - ip.width * r) / 2, y + 2, ip.width * r, ip.height * r); } catch (e) {} }
  else { doc.setFontSize(8.5); doc.setTextColor(140, 150, 170); doc.text(agPdfTxt('Signature (et cachet du club)'), x + 3, y + 5); }
  y += 36;
  if (signe) { doc.setFontSize(8.5); doc.setTextColor(86, 98, 122);
    doc.text(doc.splitTextToSize(agPdfTxt(`Mandat signé en ligne dans l'espace club du Comité le ${agHorodate(c.mandat_signe_le)}.`), ws), x, y); }

  // Rappel des statuts
  y = Math.max(y + 8, 226);
  const rap = ["Le représentant doit être titulaire d'une licence Encadrement Extension Dirigeant (validation administrative et financière) au titre du club à la date de l'Assemblée Générale.",
               'Un club est représenté par une seule personne ; le vote par procuration est interdit.',
               "Seuls les clubs régulièrement affiliés et sans créance auprès du Comité à la date de l'Assemblée Générale y ont accès et participent aux votes."];
  doc.setFontSize(8.8); const lr = rap.map(t => doc.splitTextToSize(agPdfTxt(t), W - 2 * M - 14)); const h = 9 + lr.reduce((s, l) => s + l.length * 3.8 + 1.2, 0);
  doc.setDrawColor(231, 198, 90); doc.setFillColor(255, 248, 221); doc.roundedRect(M, y, W - 2 * M, h, 2, 2, 'FD');
  doc.setFont('helvetica', 'bold'); doc.setTextColor(138, 90, 0); doc.text(agPdfTxt('Rappel - article 10 des statuts du Comité'), M + 5, y + 5.5);
  doc.setFont('helvetica', 'normal'); doc.setTextColor(20, 32, 58); let yy = y + 10.5;
  lr.forEach(l => { doc.text('-', M + 6, yy); doc.text(l, M + 10, yy); yy += l.length * 3.8 + 1.2; });
  return doc;
}
const agNomFichierMandat = c => `Mandat AG - ${agPdfTxt(agNomClub(c)).replace(/[^\w\s.-]/g, '').replace(/\s+/g, ' ').trim()}.pdf`;

// Fichier déposé (base64) → ouverture dans un nouvel onglet (PDF, image) ou téléchargement
function agOuvrirFichier(f, fenetre) {
  const bin = atob(f.data), u8 = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) u8[i] = bin.charCodeAt(i);
  const url = URL.createObjectURL(new Blob([u8], { type: f.type }));
  if (fenetre) fenetre.location = url; else { const a = document.createElement('a'); a.href = url; a.download = f.nom; document.body.appendChild(a); a.click(); a.remove(); }
  setTimeout(() => URL.revokeObjectURL(url), 60000);
}
// Fichier choisi → {nom, type, data base64} ; les photos sont réduites (1800 px, JPEG) pour rester légères
async function agLireFichier(file) {
  if (!file) throw new Error('Choisissez un fichier.');
  const t = file.type;
  if (!['application/pdf', 'image/jpeg', 'image/png', 'image/heic', 'image/heif', 'image/webp'].includes(t)) throw new Error('Format accepté : PDF ou photo (JPEG, PNG).');
  if (t === 'application/pdf') {
    if (file.size > 5 * 1024 * 1024) throw new Error('Fichier trop lourd (5 Mo au plus).');
    const d = await new Promise((r, e) => { const f = new FileReader(); f.onload = () => r(f.result); f.onerror = e; f.readAsDataURL(file); });
    return { nom: file.name, type: t, data: String(d).split(',')[1] };
  }
  const url = URL.createObjectURL(file);
  try {
    const im = await new Promise((r, e) => { const i = new Image(); i.onload = () => r(i); i.onerror = () => e(new Error('Image illisible : envoyez une photo JPEG ou un PDF.')); i.src = url; });
    const k = Math.min(1, 1800 / Math.max(im.naturalWidth, im.naturalHeight)), cv = document.createElement('canvas');
    cv.width = Math.round(im.naturalWidth * k); cv.height = Math.round(im.naturalHeight * k);
    const cx = cv.getContext('2d'); cx.fillStyle = '#fff'; cx.fillRect(0, 0, cv.width, cv.height); cx.drawImage(im, 0, 0, cv.width, cv.height);
    const d = cv.toDataURL('image/jpeg', 0.85);
    return { nom: file.name.replace(/\.\w+$/, '') + '.jpg', type: 'image/jpeg', data: d.split(',')[1] };
  } finally { URL.revokeObjectURL(url); }
}

/* Zone de signature (doigt, stylet ou souris) dans un <canvas>. Renvoie {vide(), effacer(), image()} */
function agPadSignature(cv) {
  const r = Math.max(1, window.devicePixelRatio || 1), w = cv.clientWidth || 500, h = cv.clientHeight || 180;
  cv.width = Math.round(w * r); cv.height = Math.round(h * r);
  const cx = cv.getContext('2d'); cx.scale(r, r); cx.lineCap = 'round'; cx.lineJoin = 'round'; cx.strokeStyle = '#0B2149'; cx.lineWidth = 2.4;
  let enCours = false, traits = 0, px = 0, py = 0;
  const pos = e => { const b = cv.getBoundingClientRect(); return [e.clientX - b.left, e.clientY - b.top]; };
  cv.style.touchAction = 'none';
  cv.addEventListener('pointerdown', e => { e.preventDefault(); enCours = true; [px, py] = pos(e); cv.setPointerCapture(e.pointerId); cx.beginPath(); cx.arc(px, py, 1.1, 0, Math.PI * 2); cx.fillStyle = '#0B2149'; cx.fill(); traits++; });
  cv.addEventListener('pointermove', e => { if (!enCours) return; e.preventDefault(); const [x, y] = pos(e); cx.beginPath(); cx.moveTo(px, py); cx.lineTo(x, y); cx.stroke(); px = x; py = y; traits++; });
  const fin = () => { enCours = false; }; cv.addEventListener('pointerup', fin); cv.addEventListener('pointercancel', fin); cv.addEventListener('pointerleave', fin);
  return {
    vide: () => traits < 8,
    effacer: () => { cx.clearRect(0, 0, w, h); traits = 0; },
    // image recadrée sur le tracé, fond transparent
    image() {
      const d = cx.getImageData(0, 0, cv.width, cv.height).data; let x0 = cv.width, y0 = cv.height, x1 = 0, y1 = 0;
      for (let y = 0; y < cv.height; y++) for (let x = 0; x < cv.width; x++) if (d[(y * cv.width + x) * 4 + 3] > 10) { if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; }
      if (x1 <= x0) return cv.toDataURL('image/png');
      const m = 6 * r; x0 = Math.max(0, x0 - m); y0 = Math.max(0, y0 - m); x1 = Math.min(cv.width, x1 + m); y1 = Math.min(cv.height, y1 + m);
      const k = Math.min(1, 900 / (x1 - x0)), o = document.createElement('canvas'); o.width = Math.round((x1 - x0) * k); o.height = Math.round((y1 - y0) * k);
      o.getContext('2d').drawImage(cv, x0, y0, x1 - x0, y1 - y0, 0, 0, o.width, o.height);
      return o.toDataURL('image/png');
    }
  };
}
