import { concordar } from '../../lib/concordar';
import React, { useMemo, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { useConfirm } from '../../contexts/ConfirmContext';
import { usePermissions } from '../../hooks/usePermissions';
import { Download } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { rotuloEra, type EraAnimal } from '../../utils/animalUtils';

interface LinhaEvolucao {
  sexo: string;
  era: EraAnimal;
  saldo_inicial: number;
  /** REB-10: rebanho que a fazenda já tinha quando começou a usar o sistema */
  implantacao?: number;
  nascimentos: number;
  compras: number;
  transferencias_entrada: number;
  outras_entradas: number;
  /** fez aniversário de faixa dentro do período (13, 25 ou 37 meses) */
  mudanca_entrada?: number;
  mortes: number;
  vendas: number;
  abates: number;
  extravios: number;
  transferencias_saida: number;
  outras_saidas: number;
  mudanca_saida?: number;
  saldo_final: number;
  diferenca: number;
}

interface Evolucao {
  linhas: LinhaEvolucao[];
  totais: Omit<LinhaEvolucao, 'sexo' | 'era'>;
  sem_data_saida: number;
}

const COLUNAS: { chave: keyof Omit<LinhaEvolucao, 'sexo' | 'era'>; rotulo: string }[] = [
  { chave: 'saldo_inicial', rotulo: 'Saldo inicial' },
  { chave: 'implantacao', rotulo: '+ Saldo de implantação' },
  { chave: 'nascimentos', rotulo: '+ Nascimentos' },
  { chave: 'compras', rotulo: '+ Compras' },
  { chave: 'transferencias_entrada', rotulo: '+ Transf. entrada' },
  { chave: 'outras_entradas', rotulo: '+ Outras entradas' },
  { chave: 'mudanca_entrada', rotulo: '+ Mudou de faixa' },
  { chave: 'mortes', rotulo: '− Mortes' },
  { chave: 'vendas', rotulo: '− Vendas' },
  { chave: 'abates', rotulo: '− Abates' },
  { chave: 'extravios', rotulo: '− Extravios' },
  { chave: 'transferencias_saida', rotulo: '− Transf. saída' },
  { chave: 'outras_saidas', rotulo: '− Outras saídas' },
  { chave: 'mudanca_saida', rotulo: '− Mudou de faixa' },
  { chave: 'saldo_final', rotulo: '= Saldo final' },
];

const primeiroDiaDoMes = () => `${getTodayStr().slice(0, 8)}01`;
const rotuloSexo = (s: string) => (s === 'M' ? 'Machos' : s === 'F' ? 'Fêmeas' : 'N/I');

/**
 * Evolução do rebanho (REB-15): saldo inicial + nascimentos + compras − mortes − vendas = saldo final,
 * por sexo e era. É o mesmo cálculo que o fechamento do mês usa (rebanho_fechar_periodo).
 */
export const RebanhoEvolucao: React.FC = () => {
  const { activeFarmId, activeTenantId } = useFarmFilter();
  const [ini, setIni] = useState(primeiroDiaDoMes());
  const [fim, setFim] = useState(getTodayStr());

  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const qc = useQueryClient();

  // REB-10: rebanho importado antes de existir a opção "a fazenda já tinha" aparecia como nascimento
  const marcarImplantacao = async (marcar: boolean) => {
    if (!activeFarmId) {
      toast.error('Escolha a fazenda no alto da tela antes de definir o saldo de implantação.');
      return;
    }
    const ok = await confirm({
      title: marcar ? 'Marcar saldo de implantação' : 'Desfazer saldo de implantação',
      description: marcar
        ? `Os animais desta fazenda cadastrados até ${formatDateBR(fim)}, fora os de compra e de parto registrados no sistema, passam a contar como rebanho que a fazenda já tinha. A data de nascimento e o histórico deles não mudam.`
        : `Os animais cadastrados até ${formatDateBR(fim)} voltam a contar pela origem informada no cadastro.`,
      confirmText: marcar ? 'Marcar' : 'Desfazer',
      cancelText: 'Cancelar',
      variant: 'primary',
    });
    if (!ok) {
      return;
    }
    const { data: n, error: e } = await supabase.rpc('rebanho_marcar_implantacao', {
      p_fazenda_id: activeFarmId,
      p_ate: fim,
      p_marcar: marcar,
    });
    if (e) {
      toast.error(e.message);
      return;
    }
    toast.success(
      Number(n) === 1 ? '1 animal atualizado.' : `${Number(n || 0)} animais atualizados.`
    );
    void qc.invalidateQueries({ queryKey: ['rebanho_evolucao'] });
  };

  const periodoOk = !!ini && !!fim && ini <= fim;
  const { data, isLoading, error } = useQuery({
    queryKey: ['rebanho_evolucao', activeTenantId, activeFarmId, ini, fim],
    enabled: !!activeTenantId && periodoOk,
    queryFn: async () => {
      const { data: r, error: e } = await supabase.rpc('rebanho_evolucao', {
        p_fazenda_id: (activeFarmId || null) as any,
        p_ini: ini,
        p_fim: fim,
      });
      if (e) {
        throw e;
      }
      return r as unknown as Evolucao;
    },
  });

  const linhasExport = useMemo(() => {
    if (!data) {
      return [];
    }
    const linha = (rotulo: string, l: Omit<LinhaEvolucao, 'sexo' | 'era'>) => ({
      Grupo: rotulo,
      ...Object.fromEntries(COLUNAS.map((c) => [c.rotulo, l[c.chave] ?? 0])),
      Diferença: l.diferenca,
    });
    return [
      ...data.linhas.map((l) => linha(`${rotuloSexo(l.sexo)} · ${rotuloEra(l.era)}`, l)),
      linha('TOTAL', data.totais),
    ];
  }, [data]);

  const nome = `evolucao_rebanho_${ini}_${fim}`;

  return (
    <div className="animate-slide-up" style={{ padding: '24px' }}>
      <header className="page-header" style={{ marginBottom: '16px' }}>
        <h1 className="page-title">Evolução do rebanho</h1>
        <p className="page-subtitle">
          Saldo inicial + nascimentos + compras − mortes − vendas = saldo final, por sexo e era.
          Quem passa de 12, 24 ou 36 meses dentro do período muda de faixa: sai de uma linha e entra
          na outra.
        </p>
      </header>

      <div style={{ display: 'flex', gap: '12px', flexWrap: 'wrap', marginBottom: '16px' }}>
        <div className="tauze-field-group">
          <label className="tauze-label">De</label>
          <input
            type="date"
            className="tauze-input"
            value={ini}
            max={fim || undefined}
            onChange={(e) => setIni(e.target.value)}
          />
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label">Até</label>
          <input
            type="date"
            className="tauze-input"
            value={fim}
            min={ini || undefined}
            max={getTodayStr()}
            onChange={(e) => setFim(e.target.value)}
          />
        </div>
        <div style={{ display: 'flex', gap: '8px', alignItems: 'flex-end' }}>
          <button
            className="glass-btn secondary"
            disabled={linhasExport.length === 0}
            onClick={() => exportToCSV(linhasExport, nome)}
          >
            <Download size={16} /> CSV
          </button>
          <button
            className="glass-btn secondary"
            disabled={linhasExport.length === 0}
            onClick={() => void exportToExcel(linhasExport, nome)}
          >
            <Download size={16} /> Excel
          </button>
          <button
            className="glass-btn secondary"
            disabled={linhasExport.length === 0}
            onClick={() => void exportToPDF(linhasExport, nome, 'Evolução do rebanho')}
          >
            <Download size={16} /> PDF
          </button>
        </div>
      </div>

      {!periodoOk && (
        <div role="alert" style={{ color: '#ef4444', fontSize: '13px' }}>
          A data inicial não pode ser maior que a final.
        </div>
      )}
      {error && (
        <div role="alert" style={{ color: '#ef4444', fontSize: '13px' }}>
          {(error as Error).message || 'Não foi possível calcular a evolução.'}
        </div>
      )}
      {isLoading && <div>Calculando…</div>}

      {data && (
        <>
          {data.sem_data_saida > 0 && (
            <div
              role="alert"
              style={{ color: '#b45309', fontSize: '13px', marginBottom: '12px', fontWeight: 600 }}
            >
              {concordar(
                `${data.sem_data_saida} animal(is) fora do rebanho estão sem data de saída: a evolução não fecha enquanto isso não for corrigido.`
              )}
            </div>
          )}
          {can('bovinocultura_animais', 'write') && (
            <details style={{ marginBottom: '12px', fontSize: '13px' }}>
              <summary style={{ cursor: 'pointer' }}>
                O rebanho que a fazenda já tinha aparece como nascimento ou outra entrada?
              </summary>
              <p style={{ margin: '8px 0' }}>
                Marque os animais cadastrados até {formatDateBR(fim)} como saldo de implantação:
                eles entram no rebanho no dia do cadastro, numa coluna própria.
              </p>
              <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
                <button
                  type="button"
                  className="glass-btn secondary"
                  onClick={() => void marcarImplantacao(true)}
                >
                  Marcar como saldo de implantação
                </button>
                <button
                  type="button"
                  className="glass-btn secondary"
                  onClick={() => void marcarImplantacao(false)}
                >
                  Desfazer
                </button>
              </div>
            </details>
          )}
          <div style={{ overflowX: 'auto' }}>
            <table className="data-table" style={{ width: '100%', fontSize: '13px' }}>
              <thead>
                <tr>
                  <th style={{ textAlign: 'left' }}>Grupo</th>
                  {COLUNAS.map((c) => (
                    <th key={c.chave} style={{ textAlign: 'right' }}>
                      {c.rotulo}
                    </th>
                  ))}
                  <th style={{ textAlign: 'right' }}>Diferença</th>
                </tr>
              </thead>
              <tbody>
                {data.linhas.map((l) => (
                  <tr key={`${l.sexo}-${l.era}`}>
                    <td>
                      {rotuloSexo(l.sexo)} · {rotuloEra(l.era)}
                    </td>
                    {COLUNAS.map((c) => (
                      <td key={c.chave} style={{ textAlign: 'right' }}>
                        {l[c.chave] ?? 0}
                      </td>
                    ))}
                    <td
                      style={{
                        textAlign: 'right',
                        color: l.diferenca !== 0 ? '#ef4444' : undefined,
                      }}
                    >
                      {l.diferenca}
                    </td>
                  </tr>
                ))}
                <tr style={{ fontWeight: 800 }}>
                  <td>Total</td>
                  {COLUNAS.map((c) => (
                    <td key={c.chave} style={{ textAlign: 'right' }}>
                      {data.totais[c.chave] ?? 0}
                    </td>
                  ))}
                  <td
                    style={{
                      textAlign: 'right',
                      color: data.totais.diferenca !== 0 ? '#ef4444' : '#10b981',
                    }}
                  >
                    {data.totais.diferenca}
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </>
      )}
    </div>
  );
};

export default RebanhoEvolucao;
