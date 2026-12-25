import { soDaEspecie, vendePorArroba } from '../../constants/especies';
import { KG_POR_ARROBA, SEM_RACA } from '../../constants/livestock';
import { decimal, quantia } from '../../utils/format';
import { semSinalAgora } from '../../lib/conexao';
import { DicaDePrimeiraVisita } from '../../components/Ajuda/DicaDePrimeiraVisita';
import { quantos } from '../../lib/concordar';
import React, { useState, useEffect, useMemo, useRef } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';

import { useSearchParams } from 'react-router-dom';
import {
  Scale,
  Plus,
  Search,
  Filter,
  TrendingUp,
  History,
  Trash2,
  Edit3,
  Calendar,
  FileText,
  Layers,
  Wifi,
  AlertTriangle,
  RefreshCw,
  X,
} from 'lucide-react';
import { exportToCSV, exportToExcel, exportToPDF } from '../../utils/export';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { SeletorDeCriacao } from './components/SeletorDeCriacao';
import { useReportData } from '../../hooks/useReportData';
import { WeightForm } from '../../components/Forms/WeightForm';
import { HistoryModal } from '../../components/Modals/HistoryModal';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { ScaleConfigModal } from './components/ScaleConfigModal';
import { WeightFilterModal } from './components/WeightFilterModal';
import { BatchWeightModal } from '../../components/Modals/BatchWeightModal';
import toast from 'react-hot-toast';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { hasDraftForKey } from '../../hooks/useFormDraft';
import { useScale } from '../../contexts/ScaleContext';
import { usePermissions } from '../../hooks/usePermissions';
import { useCepea } from '../../contexts/CepeaContext';
import { useFonteMercado } from '../../hooks/useMercado';
import { sufixoCotacaoVelha } from '../../lib/marketIndicators';
import { salvarPesagens } from '../../lib/offlineJobHandlers';
import { pesagens as pesagensHandler } from '../../hooks/report-handlers/bovinocultura';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import { TIPOS_PESAGEM, gmdDoPar } from '../../utils/curral';
import {
  WEIGHT_CLASS_LABELS,
  arrobaPriceStorageKey,
  arrobasCarcaca,
  getCarcassYield,
  metaAbateKg,
  elegivelAbate,
  gmdLevel,
  normalizeBreedKey,
  parseLocalDate,
  projectDaysToTarget,
} from '../../utils/zootecnia';
import { hojeBrasilia } from '../../utils/date';
import { avisoGmd } from './utils/avisoGmd';
import { CampoNumero } from '../../components/Form/CampoNumero';

interface WeightRecord {
  id: string;
  brinco?: string;
  animal_id?: string;
  peso?: number;
  peso_atual?: number;
  peso_inicial?: number;
  data_pesagem?: string;
  gmd?: number | null;
  peso_anterior?: number | null;
  data_anterior?: string | null;
  status?: string;
  animais?: { brinco?: string; lote_id?: string; [key: string]: unknown };
  observacao?: string;
  [key: string]: unknown;
}

// Regras zootécnicas (meta, rendimento, faixas, GMD) vêm de utils/zootecnia — fonte única.

