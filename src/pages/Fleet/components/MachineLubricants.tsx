import { concordar } from '../../../lib/concordar';
import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { getTodayStr } from '../../../utils/date';
import { lerNumeroBR } from '../../../lib/marketIndicators';

const COMPARTIMENTOS: Record<string, string> = {
  MOTOR: 'Motor',
  TRANSMISSAO: 'Transmissão',
  HIDRAULICO: 'Hidráulico',
  DIFERENCIAL: 'Diferencial',
  ARREFECIMENTO: 'Arrefecimento',
  OUTRO: 'Outro',
};

interface Consumo {
  compartimento: string;
  litros_repostos: number | null;
  reposicoes: number;
  litros_por_100: number | null;
  ultimo_registro: string;
}

const dataBR = (iso: string) => iso.split('-').reverse().join('/');

/** Reposição de lubrificante por compartimento entre as trocas (FRO-25 item 4). Não baixa estoque. */
export const MachineLubricants: React.FC<{ maquinaId: string }> = ({ maquinaId }) => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const qc = useQueryClient();
  const podeEscrever = can('frota', 'write');
  const [aberto, setAberto] = useState(false);
  const [comp, setComp] = useState('MOTOR');
  const [tipo, setTipo] = useState('REPOSICAO');
  const [data, setData] = useState(getTodayStr());
  const [litros, setLitros] = useState('');
  const [medidor, setMedidor] = useState('');

  const { data: consumo } = useQuery({
    queryKey: ['frota_lubrificante_consumo', maquinaId],
    queryFn: async () => {
      const { data: r, error } = await supabase
        .from('vw_frota_lubrificante_consumo' as never)
        .select('compartimento, litros_repostos, reposicoes, litros_por_100, ultimo_registro')
        .eq('maquina_id', maquinaId);
      if (error) {
        throw error;
      }
      return (r ?? []) as unknown as Consumo[];
    },
  });

  const salvar = useMutation({
    mutationFn: async () => {
      const l = lerNumeroBR(litros);
      if (!(l > 0)) {
        throw new Error('Informe os litros.');
      }
      const m = medidor.trim() === '' ? null : lerNumeroBR(medidor);
      const { error } = await supabase.from('frota_lubrificantes' as never).insert({
        tenant_id: activeTenantId,
        maquina_id: maquinaId,
        compartimento: comp,
        tipo_registro: tipo,
        data,
        litros: l,
        medidor: m,
      } as never);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success('Lubrificante registrado.');
      setAberto(false);
      setLitros('');
      setMedidor('');
      qc.invalidateQueries({ queryKey: ['frota_lubrificante_consumo', maquinaId] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  return (
    <div className="glass-card" style={{ padding: 16 }} data-testid="lubrificantes-maquina">
      <h4 className="tauze-label" style={{ marginTop: 0 }}>
        Lubrificantes por compartimento
      </h4>
      {consumo && consumo.length > 0 ? (
        <table style={{ width: '100%', fontSize: 13 }}>
          <tbody>
            {consumo.map((c) => (
              <tr key={c.compartimento}>
                <td>{COMPARTIMENTOS[c.compartimento] ?? c.compartimento}</td>
                <td style={{ textAlign: 'right' }}>
                  {concordar(
                    `${Number(c.litros_repostos ?? 0).toLocaleString('pt-BR')} L em ${c.reposicoes} reposição(ões) desde a última troca`
                  )}
                </td>
                <td style={{ textAlign: 'right' }}>
                  {c.litros_por_100 !== null
                    ? `${Number(c.litros_por_100).toLocaleString('pt-BR')} L/100`
                    : 'sem leitura'}
                </td>
                <td style={{ textAlign: 'right' }}>{dataBR(c.ultimo_registro)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      ) : (
        <p style={{ margin: 0, fontSize: 13 }}>Nenhuma reposição registrada para esta máquina.</p>
      )}
      <p style={{ fontSize: 11, margin: '6px 0 0', color: 'hsl(var(--text-muted))' }}>
        Acompanhamento de desgaste: não baixa estoque. Reposição acima do normal num compartimento
        pode indicar vazamento ou desgaste.
      </p>
      {podeEscrever && !aberto && (
        <button
          type="button"
          className="glass-btn secondary"
          style={{ marginTop: 8 }}
          onClick={() => setAberto(true)}
        >
          Registrar reposição ou troca
        </button>
      )}
      {podeEscrever && aberto && (
        <div style={{ display: 'grid', gap: 8, marginTop: 8 }}>
          <select
            className="tauze-input"
            value={comp}
            onChange={(e) => setComp(e.target.value)}
            aria-label="Compartimento"
          >
            {Object.entries(COMPARTIMENTOS).map(([k, v]) => (
              <option key={k} value={k}>
                {v}
              </option>
            ))}
          </select>
          <select
            className="tauze-input"
            value={tipo}
            onChange={(e) => setTipo(e.target.value)}
            aria-label="Tipo de registro"
          >
            <option value="REPOSICAO">Reposição (completou o nível)</option>
            <option value="TROCA">Troca completa (zera a contagem)</option>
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
            inputMode="decimal"
            placeholder="Litros"
            value={litros}
            onChange={(e) => setLitros(e.target.value)}
            aria-label="Litros"
          />
          <input
            className="tauze-input"
            inputMode="decimal"
            placeholder="Leitura do horímetro/odômetro (opcional)"
            value={medidor}
            onChange={(e) => setMedidor(e.target.value)}
            aria-label="Leitura do medidor"
          />
          <div style={{ display: 'flex', gap: 8 }}>
            <button
              type="button"
              className="primary-btn"
              disabled={salvar.isPending}
              onClick={() => salvar.mutate()}
            >
              Salvar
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
