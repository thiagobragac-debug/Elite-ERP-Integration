import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { CalendarCheck } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';

export interface ItemCalendarioOpcao {
  id: string;
  nome: string;
  tipo: string | null;
}

/** SAN-06: liga o manejo a um item do calendário sanitário (conta como "feito" mesmo com o título livre). */
export const ItemCalendarioCampo: React.FC<{
  value: string;
  onChange: (id: string, item?: ItemCalendarioOpcao) => void;
}> = ({ value, onChange }) => {
  const { activeTenantId } = useTenant();
  const { data } = useQuery({
    queryKey: ['calendario_sanitario_ativos', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 30_000,
    queryFn: async () => {
      const { data: rows, error } = await (supabase as any)
        .from('calendario_sanitario')
        .select('id, nome, tipo')
        .eq('ativo', true)
        .order('nome');
      if (error) {
        throw error;
      }
      return (rows ?? []) as ItemCalendarioOpcao[];
    },
  });
  const itens = data ?? [];
  if (itens.length === 0) {
    return null;
  }
  return (
    <div className="tauze-field-group">
      <label className="tauze-label">
        <CalendarCheck size={14} /> Item do calendário sanitário (opcional)
      </label>
      <select
        className="tauze-input"
        value={value}
        onChange={(e) =>
          onChange(
            e.target.value,
            itens.find((i) => i.id === e.target.value)
          )
        }
      >
        <option value="">Nenhum</option>
        {itens.map((i) => (
          <option key={i.id} value={i.id}>
            {i.nome}
          </option>
        ))}
      </select>
    </div>
  );
};
