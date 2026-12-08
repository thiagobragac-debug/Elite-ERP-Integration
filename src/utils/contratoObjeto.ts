/**
 * Objeto do contrato (produto, volume, unidade, preço, moeda, mecanismo de preço).
 *
 * A tabela `contratos` ainda não tem colunas para esses dados (só cabeçalho + `descricao`).
 * Até a migração do modelo de dados, o objeto viaja dentro da `descricao`: uma linha legível
 * ("Objeto: ...") e uma marca `[[objeto:{json}]]` que permite reabrir o contrato na edição
 * sem perder nada. As cláusulas digitadas pelo usuário ficam intactas.
 */

export type MecanismoPreco = 'fixed' | 'to_fix' | 'exchange';

export interface ObjetoContrato {
  produto: string;
  quantidade: number;
  unidade: string;
  preco: number;
  moeda: 'BRL' | 'USD';
  mecanismo: MecanismoPreco;
}

const ROTULO_MECANISMO: Record<MecanismoPreco, string> = {
  fixed: 'preço fixo fechado',
  to_fix: 'a fixar na entrega',
  exchange: 'referência de bolsa',
};

const MARCA = /\n?\[\[objeto:(\{.*\})\]\]\s*$/s;

const fmt = (n: number) => n.toLocaleString('pt-BR', { maximumFractionDigits: 2 });

/** Monta a descrição gravável: linha legível + cláusulas + marca com o objeto em JSON. */
export function embutirObjeto(clausulas: string, objeto: ObjetoContrato): string {
  const texto = (clausulas || '').trim();
  const temObjeto = objeto.produto.trim() !== '' || objeto.quantidade > 0;
  if (!temObjeto) {
    return texto;
  }
  const volume = objeto.quantidade > 0 ? `${fmt(objeto.quantidade)} ${objeto.unidade}` : '';
  const preco =
    objeto.preco > 0 ? `a ${objeto.moeda} ${fmt(objeto.preco)}/${objeto.unidade}` : '';
  const linha = `Objeto: ${[objeto.produto.trim(), volume, preco].filter(Boolean).join(' • ')} (${ROTULO_MECANISMO[objeto.mecanismo]})`;
  return [linha, texto, `[[objeto:${JSON.stringify(objeto)}]]`].filter(Boolean).join('\n');
}

/** Separa a descrição gravada em cláusulas do usuário + objeto (se houver marca válida). */
export function extrairObjeto(descricao?: string | null): {
  clausulas: string;
  objeto: ObjetoContrato | null;
} {
  const bruto = descricao || '';
  const m = MARCA.exec(bruto);
  if (!m) {
    return { clausulas: bruto.trim(), objeto: null };
  }
  let objeto: ObjetoContrato | null;
  try {
    const j = JSON.parse(m[1]);
    objeto = {
      produto: String(j.produto ?? ''),
      quantidade: Number(j.quantidade) || 0,
      unidade: String(j.unidade ?? 'UN'),
      preco: Number(j.preco) || 0,
      moeda: j.moeda === 'USD' ? 'USD' : 'BRL',
      mecanismo: ['fixed', 'to_fix', 'exchange'].includes(j.mecanismo) ? j.mecanismo : 'fixed',
    };
  } catch {
    objeto = null;
  }
  let resto = bruto.slice(0, m.index).replace(/^Objeto: [^\n]*\n?/, '');
  resto = resto.trim();
  return { clausulas: resto, objeto };
}
