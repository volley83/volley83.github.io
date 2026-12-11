// Robot du lundi matin : rappel des inscriptions aux tournois OPEN / M15 · M18 4x4 du week-end (demande du 11/12/2026).
// Même texte que Championnats › Rappel week-end : les fonctions sont reprises telles quelles de championnats/index.html.
// N'envoie rien si le rappel de ces tournois a déjà été envoyé (à la main ou par le robot). Clé : secret ROBOT_CLE.
import fs from 'node:fs';
import vm from 'node:vm';
const SUPABASE_URL = process.env.SUPABASE_URL_TEST || 'https://nssdhgpvkdbgdewsnlgl.supabase.co';
const SUPABASE_KEY = 'sb_publishable_GeMMc45mQbDOq-ZkU5vXZw_lYJe9KXf';
const cle = process.env.ROBOT_CLE;
if (!cle) { console.log('Secret ROBOT_CLE absent : rien à faire.'); process.exit(0); }
async function rpc(fn, args) {
  const r = await fetch(SUPABASE_URL + '/rest/v1/rpc/' + fn, { method: 'POST', headers: { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + SUPABASE_KEY, 'Content-Type': 'application/json' }, body: JSON.stringify(args || {}) });
  const t = await r.text(); if (!r.ok) throw new Error(fn + ' : ' + t); return t ? JSON.parse(t) : null;
}
// Reprise des fonctions de la page (une déclaration de haut niveau par nom)
const src = fs.readFileSync('championnats/index.html', 'utf8').split('\n');
const prendre = nom => { const i = src.findIndex(l => l.startsWith(`function ${nom}(`) || l.startsWith(`const ${nom} =`));
  if (i < 0) throw new Error('introuvable dans championnats/index.html : ' + nom);
  if (src[i].startsWith('const') || !src[i].trimEnd().endsWith('{')) return src[i];   // déclaration sur une ligne
  const j = src.findIndex((l, k) => k > i && l === '}'); return src.slice(i, j + 1).join('\n'); };
const NOMS = ['SITE_URL', 'esc', 'MOIS', 'JOURS', 'parseD', 'fmtD', 'today', 'isoLocal', 'prochainSamedi', 'hMail', 'capMots', 'SANS_ORGA', 'LOGO_MAIL', 'mailHTML', 'mailRappel'];
const ctx = { console, Date, Object, JSON, String, Math, Set };
vm.createContext(ctx);
vm.runInContext(NOMS.map(prendre).join('\n') + '\n;globalThis.F = { prochainSamedi, mailRappel, mailHTML, LOGO_MAIL };', ctx);
const F = ctx.F;

const samedi = F.prochainSamedi();
const D = await rpc('chp_robot_rappel_get', { p_cle: cle, p_samedi: samedi });
const ts = D.tournois || [];
if (!ts.length) { console.log(`Aucun tournoi OPEN / 4x4 le week-end du ${samedi} : pas de rappel.`); process.exit(0); }
const cles = ts.map(t => 'chp:' + t.id), deja = new Set(D.envoyes || []);
if (cles.every(k => deja.has(k))) { console.log('Rappel déjà envoyé pour ces tournois : rien à faire.'); process.exit(0); }
ctx.A = { competitions: D.competitions };   // mailRappel lit A.competitions
const texte = F.mailRappel(ts);
const html = F.mailHTML(texte) + `<img src="${F.LOGO_MAIL}" alt="Comité du Var de Volley-Ball" width="160">`;
const sansMarques = s => s.replace(/\*\*([\s\S]+?)\*\*/g, '$1').replace(/!!([\s\S]+?)!!(?!!)/g, '$1');
await rpc('chp_robot_rappel_envoyer', { p_cle: cle, p: { cles, cci: (D.adresses || []).join(','), sujet: 'Inscriptions pour les tournois du week-end', texte: sansMarques(texte), html } });
console.log(`Rappel mis en file : ${ts.length} tournoi(s), ${(D.adresses || []).length} adresse(s) en Cci.`);
