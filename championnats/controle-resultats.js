/* =====================================================================
   Contrôle automatique de la saisie des résultats sur le site FF Volley (01/12/2026)
   Lancé à l'ouverture de l'Espace Comité et de la Facturation (connexion Comité) :
   lit championnats/data/ffvb.json (robot FF Volley, toutes les 2 heures) et envoie à la base
   les résultats manquants après le délai → signalements « à vérifier » du RIS
   (RPC fac_controle_resultats, script sql/facturation/supabase-controle-resultats.sql).
   - Championnats jeunes (tournois) : un signalement par tournoi s'il manque un résultat
     le lundi 18 h qui suit le tournoi ; club recevant déduit du gymnase du tournoi :
     1) club noté dans Championnats › Admin › Gymnases, 2) club dont c'est la salle dans les fiches
     clubs FF Volley (data/salles_ffvb.json), 3) seul club de la ville du gymnase, 4) à défaut,
     équipe « domicile » du 1er match (à vérifier).
   - Compet'Lib : un signalement par rencontre sans résultat 48 h après sa date et son heure.
   Les matchs contre un exempt (« xxxxx ») sont ignorés ; un forfait (« 075-000 ») compte comme un résultat.
   ===================================================================== */
(function () {
  const exempt = t => !t || /^\s*x{3,}\s*$/i.test(t);
  const aResultat = m => m.sd != null || !!m.sets || !!m.points || /^\d{3}-\d{3}$/.test(String(m.arbitre || ''));
  const jour = s => new Date(s + 'T12:00:00').toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' });
  const hFr = h => h ? String(h).slice(0, 5).replace(':', 'h') : '';
  const cap = s => String(s || '').toLowerCase().replace(/(^|[\s'’-])(\p{L})/gu, (m, a, b) => a + b.toUpperCase());
  const capT = s => cap(s).replace(/competlib'?/gi, "Compet'Lib");
  // lundi 18 h qui suit la date (heure de Paris, à l'heure près)
  function lundi18h(d) { const x = new Date(d + 'T18:00:00'); const dow = x.getDay(); x.setDate(x.getDate() + ((8 - dow) % 7 || 7)); return x; }
  function plus48h(d, h) { const x = new Date(d + 'T' + (h ? String(h).slice(0, 5) : '23:59') + ':00'); return new Date(x.getTime() + 48 * 3600e3); }

  // Gymnase → club recevant (même clé que la page Championnats : cleGym)
  const sansAcc = s => String(s || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '');
  const cleGym = s => sansAcc(s).toUpperCase().replace(/\s*\([^)]*\)\s*/g, ' ').replace(/^(GYMNASE|GYM\.?)\s+(DE LA |DE L'|DES |DU |DE |D')?/, '').replace(/\s+/g, ' ').trim();
  const cleVille = s => sansAcc(s).toUpperCase().replace(/[^A-Z]/g, '').replace(/^SAINTE?/, m => m === 'SAINTE' ? 'STE' : 'ST');
  const nomClub = s => String(s || '').replace(/\s*\((salle|repli)[^)]*\)\s*$/i, '').trim();
  async function clubsDesGymnases(rpc) {
    let G = {}, S = [];
    try { G = await rpc('chp_gymnases_public') || {}; } catch (e) {}
    try { S = (await (await fetch('/championnats/data/salles_ffvb.json', { cache: 'no-cache' })).json()).salles || []; } catch (e) {}
    const parSalle = {}, parVille = {};
    S.forEach(s => { const c = nomClub((s.clubs || [])[0]); if (!c) return; parSalle[s.cle] = parSalle[s.cle] || c;
      const v = cleVille(s.ville); if (v) (parVille[v] = parVille[v] || new Set()).add(c); });
    // equipes : équipes du tournoi → si plusieurs clubs partagent le gymnase, on garde celui qui a une équipe dans le tournoi
    const nN = x => sansAcc(x).toUpperCase().replace(/[^A-Z0-9]/g, '');
    return (lieu, equipes) => {
      const k = cleGym(lieu), g = G[k] || {};
      const cl = g.masque ? [] : String(g.club || '').split(/\s*[,;]\s*/).filter(Boolean);
      if (cl.length === 1) return { club: cl[0], source: 'gymnase' };
      if (cl.length > 1) {   // gymnase partagé (« Club A, Club B » dans l'onglet Gymnases)
        const ici = cl.filter(c => (equipes || []).some(e => nN(e).startsWith(nN(c))));
        return ici.length === 1 ? { club: ici[0], source: 'gymnase' } : { club: (ici[0] || cl[0]), source: 'gymnase_partage' };
      }
      if (parSalle[k]) return { club: parSalle[k], source: 'salle' };
      const v = cleVille((String(lieu).match(/\(([^)]*)\)/) || [])[1] || g.ville || '');
      const vs = v && Object.keys(parVille).filter(x => x === v || x.startsWith(v) || v.startsWith(x));
      const cs = vs ? [...new Set(vs.flatMap(x => [...parVille[x]]))] : [];
      if (cs.length === 1) return { club: cs[0], source: 'ville' };
      return null;
    };
  }

  window.controleResultats = async function (rpc, pwd) {
    let F;
    try { F = await (await fetch('/championnats/data/ffvb.json', { cache: 'no-cache' })).json(); } catch (e) { return null; }
    const clubDuLieu = await clubsDesGymnases(rpc);
    const saison = String(F.saison || '').replace('/', '-'), maintenant = new Date(), manquants = [], regles = [];
    (F.categories || []).forEach(c => (c.poules || []).forEach(p => (p.journees || []).forEach(j => {
      const ms = (j.matchs || []).filter(m => m.date && !exempt(m.dom) && !exempt(m.ext));
      if (!ms.length) return;
      if (c.groupe === 'jeunes') {
        const date = ms.map(m => m.date).sort()[0], cle = 'res:' + p.code + '|' + j.titre;
        const sans = ms.filter(m => !aResultat(m));
        if (!sans.length) { regles.push(cle); return; }
        if (maintenant < lundi18h(date)) return;
        const prem = [...ms].sort((a, b) => (a.date + (a.heure || '') + a.code).localeCompare(b.date + (b.heure || '') + b.code))[0];
        const lieu = (ms.find(m => m.lieu) || {}).lieu || '', heure = ms.filter(m => m.date === date).map(m => m.heure).filter(Boolean).sort()[0] || '';
        const rc = (lieu && clubDuLieu(lieu, [...new Set(ms.flatMap(m => [m.dom, m.ext]))])) || { club: prem.dom, source: 'match' };
        manquants.push({ cle, saison, date_match: date, match: p.code + ' – ' + j.titre, club: rc.club, equipe: prem.dom,
          nature: 'Résultat non saisi', commentaire: `Tournoi ${capT(c.titre)} (${p.titre}) du ${jour(date)} : ${sans.length} match(s) sans résultat sur ${ms.length} au lundi 18 h (${sans.map(m => m.code).join(', ')}).`,
          infos: { type: 'tournoi', libelle: `tournoi ${capT(c.titre)} – ${j.titre} (poule ${p.code})`, date, heure, lieu, recevant: rc.club, recevant_source: rc.source, sans: sans.map(m => m.code), total: ms.length } });
      } else if (c.groupe === 'competlib') {
        ms.forEach(m => {
          const cle = 'res:' + m.code;
          if (aResultat(m)) { regles.push(cle); return; }
          if (maintenant < plus48h(m.date, m.heure)) return;
          manquants.push({ cle, saison, date_match: m.date, match: m.code, equipe: m.dom, nature: 'Résultat non saisi',
            commentaire: `${capT(c.titre)} : ${m.dom} – ${m.ext}, le ${jour(m.date)}${m.heure ? ' à ' + hFr(m.heure) : ''} : pas de résultat 48 h après la rencontre.`,
            infos: { type: 'rencontre', libelle: `rencontre ${m.code} (${capT(c.titre)}) ${m.dom} – ${m.ext}`, date: m.date, heure: m.heure || '', lieu: m.lieu || '', recevant: m.dom, recevant_source: 'equipe' } });
        });
      }
    })));
    // Mail au club recevant envoyé tout de suite à la création du signalement (demande du 10/12/2026),
    // seulement si le club recevant est sûr (gymnase connu, fiche club FF Volley, équipe à domicile) ;
    // sinon (ville du gymnase, gymnase partagé, 1er match) le mail reste à envoyer à la main depuis le RIS.
    const SURS = ['gymnase', 'salle', 'equipe'];
    manquants.forEach(x => { x.mail = window.mailResultatManquant({ infos: x.infos, date_match: x.date_match, match: x.match }); x.auto_mail = SURS.includes((x.infos || {}).recevant_source); });
    try { return await rpc('fac_controle_resultats', { pwd, p: { manquants, regles } }); }
    catch (e) { console.warn('Contrôle des résultats :', e.message); return null; }
  };

  // Texte du mail au club recevant (modifiable avant l'envoi)
  window.mailResultatManquant = function (g) {
    const i = g.infos || {}, t = i.type === 'tournoi';
    return {
      sujet: `Résultat non saisi – ${t ? 'Tournoi' : 'Rencontre'} du ${new Date((i.date || g.date_match) + 'T12:00:00').toLocaleDateString('fr-FR')}${i.type === 'tournoi' ? '' : ' (' + (g.match || '') + ')'}`,
      texte: `Bonjour,\n\nVous receviez ${t ? 'le ' : 'la '}${i.libelle || g.match || ''} le ${jour(i.date || g.date_match)}${i.heure ? ' à ' + hFr(i.heure) : ''}${i.lieu ? ' (' + i.lieu + ')' : ''}.\n\n`
        + `${t ? 'Les résultats n\'ont pas été envoyés' : 'Le résultat n\'a pas été envoyé'} sur la plateforme fédérale.\n\n`
        + `Pouvez-vous ${t ? 'les' : 'le'} saisir au plus vite, ou nous indiquer si ${t ? 'le tournoi' : 'la rencontre'} n'a pas été ${t ? 'joué' : 'jouée'} (report, forfait…), afin de mettre le calendrier à jour ?`
    };
  };
})();
