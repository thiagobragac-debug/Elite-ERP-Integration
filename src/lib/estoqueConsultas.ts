// Lógica pura das telas de consulta do Estoque (PCT-34: ficha do item, posição em data,
// rastreabilidade, faixa de alertas, folha de contagem e contagem por embalagem).

export interface LinhaPosicao {
  produto_id: string;
  produto_nome: string;
  unidade: string;
  deposito_id: string;
  deposito_nome: string;
  quantidade: number;
  custo_medio: number;
  valor: number;
}

export interface TotaisPosicao {
  itens: number;
  depositos: number;
  valor: number;
}

/** Totais da posição de estoque: itens distintos, depósitos distintos e valor somado. */
export function totaisPosicao(
  linhas: Pick<LinhaPosicao, 'produto_id' | 'deposito_id' | 'valor'>[]
): TotaisPosicao {
  const itens = new Set<string>();
  const deps = new Set<string>();
  let valor = 0;
  for (const l of linhas) {
    itens.add(l.produto_id);
    deps.add(l.deposito_id);
    valor += Number(l.valor || 0);
  }
  return { itens: itens.size, depositos: deps.size, valor: Math.round(valor * 100) / 100 };
}

const ROTULO_TIPO_KARDEX: Record<string, string> = {
  SALDO_ANTERIOR: 'Saldo anterior',
  ENTRADA: 'Entrada',
  SAIDA: 'Saída',
  CONSUMO: 'Consumo',
  AJUSTE: 'Ajuste',
};

export function rotuloTipoKardex(tipo: string | null | undefined): string {
  if (!tipo) {
    return '—';
  }
  return ROTULO_TIPO_KARDEX[tipo] || tipo.charAt(0) + tipo.slice(1).toLowerCase();
}

/** Entrada soma, saída e consumo subtraem; o resto (saldo anterior) não tem sinal. */
export function sinalKardex(tipo: string | null | undefined): 1 | -1 | 0 {
  if (tipo === 'ENTRADA') {
    return 1;
  }
  if (tipo === 'SAIDA' || tipo === 'CONSUMO') {
    return -1;
  }
  return 0;
}

export interface LoteDeposito {
  lote: string;
  validade: string | null;
  quantidade: number;
  dias_para_vencer: number | null;
}

export type SituacaoLote = 'vencido' | 'vence_logo' | 'ok' | 'sem_validade';

/** Situação do lote: vencido, vence dentro do prazo de alerta, ok ou sem validade. */
export function situacaoLote(dias: number | null | undefined, diasAlerta = 30): SituacaoLote {
  if (dias === null || dias === undefined) {
    return 'sem_validade';
  }
  if (dias < 0) {
    return 'vencido';
  }
  return dias <= diasAlerta ? 'vence_logo' : 'ok';
}

export interface EntradaAlertas {
  itensRuptura?: number;
  itensVencidos?: number;
  itensAVencer?: number;
  diasAlerta?: number;
  inventariosAguardando?: number;
  requisicoesAbertas?: number;
  transferenciasEmTransito?: number;
}

export interface AlertaEstoque {
  chave: string;
  nivel: 'critico' | 'atencao' | 'info';
  texto: string;
  rota: string;
}

const plural = (n: number, s: string, p: string) => `${n} ${n === 1 ? s : p}`;

/** Faixa de alertas do dashboard: só entram os que têm quantidade, do mais grave ao menos grave. */
export function montarAlertasEstoque(e: EntradaAlertas): AlertaEstoque[] {
  const out: AlertaEstoque[] = [];
  const venc = e.itensVencidos || 0;
  if (venc > 0) {
    out.push({
      chave: 'vencidos',
      nivel: 'critico',
      texto: `${plural(venc, 'item com lote vencido', 'itens com lote vencido')}`,
      rota: '/estoque/lotes?faixa=vencido',
    });
  }
  const rup = e.itensRuptura || 0;
  if (rup > 0) {
    out.push({
      chave: 'ruptura',
      nivel: 'critico',
      texto: `${plural(rup, 'item abaixo do mínimo', 'itens abaixo do mínimo')}`,
      rota: '/estoque/insumo',
    });
  }
  const aVencer = Math.max((e.itensAVencer || 0) - venc, 0);
  if (aVencer > 0) {
    out.push({
      chave: 'a_vencer',
      nivel: 'atencao',
      texto: `${plural(aVencer, 'item vence', 'itens vencem')} em até ${e.diasAlerta || 30} dias`,
      rota: '/estoque/lotes?faixa=ate30',
    });
  }
  const inv = e.inventariosAguardando || 0;
  if (inv > 0) {
    out.push({
      chave: 'inventario',
      nivel: 'atencao',
      texto: `${plural(inv, 'inventário aguardando aprovação', 'inventários aguardando aprovação')}`,
      rota: '/estoque/inventario',
    });
  }
  const tr = e.transferenciasEmTransito || 0;
  if (tr > 0) {
    out.push({
      chave: 'transito',
      nivel: 'info',
      texto: `${plural(tr, 'transferência em trânsito', 'transferências em trânsito')}`,
      rota: '/estoque/movimentacao',
    });
  }
  const rq = e.requisicoesAbertas || 0;
  if (rq > 0) {
    out.push({
      chave: 'requisicoes',
      nivel: 'info',
      texto: `${plural(rq, 'requisição de materiais aberta', 'requisições de materiais abertas')}`,
      rota: '/estoque/requisicoes',
    });
  }
  return out;
}

