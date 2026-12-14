import React, { useCallback, useEffect, useState } from 'react';
import { Stethoscope } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { usePermissions } from '../../../hooks/usePermissions';
import { formatDateBR } from '../../../utils/date';

interface Caso {
  id: string;
  data_inicio: string;
  data_desfecho: string | null;
  gravidade: number;
  status: 'ABERTO' | 'CURADO' | 'CRONICO' | 'MORTE' | 'DESCARTE';
  descricao: string | null;
  animal: { brinco: string | null } | null;
  doenca: { nome: string } | null;
}

interface IndicadorLote {
  lote_id: string;
  lote_nome: string;
  cabecas: number;
  animais_com_caso: number;
  casos: number;
  morbidade_pct: number;
  mortes: number;
  mortalidade_pct: number;
  casos_retratados: number;
  retratamento_pct: number;
  custo_total: number;
  custo_por_caso: number;
}

const GRAV = ['', 'Leve', 'Moderada', 'Grave'];
const STATUS: Record<Caso['status'], string> = {
  ABERTO: 'Em tratamento',
  CURADO: 'Curado',
  CRONICO: 'Crônico',
  MORTE: 'Morte',
  DESCARTE: 'Descarte',
};
const brl = (n: number) =>
  Number(n || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const hojeISO = () =>
  new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().split('T')[0];
const diasAtras = (d: number) =>
  new Date(Date.now() - new Date().getTimezoneOffset() * 60000 - d * 86400000)
    .toISOString()
    .split('T')[0];

/** SAN-08: casos clínicos (diagnóstico, desfecho) e morbidade/mortalidade por lote. */
export const CasosClinicosModal: React.FC<{ isOpen: boolean; onClose: () => void }> = ({
  isOpen,
  onClose,
}) => {
  const { can } = usePermissions();
  const canWrite = can('bovinocultura_sanidade', 'write');
  const [casos, setCasos] = useState<Caso[]>([]);
  const [indicadores, setIndicadores] = useState<IndicadorLote[]>([]);
  const [inicio, setInicio] = useState(diasAtras(90));
  const [fim, setFim] = useState(hojeISO());
  const [encerrando, setEncerrando] = useState<Caso | null>(null);
  const [desfecho, setDesfecho] = useState<'CURADO' | 'CRONICO'>('CURADO');
  const [dataDesfecho, setDataDesfecho] = useState(hojeISO());

  const carregar = useCallback(async () => {
    const db = supabase as any;
    const [c, i] = await Promise.all([
      db
        .from('sanidade_casos')
        .select(
          'id, data_inicio, data_desfecho, gravidade, status, descricao, animal:animais(brinco), doenca:sanidade_doencas(nome)'
        )
        .order('data_inicio', { ascending: false })
        .limit(200),
      db.rpc('sanidade_indicadores_lote', { p_lote_id: null, p_inicio: inicio, p_fim: fim }),
    ]);
    if (c.error) {
      toast.error('Não foi possível carregar os casos clínicos.');
    }
    setCasos(c.data ?? []);
    setIndicadores(i.error ? [] : (i.data ?? []));
  }, [inicio, fim]);

  useEffect(() => {
    if (isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega ao abrir o painel
      void carregar();
    }
  }, [isOpen, carregar]);

  const encerrar = async () => {
    if (!encerrando) {
      return;
    }
    const { error } = await (supabase as any).rpc('sanidade_encerrar_caso', {
      p_caso_id: encerrando.id,
      p_status: desfecho,
      p_data: dataDesfecho,
      p_observacao: null,
    });
    if (error) {
      toast.error(`Não foi possível encerrar o caso: ${error.message}`);
      return;
    }
    toast.success('Caso encerrado.');
    setEncerrando(null);
    await carregar();
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      title="Casos clínicos"
      subtitle="Por que o animal foi tratado, como terminou e o que isso custa por lote"
      icon={Stethoscope}
      hideSubmit
      size="820px"
    >
      <div style={{ gridColumn: 'span 4', display: 'flex', flexDirection: 'column', gap: 24 }}>
        <section>
          <h4 style={{ margin: '0 0 8px' }}>Morbidade e mortalidade por lote</h4>
          <div style={{ display: 'flex', gap: 8, marginBottom: 8, alignItems: 'center' }}>
            <input
              type="date"
              className="tauze-input"
              aria-label="Início do período"
              value={inicio}
              onChange={(e) => setInicio(e.target.value)}
            />
            <span>a</span>
            <input
              type="date"
              className="tauze-input"
              aria-label="Fim do período"
              value={fim}
              onChange={(e) => setFim(e.target.value)}
            />
          </div>
          {indicadores.length === 0 ? (
            <p style={{ fontSize: 13, color: 'hsl(var(--muted-foreground))' }}>
              Nenhum caso nem morte no período.
            </p>
          ) : (
            <table style={{ width: '100%', fontSize: 13, borderCollapse: 'collapse' }}>
              <thead>
                <tr style={{ textAlign: 'left' }}>
                  <th>Lote</th>
                  <th>Cabeças</th>
                  <th>Morbidade</th>
                  <th>Mortalidade</th>
                  <th>Retratamento</th>
                  <th>Custo por caso</th>
                </tr>
              </thead>
              <tbody>
                {indicadores.map((l) => (
                  <tr key={l.lote_id}>
                    <td>{l.lote_nome}</td>
                    <td>{l.cabecas}</td>
                    <td>
                      {l.morbidade_pct}% ({l.animais_com_caso})
                    </td>
                    <td>
                      {l.mortalidade_pct}% ({l.mortes})
                    </td>
                    <td>
                      {l.retratamento_pct}% ({l.casos_retratados}/{l.casos})
                    </td>
                    <td>{brl(l.custo_por_caso)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </section>

        <section>
          <h4 style={{ margin: '0 0 8px' }}>Casos</h4>
          {casos.length === 0 ? (
            <p style={{ fontSize: 13, color: 'hsl(var(--muted-foreground))' }}>
              Nenhum caso registrado. Abra um caso ao lançar um tratamento clínico de um animal.
            </p>
          ) : (
            <div style={{ display: 'grid', gap: 6 }}>
              {casos.map((c) => (
                <div
                  key={c.id}
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'center',
                    gap: 12,
                    fontSize: 13,
                  }}
                >
                  <span>
                    <strong>#{c.animal?.brinco ?? '—'}</strong> · {c.doenca?.nome ?? 'Sem doença'} ·{' '}
                    {GRAV[c.gravidade]} · desde {formatDateBR(c.data_inicio)}
                    {c.data_desfecho ? ` até ${formatDateBR(c.data_desfecho)}` : ''}
                  </span>
                  <span style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
                    <span>{STATUS[c.status]}</span>
                    {canWrite && (c.status === 'ABERTO' || c.status === 'CRONICO') && (
                      <button
                        type="button"
                        className="glass-btn secondary"
                        onClick={() => {
                          setEncerrando(c);
                          setDataDesfecho(hojeISO());
                        }}
                      >
                        Encerrar caso
                      </button>
                    )}
                  </span>
                </div>
              ))}
            </div>
          )}
          {encerrando && (
            <div
              style={{
                marginTop: 12,
                padding: 12,
                border: '1px solid hsl(var(--border))',
                borderRadius: 12,
                display: 'grid',
                gap: 8,
              }}
            >
              <strong>Encerrar o caso do #{encerrando.animal?.brinco ?? '—'}</strong>
              <div style={{ display: 'flex', gap: 8 }}>
                <select
                  className="tauze-input"
                  value={desfecho}
                  onChange={(e) => setDesfecho(e.target.value as 'CURADO' | 'CRONICO')}
                >
                  <option value="CURADO">Curado</option>
                  <option value="CRONICO">Crônico (segue em acompanhamento)</option>
                </select>
                <input
                  type="date"
                  className="tauze-input"
                  value={dataDesfecho}
                  onChange={(e) => setDataDesfecho(e.target.value)}
                />
              </div>
              <span style={{ fontSize: 12, color: 'hsl(var(--muted-foreground))' }}>
                Morte e descarte fecham o caso sozinhos quando o animal é baixado.
              </span>
              <div style={{ display: 'flex', gap: 8 }}>
                <button type="button" className="primary-btn" onClick={encerrar}>
                  Confirmar desfecho
                </button>
                <button
                  type="button"
                  className="glass-btn secondary"
                  onClick={() => setEncerrando(null)}
                >
                  Cancelar
                </button>
              </div>
            </div>
          )}
        </section>
      </div>
    </SidePanel>
  );
};
