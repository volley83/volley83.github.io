/* Fiche bilan des entraîneurs (stages CDE) → PDF A4, même page que le livret de suivi.
   Utilisé par /cde/ (aperçu), /stages/ (espace parents) et /espace-club/. Le PDF est fabriqué dans le navigateur,
   à partir de la copie figée à la validation (cde_fiches.doc) : aucun fichier n'est stocké sur le site.
     FicheCDE.ouvrir(doc)            télécharge la fiche
     FicheCDE.ouvrir([doc, doc…])    un seul PDF, une page par enfant
     options : { apercu: true } → mention « Aperçu – non validée » */
(function () {
  const JSPDF = 'https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js';
  const NIVEAUX = [['TI', 'très insuffisant'], ['I', 'insuffisant'], ['P', 'passable'], ['B', 'bien'], ['TB', 'très bien'], ['EX', 'excellent']];
  // Lignes de la grille du livret (codes : cde_criteres() en base)
  const GRILLE = [
    ['Savoirs généraux', [
      ['communiquer', 'Communiquer sur le terrain, prendre de la place dans le jeu', '', 'n'],
      ['consignes', 'Compréhension des consignes', '', 'n']]],
    ['Les valeurs de l’entraînement', [
      ['exigeant', 'Être exigeant', 'je m’applique sur les choses simples et je cherche toujours à faire le maximum'],
      ['concentre', 'Être concentré', 'je garde mon attention sur les consignes pour les appliquer tout l’entraînement'],
      ['perseverant', 'Être persévérant', 'dans les situations difficiles, je ne baisse pas les bras'],
      ['collectif', 'Avoir l’esprit collectif', 'j’aide les autres, j’encourage, je communique, je suis positif'],
      ['combatif', 'Être combatif', 'je me bats sur tous les ballons'],
      ['efficace', 'Être efficace', 'sur tous les ballons que je joue, la majorité sont réussis']]],
    ['Prestation personnelle', [
      ['generale', 'Note générale sur la prestation personnelle', '', 'n']]]
  ];
  const NAVY = [29, 43, 107], NAVY2 = [46, 63, 143], INK = [28, 34, 51], MUTED = [93, 100, 120], LINE = [185, 191, 208], SOFT = [238, 241, 248], YELLOW = [243, 198, 35];
  const POLICES = [['Inter-Regular.ttf', 'Inter', 'normal'], ['Inter-Bold.ttf', 'Inter', 'bold'], ['Inter-Italic.ttf', 'Inter', 'italic'], ['InterDisplay-ExtraBold.ttf', 'InterDisplay', 'bold']];
  let pret = null;
  function charger() {
    return pret || (pret = (async () => {
      if (!window.jspdf) await new Promise((ok, ko) => { const s = document.createElement('script'); s.src = JSPDF; s.onload = ok; s.onerror = () => ko(new Error('module PDF')); document.head.appendChild(s); });
      return Promise.all(POLICES.map(async ([f]) => {
        const r = await fetch('/cde/polices/' + f); if (!r.ok) throw new Error('police');
        const b = new Uint8Array(await r.arrayBuffer()); let s = '';
        for (let i = 0; i < b.length; i += 8192) s += String.fromCharCode.apply(null, b.subarray(i, i + 8192));
        return btoa(s);
      }));
    })().catch(e => { pret = null; throw e; }));
  }
  // Caractères absents des polices (émojis…) retirés, sinon ils sortent en carrés
  const net = t => String(t == null ? '' : t).normalize('NFC').replace(/[\u202f\u2009]/g, '\u00a0').replace(/\r/g, '').replace(/\t/g, ' ')
    .replace(/[^\n\x20-\x7e\u00a0-\u017f\u2013\u2014\u2018\u2019\u201c\u201d\u2022\u2026\u20ac\u2192\u2212]/gu, '').replace(/ {2,}/g, ' ');
  const d8 = s => new Date(s + 'T12:00:00');
  function dates(a, b) {
    if (!a) return '';
    const l = { day: 'numeric', month: 'long', year: 'numeric' };
    if (!b || a === b) return 'le ' + d8(a).toLocaleDateString('fr-FR', l);
    const o = a.slice(0, 7) === b.slice(0, 7) ? { day: 'numeric' } : a.slice(0, 4) === b.slice(0, 4) ? { day: 'numeric', month: 'long' } : l;
    return 'du ' + d8(a).toLocaleDateString('fr-FR', o) + ' au ' + d8(b).toLocaleDateString('fr-FR', l);
  }
  const saison = a => { const y = +a.slice(0, 4) - (+a.slice(5, 7) < 8 ? 1 : 0); return `${y} – ${y + 1}`; };
  const PT = 0.352778;

  function page(doc, f, apercu) {
    const L = 15, W = 180, R = L + W;
    const T = (fam, st, taille, coul) => { doc.setFont(fam, st); doc.setFontSize(taille); doc.setTextColor(...coul); };
    const cap = (t, x, y, taille, coul, o) => { T('Inter', 'bold', taille, coul); doc.text(net(t).toLocaleUpperCase('fr-FR'), x, y, Object.assign({ charSpace: 0.12 }, o)); };
    // En-tête du livret
    cap('Livret de suivi', L, 16, 7.5, NAVY);
    const wl = doc.getTextWidth('LIVRET DE SUIVI') + 15 * 0.12;
    T('Inter', 'normal', 7.5, MUTED); doc.text('· CENTRE DÉPARTEMENTAL D’ENTRAÎNEMENT M11 – M13', L + wl + 1.5, 16, { charSpace: 0.1 });
    const sa = 'SAISON ' + saison(f.date_debut || new Date().toISOString().slice(0, 10));
    doc.text(sa, R - doc.getTextWidth(sa) - sa.length * 0.1, 16, { charSpace: 0.1 });
    doc.setDrawColor(...SOFT); doc.setLineWidth(0.4); doc.line(L, 20, R, 20);
    // Titre, et à droite l'identité de l'enfant (la page est aussi consultée hors du classeur)
    cap((f.stage || 'Stage') + ' · Bilan', L, 30, 8, NAVY2);
    T('InterDisplay', 'bold', 20, NAVY); doc.text('Évaluation des entraîneurs', L, 38.6);
    doc.setFillColor(...YELLOW); doc.roundedRect(L, 42.4, 16, 1.6, 0.8, 0.8, 'F');
    const nom = net(`${f.prenom || ''} ${f.nom || ''}`).trim();
    let tn = 13; T('Inter', 'bold', tn, NAVY); while (doc.getTextWidth(nom) > 76 && tn > 8) doc.setFontSize(tn -= 0.5);
    doc.text(nom, R, 38, { align: 'right' });
    T('Inter', 'normal', 8.5, MUTED); doc.text(net([f.club, dates(f.date_debut, f.date_fin)].filter(Boolean).join(' · ')), R, 43, { align: 'right' });

    // Texte ajusté à son cadre : la taille baisse seulement si le texte est long
    const ajuster = (txt, w, h, max, min) => {
      for (let t = max; ; t -= 0.25) {
        doc.setFontSize(t); const inter = t * PT * 1.42, l = [];
        net(txt).trim().split('\n').forEach(p => l.push(...(p.trim() ? doc.splitTextToSize(p.trim(), w) : [''])));
        if (l.length * inter <= h || t <= min) return { l, t, inter };
      }
    };
    // Points travaillés : « Passe : … » → intitulé en gras
    doc.setDrawColor(...LINE); doc.setLineWidth(0.35); doc.roundedRect(L, 47.5, W, 68, 2.5, 2.5, 'S');
    cap('Les points travaillés pendant le stage', L + 4, 53.4, 8, NAVY);
    T('Inter', 'normal', 10, INK);
    const p = ajuster(f.points, W - 8.5, 57, 10, 6);
    let y = 60;
    const paras = net(f.points).trim().split('\n');
    paras.forEach(par => {
      const ls = par.trim() ? doc.splitTextToSize(par.trim(), W - 8.5) : [''];
      ls.forEach((ln, i) => {
        const m = i === 0 && ln.match(/^([^:]{2,40}?\s?:)(.*)$/);
        if (m) { T('Inter', 'bold', p.t, NAVY); doc.text(m[1], L + 4, y); const w = doc.getTextWidth(m[1]); T('Inter', 'normal', p.t, INK); doc.text(m[2], L + 4 + w, y); }
        else { T('Inter', 'normal', p.t, INK); doc.text(ln, L + 4, y); }
        y += p.inter;
      });
    });

    // Légende
    let x = L; y = 121.4;
    NIVEAUX.forEach(([a, b], i) => {
      T('Inter', 'bold', 7.8, NAVY); doc.text(a, x, y); x += doc.getTextWidth(a) + 1;
      T('Inter', 'normal', 7.8, MUTED); doc.text(b, x, y); x += doc.getTextWidth(b) + 2;
      if (i < 5) { doc.text('·', x, y); x += 2.6; }
    });
    // Grille à croix
    const C = 9.5, X0 = R - 6 * C, HT = 6.4, HL = 6.2; y = 124.4;
    GRILLE.forEach(([titre, lignes]) => {
      doc.setFillColor(...NAVY); doc.rect(L, y, W, HT, 'F');
      cap(titre, L + 3, y + 4.3, 8.5, [255, 255, 255]);
      T('Inter', 'bold', 7.5, [255, 255, 255]); NIVEAUX.forEach(([a], i) => doc.text(a, X0 + C * (i + 0.5), y + 4.2, { align: 'center' }));
      y += HT;
      lignes.forEach(([code, lib, aide, st]) => {
        const v = (f.notes || {})[code];
        T('Inter', st ? 'normal' : 'bold', 8.8, st ? INK : NAVY); doc.text(lib, L + 3, y + 4.1);
        if (aide) { const w = doc.getTextWidth(lib); let ta = 8; T('Inter', 'italic', ta, MUTED); const a = `(${aide})`;
          while (doc.getTextWidth(a) > X0 - L - 6 - w && ta > 6) doc.setFontSize(ta -= 0.1); doc.text(a, L + 4.2 + w, y + 4.1); }
        NIVEAUX.forEach(([a], i) => {
          const cx = X0 + C * i;
          doc.setDrawColor(...SOFT); doc.setLineWidth(0.25); doc.line(cx, y, cx, y + HL);
          const bx = cx + (C - 4.5) / 2, by = y + (HL - 4.5) / 2;
          doc.setDrawColor(...(v === a ? NAVY : LINE)); doc.setLineWidth(0.3); doc.roundedRect(bx, by, 4.5, 4.5, 0.9, 0.9, 'S');
          if (v === a) { doc.setLineWidth(0.75); doc.setLineCap('round'); doc.line(bx + 1, by + 1, bx + 3.5, by + 3.5); doc.line(bx + 3.5, by + 1, bx + 1, by + 3.5); doc.setLineCap('butt'); }
        });
        doc.setDrawColor(...LINE); doc.setLineWidth(0.25); doc.line(L, y + HL, R, y + HL);
        y += HL;
      });
      y += 1.4;
    });
    // Commentaires
    const yc = y + 1.6, bas = 258.5;
    doc.setDrawColor(...LINE); doc.setLineWidth(0.35); doc.roundedRect(L, yc, W, bas - yc, 2.5, 2.5, 'S');
    cap('Commentaires des entraîneurs', L + 4, yc + 5.4, 8, NAVY);
    T('Inter', 'normal', 10, INK);
    const k = ajuster(f.commentaire, W - 8.5, bas - yc - 11, 10, 6.5);
    y = yc + 11.8; T('Inter', 'normal', k.t, INK); k.l.forEach(ln => { doc.text(ln, L + 4, y); y += k.inter; });
    // Signatures : les entraîneurs de la sélection sont imprimés, les trois autres signent sur papier
    cap('Signatures', L, 264.6, 8, NAVY);
    const g = 3, cw = (W - 3 * g) / 4;
    ['Les entraîneurs de la sélection', 'Le joueur', 'Les parents', 'L’entraîneur de club'].forEach((t, i) => {
      const sx = L + i * (cw + g); doc.setDrawColor(...LINE); doc.setLineWidth(0.35); doc.roundedRect(sx, 266.6, cw, 18, 2, 2, 'S');
      let tt = 7; T('Inter', 'bold', tt, NAVY); const u = (f.sexe === 'F' && i === 1 ? 'La joueuse' : t).toLocaleUpperCase('fr-FR');
      while (doc.getTextWidth(u) > cw - 4 && tt > 5) doc.setFontSize(tt -= 0.1);
      doc.text(u, sx + 2, 270);
      if (!i && !apercu) { const n = net((f.entraineurs || []).join(', ')), a = ajuster(n, cw - 4, 9, 7.5, 4.5); T('Inter', 'normal', a.t, INK); a.l.forEach((ln, j) => doc.text(ln, sx + 2, 273.6 + j * a.inter));
        if (f.validee_le) { T('Inter', 'italic', 5.8, MUTED); doc.text('Validé le ' + new Date(f.validee_le).toLocaleDateString('fr-FR'), sx + 2, 283.3); } }
    });
    if (apercu) { T('Inter', 'bold', 8, [163, 35, 29]); doc.text('APERÇU – FICHE NON VALIDÉE', 105, 291, { align: 'center' }); }
  }
  async function creer(docs, o) {
    const polices = await charger(), { jsPDF } = window.jspdf, doc = new jsPDF({ unit: 'mm', format: 'a4' });
    POLICES.forEach(([f, fam, st], i) => { doc.addFileToVFS(f, polices[i]); doc.addFont(f, fam, st); });
    docs.forEach((f, i) => { if (i) doc.addPage(); page(doc, f, o && o.apercu); });
    return doc;
  }
  const fichier = t => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^A-Za-z0-9]+/g, '_').replace(/^_|_$/g, '');
  async function ouvrir(d, o) {
    const l = Array.isArray(d) ? d : [d]; if (!l.length) return;
    try { const doc = await creer(l, o); doc.save(fichier(l.length === 1 ? `Bilan ${l[0].stage} ${l[0].nom} ${l[0].prenom}` : `Bilans ${l[0].stage}`) + '.pdf'); }
    catch (e) { alert('La fiche PDF n\'a pas pu être préparée. Vérifiez votre connexion et réessayez.'); }
  }
  window.FicheCDE = { ouvrir, creer, GRILLE, NIVEAUX, dates };
})();