/** Quantidade na unidade do produto a partir de embalagens (ex.: 3 caixas × 12 = 36). */
export function qtdPorEmbalagem(qtdEmbalagens: string | number, fator: number): number | null {
  const q =
    typeof qtdEmbalagens === 'number' ? qtdEmbalagens : parseFloat(qtdEmbalagens.replace(',', '.'));
  if (!Number.isFinite(q) || q < 0 || !Number.isFinite(fator) || fator <= 0) {
    return null;
  }
  return Math.round(q * fator * 10000) / 10000;
}

const esc = (s: unknown) => String(s ?? '').replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

export interface ItemFolha {
  nome: string;
  unidade: string;
  lote: string;
  validade: string | null;
}

/**
 * Folha de contagem às cegas: produto, lote e validade, com campo em branco para a quantidade.
 * Nunca recebe o saldo do sistema, por isso ele não tem como sair impresso.
 */
export function folhaContagemHtml(
  cabecalho: { deposito: string; categoria: string; data: string },
  itens: ItemFolha[]
): string {
  const dataBr = (d: string | null) => {
    if (!d) {
      return 'Sem validade';
    }
    const [a, m, dia] = d.slice(0, 10).split('-');
    return `${dia}/${m}/${a}`;
  };
  const linhas = [...itens]
    .sort((a, b) => a.nome.localeCompare(b.nome))
    .map(
      (i) =>
        `<tr><td>${esc(i.nome)}</td><td>${esc(i.lote)}</td><td>${esc(dataBr(i.validade))}</td><td>${esc(i.unidade)}</td><td class="q"></td><td class="q"></td></tr>`
    )
    .join('');
  return `<!DOCTYPE html><html lang="pt-BR"><head><meta charset="utf-8"><title>Folha de contagem</title>
<style>body{font-family:Arial,sans-serif;font-size:12px;margin:24px}h1{font-size:16px;margin:0 0 4px}
p{margin:2px 0 12px;color:#444}table{width:100%;border-collapse:collapse}
th,td{border:1px solid #888;padding:6px 8px;text-align:left}th{background:#eee;font-size:11px}
td.q{width:90px;height:26px}</style></head><body>
<h1>Folha de contagem — ${esc(cabecalho.deposito)}</h1>
<p>Categoria: ${esc(cabecalho.categoria)} · Data: ${esc(cabecalho.data)} · Contagem às cegas (sem saldo do sistema)</p>
<table><thead><tr><th>Produto</th><th>Lote</th><th>Validade</th><th>Un.</th><th>Qtd. contada</th><th>Recontagem</th></tr></thead>
<tbody>${linhas}</tbody></table>
<p style="margin-top:24px">Contador: ____________________ &nbsp; Conferente: ____________________</p>
</body></html>`;
}

/**
 * Ações gravadas no perfil para a chave de módulo `logistica_requisicao`: o servidor
 * (fn_pode_modulo) pede a ação `create`, e a matriz da tela só tem "Criar/Editar" (`write`).
 * Mantém `create` espelhando `write` para quem só requisita.
 */
export function acoesRequisicao(acoes: string[]): string[] {
  const set = new Set(acoes);
  if (set.has('write')) {
    set.add('create');
  } else {
    set.delete('create');
  }
  return Array.from(set);
}

/** Sugestão de texto para o campo origem/destino de uma entrada em depósito de terceiros (EST-29). */
export function sugestaoRemessaTerceiros(dono: string | null | undefined): string {
  const d = (dono || '').trim();
  return d ? `Remessa de terceiros: ${d} (NF ` : 'Remessa de terceiros: ';
}

/** Valida os campos de terceiros do depósito; devolve a mensagem de erro ou null se está ok. */
export function validaDepositoTerceiros(
  deTerceiros: boolean,
  proprietario: string | null | undefined
): string | null {
  if (deTerceiros && !(proprietario || '').trim()) {
    return 'Informe de quem é o estoque guardado neste depósito de terceiros.';
  }
  return null;
}

/** Em depósito de terceiros a remessa (origem/destino) é obrigatória e o custo fica zerado. */
export function remessaTerceirosFaltando(
  deTerceiros: boolean,
  origemDestino: string | null | undefined
): boolean {
  return deTerceiros && !(origemDestino || '').trim();
}
