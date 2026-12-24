/**
 * Consultas do carrinho de consumo (depósitos e produtos), separadas da tela para o
 * "Preparar para o campo" guardar no aparelho exatamente o que o carrinho vai pedir (UX-03).
 */
import { lerTudo } from '../utils/supabasePaging';
import { supabase } from './supabase';

type Resultado = { data: any[] | null; error?: unknown };

type FiltroDeFazenda = (query: any) => any;

export async function buscarDepositosDoCarrinho(
  applyFarmFilter: FiltroDeFazenda,
  tenantId: string
): Promise<Resultado> {
  return (await applyFarmFilter(
    supabase
      .from('depositos')
      .select('id, nome, de_terceiros, proprietario_nome')
      .eq('tenant_id', tenantId)
  )
    .eq('status', 'ativo')
    .is('deleted_at', null)
    .order('nome')) as Resultado;
}

export async function buscarProdutosDoCarrinho(
  tenantId: string,
  filterModule: string | undefined,
  mode: string
): Promise<Resultado> {
  let pQuery = supabase
    .from('produtos')
    .select(
      `
          id, nome, unidade, ean, codigo, peso_unitario_kg, custo_medio, custo_padrao, custo_ultima_compra, is_storable, controla_lote, categoria_id, carencia_abate_dias, carencia_leite_dias,
          categorias_sistema!produtos_categoria_id_fkey(nome)
        `
    )
    .eq('tenant_id', tenantId)
    .eq('is_active', true)
    .is('deleted_at', null);

  if (filterModule) {
    const allowedModules = ['geral', filterModule];
    if (filterModule.startsWith('bovinocultura_')) {
      allowedModules.push('bovinocultura_geral');
      // Legado: categorias criadas quando o módulo ainda se chamava "pecuaria"
      // (ex.: Medicamentos/Vacinas ligadas a `pecuaria_sanidade`) sumiam do
      // carrinho — não dava para selecionar nenhum fármaco na Sanidade.
      allowedModules.push(filterModule.replace('bovinocultura_', 'pecuaria_'), 'pecuaria_geral');
    }
    if (filterModule.startsWith('frota_')) {
      allowedModules.push('frota_geral');
    }

    const { data: catData } = await supabase
      .from('categorias_sistema')
      .select('id')
      .eq('tenant_id', tenantId)
      .eq('modulo', 'estoque')
      // Categoria sem módulo vinculado (criada pelo cadastro do insumo) vale como "geral":
      // `.in()` sozinho descartava NULL e o produto sumia do carrinho de Sanidade/Nutrição/Frota.
      .or(`modulo_vinculado.is.null,modulo_vinculado.in.(${allowedModules.join(',')})`);

    if (catData && catData.length > 0) {
      // produto sem categoria (ex.: criado no saldo inicial) também aparece, para não sumir do manejo
      pQuery = pQuery.or(
        `categoria_id.is.null,categoria_id.in.(${catData.map((c: any) => c.id).join(',')})`
      );
    }
  }

  // EST-28: movimentação de estoque só lista item estocável (serviço não tem saldo).
  if (mode === 'movement') {
    pQuery = pQuery.neq('is_storable', false).or('tipo.is.null,tipo.eq.produto');
  }

  return (await lerTudo<any>(pQuery.order('nome').order('id') as any)) as Resultado;
}
