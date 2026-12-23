import React from 'react';
import { confirmar } from '../../../lib/dialogos';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';

/** FIN-17: selo do ano entregue e alerta quando o Financeiro muda depois dele. */
export const SeloLcdpr: React.FC<{ ano: number; tenantId?: string | null }> = ({
  ano,
  tenantId,
}) => {
  const qc = useQueryClient();
  const chave = ['lcdpr_selo', tenantId, ano];
  const { data: selo } = useQuery({
    queryKey: chave,
    enabled: !!tenantId,
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('lcdpr_verificar_selo' as any, { p_ano: ano });
      // função ainda não aplicada no banco: o selo simplesmente não aparece
      return error ? null : (data as any);
    },
  });
  const selar = useMutation({
    mutationFn: async () => {
      const { error } = await supabase.rpc('lcdpr_selar_ano' as any, { p_ano: ano });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success(`LCDPR ${ano} marcado como entregue.`);
      qc.invalidateQueries({ queryKey: chave });
    },
    onError: (e: any) => toast.error(e.message),
  });

  if (!selo) {
    return null;
  }
  return (
    <div style={{ display: 'flex', gap: 12, alignItems: 'center', flexWrap: 'wrap' }}>
      {selo.selado && selo.divergente && (
        <strong role="alert" style={{ color: '#f43f5e' }}>
          LCDPR {ano} entregue difere do Financeiro.
        </strong>
      )}
      {selo.selado && !selo.divergente && (
        <span>Entregue em {new Date(selo.selado_em).toLocaleDateString('pt-BR')}.</span>
      )}
      <button
        type="button"
        className="glass-btn secondary"
        disabled={selar.isPending}
        onClick={async () => {
          if (await confirmar(`Registrar que o LCDPR ${ano} foi entregue com os dados atuais?`)) {
            selar.mutate();
          }
        }}
      >
        {selo.selado ? 'Selar novamente' : 'Marcar como entregue'}
      </button>
    </div>
  );
};
