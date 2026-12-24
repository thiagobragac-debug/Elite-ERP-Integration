import { concordar } from '../../../lib/concordar';
import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { traduzErroEstoque } from '../../../lib/estoqueErros';
import { lerTelemetriaCsv, type ResultadoTelemetria } from './telemetriaCsv';

/**
 * Importa leituras de horímetro/hodômetro de um CSV (exportado de rastreador ou planilha) como apontamentos
 * com medidor inicial e final; o servidor calcula o uso e avança o medidor (FRO-25 item 7, por arquivo).
 */
export const TelemetryImport: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const qc = useQueryClient();
  const [previa, setPrevia] = useState<ResultadoTelemetria | null>(null);
  const [gravando, setGravando] = useState(false);

  const { data: maquinas = [] } = useQuery({
    queryKey: ['frota_telemetria_maquinas', activeTenantId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('maquinas')
        .select('id, nome, patrimonio')
        .eq('tenant_id', activeTenantId)
        .neq('status', 'inactive');
      if (error) {
        throw error;
      }
      return (data ?? []) as { id: string; nome: string; patrimonio: string | null }[];
    },
    enabled: !!activeTenantId,
  });

  if (!can('frota', 'write')) {
    return null;
  }

  const aoEscolher = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const arq = e.target.files?.[0];
    e.target.value = '';
    if (arq) {
      setPrevia(lerTelemetriaCsv(await arq.text(), maquinas));
    }
  };

  const gravar = async () => {
    if (!previa || previa.apontamentos.length === 0) {
      return;
    }
    setGravando(true);
    let ok = 0;
    const falhas: string[] = [];
    for (const a of previa.apontamentos) {
      const { error } = await supabase.from('frota_apontamentos').insert({
        tenant_id: activeTenantId,
        maquina_id: a.maquina_id,
        data: a.data,
        atividade: 'Telemetria (arquivo)',
        medidor_inicial: a.medidor_inicial,
        medidor_final: a.medidor_final,
      } as never);
      if (error) {
        falhas.push(
          `${a.maquinaNome} ${a.data.split('-').reverse().join('/')}: ${traduzErroEstoque(error.message)}`
        );
      } else {
        ok += 1;
      }
    }
    setGravando(false);
    setPrevia({ apontamentos: [], avisos: falhas });
    qc.invalidateQueries({ queryKey: ['frota_apontamentos'] });
    qc.invalidateQueries({ queryKey: ['machines'] });
    toast[falhas.length ? 'error' : 'success'](
      concordar(
        `${ok} apontamento(s) importado(s)${falhas.length ? `; ${falhas.length} recusado(s)` : ''}.`
      )
    );
  };

  return (
    <div className="glass-card" style={{ padding: 16, marginTop: 16 }} data-testid="telemetria-csv">
      <h4 className="tauze-label" style={{ marginTop: 0 }}>
        Importar telemetria (CSV)
      </h4>
      <p style={{ fontSize: 12, margin: '0 0 8px', color: 'hsl(var(--text-muted))' }}>
        Colunas: maquina (nome ou patrimônio), data, leitura do horímetro/hodômetro. Cada leitura
        que passa da anterior vira um apontamento de uso; a primeira de cada máquina é só a partida.
      </p>
      <input type="file" accept=".csv,text/csv" onChange={aoEscolher} aria-label="Arquivo CSV" />
      {previa && (
        <div style={{ marginTop: 8, fontSize: 13 }}>
          <strong>{concordar(`${previa.apontamentos.length} apontamento(s) a importar.`)}</strong>
          {previa.avisos.length > 0 && (
            <ul style={{ margin: '6px 0', paddingLeft: 18 }}>
              {previa.avisos.slice(0, 10).map((a) => (
                <li key={a}>{a}</li>
              ))}
              {previa.avisos.length > 10 && (
                <li>{concordar(`…e mais ${previa.avisos.length - 10} aviso(s).`)}</li>
              )}
            </ul>
          )}
          {previa.apontamentos.length > 0 && (
            <button type="button" className="primary-btn" disabled={gravando} onClick={gravar}>
              {gravando ? 'Importando…' : 'Importar apontamentos'}
            </button>
          )}
        </div>
      )}
    </div>
  );
};
