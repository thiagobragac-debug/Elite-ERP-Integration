import type { QueryClient } from '@tanstack/react-query';

/**
 * Consultas que leem cada cadastro, em qualquer tela. Cada tela guarda a lista com o seu próprio nome;
 * quem salvava só atualizava a sua, e o item novo não aparecia nas outras até recarregar.
 * `cadastrosAtualizados.test.ts` lê o código e reprova consulta nova que ficar fora daqui.
 */
export const CONSULTAS_POR_CADASTRO = {
  depositos: [
    'warehouses',
    'depositos',
    'inventory_form_depositos',
    'movimentacao_depositos',
    'recebimento_depositos',
    'req_depositos',
    'transferencias_depositos',
    'ficha_depositos',
    'haras_depositos',
    'protocolo_exec_depositos',
    'audit_deposito_nome',
    'estoque_repro',
    'campo_tanques',
    'frota_receb_tanques',
    'frota_bomba_tanques',
    'inventario_rotativo',
    'lotes_validades',
    'saldo_inicial_base',
  ],
  lotes: [
    'lotes',
    'lotes_embarque',
    'lotes_select',
    'lotes_compra',
    'animal-filter-lotes',
    'animal-import-contexto',
    'desmama_lotes',
    'estacao_lotes_femeas',
    'estacao_touros_opcoes',
    'frota_frete_opcoes',
    'frota_apontamento_opcoes',
    'consumo_centro_custo',
    'report',
  ],
  pastos: [
    'pastos',
    'lotform-pastos',
    'chegada_pastos',
    'checkout_pastos',
    'animal-import-contexto',
    'frota_apontamento_opcoes',
    'consumo_centro_custo',
    'report',
  ],
  parceiros: [
    'purchasing_suppliers',
    'parceiros-crm',
    'prestadores_sanidade',
    'compradores_romaneio',
    'haras_fornecedores',
    'parceiros_comissionado',
    'contas-recorrentes-opcoes',
    'adiant-parceiros',
    'frota_frete_opcoes',
    'market_ofertas_parceiros',
    'purchasing_quotations',
    'sales_dashboard',
    'pedidos-venda',
    'report',
  ],
  contas_bancarias: ['contas-bancarias', 'contas_bancarias', 'adiant-contas', 'report'],
} as const;

export type Cadastro = keyof typeof CONSULTAS_POR_CADASTRO;

/** Chamar depois de criar, alterar ou excluir um cadastro. Só rebusca o que está em uso na tela. */
export function atualizarCadastro(queryClient: QueryClient, cadastro: Cadastro): void {
  const chaves: readonly unknown[] = CONSULTAS_POR_CADASTRO[cadastro];
  void queryClient.invalidateQueries({ predicate: (q) => chaves.includes(q.queryKey[0]) });
}
