import React, { useEffect, useMemo, useState } from 'react';
import { createPortal } from 'react-dom';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { RotateCcw, Trash2, X } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { useLatestMarketQuote } from '../../../hooks/useMarketData';
import { useMarketIndicadores } from '../../../hooks/useMarketIndicadores';
import {
  deColeta,
  dataBR,
  formatarCotacao,
  indicadorPorId,
  lerNumeroBR,
  margemDeEquilibrio,
} from '../../../lib/marketIndicators';
import { ativarPush, desativarPush, estadoPush } from '../../../lib/pushNotifications';
import './PriceAlertModal.css';
import { hojeMaisDiasBrasilia } from '../../../utils/date';

interface PriceAlertModalProps {
  isOpen: boolean;
  onClose: () => void;
  defaultIndicator?: string;
  onSuccess?: () => void;
}

interface AlertaRow {
  id: string;
  indicator: string;
  lote_id?: string | null;
  target_price: number;
  direction: 'UP' | 'DOWN';
  tipo?: 'PRECO' | 'RELACAO_TROCA' | 'BASE' | 'MARGEM_LOTE';
  is_active: boolean;
  triggered_at: string | null;
  triggered_value: number | null;
  created_at: string | null;
}

/** Monta o conteúdo só com o modal aberto: cada abertura começa com formulário limpo. */
export const PriceAlertModal: React.FC<PriceAlertModalProps> = ({ isOpen, ...rest }) =>
  isOpen ? <PriceAlertModalConteudo {...rest} /> : null;

