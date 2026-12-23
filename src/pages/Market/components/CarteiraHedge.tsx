import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { Link } from 'react-router-dom';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { arrobasProtegidas, type HedgeDeContrato, type PosicaoB3 } from './arrobasProtegidas';

const arr = (n: number) => `${n.toLocaleString('pt-BR', { maximumFractionDigits: 2 })} @`;

interface HedgeDoContrato extends HedgeDeContrato {
  id: string;
  instrumento: string;
  preco_travado: number;
  vencimento: string | null;
  contratos: { numero_contrato: string | null } | null;
}

/** Uma visão só do que está protegido, venha da B3 ou de um contrato de venda. */
export const CarteiraHedge: React.FC = () => {
  const { activeTenantId } = useFarmFilter();
  const { data } = useQuery({
    queryKey: ['carteira_hedge', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 0,
    queryFn: async () => {
      const [b3, contratos] = await Promise.all([
        supabase
          .from('vw_hedge_posicoes')
          .select('ticker, lado, status, arrobas_total')
          .eq('tenant_id', activeTenantId!),
        supabase
          .from('contratos_hedge')
          .select(
            'id, instrumento, quantidade_arroba, preco_travado, vencimento, status, contratos(numero_contrato)'
          )
          .eq('tenant_id', activeTenantId!)
          .eq('status', 'ABERTA')
          .order('vencimento'),
      ]);
      if (b3.error || contratos.error) {
        throw new Error((b3.error || contratos.error)!.message);
      }
      return {
        b3: (b3.data || []) as unknown as PosicaoB3[],
        contratos: (contratos.data || []) as unknown as HedgeDoContrato[],
      };
    },
  });

  if (!data) {
    return null;
  }
  const t = arrobasProtegidas(data.b3, data.contratos);
  if (!data.contratos.length && !t.naB3) {
    return null;
  }
  return (
    <section className="intelligence-panel premium-card" style={{ marginBottom: 24 }}>
      <div className="panel-header-tauze">
        <div className="title-info">
          <div>
            <h3>Proteção total: {arr(t.total)}</h3>
            <p>
              {arr(t.naB3)} em posições na B3 + {arr(t.emContratos)} em hedges de contratos de
              venda. Se a mesma operação foi registrada nos dois lugares, ela conta duas vezes.
            </p>
          </div>
        </div>
      </div>
      {data.contratos.length > 0 && (
        <ul style={{ margin: 0, padding: '0 20px 16px', listStyle: 'none', fontSize: 12 }}>
          {data.contratos.map((c) => (
            <li key={c.id} style={{ padding: '4px 0' }}>
              <Link to="/vendas/contrato">
                Contrato {c.contratos?.numero_contrato || 'sem número'}
              </Link>
              {' · '}
              {c.instrumento.replace('_', ' ')} · {arr(Number(c.quantidade_arroba))} a{' '}
              {Number(c.preco_travado).toLocaleString('pt-BR', {
                style: 'currency',
                currency: 'BRL',
              })}
              /@
            </li>
          ))}
        </ul>
      )}
    </section>
  );
};
