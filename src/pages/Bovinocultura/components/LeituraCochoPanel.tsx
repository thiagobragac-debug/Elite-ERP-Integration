import React, { useState } from 'react';
import { ClipboardCheck, Scale, Wheat } from 'lucide-react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { DateInput } from '../../../components/Form/DateInput';
import { toLocalISODate } from '../../../utils/zootecnia';
import {
  eficienciaNoAlvo,
  eficienciaTrato,
  tituloNota,
  type CochoDia,
  type CochoLote,
} from '../../../utils/cocho';
import { cacheGet, cacheSet, fmtSalvoEm } from '../../../lib/offlineCache';
import { chaveCochoDia } from '../../../lib/cochoOffline';
import { LeituraCochoModal } from './LeituraCochoModal';
import type { SobraAlvo } from './SobraTratoModal';

interface LeituraCochoPanelProps {
  tenantId: string | null;
  fazendaId: string | null;
  podeEscrever: boolean;
  onSobra: (alvo: SobraAlvo) => void;
  onLancarTrato: () => void;
}

const kg = (v: number) => `${v.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg`;
const dataBR = (iso: string) => iso.split('-').reverse().join('/');
const sinal = (v: number) => (v > 0 ? `+${v}` : `${v}`).replace('.', ',');

export const buscarCochoDia = async (
  tenantId: string,
  fazendaId: string | null,
  data: string
): Promise<CochoDia> => {
  const { data: res, error } = await (supabase as any).rpc('get_cocho_dia', {
    p_tenant_id: tenantId,
    p_fazenda_id: fazendaId || null,
    p_data: data,
  });
  if (error) {
    throw error;
  }
  return res as CochoDia;
};

const Resumo: React.FC<{ rotulo: string; valor: string; detalhe: string; cor?: string }> = ({
  rotulo,
  valor,
  detalhe,
  cor,
}) => (
  <div
    style={{
      flex: '1 1 200px',
      padding: '14px 16px',
      borderRadius: '12px',
      border: '1px solid hsl(var(--border))',
      background: 'hsl(var(--bg-card))',
    }}
  >
    <div style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-muted))' }}>
      {rotulo}
    </div>
    <div style={{ fontSize: '20px', fontWeight: 800, color: cor || 'hsl(var(--text-main))' }}>
      {valor}
    </div>
    <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>{detalhe}</div>
  </div>
);