const PriceAlertModalConteudo: React.FC<Omit<PriceAlertModalProps, 'isOpen'>> = ({
  onClose,
  defaultIndicator = 'boi_gordo_cepea',
  onSuccess,
}) => {
  const indicadores = deColeta(useMarketIndicadores());
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const qc = useQueryClient();
  const podeCriar = can('mercado', 'write');
  const podeExcluir = can('mercado', 'delete');

  // o indicador aberto na tela pode ser digitado/interno (sem alerta): nesse caso começa pelo boi gordo
  const [indicator, setIndicator] = useState(
    indicadores.some((i) => i.id === defaultIndicator) ? defaultIndicator : 'boi_gordo_cepea'
  );
  const [valorTxt, setValorTxt] = useState('');
  const [tipo, setTipo] = useState<'PRECO' | 'RELACAO_TROCA' | 'BASE' | 'MARGEM_LOTE'>('PRECO');
  const troca = tipo === 'RELACAO_TROCA';
  const base = tipo === 'BASE';
  const margem = tipo === 'MARGEM_LOTE';
  const [loteId, setLoteId] = useState('');

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        onClose();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onClose]);

  const { data: ultima } = useLatestMarketQuote(indicator);
  const { data: ultimaBoi } = useLatestMarketQuote('boi_gordo_cepea');
  const { data: cotacaoPraca } = useQuery({
    queryKey: ['market_praca_5d', activeTenantId],
    enabled: !!activeTenantId && base,
    queryFn: async () => {
      const desde = hojeMaisDiasBrasilia(-5);
      const { data } = await supabase
        .from('mercado_cotacoes_cliente')
        .select('value, date')
        .eq('tenant_id', activeTenantId!)
        .eq('indicator', 'boi_gordo_cepea')
        .gte('date', desde)
        .order('date', { ascending: false })
        .limit(1);
      return data?.[0] ?? null;
    },
  });
  const { data: lotes = [] } = useQuery({
    queryKey: ['market_alert_lotes', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data } = await supabase.rpc('mercado_lotes_equilibrio', {
        p_tenant_id: activeTenantId,
      });
      return (data ?? []) as { lote_id: string; nome: string }[];
    },
  });
  const { data: equilibrio } = useQuery({
    queryKey: ['market_alert_margem', activeTenantId, loteId],
    enabled: !!activeTenantId && margem && !!loteId,
    queryFn: async () => {
      const { data } = await supabase.rpc('mercado_ponto_equilibrio', {
        p_tenant_id: activeTenantId,
        p_lote_id: loteId,
      });
      return margemDeEquilibrio(data as Record<string, unknown> | null);
    },
  });
  const nomeDoLote = (id?: string | null) =>
    lotes.find((l) => l.lote_id === id)?.nome ?? '(lote removido)';
  const ultimoValor = margem
    ? (equilibrio ?? null)
    : base
      ? cotacaoPraca && ultimaBoi
        ? Number(cotacaoPraca.value) - Number(ultimaBoi.value)
        : null
      : troca
        ? ultima && ultimaBoi && Number(ultimaBoi.value) > 0
          ? Number(ultima.value) / Number(ultimaBoi.value)
          : null
        : ultima
          ? Number(ultima.value)
          : null;
  const meta = indicadorPorId(indicator);

  const { data: alertas = [] } = useQuery({
    queryKey: ['market_alerts', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async (): Promise<AlertaRow[]> => {
      const { data, error } = await supabase
        .from('market_alerts')
        .select(
          'id, indicator, target_price, direction, tipo, lote_id, is_active, triggered_at, triggered_value, created_at'
        )
        .eq('tenant_id', activeTenantId!)
        .order('created_at', { ascending: false })
        .limit(60);
      if (error) {
        throw error;
      }
      return (data ?? []) as AlertaRow[];
    },
  });

  const { data: estadoPushAtual, refetch: recarregarPush } = useQuery({
    queryKey: ['push_estado'],
    queryFn: estadoPush,
    staleTime: 0,
  });
  const alternarPush = useMutation({
    mutationFn: async () => {
      if (estadoPushAtual === 'ativo') {
        await desativarPush();
      } else {
        await ativarPush(activeTenantId!);
      }
    },
    onSuccess: async () => {
      await recarregarPush();
      toast.success(
        estadoPushAtual === 'ativo'
          ? 'Avisos no navegador desativados.'
          : 'Avisos no navegador ativados.'
      );
    },
    onError: (err: any) =>
      toast.error(err?.message || 'Não foi possível alterar os avisos no navegador.'),
  });

  const ativos = alertas.filter((a) => a.is_active);
  const disparados = alertas.filter((a) => !a.is_active && a.triggered_at).slice(0, 5);

  const alvo = lerNumeroBR(valorTxt);
  const diagnostico = useMemo(() => {
    if (!valorTxt.trim()) {
      return { ok: false, msg: '', erro: false };
    }
    if (!Number.isFinite(alvo) || (!base && !margem && alvo <= 0)) {
      return { ok: false, msg: 'Informe um valor maior que zero.', erro: true };
    }
    if (ultimoValor === null) {
      return {
        ok: false,
        msg: margem
          ? loteId
            ? 'O lote não tem custo e peso suficientes para calcular a margem.'
            : 'Escolha o lote.'
          : base
            ? 'Lance antes a sua cotação da praça em Minhas cotações (últimos 5 dias).'
            : 'Sem cotação para comparar.',
        erro: true,
      };
    }
    if (alvo === ultimoValor) {
      return { ok: false, msg: 'Esse valor é igual à cotação de hoje.', erro: true };
    }
    const sobe = alvo > ultimoValor;
    return {
      ok: true,
      erro: false,
      msg: margem
        ? `Aviso quando a margem do lote ${sobe ? 'subir' : 'cair'} até R$ ${alvo.toFixed(2).replace('.', ',')} por @.`
        : base
          ? `Aviso quando a base da praça ${sobe ? 'subir' : 'cair'} até R$ ${alvo.toFixed(2).replace('.', ',')} por @.`
          : troca
            ? `Aviso quando a relação ${sobe ? 'subir' : 'cair'} até ${alvo.toFixed(2).replace('.', ',')} @ por bezerro.`
            : `Aviso quando a cotação ${sobe ? 'subir' : 'cair'} até ${formatarCotacao(alvo)}.`,
    };
  }, [valorTxt, alvo, ultimoValor, troca, base, margem, loteId]);

  const criar = useMutation({
    mutationFn: async () => {
      const direction = alvo > (ultimoValor as number) ? 'UP' : 'DOWN';
      const { error } = await supabase.from('market_alerts').insert({
        tenant_id: activeTenantId,
        indicator,
        target_price: Math.round(alvo * 100) / 100,
        direction,
        tipo,
        lote_id: margem ? loteId : null,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      setValorTxt('');
      qc.invalidateQueries({ queryKey: ['market_alerts'] });
      toast.success('Alerta criado. Você será avisado quando a cotação chegar lá.');
      onSuccess?.();
    },
    onError: (err: any) => {
      if (err?.code === '23505') {
        toast.error('Você já tem um alerta ativo para esse valor.');
      } else if (err?.code === 'P0001' && err?.message) {
        toast.error(err.message);
      } else {
        console.error('Falha ao criar alerta:', err);
        toast.error('Não foi possível criar o alerta.');
      }
    },
  });

  const { confirm } = useConfirm();
  const excluirComConfirmacao = async (a: AlertaRow) => {
    const ok = await confirm({
      title: 'Excluir alerta',
      description:
        'O alerta de preço sai da lista e deixa de avisar. Esta ação não pode ser desfeita.',
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      excluir.mutate(a.id);
    }
  };

  const reativar = useMutation({
    mutationFn: async (id: string) => {
      const { data, error } = await supabase
        .from('market_alerts')
        .update({ is_active: true, triggered_at: null, triggered_value: null })
        .eq('id', id)
        .select('id');
      if (error) {
        throw error;
      }
      if (!data || data.length === 0) {
        throw new Error('Sem permissão para reativar este alerta.');
      }
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['market_alerts'] });
      toast.success('Alerta reativado: volta a avisar quando o preço cruzar a meta.');
    },
    onError: (err: any) => toast.error(err?.message || 'Não foi possível reativar o alerta.'),
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const { data, error } = await supabase
        .from('market_alerts')
        .delete()
        .eq('id', id)
        .select('id');
      if (error) {
        throw error;
      }
      if (!data || data.length === 0) {
        throw new Error('Sem permissão para excluir este alerta.');
      }
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['market_alerts'] });
      qc.invalidateQueries({ queryKey: ['notifications'] });
    },
    onError: (err: any) => toast.error(err?.message || 'Não foi possível excluir o alerta.'),
  });

  const descricaoAlerta = (a: AlertaRow) => {
    const nome = indicadorPorId(a.indicator)?.nome ?? a.indicator;
    if (a.tipo === 'MARGEM_LOTE') {
      return `Margem do lote ${nomeDoLote(a.lote_id)} ${a.direction === 'UP' ? 'sobe até' : 'cai até'} R$ ${String(a.target_price).replace('.', ',')} por @`;
    }
    if (a.tipo === 'BASE') {
      return `Base da praça ${a.direction === 'UP' ? 'sobe até' : 'cai até'} R$ ${String(a.target_price).replace('.', ',')} por @`;
    }
    if (a.tipo === 'RELACAO_TROCA') {
      return `Relação de troca ${nome} ${a.direction === 'UP' ? 'sobe até' : 'cai até'} ${String(a.target_price).replace('.', ',')} @ por bezerro`;
    }
    return `${nome} ${a.direction === 'UP' ? 'sobe até' : 'cai até'} ${formatarCotacao(a.target_price)}`;
  };

  return createPortal(
    <div
      className="modal-overlay"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) {
          onClose();
        }
      }}
    >
      <div className="pam-panel" role="dialog" aria-modal="true" aria-label="Alertas de preço">
        <div className="pam-head">
          <h3>Alertas de preço</h3>
          <button type="button" className="pam-close" onClick={onClose} aria-label="Fechar">
            <X size={18} />
          </button>
        </div>

        <div className="pam-body">
          {podeCriar && (
            <form
              className="pam-form"
              onSubmit={(e) => {
                e.preventDefault();
                if (diagnostico.ok && !criar.isPending) {
                  criar.mutate();
                }
              }}
            >
              <div className="pam-field">
                <label htmlFor="pam-tipo">Tipo de alerta</label>
                <select
                  id="pam-tipo"
                  value={tipo}
                  onChange={(e) => {
                    const novo = e.target.value as
                      | 'PRECO'
                      | 'RELACAO_TROCA'
                      | 'BASE'
                      | 'MARGEM_LOTE';
                    setTipo(novo);
                    setValorTxt('');
                    if (novo === 'RELACAO_TROCA' && !indicator.startsWith('bezerro')) {
                      setIndicator('bezerro_ms_cepea');
                    }
                    if (novo === 'BASE' || novo === 'MARGEM_LOTE') {
                      setIndicator('boi_gordo_cepea');
                    }
                  }}
                >
                  <option value="PRECO">Preço do indicador</option>
                  <option value="RELACAO_TROCA">Relação de troca (@ por bezerro)</option>
                  <option value="BASE">Base da praça (R$/@ sobre SP)</option>
                  <option value="MARGEM_LOTE">Margem do lote (R$/@)</option>
                </select>
              </div>

              {margem && (
                <div className="pam-field">
                  <label htmlFor="pam-lote">Lote</label>
                  <select id="pam-lote" value={loteId} onChange={(e) => setLoteId(e.target.value)}>
                    <option value="">Escolha o lote…</option>
                    {lotes.map((l) => (
                      <option key={l.lote_id} value={l.lote_id}>
                        {l.nome}
                      </option>
                    ))}
                  </select>
                </div>
              )}
              <div className="pam-field">
                <label htmlFor="pam-indicador">Indicador</label>
                <select
                  id="pam-indicador"
                  value={indicator}
                  onChange={(e) => setIndicator(e.target.value)}
                >
                  {indicadores
                    .filter(
                      (i) =>
                        (!troca && !base && !margem) ||
                        (troca ? i.id.startsWith('bezerro') : i.id === 'boi_gordo_cepea')
                    )
                    .map((i) => (
                      <option key={i.id} value={i.id}>
                        {i.rotulo}
                      </option>
                    ))}
                </select>
              </div>

              <div className="pam-field">
                <label htmlFor="pam-valor">
                  Valor alvo (
                  {margem
                    ? 'R$/@ de margem'
                    : base
                      ? 'R$/@ de base'
                      : troca
                        ? '@ por bezerro'
                        : (meta?.unidade ?? 'R$')}
                  )
                </label>
                <input
                  id="pam-valor"
                  inputMode="decimal"
                  autoComplete="off"
                  placeholder={ultimoValor ? ultimoValor.toFixed(2).replace('.', ',') : ''}
                  value={valorTxt}
                  onChange={(e) => setValorTxt(e.target.value)}
                />
              </div>

              <p className={`pam-hint ${diagnostico.erro ? 'erro' : ''}`}>
                {diagnostico.msg ||
                  (ultimoValor !== null && ultima ? (
                    <>
                      {margem
                        ? 'Margem de hoje'
                        : base
                          ? 'Base de hoje'
                          : troca
                            ? 'Relação de hoje'
                            : 'Última cotação'}{' '}
                      <strong>
                        {troca
                          ? `${ultimoValor.toFixed(2).replace('.', ',')} @`
                          : formatarCotacao(ultimoValor)}
                      </strong>{' '}
                      · {dataBR(ultima.date)}
                    </>
                  ) : (
                    ''
                  ))}
              </p>

              <button
                type="submit"
                className="pam-submit"
                disabled={!diagnostico.ok || criar.isPending}
              >
                {criar.isPending ? 'Criando...' : 'Criar alerta'}
              </button>
            </form>
          )}

          {estadoPushAtual && estadoPushAtual !== 'indisponivel' && (
            <div className="pam-push">
              <span>
                {estadoPushAtual === 'bloqueado'
                  ? 'Avisos no navegador bloqueados. Libere nas configurações do site.'
                  : 'Receber aviso no navegador quando um alerta for atingido.'}
              </span>
              {estadoPushAtual !== 'bloqueado' && (
                <button
                  type="button"
                  className="pam-push-btn"
                  disabled={alternarPush.isPending}
                  onClick={() => alternarPush.mutate()}
                >
                  {estadoPushAtual === 'ativo' ? 'Desativar' : 'Ativar'}
                </button>
              )}
            </div>
          )}

          <div className="pam-list">
            <h4>Ativos ({ativos.length})</h4>
            {ativos.length === 0 && <p className="pam-empty">Nenhum alerta ativo.</p>}
            {ativos.map((a) => (
              <div className="pam-item" key={a.id}>
                <span className={`pam-dot ${a.direction === 'UP' ? 'up' : 'down'}`} />
                <div className="pam-item-text">{descricaoAlerta(a)}</div>
                {podeExcluir && (
                  <button
                    type="button"
                    className="pam-trash"
                    aria-label="Excluir alerta"
                    disabled={excluir.isPending}
                    onClick={() => excluirComConfirmacao(a)}
                  >
                    <Trash2 size={15} />
                  </button>
                )}
              </div>
            ))}
          </div>

          {disparados.length > 0 && (
            <div className="pam-list">
              <h4>Atingidos recentemente</h4>
              {disparados.map((a) => (
                <div className="pam-item" key={a.id}>
                  <span className="pam-dot" />
                  <div className="pam-item-text">
                    {descricaoAlerta(a)}
                    <small>
                      Atingido em {dataBR(a.triggered_at)} ·{' '}
                      {a.tipo === 'RELACAO_TROCA'
                        ? `${String(a.triggered_value).replace('.', ',')} @ por bezerro`
                        : formatarCotacao(a.triggered_value)}
                    </small>
                  </div>
                  {podeCriar && (
                    <button
                      type="button"
                      className="pam-trash"
                      aria-label="Reativar alerta"
                      title="Reativar"
                      disabled={reativar.isPending}
                      onClick={() => reativar.mutate(a.id)}
                    >
                      <RotateCcw size={15} />
                    </button>
                  )}
                  {podeExcluir && (
                    <button
                      type="button"
                      className="pam-trash"
                      aria-label="Remover da lista"
                      disabled={excluir.isPending}
                      onClick={() => excluirComConfirmacao(a)}
                    >
                      <Trash2 size={15} />
                    </button>
                  )}
                </div>
              ))}
            </div>
          )}
        </div>
      </div>
    </div>,
    document.body
  );
};
