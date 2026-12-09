// Gera 00-indice-achados.md: um achado por linha, com o pacote do plano.
const fs = require('fs');
const path = require('path');
const dir = process.argv[2];
const plano = fs.readFileSync(path.join(dir, '00-PLANO-DE-IMPLEMENTACAO.md'), 'utf8');

// pacote de cada ID citado nas linhas de tabela que começam com **PCT-xx**
const pacoteDe = {};
const dup = {};
for (const linha of plano.split(/\r?\n/)) {
  const m = linha.match(/^\|\s*\*\*(PCT-\d+)\*\*/);
  if (!m) continue;
  const cols = linha.split('|');
  const ids = cols[2] || '';
  for (const g of ids.matchAll(/([A-Z]{2,5}-\d{2,3})(?:\s*\(=\s*([^)]+)\))?/g)) {
    if (!pacoteDe[g[1]]) pacoteDe[g[1]] = m[1];
    if (g[2]) for (const d of g[2].split(/,\s*/)) {
      const id = (d.match(/[A-Z]{2,5}-\d{2,3}/) || [])[0];
      if (id) { dup[id] = g[1]; if (!pacoteDe[id]) pacoteDe[id] = m[1]; }
    }
  }
}
const p2p3 = { '01': 'PCT-31', '02': 'PCT-32', '03': 'PCT-33', '04': 'PCT-34', '05': 'PCT-35', '06': 'PCT-36', '07': 'PCT-37', '08': 'PCT-38', '09': 'PCT-33' };

const out = [];
for (const f of fs.readdirSync(dir).filter((x) => /^0[1-9]-.*\.md$/.test(x)).sort()) {
  const lines = fs.readFileSync(path.join(dir, f), 'utf8').split(/\r?\n/);
  let cur = null;
  const push = () => { if (cur) out.push(cur); cur = null; };
  for (let i = 0; i < lines.length; i++) {
    const l = lines[i];
    const m = l.match(/^#{2,5}\s+\**\s*([A-Z]{2,5}-\d{2,3})\b\s*[—:\-–.]*\s*(.*?)\**\s*$/);
    if (m) { push(); cur = { f, arq: f.slice(0, 2), id: m[1], titulo: m[2].replace(/\*\*/g, '').replace(/\|/g, '/').trim(), linha: i + 1, sev: '', esf: '', conf: '' }; continue; }
    if (/^#{1,2}\s/.test(l)) { push(); continue; }
    if (!cur) continue;
    const sev = l.match(/Severidade:?\**:?\s*\**\s*(P[0-3])/i); if (sev && !cur.sev) cur.sev = sev[1].toUpperCase();
    const esf = l.match(/Esfor[çc]o:?\**:?\s*\**\s*([PMG])\b/i); if (esf && !cur.esf) cur.esf = esf[1].toUpperCase();
    const conf = l.match(/Confian[çc]a:?\**:?\s*\**\s*([^*\n|]+)/i); if (conf && !cur.conf) cur.conf = /suspeit/i.test(conf[1]) ? 'suspeita' : 'confirmada';
  }
  push();
}
const ord = { P0: 0, P1: 1, P2: 2, P3: 3, '': 4 };
out.sort((a, b) => ord[a.sev] - ord[b.sev] || a.arq.localeCompare(b.arq) || a.id.localeCompare(b.id, 'pt', { numeric: true }));

const cont = {};
const semPacote = [];
for (const a of out) {
  cont[a.sev || '?'] = (cont[a.sev || '?'] || 0) + 1;
  a.pct = pacoteDe[a.id] || ((a.sev === 'P2' || a.sev === 'P3') ? p2p3[a.arq] : '');
  if (!a.pct) semPacote.push(a.id);
}
let md = '# Índice dos achados — auditoria 08–09/12/2026\n\n';
md += 'Gerado a partir dos relatórios desta pasta. Para ler um achado: abrir o relatório na linha indicada e ler ~30 linhas.\n';
md += '"Ver" aponta o achado principal quando dois relatórios descrevem o mesmo problema (corrigir uma vez só).\n\n';
md += `**Total: ${out.length}** — ` + ['P0', 'P1', 'P2', 'P3'].map((s) => `${s}: ${cont[s] || 0}`).join(' · ') + '\n\n';
md += '| Sev. | ID | Pacote | Esf. | Conf. | Achado | Onde ler | Ver |\n|---|---|---|---|---|---|---|---|\n';
for (const a of out) {
  md += `| ${a.sev || '?'} | ${a.id} | ${a.pct || '—'} | ${a.esf || '?'} | ${a.conf === 'suspeita' ? 'suspeita' : 'conf.'} | ${a.titulo.slice(0, 120)} | [${a.f}:${a.linha}](${a.f}) | ${dup[a.id] || ''} |\n`;
}
fs.writeFileSync(path.join(dir, '00-indice-achados.md'), md, 'utf8');
console.log('TOTAL', out.length, JSON.stringify(cont));
console.log('SEM PACOTE (P0/P1):', semPacote.join(', '));
