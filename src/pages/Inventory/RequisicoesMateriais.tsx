import { quantia } from '../../utils/format';
import React, { useState } from 'react';
import { perguntar } from '../../lib/dialogos';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { itensDaEntrega, saldoRequisicao } from './requisicaoSaldo';
import { numeroBr } from '../../utils/numeroDigitado';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';

interface ProdutoBusca {
  id: string;
  nome: string;
  unidade: string;
}
interface ItemReq {
  produto_id: string;
  nome: string;
  unidade: string;
  quantidade: string;
}

const CENTROS = [
  { v: 'pasto', r: 'Pasto' },
  { v: 'lavoura', r: 'Lavoura' },
  { v: 'bovinocultura', r: 'Rebanho' },
  { v: 'frota', r: 'Frota' },
  { v: 'infra', r: 'Infraestrutura' },
];

/**
 * EST-25: requisição de materiais em uma coluna (celular). Quem pede escolhe os itens; o almoxarife atende
 * e a saída nasce com o centro de custo da requisição. A chave de idempotência evita pedido duplicado
 * quando o sinal cai e o envio é repetido.
 */
export const RequisicoesMateriais: React.FC = () => {
  const { activeTenantId, activeFarm } = useTenant();
  const { can } = usePermissions();
  const podeAtender = can('logistica', 'write');
  const queryClient = useQueryClient();
  const [busca, setBusca] = useState('');
  const [itens, setItens] = useState<ItemReq[]>([]);
  const [centro, setCentro] = useState('pasto');
  const [obs, setObs] = useState('');
  const [chave, setChave] = useState(() => crypto.randomUUID());
  const [depositoAtend, setDepositoAtend] = useState('');
  // EST-24: quanto entregar agora (em branco = tudo o que falta), por "requisição:produto"
  const [entrega, setEntrega] = useState<Record<string, string>>({});

  const { data: achados = [] } = useQuery({
    queryKey: ['req_busca', busca],
    enabled: busca.trim().length >= 2,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('buscar_produtos_requisicao', { p_busca: busca });
      if (error) {
        throw error;
      }
      return (data || []) as ProdutoBusca[];
    },
  });

  const { data: reqs = [] } = useQuery({
    queryKey: ['requisicoes_estoque', activeTenantId, activeFarm?.id],
    enabled: !!activeTenantId,
    queryFn: async () => {
      let q = supabase
        .from('requisicoes_estoque')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false })
        .limit(50);
      if (activeFarm?.id) {
        q = q.eq('fazenda_id', activeFarm.id);
      }
      const { data } = await q;
      return (data || []) as any[];
    },
  });

  const { data: depositos = [] } = useQuery({
    queryKey: ['req_depositos', activeTenantId, activeFarm?.id],
    enabled: !!activeTenantId && !!activeFarm?.id && podeAtender,
    queryFn: async () => {
      const { data } = await supabase
        .from('depositos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('fazenda_id', activeFarm!.id)
        .is('deleted_at', null);
      return (data || []) as { id: string; nome: string }[];
    },
  });

  const criar = useMutation({
    mutationFn: async () => {
      const { data, error } = await supabase.rpc('criar_requisicao_estoque', {
        p_chave: chave,
        p_fazenda_id: activeFarm?.id,
        p_itens: itens.map((i) => ({
          produto_id: i.produto_id,
          quantidade: numeroBr(i.quantidade),
        })),
        p_centro_custo: centro,
        p_observacao: obs || null,
      });
      if (error || !data?.success) {
        throw error || new Error(data?.error);
      }
    },
    onSuccess: () => {
      toast.success('Requisição enviada.');
      setItens([]);
      setObs('');
      setChave(crypto.randomUUID());
      queryClient.invalidateQueries({ queryKey: ['requisicoes_estoque'] });
    },
    onError: (e: any) => toast.error(traduzErroEstoque(e?.message)),
  });

  const decidir = useMutation({
    mutationFn: async ({
      id,
      recusar,
      motivo,
    }: {
      id: string;
      recusar: boolean;
      motivo?: string;
    }) => {
      const { data, error } = recusar
        ? await supabase.rpc('recusar_requisicao_estoque', {
            p_id: id,
            p_motivo: motivo ?? '',
          })
        : await supabase.rpc('atender_requisicao_estoque', {
            p_id: id,
            p_deposito_id: depositoAtend,
            p_itens: itensDaEntrega(id, reqs.find((r) => r.id === id)?.itens || [], entrega) as any,
          });
      if (error || !data?.success) {
        throw error || new Error(data?.error);
      }
    },
    onSuccess: () => {
      toast.success('Requisição atualizada.');
      queryClient.invalidateQueries({ queryKey: ['requisicoes_estoque'] });
    },
    onError: (e: any) => toast.error(traduzErroEstoque(e?.message)),
  });

  // EST-24: o que não foi atendido vira solicitação de compra.
  const comprar = useMutation({
    mutationFn: async (r: any) => {
      const itensFalta = saldoRequisicao(r);
      const { error } = await supabase.from('solicitacoes_compra').insert({
        tenant_id: activeTenantId,
        fazenda_id: r.fazenda_id,
        titulo: `Faltou na requisição ${String(r.id).slice(0, 8)}`,
        departamento: 'Estoque',
        prioridade: 'high',
        status: 'pending',
        solicitante: 'Estoque (requisição de materiais)',
        descricao: 'Saldo não atendido de requisição de materiais.',
        valor_estimado: 0,
        itens: itensFalta,
      } as any);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => toast.success('Solicitação de compra criada com o que faltou.'),
    onError: (e: any) => toast.error(traduzErroEstoque(e?.message)),
  });

  const podeEnviar =
    !!activeFarm?.id && itens.length > 0 && itens.every((i) => numeroBr(i.quantidade) > 0);

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <Breadcrumb
          paths={[
            { label: 'Estoque', href: '/estoque/dashboard' },
            { label: 'Requisições de materiais' },
          ]}
        />
        <h1 className="page-title">Requisições de materiais</h1>
        <p className="page-subtitle">Pedido de itens ao estoque, com o destino do consumo.</p>
      </header>
      <div style={{ maxWidth: 560, display: 'grid', gap: 12 }}>
        <input
          className="tauze-input"
          placeholder="Buscar item (nome, código ou código de barras)"
          value={busca}
          onChange={(e) => setBusca(e.target.value)}
          autoComplete="off"
        />
        {achados.map((p) => (
          <button
            key={p.id}
            className="glass-btn secondary"
            onClick={() => {
              if (!itens.some((i) => i.produto_id === p.id)) {
                setItens([
                  ...itens,
                  { produto_id: p.id, nome: p.nome, unidade: p.unidade, quantidade: '1' },
                ]);
              }
              setBusca('');
            }}
          >
            + {p.nome} ({p.unidade})
          </button>
        ))}
        {itens.map((i) => (
          <div key={i.produto_id} style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
            <span style={{ flex: 1 }}>{i.nome}</span>
            <input
              className="tauze-input"
              style={{ width: 90 }}
              inputMode="decimal"
              aria-label={`Quantidade de ${i.nome}`}
              value={i.quantidade}
              onChange={(e) =>
                setItens(
                  itens.map((x) =>
                    x.produto_id === i.produto_id ? { ...x, quantidade: e.target.value } : x
                  )
                )
              }
            />
            <span>{i.unidade}</span>
            <button
              className="glass-btn secondary"
              aria-label={`Remover ${i.nome}`}
              onClick={() => setItens(itens.filter((x) => x.produto_id !== i.produto_id))}
            >
              ×
            </button>
          </div>
        ))}
        <select className="tauze-input" value={centro} onChange={(e) => setCentro(e.target.value)}>
          {CENTROS.map((c) => (
            <option key={c.v} value={c.v}>
              {c.r}
            </option>
          ))}
        </select>
        <textarea
          className="tauze-input"
          placeholder="Observação (para que, onde)"
          value={obs}
          onChange={(e) => setObs(e.target.value)}
        />
        <button
          className="primary-btn"
          disabled={!podeEnviar || criar.isPending}
          onClick={() => criar.mutate()}
        >
          Enviar requisição
        </button>

        <h3>Requisições recentes</h3>
        {podeAtender && (
          <select
            className="tauze-input"
            value={depositoAtend}
            onChange={(e) => setDepositoAtend(e.target.value)}
          >
            <option value="">Depósito para atender…</option>
            {depositos.map((d) => (
              <option key={d.id} value={d.id}>
                {d.nome}
              </option>
            ))}
          </select>
        )}
        {reqs.map((r) => (
          <div
            key={r.id}
            style={{ border: '1px solid var(--border-color, #ddd)', borderRadius: 8, padding: 8 }}
          >
            <b>{r.status}</b> · {new Date(r.created_at).toLocaleDateString('pt-BR')} ·{' '}
            {r.centro_custo || 'geral'}
            <ul>
              {(r.itens || []).map((i: any) => (
                <li key={i.produto_id}>
                  {i.nome}: {quantia(i.quantidade)} {i.unidade}
                  {r.status !== 'ABERTA' ? ` (atendido ${quantia(i.quantidade_atendida)})` : ''}
                  {podeAtender && (r.status === 'ABERTA' || r.status === 'PARCIAL') && (
                    <input
                      className="tauze-input"
                      style={{ width: 90, marginLeft: 8 }}
                      inputMode="decimal"
                      aria-label={`Entregar agora de ${i.nome}`}
                      placeholder="tudo"
                      value={entrega[`${r.id}:${i.produto_id}`] ?? ''}
                      onChange={(e) =>
                        setEntrega({ ...entrega, [`${r.id}:${i.produto_id}`]: e.target.value })
                      }
                    />
                  )}
                </li>
              ))}
            </ul>
            {podeAtender && (r.status === 'ABERTA' || r.status === 'PARCIAL') && (
              <div style={{ display: 'flex', gap: 8 }}>
                <button
                  className="primary-btn"
                  disabled={!depositoAtend || decidir.isPending}
                  onClick={() => decidir.mutate({ id: r.id, recusar: false })}
                >
                  {r.status === 'PARCIAL' ? 'Atender o restante' : 'Atender'}
                </button>
                {r.status === 'PARCIAL' && (
                  <button
                    className="glass-btn secondary"
                    disabled={comprar.isPending}
                    onClick={() => comprar.mutate(r)}
                  >
                    Faltou? Gerar solicitação de compra
                  </button>
                )}
                {r.status === 'ABERTA' && (
                  <button
                    className="glass-btn secondary"
                    disabled={decidir.isPending}
                    onClick={async () => {
                      const motivo = await perguntar('Motivo da recusa:');
                      if (motivo !== null) {
                        decidir.mutate({ id: r.id, recusar: true, motivo });
                      }
                    }}
                  >
                    Recusar
                  </button>
                )}
              </div>
            )}
          </div>
        ))}
      </div>
    </div>
  );
};

export default RequisicoesMateriais;
