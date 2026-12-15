import React from 'react';
import { Link } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { Truck } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { usePermissions } from '../../hooks/usePermissions';

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/**
 * Frete da Frota ligado a uma compra de animais ou a um romaneio de embarque: mostra o que já foi
 * lançado e leva ao formulário de frete com os dados da origem preenchidos.
 */
export const FreteVinculado: React.FC<{
  compraId?: string | null;
  romaneioId?: string | null;
  /** a compra já tem frete FOB no custo: não oferece lançar de novo */
  freteNaCompra?: boolean;
}> = ({ compraId, romaneioId, freteNaCompra = false }) => {
  const { can } = usePermissions();
  const origem = compraId || romaneioId;
  const coluna = compraId ? 'compra_id' : 'romaneio_id';

  const { data: fretes = [] } = useQuery({
    queryKey: ['frota_fretes', 'origem', coluna, origem],
    enabled: !!origem && can('frota', 'read'),
    queryFn: async () => {
      const { data, error } = await supabase
        .from('vw_frota_fretes')
        .select('id, custo_total, transportadora_nome, maquina_nome, custo_por_cabeca')
        .eq(coluna, origem as string);
      if (error) {
        throw error;
      }
      return (data || []) as {
        id: string;
        custo_total: number;
        transportadora_nome: string | null;
        maquina_nome: string | null;
        custo_por_cabeca: number | null;
      }[];
    },
  });

  // compra FOB sem frete na Frota: o próprio campo já avisa para não lançar de novo
  if (!origem || !can('frota', 'read') || (freteNaCompra && fretes.length === 0)) {
    return null;
  }

  return (
    <div
      style={{
        display: 'flex',
        flexWrap: 'wrap',
        gap: '6px 12px',
        alignItems: 'center',
        padding: '10px 14px',
        marginTop: 10,
        borderRadius: 10,
        border: '1px solid hsl(var(--border))',
        fontSize: 12,
      }}
    >
      <Truck size={14} />
      {fretes.length > 0 ? (
        fretes.map((f) => (
          <span key={f.id}>
            Frete na Frota: <strong>{brl(Number(f.custo_total))}</strong>
            {f.transportadora_nome || f.maquina_nome
              ? ` · ${f.transportadora_nome || f.maquina_nome}`
              : ''}
            {f.custo_por_cabeca ? ` · ${brl(Number(f.custo_por_cabeca))}/cab.` : ''}
          </span>
        ))
      ) : (
        <span style={{ color: 'hsl(var(--text-muted))' }}>
          Nenhum frete da Frota ligado a este documento.
        </span>
      )}
      {!freteNaCompra && can('frota', 'write') && (
        <Link
          to={`/frota/maquina?aba=fretes&${compraId ? 'frete_compra' : 'frete_romaneio'}=${origem}`}
          style={{ fontWeight: 700 }}
        >
          {fretes.length > 0 ? 'Lançar outro frete' : 'Lançar frete na Frota'}
        </Link>
      )}
    </div>
  );
};
