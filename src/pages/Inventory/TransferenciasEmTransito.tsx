import { quantia } from '../../utils/format';
import { quantos } from '../../lib/concordar';
import React, { useState } from 'react';
import { confirmar } from '../../lib/dialogos';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Truck } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { numeroBr } from '../../utils/numeroDigitado';

interface ItemTransferencia {
  produto_id: string;
  nome: string;
  unidade: string;
  quantidade: number;
  quantidade_recebida?: number;
}

interface Transferencia {
  id: string;
  status: 'EM_TRANSITO' | 'RECEBIDA' | 'CANCELADA' | 'ESTORNADA';
  origem_deposito_id: string;
  destino_deposito_id: string;
  origem_fazenda_id: string;
  destino_fazenda_id: string;
  enviado_em: string;
  recebido_em: string | null;
  itens: ItemTransferencia[];
}

const ROTULO_STATUS: Record<string, string> = {
  EM_TRANSITO: 'Em trânsito',
  RECEBIDA: 'Recebida',
  CANCELADA: 'Cancelada',
  ESTORNADA: 'Estornada',
};

/** EST-17: documentos de transferência entre fazendas — envio, conferência no recebimento e cancelamento. */
export const TransferenciasEmTransito: React.FC = () => {
  const { activeTenantId, activeFarm } = useTenant();
  const { can } = usePermissions();
  const podeEscrever = can('logistica', 'write');
  const queryClient = useQueryClient();
  const [conferencia, setConferencia] = useState<Record<string, Record<string, string>>>({});

  const { data: docs = [], isLoading } = useQuery({
    queryKey: ['transferencias_estoque', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('transferencias_estoque')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('enviado_em', { ascending: false })
        .limit(100);
      if (error) {
        throw error;
      }
      return (data || []) as Transferencia[];
    },
  });

  const { data: nomesDeposito = {} } = useQuery({
    queryKey: ['transferencias_depositos', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data } = await supabase
        .from('depositos')
        .select('id, nome, fazendas(nome)')
        .eq('tenant_id', activeTenantId);
      const m: Record<string, string> = {};
      (data || []).forEach((d: any) => {
        m[d.id] = `${d.fazendas?.nome ? `${d.fazendas.nome} — ` : ''}${d.nome}`;
      });
      return m;
    },
  });

  const acao = useMutation({
    mutationFn: async ({ id, tipo }: { id: string; tipo: 'receber' | 'cancelar' }) => {
      if (tipo === 'cancelar') {
        const { data, error } = await supabase.rpc('cancelar_transferencia_estoque', { p_id: id });
        if (error || !data?.success) {
          throw error || new Error(data?.error);
        }
        return;
      }
      const doc = docs.find((d) => d.id === id);
      const itens = (doc?.itens || []).map((i) => ({
        produto_id: i.produto_id,
        quantidade_recebida: conferencia[id]?.[i.produto_id]?.trim()
          ? numeroBr(conferencia[id][i.produto_id])
          : Number(i.quantidade),
      }));
      if (itens.some((i) => !(i.quantidade_recebida >= 0))) {
        throw new Error('Quantidade recebida inválida: use só números, como 1.250,50.');
      }
      const { data, error } = await supabase.rpc('receber_transferencia_estoque', {
        p_id: id,
        p_itens: itens,
      });
      if (error || !data?.success) {
        throw error || new Error(data?.error);
      }
    },
    onSuccess: (_d, v) => {
      toast.success(v.tipo === 'receber' ? 'Transferência recebida.' : 'Transferência cancelada.');
      queryClient.invalidateQueries({ queryKey: ['transferencias_estoque'] });
      queryClient.invalidateQueries({ queryKey: ['movements'] });
    },
    onError: (e: any) => toast.error(traduzErroEstoque(e?.message)),
  });

  const podeAgir = (d: Transferencia, lado: 'origem' | 'destino') =>
    podeEscrever &&
    d.status === 'EM_TRANSITO' &&
    (!activeFarm?.id ||
      (lado === 'destino' ? d.destino_fazenda_id : d.origem_fazenda_id) === activeFarm.id);

  return (
    <ModernTable
      mobileCards
      loading={isLoading}
      emptyState={
        <EmptyState
          title="Nenhuma transferência entre fazendas"
          description="Transferências para outra fazenda ficam aqui em trânsito até o destino conferir e receber."
          icon={Truck}
        />
      }
      data={docs}
      columns={[
        {
          header: 'Enviada em',
          accessor: (d: Transferencia) => new Date(d.enviado_em).toLocaleDateString('pt-BR'),
        },
        {
          header: 'Origem → destino',
          accessor: (d: Transferencia) =>
            `${nomesDeposito[d.origem_deposito_id] || '—'} → ${nomesDeposito[d.destino_deposito_id] || '—'}`,
          align: 'left' as const,
        },
        {
          header: 'Itens (enviado / recebido)',
          align: 'left' as const,
          accessor: (d: Transferencia) => (
            <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
              {d.itens.map((i) => (
                <div key={i.produto_id}>
                  {i.nome}: {quantia(i.quantidade)} {i.unidade}
                  {d.status === 'RECEBIDA'
                    ? ` / ${quantia(i.quantidade_recebida ?? i.quantidade)}`
                    : ''}
                  {podeAgir(d, 'destino') && (
                    <input
                      className="tauze-input"
                      style={{ width: 90, marginLeft: 8 }}
                      inputMode="decimal"
                      placeholder="recebido"
                      aria-label={`Quantidade recebida de ${i.nome}`}
                      value={conferencia[d.id]?.[i.produto_id] ?? ''}
                      onChange={(e) =>
                        setConferencia((c) => ({
                          ...c,
                          [d.id]: { ...(c[d.id] || {}), [i.produto_id]: e.target.value },
                        }))
                      }
                    />
                  )}
                </div>
              ))}
            </div>
          ),
        },
        {
          header: 'Situação',
          accessor: (d: Transferencia) => {
            // EST-26: transferência parada em trânsito precisa chamar atenção
            const dias = Math.floor((Date.now() - new Date(d.enviado_em).getTime()) / 86400000);
            return d.status === 'EM_TRANSITO' && dias >= 3 ? (
              <span style={{ color: '#b45309', fontWeight: 600 }}>
                {ROTULO_STATUS[d.status]} há {quantos(dias, 'dia', 'dias')}
              </span>
            ) : (
              ROTULO_STATUS[d.status]
            );
          },
        },
        {
          header: 'Ações',
          accessor: (d: Transferencia) => (
            <div style={{ display: 'flex', gap: 8 }}>
              {podeAgir(d, 'destino') && (
                <button
                  className="primary-btn"
                  disabled={acao.isPending}
                  onClick={() => acao.mutate({ id: d.id, tipo: 'receber' })}
                >
                  Receber
                </button>
              )}
              {podeAgir(d, 'origem') && (
                <button
                  className="glass-btn secondary"
                  disabled={acao.isPending}
                  onClick={async () => {
                    if (await confirmar('Cancelar a transferência e devolver os itens à origem?')) {
                      acao.mutate({ id: d.id, tipo: 'cancelar' });
                    }
                  }}
                >
                  Cancelar
                </button>
              )}
            </div>
          ),
        },
      ]}
    />
  );
};

export default TransferenciasEmTransito;
