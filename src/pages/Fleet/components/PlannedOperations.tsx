import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { getTodayStr } from '../../../utils/date';
import { lerNumeroBR } from '../../../lib/marketIndicators';

interface Maquina {
  id: string;
  nome: string;
}
interface Operacao {
  id: string;
  maquina_id: string;
  atividade: string;
  data_inicio: string;
  data_fim: string;
  horas_previstas: number;
  diesel_previsto_l: number | null;
  horas_realizadas: number;
  diesel_realizado_l: number;
}

const dataBR = (iso: string) => iso.split('-').reverse().join('/');
const num = (v: number) => Number(v).toLocaleString('pt-BR', { maximumFractionDigits: 1 });

/** Realizado ÷ previsto em %, ou null quando não há previsto. */
export const percentualDoPlano = (realizado: number, previsto: number | null): number | null =>
  previsto != null && previsto > 0 ? Math.round((realizado / previsto) * 100) : null;

/** Passou de 110% do previsto (hora ou diesel): vale olhar o porquê. */
export const acimaDoPlano = (pct: number | null): boolean => pct != null && pct > 110;

/**
 * Operação agrícola planejada × realizada (FRO-25 item 5): horas e diesel previstos para uma máquina numa
 * janela de datas, comparados com o apontamento de uso e os abastecimentos dela. Só acompanhamento.
 */
