import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { AlertTriangle } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { usePermissions } from '../../../hooks/usePermissions';
import { avisoSemCustoOrigem } from '../../../utils/valorImplantacao';

/** V-11: "N de M animais vendidos sem custo de origem; a margem está superestimada". Só para quem vê o Financeiro. */
export const AvisoCustoOrigem: React.FC<{ romaneioId: string }> = ({ romaneioId }) => {
  const { can } = usePermissions();
  const { data } = useQuery({
    queryKey: ['romaneio_sem_custo_origem', romaneioId],
    enabled: !!romaneioId && can('financeiro', 'read'),
    staleTime: 60_000,
    retry: false,
    queryFn: async () => {
      const { data: mg, error } = await supabase.rpc('margem_romaneio', { p_romaneio: romaneioId });
      if (error) {
        throw error;
      }
      return mg as unknown as { animais_sem_origem?: number; animais_vendidos?: number };
    },
  });
  const texto = avisoSemCustoOrigem(data?.animais_sem_origem, data?.animais_vendidos);
  if (!texto) {
    return null;
  }
  return (
    <div
      role="status"
      style={{
        display: 'flex',
        gap: 8,
        alignItems: 'flex-start',
        padding: '10px 12px',
        marginTop: 8,
        borderRadius: 10,
        border: '1px solid rgba(245, 158, 11, 0.4)',
        background: 'rgba(245, 158, 11, 0.08)',
        fontSize: 13,
      }}
    >
      <AlertTriangle size={16} color="#d97706" style={{ flexShrink: 0, marginTop: 1 }} />
      <span>{texto} Informe o valor na ficha do animal, em Origem.</span>
    </div>
  );
};
