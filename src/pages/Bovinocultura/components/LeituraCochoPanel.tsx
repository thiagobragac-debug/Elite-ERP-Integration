import { lerComSinal } from '../../../lib/conexao';
import { lotesDaNota } from '../../../lib/hojeNoCampo';
import React, { useState } from 'react';
import { ChevronRight, ClipboardCheck, Scale, Wheat } from 'lucide-react';
import { useQuery } from '@tanstack/react-query';
import { soDaEspecie } from '../../../constants/especies';
import { supabase } from '../../../lib/supabase';
import { NumerosDeApoio } from '../../../components/Cards/NumerosDeApoio';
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
  /** Criação aberta na Nutrição. No Campo não vem: quem está no cocho vê todos os lotes. */
  especieId?: string | null;
  podeEscrever: boolean;
  onSobra: (alvo: SobraAlvo) => void;
  onLancarTrato?: () => void;
  /** No Campo: lista de lotes para tocar, sem os números e a tabela da tela de Nutrição. */
  emCampo?: boolean;
  /** No Campo a nota tem tela própria, em vez da janela. */
  onNota?: (lote: CochoLote, data: string) => void;
}

const kg = (v: number) => `${v.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg`;
const dataBR = (iso: string) => iso.split('-').reverse().join('/');
const corrida: React.CSSProperties = { display: 'flex', flexDirection: 'column', gap: '16px' };
const sinal = (v: number) => (v > 0 ? `+${v}` : `${v}`).replace('.', ',');

const buscarCochoDia = async (
  tenantId: string,
  fazendaId: string | null,
  data: string,
  especieId?: string | null
): Promise<CochoDia> => {
  const { data: res, error } = await (supabase as any).rpc('get_cocho_dia', {
    p_tenant_id: tenantId,
    p_fazenda_id: fazendaId || null,
    p_data: data,
  });
  if (error) {
    throw error;
  }
  if (!especieId) {
    return res as CochoDia;
  }
  const { data: daCriacao, error: erroLotes } = await soDaEspecie(
    supabase.from('lotes').select('id').eq('tenant_id', tenantId),
    especieId
  );
  if (erroLotes) {
    throw erroLotes;
  }
  const ids = new Set((daCriacao ?? []).map((l) => l.id));
  const dia = res as CochoDia;
  return { ...dia, lotes: dia.lotes.filter((l) => ids.has(l.lote_id)) };
};

/** Os lotes do dia no Campo: tocar no lote dá a nota; a sobra do último trato fica logo abaixo. */
const LotesDoCocho: React.FC<{
  lotes: CochoLote[];
  lidos: number;
  carregando: boolean;
  erro: boolean;
  onNota: (l: CochoLote) => void;
  onSobra: (l: CochoLote) => void;
}> = ({ lotes, lidos, carregando, erro, onNota, onSobra }) => {
  if (lotes.length === 0) {
    let texto = 'Nenhum lote com animais.';
    if (carregando) {
      texto = 'Carregando os lotes…';
    } else if (erro) {
      texto =
        'Os lotes deste dia não carregaram. Sem sinal, só abre o dia que já está guardado neste aparelho.';
    }
    return (
      <div className="campo-lado">
        <p className="campo-aviso">{texto}</p>
      </div>
    );
  }
  // quem ainda está sem nota vem primeiro
  const porDar = [...lotes].sort((a, b) => Number(!!a.leitura_do_dia) - Number(!!b.leitura_do_dia));
  return (
    <div className="campo-lado">
      <p className="campo-aviso" role="status">
        {lidos} de {lotes.length} com nota. Toque no lote para dar a nota.
      </p>
      <ul className="campo-animais">
        {porDar.map((l) => (
          <li key={l.lote_id}>
            <button type="button" onClick={() => onNota(l)}>
              {l.nome}
              <small>
                {l.leitura_do_dia
                  ? `${l.leitura_do_dia.nota}, ${tituloNota(l.leitura_do_dia.nota)}`
                  : 'sem nota'}
              </small>
              <ChevronRight size={18} aria-hidden="true" />
            </button>
            {l.ultimo_trato && (
              <button type="button" className="campo-sobra" onClick={() => onSobra(l)}>
                {l.ultimo_trato.sobra_kg == null ? 'Registrar sobra' : 'Corrigir sobra'}
                <small>
                  {l.ultimo_trato.sobra_kg == null
                    ? `trato de ${dataBR(l.ultimo_trato.data)}`
                    : kg(Number(l.ultimo_trato.sobra_kg))}
                </small>
              </button>
            )}
          </li>
        ))}
      </ul>
    </div>
  );
};