export const PlannedOperations: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const qc = useQueryClient();
  const podeEscrever = can('frota', 'write');
  const [aberto, setAberto] = useState(false);
  const [maquina, setMaquina] = useState('');
  const [atividade, setAtividade] = useState('');
  const [inicio, setInicio] = useState(getTodayStr());
  const [fim, setFim] = useState(getTodayStr());
  const [horas, setHoras] = useState('');
  const [diesel, setDiesel] = useState('');

  const { data: maquinas = [] } = useQuery({
    queryKey: ['frota_op_plan_maquinas', activeTenantId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('maquinas')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .neq('status', 'inactive')
        .order('nome');
      if (error) {
        throw error;
      }
      return (data ?? []) as Maquina[];
    },
    enabled: !!activeTenantId,
  });
  const { data: operacoes = [] } = useQuery({
    queryKey: ['frota_op_plan', activeTenantId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('vw_frota_planejado_realizado' as never)
        .select(
          'id, maquina_id, atividade, data_inicio, data_fim, horas_previstas, diesel_previsto_l, horas_realizadas, diesel_realizado_l'
        )
        .order('data_inicio', { ascending: false })
        .limit(30);
      if (error) {
        throw error;
      }
      return (data ?? []) as unknown as Operacao[];
    },
    enabled: !!activeTenantId,
  });
  const nomeDe = (id: string) => maquinas.find((m) => m.id === id)?.nome ?? 'Máquina';

  const salvar = useMutation({
    mutationFn: async () => {
      const h = lerNumeroBR(horas);
      if (!maquina) {
        throw new Error('Escolha a máquina.');
      }
      if (!atividade.trim()) {
        throw new Error('Informe a operação (ex.: gradagem).');
      }
      if (!(h > 0)) {
        throw new Error('Informe as horas previstas.');
      }
      if (fim < inicio) {
        throw new Error('O fim não pode ser antes do início.');
      }
      const { error } = await supabase.from('frota_operacoes_planejadas' as never).insert({
        tenant_id: activeTenantId,
        maquina_id: maquina,
        atividade: atividade.trim(),
        data_inicio: inicio,
        data_fim: fim,
        horas_previstas: h,
        diesel_previsto_l: diesel.trim() ? lerNumeroBR(diesel) : null,
      } as never);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success('Operação planejada.');
      setAberto(false);
      setAtividade('');
      setHoras('');
      setDiesel('');
      qc.invalidateQueries({ queryKey: ['frota_op_plan', activeTenantId] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const excluir = async (o: Operacao) => {
    const ok = await confirm({
      title: 'Excluir operação planejada',
      description: 'O plano sai da lista. Apontamentos e abastecimentos não são afetados.',
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    const { error } = await supabase
      .from('frota_operacoes_planejadas' as never)
      .delete()
      .eq('id', o.id);
    if (error) {
      toast.error(error.message);
      return;
    }
    qc.invalidateQueries({ queryKey: ['frota_op_plan', activeTenantId] });
  };

  return (
    <div
      className="glass-card"
      style={{ padding: 16, marginTop: 16 }}
      data-testid="operacao-planejada"
    >
      <h4 className="tauze-label" style={{ marginTop: 0 }}>
        Operações planejadas × realizadas
      </h4>
      <p style={{ fontSize: 12, margin: '0 0 8px', color: 'hsl(var(--text-muted))' }}>
        O realizado soma o apontamento de uso e os abastecimentos da máquina entre as datas do
        plano.
      </p>
      {operacoes.length > 0 ? (
        <table style={{ width: '100%', fontSize: 13 }}>
          <tbody>
            {operacoes.map((o) => {
              const ph = percentualDoPlano(o.horas_realizadas, o.horas_previstas);
              const pd = percentualDoPlano(o.diesel_realizado_l, o.diesel_previsto_l);
              return (
                <tr key={o.id}>
                  <td>
                    {o.atividade} · {nomeDe(o.maquina_id)}
                    <br />
                    <small>
                      {dataBR(o.data_inicio)} a {dataBR(o.data_fim)}
                    </small>
                  </td>
                  <td
                    style={{ textAlign: 'right', color: acimaDoPlano(ph) ? '#dc2626' : undefined }}
                  >
                    {num(o.horas_realizadas)} de {num(o.horas_previstas)} h
                    {ph != null ? ` (${ph}%)` : ''}
                  </td>
                  <td
                    style={{ textAlign: 'right', color: acimaDoPlano(pd) ? '#dc2626' : undefined }}
                  >
                    {o.diesel_previsto_l != null
                      ? `${num(o.diesel_realizado_l)} de ${num(o.diesel_previsto_l)} L${pd != null ? ` (${pd}%)` : ''}`
                      : `${num(o.diesel_realizado_l)} L`}
                  </td>
                  <td style={{ textAlign: 'right' }}>
                    {podeEscrever && (
                      <button
                        type="button"
                        className="glass-btn secondary"
                        aria-label="Excluir operação planejada"
                        onClick={() => excluir(o)}
                      >
                        Excluir
                      </button>
                    )}
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      ) : (
        <p style={{ margin: 0, fontSize: 13 }}>Nenhuma operação planejada.</p>
      )}
      {podeEscrever && !aberto && (
        <button
          type="button"
          className="glass-btn secondary"
          style={{ marginTop: 8 }}
          onClick={() => setAberto(true)}
        >
          Planejar operação
        </button>
      )}
      {podeEscrever && aberto && (
        <div style={{ display: 'grid', gap: 8, marginTop: 8 }}>
          <select
            className="tauze-input"
            value={maquina}
            onChange={(e) => setMaquina(e.target.value)}
            aria-label="Máquina"
          >
            <option value="">Escolha a máquina…</option>
            {maquinas.map((m) => (
              <option key={m.id} value={m.id}>
                {m.nome}
              </option>
            ))}
          </select>
          <input
            className="tauze-input"
            placeholder="Operação (ex.: gradagem)"
            value={atividade}
            onChange={(e) => setAtividade(e.target.value)}
            aria-label="Operação"
          />
          <input
            className="tauze-input"
            type="date"
            value={inicio}
            onChange={(e) => setInicio(e.target.value)}
            aria-label="Início"
          />
          <input
            className="tauze-input"
            type="date"
            value={fim}
            onChange={(e) => setFim(e.target.value)}
            aria-label="Fim"
          />
          <input
            className="tauze-input"
            inputMode="decimal"
            placeholder="Horas previstas"
            value={horas}
            onChange={(e) => setHoras(e.target.value)}
            aria-label="Horas previstas"
          />
          <input
            className="tauze-input"
            inputMode="decimal"
            placeholder="Diesel previsto (L, opcional)"
            value={diesel}
            onChange={(e) => setDiesel(e.target.value)}
            aria-label="Diesel previsto"
          />
          <div style={{ display: 'flex', gap: 8 }}>
            <button
              type="button"
              className="primary-btn"
              disabled={salvar.isPending}
              onClick={() => salvar.mutate()}
            >
              Salvar plano
            </button>
            <button type="button" className="glass-btn secondary" onClick={() => setAberto(false)}>
              Cancelar
            </button>
          </div>
        </div>
      )}
    </div>
  );
};
