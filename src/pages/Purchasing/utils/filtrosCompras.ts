import { supabase } from '../../../lib/supabase';
import { dataBrasilia, hojeBrasilia } from '../../../utils/date';

/**
 * Filtro `or(...)` das telas de Compras que prometem buscar por número ou parceiro.
 * Devolve o texto do filtro (nunca a consulta: devolver a consulta de uma função assíncrona a executaria).
 * Vírgula, parênteses e curingas quebrariam o filtro e ficam fora do termo.
 */
export async function filtroNumeroOuParceiro(
  tenantId: string | null,
  busca: string,
  colunaNumero: 'numero_pedido' | 'numero_nota'
): Promise<string | null> {
  const termo = busca.replace(/[,()%*\\"]/g, ' ').trim();
  if (!termo) {
    return null;
  }
  const { data, error } = await supabase
    .from('parceiros')
    .select('id')
    .eq('tenant_id', tenantId as string)
    .ilike('nome', `%${termo}%`)
    .limit(200);
  if (error) {
    throw error;
  }
  const ids = (data || []).map((p: any) => p.id);
  const partes = [`${colunaNumero}.ilike.%${termo}%`];
  if (ids.length > 0) {
    partes.push(`fornecedor_id.in.(${ids.join(',')})`);
  }
  return partes.join(',');
}

/** Ciclo do pedido: aguardando alçada, liberado, recebido (nota lançada) ou cancelado. */
export const STATUS_ABERTOS = ['pending_approval', 'ordered', 'partial'];
export const STATUS_ENCERRADOS = ['received', 'cancelled'];

/** Pedido em aberto com a entrega vencida. Quem vence hoje ainda está no prazo. */
export const pedidoAtrasado = (
  p: { status?: string | null; previsao_entrega?: string | null },
  hoje = hojeBrasilia()
): boolean =>
  STATUS_ABERTOS.includes(String(p.status)) && !!p.previsao_entrega && p.previsao_entrega < hoje;

/** Topo do controle deslizante de volume comprado: significa "sem teto". */
export const TETO_VOLUME = 1000000;

/** Filtro da lista de fornecedores (a mesma lista vai para os cartões, o mapa e a exportação). */
export function filtrarFornecedores<T extends Record<string, any>>(
  lista: T[],
  f: { busca: string; status: string; categories: string[]; maxSpend: number }
): T[] {
  return lista.filter(
    (s) =>
      contemTermo(f.busca, [s.nome, s.fantasia, s.cnpj_cpf, s.contato, s.categoria]) &&
      (f.status === 'all' || s.status === f.status) &&
      (f.categories.length === 0 || f.categories.includes(s.categoria)) &&
      (f.maxSpend >= TETO_VOLUME || Number(s.totalSpend || 0) <= f.maxSpend)
  );
}

/** Busca simples da tela: algum dos textos contém o termo digitado. */
export const contemTermo = (termo: string, textos: (string | null | undefined)[]): boolean => {
  const t = termo.trim().toLowerCase();
  return (
    !t ||
    textos.some((x) =>
      String(x || '')
        .toLowerCase()
        .includes(t)
    )
  );
};

/** Dia do registro (horário de Brasília) entre as duas datas, com o primeiro e o último dia inclusos. */
export const dentroDoPeriodo = (criadoEm: string, de: string, ate: string): boolean => {
  const dia = dataBrasilia(new Date(criadoEm));
  return (!de || dia >= de) && (!ate || dia <= ate);
};
