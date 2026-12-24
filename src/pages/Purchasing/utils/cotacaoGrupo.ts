import { quantos } from '../../../lib/concordar';
import type { Proposta, ResumoCotacao } from './cotacao';

/**
 * COM-03: solicitação com vários itens vira um mapa por item, ligados por `grupo_id`. A lista mostra uma
 * linha por grupo; o comparativo do grupo soma, por fornecedor, o custo de todos os itens (o frete do
 * fornecedor está só no mapa do primeiro item). Fornecedor sem proposta válida em algum item do grupo não
 * entra na comparação do grupo.
 */
interface LinhaGrupo {
  id: string;
  grupo: true;
  grupo_id: string;
  mapas: any[];
  tenant_id: string;
  titulo: string;
  quantidade: string;
  unidade: string;
  status: 'closed' | 'analyzing';
  created_at: string;
  pedido: null;
  resumo: ResumoCotacao;
  /** fornecedores contratados (um por item); vazio enquanto algum item está em análise */
  vencedoresTexto: string;
}

function resumirGrupo(mapas: any[]): ResumoCotacao {
  const porFornecedor = new Map<string, Proposta[]>();
  mapas.forEach((m) =>
    (m.resumo?.propostas || []).forEach((p: Proposta) => {
      if (!p.supplier_id) {
        return;
      }
      porFornecedor.set(p.supplier_id, [...(porFornecedor.get(p.supplier_id) || []), p]);
    })
  );
  const propostas: Proposta[] = [...porFornecedor.entries()].map(([supplier_id, lista], indice) => {
    const completa = lista.length === mapas.length && lista.every((p) => p.valida);
    return {
      indice,
      supplier_id,
      nome: lista[0].nome,
      preco: 0,
      frete: lista.reduce((s, p) => s + p.frete, 0),
      prazo: Math.max(...lista.map((p) => p.prazo)),
      condicao: lista[0].condicao,
      validade: lista[0].validade,
      vencedor: false,
      custoTotal: lista.reduce((s, p) => s + p.custoTotal, 0),
      valida: completa,
      statusFornecedor: lista[0].statusFornecedor,
    };
  });
  const validas = propostas.filter((p) => p.valida);
  const porCusto = [...validas].sort((a, b) => a.custoTotal - b.custoTotal);
  const menor = porCusto[0] || null;
  const maior = porCusto[porCusto.length - 1] || null;
  const economiaValor =
    validas.length >= 2 && menor && maior ? maior.custoTotal - menor.custoTotal : 0;
  return {
    propostas,
    validas,
    menor,
    maior,
    maisRapida:
      [...validas].filter((p) => p.prazo > 0).sort((a, b) => a.prazo - b.prazo)[0] || null,
    vencedor: null,
    economiaValor,
    economiaPercentual:
      maior && maior.custoTotal > 0 ? (economiaValor / maior.custoTotal) * 100 : 0,
  };
}

/** Troca os mapas de um mesmo grupo (2 ou mais) por uma linha de grupo; os demais ficam como estão. */
export function agruparCotacoes(mapas: any[]): any[] {
  const grupos = new Map<string, any[]>();
  mapas.forEach((m) => {
    if (m.grupo_id) {
      grupos.set(m.grupo_id, [...(grupos.get(m.grupo_id) || []), m]);
    }
  });
  const jaEmitido = new Set<string>();
  const saida: any[] = [];
  for (const m of mapas) {
    const lista = m.grupo_id ? grupos.get(m.grupo_id) || [] : [];
    if (lista.length < 2) {
      saida.push(m);
      continue;
    }
    if (jaEmitido.has(m.grupo_id)) {
      continue;
    }
    jaEmitido.add(m.grupo_id);
    const ordenados = [...lista].sort(
      (a, b) => (a.solicitacao_item_idx ?? 0) - (b.solicitacao_item_idx ?? 0)
    );
    const todosFechados = ordenados.every((x) => x.status === 'closed');
    const nomes = ordenados.map((x) => x.titulo);
    const venc = todosFechados
      ? [...new Set(ordenados.map((x) => x.resumo?.vencedor?.nome).filter(Boolean))]
      : [];
    const linha: LinhaGrupo = {
      id: `grp:${m.grupo_id}`,
      grupo: true,
      grupo_id: m.grupo_id,
      mapas: ordenados,
      tenant_id: m.tenant_id,
      titulo: `${quantos(ordenados.length, 'item', 'itens')}: ${nomes.slice(0, 3).join(', ')}${nomes.length > 3 ? '…' : ''}`,
      quantidade: quantos(ordenados.length, 'item', 'itens'),
      unidade: '',
      status: todosFechados ? 'closed' : 'analyzing',
      created_at: m.created_at,
      pedido: null,
      resumo: resumirGrupo(ordenados),
      vencedoresTexto: venc.join(', '),
    };
    saida.push(linha);
  }
  return saida;
}

/** KPI "Mapas em análise": um grupo (solicitação com vários itens) é um processo só, como na lista. */
export function contarProcessosEmAnalise(linhas: { status?: string }[]): number {
  return linhas.filter((l) => l.status !== 'closed').length;
}