/** Quadro do dia: nota de cocho, trato previsto e fornecido e sobra de cada lote. */
export const LeituraCochoPanel: React.FC<LeituraCochoPanelProps> = ({
  tenantId,
  fazendaId,
  especieId,
  podeEscrever,
  onSobra,
  onLancarTrato,
  emCampo = false,
  onNota,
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
    queryKey: ['cochoDia', tenantId, fazendaId, data, ...(especieId ? [especieId] : [])],
    queryFn: async (): Promise<CochoDia & { doCache?: string }> => {
      // NUT-09: o quadro do dia fica guardado no aparelho; sem sinal abre a última cópia (com a hora dela).
      // o Campo guarda o quadro com todos os lotes: a lista de uma criação só não pode ficar no lugar dele
      const chave = `${chaveCochoDia(tenantId, fazendaId, data)}${especieId ? `:${especieId}` : ''}`;
      try {
        const q = await lerComSinal(() =>
          buscarCochoDia(tenantId as string, fazendaId, data, especieId)
        );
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
  // no Campo vale a mesma regra de "O que fazer hoje": o lote cobrado lá tem de aparecer aqui
  const daNota = emCampo ? lotesDaNota(todos) : [];
  const confinados = daNota.length > 0 ? daNota : todos.filter((l) => l.confinado);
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

  const abrirSobra = (l: CochoLote) =>
    l.ultimo_trato &&
    onSobra({
      trato_id: l.ultimo_trato.trato_id,
      destino: l.nome,
      data: dataBR(l.ultimo_trato.data),
      numero: l.ultimo_trato.numero_trato,
      fornecido_kg: Number(l.ultimo_trato.fornecido_kg),
      sobra_kg: l.ultimo_trato.sobra_kg,
    });

  return (
    <div
      className={emCampo ? 'campo-corrida campo-painel' : undefined}
      style={emCampo ? undefined : corrida}
      data-escolha={emCampo || undefined}
    >
      {/* no Campo em tela larga: o dia e o filtro à esquerda, os lotes à direita */}
      <div className={emCampo ? 'campo-ficha' : undefined} style={emCampo ? undefined : corrida}>
        <div className="tauze-controls-row">
          <label className="barra-campo">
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
            <label className="barra-marcar">
              <input
                type="checkbox"
                checked={soConfinados}
                onChange={(e) => setSoConfinados(e.target.checked)}
              />
              {confinados.every((l) => l.confinado) ? 'Só lotes confinados' : 'Só lotes com nota'}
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
      </div>
      {emCampo ? (
        <LotesDoCocho
          lotes={lotes}
          lidos={lidos}
          carregando={isLoading}
          erro={!!error}
          onNota={(l) => onNota?.(l, data)}
          onSobra={abrirSobra}
        />
      ) : (
        <>
          <NumerosDeApoio
            titulo="Cocho"
            itens={[
              {
                rotulo: 'Cochos lidos no dia',
                valor: `${lidos} de ${lotes.length}`,
                detalhe:
                  lotes.length === 0
                    ? 'Nenhum lote com animais'
                    : lidos === lotes.length
                      ? 'Leitura completa'
                      : `Falta ler ${lotes.length - lidos}`,
              },
              {
                rotulo: 'Eficiência do trato (7 dias)',
                valor: ef == null ? 'Sem base' : `${Number(ef).toLocaleString('pt-BR')}%`,
                detalhe:
                  ef == null
                    ? 'Lance o trato com o previsto'
                    : `${kg(Number(quadro?.resumo.fornecido_kg))} de ${kg(Number(quadro?.resumo.previsto_kg))} previstos · ${eficienciaNoAlvo(Number(ef)) ? 'no alvo' : 'fora do alvo'}`,
              },
              {
                rotulo: 'Sobra de cocho (7 dias)',
                valor: sobra == null ? 'Sem base' : `${Number(sobra).toLocaleString('pt-BR')}%`,
                detalhe: sobra == null ? 'Nenhuma sobra pesada' : 'Do que foi fornecido',
              },
            ]}
          />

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
                      onClick={() => abrirSobra(l)}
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
        </>
      )}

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
