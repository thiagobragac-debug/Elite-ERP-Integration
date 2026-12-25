import { AvisoRecebidosSemNota } from '../../components/AvisoRecebidosSemNota';
import React, { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { avisoRetencao, resumoAbatimento } from '../Purchasing/utils/devolucao';
import { hojeBrasilia } from '../../utils/date';
import { montarItensRecebimento, textoAReceber, type LinhaConferencia } from './recebimentoRegras';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';

const STATUS: Record<string, string> = {
  PENDENTE: 'Aguardando nota',
  CONFERIDO: 'Confere com a nota',
  DIVERGENTE: 'Divergência com a nota',
  RESOLVIDO: 'Resolvido',
  CANCELADO: 'Cancelado',
};
const mensagem = (e: any) =>
  toast.error(traduzErroEstoque(e.message || '').replace(/^[A-Z_]{5,}:\s*/, ''));

/**
 * EST-06: conferência da descarga, em uma coluna (celular). Opcional: a nota lançada sem recebimento
 * continua dando entrada direta. Com recebimento, o estoque entra pelo contado quando a nota é lançada.
 */
export const RecebimentoCompras: React.FC = () => {
  const { activeTenantId, activeFarm } = useTenant();
  const { can } = usePermissions();
  const podeConferir = can('logistica', 'write') || can('compras', 'write');
  const qc = useQueryClient();
  const [pedidoId, setPedidoId] = useState('');
  const [linhas, setLinhas] = useState<LinhaConferencia[]>([]);
  const [data, setData] = useState(hojeBrasilia());
  const [obs, setObs] = useState('');
  const [motivo, setMotivo] = useState<Record<string, string>>({});

  const pedidos = useQuery({
    queryKey: ['pedidos_a_receber', activeTenantId, activeFarm?.id],
    enabled: !!activeTenantId && podeConferir,
    retry: false,
    // pedido criado há pouco tem de aparecer ao voltar para a tela
    refetchOnMount: 'always',
    queryFn: async () => {
      const r = await supabase.rpc('rpc_pedidos_a_receber' as any, {
        p_fazenda_id: activeFarm?.id || null,
      });
      if (r.error) {
        throw r.error;
      }
      return (r.data || []) as any[];
    },
  });

  const recebimentos = useQuery({
    queryKey: ['recebimentos_compra', activeTenantId, activeFarm?.id],
    enabled: !!activeTenantId,
    retry: false,
    queryFn: async () => {
      let q = supabase
        .from('recebimentos_compra' as any)
        .select('*, pedidos_compra(numero_pedido)')
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: false })
        .limit(50);
      if (activeFarm?.id) {
        q = q.eq('fazenda_id', activeFarm.id);
      }
      const r = await q;
      if (r.error) {
        throw r.error;
      }
      return (r.data || []) as any[];
    },
  });

  const { data: depositos = [] } = useQuery({
    queryKey: ['recebimento_depositos', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const r = await supabase
        .from('depositos')
        .select('id, nome, fazenda_id')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .order('nome');
      return (r.data || []) as any[];
    },
  });

  const pedido = (pedidos.data || []).find((p) => p.id === pedidoId);
  const depositosDoPedido = depositos.filter(
    (d) => !pedido?.fazenda_id || d.fazenda_id === pedido.fazenda_id
  );

  const escolher = (id: string) => {
    setPedidoId(id);
    const p = (pedidos.data || []).find((x) => x.id === id);
    setLinhas(
      (p?.itens || []).map((i: any) => ({
        produto_id: i.produto_id,
        nome: `${i.nome} (${textoAReceber(i)})`,
        fator: Number(i.embalagem_fator) || 1,
        controla_lote: !!i.controla_lote,
        recebido: '',
        avaria: '',
        lote: '',
        data_validade: '',
        deposito_id: i.deposito_id || '',
      }))
    );
  };
  const editar = (n: number, campo: keyof LinhaConferencia, v: string) =>
    setLinhas((ls) => ls.map((l, i) => (i === n ? { ...l, [campo]: v } : l)));
  const atualizar = () => {
    qc.invalidateQueries({ queryKey: ['recebimentos_compra'] });
    qc.invalidateQueries({ queryKey: ['pedidos_a_receber'] });
  };

  const salvar = useMutation({
    mutationFn: async () => {
      const { erro, itens } = montarItensRecebimento(linhas);
      if (erro) {
        throw new Error(erro);
      }
      const r = await supabase.rpc('rpc_registrar_recebimento' as any, {
        p_pedido: pedidoId,
        p_data: data,
        p_itens: itens,
        p_observacao: obs || null,
      });
      if (r.error) {
        throw r.error;
      }
    },
    onSuccess: () => {
      toast.success('Recebimento registrado. O estoque entra quando a nota for lançada.');
      setPedidoId('');
      setLinhas([]);
      setObs('');
      atualizar();
    },
    onError: mensagem,
  });

  const acao = useMutation({
    mutationFn: async ({ id, tipo }: { id: string; tipo: string }) => {
      const r =
        tipo === 'cancelar'
          ? await supabase.rpc('rpc_cancelar_recebimento' as any, { p_recebimento: id })
          : await supabase.rpc('rpc_resolver_recebimento' as any, {
              p_recebimento: id,
              p_acao: tipo,
              p_motivo: motivo[id] || '',
            });
      if (r.error) {
        throw r.error;
      }
      return r.data as any;
    },
    onSuccess: (r) => {
      const valores = r && (Number(r.abatido) > 0 || Number(r.credito) > 0);
      toast.success(valores ? `Feito: ${resumoAbatimento(r)}` : 'Feito.', { duration: 6000 });
      const guia = avisoRetencao(r);
      if (guia) {
        toast(guia, { icon: '⚠️', duration: 12000 });
      }
      atualizar();
    },
    onError: mensagem,
  });

  const indisponivel = recebimentos.isError;
  const resolver = (id: string, tipo: string, rotulo: string) => (
    <button type="button" className="secondary-btn" onClick={() => acao.mutate({ id, tipo })}>
      {rotulo}
    </button>
  );

  return (
    <div className="animate-slide-up tela-em-coluna">
      <header className="page-header">
        <Breadcrumb
          paths={[
            { label: 'Estoque', href: '/estoque/dashboard' },
            { label: 'Recebimento de compras' },
          ]}
        />
        <h1 className="page-title">Recebimento de compras</h1>
        <p className="page-subtitle">
          Conferência do que foi descarregado. Sem recebimento, a nota fiscal continua dando entrada
          direta no estoque.
        </p>
      </header>

      <AvisoRecebidosSemNota fazendaId={activeFarm?.id} />

      {indisponivel && <p role="alert">O recebimento ainda não está disponível neste banco.</p>}

      {!indisponivel && podeConferir && (
        <form
          style={{ display: 'flex', flexDirection: 'column', gap: 12, maxWidth: 720 }}
          onSubmit={(e) => {
            e.preventDefault();
            salvar.mutate();
          }}
        >
          <label className="tauze-label">
            Pedido que chegou
            <select
              className="tauze-input"
              value={pedidoId}
              onChange={(e) => escolher(e.target.value)}
            >
              <option value="">Selecione...</option>
              {(pedidos.data || []).map((p) => (
                <option key={p.id} value={p.id}>
                  #{p.numero_pedido} · {p.fornecedor || 'Fornecedor'}
                </option>
              ))}
            </select>
          </label>
          {linhas.map((l, n) => (
            <fieldset key={`${l.produto_id}-${n}`} className="tauze-input-grid grid-col-2">
              <legend>{l.nome}</legend>
              <label className="tauze-label">
                Recebido em bom estado
                <input
                  className="tauze-input"
                  inputMode="decimal"
                  value={l.recebido}
                  onChange={(e) => editar(n, 'recebido', e.target.value)}
                />
              </label>
              <label className="tauze-label">
                Avariado
                <input
                  className="tauze-input"
                  inputMode="decimal"
                  value={l.avaria}
                  onChange={(e) => editar(n, 'avaria', e.target.value)}
                />
              </label>
              <label className="tauze-label">
                Depósito
                <select
                  className="tauze-input"
                  value={l.deposito_id}
                  onChange={(e) => editar(n, 'deposito_id', e.target.value)}
                >
                  <option value="">Selecione...</option>
                  {depositosDoPedido.map((d) => (
                    <option key={d.id} value={d.id}>
                      {d.nome}
                    </option>
                  ))}
                </select>
              </label>
              {l.controla_lote && (
                <>
                  <label className="tauze-label">
                    Lote
                    <input
                      className="tauze-input"
                      value={l.lote}
                      onChange={(e) => editar(n, 'lote', e.target.value)}
                    />
                  </label>
                  <label className="tauze-label">
                    Validade
                    <input
                      className="tauze-input"
                      type="date"
                      value={l.data_validade}
                      onChange={(e) => editar(n, 'data_validade', e.target.value)}
                    />
                  </label>
                </>
              )}
            </fieldset>
          ))}
          {pedidoId && (
            <>
              <label className="tauze-label">
                Data do recebimento
                <input
                  className="tauze-input"
                  type="date"
                  value={data}
                  max={hojeBrasilia()}
                  onChange={(e) => setData(e.target.value)}
                />
              </label>
              <label className="tauze-label">
                Observação
                <input
                  className="tauze-input"
                  value={obs}
                  onChange={(e) => setObs(e.target.value)}
                />
              </label>
              <button type="submit" className="primary-btn" disabled={salvar.isPending}>
                Registrar recebimento
              </button>
            </>
          )}
        </form>
      )}

      <ul style={{ display: 'flex', flexDirection: 'column', gap: 10, padding: 0 }}>
        {(recebimentos.data || []).map((r) => (
          <li key={r.id} style={{ listStyle: 'none', padding: 12, border: '1px solid #e2e8f0' }}>
            <strong>
              {new Date(`${r.data_recebimento}T12:00:00`).toLocaleDateString('pt-BR')}
              {r.pedidos_compra?.numero_pedido
                ? ` · Pedido #${r.pedidos_compra.numero_pedido}`
                : ''}{' '}
              · {STATUS[r.status] || r.status}
            </strong>
            {r.observacao && <div>{r.observacao}</div>}
            {(r.divergencias || []).map((d: any) => (
              <div key={d.produto_id}>
                {d.nome}: nota {Number(d.nota).toLocaleString('pt-BR')}, recebido{' '}
                {Number(d.recebido).toLocaleString('pt-BR')}
                {Number(d.avaria) > 0
                  ? `, avariado ${Number(d.avaria).toLocaleString('pt-BR')}`
                  : ''}
              </div>
            ))}
            {r.status === 'PENDENTE' &&
              podeConferir &&
              resolver(r.id, 'cancelar', 'Cancelar recebimento')}
            {r.status === 'DIVERGENTE' && (
              <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginTop: 8 }}>
                <input
                  className="tauze-input"
                  aria-label="Motivo da resolução"
                  placeholder="Motivo (mínimo 10 caracteres)"
                  value={motivo[r.id] || ''}
                  onChange={(e) => setMotivo({ ...motivo, [r.id]: e.target.value })}
                />
                {can('compras', 'approve') && resolver(r.id, 'credito', 'Abater do fornecedor')}
                {can('logistica', 'write') && resolver(r.id, 'entregue', 'A falta chegou depois')}
                {can('compras', 'approve') && resolver(r.id, 'aceitar', 'Encerrar sem ajuste')}
              </div>
            )}
          </li>
        ))}
      </ul>
    </div>
  );
};
