import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { getTodayStr } from '../../../utils/date';
import { lerNumeroBR } from '../../../lib/marketIndicators';

interface Tanque {
  id: string;
  nome: string;
}
interface Recebimento {
  id: string;
  deposito_id: string;
  data: string;
  nota_numero: string | null;
  litros_nota: number;
  litros_medidos: number;
  diferenca_litros: number;
}
interface Comboio {
  deposito_id: string;
  maquina_id: string | null;
}

const dataBR = (iso: string) => iso.split('-').reverse().join('/');
const num = (v: number) => Number(v).toLocaleString('pt-BR', { maximumFractionDigits: 1 });

/** Diferença acima de 0,5% da nota merece atenção (densidade, temperatura, régua ou entrega a menor). */
export const diferencaRelevante = (litrosNota: number, diferenca: number): boolean =>
  litrosNota > 0 && Math.abs(diferenca) / litrosNota > 0.005;

/**
 * Recebimento de diesel no tanque (litros da nota × medidos pela régua) e marcação de tanque como comboio.
 * É conferência: a entrada do estoque continua sendo a nota de compra (FRO-25 itens 2 e 3).
 */
export const DieselReceiptPanel: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const qc = useQueryClient();
  const podeEscrever = can('frota_bomba', 'write');
  const [aberto, setAberto] = useState(false);
  const [tanque, setTanque] = useState('');
  const [data, setData] = useState(getTodayStr());
  const [nota, setNota] = useState('');
  const [litrosNota, setLitrosNota] = useState('');
  const [antes, setAntes] = useState('');
  const [depois, setDepois] = useState('');

  const { data: tanques = [] } = useQuery({
    queryKey: ['frota_receb_tanques', activeTenantId],
    queryFn: async () => {
      const { data: r, error } = await supabase
        .from('depositos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('tipo', 'Tanque')
        .is('deleted_at', null)
        .order('nome');
      if (error) {
        throw error;
      }
      return (r ?? []) as Tanque[];
    },
    enabled: !!activeTenantId,
  });
  const { data: recebimentos = [] } = useQuery({
    queryKey: ['frota_recebimentos_diesel', activeTenantId],
    queryFn: async () => {
      const { data: r, error } = await supabase
        .from('frota_recebimentos_diesel' as never)
        .select('id, deposito_id, data, nota_numero, litros_nota, litros_medidos, diferenca_litros')
        .order('data', { ascending: false })
        .limit(20);
      if (error) {
        throw error;
      }
      return (r ?? []) as unknown as Recebimento[];
    },
    enabled: !!activeTenantId,
  });
  const { data: comboios = [] } = useQuery({
    queryKey: ['frota_comboios', activeTenantId],
    queryFn: async () => {
      const { data: r, error } = await supabase
        .from('frota_comboios' as never)
        .select('deposito_id, maquina_id');
      if (error) {
        throw error;
      }
      return (r ?? []) as unknown as Comboio[];
    },
    enabled: !!activeTenantId,
  });
  const nomeDe = (id: string) => tanques.find((t) => t.id === id)?.nome ?? 'Tanque';
  const ehComboio = (id: string) => comboios.some((c) => c.deposito_id === id);

  const salvar = useMutation({
    mutationFn: async () => {
      const ln = lerNumeroBR(litrosNota);
      const a = lerNumeroBR(antes);
      const d = lerNumeroBR(depois);
      if (!tanque) {
        throw new Error('Escolha o tanque.');
      }
      if (!(ln > 0)) {
        throw new Error('Informe os litros da nota.');
      }
      if (!(d >= a) || depois.trim() === '' || antes.trim() === '') {
        throw new Error('Informe a régua antes e depois; depois não pode ser menor que antes.');
      }
      const { error } = await supabase.from('frota_recebimentos_diesel' as never).insert({
        tenant_id: activeTenantId,
        deposito_id: tanque,
        data,
        nota_numero: nota.trim() || null,
        litros_nota: ln,
        regua_antes: a,
        regua_depois: d,
      } as never);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success('Recebimento registrado.');
      setAberto(false);
      setNota('');
      setLitrosNota('');
      setAntes('');
      setDepois('');
      qc.invalidateQueries({ queryKey: ['frota_recebimentos_diesel', activeTenantId] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const alternarComboio = useMutation({
    mutationFn: async (id: string) => {
      if (ehComboio(id)) {
        const { error } = await supabase
          .from('frota_comboios' as never)
          .delete()
          .eq('deposito_id', id);
        if (error) {
          throw error;
        }
      } else {
        const { error } = await supabase
          .from('frota_comboios' as never)
          .insert({ deposito_id: id, tenant_id: activeTenantId } as never);
        if (error) {
          throw error;
        }
      }
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['frota_comboios', activeTenantId] }),
    onError: (e: Error) => toast.error(e.message),
  });

  return (
    <div
      className="glass-card"
      style={{ padding: 16, marginTop: 16 }}
      data-testid="recebimento-diesel"
    >
      <h4 className="tauze-label" style={{ marginTop: 0 }}>
        Recebimento de diesel e comboios
      </h4>
      <p style={{ fontSize: 12, margin: '0 0 8px', color: 'hsl(var(--text-muted))' }}>
        Confere o que a nota diz com o que a régua do tanque mediu. A entrada no estoque continua
        sendo a nota de compra.
      </p>
      {recebimentos.length > 0 ? (
        <table style={{ width: '100%', fontSize: 13 }}>
          <tbody>
            {recebimentos.map((r) => (
              <tr key={r.id}>
                <td>{dataBR(r.data)}</td>
                <td>{nomeDe(r.deposito_id)}</td>
                <td>{r.nota_numero || 'sem nota'}</td>
                <td style={{ textAlign: 'right' }}>
                  nota {num(r.litros_nota)} L · medido {num(r.litros_medidos)} L
                </td>
                <td
                  style={{
                    textAlign: 'right',
                    fontWeight: 700,
                    color: diferencaRelevante(r.litros_nota, r.diferenca_litros)
                      ? '#dc2626'
                      : '#059669',
                  }}
                >
                  {r.diferenca_litros > 0 ? '+' : ''}
                  {num(r.diferenca_litros)} L
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      ) : (
        <p style={{ margin: 0, fontSize: 13 }}>Nenhum recebimento conferido ainda.</p>
      )}
      {podeEscrever && !aberto && (
        <button
          type="button"
          className="glass-btn secondary"
          style={{ marginTop: 8 }}
          onClick={() => setAberto(true)}
        >
          Conferir recebimento
        </button>
      )}
      {podeEscrever && aberto && (
        <div style={{ display: 'grid', gap: 8, marginTop: 8 }}>
          <select
            className="tauze-input"
            value={tanque}
            onChange={(e) => setTanque(e.target.value)}
            aria-label="Tanque"
          >
            <option value="">Escolha o tanque…</option>
            {tanques.map((t) => (
              <option key={t.id} value={t.id}>
                {t.nome}
              </option>
            ))}
          </select>
          <input
            className="tauze-input"
            type="date"
            value={data}
            onChange={(e) => setData(e.target.value)}
            aria-label="Data"
          />
          <input
            className="tauze-input"
            placeholder="Nº da nota (opcional)"
            value={nota}
            onChange={(e) => setNota(e.target.value)}
            aria-label="Número da nota"
          />
          <input
            className="tauze-input"
            inputMode="decimal"
            placeholder="Litros da nota"
            value={litrosNota}
            onChange={(e) => setLitrosNota(e.target.value)}
            aria-label="Litros da nota"
          />
          <input
            className="tauze-input"
            inputMode="decimal"
            placeholder="Régua antes (L no tanque)"
            value={antes}
            onChange={(e) => setAntes(e.target.value)}
            aria-label="Régua antes"
          />
          <input
            className="tauze-input"
            inputMode="decimal"
            placeholder="Régua depois (L no tanque)"
            value={depois}
            onChange={(e) => setDepois(e.target.value)}
            aria-label="Régua depois"
          />
          <div style={{ display: 'flex', gap: 8 }}>
            <button
              type="button"
              className="primary-btn"
              disabled={salvar.isPending}
              onClick={() => salvar.mutate()}
            >
              Salvar conferência
            </button>
            <button type="button" className="glass-btn secondary" onClick={() => setAberto(false)}>
              Cancelar
            </button>
          </div>
        </div>
      )}
      {tanques.length > 0 && (
        <div style={{ marginTop: 12 }}>
          <strong style={{ fontSize: 13 }}>Comboios (tanque móvel)</strong>
          <ul style={{ listStyle: 'none', padding: 0, margin: '6px 0 0', fontSize: 13 }}>
            {tanques.map((t) => (
              <li key={t.id} style={{ display: 'flex', justifyContent: 'space-between', gap: 8 }}>
                <span>{t.nome}</span>
                {podeEscrever ? (
                  <button
                    type="button"
                    className="glass-btn secondary"
                    onClick={() => alternarComboio.mutate(t.id)}
                  >
                    {ehComboio(t.id) ? 'É comboio · desmarcar' : 'Marcar como comboio'}
                  </button>
                ) : (
                  <span>{ehComboio(t.id) ? 'Comboio' : 'Fixo'}</span>
                )}
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  );
};
