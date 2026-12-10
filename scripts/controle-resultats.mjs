// Robot du matin : contrôle des résultats non saisis (même code que la page, championnats/controle-resultats.js)
// Lancé par .github/workflows/controle-resultats.yml ; clé secrète ROBOT_CLE (private_config.robot_cle dans Supabase).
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
// fetch des fichiers du site (« /championnats/data/… ») lus dans le dépôt
const fetchSite = async (url, opt) => /^\//.test(url)
  ? { ok: true, json: async () => JSON.parse(fs.readFileSync('.' + url.split('?')[0], 'utf8')) }
  : fetch(url, opt);
const window = {};
vm.runInNewContext(fs.readFileSync('championnats/controle-resultats.js', 'utf8'), { window, fetch: fetchSite, console, Date, Set, Object, JSON, String });
const r = await window.controleResultats(rpc, cle);
console.log('Contrôle des résultats :', JSON.stringify(r));
if (!r) process.exit(1);
