import React, { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { mensagemAmigavel } from '../../../utils/erros';
import { lerLimite } from '../../../utils/limitesOperacao';

/** ADM-14: limites opcionais de baixa de animais e cancelamento de venda (o servidor é quem aplica). */
export const LimitesOperacaoCard: React.FC<{ tenantId?: string | null }> = ({ tenantId }) => {
  const queryClient = useQueryClient();
  const [baixa, setBaixa] = useState<string | null>(null);
  const [venda, setVenda] = useState<string | null>(null);

  // Sem a tabela (migration ainda não aplicada) a consulta falha e o cartão não aparece.
  const { data, isSuccess } = useQuery({
    queryKey: ['limites_operacao', tenantId],
    enabled: !!tenantId,
    retry: false,
    queryFn: async () => {
      const { data, error } = await (supabase as any)
        .from('tenant_limites_operacao')
        .select('baixa_animais_ate, cancelamento_venda_ate')
        .eq('tenant_id', tenantId)
        .maybeSingle();
      if (error) {
        throw error;
      }
      return data as {
        baixa_animais_ate: number | null;
        cancelamento_venda_ate: number | null;
      } | null;
    },
  });

  const baixaMostrada = baixa ?? String(data?.baixa_animais_ate ?? '');
  const vendaMostrada = venda ?? String(data?.cancelamento_venda_ate ?? '');

  const salvar = useMutation({
    mutationFn: async () => {
      const { error } = await (supabase as any).rpc('salvar_limites_operacao', {
        p_tenant_id: tenantId,
        p_baixa_animais: lerLimite(baixaMostrada, true),
        p_cancelamento_venda: lerLimite(vendaMostrada),
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: async () => {
      await queryClient.invalidateQueries({ queryKey: ['limites_operacao'] });
      setBaixa(null);
      setVenda(null);
      toast.success('Limites de operação salvos.');
    },
    onError: (err: any) => toast.error(`❌ ${mensagemAmigavel(err)}`),
  });

  if (!isSuccess) {
    return null;
  }

  return (
    <div
      style={{
        display: 'flex',
        flexWrap: 'wrap',
        alignItems: 'center',
        gap: 12,
        padding: '12px 16px',
        marginBottom: 16,
        borderRadius: 10,
        border: '1px solid hsl(var(--border))',
      }}
    >
      <div style={{ flex: '1 1 280px' }}>
        <div style={{ fontWeight: 800, fontSize: 13 }}>
          Baixa de animais e cancelamento de venda
        </div>
        <div style={{ fontSize: 12, opacity: 0.75 }}>
          Acima destes limites, só quem tem permissão de aprovar conclui a operação. A baixa soma o
          que a pessoa registrou nas últimas 24 horas. Em branco, não há limite.
        </div>
      </div>
      <label style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 12 }}>
        Baixa até (animais)
        <input
          type="text"
          inputMode="numeric"
          className="tauze-input small"
          style={{ width: 90 }}
          value={baixaMostrada}
          onChange={(e) => setBaixa(e.target.value)}
          placeholder="sem limite"
        />
      </label>
      <label style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 12 }}>
        Cancelar venda até R$
        <input
          type="text"
          inputMode="decimal"
          className="tauze-input small"
          style={{ width: 120 }}
          value={vendaMostrada}
          onChange={(e) => setVenda(e.target.value)}
          placeholder="sem limite"
        />
      </label>
      <button
        type="button"
        className="primary-btn"
        disabled={(baixa === null && venda === null) || salvar.isPending}
        onClick={() => salvar.mutate()}
      >
        Salvar
      </button>
    </div>
  );
};
