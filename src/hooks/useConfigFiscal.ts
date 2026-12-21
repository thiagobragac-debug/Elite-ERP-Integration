import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { useTenant } from '../contexts/TenantContext';

/** Configuração fiscal da empresa (tabela tenant_config_fiscal). Campos nulos = não informado. */
export interface ConfigFiscal {
  tenant_id: string;
  tipo_pessoa: 'PF' | 'PJ' | null;
  regime_tributario: 'simples' | 'presumido' | 'real' | null;
  usa_lcdpr: boolean;
  funrural_retem_compra: boolean;
  /** COM-06: empresa que aproveita crédito de IPI e ICMS-ST não os soma ao custo. */
  credita_ipi_st_compras?: boolean;
  /** COM-18: retenção configurável na compra de gado de produtor rural PF (padrão desligada). */
  funrural_animais_retem?: boolean;
  funrural_animais_aliq_inss?: number;
  funrural_animais_aliq_senar?: number;
  funrural_animais_dia_venc?: number;
  funrural_aliquota_compra: number | null;
  rat_aliquota_compra: number | null;
  senar_aliquota_compra: number | null;
  funrural_aliquota_venda: number | null;
  /** VIVO-09: base do Funrural retido no acerto de venda/abate (padrão provisório até o contador confirmar). */
  funrural_venda_base?: 'BRUTO' | 'BRUTO_BONIF' | 'BRUTO_BONIF_DESC';
  adiantamento_lcdpr: 'DATA_DO_DINHEIRO' | 'NAO_LANCAR';
  adiantamento_desconta_limite: boolean;
  conta_contabil_adiant_clientes: string | null;
  conta_contabil_adiant_fornecedores: string | null;
  adiantamento_alerta_dias: number | null;
  lcdpr_natureza_adiant_receita: string;
  lcdpr_natureza_adiant_despesa: string;
  lcdpr_valor_base: 'PAGO' | 'TITULO';
  barter_lcdpr: 'NAO_LANCAR' | 'NA_RECEBIMENTO';
  /** FIN-02: receita pelo bruto + retenção do comprador como despesa (Receita nº 29/30) ou só o líquido recebido */
  lcdpr_retencao_modo: 'BRUTO_E_DESPESA' | 'LIQUIDO';
  financiamento_lcdpr: 'SO_JUROS' | 'PARCELA_INTEIRA' | 'NAO_LANCAR';
  contador_nome: string | null;
  contador_email: string | null;
  observacoes: string | null;
  /** PCT-16 (COM-07): categoria financeira dos títulos de nota de entrada quando a nota e o produto não indicam uma. */
  compras_categoria_padrao_id?: string | null;
  /** PCT-16 (COM-07): categoria financeira dos tributos retidos na nota de entrada. */
  tributos_retidos_categoria_id?: string | null;
}

export const CONFIG_FISCAL_PADRAO: Omit<ConfigFiscal, 'tenant_id'> = {
  tipo_pessoa: null,
  regime_tributario: null,
  usa_lcdpr: false,
  funrural_retem_compra: false,
  funrural_animais_retem: false,
  funrural_animais_aliq_inss: 1.3,
  funrural_animais_aliq_senar: 0.2,
  funrural_animais_dia_venc: 20,
  funrural_aliquota_compra: null,
  rat_aliquota_compra: null,
  senar_aliquota_compra: null,
  funrural_aliquota_venda: null,
  funrural_venda_base: 'BRUTO_BONIF',
  adiantamento_lcdpr: 'DATA_DO_DINHEIRO',
  adiantamento_desconta_limite: true,
  conta_contabil_adiant_clientes: null,
  conta_contabil_adiant_fornecedores: null,
  adiantamento_alerta_dias: null,
  lcdpr_natureza_adiant_receita: '01',
  lcdpr_natureza_adiant_despesa: '29',
  lcdpr_valor_base: 'PAGO',
  barter_lcdpr: 'NA_RECEBIMENTO',
  lcdpr_retencao_modo: 'BRUTO_E_DESPESA',
  financiamento_lcdpr: 'SO_JUROS',
  contador_nome: null,
  contador_email: null,
  observacoes: null,
};

export const useConfigFiscal = () => {
  const { activeTenantId } = useTenant();
  const query = useQuery({
    queryKey: ['config-fiscal', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 0,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('tenant_config_fiscal')
        .select('*')
        .eq('tenant_id', activeTenantId!)
        .maybeSingle();
      // Tabela ausente (migration pendente) ou sem linha: usa o padrão, sem derrubar a tela.
      if (error) {
        return null;
      }
      return (data as ConfigFiscal | null) ?? null;
    },
  });
  const config: ConfigFiscal | null = activeTenantId
    ? { tenant_id: activeTenantId, ...CONFIG_FISCAL_PADRAO, ...(query.data || {}) }
    : null;
  return { config, informada: !!query.data, isLoading: query.isLoading };
};
