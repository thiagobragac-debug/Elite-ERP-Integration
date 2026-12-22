import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { formatDateBR } from '../../../utils/date';

interface MatrizEmCarencia {
  animal_id: string;
  brinco: string | null;
  liberacao: string;
  manejo: string | null;
}

/** BOV-B-15: fêmeas com o leite em descarte (o dia `liberacao` ainda é de descarte). */
export const CarenciaLeiteAviso: React.FC<{ tenantId: string | null }> = ({ tenantId }) => {
  const { data } = useQuery({
    queryKey: ['report', 'carencia_leite', tenantId],
    enabled: !!tenantId,
    queryFn: async () => {
      const { data: linhas, error } = await (supabase as any).rpc('fn_animais_em_carencia_leite', {
        p_tenant_id: tenantId,
      });
      // Banco sem a migration: o aviso simplesmente não aparece.
      return error ? [] : ((linhas ?? []) as MatrizEmCarencia[]);
    },
  });

  if (!Array.isArray(data) || data.length === 0) {
    return null;
  }
  return (
    <section
      aria-label="Leite em descarte"
      style={{
        margin: '0 0 16px',
        padding: '12px 16px',
        borderRadius: 12,
        border: '1px solid #fde68a',
        background: '#fffbeb',
        color: '#92400e',
        fontSize: 13,
        maxHeight: 120,
        overflowY: 'auto',
      }}
    >
      <strong>Leite em descarte ({data.length}): </strong>
      {data.map((m) => (
        <span key={m.animal_id} title={m.manejo ?? undefined} style={{ marginRight: 12 }}>
          {m.brinco ?? '—'} até {formatDateBR(m.liberacao)}
        </span>
      ))}
    </section>
  );
};
