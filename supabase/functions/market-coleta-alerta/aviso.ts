/**
 * Texto do e-mail de falha da coleta de cotações, sem rede e sem banco (testado em src/lib/avisoColeta.test.ts).
 */

const NOMES: Record<string, string> = {
  boi_gordo_cepea: 'Boi gordo',
  bezerro_ms_cepea: 'Bezerro MS',
  bezerro_sp_cepea: 'Bezerro SP',
  milho_cepea: 'Milho',
};

export interface DadosAviso {
  /** dia útil que ficou sem cotação (AAAA-MM-DD) */
  dia: string;
  faltando: string[];
  falhas_seguidas: number;
}

export interface Mensagem {
  assunto: string;
  texto: string;
  html: string;
}

const dataBR = (iso: string): string => {
  const [a, m, d] = iso.split('-');
  return `${d}/${m}/${a}`;
};

const escapar = (s: string): string =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

/** Valida o corpo recebido do agendador; devolve null se algo estiver fora do formato. */
export function lerDados(corpo: unknown): DadosAviso | null {
  const c = corpo as Partial<DadosAviso> | null;
  if (!c || typeof c.dia !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(c.dia)) {
    return null;
  }
  const faltando = Array.isArray(c.faltando)
    ? c.faltando.filter((x): x is string => typeof x === 'string' && x in NOMES)
    : [];
  const falhas = Number.isInteger(c.falhas_seguidas) ? Number(c.falhas_seguidas) : 0;
  return { dia: c.dia, faltando, falhas_seguidas: Math.max(falhas, 0) };
}

export function montarMensagem(d: DadosAviso): Mensagem {
  const dia = dataBR(d.dia);
  const nomes = d.faltando.map((i) => NOMES[i]);
  const quais =
    nomes.length > 0
      ? `Sem a cotação de ${dia}: ${nomes.join(', ')}.`
      : `${d.falhas_seguidas} coletas seguidas não trouxeram a cotação de ${dia}.`;
  const linhas = [
    quais,
    '',
    'A coleta automática tentou às 18h45, 20h e 23h (horário de Brasília). Os clientes veem o aviso de cotação atrasada nas telas do Mercado, e os alertas de preço não disparam até a cotação entrar.',
    '',
    'O que fazer: abra Painel > Saúde do Sistema > Cotações do Mercado para ver o resultado de cada tentativa. Se o CEPEA ainda não publicou, a coleta tenta de novo no próximo dia útil; se o widget mudou, a coleta precisa de ajuste.',
  ];
  const texto = linhas.join('\n');
  const html = linhas
    .map((l) => (l === '' ? '' : `<p>${escapar(l)}</p>`))
    .filter(Boolean)
    .join('\n');
  return { assunto: `Coleta de cotações com falha: ${dia}`, texto, html };
}
