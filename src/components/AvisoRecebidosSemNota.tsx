import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { Link } from 'react-router-dom';
import { PackageOpen } from 'lucide-react';
import { useTenant } from '../contexts/TenantContext';
import { supabase } from '../lib/supabase';
import { quantos } from '../lib/concordar';

export interface RecebidoSemNota {
  recebimento_id: string;
  pedido_id: string | null;
  numero_pedido: string | null;
  data_recebimento: string;
  dias: number;
  produto_id: string;
  produto: string;
  unidade: string | null;
  quantidade: number;
}

/** Uma frase por recebimento: "#PC-12 há 3 dias: 25 kg de Sal mineral, 10 un de Brinco". */
export function resumoDosRecebidos(itens: RecebidoSemNota[]): string[] {
  const porRecebimento = new Map<string, RecebidoSemNota[]>();
  itens.forEach((i) =>
    porRecebimento.set(i.recebimento_id, [...(porRecebimento.get(i.recebimento_id) || []), i])
  );
  return [...porRecebimento.values()]
    .sort((a, b) => b[0].dias - a[0].dias)
    .map((grupo) => {
      const [primeiro] = grupo;
      const quando = primeiro.dias > 0 ? `há ${quantos(primeiro.dias, 'dia', 'dias')}` : 'hoje';
      const lista = grupo
        .slice(0, 3)
        .map(
          (i) =>
            `${Number(i.quantidade).toLocaleString('pt-BR')} ${i.unidade || 'un'} de ${i.produto}`
        )
        .join(', ');
      const resto = grupo.length > 3 ? ` e mais ${grupo.length - 3}` : '';
      return `${primeiro.numero_pedido ? `Pedido ${primeiro.numero_pedido}` : 'Recebimento'}, ${quando}: ${lista}${resto}`;
    });
}

/**
 * EST-05: o que foi conferido na descarga e ainda não tem nota não está no saldo. Sem este aviso a pessoa vê "0 kg"
 * com o caminhão já descarregado e compra de novo.
 */
export const AvisoRecebidosSemNota: React.FC<{ fazendaId?: string | null }> = ({ fazendaId }) => {
  const { activeTenantId } = useTenant();
  const { data } = useQuery({
    queryKey: ['recebidos_sem_nota', activeTenantId, fazendaId ?? null],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    retry: false,
    queryFn: async () => {
      let q = supabase
        .from('vw_recebimentos_sem_nota' as any)
        .select(
          'recebimento_id, pedido_id, numero_pedido, data_recebimento, dias, produto_id, produto, unidade, quantidade'
        )
        .eq('tenant_id', activeTenantId);
      if (fazendaId) {
        q = q.eq('fazenda_id', fazendaId);
      }
      const { data: linhas, error } = await q.order('data_recebimento').limit(500);
      if (error) {
        throw error;
      }
      return (linhas || []) as unknown as RecebidoSemNota[];
    },
  });
  const itens = Array.isArray(data) ? data : [];
  if (itens.length === 0) {
    return null;
  }
  const frases = resumoDosRecebidos(itens);
  return (
    <div
      role="status"
      style={{
        display: 'flex',
        gap: 10,
        padding: '12px 14px',
        marginBottom: 16,
        border: '1px solid hsl(38 92% 50% / 0.4)',
        background: 'hsl(38 92% 50% / 0.08)',
        borderRadius: 12,
        fontSize: 13,
        lineHeight: 1.5,
      }}
    >
      <PackageOpen size={18} style={{ flexShrink: 0, color: '#b45309' }} />
      <div>
        <strong>
          {frases.length === 1
            ? '1 recebimento conferido espera a nota.'
            : `${frases.length} recebimentos conferidos esperam a nota.`}
        </strong>{' '}
        O material está na fazenda, mas só entra no saldo quando a nota de entrada for lançada.
        <ul style={{ margin: '6px 0', paddingLeft: 18 }}>
          {frases.slice(0, 5).map((f) => (
            <li key={f}>{f}</li>
          ))}
          {frases.length > 5 && <li>e mais {frases.length - 5}</li>}
        </ul>
        <Link to="/compras/nota" style={{ textDecoration: 'underline', fontWeight: 600 }}>
          Lançar a nota de entrada
        </Link>
      </div>
    </div>
  );
};