/** Quadro do dia: nota de cocho, trato previsto e fornecido e sobra de cada lote. */
export const LeituraCochoPanel: React.FC<LeituraCochoPanelProps> = ({
  tenantId,
  fazendaId,
  podeEscrever,
  onSobra,
  onLancarTrato,
}) => {
  const hoje = toLocalISODate(new Date());
  const [data, setData] = useState(hoje);
  const [soConfinados, setSoConfinados] = useState(true);
  const [alvo, setAlvo] = useState<CochoLote | null>(null);

  const {
    data: quadro,
    isLoading,
    error,
  } = useQuery({
    queryKey: ['cochoDia', tenantId, fazendaId, data],
    queryFn: async (): Promise<CochoDia & { doCache?: string }> => {
      // NUT-09: o quadro do dia fica guardado no aparelho; sem sinal abre a última cópia (com a hora dela).
      const chave = chaveCochoDia(tenantId, fazendaId, data);
      const semRede = typeof navigator !== 'undefined' && navigator.onLine === false;
      try {
        if (semRede) {
          throw new Error('sem rede');
        }
        const q = await buscarCochoDia(tenantId as string, fazendaId, data);
        void cacheSet(chave, q);
        return q;
      } catch (e) {
        const guardado = await cacheGet<CochoDia>(chave);
        if (guardado) {
          return { ...guardado.data, doCache: guardado.savedAt };
        }
        throw e;
      }
    },
    enabled: !!tenantId && !!data,
    refetchOnWindowFocus: false,
  });

  const todos = quadro?.lotes ?? [];
  const confinados = todos.filter((l) => l.confinado);
  // Sem nenhum confinamento aberto, mostra todos em vez de uma tela vazia.
  const filtraConfinados = soConfinados && confinados.length > 0;
  const lotes = filtraConfinados ? confinados : todos;
  const lidos = lotes.filter((l) => l.leitura_do_dia).length;
  const ef = quadro?.resumo.eficiencia_pct ?? null;
  const sobra = quadro?.resumo.sobra_pct ?? null;

  const colunas = [
    {
      header: 'Lote',
      accessor: (l: CochoLote) => (
        <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'left' }}>
          <span style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>{l.nome}</span>
          <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
            {l.cabecas} cab.{l.peso_medio ? ` · ${kg(Number(l.peso_medio))} em média` : ''}
            {l.confinado ? ' · confinado' : ''}
          </span>
        </div>
      ),
      align: 'left' as const,
    },
    {
      header: 'Nota do cocho',
      accessor: (l: CochoLote) =>
        l.leitura_do_dia ? (
          <div style={{ display: 'flex', flexDirection: 'column' }}>
            <span style={{ fontWeight: 700, color: 'hsl(var(--text-main))' }}>
              {l.leitura_do_dia.nota} · {tituloNota(l.leitura_do_dia.nota)}
            </span>
            <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
              {Number(l.leitura_do_dia.ajuste_pct) === 0
                ? 'mantém o próximo trato'
                : `próximo trato ${sinal(Number(l.leitura_do_dia.ajuste_pct))}%`}
            </span>
          </div>
        ) : (
          <span style={{ fontSize: '13px', color: 'hsl(var(--text-muted))' }}>Sem leitura</span>
        ),
    },
    {
      header: 'Último dia tratado',
      accessor: (l: CochoLote) =>
        l.base ? (
          <div style={{ display: 'flex', flexDirection: 'column' }}>
            <span style={{ fontWeight: 600, color: 'hsl(var(--text-main))' }}>
              {kg(Number(l.base.fornecido_kg))}
            </span>
            <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
              {dataBR(l.base.data)} · {l.base.tratos} trato{l.base.tratos > 1 ? 's' : ''}
              {l.base.sobra_kg != null ? ` · sobra ${kg(Number(l.base.sobra_kg))}` : ''}
            </span>
          </div>
        ) : (
          '—'
        ),
    },
    {
      header: 'Trato do dia',
      accessor: (l: CochoLote) => {
        if (!l.hoje.tratos) {
          return <span style={{ color: 'hsl(var(--text-muted))' }}>Ainda não lançado</span>;
        }
        const e = eficienciaTrato(l.hoje.fornecido_com_previsto_kg, l.hoje.previsto_kg);
        return (
          <div style={{ display: 'flex', flexDirection: 'column' }}>
            <span style={{ fontWeight: 600, color: 'hsl(var(--text-main))' }}>
              {kg(Number(l.hoje.fornecido_kg))} em {l.hoje.tratos} trato
              {l.hoje.tratos > 1 ? 's' : ''}
            </span>
            {e != null && (
              <span
                style={{
                  fontSize: '12px',
                  fontWeight: 600,
                  color: eficienciaNoAlvo(e) ? '#15803d' : '#b45309',
                }}
              >
                {e.toFixed(0)}% do previsto ({kg(Number(l.hoje.previsto_kg))})
              </span>
            )}
          </div>
        );
      },
    },
  ];

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
      <div style={{ display: 'flex', flexWrap: 'wrap', gap: '12px', alignItems: 'center' }}>
        <label
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '8px',
            fontSize: '13px',
            fontWeight: 600,
            color: 'hsl(var(--text-main))',
          }}
        >
          Dia
          <DateInput
            className="tauze-input"
            value={data}
            max={hoje}
            onChange={(e) => e.target.value && setData(e.target.value)}
            style={{ width: '160px' }}
          />
        </label>
        {confinados.length > 0 && confinados.length < todos.length && (
          <label
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '6px',
              fontSize: '13px',
              color: 'hsl(var(--text-main))',
              cursor: 'pointer',
              whiteSpace: 'nowrap',
            }}
          >
            <input
              type="checkbox"
              style={{ width: '16px', height: '16px', margin: 0, flexShrink: 0 }}
              checked={soConfinados}
              onChange={(e) => setSoConfinados(e.target.checked)}
            />
            Só lotes confinados
          </label>
        )}
      </div>

      {quadro?.doCache && (
        <div
          role="status"
          style={{
            padding: '10px 14px',
            borderRadius: '10px',
            border: '1px solid hsl(var(--border))',
            background: 'hsl(var(--bg-card))',
            fontSize: '13px',
            color: 'hsl(var(--text-main))',
          }}
        >
          Sem sinal: mostrando os dados de {fmtSalvoEm(quadro.doCache)}. A nota e a sobra que você
          registrar ficam guardadas neste aparelho e sobem sozinhas quando o sinal voltar.
        </div>
      )}

      <div style={{ display: 'flex', flexWrap: 'wrap', gap: '12px' }}>
        <Resumo
          rotulo="Cochos lidos no dia"
          valor={`${lidos} de ${lotes.length}`}
          detalhe={
            lotes.length === 0
              ? 'Nenhum lote com animais'
              : lidos === lotes.length
                ? 'Leitura completa'
                : `Falta ler ${lotes.length - lidos}`
          }
        />
        <Resumo
          rotulo="Eficiência do trato (7 dias)"
          valor={ef == null ? 'Sem base' : `${Number(ef).toLocaleString('pt-BR')}%`}
          detalhe={
            ef == null
              ? 'Lance o trato com o previsto'
              : `${kg(Number(quadro?.resumo.fornecido_kg))} de ${kg(Number(quadro?.resumo.previsto_kg))} previstos`
          }
          cor={ef == null ? undefined : eficienciaNoAlvo(Number(ef)) ? '#15803d' : '#b45309'}
        />
        <Resumo
          rotulo="Sobra de cocho (7 dias)"
          valor={sobra == null ? 'Sem base' : `${Number(sobra).toLocaleString('pt-BR')}%`}
          detalhe={sobra == null ? 'Nenhuma sobra pesada' : 'Do que foi fornecido'}
        />
      </div>

      <ModernTable
        emptyState={
          <EmptyState
            title={error ? 'Não foi possível carregar os cochos' : 'Nenhum lote com animais'}
            description={
              error
                ? (error as any)?.message || 'Tente novamente.'
                : 'Coloque animais em um lote ativo para fazer a leitura de cocho.'
            }
            icon={ClipboardCheck}
          />
        }
        mobileCards
        data={lotes.map((l) => ({ ...l, id: l.lote_id }))}
        columns={colunas}
        loading={isLoading}
        hideHeader={true}
        actions={(l: CochoLote) =>
          podeEscrever ? (
            <div className="modern-actions">
              <button
                className="action-dot edit"
                title={l.leitura_do_dia ? 'Corrigir nota do cocho' : 'Dar nota do cocho'}
                onClick={() => setAlvo(l)}
              >
                <ClipboardCheck size={18} />
              </button>
              {l.ultimo_trato && (
                <button
                  className="action-dot info"
                  title="Registrar sobra do último trato"
                  onClick={() =>
                    l.ultimo_trato &&
                    onSobra({
                      trato_id: l.ultimo_trato.trato_id,
                      destino: l.nome,
                      data: dataBR(l.ultimo_trato.data),
                      numero: l.ultimo_trato.numero_trato,
                      fornecido_kg: Number(l.ultimo_trato.fornecido_kg),
                      sobra_kg: l.ultimo_trato.sobra_kg,
                    })
                  }
                >
                  <Scale size={18} />
                </button>
              )}
              <button className="action-dot info" title="Lançar trato" onClick={onLancarTrato}>
                <Wheat size={18} />
              </button>
            </div>
          ) : null
        }
      />

      <LeituraCochoModal
        lote={alvo}
        data={data}
        tenantId={tenantId}
        fazendaId={fazendaId}
        onClose={() => setAlvo(null)}
      />
    </div>
  );
};
