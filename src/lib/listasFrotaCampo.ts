/**
 * Listas que o campo da Frota precisa para funcionar sem sinal. A tela e o "Preparar para o campo"
 * usam a mesma consulta e a mesma chave: o que um guarda, o outro acha.
 */
import { supabase } from './supabase';
import { chaveListaCampo } from './listaComCache';

type Id = string | null | undefined;
type Filtro = (query: any) => any;

export const listasFrotaCampo = {
  maquinas: {
    chave: (t: Id, escopo: Id) => chaveListaCampo('frota_maquinas', t, escopo),
    buscar: (t: Id, filtro: Filtro) =>
      filtro(
        supabase
          .from('maquinas')
          .select(
            'id, nome, tipo, classe, placa, status, fazenda_id, tipo_medidor, horimetro_atual, quilometragem_atual'
          )
          .eq('tenant_id', t as string)
          .neq('status', 'inactive')
          .order('nome')
      ),
  },
  tanques: {
    chave: (t: Id, fazenda: Id) => chaveListaCampo('campo_tanques', t, fazenda),
    buscar: (t: Id, filtro: Filtro) =>
      filtro(
        supabase
          .from('depositos')
          .select('id, nome')
          .eq('tenant_id', t as string)
      )
        .eq('status', 'ativo')
        .is('deleted_at', null)
        .eq('tipo', 'Tanque'),
  },
  combustiveis: {
    chave: (t: Id, tanque: Id) => chaveListaCampo('campo_produtos_tanque', t, tanque),
    buscar: (t: Id, tanque: string) =>
      supabase
        .from('saldos_estoque')
        .select('produto_id, quantidade, produtos(nome, custo_medio)')
        .eq('tenant_id', t as string)
        // com saldo zerado também: a entrada pode não ter sido lançada, e o diesel saiu de verdade
        .eq('deposito_id', tanque)
        .order('quantidade', { ascending: false }),
  },
  pastos: {
    chave: (t: Id, escopo: Id) => chaveListaCampo('frota_pastos', t, escopo),
    buscar: (t: Id, filtro: Filtro) =>
      filtro(
        supabase
          .from('pastos')
          .select('id, nome')
          .eq('tenant_id', t as string)
          .is('deleted_at', null)
          .order('nome')
      ),
  },
  lotes: {
    chave: (t: Id, escopo: Id) => chaveListaCampo('frota_lotes', t, escopo),
    buscar: (t: Id, filtro: Filtro) =>
      filtro(
        supabase
          .from('lotes')
          .select('id, nome, status')
          .eq('tenant_id', t as string)
          .order('nome')
      ),
  },
  operadores: {
    chave: (t: Id) => chaveListaCampo('frota_operadores', t),
    buscar: (t: Id) =>
      supabase
        .from('vw_frota_operadores')
        .select('*')
        .eq('tenant_id', t as string)
        .order('nome'),
  },
  checklistModelos: {
    chave: (t: Id) => chaveListaCampo('frota_checklist_modelos', t),
    buscar: (t: Id) =>
      supabase
        .from('frota_checklist_modelos')
        .select('id, tipo_maquina, itens')
        .eq('tenant_id', t as string),
  },
};
