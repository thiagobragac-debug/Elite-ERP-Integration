import { decimal, quantia } from '../../utils/format';
import { lerComSinal } from '../../lib/conexao';
import { concordar } from '../../lib/concordar';
import { showValidationAlert } from '../../utils/validationAlert';
import React, { useState, useEffect, useMemo, useRef, useCallback } from 'react';
import {
  ArrowRightLeft,
  Trees,
  Search,
  CheckCircle2,
  Users,
  Calendar,
  FileText,
  Weight,
  Filter,
  X,
  AlertTriangle,
  Activity,
  ChevronDown,
  Save,
  XCircle,
  Info,
  Ban,
  Ruler,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import { useTenant } from '../../contexts/TenantContext';
import { useAuth } from '../../contexts/AuthContext';
import { useConfirm } from '../../contexts/ConfirmContext';
import toast from 'react-hot-toast';
import { SearchableSelect } from './SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';
import { fetchAllRows } from '../../utils/supabasePaging';
import { cacheGet, cacheSet } from '../../lib/offlineCache';
import { chaveListaCampo, copiaMaisRecente, listaComCache } from '../../lib/listaComCache';
import { CHAVES_CAMPO } from '../../lib/modoCampo';
import {
  erroDeRede,
  guardarNoAparelho,
  type MoverPastoAnimaisPayload,
  type MoverPastoLotePayload,
} from '../../lib/offlineJobHandlers';
import { numeroDoCampo } from './PastureManejoForm';
import { STATUS_OCUPA_PASTO, atualizarStatusPasto, fetchLotacaoPorPasto } from './pastureOccupancy';
import {
  MOTIVOS_REMANEJAMENTO,
  carenciaDoPasto,
  pressaoNivel,
  PASTURE_STATUS,
  normalizePastureStatus,
  CAPACIDADE_UA_HA_PADRAO,
  CAPACIDADE_UA_HA_PADRAO_TXT,
  capacidadeTotalUA,
} from '../../constants/livestock';
import { uaFromPeso } from '../../constants/especies';
import { hojeBrasilia } from '../../utils/date';
import { calcAge } from '../../utils/animalUtils';

/** O banco guarda sexo como 'M'/'F'; aceita também 'MACHO'/'FEMEA' de registros antigos. */
const isMacho = (sexo?: string | null) => (sexo || '').trim().toUpperCase().startsWith('M');
const isFemea = (sexo?: string | null) => (sexo || '').trim().toUpperCase().startsWith('F');

// ─── Helpers ─────────────────────────────────────────────────────────────────

interface PastureCapacity {
  current: number;
  max: number;
  area: number;
  capacidadeInformada: boolean; // flag: false = usou fallback estimado
}

// ─── PastureSearch ────────────────────────────────────────────────────────────
function PastureSearch({
  items,
  value,
  onChange,
  placeholder,
  label,
  exclude,
}: {
  items: any[];
  value: string;
  onChange: (id: string, name: string) => void;
  placeholder: string;
  label: React.ReactNode;
  exclude?: string;
}) {
  const [query, setQuery] = useState('');
  const [open, setOpen] = useState(false);
  const ref = useRef<HTMLDivElement>(null);

  const available = exclude ? items.filter((i) => i.id !== exclude) : items;
  const selected = available.find((i) => i.id === value);
  const filtered = query
    ? available.filter((i) => (i.nome || '').toLowerCase().includes(query.toLowerCase()))
    : available;

  useEffect(() => {
    const handler = (e: MouseEvent) => {
      if (ref.current && !ref.current.contains(e.target as Node)) {
        setOpen(false);
      }
    };
    document.addEventListener('mousedown', handler);
    return () => document.removeEventListener('mousedown', handler);
  }, []);

  const handleSelect = (item: any) => {
    onChange(item.id, item.nome);
    setQuery('');
    setOpen(false);
  };
  const handleClear = (e: React.MouseEvent) => {
    e.stopPropagation();
    onChange('', '');
    setQuery('');
    setOpen(false);
  };

  return (
    <div
      ref={ref}
      style={{ position: 'relative', display: 'flex', flexDirection: 'column', gap: '8px' }}
    >
      <label className="tauze-label">{label}</label>
      <div
        onClick={() => setOpen((o) => !o)}
        className={`tauze-input ${open ? 'focus' : ''}`}
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: '8px',
          cursor: 'pointer',
          padding: '0 16px',
          outline: open ? 'none' : '',
          borderColor: open ? 'hsl(var(--brand))' : '',
          boxShadow: open ? '0 0 0 4px hsl(var(--brand) / 0.1)' : '',
        }}
      >
        <Trees size={14} style={{ color: 'hsl(var(--brand))', flexShrink: 0 }} />
        {open ? (
          <input
            autoFocus
            value={query}
            onChange={(e) => {
              e.stopPropagation();
              setQuery(e.target.value);
            }}
            onClick={(e) => e.stopPropagation()}
            placeholder={placeholder}
            style={{
              flex: 1,
              border: 'none',
              outline: 'none',
              fontSize: '14px',
              fontWeight: 600,
              background: 'transparent',
              color: 'hsl(var(--text-main))',
              height: '100%',
            }}
          />
        ) : (
          <span
            style={{
              flex: 1,
              fontSize: '14px',
              color: selected ? 'hsl(var(--text-main))' : 'hsl(var(--text-muted))',
              fontWeight: selected ? 600 : 500,
              whiteSpace: 'nowrap',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
            }}
          >
            {selected ? selected.nome : placeholder}
          </span>
        )}
        {value ? (
          <button
            type="button"
            onClick={handleClear}
            style={{
              background: 'none',
              border: 'none',
              cursor: 'pointer',
              color: 'hsl(var(--text-muted))',
              display: 'flex',
              padding: '0 2px',
              flexShrink: 0,
            }}
          >
            <X size={14} />
          </button>
        ) : (
          <ChevronDown size={14} style={{ color: 'hsl(var(--text-muted))', flexShrink: 0 }} />
        )}
      </div>
      {open && (
        <div
          style={{
            position: 'absolute',
            top: 'calc(100% + 4px)',
            left: 0,
            right: 0,
            zIndex: 1000,
            background: 'hsl(var(--bg-card))',
            border: '1.5px solid hsl(var(--brand))',
            borderRadius: '10px',
            boxShadow: '0 8px 32px rgba(0,0,0,0.15)',
            maxHeight: '220px',
            overflowY: 'auto',
          }}
        >
          {filtered.length === 0 ? (
            <div
              style={{
                padding: '16px',
                textAlign: 'center',
                fontSize: '12px',
                color: 'hsl(var(--text-muted))',
              }}
            >
              Nenhum resultado
            </div>
          ) : (
            filtered.map((item) => (
              <div
                key={item.id}
                onClick={() => handleSelect(item)}
                style={{
                  padding: '10px 12px',
                  cursor: 'pointer',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  background: item.id === value ? 'hsl(var(--brand) / 0.08)' : 'transparent',
                  borderBottom: '1px solid hsl(var(--border) / 0.5)',
                  transition: 'background 0.1s',
                }}
                onMouseEnter={(e) =>
                  (e.currentTarget.style.background = 'hsl(var(--brand) / 0.06)')
                }
                onMouseLeave={(e) =>
                  (e.currentTarget.style.background =
                    item.id === value ? 'hsl(var(--brand) / 0.08)' : 'transparent')
                }
              >
                <div style={{ display: 'flex', alignItems: 'center', gap: '8px', minWidth: 0 }}>
                  <Trees size={12} style={{ color: 'hsl(var(--brand))', flexShrink: 0 }} />
                  <div style={{ minWidth: 0 }}>
                    <div
                      style={{
                        fontSize: '13px',
                        fontWeight: 700,
                        color: 'hsl(var(--text-main))',
                        whiteSpace: 'nowrap',
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                      }}
                    >
                      {item.nome}
                    </div>
                    {item.area && (
                      <div style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                        {quantia(item.area)} ha
                      </div>
                    )}
                  </div>
                </div>
                {item.capacidade_ua && (
                  <span
                    style={{
                      fontSize: '10px',
                      fontWeight: 600,
                      color: 'hsl(var(--text-muted))',
                      flexShrink: 0,
                      marginLeft: '8px',
                    }}
                  >
                    cap. {decimal(capacidadeTotalUA(item.area, item.capacidade_ua), 1)} UA
                  </span>
                )}
              </div>
            ))
          )}
        </div>
      )}
    </div>
  );
}