// Brazilian Cattle Market Lot Performance Dashboard
const LotPerformanceView: React.FC<{
  tenantId: string;
  lotId: string;
  /** Espécie do lote escolhido; sem lote, a do cadastro. */
  especieId?: string | null;
  fazendaId?: string | null;
}> = ({ tenantId, lotId, especieId, fazendaId }) => {
  const { pesoBoiGordo } = useParametrosPecuaria();
  // ── Preço da @ (R$/@ de CARCAÇA): por tenant, persistido no localStorage ──
  const priceKey = arrobaPriceStorageKey(tenantId);
  const { live: cepea } = useCepea();
  const fonteMercado = useFonteMercado();
  const [arrobaPrice, setArrobaPrice] = React.useState<number | null>(() => {
    const stored = localStorage.getItem(priceKey) ?? localStorage.getItem('tauze_arroba_price');
    const n = stored ? Number(stored) : NaN;
    return Number.isFinite(n) && n > 0 ? n : null;
  });
  const [editingPrice, setEditingPrice] = React.useState(false);
  const [priceInput, setPriceInput] = React.useState(String(arrobaPrice ?? ''));

  const {
    data,
    isLoading: loading,
    error,
    refetch,
  } = useQuery({
    queryKey: ['lot-performance', tenantId, lotId, fazendaId ?? null],
    queryFn: async () => {
      const p_lote_id = lotId === 'all' ? null : lotId;
      // Escopo por fazenda ativa (requer a migration 20261206120000). Se o banco ainda
      // estiver na assinatura antiga (sem p_fazenda_id), cai para a chamada sem fazenda.
      let res = await supabase.rpc('get_lot_weight_performance', {
        p_tenant_id: tenantId,
        p_lote_id,
        ...(fazendaId ? { p_fazenda_id: fazendaId } : {}),
      } as any);
      if (
        res.error &&
        fazendaId &&
        (res.error.code === 'PGRST202' || /p_fazenda_id/.test(res.error.message || ''))
      ) {
        res = await supabase.rpc('get_lot_weight_performance', {
          p_tenant_id: tenantId,
          p_lote_id,
        });
      }
      if (res.error) {
        throw res.error;
      }
      return res.data as any;
    },
    enabled: !!tenantId,
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  if (loading) {
    return (
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: '20px' }}>
        {Array(4)
          .fill(0)
          .map((_, i) => (
            <KPISkeleton key={i} />
          ))}
      </div>
    );
  }

  if (error) {
    return (
      <div
        role="alert"
        style={{
          padding: '40px',
          textAlign: 'center',
          background: 'hsl(var(--bg-card))',
          borderRadius: '20px',
          border: '1px solid hsl(0 84% 60% / 0.4)',
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          gap: '12px',
        }}
      >
        <AlertTriangle size={32} style={{ color: 'hsl(0 84% 60%)' }} />
        <strong style={{ color: 'hsl(var(--text-main))' }}>
          Não foi possível carregar a performance do lote
        </strong>
        <span style={{ color: 'hsl(var(--text-muted))', fontSize: '13px' }}>
          {(error as Error).message}
        </span>
        <button className="glass-btn secondary" onClick={() => refetch()}>
          <RefreshCw size={16} /> Tentar novamente
        </button>
      </div>
    );
  }

  if (!data || data.totalCount === 0) {
    return (
      <div
        style={{
          padding: '60px 40px',
          textAlign: 'center',
          background: 'hsl(var(--bg-card))',
          borderRadius: '20px',
          border: '1px solid hsl(var(--border) / 0.5)',
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          justifyContent: 'center',
          gap: '16px',
        }}
      >
        <div
          style={{
            background: 'hsl(var(--brand) / 0.1)',
            color: 'hsl(var(--brand))',
            padding: '16px',
            borderRadius: '50%',
            display: 'inline-flex',
          }}
        >
          <TrendingUp size={36} />
        </div>
        <div>
          <h3
            style={{ fontSize: '16px', fontWeight: 800, margin: 0, color: 'hsl(var(--text-main))' }}
          >
            Sem Dados de Performance
          </h3>
          <p
            style={{
              color: 'hsl(var(--text-muted))',
              fontSize: '13px',
              marginTop: '4px',
              maxWidth: '360px',
              marginInline: 'auto',
            }}
          >
            Realize pesagens para gerar a curva e análises automáticas de rendimento do lote.
          </p>
        </div>
      </div>
    );
  }

  const {
    avgWeight,
    avgGmd,
    totalCount: count,
    dominantBreed: rawDominantBreed,
    classes,
    topPerformers = [],
  } = data;

  const handlePriceConfirm = () => {
    const val = Number(String(priceInput).replace(',', '.'));
    if (val > 0) {
      setArrobaPrice(val);
      localStorage.setItem(priceKey, String(val));
    }
    setEditingPrice(false);
  };

  const dominantBreedKey = normalizeBreedKey(rawDominantBreed);
  const breedLabel = dominantBreedKey
    ? dominantBreedKey.charAt(0).toUpperCase() + dominantBreedKey.slice(1)
    : 'Raça padrão';
  const carcassYield = getCarcassYield(rawDominantBreed);
  // Meta pela raça dominante (macho). O banco não devolve o sexo agregado do lote.
  const targetWeight = metaAbateKg(rawDominantBreed, 'M', pesoBoiGordo, especieId);

  // @ de CARCAÇA = peso vivo × rendimento da raça ÷ 15 (o preço da @ de mercado é de carcaça)
  const avgArroba = arrobasCarcaca(avgWeight, carcassYield);
  // quem não é vendido por arroba fica sem os cartões de @ e de valor
  const porArroba = vendePorArroba(especieId);
  // Valor comercial: apenas se preço configurado
  const estimatedValuePerHead = arrobaPrice ? avgArroba * arrobaPrice : null;
  const totalLotValue = estimatedValuePerHead ? estimatedValuePerHead * count : null;

  // Projeção: sem GMD positivo NÃO há previsão (antes caía num "90 dias" inventado)
  const estimatedDays = projectDaysToTarget(avgWeight, targetWeight, avgGmd);
  const estimatedDate = new Date();
  if (estimatedDays !== null) {
    estimatedDate.setDate(estimatedDate.getDate() + estimatedDays);
  }
  const lotGmdLevel = avgGmd > 0 ? gmdLevel(avgGmd) : null;

  return (
    <div
      style={{ display: 'flex', flexDirection: 'column', gap: '24px' }}
      className="animate-scale-up"
    >
      {/* Dynamic Summary Cards */}
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: `repeat(${porArroba ? 4 : 2}, 1fr)`,
          gap: '20px',
        }}
      >
        {/* Card 1: GMD Médio */}
        <div
          style={{
            background:
              'linear-gradient(135deg, hsl(var(--bg-card)) 0%, hsl(var(--bg-main) / 0.5) 100%)',
            border: '1.5px solid hsl(var(--border) / 0.5)',
            borderRadius: '16px',
            padding: '20px',
            display: 'flex',
            flexDirection: 'column',
            justifyContent: 'space-between',
            minHeight: '120px',
          }}
        >
          <div>
            <span
              style={{
                fontSize: '11px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
              }}
            >
              Ganho Médio Diário (Lote)
            </span>
            <div
              style={{
                fontSize: '26px',
                fontWeight: 900,
                color:
                  lotGmdLevel === 'high'
                    ? '#10b981'
                    : lotGmdLevel === 'medium'
                      ? '#f59e0b'
                      : lotGmdLevel === 'low'
                        ? '#ef4444'
                        : 'hsl(var(--text-muted))',
                marginTop: '8px',
                display: 'flex',
                alignItems: 'baseline',
                gap: '4px',
              }}
            >
              {avgGmd > 0 ? decimal(avgGmd, 2) : '—'}
              {avgGmd > 0 && (
                <span
                  style={{ fontSize: '13px', fontWeight: 700, color: 'hsl(var(--text-muted))' }}
                >
                  kg/dia
                </span>
              )}
            </div>
            {avisoGmd(data) && (
              <p style={{ fontSize: 11, color: '#b45309', margin: '4px 0 0' }}>{avisoGmd(data)}</p>
            )}
          </div>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: '6px',
              fontSize: '12px',
              fontWeight: 700,
              color: '#10b981',
              marginTop: '12px',
            }}
          >
            <span
              style={{
                width: '8px',
                height: '8px',
                borderRadius: '50%',
                background:
                  lotGmdLevel === 'high'
                    ? '#10b981'
                    : lotGmdLevel === 'medium'
                      ? '#f59e0b'
                      : lotGmdLevel === 'low'
                        ? '#ef4444'
                        : '#94a3b8',
              }}
            />
            <span
              style={{
                color:
                  lotGmdLevel === 'high'
                    ? '#10b981'
                    : lotGmdLevel === 'medium'
                      ? '#f59e0b'
                      : lotGmdLevel === 'low'
                        ? '#ef4444'
                        : 'hsl(var(--text-muted))',
              }}
            >
              {lotGmdLevel === 'high'
                ? 'Alta eficiência'
                : lotGmdLevel === 'medium'
                  ? 'Ganho moderado'
                  : lotGmdLevel === 'low'
                    ? 'Ganho baixo'
                    : 'Sem GMD: registre a pesagem de entrada e pelo menos uma pesagem posterior'}
            </span>
          </div>
        </div>

        {porArroba && (
          <>
            {/* Card 2: Peso Estimado em @ */}
            <div
              style={{
                background:
                  'linear-gradient(135deg, hsl(var(--bg-card)) 0%, hsl(var(--bg-main) / 0.5) 100%)',
                border: '1.5px solid hsl(var(--border) / 0.5)',
                borderRadius: '16px',
                padding: '20px',
                display: 'flex',
                flexDirection: 'column',
                justifyContent: 'space-between',
                minHeight: '120px',
              }}
            >
              <div>
                <span
                  style={{
                    fontSize: '11px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-muted))',
                  }}
                >
                  Arrobas de Carcaça por Cabeça (@)
                </span>
                <div
                  style={{
                    fontSize: '26px',
                    fontWeight: 900,
                    color: 'hsl(var(--brand))',
                    marginTop: '8px',
                    display: 'flex',
                    alignItems: 'baseline',
                    gap: '4px',
                  }}
                >
                  {decimal(avgArroba, 1)}
                  <span style={{ fontSize: '14px', fontWeight: 800, color: 'hsl(var(--brand))' }}>
                    @
                  </span>
                </div>
              </div>
              <div style={{ fontSize: '12px', fontWeight: 600, color: 'hsl(var(--text-muted))' }}>
                Peso médio {avgWeight.toFixed(0)} kg × rendimento {carcassYield}% ({breedLabel}) ÷{' '}
                {KG_POR_ARROBA}
              </div>
            </div>

            {/* Card 3: Valor Comercial Estimado */}
            <div
              style={{
                background:
                  'linear-gradient(135deg, hsl(var(--bg-card)) 0%, hsl(var(--bg-main) / 0.5) 100%)',
                border: '1.5px solid hsl(var(--border) / 0.5)',
                borderRadius: '16px',
                padding: '20px',
                display: 'flex',
                flexDirection: 'column',
                justifyContent: 'space-between',
                minHeight: '120px',
              }}
            >
              <div>
                <span
                  style={{
                    fontSize: '11px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-muted))',
                  }}
                >
                  Valor Comercial do Lote
                </span>
                <div
                  style={{
                    fontSize: totalLotValue ? '22px' : '15px',
                    fontWeight: 900,
                    color: totalLotValue ? 'hsl(var(--text-main))' : 'hsl(var(--text-muted))',
                    marginTop: '8px',
                  }}
                >
                  {totalLotValue
                    ? `R$ ${totalLotValue.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
                    : 'Defina o preço da @ de carcaça'}
                </div>
              </div>
              {/* Editor de preço da arroba */}
              <div className="arroba-price-editor">
                {editingPrice ? (
                  <>
                    <span>R$/@ =</span>
                    <CampoNumero
                      className="arroba-price-input"
                      value={priceInput}
                      onChange={(e) => setPriceInput(e.target.value)}
                      onKeyDown={(e) => {
                        if (e.key === 'Enter') {
                          handlePriceConfirm();
                        }
                        if (e.key === 'Escape') {
                          setEditingPrice(false);
                        }
                      }}
                      autoFocus
                      min={1}
                      placeholder="ex: 290"
                    />
                    <button
                      onClick={handlePriceConfirm}
                      style={{
                        background: 'none',
                        border: 'none',
                        cursor: 'pointer',
                        color: 'hsl(142 71% 45%)',
                        fontWeight: 800,
                        fontSize: '12px',
                      }}
                    >
                      OK
                    </button>
                    {cepea?.valorNum ? (
                      <button
                        type="button"
                        title={`Usar a cotação (${fonteMercado.rotulo}) de ${cepea.data}${sufixoCotacaoVelha(cepea.isoDate) ? ' — cotação desatualizada' : ''}`}
                        onClick={() => {
                          setPriceInput(String(cepea.valorNum));
                        }}
                        style={{
                          background: 'none',
                          border: 'none',
                          cursor: 'pointer',
                          color: 'hsl(var(--brand))',
                          fontWeight: 700,
                          fontSize: '11px',
                        }}
                      >
                        {fonteMercado.rotuloCurto} {cepea.valor}
                        {sufixoCotacaoVelha(cepea.isoDate)}
                      </button>
                    ) : null}
                  </>
                ) : (
                  <button
                    onClick={() => {
                      setEditingPrice(true);
                      setPriceInput(String(arrobaPrice ?? ''));
                    }}
                    style={{
                      background: 'none',
                      border: 'none',
                      cursor: 'pointer',
                      color: 'hsl(var(--brand))',
                      fontWeight: 700,
                      fontSize: '11px',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '4px',
                    }}
                  >
                    {arrobaPrice
                      ? `Ref: R$ ${arrobaPrice.toLocaleString('pt-BR')}/@ (editar)`
                      : 'Definir preço da @'}
                  </button>
                )}
              </div>
            </div>
          </>
        )}
        {/* Card 4: Projeção de Abate */}
        <div
          style={{
            background:
              'linear-gradient(135deg, hsl(var(--bg-card)) 0%, hsl(var(--bg-main) / 0.5) 100%)',
            border: '1.5px solid hsl(var(--border) / 0.5)',
            borderRadius: '16px',
            padding: '20px',
            display: 'flex',
            flexDirection: 'column',
            justifyContent: 'space-between',
            minHeight: '120px',
          }}
        >
          <div>
            <span
              style={{
                fontSize: '11px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
              }}
            >
              Target Terminação
            </span>
            <div
              style={{
                fontSize: '26px',
                fontWeight: 900,
                color: '#0284c7',
                marginTop: '8px',
                display: 'flex',
                alignItems: 'baseline',
                gap: '4px',
              }}
            >
              {estimatedDays === null ? '—' : estimatedDays}
              {estimatedDays !== null && (
                <span
                  style={{ fontSize: '13px', fontWeight: 700, color: 'hsl(var(--text-muted))' }}
                >
                  {estimatedDays === 0 ? 'meta atingida' : 'dias rest.'}
                </span>
              )}
            </div>
          </div>
          <div style={{ fontSize: '11px', fontWeight: 700, color: '#0284c7' }}>
            {estimatedDays === null
              ? `Sem GMD positivo para projetar · meta ${quantia(targetWeight)} kg`
              : estimatedDays === 0
                ? `Peso médio já ≥ meta de ${quantia(targetWeight)} kg`
                : `Previsão: ${estimatedDate.toLocaleDateString('pt-BR')} · meta ${quantia(targetWeight)} kg (${breedLabel})`}
          </div>
        </div>
      </div>

      {/* Details Grid */}
      <div style={{ display: 'grid', gridTemplateColumns: '1.4fr 1fr', gap: '24px' }}>
        {/* Weight Classes Distribution */}
        <div
          style={{
            background: 'hsl(var(--bg-card))',
            border: '1.5px solid hsl(var(--border) / 0.5)',
            borderRadius: '20px',
            padding: '24px',
          }}
        >
          <h4
            style={{
              margin: 0,
              fontSize: '15px',
              fontWeight: 800,
              color: 'hsl(var(--text-main))',
              display: 'flex',
              alignItems: 'center',
              gap: '8px',
            }}
          >
            <Layers size={18} style={{ color: 'hsl(var(--brand))' }} />
            Distribuição de Classes de Peso (Curva do Lote)
          </h4>
          <p
            style={{
              margin: '4px 0 20px 0',
              fontSize: '12px',
              color: 'hsl(var(--text-muted))',
              fontWeight: 500,
            }}
          >
            Categorização de eficiência com base em faixas de desenvolvimento ponderal.
          </p>

          <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
            {[
              {
                label: WEIGHT_CLASS_LABELS.light,
                count: classes.light,
                color: '#ef4444',
                desc: 'Desmame e Adaptação',
              },
              {
                label: WEIGHT_CLASS_LABELS.recria,
                count: classes.recria,
                color: '#f59e0b',
                desc: 'Desenvolvimento e Estrutura',
              },
              {
                label: WEIGHT_CLASS_LABELS.termination,
                count: classes.termination,
                color: 'hsl(var(--brand))',
                desc: 'Acabamento de Gordura',
              },
              {
                label: WEIGHT_CLASS_LABELS.ready,
                count: classes.ready,
                color: '#10b981',
                desc: 'Padrão Frigorífico (Ideal)',
              },
            ].map((item, idx) => {
              const percentage = count > 0 ? (item.count / count) * 100 : 0;
              return (
                <div key={idx} style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
                  <div
                    style={{
                      display: 'flex',
                      justifyContent: 'space-between',
                      alignItems: 'center',
                      fontSize: '13px',
                      fontWeight: 700,
                    }}
                  >
                    <span style={{ color: 'hsl(var(--text-main))' }}>{item.label}</span>
                    <span style={{ color: item.color }}>
                      {item.count} cab. ({percentage.toFixed(0)}%)
                    </span>
                  </div>
                  <div
                    style={{
                      height: '8px',
                      background: 'hsl(var(--bg-main))',
                      borderRadius: '4px',
                      overflow: 'hidden',
                      position: 'relative',
                    }}
                  >
                    <div
                      style={{
                        position: 'absolute',
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: `${percentage}%`,
                        background: item.color,
                        borderRadius: '4px',
                        transition: 'width 0.8s cubic-bezier(0.4, 0, 0.2, 1)',
                      }}
                    />
                  </div>
                  <span
                    style={{
                      fontSize: '10px',
                      color: 'hsl(var(--text-muted))',
                      fontWeight: 500,
                      marginTop: '-2px',
                    }}
                  >
                    {item.desc}
                  </span>
                </div>
              );
            })}
          </div>
        </div>

        {/* Top Performers Leaderboard */}
        <div
          style={{
            background: 'hsl(var(--bg-card))',
            border: '1.5px solid hsl(var(--border) / 0.5)',
            borderRadius: '20px',
            padding: '24px',
            display: 'flex',
            flexDirection: 'column',
          }}
        >
          <h4
            style={{
              margin: 0,
              fontSize: '15px',
              fontWeight: 800,
              color: 'hsl(var(--text-main))',
              display: 'flex',
              alignItems: 'center',
              gap: '8px',
            }}
          >
            <TrendingUp size={18} style={{ color: '#10b981' }} />
            Top Performance Individual
          </h4>
          <p
            style={{
              margin: '4px 0 20px 0',
              fontSize: '12px',
              color: 'hsl(var(--text-muted))',
              fontWeight: 500,
            }}
          >
            Animais com melhor taxa de conversão alimentar e ganho de peso.
          </p>

          <div style={{ display: 'flex', flexDirection: 'column', gap: '12px', flex: 1 }}>
            {topPerformers.map((item: any, idx: number) => (
              <div
                key={idx}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  padding: '10px 14px',
                  borderRadius: '12px',
                  background: idx === 0 ? 'rgba(16, 185, 129, 0.05)' : 'hsl(var(--bg-main) / 0.3)',
                  border:
                    idx === 0
                      ? '1px solid rgba(16, 185, 129, 0.2)'
                      : '1px solid hsl(var(--border) / 0.4)',
                  fontSize: '12px',
                }}
              >
                <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                  <span
                    style={{
                      width: '20px',
                      height: '20px',
                      borderRadius: '50%',
                      background: idx === 0 ? '#10b981' : 'hsl(var(--text-muted) / 0.2)',
                      color: idx === 0 ? '#fff' : 'hsl(var(--text-main))',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      fontWeight: 800,
                      fontSize: '10px',
                    }}
                  >
                    {idx + 1}
                  </span>
                  <div>
                    <span style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
                      Brinco #{item.brinco || 'N/A'}
                    </span>
                    <div
                      style={{ fontSize: '10px', color: 'hsl(var(--text-muted))', fontWeight: 500 }}
                    >
                      {item.raca || SEM_RACA} • Último Peso: {decimal(item.peso, 1)} kg
                    </div>
                  </div>
                </div>
                <div style={{ textAlign: 'right' }}>
                  <span style={{ fontWeight: 800, color: '#10b981' }}>
                    {item.gmd && item.gmd > 0 ? `+${decimal(item.gmd, 2)} kg/d` : '—'}
                  </span>
                </div>
              </div>
            ))}
          </div>
        </div>
      </div>
    </div>
  );
};

const EMPTY_FILTERS = {
  minWeight: 0,
  maxWeight: 1000,
  dateStart: '',
  dateEnd: '',
  performanceLevel: 'all',
  daysSinceLastWeighing: 0,
};

/** Traduz erros do banco para mensagens que o operador entende. */
const friendlyWeightError = (err: any): string => {
  const msg: string = err?.message || 'erro desconhecido';
  if (err?.code === '23505' || /ux_pesagens_tenant_animal_data|duplicate key/i.test(msg)) {
    return 'Já existe uma pesagem deste animal nesta data.';
  }
  // Mensagens do gatilho de datas (já escritas em português): futuro / anterior à entrada.
  if (/Data da pesagem/i.test(msg)) {
    return msg;
  }
  if (/chk_peso|chk_data_pesagem|check constraint/i.test(msg)) {
    return 'O banco recusou o registro: peso fora da faixa permitida ou data no futuro.';
  }
  if (/column .*ecc/i.test(msg)) {
    return 'O campo ECC ainda não existe no banco (falta aplicar a migration de pesagem). Limpe o ECC para salvar.';
  }
  if (/failed to fetch|networkerror|network request failed|load failed/i.test(msg)) {
    return 'Sem conexão com o servidor. Seus dados continuam no formulário — tente salvar novamente.';
  }
  return msg;
};
export const WeightManagement: React.FC = () => {
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const { activeFarmId, activeTenantId, applyFarmFilter, insertPayload, especieId } =
    useFarmFilter();
  const queryClient = useQueryClient();

  const [searchTerm, setSearchTerm] = useState('');
  const [debouncedSearch, setDebouncedSearch] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [selectedWeight, setSelectedWeight] = useState<any>(null);
  // Modais: useState simples — estado de abertura não deve ser persistido entre sessões
  const [isHistoryModalOpen, setIsHistoryModalOpen] = useState(false);
  const [selectedAnimalId, setSelectedAnimalId] = useState<string | null>(null);
  const [selectedAnimalBrinco, setSelectedAnimalBrinco] = useState('');
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = (searchParams.get('tab') as 'RECENT' | 'PERFORMANCE') || 'RECENT';
  const setActiveTab = (tab: string) => {
    setSearchParams(
      (prev) => {
        const n = new URLSearchParams(prev);
        n.set('tab', tab);
        return n;
      },
      { replace: true }
    );
  };
  // O painel de filtros NÃO deve reabrir sozinho ao recarregar a página
  const [showAdvancedFilters, setShowAdvancedFilters] = useState(false);
  const [filterValues, setFilterValues] = useState(EMPTY_FILTERS);
  const [isScaleModalOpen, setIsScaleModalOpen] = useState(false);
  const [isBatchModalOpen, setIsBatchModalOpen] = useState(false);
  const { state: scaleState } = useScale();

  const { quebraJejumPct, pesoBoiGordo } = useParametrosPecuaria();
  const [selectedLotId, setSelectedLotId] = useState<string>('all');
  const [page, setPage] = useState(1);
  const pageSize = 12;

  // Menu de exportação controlado por estado (fecha ao clicar fora / Esc)
  const [exportOpen, setExportOpen] = useState(false);
  const [exporting, setExporting] = useState(false);
  const exportRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!exportOpen) {
      return;
    }
    const onDown = (e: MouseEvent) => {
      if (exportRef.current && !exportRef.current.contains(e.target as Node)) {
        setExportOpen(false);
      }
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        setExportOpen(false);
      }
    };
    document.addEventListener('mousedown', onDown);
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('mousedown', onDown);
      document.removeEventListener('keydown', onKey);
    };
  }, [exportOpen]);

  // Debounce da busca por brinco (consulta é feita no servidor)
  useEffect(() => {
    const t = setTimeout(() => setDebouncedSearch(searchTerm.trim()), 350);
    return () => clearTimeout(t);
  }, [searchTerm]);

  // Auto-reabrir: restaura formulário se existe rascunho (usuário navegou sem cancelar)
  useEffect(() => {
    if (!activeTenantId || isModalOpen) {
      return;
    }
    if (hasDraftForKey(`weight_form_${activeTenantId}`)) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setIsModalOpen(true);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTenantId]);

  const { data: lots = [] } = useQuery({
    queryKey: ['lotes', activeTenantId, activeFarmId, ...(especieId ? [especieId] : [])],
    queryFn: async () => {
      if (!activeTenantId) {
        return [];
      }
      const query = supabase.from('lotes').select('id, nome, status, especie_id');
      const { data, error } = await soDaEspecie(applyFarmFilter(query), especieId);
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: !!activeTenantId,
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });

  const { data: rawHistoryItems = [], isLoading: historyLoading } = useQuery({
    queryKey: ['pesagens', 'history', selectedAnimalId],
    queryFn: async () => {
      if (!selectedAnimalId) {
        return [];
      }
      const { data, error } = await supabase
        .from('pesagens')
        .select('*')
        .eq('animal_id', selectedAnimalId)
        .eq('tenant_id', activeTenantId)
        .order('data_pesagem', { ascending: false });
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: !!selectedAnimalId,
    staleTime: 60 * 1000,
    refetchOnWindowFocus: false,
  });

  const historyItems = React.useMemo(() => {
    return rawHistoryItems.map((p: any, idx: number) => {
      const prev = rawHistoryItems[idx + 1];
      let gmdText = '';
      let status: 'success' | 'warning' | 'info' = 'info';

      if (prev) {
        // REB-34: par que mistura peso cheio e em jejum converte o cheio (GMD "ajustado").
        const par = gmdDoPar(
          {
            pesoAtual: Number(p.peso),
            jejumAtual: p.em_jejum === true,
            pesoAnterior: Number(prev.peso),
            jejumAnterior: prev.em_jejum === true,
            dataAtual: p.data_pesagem,
            dataAnterior: prev.data_pesagem,
          },
          quebraJejumPct
        );
        const gmdVal = par.gmd;
        if (gmdVal !== null) {
          gmdText = ` | GMD: ${decimal(gmdVal, 2)} kg/dia${par.ajustado ? ' (ajustado: jejum)' : ''}`;
          const level = gmdLevel(gmdVal);
          status = level === 'high' ? 'success' : level === 'medium' ? 'info' : 'warning';
        }
      }

      return {
        id: p.id,
        date: p.data_pesagem,
        title: `Pesagem: ${decimal(p.peso, 1)} kg`,
        subtitle: `${p.observacao || 'Pesagem de rotina'}${
          p.tipo && p.tipo !== 'ROTINA'
            ? ` | ${TIPOS_PESAGEM.find((t) => t.value === p.tipo)?.label ?? p.tipo}`
            : ''
        }${p.em_jejum ? ' | em jejum' : ''}${gmdText}`,
        value: `${decimal(p.peso, 1)} kg`,
        status,
      };
    });
  }, [rawHistoryItems, quebraJejumPct]);

  // ── Filtros enviados ao SERVIDOR (antes da paginação) ─────────────────────
  const reportFilters = useMemo(
    () => ({
      search: debouncedSearch,
      loteId: selectedLotId,
      minWeight: filterValues.minWeight,
      maxWeight: filterValues.maxWeight,
      dateStart: filterValues.dateStart,
      dateEnd: filterValues.dateEnd,
      daysSinceLastWeighing: filterValues.daysSinceLastWeighing,
    }),
    [debouncedSearch, selectedLotId, filterValues]
  );
  const filtersKey = JSON.stringify(reportFilters);
  useEffect(() => {
    // Mudou o filtro: volta para a 1ª página.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setPage(1);
  }, [filtersKey]);

  const activeFilterCount =
    (debouncedSearch ? 1 : 0) +
    (selectedLotId !== 'all' ? 1 : 0) +
    (filterValues.minWeight > 0 ? 1 : 0) +
    (filterValues.maxWeight < 1000 ? 1 : 0) +
    (filterValues.dateStart || filterValues.dateEnd ? 1 : 0) +
    (filterValues.performanceLevel !== 'all' ? 1 : 0) +
    (filterValues.daysSinceLastWeighing > 0 ? 1 : 0);

  const clearAllFilters = () => {
    setSearchTerm('');
    setDebouncedSearch('');
    setSelectedLotId('all');
    setFilterValues(EMPTY_FILTERS);
  };

  const {
    data: rawWeighings,
    stats,
    loading,
    error,
    totalCount,
    refresh,
  } = useReportData('pesagens', { page, pageSize, filters: reportFilters });
  const weighings = (rawWeighings || []) as unknown as WeightRecord[];

  // Sem nenhuma pesagem, "Peso médio por animal" não pode dizer "N animais pesados": o
  // servidor conta animais com peso_atual > 0 (que pode vir só do peso de cadastro).
  const statsExibidos = React.useMemo(() => {
    // consulta que falhou também vem com "---": não é fazenda sem pesagem
    if (error || !stats || stats.length === 0) {
      return stats;
    }
    // "Peso Total Rebanho" é do rebanho todo (não muda com o filtro). O 1º card conta as pesagens
    // JÁ FILTRADAS: pesquisar um brinco inexistente zerava os KPIs e dizia "sem pesagens".
    const semPesagens =
      String((stats.find((s: any) => s?.label === 'Peso Total Rebanho') as any)?.value ?? '') ===
      '---';
    if (!semPesagens) {
      return stats;
    }
    return stats.map((s: any) =>
      s?.label === 'Peso Médio por Animal' || s?.label === 'Peso Total Rebanho'
        ? {
            ...s,
            value: '---',
            change: 'Sem pesagens registradas',
            subtitle: 'Registre a primeira pesagem',
          }
        : s
    );
  }, [stats, error]);

  /** Entrada do animal na fazenda (compra ou cadastro) — mesma regra do gatilho do servidor. */
  const buscarEntradaAnimal = async (
    animalId: string,
    ignorarPesagemId?: string
  ): Promise<string | null> => {
    const { data: a } = await supabase
      .from('animais')
      .select('created_at, lote_compra_id, data_entrada')
      .eq('id', animalId)
      .eq('tenant_id', activeTenantId)
      .maybeSingle();
    if (!a) {
      return null;
    }
    let entrada: string | null = a.created_at
      ? new Date(new Date(a.created_at).getTime() - new Date().getTimezoneOffset() * 60000)
          .toISOString()
          .split('T')[0]
      : null;
    // Data de entrada informada (PCT-20/REB-05) vale mais que o dia do cadastro
    if (a.data_entrada) {
      entrada = String(a.data_entrada).split('T')[0];
    }
    if (a.lote_compra_id) {
      const { data: lc } = await supabase
        .from('lotes_compra')
        .select('data_compra')
        .eq('id', a.lote_compra_id)
        .eq('tenant_id', activeTenantId)
        .maybeSingle();
      const compra = lc?.data_compra ? String(lc.data_compra).split('T')[0] : null;
      if (compra && (!a.data_entrada || compra < entrada!)) {
        entrada = compra;
      }
    }
    let q = supabase
      .from('pesagens')
      .select('data_pesagem')
      .eq('tenant_id', activeTenantId)
      .eq('animal_id', animalId)
      .is('deleted_at', null)
      .order('data_pesagem', { ascending: true })
      .limit(1);
    if (ignorarPesagemId) {
      q = q.neq('id', ignorarPesagemId);
    }
    const { data: primeira } = await q;
    const primeiraData = primeira?.[0]?.data_pesagem
      ? String(primeira[0].data_pesagem).split('T')[0]
      : null;
    if (primeiraData && (!entrada || primeiraData < entrada)) {
      entrada = primeiraData;
    }
    return entrada;
  };

  const handleOpenHistory = (weighing: any) => {
    const animalId = weighing.animal_id;
    const brinco = weighing.animais?.brinco || 'N/A';
    setSelectedAnimalBrinco(brinco);
    setSelectedAnimalId(animalId);
    setIsHistoryModalOpen(true);
  };

  const handleOpenCreate = () => {
    setSelectedWeight(null);
    setIsModalOpen(true);
  };

  const handleOpenEdit = (w: any) => {
    setSelectedWeight(w);
    setIsModalOpen(true);
  };

  // Sem atualização otimista: com filtros no servidor e GMD recalculado a cada
  // gravação, uma linha "fake" na lista só mostrava dado errado até o refetch.
  const invalidatePesagens = () => {
    queryClient.invalidateQueries({ queryKey: ['report', 'pesagens'] });
    queryClient.invalidateQueries({ queryKey: ['lot-performance'] });
    queryClient.invalidateQueries({ queryKey: ['pesagens', 'history'] });
  };

  const saveWeightMutation = useMutation({
    mutationFn: async ({ payload, id }: { payload: Record<string, unknown>; id?: string }) => {
      if (id) {
        const { data, error: updErr } = await supabase
          .from('pesagens')
          .update(payload)
          .eq('id', id)
          .eq('tenant_id', activeTenantId)
          .select();
        if (updErr) {
          throw updErr;
        }
        if (!data || data.length === 0) {
          throw new Error('Pesagem não encontrada ou sem permissão para alterar.');
        }
        return { data: data[0], isEdit: true, id };
      }
      // Mesmo caminho do curral: sem sinal fica guardada no aparelho e sobe sozinha.
      const destino = await salvarPesagens([payload as never]);
      return { data: undefined, isEdit: false, naFila: destino === 'queued' };
    },
    onError: (err: any) => {
      toast.error(`❌ Erro ao salvar pesagem: ${friendlyWeightError(err)}`);
    },
    onSettled: invalidatePesagens,
  });

  const deleteWeightMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error: delErr } = await supabase.rpc('rpc_soft_delete_pesagem', {
        p_id: id,
        p_tenant_id: activeTenantId,
      });
      if (delErr) {
        throw delErr;
      }
      return id;
    },
    onSuccess: () => toast.success('Pesagem excluída. O GMD das demais foi recalculado.'),
    onError: (err: any) => {
      toast.error(`❌ Erro ao excluir pesagem: ${friendlyWeightError(err)}`);
    },
    onSettled: invalidatePesagens,
  });

  // IMPORTANTE: este handler propaga a falha (não engole). O WeightForm só fecha o
  // painel e apaga o rascunho quando a promessa RESOLVE; se rejeitar, o usuário
  // mantém o que digitou.
  const handleSubmit = async (formData: any) => {
    const payload: Record<string, unknown> = {
      animal_id: formData.animal_id,
      peso: parseFloat(formData.peso),
      data_pesagem: formData.data_pesagem,
      observacao: formData.observacao ? String(formData.observacao).trim() : null,
      // REB-34: tipo e condição da pesagem (a origem MANUAL só entra na criação)
      tipo: formData.tipo || 'ROTINA',
      em_jejum: !!formData.em_jejum,
    };

    // "Substituir" (pesagem duplicada no dia) chega como _replaceId => é uma ATUALIZAÇÃO
    const editId: string | undefined = formData._replaceId ?? selectedWeight?.id;

    // ECC só é enviado quando informado (ou para limpar um valor existente na edição)
    if (formData.ecc != null && Number(formData.ecc) > 0) {
      payload.ecc = Number(formData.ecc);
    } else if (editId && selectedWeight?.ecc != null) {
      payload.ecc = null;
    }

    // Mesmas regras do servidor (gatilho de pesagens): sem data futura e sem data anterior
    // à entrada do animal. Falhar aqui devolve a mensagem clara ao formulário.
    const dia = String(formData.data_pesagem || '');
    const hojeIso = hojeBrasilia();
    if (dia && dia > hojeIso) {
      toast.error('❌ Data da pesagem no futuro. Informe hoje ou uma data passada.');
      throw new Error('Data da pesagem no futuro.');
    }
    if (dia && formData.animal_id && !semSinalAgora()) {
      const entrada = await buscarEntradaAnimal(formData.animal_id, editId);
      if (entrada && dia < entrada) {
        const msgData = `Data da pesagem (${parseLocalDate(dia)?.toLocaleDateString('pt-BR') ?? dia}) é anterior à entrada do animal na fazenda (${parseLocalDate(entrada)?.toLocaleDateString('pt-BR') ?? entrada}).`;
        toast.error(`❌ ${msgData}`);
        throw new Error(msgData);
      }
    }

    const r = await saveWeightMutation.mutateAsync(
      editId
        ? { payload, id: editId }
        : { payload: { ...payload, origem: 'MANUAL', ...insertPayload } }
    );
    if ('naFila' in r && r.naFila) {
      toast('Sem sinal: pesagem guardada neste aparelho. Ela sobe sozinha quando o sinal voltar.', {
        icon: '📵',
        duration: 7000,
      });
      return;
    }
    toast.success(editId ? 'Pesagem atualizada.' : 'Pesagem registrada.');
  };

  const handleDelete = async (item: any) => {
    const brinco = item.animais?.brinco ? `#${item.animais.brinco}` : 'este animal';
    const dataTxt = parseLocalDate(item.data_pesagem)?.toLocaleDateString('pt-BR') ?? '—';
    const isConfirmed = await confirm({
      title: 'Excluir pesagem',
      description: `Excluir a pesagem de ${brinco} em ${dataTxt} (${decimal(item.peso, 1)} kg)? O GMD e o peso atual do animal serão recalculados.`,
      confirmText: 'Excluir',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!isConfirmed) {
      return;
    }
    try {
      await deleteWeightMutation.mutateAsync(item.id);
    } catch {
      // Tratado em onError
    }
  };

  // Filtro de nível de GMD: o GMD é calculado após a busca, então refina a página exibida
  const matchesPerformance = (w: WeightRecord) => {
    const level = filterValues.performanceLevel;
    if (level === 'all') {
      return true;
    }
    const g = w.gmd;
    if (g === null || g === undefined) {
      return false;
    }
    return gmdLevel(Number(g)) === level;
  };

  const filteredWeighings = useMemo(
    () => weighings.filter(matchesPerformance),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [weighings, filterValues.performanceLevel]
  );

  // Exporta TODOS os registros do filtro atual (não só os 12 da página)
  const handleExport = async (format: 'csv' | 'excel' | 'pdf') => {
    setExportOpen(false);
    if (!activeTenantId || exporting) {
      return;
    }
    setExporting(true);
    const toastId = toast.loading('Preparando exportação…');
    try {
      const all: any[] = [];
      const size = 500;
      for (let p = 1; p <= 40; p++) {
        const res: any = await pesagensHandler(activeTenantId, activeFarmId || undefined, p, size, {
          ...reportFilters,
          especieId,
        });
        const chunkRows: any[] = res.data || [];
        all.push(...chunkRows);
        if (chunkRows.length < size || all.length >= (res.totalCount || 0)) {
          break;
        }
      }
      const rows = all.filter(matchesPerformance);
      if (rows.length === 0) {
        toast.error('Nada para exportar com os filtros atuais.', { id: toastId });
        return;
      }
      const exportData = rows.map((item) => ({
        Brinco: item.animais?.brinco || 'N/A',
        Data: parseLocalDate(item.data_pesagem)?.toLocaleDateString('pt-BR') ?? '',
        'Peso (kg)': Number(Number(item.peso).toFixed(1)),
        'Peso anterior (kg)':
          item.peso_anterior != null ? Number(item.peso_anterior.toFixed(1)) : '',
        'Data anterior': item.data_anterior
          ? (parseLocalDate(item.data_anterior)?.toLocaleDateString('pt-BR') ?? '')
          : '',
        'GMD (kg/dia)': item.gmd != null ? Number(Number(item.gmd).toFixed(3)) : '',
        'GMD ajustado (jejum)': item.gmd_ajustado ? 'Sim' : '',
        Tipo: TIPOS_PESAGEM.find((t) => t.value === item.tipo)?.label ?? '',
        'Em jejum': item.em_jejum ? 'Sim' : '',
        Observação: item.observacao || '',
      }));
      if (format === 'csv') {
        exportToCSV(exportData, 'log_pesagens');
      } else if (format === 'excel') {
        exportToExcel(exportData, 'log_pesagens');
      } else {
        exportToPDF(exportData, 'log_pesagens', 'Relatório de Pesagens');
      }
      toast.success(
        `${quantos(exportData.length, 'registro exportado', 'registros exportados')}.`,
        { id: toastId }
      );
    } catch (err: any) {
      toast.error(`Erro ao exportar: ${err?.message || 'falha desconhecida'}`, { id: toastId });
    } finally {
      setExporting(false);
    }
  };

  // Data segura (sem deslocamento UTC→local) + alerta para datas biologicamente impossíveis
  const formatDate = (raw?: string) => {
    if (!raw) {
      return 'N/A';
    }
    const d = parseLocalDate(raw);
    if (!d) {
      return 'Data inválida';
    }
    const year = d.getFullYear();
    const isAnomaly = year < 2000 || year > new Date().getFullYear() + 1;
    const formatted = d.toLocaleDateString('pt-BR');
    return isAnomaly ? `⚠ ${formatted}` : formatted;
  };

  const columns = useMemo(
    () => [
      {
        header: 'Animal / Brinco',
        accessor: (item: any) => (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
            <span className="main-text" style={{ fontWeight: 800, color: 'hsl(var(--text-main))' }}>
              #{item.animais?.brinco || 'N/A'}
            </span>
            <span
              className="sub-meta"
              style={{ color: 'hsl(var(--text-muted))', fontSize: '10px', fontWeight: 600 }}
            >
              {item.animais?.raca ||
                `ID: ${item.animal_id?.slice(0, 8).toUpperCase() || item.id?.slice(0, 8).toUpperCase()}`}
            </span>
          </div>
        ),
        align: 'left' as const,
      },
      {
        header: 'Data da Pesagem',
        accessor: (item: any) => {
          const label = formatDate(item.data_pesagem);
          const isAnomaly = label.startsWith('⚠');
          return (
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                gap: '6px',
                fontWeight: 600,
                fontSize: '12px',
                color: isAnomaly ? 'hsl(38 92% 50%)' : 'hsl(var(--text-muted))',
              }}
            >
              <Calendar size={14} />
              <span
                title={
                  isAnomaly ? 'Data possivelmente incorreta — verifique o registro' : undefined
                }
              >
                {label}
              </span>
            </div>
          );
        },
        align: 'center' as const,
      },
      {
        header: 'Peso',
        accessor: (item: any) => {
          const delta =
            item.peso_anterior != null ? Number(item.peso) - Number(item.peso_anterior) : null;
          return (
            <div
              style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '2px' }}
            >
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '6px',
                  color: 'hsl(var(--text-main))',
                  fontWeight: 800,
                }}
              >
                <Scale size={14} color="hsl(var(--brand))" />
                <span>{decimal(item.peso, 1)} kg</span>
              </div>
              {delta !== null && (
                <span
                  style={{
                    fontSize: '10px',
                    fontWeight: 700,
                    color: delta >= 0 ? 'hsl(142 71% 45%)' : 'hsl(0 84% 60%)',
                  }}
                  title={`Pesagem anterior: ${decimal(item.peso_anterior, 1)} kg em ${formatDate(item.data_anterior)}`}
                >
                  {delta >= 0 ? '+' : ''}
                  {decimal(delta, 1)} kg
                </span>
              )}
            </div>
          );
        },
        align: 'center' as const,
      },
      {
        header: 'GMD (vs. anterior)',
        accessor: (item: any) => {
          const gmd = item.gmd as number | null | undefined;
          const hasGmd = gmd !== null && gmd !== undefined;
          const level = hasGmd ? gmdLevel(gmd) : null;
          const color = !hasGmd
            ? 'hsl(var(--text-muted))'
            : level === 'high'
              ? 'hsl(142 71% 45%)'
              : level === 'medium'
                ? 'hsl(38 92% 50%)'
                : 'hsl(0 84% 60%)';
          return (
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                gap: '6px',
              }}
              title={
                hasGmd
                  ? `Calculado contra a pesagem anterior de ${formatDate(item.data_anterior)} (${decimal(item.peso_anterior, 1)} kg)`
                  : 'Sem pesagem anterior em dia diferente — o GMD precisa de pelo menos 2 pesagens. Registre a pesagem de entrada do animal.'
              }
            >
              <TrendingUp size={14} color={color} />
              <span style={{ fontWeight: 800, color }}>
                {hasGmd ? `${decimal(gmd, 2)} kg/dia` : '—'}
              </span>
            </div>
          );
        },
        align: 'center' as const,
      },
      {
        header: 'Projeção Abate',
        accessor: (item: any) => {
          const peso = Number(item.peso);
          // Mesma meta da lista de animais e do dossiê (Configurações, por sexo e raça)
          const targetWeight = metaAbateKg(
            item.animais?.raca,
            item.animais?.sexo,
            pesoBoiGordo,
            item.animais?.especie_id
          );
          if (item.animais && !elegivelAbate(item.animais)) {
            return <div style={{ textAlign: 'center' }}>—</div>;
          }
          const days = projectDaysToTarget(peso, targetWeight, item.gmd);
          const title = `Meta de abate: ${quantia(targetWeight)} kg${item.animais?.raca ? ` (${item.animais.raca})` : ' (raça não informada — padrão)'}`;

          if (days === 0) {
            return (
              <div style={{ display: 'flex', justifyContent: 'center' }}>
                <span className="status-pill success" title={title}>
                  Pronto ✓
                </span>
              </div>
            );
          }
          if (days === null) {
            return (
              <div style={{ display: 'flex', justifyContent: 'center' }}>
                <span
                  className="status-pill stopped"
                  title={`${title}. Sem GMD positivo para projetar.`}
                >
                  Sem GMD
                </span>
              </div>
            );
          }
          return (
            <div style={{ display: 'flex', justifyContent: 'center' }}>
              <span className={`status-pill ${days <= 30 ? 'warning' : 'active'}`} title={title}>
                ~{quantos(days, 'dia', 'dias')}
              </span>
            </div>
          );
        },
        align: 'center' as const,
      },
      {
        header: 'Observação',
        accessor: (item: any) => (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '2px',
              textAlign: 'left',
              maxWidth: '150px',
            }}
          >
            <span
              style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', fontWeight: 500 }}
              className="truncate"
              title={item.observacao || undefined}
            >
              {item.observacao || '—'}
            </span>
          </div>
        ),
        align: 'left' as const,
      },
    ],
    []
  );

  return (
    <div className="weight-mgmt-page animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Rebanho', href: '/rebanho/dashboard' }, { label: 'Pesagens & GMD' }]}
          />
          <h1 className="page-title">Pesagens & GMD</h1>
          <p className="page-subtitle">
            Monitoramento de ganho de peso individual e performance do lote em tempo real.
          </p>
        </div>
        <div className="page-actions">
          <button
            className={`icon-btn-secondary ${scaleState.status === 'CONNECTED' ? 'active' : ''}`}
            title={
              scaleState.status === 'CONNECTED'
                ? `Balança ${scaleState.brand} conectada`
                : 'Configurar Balança'
            }
            aria-label="Configurar balança"
            onClick={() => setIsScaleModalOpen(true)}
          >
            <Wifi size={20} />
          </button>
          {can('bovinocultura_pesagem', 'write') && (
            <>
              <button
                className="glass-btn secondary"
                style={{
                  borderColor: 'hsl(var(--brand) / 0.3)',
                  color: 'hsl(var(--brand))',
                  fontWeight: 800,
                  background: 'hsl(var(--brand) / 0.08)',
                }}
                onClick={() => setIsBatchModalOpen(true)}
              >
                <Layers size={18} />
                Pesagem em massa
              </button>
              <button className="primary-btn" onClick={handleOpenCreate}>
                <Plus size={18} />
                Novo registro
              </button>
            </>
          )}
        </div>
      </header>
      <SeletorDeCriacao />

      <DicaDePrimeiraVisita tela="pesagem">
        Para um lote inteiro use “Pesagem em massa”. O ganho por dia aparece a partir da segunda
        pesagem do animal.
      </DicaDePrimeiraVisita>

      <div className="next-gen-kpi-grid">
        {loading
          ? Array(4)
              .fill(0)
              .map((_, i) => <KPISkeleton key={i} />)
          : statsExibidos?.map((stat: any, idx: number) => <TauzeStatCard key={idx} {...stat} />)}
      </div>

      <div className="tauze-controls-row">
        <div className="tauze-tab-group">
          <button
            className={`tauze-tab-item ${activeTab === 'RECENT' ? 'active' : ''}`}
            onClick={() => setActiveTab('RECENT')}
          >
            Últimas Pesagens
          </button>
          <button
            className={`tauze-tab-item ${activeTab === 'PERFORMANCE' ? 'active' : ''}`}
            onClick={() => setActiveTab('PERFORMANCE')}
          >
            Performance do Lote
          </button>
        </div>

        {/* Seletor de Lote Avançado */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '8px',
            background: 'hsl(var(--bg-card))',
            border: '1.5px solid hsl(var(--border) / 0.5)',
            borderRadius: '12px',
            padding: '6px 14px',
            minWidth: '180px',
          }}
        >
          <Layers size={16} style={{ color: 'hsl(var(--brand))' }} />
          <select
            value={selectedLotId}
            onChange={(e) => setSelectedLotId(e.target.value)}
            aria-label="Filtrar por lote"
            style={{
              background: 'transparent',
              border: 'none',
              color: 'hsl(var(--text-main))',
              fontSize: '13px',
              fontWeight: 700,
              outline: 'none',
              width: '100%',
              cursor: 'pointer',
            }}
          >
            <option
              value="all"
              style={{ background: 'hsl(var(--bg-card))', color: 'hsl(var(--text-main))' }}
            >
              Todos os Lotes
            </option>
            {lots.map((l: any) => (
              <option
                key={l.id}
                value={l.id}
                style={{ background: 'hsl(var(--bg-card))', color: 'hsl(var(--text-main))' }}
              >
                {l.nome}
              </option>
            ))}
          </select>
        </div>

        {activeTab === 'RECENT' && (
          <div className="tauze-search-wrapper">
            <Search size={18} className="s-icon" />
            <input
              type="text"
              className="tauze-search-input"
              placeholder="Pesquisar por brinco..."
              aria-label="Pesquisar por brinco"
              value={searchTerm}
              onChange={(e) => setSearchTerm(e.target.value)}
            />
          </div>
        )}

        <div className="tauze-filter-group">
          {activeTab === 'RECENT' && (
            <button
              className={`icon-btn-secondary ${showAdvancedFilters || activeFilterCount > 0 ? 'active' : ''}`}
              title={
                activeFilterCount > 0
                  ? `Filtros avançados (${quantos(activeFilterCount, 'ativo', 'ativos')})`
                  : 'Filtros Avançados'
              }
              aria-label="Filtros avançados"
              onClick={() => setShowAdvancedFilters(!showAdvancedFilters)}
              style={{ position: 'relative' }}
            >
              <Filter size={20} />
              {activeFilterCount > 0 && (
                <span
                  style={{
                    position: 'absolute',
                    top: '-4px',
                    right: '-4px',
                    minWidth: '16px',
                    height: '16px',
                    borderRadius: '8px',
                    background: 'hsl(var(--brand))',
                    color: '#fff',
                    fontSize: '10px',
                    fontWeight: 800,
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                  }}
                >
                  {activeFilterCount}
                </span>
              )}
            </button>
          )}
          {activeTab === 'RECENT' && (
            <div className="export-dropdown-container" ref={exportRef}>
              <button
                className="icon-btn-secondary"
                title="Exportar (todos os registros do filtro atual)"
                aria-label="Exportar"
                aria-haspopup="menu"
                aria-expanded={exportOpen}
                disabled={exporting}
                onClick={() => setExportOpen((v) => !v)}
              >
                <FileText size={20} />
              </button>
              <div
                id="export-menu-weight"
                className={`export-menu ${exportOpen ? 'active' : ''}`}
                role="menu"
              >
                <button role="menuitem" onClick={() => handleExport('csv')}>
                  Planilha CSV (.csv)
                </button>
                <button role="menuitem" onClick={() => handleExport('excel')}>
                  Excel (.xlsx)
                </button>
                <button role="menuitem" onClick={() => handleExport('pdf')}>
                  PDF
                </button>
              </div>
            </div>
          )}
        </div>
      </div>

      {activeTab === 'RECENT' && activeFilterCount > 0 && (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '10px',
            margin: '-4px 0 12px',
            fontSize: '12px',
            color: 'hsl(var(--text-muted))',
          }}
        >
          <span>
            {activeFilterCount} filtro{activeFilterCount !== 1 ? 's' : ''} ativo
            {activeFilterCount !== 1 ? 's' : ''}
            {filterValues.performanceLevel !== 'all'
              ? ' (o de GMD vale só para a página exibida)'
              : ''}
          </span>
          {filterValues.performanceLevel !== 'all' && (
            <span
              role="status"
              data-testid="aviso-filtro-gmd"
              style={{
                color: '#b45309',
                background: 'hsl(38 92% 50% / 0.12)',
                borderRadius: '6px',
                padding: '2px 8px',
                fontWeight: 700,
              }}
            >
              Filtro de GMD aplicado só nesta página: {filteredWeighings.length} de{' '}
              {quantos(weighings.length, 'pesagem exibida', 'pesagens exibidas')} (página {page}). O
              total e a paginação contam todas; a exportação respeita o filtro em todas as páginas.
            </span>
          )}
          <button
            onClick={clearAllFilters}
            style={{
              background: 'none',
              border: 'none',
              cursor: 'pointer',
              color: 'hsl(var(--brand))',
              fontWeight: 700,
              display: 'inline-flex',
              alignItems: 'center',
              gap: '4px',
              fontSize: '12px',
            }}
          >
            <X size={12} /> Limpar filtros
          </button>
        </div>
      )}

      {activeTab === 'RECENT' && (
        <WeightFilterModal
          isOpen={showAdvancedFilters}
          onClose={() => setShowAdvancedFilters(false)}
          filters={filterValues}
          setFilters={setFilterValues}
        />
      )}

      {activeTab === 'RECENT' && error && !loading && (
        <div
          role="alert"
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '12px',
            padding: '14px 18px',
            marginBottom: '12px',
            borderRadius: '14px',
            border: '1px solid hsl(0 84% 60% / 0.4)',
            background: 'hsl(0 84% 60% / 0.06)',
            color: 'hsl(var(--text-main))',
            fontSize: '13px',
          }}
        >
          <AlertTriangle size={18} style={{ color: 'hsl(0 84% 60%)', flexShrink: 0 }} />
          <span style={{ flex: 1 }}>Não foi possível carregar as pesagens. {String(error)}</span>
          <button className="glass-btn secondary" onClick={() => refresh()}>
            <RefreshCw size={14} /> Tentar novamente
          </button>
        </div>
      )}

      <div className="management-content">
        {activeTab === 'PERFORMANCE' ? (
          <LotPerformanceView
            tenantId={activeTenantId || ''}
            lotId={selectedLotId}
            especieId={(lots as any[]).find((l) => l.id === selectedLotId)?.especie_id}
            fazendaId={activeFarmId}
          />
        ) : (
          <ModernTable
            emptyState={
              activeFilterCount > 0 ? (
                <EmptyState
                  title="Nenhuma pesagem encontrada"
                  description="Nenhum registro corresponde aos filtros aplicados. Ajuste ou limpe os filtros para ver mais resultados."
                  actionLabel="Limpar filtros"
                  onAction={clearAllFilters}
                  icon={Search}
                />
              ) : (
                <EmptyState
                  title="Nenhuma pesagem registrada"
                  description="Ainda não há pesagens lançadas para esta unidade. Inicie o controle de GMD registrando a primeira pesagem do lote."
                  actionLabel={can('bovinocultura_pesagem', 'write') ? 'Nova Pesagem' : undefined}
                  onAction={can('bovinocultura_pesagem', 'write') ? handleOpenCreate : undefined}
                  icon={Scale}
                />
              )
            }
            data={filteredWeighings}
            columns={columns}
            loading={loading}
            hideHeader={true}
            totalCount={totalCount}
            currentPage={page}
            onPageChange={setPage}
            itemsPerPage={pageSize}
            searchPlaceholder="Pesquisar por brinco..."
            actions={(item) => (
              <div className="modern-actions">
                <button
                  className="action-dot info"
                  title="Histórico"
                  aria-label="Histórico de pesagens do animal"
                  onClick={() => handleOpenHistory(item)}
                >
                  <History size={18} />
                </button>
                {can('bovinocultura_pesagem', 'write') && (
                  <button
                    className="action-dot edit"
                    onClick={() => handleOpenEdit(item)}
                    title="Editar"
                    aria-label="Editar pesagem"
                  >
                    <Edit3 size={18} />
                  </button>
                )}
                {can('bovinocultura_pesagem', 'delete') && (
                  <button
                    className="action-dot delete"
                    onClick={() => handleDelete(item)}
                    title="Excluir"
                    aria-label="Excluir pesagem"
                  >
                    <Trash2 size={18} />
                  </button>
                )}
              </div>
            )}
          />
        )}
      </div>

      <WeightForm
        isOpen={isModalOpen}
        onClose={() => setIsModalOpen(false)}
        onSubmit={handleSubmit}
        initialData={selectedWeight}
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={() => {
          setIsHistoryModalOpen(false);
          setSelectedAnimalId(null);
        }}
        title={`Histórico de Peso - Brinco #${selectedAnimalBrinco}`}
        subtitle="Evolução de pesagens e ganho médio diário (GMD) cronológico"
        items={historyItems}
        loading={historyLoading}
      />

      <ScaleConfigModal isOpen={isScaleModalOpen} onClose={() => setIsScaleModalOpen(false)} />

      <BatchWeightModal
        isOpen={isBatchModalOpen}
        onClose={() => setIsBatchModalOpen(false)}
        onSaveSuccess={() => {
          invalidatePesagens();
          refresh();
        }}
      />
    </div>
  );
};
