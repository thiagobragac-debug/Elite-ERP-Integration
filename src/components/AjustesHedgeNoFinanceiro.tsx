import React, { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { useTenant } from '../contexts/TenantContext';
import { supabase } from '../lib/supabase';
import { quantos } from '../lib/concordar';
import { usePermissions } from '../hooks/usePermissions';

interface Props {
  origem: 'POSICAO' | 'CONTRATO';
  /** Posição de hedge ou hedge do contrato. */
  paiId: string;
  /** Muda quando um ajuste é lançado ou desfeito, para reler a lista. */
  versao?: unknown;
}

const brl = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/**
 * MER-02: o ajuste diário da bolsa é dinheiro na conta da corretora. O botão leva ao Financeiro só o que ainda não
 * foi (ganho = a receber, perda = a pagar); o servidor garante que cada ajuste entra uma vez.
 */
export const AjustesHedgeNoFinanceiro: React.FC<Props> = ({ origem, paiId, versao }) => {
  const { activeTenantId } = useTenant();
  const qc = useQueryClient();
  const { can } = usePermissions();
  const podeLancar = can('financeiro', 'write'); // o servidor recusa sem ela
  const [enviando, setEnviando] = useState(false);
  const chave = ['hedge_ajustes_fora_do_financeiro', origem, paiId];
  const { data: pendentes = [] } = useQuery({
    queryKey: [...chave, versao ?? null],
    enabled: !!activeTenantId && !!paiId && podeLancar,
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase
        .from((origem === 'POSICAO' ? 'hedge_ajustes' : 'contratos_hedge_ajustes') as any)
        .select('id, data, valor')
        .eq('tenant_id', activeTenantId)
        .eq(origem === 'POSICAO' ? 'posicao_id' : 'hedge_id', paiId)
        .is('titulo_id', null)
        .neq('valor', 0)
        .order('data');
      if (error) {
        throw error;
      }
      return (data || []) as unknown as { id: string; data: string; valor: number }[];
    },
  });
  if (!podeLancar || pendentes.length === 0) {
    return null;
  }
  const saldo = pendentes.reduce((s, a) => s + Number(a.valor), 0);

  const enviar = async () => {
    setEnviando(true);
    let feitos = 0;
    let erro: string | null = null;
    for (const a of pendentes) {
      const { error } = await supabase.rpc('hedge_ajuste_no_financeiro', {
        p_origem: origem,
        p_ajuste_id: a.id,
      });
      if (error) {
        erro = error.message;
        break;
      }
      feitos += 1;
    }
    setEnviando(false);
    if (feitos > 0) {
      toast.success(
        feitos === 1
          ? '1 ajuste lançado no Financeiro.'
          : `${feitos} ajustes lançados no Financeiro.`
      );
    }
    if (erro) {
      toast.error(erro);
    }
    void qc.invalidateQueries({ queryKey: chave });
    void qc.invalidateQueries({ queryKey: ['contas_receber'] });
    void qc.invalidateQueries({ queryKey: ['contas_pagar'] });
  };

  return (
    <button
      type="button"
      className="glass-btn secondary"
      disabled={enviando}
      onClick={() => void enviar()}
      title="Ganho vira conta a receber da corretora; perda vira conta a pagar."
    >
      {enviando
        ? 'Lançando…'
        : `Lançar no Financeiro: ${quantos(pendentes.length, 'ajuste', 'ajustes')} (${brl(saldo)})`}
    </button>
  );
};