/** Data de hoje (YYYY-MM-DD) no fuso local. */
const hojeIso = () => hojeBrasilia();

// ─── PressureMeter ────────────────────────────────────────────────────────────
function PressureMeter({ cap, adding }: { cap: PastureCapacity; adding: number }) {
  const total = cap.current + adding;
  const uaHa = cap.area > 0 ? decimal(total / cap.area, 2) : '—';
  // pct NÃO é limitado a 100: é ele que decide "Superlotação" e o alerta vermelho.
  // Só a largura das barras é limitada.
  const pct = cap.max > 0 ? (total / cap.max) * 100 : 0;
  const beforePct = cap.max > 0 ? Math.min((cap.current / cap.max) * 100, 100) : 0;
  const { nivel, label: status } = pressaoNivel(pct);
  const color = nivel === 'superlotada' ? '#ef4444' : nivel === 'atencao' ? '#f59e0b' : '#10b981';

  return (
    <div
      style={{
        padding: '14px 16px',
        background: 'hsl(var(--bg-main))',
        borderRadius: '12px',
        border: '1px solid hsl(var(--border))',
      }}
    >
      {!cap.capacidadeInformada && (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '6px',
            marginBottom: '10px',
            padding: '6px 10px',
            background: 'hsl(var(--warning)/0.08)',
            borderRadius: '8px',
            border: '1px solid hsl(var(--warning)/0.2)',
          }}
        >
          <Info size={12} style={{ color: 'hsl(var(--warning))', flexShrink: 0 }} />
          <span style={{ fontSize: '11px', fontWeight: 600, color: 'hsl(var(--warning))' }}>
            Capacidade do pasto não configurada — usando estimativa de {CAPACIDADE_UA_HA_PADRAO_TXT}{' '}
            UA/ha.
          </span>
        </div>
      )}
      <div
        style={{
          display: 'flex',
          justifyContent: 'space-between',
          alignItems: 'center',
          marginBottom: '8px',
        }}
      >
        <span
          style={{
            fontSize: '11px',
            fontWeight: 700,
            color: 'hsl(var(--text-muted))',
            display: 'flex',
            alignItems: 'center',
            gap: '4px',
          }}
        >
          <Activity size={11} /> Pressão de Pastejo Pós-Transferência
        </span>
        <span style={{ fontSize: '12px', fontWeight: 800, color }}>
          {uaHa} UA/ha — {status}
        </span>
      </div>
      <div
        style={{
          background: 'hsl(var(--border))',
          borderRadius: '99px',
          height: '8px',
          overflow: 'hidden',
          position: 'relative',
        }}
      >
        <div
          style={{
            position: 'absolute',
            left: 0,
            top: 0,
            height: '100%',
            width: `${beforePct}%`,
            background: '#10b981',
            borderRadius: '99px',
          }}
        />
        {adding > 0 && (
          <div
            style={{
              position: 'absolute',
              left: `${beforePct}%`,
              top: 0,
              height: '100%',
              width: `${Math.min((adding / (cap.max || 1)) * 100, 100 - beforePct)}%`,
              background: color,
              opacity: 0.75,
              borderRadius: '0 99px 99px 0',
            }}
          />
        )}
      </div>
      <div style={{ display: 'flex', justifyContent: 'space-between', marginTop: '6px' }}>
        <span style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
          {decimal(total, 1)} UA total / {quantia(cap.area)} ha
        </span>
        <span style={{ fontSize: '10px', fontWeight: 700, color: 'hsl(var(--text-muted))' }}>
          Capacidade: {decimal(cap.max, 1)} UA
        </span>
      </div>
      {pct > 100 && (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '6px',
            marginTop: '8px',
            padding: '8px 10px',
            background: '#fef2f2',
            borderRadius: '8px',
            border: '1px solid #fca5a5',
          }}
        >
          <AlertTriangle size={12} color="#ef4444" />
          <span style={{ fontSize: '11px', fontWeight: 700, color: '#ef4444' }}>
            Atenção: transferência ultrapassará a capacidade de suporte do pasto de destino.
          </span>
        </div>
      )}
    </div>
  );
}

// ─── Row helper ──────────────────────────────────────────────────────────────
// ─── Tipos de destino bloqueado ────────────────────────────────────────────────
type DestBloqueio = 'renovation' | 'carencia' | null;

// ─── Props ────────────────────────────────────────────────────────────────────
interface PastureRelocateFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialSourcePastureId?: string;
  actionId?: number;
}

// ═══════════════════════════════════════════════════════════════════════════════
export const PastureRelocateForm: React.FC<PastureRelocateFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialSourcePastureId,
}) => {
  const { activeTenantId } = useTenant();
  const { applyFarmFilter, activeFarmId, isGlobalMode } = useFarmFilter();
  // mesmo escopo que o preparo do campo usa nas chaves
  const escopoCampo = isGlobalMode ? 'global' : activeFarmId;
  const { carenciaAdubacaoDias } = useParametrosPecuaria();
  const { user } = useAuth();
  const { confirm } = useConfirm();

  const [loading, setLoading] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [pastures, setPastures] = useState<any[]>([]);
  const [animals, setAnimals] = useState<any[]>([]);
  const [selectedAnimals, setSelectedAnimals] = useState<string[]>([]);
  const [searchTerm, setSearchTerm] = useState('');
  const [filterSexo, setFilterSexo] = useState('');
  const [filterCategoria, setFilterCategoria] = useState('');
  const [filterLote, setFilterLote] = useState('');
  const [lotesInfo, setLotesInfo] = useState<
    Record<string, { nome: string; pasto_id: string | null }>
  >({});
  const [showFilters, setShowFilters] = useState(false);
  const [destCap, setDestCap] = useState<PastureCapacity | null>(null);
  const [destBloqueio, setDestBloqueio] = useState<DestBloqueio>(null);
  const [destBloqueioMsg, setDestBloqueioMsg] = useState('');

  const [sourcePastureId, setSourcePastureId] = useState(initialSourcePastureId || '');
  const [sourcePastureName, setSourcePastureName] = useState('');
  const [targetPastureId, setTargetPastureId] = useState('');
  const [targetPastureName, setTargetPastureName] = useState('');
  const [date, setDate] = useState(hojeIso());
  const [motivo, setMotivo] = useState('');
  const tentativaRef = useRef<string>(crypto.randomUUID());
  const [alturaSaida, setAlturaSaida] = useState('');
  const [alturaEntrada, setAlturaEntrada] = useState('');

  const canFetch = activeFarmId || (isGlobalMode && activeTenantId);

  // ── Reset ao fechar ──────────────────────────────────────────────────────
  useEffect(() => {
    if (!isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- reset dirigido pela abertura do painel
      setSelectedAnimals([]);
      setSearchTerm('');
      setFilterSexo('');
      setFilterCategoria('');
      setDestCap(null);
      setDestBloqueio(null);
      setDestBloqueioMsg('');
      setShowFilters(false);
      setSourcePastureId(initialSourcePastureId || '');
      setSourcePastureName('');
      setTargetPastureId('');
      setTargetPastureName('');
      setDate(hojeIso());
      setMotivo('');
      setAlturaSaida('');
      setAlturaEntrada('');
    }
  }, [isOpen, initialSourcePastureId]);

  // ── Fetchers ─────────────────────────────────────────────────────────────
  const fetchPastures = useCallback(async () => {
    const res = await applyFarmFilter(
      supabase
        .from('pastos')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .order('nome')
    );
    if (res.error) {
      console.error('[PastureRelocateForm] fetchPastures error:', res.error);
    }
    // REB-45: sem sinal, usa a última cópia guardada no aparelho (preparo do campo / última abertura).
    const chave = chaveListaCampo('pastos_form', activeTenantId, activeFarmId);
    const { data, doCache } = await listaComCache<any>(chave, () => Promise.resolve(res));
    if (data && !doCache) {
      setPastures(data);
      return;
    }
    // sem sinal: vale o que for mais novo entre a última abertura e o preparo do campo
    const copia = copiaMaisRecente(
      await cacheGet<any[]>(chave),
      await cacheGet<any[]>(CHAVES_CAMPO.pastos(activeTenantId || '', escopoCampo))
    );
    if (copia) {
      setPastures(copia.data);
    }
  }, [applyFarmFilter, activeTenantId, activeFarmId, escopoCampo]);

  const fetchAnimals = async (pastureId: string) => {
    setLoading(true);
    setSelectedAnimals([]);
    try {
      // ATIVO + QUARENTENA, sem excluídos, paginado (o PostgREST corta em 1.000 linhas).
      // sem sinal, vai direto à cópia do aparelho
      const data = await lerComSinal(() =>
        fetchAllRows<any>(
          (from, to) =>
            supabase
              .from('animais')
              .select(
                'id, brinco, raca, categoria, sexo, peso_atual, data_nascimento, lote_id, especie_id'
              )
              .eq('tenant_id', activeTenantId)
              .eq('pasto_id', pastureId)
              .in('status', STATUS_OCUPA_PASTO as unknown as string[])
              .is('deleted_at', null)
              .order('brinco', { ascending: true })
              .order('id', { ascending: true })
              .range(from, to) as any
        )
      );
      void cacheSet(chaveListaCampo('animais_do_pasto', activeTenantId, pastureId), data);
      setAnimals(data);
      setFilterLote('');
      // REB-02: nomes e pasto dos lotes desses animais (filtro por lote e aviso de lote inteiro).
      const loteIds = [...new Set(data.map((a: any) => a.lote_id).filter(Boolean))] as string[];
      if (loteIds.length > 0) {
        const { data: lotes } = await supabase
          .from('lotes')
          .select('id, nome, pasto_id')
          .eq('tenant_id', activeTenantId)
          .in('id', loteIds);
        setLotesInfo(
          Object.fromEntries(
            (lotes || []).map((l: any) => [l.id, { nome: l.nome, pasto_id: l.pasto_id }])
          )
        );
      } else {
        setLotesInfo({});
      }
    } catch (err) {
      console.error('[PastureRelocateForm] fetchAnimals error:', err);
      const prontos = await cacheGet<any[]>(
        CHAVES_CAMPO.animaisVivos(activeTenantId || '', escopoCampo)
      );
      const guardado = copiaMaisRecente(
        await cacheGet<any[]>(chaveListaCampo('animais_do_pasto', activeTenantId, pastureId)),
        prontos && { ...prontos, data: prontos.data.filter((a) => a.pasto_id === pastureId) }
      );
      if (guardado) {
        setAnimals(guardado.data);
        // nomes dos lotes (filtro e aviso de lote inteiro) vêm da lista preparada
        const lotesGuardados = await cacheGet<any[]>(
          CHAVES_CAMPO.lotes(activeTenantId || '', escopoCampo)
        );
        const doPasto = new Set(guardado.data.map((x: any) => x.lote_id));
        setLotesInfo(
          Object.fromEntries(
            (lotesGuardados?.data || [])
              .filter((l: any) => doPasto.has(l.id))
              .map((l: any) => [l.id, { nome: l.nome, pasto_id: l.pasto_id }])
          )
        );
        toast('Sem sinal: lista de animais do pasto guardada neste aparelho.', { icon: '📴' });
      } else {
        toast.error('Não foi possível carregar os animais do pasto.');
      }
    } finally {
      setLoading(false);
    }
  };

  // ── Avaliar pasto de destino: capacidade + bloqueios ─────────────────────
  const evaluateDestination = useCallback(
    async (pastureId: string) => {
      const pasture = pastures.find((p) => p.id === pastureId);
      if (!pasture) {
        return;
      }

      const area = parseFloat(pasture.area) || 0;
      const capUaInformada = parseFloat(pasture.capacidade_ua);
      const capacidadeInformada = !isNaN(capUaInformada) && capUaInformada > 0;
      // capacidade_ua é UA/ha — precisa multiplicar pela área do pasto.
      const capUa = capacidadeInformada ? area * capUaInformada : area * CAPACIDADE_UA_HA_PADRAO;

      // Buscar UA atual do destino
      const lotacaoDestino = await fetchLotacaoPorPasto(activeTenantId as string, [pastureId]);
      const currentUa = lotacaoDestino.ua[pastureId] || 0;

      setDestCap({ current: currentUa, max: capUa, area, capacidadeInformada });

      // ── Verificar bloqueios ──────────────────────────────────────────────
      const normalizedStatus = normalizePastureStatus(pasture.status || '');

      // Bloqueio total: pasto em reforma
      if (normalizedStatus === PASTURE_STATUS.RENOVATION) {
        setDestBloqueio('renovation');
        setDestBloqueioMsg(
          'Pasto de destino está em processo de Reforma. Transferências são proibidas até a conclusão.'
        );
        return;
      }

      // Bloqueio de carência química
      const carencia = carenciaDoPasto(pasture, new Date(), carenciaAdubacaoDias);
      if (carencia.ativa) {
        setDestBloqueio('carencia');
        setDestBloqueioMsg(
          concordar(
            `Pasto em carência química (${carencia.origem}). Aguardar ${carencia.diasRestantes} dia(s) para liberação segura.`
          )
        );
        return;
      }

      setDestBloqueio(null);
      setDestBloqueioMsg('');
    },
    [pastures]
  );

  useEffect(() => {
    if (isOpen && canFetch) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carga inicial ao abrir o painel
      fetchPastures();
    }
  }, [isOpen, activeFarmId, isGlobalMode, activeTenantId]);

  useEffect(() => {
    if (sourcePastureId) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega os animais da origem escolhida
      fetchAnimals(sourcePastureId);
    } else {
      setAnimals([]);
      setSelectedAnimals([]);
    }
  }, [sourcePastureId]);

  useEffect(() => {
    if (targetPastureId) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- avalia o destino escolhido
      evaluateDestination(targetPastureId);
    } else {
      setDestCap(null);
      setDestBloqueio(null);
      setDestBloqueioMsg('');
    }
  }, [targetPastureId, pastures]);

  // ── Seleção de animais ────────────────────────────────────────────────────
  const toggleAnimal = (id: string) => {
    setSelectedAnimals((prev) =>
      prev.includes(id) ? prev.filter((a) => a !== id) : [...prev, id]
    );
  };

  // Categorias dinâmicas geradas a partir dos animais carregados
  const categoriasDinamicas = useMemo(
    () => [...new Set(animals.map((a) => a.categoria).filter(Boolean))] as string[],
    [animals]
  );

  const filteredAnimals = useMemo(() => {
    return animals.filter((a) => {
      const q = searchTerm.toLowerCase();
      const matchSearch =
        !searchTerm ||
        (a.brinco || '').toLowerCase().includes(q) ||
        (a.raca || '').toLowerCase().includes(q) ||
        (a.categoria || '').toLowerCase().includes(q) ||
        (a.sexo || '').toLowerCase().includes(q);
      const matchSexo = !filterSexo || (filterSexo === 'M' ? isMacho(a.sexo) : isFemea(a.sexo));
      const matchCategoria = !filterCategoria || a.categoria === filterCategoria;
      const matchLote = !filterLote || a.lote_id === filterLote;
      return matchSearch && matchSexo && matchCategoria && matchLote;
    });
  }, [animals, searchTerm, filterSexo, filterCategoria, filterLote]);

  /**
   * REB-02: a seleção cobre todos os animais de um lote que está neste pasto (e só eles) → a troca vira
   * "mover o lote de pasto" (leva também o pasto do lote). Devolve o lote ou null.
   */
  const loteInteiro = useMemo(() => {
    if (selectedAnimals.length === 0 || !sourcePastureId) {
      return null;
    }
    const sel = animals.filter((a) => selectedAnimals.includes(a.id));
    const loteId = sel[0]?.lote_id as string | undefined;
    if (!loteId || sel.some((a) => a.lote_id !== loteId)) {
      return null;
    }
    const info = lotesInfo[loteId];
    if (!info || info.pasto_id !== sourcePastureId) {
      return null;
    }
    const doLoteNoPasto = animals.filter((a) => a.lote_id === loteId);
    return doLoteNoPasto.length === sel.length ? { id: loteId, nome: info.nome } : null;
  }, [selectedAnimals, animals, lotesInfo, sourcePastureId]);

  const getAnimalUa = (animal: any) =>
    uaFromPeso(animal.peso_atual, animal.categoria, animal.especie_id);

  const selectedUaTotal = useMemo(
    () =>
      selectedAnimals.reduce(
        (acc, id) =>
          acc +
          (animals.find((a) => a.id === id) ? getAnimalUa(animals.find((a) => a.id === id)) : 0),
        0
      ),
    [selectedAnimals, animals]
  );

  const selectAll = () => {
    if (selectedAnimals.length === filteredAnimals.length && filteredAnimals.length > 0) {
      setSelectedAnimals([]);
    } else {
      setSelectedAnimals(filteredAnimals.map((a) => a.id));
    }
  };

  const sourceName =
    sourcePastureName || pastures.find((p) => p.id === sourcePastureId)?.nome || '';
  const targetName =
    targetPastureName || pastures.find((p) => p.id === targetPastureId)?.nome || '';

  // ── Validação do pasto de destino em "Descanso" — exige confirmação ──────
  const targetIsResting = useMemo(() => {
    const t = pastures.find((p) => p.id === targetPastureId);
    if (!t) {
      return false;
    }
    return normalizePastureStatus(t.status || '') === PASTURE_STATUS.RESTING;
  }, [targetPastureId, pastures]);

  // ── Submit com validações ─────────────────────────────────────────────────
  const handleConfirm = async (e: React.FormEvent) => {
    e.preventDefault();

    if (selectedAnimals.length === 0) {
      showValidationAlert('Selecione ao menos um animal.');
      return;
    }
    if (!targetPastureId) {
      showValidationAlert('Selecione o pasto de destino.');
      return;
    }
    if (!motivo) {
      showValidationAlert('Informe o motivo do remanejamento.');
      return;
    }
    // Origem = destino: o seletor só esconde o item, então dava para escolher o mesmo pasto
    // e gravar movimentação/auditoria falsas ("remanejados com sucesso").
    if (sourcePastureId && targetPastureId === sourcePastureId) {
      showValidationAlert('O pasto de destino precisa ser diferente do pasto de origem.');
      return;
    }
    // O campo de data é texto: não há `max` que funcione — data futura iria para o histórico.
    const d = new Date();
    const hoje = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    if (date > hoje) {
      showValidationAlert('A data do remanejamento não pode ser futura.');
      return;
    }
    if (destBloqueio === 'renovation') {
      toast.error('Transferência bloqueada: pasto de destino em Reforma.');
      return;
    }
    if (destBloqueio === 'carencia') {
      toast.error('Transferência bloqueada: pasto de destino em carência química.');
      return;
    }

    // Exige confirmação explícita se destino estiver em Descanso
    if (targetIsResting) {
      const ok = await confirm({
        title: 'Pasto em Descanso',
        description: `O pasto "${targetName}" está em período de descanso. A introdução de animais pode prejudicar a recuperação da pastagem. Confirma a transferência mesmo assim?`,
        confirmText: 'Sim, transferir mesmo assim',
        cancelText: 'Cancelar',
        variant: 'warning',
      });
      if (!ok) {
        return;
      }
    }

    // Exibe modal de revisão via useConfirm
    const afterUa = (destCap?.current || 0) + selectedUaTotal;
    const afterUaHa = destCap && destCap.area > 0 ? decimal(afterUa / destCap.area, 2) : null;
    const afterPct = destCap?.max ? Math.round((afterUa / destCap.max) * 100) : null;

    const pressaoStr = afterUaHa
      ? `\nPressão pós-mov.: ${afterUaHa} UA/ha (${afterPct}% capacidade)`
      : '';

    const ok = await confirm({
      title: 'Confirmar Remanejamento',
      description: `${selectedAnimals.length} ${selectedAnimals.length === 1 ? 'animal' : 'animais'} (${decimal(selectedUaTotal, 1)} UA) ${selectedAnimals.length === 1 ? 'será transferido' : 'serão transferidos'} de "${sourceName}" para "${targetName}".\nMotivo: ${motivo}\nData: ${new Date(`${date}T12:00:00`).toLocaleDateString('pt-BR')}${pressaoStr}`,
      confirmText: `Transferir ${selectedAnimals.length} ${selectedAnimals.length === 1 ? 'animal' : 'animais'}`,
      cancelText: 'Voltar e revisar',
      variant: afterPct && afterPct > 100 ? 'warning' : 'primary',
    });
    if (!ok) {
      return;
    }

    await handleSubmit();
  };

  /** Sem sinal: guarda a troca de pasto no aparelho; sobe sozinha depois, com a mesma chave (não duplica). */
  const guardarParaDepois = async (motivoErro: string): Promise<boolean> => {
    if (!activeTenantId) {
      return false;
    }
    const chave = `mover-pasto:${tentativaRef.current}`;
    const comum = {
      chave,
      pastoDestino: targetPastureId,
      data: date,
      motivo,
      alturaSaidaCm: sourcePastureId ? numeroDoCampo(alturaSaida) : null,
      alturaEntradaCm: numeroDoCampo(alturaEntrada),
    };
    // Lote inteiro vai como lote, igual ao envio com sinal: só assim o pasto do LOTE muda junto.
    const payload: MoverPastoAnimaisPayload | MoverPastoLotePayload = loteInteiro
      ? { ...comum, loteId: loteInteiro.id }
      : {
          ...comum,
          tenantId: activeTenantId,
          animalIds: selectedAnimals,
          pastoOrigem: sourcePastureId || null,
        };
    try {
      await guardarNoAparelho(loteInteiro ? 'mover_pasto_lote' : 'mover_pasto_animais', {
        tenantId: activeTenantId,
        chave,
        label: concordar(
          `Troca de pasto · ${loteInteiro ? `lote ${loteInteiro.nome}, ` : ''}${selectedAnimals.length} animal(is) → ${targetPastureName || 'destino'}`
        ),
        payload,
        sentOnce: true,
        motivo: motivoErro,
      });
    } catch (e) {
      toast.error((e as Error).message);
      return false;
    }
    // eslint-disable-next-line require-atomic-updates
    tentativaRef.current = crypto.randomUUID();
    toast(
      'Sem sinal: a troca de pasto ficou guardada neste aparelho e será enviada quando houver conexão.',
      {
        icon: '📴',
      }
    );
    onClose();
    return true;
  };

  const handleSubmit = async () => {
    setSubmitting(true);
    try {
      // REB-13: a movimentação inteira (animais, histórico, status do destino, alturas, auditoria) é uma
      // RPC só: entra inteira ou não entra. A mesma chave nas tentativas desta confirmação evita repetir
      // a movimentação se a rede cair depois de gravar.
      const { data, error } = loteInteiro
        ? await supabase.rpc('mover_lote_de_pasto_idem', {
            p_chave: `mover-pasto:${tentativaRef.current}`,
            p_lote_id: loteInteiro.id,
            p_pasto_destino: targetPastureId,
            p_data: date,
            p_motivo: motivo,
            p_altura_saida_cm: numeroDoCampo(alturaSaida),
            p_altura_entrada_cm: numeroDoCampo(alturaEntrada),
          })
        : await supabase.rpc('mover_animais_de_pasto', {
            p_chave: `mover-pasto:${tentativaRef.current}`,
            p_tenant_id: activeTenantId as string,
            p_animal_ids: selectedAnimals,
            p_pasto_origem: sourcePastureId || null,
            p_pasto_destino: targetPastureId,
            p_data: date,
            p_motivo: motivo,
            p_altura_saida_cm: sourcePastureId ? numeroDoCampo(alturaSaida) : undefined,
            p_altura_entrada_cm: numeroDoCampo(alturaEntrada),
          });
      if (error) {
        if (erroDeRede(error) && (await guardarParaDepois(error.message))) {
          return;
        }
        toast.error(`Erro ao salvar remanejamento: ${error.message}`);
        return;
      }
      const res = data as {
        success?: boolean;
        error?: string;
        movidos?: number;
        ignorados?: number;
        origem_vazia?: boolean;
        pasto_origem_vazio?: boolean;
      } | null;
      if (!res?.success) {
        toast.error(res?.error || 'Erro ao salvar remanejamento. Tente novamente.');
        return;
      }
      // Nova chave só depois do sucesso: o ref pertence a este envio.
      // eslint-disable-next-line require-atomic-updates
      tentativaRef.current = crypto.randomUUID();
      const movidos = res.movidos || 0;
      if ((res.ignorados || 0) > 0) {
        toast(
          `${movidos} de ${selectedAnimals.length} animais foram remanejados; os demais já tinham mudado de pasto.`,
          { icon: '⚠️' }
        );
      }
      if (targetIsResting) {
        toast(`O pasto "${targetName}" passou para "Em Pastejo".`, { icon: '🌱' });
      }
      toast.success(
        `✅ ${movidos} ${movidos === 1 ? 'animal remanejado' : 'animais remanejados'} com sucesso!`
      );
      // Origem ficou vazia: sugere o descanso (quem decide é o usuário).
      if (sourcePastureId && activeTenantId && (res.origem_vazia || res.pasto_origem_vazio)) {
        const statusOrigem = normalizePastureStatus(
          pastures.find((p) => p.id === sourcePastureId)?.status || ''
        );
        if (statusOrigem !== PASTURE_STATUS.RESTING && statusOrigem !== PASTURE_STATUS.RENOVATION) {
          const descansar = await confirm({
            title: 'Pasto de origem vazio',
            description: `O pasto "${sourceName}" ficou sem animais. Colocar em descanso agora?`,
            confirmText: 'Colocar em descanso',
            cancelText: 'Manter como está',
            variant: 'primary',
          });
          if (descansar) {
            await atualizarStatusPasto(activeTenantId, sourcePastureId, PASTURE_STATUS.RESTING);
          }
        }
      }
      onSubmit({ count: movidos, source: sourcePastureId, target: targetPastureId });
      onClose();
    } catch (err) {
      console.error(err);
      if (erroDeRede(err) && (await guardarParaDepois(String((err as Error)?.message ?? err)))) {
        return;
      }
      toast.error('Erro inesperado ao processar remanejamento.');
    } finally {
      setSubmitting(false);
    }
  };

  // ── Botão de revisão desabilitado quando incompleto ───────────────────────
  const canSubmit = selectedAnimals.length > 0 && !!targetPastureId && !!motivo && !destBloqueio;

  const submitDisabledReason = !targetPastureId
    ? 'Selecione o pasto de destino'
    : !motivo
      ? 'Informe o motivo'
      : selectedAnimals.length === 0
        ? 'Selecione ao menos um animal'
        : destBloqueio === 'renovation'
          ? 'Pasto de destino em Reforma — bloqueado'
          : destBloqueio === 'carencia'
            ? 'Pasto de destino em carência química'
            : '';

  // ═══════════════════════════════════════════════════════════════════════════
  return (
    <SidePanel
      size="xlarge"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleConfirm}
      title="Mudar de pasto"
      subtitle="Leva os animais de um pasto para outro e guarda o histórico."
      icon={ArrowRightLeft}
      loading={submitting}
      submitLabel={`Revisar (${selectedAnimals.length})`}
      submitDisabled={!canSubmit}
      customFooter={
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'flex-end',
            width: '100%',
            gap: '16px',
          }}
        >
          {/* escrito, e não em dica de mouse: no celular a dica não aparece */}
          {submitDisabledReason && (
            <span
              role="status"
              style={{
                flex: '1 1 100px',
                minWidth: 0,
                fontSize: '13px',
                color: 'hsl(var(--text-muted))',
              }}
            >
              {submitDisabledReason}
            </span>
          )}
          <button type="button" className="glass-btn secondary" onClick={onClose}>
            Cancelar
          </button>
          <button
            type="submit"
            className="primary-btn"
            disabled={!canSubmit || submitting}
            style={{
              boxShadow: canSubmit ? '0 8px 20px hsl(var(--brand) / 0.2)' : 'none',
              opacity: !canSubmit ? 0.5 : 1,
              cursor: !canSubmit ? 'not-allowed' : 'pointer',
            }}
          >
            <Save size={18} />
            {submitting ? 'Processando...' : `Revisar (${selectedAnimals.length})`}
          </button>
        </div>
      }
    >
      {/* ══════════════════════════════════════════════════
          PASSO 01 — ORIGEM E DESTINO
      ══════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Origem e Destino</h4>
        </div>

        <div className="tauze-input-grid grid-col-4">
          {/* Pasto de Origem */}
          <div className="tauze-field-group">
            <PastureSearch
              items={pastures}
              value={sourcePastureId}
              onChange={(id, name) => {
                setSourcePastureId(id);
                setSourcePastureName(name);
              }}
              placeholder="Buscar pasto de origem..."
              label={
                <>
                  <Trees size={14} /> Pasto de Origem
                </>
              }
            />
          </div>

          {/* Pasto de Destino */}
          <div className="tauze-field-group">
            <PastureSearch
              items={pastures}
              value={targetPastureId}
              onChange={(id, name) => {
                setTargetPastureId(id);
                setTargetPastureName(name);
              }}
              placeholder="Buscar pasto de destino..."
              label={
                <>
                  <Trees size={14} /> Pasto de Destino
                </>
              }
              exclude={sourcePastureId}
            />

            {/* Bloqueio — Reforma */}
            {destBloqueio === 'renovation' && (
              <div
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: '8px',
                  padding: '10px 12px',
                  background: '#fef2f2',
                  color: '#dc2626',
                  border: '1px solid #fecaca',
                  borderRadius: '10px',
                  fontSize: '12px',
                  fontWeight: 600,
                  marginTop: '8px',
                }}
              >
                <Ban size={15} style={{ flexShrink: 0, marginTop: 1 }} />
                <span>
                  <strong>Transferência bloqueada.</strong> {destBloqueioMsg}
                </span>
              </div>
            )}

            {/* Bloqueio — Carência Química */}
            {destBloqueio === 'carencia' && (
              <div
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: '8px',
                  padding: '10px 12px',
                  background: '#fef2f2',
                  color: '#dc2626',
                  border: '1px solid #fecaca',
                  borderRadius: '10px',
                  fontSize: '12px',
                  fontWeight: 600,
                  marginTop: '8px',
                }}
              >
                <XCircle size={15} style={{ flexShrink: 0, marginTop: 1 }} />
                <span>
                  <strong>Carência química ativa.</strong> {destBloqueioMsg}
                </span>
              </div>
            )}

            {/* Aviso — Descanso (não bloqueia, mas alerta) */}
            {!destBloqueio && targetIsResting && (
              <div
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: '8px',
                  padding: '10px 12px',
                  background: '#fffbeb',
                  color: '#d97706',
                  border: '1px solid #fde68a',
                  borderRadius: '10px',
                  fontSize: '12px',
                  fontWeight: 600,
                  marginTop: '8px',
                }}
              >
                <AlertTriangle size={15} style={{ flexShrink: 0, marginTop: 1 }} />
                <span>
                  Área em <strong>Descanso</strong>. A transferência exigirá confirmação explícita.
                </span>
              </div>
            )}
          </div>

          {/* Data do Remanejamento */}
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data do Remanejamento
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={date}
              onChange={(e) => setDate(e.target.value)}
              required
              max={hojeIso()}
            />
          </div>

          {/* Motivo */}
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Motivo do Remanejamento
            </label>
            <SearchableSelect
              value={motivo}
              onChange={(val: any) => setMotivo(val)}
              options={[
                { value: '', label: 'Selecione o motivo...' },
                ...MOTIVOS_REMANEJAMENTO.map((m) => ({ value: m, label: m })),
              ]}
            />
          </div>

          {/* Altura do capim (REB-19): opcional, alimenta a decisão de entrada e saída */}
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Ruler size={14} /> Altura do capim na saída (cm, opcional)
            </label>
            <input
              type="text"
              inputMode="decimal"
              className="tauze-input"
              placeholder="Pasto de origem"
              value={alturaSaida}
              disabled={!sourcePastureId}
              onChange={(e) => setAlturaSaida(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Ruler size={14} /> Altura do capim na entrada (cm, opcional)
            </label>
            <input
              type="text"
              inputMode="decimal"
              className="tauze-input"
              placeholder="Pasto de destino"
              value={alturaEntrada}
              onChange={(e) => setAlturaEntrada(e.target.value)}
            />
          </div>
        </div>

        {/* PressureMeter — dentro do conteúdo, não no footer */}
        {destCap && !destBloqueio && (
          <div style={{ marginTop: '16px' }}>
            <PressureMeter cap={destCap} adding={selectedUaTotal} />
          </div>
        )}
      </section>

      {/* ══════════════════════════════════════════════════
          PASSO 02 — SELECIONAR ANIMAIS
      ══════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 02</div>
          <h4 className="tauze-section-title">Selecionar Animais</h4>
        </div>

        <div className="tauze-field-group">
          {/* Header com contagem e ações */}
          <div className="tauze-selection-header">
            <label>
              <Users size={14} /> Selecionar Animais
              {animals.length > 0 && (
                <span
                  style={{
                    background: 'hsl(var(--border))',
                    borderRadius: '99px',
                    padding: '1px 7px',
                    fontSize: '10px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-main))',
                    marginLeft: '6px',
                  }}
                >
                  {selectedAnimals.length}/{filteredAnimals.length} cab. (
                  {decimal(selectedUaTotal, 1)} UA)
                </span>
              )}
            </label>
            <div style={{ display: 'flex', gap: '8px', alignItems: 'center' }}>
              <button
                type="button"
                className="text-btn-sm"
                onClick={() => setShowFilters((s) => !s)}
                disabled={animals.length === 0}
                style={{ opacity: animals.length === 0 ? 0.35 : 1 }}
              >
                <Filter size={12} style={{ display: 'inline', marginRight: '3px' }} />
                FILTROS{filterSexo || filterCategoria || filterLote || searchTerm ? ' ●' : ''}
              </button>
              <button
                type="button"
                className="text-btn-sm"
                onClick={selectAll}
                disabled={filteredAnimals.length === 0}
                style={{ opacity: filteredAnimals.length === 0 ? 0.35 : 1 }}
              >
                {selectedAnimals.length === filteredAnimals.length && filteredAnimals.length > 0
                  ? 'Desmarcar todos'
                  : 'Marcar todos'}
              </button>
            </div>
          </div>

          {/* Painel de filtros — mantém o toggle conforme solicitado */}
          {showFilters && animals.length > 0 && (
            <div
              style={{
                marginBottom: '12px',
                display: 'flex',
                gap: '10px',
                alignItems: 'center',
                width: '100%',
              }}
            >
              <div className="search-glass-box small" style={{ margin: 0, flex: 2 }}>
                <Search size={14} className="s-icon" />
                <input
                  type="text"
                  placeholder="Buscar por brinco, raça..."
                  value={searchTerm}
                  onChange={(e) => setSearchTerm(e.target.value)}
                  autoFocus
                />
                {searchTerm && (
                  <button
                    type="button"
                    onClick={() => setSearchTerm('')}
                    style={{
                      background: 'none',
                      border: 'none',
                      cursor: 'pointer',
                      color: 'hsl(var(--text-muted))',
                      display: 'flex',
                      padding: '0 4px',
                    }}
                  >
                    <X size={14} />
                  </button>
                )}
              </div>
              <div style={{ flex: 1, display: 'flex', gap: '10px' }}>
                {/* Sexo */}
                <select
                  style={{
                    flex: 1,
                    fontSize: '12px',
                    padding: '8px',
                    borderRadius: '8px',
                    border: '1px solid hsl(var(--border))',
                    background: 'hsl(var(--bg-main))',
                    color: 'hsl(var(--text-main))',
                    outline: 'none',
                  }}
                  value={filterSexo}
                  onChange={(e) => setFilterSexo(e.target.value)}
                >
                  <option value="">Qualquer Sexo</option>
                  <option value="M">Machos</option>
                  <option value="F">Fêmeas</option>
                </select>
                {/* Lote (REB-02) */}
                {Object.keys(lotesInfo).length > 0 && (
                  <select
                    style={{
                      flex: 1,
                      fontSize: '12px',
                      padding: '8px',
                      borderRadius: '8px',
                      border: '1px solid hsl(var(--border))',
                      background: 'hsl(var(--bg-main))',
                      color: 'hsl(var(--text-main))',
                      outline: 'none',
                    }}
                    value={filterLote}
                    onChange={(e) => setFilterLote(e.target.value)}
                    aria-label="Filtrar por lote"
                  >
                    <option value="">Qualquer Lote</option>
                    {Object.entries(lotesInfo).map(([id, l]) => (
                      <option key={id} value={id}>
                        {l.nome}
                      </option>
                    ))}
                  </select>
                )}
                {/* Categoria — dinâmica */}
                <select
                  style={{
                    flex: 1,
                    fontSize: '12px',
                    padding: '8px',
                    borderRadius: '8px',
                    border: '1px solid hsl(var(--border))',
                    background: 'hsl(var(--bg-main))',
                    color: 'hsl(var(--text-main))',
                    outline: 'none',
                  }}
                  value={filterCategoria}
                  onChange={(e) => setFilterCategoria(e.target.value)}
                >
                  <option value="">Qualquer Categoria</option>
                  {categoriasDinamicas.map((cat) => (
                    <option key={cat} value={cat}>
                      {cat}
                    </option>
                  ))}
                </select>
              </div>
            </div>
          )}

          {loteInteiro && (
            <div
              role="status"
              style={{
                margin: '8px 0',
                padding: '10px 12px',
                borderRadius: '8px',
                fontSize: '12px',
                border: '1px solid hsl(var(--border))',
                background: 'hsl(var(--bg-main))',
              }}
            >
              Você selecionou o lote inteiro "{loteInteiro.nome}". Mover o lote inteiro atualiza
              também o pasto do lote.
            </div>
          )}

          {/* Lista de animais */}
          <div className="tauze-animal-picker">
            {loading ? (
              // Skeleton de loading — cards no grid
              <div className="picker-list-adv">
                {Array(6)
                  .fill(0)
                  .map((_, i) => (
                    <div
                      key={i}
                      style={{
                        padding: '14px',
                        background: 'hsl(var(--bg-card))',
                        border: '1px solid hsl(var(--border))',
                        borderRadius: '12px',
                        display: 'flex',
                        gap: '10px',
                        alignItems: 'center',
                      }}
                    >
                      <div
                        style={{
                          width: 18,
                          height: 18,
                          borderRadius: '4px',
                          background: 'hsl(var(--border))',
                          animation: 'pulse 1.5s ease-in-out infinite',
                        }}
                      />
                      <div
                        style={{ flex: 1, display: 'flex', flexDirection: 'column', gap: '6px' }}
                      >
                        <div
                          style={{
                            height: 12,
                            width: '40%',
                            borderRadius: '4px',
                            background: 'hsl(var(--border))',
                            animation: 'pulse 1.5s ease-in-out infinite',
                          }}
                        />
                        <div
                          style={{
                            height: 10,
                            width: '60%',
                            borderRadius: '4px',
                            background: 'hsl(var(--border))',
                            animation: 'pulse 1.5s ease-in-out infinite',
                          }}
                        />
                      </div>
                    </div>
                  ))}
              </div>
            ) : !sourcePastureId ? (
              <div className="picker-empty">Selecione um pasto de origem para ver os animais.</div>
            ) : animals.length === 0 ? (
              <div className="picker-empty">Nenhum animal ativo neste pasto.</div>
            ) : filteredAnimals.length === 0 ? (
              <div className="picker-empty">Nenhum animal encontrado com esse filtro.</div>
            ) : (
              <div className="picker-list-adv">
                {filteredAnimals.map((animal) => (
                  <div
                    key={animal.id}
                    className={`picker-list-item ${selectedAnimals.includes(animal.id) ? 'active' : ''}`}
                    onClick={() => toggleAnimal(animal.id)}
                  >
                    <div className="p-check-adv" style={{ marginTop: 0 }}>
                      {selectedAnimals.includes(animal.id) ? (
                        <CheckCircle2 size={18} />
                      ) : (
                        <div className="p-check-empty" style={{ width: '18px', height: '18px' }} />
                      )}
                    </div>
                    <div className="p-info-row">
                      <span className="p-brinco-adv" style={{ minWidth: '70px', fontSize: '13px' }}>
                        #{animal.brinco}
                      </span>
                      <span
                        className="p-raca-adv"
                        style={{ flex: '1 1 60px', minWidth: 0, fontSize: '11px' }}
                      >
                        {animal.raca || '\u2014'}
                      </span>
                      {animal.categoria && <span className="p-tag">{animal.categoria}</span>}
                      {animal.sexo && (
                        <span
                          className="p-tag"
                          style={{
                            background: isMacho(animal.sexo) ? '#eff6ff' : '#fdf2f8',
                            color: isMacho(animal.sexo) ? '#3b82f6' : '#ec4899',
                          }}
                        >
                          {isMacho(animal.sexo) ? 'M' : 'F'}
                        </span>
                      )}
                    </div>
                    <div className="p-stats-row">
                      {animal.peso_atual && (
                        <span>
                          <Weight size={12} /> {quantia(animal.peso_atual)}kg
                        </span>
                      )}
                      {animal.data_nascimento && (
                        <span style={{ minWidth: '70px' }}>
                          🎂 {calcAge(animal.data_nascimento)}
                        </span>
                      )}
                    </div>
                  </div>
                ))}
              </div>
            )}
          </div>
        </div>
      </section>

      <style>{`
        @keyframes pulse { 0%, 100% { opacity: 1; } 50% { opacity: 0.4; } }
        .tauze-selection-header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 12px; }
        .text-btn-sm { background: none; border: none; font-size: 10px; font-weight: 800; color: hsl(var(--brand)); cursor: pointer;display: inline-flex; align-items: center; }
        .tauze-animal-picker { max-height: 400px; overflow-y: auto; background: hsl(var(--bg-main)); border: 1px solid hsl(var(--border)); border-radius: 12px; padding: 12px; }
        .picker-list-adv { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 320px), 1fr)); gap: 8px; }
        .picker-list-item { display: flex; flex-wrap: wrap; row-gap: 4px; min-width: 0; align-items: center; padding: 10px 14px; background: hsl(var(--bg-card)); border: 1px solid hsl(var(--border)); border-radius: 12px; cursor: pointer; transition: all 0.15s; }
        .picker-list-item:hover { border-color: hsl(var(--brand)); box-shadow: 0 4px 12px rgba(0,0,0,0.05); }
        .picker-list-item.active { border-color: hsl(var(--brand)); background: hsl(var(--brand) / 0.05); }
        .p-info-row { display: flex; align-items: center; gap: 12px; flex: 1 1 200px; min-width: 0; margin-left: 12px; }
        .p-stats-row { display: flex; align-items: center; gap: 16px; margin-left: auto; }
        .p-stats-row span { font-size: 11px; font-weight: 700; color: hsl(var(--text-muted)); display: flex; align-items: center; gap: 4px; }
        .p-check-adv { display: flex; align-items: center; justify-content: center; width: 20px; height: 20px; flex-shrink: 0; color: hsl(var(--brand)); }
        .p-check-empty { width: 18px; height: 18px; border: 2px solid hsl(var(--border)); border-radius: 4px; }
        .p-brinco-adv { font-size: 13px; font-weight: 800; color: hsl(var(--text-main)); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .p-raca-adv { font-size: 11px; font-weight: 600; color: hsl(var(--text-muted)); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .p-tag { font-size: 10px; font-weight: 700; padding: 2px 6px; border-radius: 6px; background: hsl(var(--brand) / 0.08); color: hsl(var(--brand)); text-transform: uppercase; letter-spacing: 0.04em; }
        .picker-loading, .picker-empty { padding: 24px; text-align: center; font-size: 12px; font-weight: 600; color: hsl(var(--text-muted)); }
      `}</style>
    </SidePanel>
  );
};
